[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ConfigPath
)

$ErrorActionPreference = "Stop"
foreach ($name in @("FeishuCommunication.Common.ps1", "InternCredential.Common.ps1", "FeishuReadOnly.Common.ps1", "FeishuOAuth.Common.ps1")) {
    . (Join-Path $PSScriptRoot $name)
}

function New-InternDeepSeekUnusedPolicyReference {
    param([ValidateSet("message_history", "model_data_policy")][string]$Type)

    $prefix = $(if ($Type -ceq "message_history") { "feishu-history-v011-" } else { "model-policy-v011-" })
    for ($attempt = 0; $attempt -lt 16; $attempt++) {
        $candidate = $prefix + [guid]::NewGuid().ToString("N").Substring(0, 16)
        if ((Test-InternCredentialReference $candidate) -and
            -not [IO.File]::Exists((Get-InternCredentialFilePath -Reference $candidate))) {
            return $candidate
        }
    }
    throw "invalid"
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    [IO.Path]::GetFileName($ConfigPath) -cne "config.local.json") {
    [Console]::Error.WriteLine("DeepSeek initialization parameters or runtime are invalid.")
    exit 1
}
try {
    if ([Console]::IsInputRedirected) { throw "invalid" }
} catch {
    [Console]::Error.WriteLine("DeepSeek initialization must run in a local interactive terminal.")
    exit 1
}

$apiKeySecure = $null
$modelChoice = $null
$model = $null
$hmacPayload = $null
$confirmedDeepSeek = $null
$confirmedHmac = $null
$deepSeekPath = $null
$hmacPath = $null
$deepSeekExisted = $false
$hmacExisted = $false
$configCommitted = $false
$originalConfig = $null
$failureStage = "config"
try {
    $configRead = Read-FeishuLocalConfig $ConfigPath
    if (-not $configRead.valid -or $null -eq $configRead.value.feishuReadOnlyCollection) { throw "invalid" }
    $originalConfig = (($configRead.value | ConvertTo-Json -Depth 64 -Compress) | ConvertFrom-Json -ErrorAction Stop)
    $node = $configRead.value.feishuReadOnlyCollection
    if (-not ($node.hmacCredentialReference -is [string]) -or
        -not (Test-InternCredentialReference ([string]$node.hmacCredentialReference)) -or
        $null -eq $node.modelProcessing -or
        -not ($node.modelProcessing.credentialReference -is [string]) -or
        -not (Test-InternCredentialReference ([string]$node.modelProcessing.credentialReference))) { throw "invalid" }
    # v0.10 private configs used retentionAssertionReference.  Accept that one
    # name only in this interactive migration path, then replace the complete
    # modelProcessing node so production parsing never accepts the old shape.
    $dataPolicyAssertionReference = ""
    if ($node.modelProcessing.dataPolicyAssertionReference -is [string]) {
        $dataPolicyAssertionReference = [string]$node.modelProcessing.dataPolicyAssertionReference
    } elseif ($node.modelProcessing.retentionAssertionReference -is [string]) {
        $dataPolicyAssertionReference = [string]$node.modelProcessing.retentionAssertionReference
    }
    if (-not (Test-InternCredentialReference $dataPolicyAssertionReference)) { throw "invalid" }
    if (-not ($node.messageHistoryAssertionReference -is [string]) -or
        -not (Test-InternCredentialReference ([string]$node.messageHistoryAssertionReference))) { throw "invalid" }
    $messageHistoryAssertionReference = [string]$node.messageHistoryAssertionReference
    if ([IO.File]::Exists((Get-InternCredentialFilePath -Reference $messageHistoryAssertionReference))) {
        $messageHistoryAssertionReference = New-InternDeepSeekUnusedPolicyReference "message_history"
    }
    if ([IO.File]::Exists((Get-InternCredentialFilePath -Reference $dataPolicyAssertionReference))) {
        $dataPolicyAssertionReference = New-InternDeepSeekUnusedPolicyReference "model_data_policy"
    }
    $deepSeekReference = [string]$node.modelProcessing.credentialReference
    $hmacReference = [string]$node.hmacCredentialReference
    $deepSeekPath = Get-InternCredentialFilePath -Reference $deepSeekReference
    $hmacPath = Get-InternCredentialFilePath -Reference $hmacReference
    $deepSeekExisted = [IO.File]::Exists($deepSeekPath)
    $hmacExisted = [IO.File]::Exists($hmacPath)
    # This is an initialization/migration command, not an in-place rotation
    # command.  Never overwrite an existing encrypted envelope: doing so before
    # the config switch would create an unrecoverable mixed generation.
    if ($deepSeekExisted -or $hmacExisted) {
        $failureStage = "existing_credentials"
        throw "invalid"
    }

    $failureStage = "local_confirmation"
    Write-Warning "DeepSeek receives pre-sanitized Feishu content, and its public policy describes processing in mainland China."
    $processingPermission = (Read-Host "Step 1/2: type uppercase YES only if your organization permits this processing; press Enter to cancel").Trim()
    if ($processingPermission -cne "YES") { throw "invalid" }
    Write-Warning "DeepSeek's public API has no no-store or ZDR switch; default disk context caching may apply and exact retention is unknown."
    $dataPolicyPermission = (Read-Host "Step 2/2: type uppercase YES only if you accept caching, unknown exact retention, and no public no-store/ZDR guarantee; press Enter to cancel").Trim()
    if ($dataPolicyPermission -cne "YES") { throw "invalid" }

    $failureStage = "local_input"
    $modelChoice = (Read-Host "Model: press Enter (ENTER) or type FLASH for deepseek-v4-flash; type PRO for deepseek-v4-pro").Trim().ToUpperInvariant()
    switch ($modelChoice) {
        "" { $model = "deepseek-v4-flash" }
        "ENTER" { $model = "deepseek-v4-flash" }
        "FLASH" { $model = "deepseek-v4-flash" }
        "PRO" { $model = "deepseek-v4-pro" }
        default { throw "invalid" }
    }
    $apiKeySecure = Read-Host "Enter the DeepSeek API Key (hidden input)" -AsSecureString

    $failureStage = "deepseek_credential_commit"
    if (-not (Write-InternCredentialFromSecureStrings -Reference $deepSeekReference -Kind "deepseek_api_key" `
        -PrimarySecret $apiKeySecure)) { throw "invalid" }

    $failureStage = "hmac_credential_commit"
    $hmacPayload = New-InternCredentialHmacPayload
    if (-not (Write-InternCredentialPayloadObject -Reference $hmacReference -Kind "hmac_key" -Payload $hmacPayload)) { throw "invalid" }

    $failureStage = "config_commit"
    # Replacing this node removes every legacy OpenAI organization, project and
    # retention field. Existing assertion envelopes are never overwritten; when
    # present, the config is switched to a fresh unused local reference.
    $node.messageHistoryAssertionReference = $messageHistoryAssertionReference
    $node.modelProcessing = [pscustomobject][ordered]@{
        enabled = $true
        provider = "deepseek_chat_completions"
        model = $model
        credentialReference = $deepSeekReference
        dataPolicyMode = "deepseek_public_data_policy_accepted"
        dataPolicyAccepted = $true
        groupScopeAcknowledged = $true
        dataPolicyAssertionReference = $dataPolicyAssertionReference
    }
    if (-not (Write-FeishuLocalConfigAtomic $ConfigPath $configRead.value)) { throw "invalid" }
    $configCommitted = $true

    $failureStage = "post_commit_verification"
    $confirmedConfig = Read-FeishuLocalConfig $ConfigPath
    $confirmedDeepSeek = Get-InternCredential -Reference $deepSeekReference
    $confirmedHmac = Get-InternCredential -Reference $hmacReference
    $confirmedModel = $confirmedConfig.value.feishuReadOnlyCollection.modelProcessing
    $confirmedSettings = Get-FeishuReadOnlySettings $confirmedConfig.value (Split-Path -Parent $PSScriptRoot)
    if (-not $confirmedConfig.valid -or [string]$confirmedSettings.status -cne "configured" -or
        [string]$confirmedConfig.value.feishuReadOnlyCollection.messageHistoryAssertionReference -cne $messageHistoryAssertionReference -or
        [string]$confirmedDeepSeek.kind -cne "deepseek_api_key" -or
        [string]$confirmedHmac.kind -cne "hmac_key" -or -not ($confirmedHmac.key -is [byte[]]) -or
        $confirmedHmac.key.Length -lt 32 -or
        [string]$confirmedModel.provider -cne "deepseek_chat_completions" -or
        [string]$confirmedModel.model -cne $model -or
        [string]$confirmedModel.credentialReference -cne $deepSeekReference -or
        [string]$confirmedModel.dataPolicyAssertionReference -cne $dataPolicyAssertionReference -or
        [string]$confirmedModel.dataPolicyMode -cne "deepseek_public_data_policy_accepted" -or
        -not ($confirmedModel.enabled -is [bool]) -or -not [bool]$confirmedModel.enabled -or
        -not ($confirmedModel.dataPolicyAccepted -is [bool]) -or -not [bool]$confirmedModel.dataPolicyAccepted -or
        -not ($confirmedModel.groupScopeAcknowledged -is [bool]) -or -not [bool]$confirmedModel.groupScopeAcknowledged) { throw "invalid" }
    Write-Output "DeepSeek and generated HMAC credentials were stored in DPAPI and the private config binding was verified."
} catch {
    if ($configCommitted -and $null -ne $originalConfig) {
        try {
            if (Write-FeishuLocalConfigAtomic $ConfigPath $originalConfig) {
                $configCommitted = $false
            }
        } catch { }
    }
    if (-not $configCommitted) {
        if (-not $deepSeekExisted -and $null -ne $deepSeekPath -and [IO.File]::Exists($deepSeekPath)) {
            try { [IO.File]::Delete($deepSeekPath) } catch { }
        }
        if (-not $hmacExisted -and $null -ne $hmacPath -and [IO.File]::Exists($hmacPath)) {
            try { [IO.File]::Delete($hmacPath) } catch { }
        }
    }
    [Console]::Error.WriteLine(("DeepSeek/HMAC initialization failed at fixed stage '{0}'; no credential or identifier was printed." -f $failureStage))
    exit 1
} finally {
    if ($null -ne $apiKeySecure) { $apiKeySecure.Dispose() }
    if ($null -ne $hmacPayload) { $hmacPayload.keyBase64 = $null }
    if ($null -ne $confirmedHmac -and $confirmedHmac.key -is [byte[]]) { [Array]::Clear($confirmedHmac.key, 0, $confirmedHmac.key.Length) }
    if ($null -ne $confirmedDeepSeek) { $confirmedDeepSeek.apiKey = $null }
    $apiKeySecure = $null; $modelChoice = $null; $model = $null; $hmacPayload = $null
    $confirmedDeepSeek = $null; $confirmedHmac = $null; $deepSeekPath = $null; $hmacPath = $null
    $processingPermission = $null; $dataPolicyPermission = $null
    $deepSeekReference = $null; $dataPolicyAssertionReference = $null; $messageHistoryAssertionReference = $null; $hmacReference = $null
    $confirmedConfig = $null; $confirmedModel = $null; $confirmedSettings = $null; $configRead = $null; $originalConfig = $null; $node = $null
}
