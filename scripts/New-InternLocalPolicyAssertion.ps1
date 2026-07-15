[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [Parameter(Mandatory = $true)][ValidateSet("message_history", "model_data_policy")][string]$AssertionType,
    [string]$Reference = "",
    [ValidateRange(1, 24)][int]$ValidHours = 8,
    [switch]$Force
)

$ErrorActionPreference = "Stop"
$script:InternLocalPolicyAssertionRoot = $PSScriptRoot
foreach ($name in @("FeishuCommunication.Common.ps1", "InternCredential.Common.ps1", "FeishuReadOnly.Common.ps1")) {
    . (Join-Path $PSScriptRoot $name)
}

function Get-InternLocalPolicyIssuer {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $sid = [string]$identity.User.Value
        $bytes = (New-Object System.Text.UTF8Encoding($false, $true)).GetBytes($sid)
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = (($algorithm.ComputeHash($bytes) | ForEach-Object { $_.ToString("x2") }) -join "") }
        finally { $algorithm.Dispose(); [Array]::Clear($bytes, 0, $bytes.Length) }
        return "windows_sid_sha256:$hash"
    } finally {
        $identity.Dispose()
    }
}

function New-InternLocalPolicyAssertionObject {
    param(
        [object]$Config,
        [object]$Settings,
        [object]$FeishuCredential,
        [object]$ModelCredential,
        [string]$Type,
        [string]$Issuer,
        [DateTimeOffset]$Now,
        [int]$Hours
    )

    $common = [ordered]@{
        kind = "local_policy_assertion"
        schemaVersion = 2
        assertionType = $Type
        authority = "local_operator_attestation"
        issuer = $Issuer
        source = "interactive_local_operator"
        integrity = "windows_dpapi_current_user"
        assertionId = [guid]::NewGuid().ToString("N")
        configHash = Get-FeishuReadOnlyCanonicalHash $Config
        issuedAt = $Now.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        validFrom = $Now.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        validUntil = $Now.ToUniversalTime().AddHours($Hours).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Type -ceq "message_history") {
        $common.feishuCredentialInstanceId = [string]$FeishuCredential.credentialInstanceId
        $common.feishuUserOpenId = [string]$FeishuCredential.userOpenId
        $common.feishuTenantKey = [string]$FeishuCredential.tenantKey
        $common.feishuAppId = [string]$FeishuCredential.clientId
        $common.scopeHash = Get-FeishuReadOnlyCanonicalHash @($FeishuCredential.scopes)
        $common.permissionScope = "user_visible_and_app_readable_chat_history"
    } else {
        $common.modelCredentialInstanceId = [string]$ModelCredential.credentialInstanceId
        $common.provider = [string]$Settings.modelProvider
        $common.model = [string]$Settings.model
        $common.dataPolicyMode = [string]$Settings.dataPolicyMode
        $common.jsonOutputSupported = $true
        $common.strictSchemaValidatedLocally = $true
        $common.toolsDisabled = $true
        $common.thinkingDisabled = $true
        $common.streamDisabled = $true
        $common.contextCachingAccepted = $true
        $common.exactRetentionUnknownAccepted = $true
        $common.noStoreUnavailableAccepted = $true
        $common.capabilityEvidence = "operator_reviewed_deepseek_public_contract"
    }
    return [pscustomobject]$common
}

function Invoke-NewInternLocalPolicyAssertion {
    param(
        [string]$LocalConfigPath,
        [string]$Type,
        [string]$LocalReference,
        [int]$Hours,
        [bool]$Replace,
        [scriptblock]$Clock = { [DateTimeOffset]::UtcNow },
        [scriptblock]$ConfirmationReader = { Read-Host "此声明仅代表当前本地操作者，不证明组织批准。输入 YES 继续" },
        [scriptblock]$ConfigReader = { param($Path); Read-FeishuLocalConfig $Path },
        [scriptblock]$SettingsProvider = { param($Config); Get-FeishuReadOnlySettings $Config (Split-Path -Parent $script:InternLocalPolicyAssertionRoot) },
        [scriptblock]$CredentialReader = { param($Reference); Get-InternCredential -Reference $Reference },
        [scriptblock]$IssuerProvider = { Get-InternLocalPolicyIssuer },
        [scriptblock]$AssertionWriter = { param($Reference, $Payload, $Force); Write-InternCredentialPayloadObject -Reference $Reference -Kind "local_policy_assertion" -Payload $Payload -Force:$Force }
    )

    $configReadValues = @(& $ConfigReader $LocalConfigPath)
    if ($configReadValues.Count -ne 1) { throw "invalid" }
    $configRead = $configReadValues[0]
    if (-not $configRead.valid) { throw "invalid" }
    $settingsValues = @(& $SettingsProvider $configRead.value)
    if ($settingsValues.Count -ne 1) { throw "invalid" }
    $settings = $settingsValues[0]
    if ([string]$settings.status -cne "configured") { throw "invalid" }
    $expectedReference = $(if ($Type -ceq "message_history") {
        [string]$settings.messageHistoryAssertionReference
    } else {
        [string]$settings.modelDataPolicyAssertionReference
    })
    if ([string]::IsNullOrWhiteSpace($LocalReference)) { $LocalReference = $expectedReference }
    if (-not (Test-InternCredentialReference $LocalReference) -or
        [string]::IsNullOrWhiteSpace($expectedReference) -or $LocalReference -cne $expectedReference) { throw "invalid" }
    $feishuValues = @(& $CredentialReader ([string]$settings.credentialReference))
    $modelCredentialValues = @(& $CredentialReader ([string]$settings.modelCredentialReference))
    if ($feishuValues.Count -ne 1 -or $modelCredentialValues.Count -ne 1) { throw "invalid" }
    $feishu = $feishuValues[0]
    $modelCredential = $modelCredentialValues[0]
    if (-not ($feishu.generation -is [int]) -or [int]$feishu.generation -lt 1) { throw "invalid" }
    $clockValues = @(& $Clock)
    if ($clockValues.Count -ne 1 -or -not ($clockValues[0] -is [DateTimeOffset])) { throw "invalid" }
    $confirmValues = @(& $ConfirmationReader)
    if ($confirmValues.Count -ne 1 -or -not ($confirmValues[0] -is [string]) -or [string]$confirmValues[0] -cne "YES") {
        return $false
    }
    $issuerValues = @(& $IssuerProvider)
    if ($issuerValues.Count -ne 1 -or -not ($issuerValues[0] -is [string])) { throw "invalid" }
    $assertion = New-InternLocalPolicyAssertionObject $configRead.value $settings $feishu $modelCredential $Type ([string]$issuerValues[0]) ([DateTimeOffset]$clockValues[0]) $Hours
    if (-not (Test-FeishuReadOnlyLocalPolicyAssertion $assertion $Type (Get-FeishuReadOnlyCanonicalHash $configRead.value) $settings $feishu $modelCredential ([DateTimeOffset]$clockValues[0]))) {
        throw "invalid"
    }
    $writeValues = @(& $AssertionWriter $LocalReference $assertion $Replace)
    return [bool]($writeValues.Count -eq 1 -and $writeValues[0] -is [bool] -and [bool]$writeValues[0])
}

if ($MyInvocation.InvocationName -ne ".") {
    try {
        if ([Console]::IsInputRedirected) { throw "invalid" }
        if (-not (Invoke-NewInternLocalPolicyAssertion $ConfigPath $AssertionType $Reference $ValidHours ([bool]$Force))) {
            [Console]::Error.WriteLine("本地策略声明未创建。")
            exit 2
        }
        [Console]::Out.WriteLine("本地策略声明已安全保存；它不证明组织批准。")
        exit 0
    } catch {
        [Console]::Error.WriteLine("本地策略声明创建失败；未输出任何主体、配置或凭据值。")
        exit 1
    }
}
