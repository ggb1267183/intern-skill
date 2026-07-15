$ErrorActionPreference = "Stop"
$script:Passed = 0
$script:Failed = 0

function Assert-True { param([bool]$Value, [string]$Message); if (-not $Value) { throw $Message } }
function Assert-False { param([bool]$Value, [string]$Message); if ($Value) { throw $Message } }
function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)
    if (-not [object]::Equals($Expected, $Actual)) { throw "$Message Expected=[$Expected] Actual=[$Actual]" }
}
function Invoke-Case {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body; $script:Passed++; Write-Host "[PASS] $Name" }
    catch { $script:Failed++; Write-Host "[FAIL] $Name"; Write-Host "       $($_.Exception.Message)" }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$scriptsRoot = Join-Path $repositoryRoot "scripts"
foreach ($name in @(
    "FeishuCommunication.Common.ps1",
    "InternCredential.Common.ps1",
    "FeishuReadOnly.Common.ps1",
    "FeishuOAuth.Common.ps1",
    "FeishuEventSettings.Common.ps1"
)) {
    . (Join-Path $scriptsRoot $name)
}

$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("intern-skill-event-settings-" + [guid]::NewGuid().ToString("N"))
[void][IO.Directory]::CreateDirectory($testRoot)

function New-TestEventConfig {
    param(
        [string]$CaseRoot,
        [bool]$MainEnabled = $true,
        [AllowNull()][object]$EventNode = $null,
        [bool]$IncludeEventNode = $true
    )

    $stateDirectory = Join-Path $CaseRoot "state"
    [void][IO.Directory]::CreateDirectory($stateDirectory)
    $value = [pscustomobject][ordered]@{
        timezone = "Asia/Shanghai"
        outputDirectory = (Join-Path $CaseRoot "output")
        gitRepositories = @()
        feishuReadOnlyCollection = [pscustomobject][ordered]@{
            enabled = $MainEnabled
            schedule = [pscustomobject][ordered]@{
                enabled = $false
                localTime = "18:00"
                timezone = "Asia/Shanghai"
                dateMode = "same_day"
            }
            identityMode = "user"
            identityBinding = [pscustomobject][ordered]@{
                expectedAppId = "cli_fixture_app"
                requiredScopes = [string[]]@(
                    "im:chat:read",
                    "im:message.group_msg:get_as_user",
                    "im:message.p2p_msg:get_as_user",
                    "im:message:readonly",
                    "offline_access"
                )
            }
            directChats = @()
            groupScope = "authorized_user_visible_groups"
            groupCoverageMode = "event_subscription_topic_index"
            groupScopeAcknowledged = $true
            messageHistoryAsserted = $true
            messageHistoryAssertionReference = "fixture-history-assertion"
            excludedChatIds = @()
            sensitiveAliases = @()
            credentialProvider = "windows_dpapi_file"
            credentialReference = "fixture-feishu"
            hmacCredentialReference = "fixture-hmac"
            modelProcessing = [pscustomobject][ordered]@{
                enabled = $true
                provider = "deepseek_chat_completions"
                model = "deepseek-v4-flash"
                credentialReference = "fixture-deepseek"
                dataPolicyMode = "deepseek_public_data_policy_accepted"
                dataPolicyAccepted = $true
                groupScopeAcknowledged = $true
                dataPolicyAssertionReference = "fixture-model-policy"
            }
            stateDirectory = $stateDirectory
            limits = [pscustomobject][ordered]@{
                maxPages = 50
                maxMessages = 200
                maxBatchBytes = 32768
                maxModelTokens = 1024
                maxModelBatches = 20
                maxRetries = 2
                maxRuntimeSeconds = 600
            }
        }
    }
    if ($IncludeEventNode) {
        if ($null -eq $EventNode) { $EventNode = New-FeishuEventReceiverNode -Enabled $false }
        $value | Add-Member -NotePropertyName "feishuEventReceiver" -NotePropertyValue $EventNode
    }
    return ($value | ConvertTo-Json -Depth 32 | ConvertFrom-Json)
}

try {
    Invoke-Case "disabled defaults use the exact independent schema" {
        $caseRoot = Join-Path $testRoot "disabled"
        $config = New-TestEventConfig $caseRoot
        $settings = Get-FeishuEventReceiverSettings $config $repositoryRoot
        Assert-Equal "disabled" ([string]$settings.status) "The exact disabled node was rejected."
        Assert-False ([bool]$settings.enabled) "The disabled node became enabled."
        Assert-Equal "official_node_sdk_long_connection" ([string]$settings.transport) "Transport changed."
        Assert-Equal "@larksuiteoapi/node-sdk" ([string]$settings.sdkPackage) "SDK package changed."
        Assert-Equal "1.70.0" ([string]$settings.sdkVersion) "SDK version changed."
        Assert-Equal "im.message.recalled_v1|im.message.receive_v1" (@($settings.events) -join "|") "Event order changed."
        Assert-Equal "im:message.group_msg|im:message:readonly" (@($settings.requiredApplicationScopes) -join "|") "Application scope order changed."
        Assert-Equal 256 ([int]$settings.queueCapacity) "Queue capacity changed."
        Assert-Equal "continuous_from_ready_no_backfill" ([string]$settings.coverageMode) "Coverage contract changed."
        Assert-Equal "daily_poll_reconciliation" ([string]$settings.editCoverage) "Edit coverage changed."
    }

    Invoke-Case "missing extra and non-exact fields fail closed" {
        $caseRoot = Join-Path $testRoot "strict"
        $missing = New-FeishuEventReceiverNode -Enabled $false
        $missing.PSObject.Properties.Remove("sdkVersion")
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $missing) $repositoryRoot).status) "A missing field was accepted."

        $extra = New-FeishuEventReceiverNode -Enabled $false
        $extra | Add-Member -NotePropertyName "endpoint" -NotePropertyValue "https://example.invalid"
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $extra) $repositoryRoot).status) "An extra field was accepted."

        $wrongVersion = New-FeishuEventReceiverNode -Enabled $false
        $wrongVersion.sdkVersion = "latest"
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $wrongVersion) $repositoryRoot).status) "A floating SDK version was accepted."

        $swappedEvents = New-FeishuEventReceiverNode -Enabled $false
        $swappedEvents.events = [string[]]@("im.message.receive_v1", "im.message.recalled_v1")
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $swappedEvents) $repositoryRoot).status) "Non-Ordinal event order was accepted."

        $stringQueue = New-FeishuEventReceiverNode -Enabled $false
        $stringQueue.queueCapacity = "256"
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $stringQueue) $repositoryRoot).status) "A string queue capacity was accepted."
    }

    Invoke-Case "application scopes reject writes and stay separate from user OAuth scopes" {
        $caseRoot = Join-Path $testRoot "scopes"
        $enabled = New-FeishuEventReceiverNode -Enabled $true
        $validConfig = New-TestEventConfig $caseRoot -EventNode $enabled
        Assert-Equal "configured" ([string](Get-FeishuEventReceiverSettings $validConfig $repositoryRoot).status) "The exact app and user scope split was rejected."
        Assert-False (@($validConfig.feishuEventReceiver.requiredApplicationScopes) -contains "offline_access") "A user OAuth scope entered the app grant set."
        Assert-False (@($validConfig.feishuReadOnlyCollection.identityBinding.requiredScopes) -contains "im:message.group_msg") "An app-only scope entered the user OAuth set."

        $writeScope = New-FeishuEventReceiverNode -Enabled $true
        $writeScope.requiredApplicationScopes = [string[]]@("im:message.group_msg", "im:message:readonly", "im:message:send_as_bot")
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $writeScope) $repositoryRoot).status) "A write scope was accepted."

        $userScopes = New-FeishuEventReceiverNode -Enabled $true
        $userScopes.requiredApplicationScopes = [string[]]@("im:message.group_msg:get_as_user", "im:message:readonly")
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $userScopes) $repositoryRoot).status) "A user-identity group scope was accepted as an app grant."

        $mixedMain = New-TestEventConfig $caseRoot -EventNode (New-FeishuEventReceiverNode -Enabled $true)
        $mixedMain.feishuReadOnlyCollection.identityBinding.requiredScopes = [string[]]@(
            "im:chat:read", "im:message.group_msg", "im:message.group_msg:get_as_user",
            "im:message.p2p_msg:get_as_user", "im:message:readonly", "offline_access"
        )
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings $mixedMain $repositoryRoot).status) "The main user scope parser accepted an app-only grant."
    }

    Invoke-Case "enabled mode requires four acknowledgements and configured polling settings" {
        $caseRoot = Join-Path $testRoot "gates"
        foreach ($name in @("botCapabilityAcknowledged", "longConnectionSelected", "eventsPublished", "adminApprovalAcknowledged")) {
            $node = New-FeishuEventReceiverNode -Enabled $true
            $node.$name = $false
            Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings (New-TestEventConfig $caseRoot -EventNode $node) $repositoryRoot).status) ("A false acknowledgement was accepted: " + $name)
        }
        $disabledMain = New-TestEventConfig $caseRoot -MainEnabled $false -EventNode (New-FeishuEventReceiverNode -Enabled $true)
        Assert-Equal "misconfigured" ([string](Get-FeishuEventReceiverSettings $disabledMain $repositoryRoot).status) "Event reception was configured while polling settings were disabled."
    }

    Invoke-Case "transaction commits atomically and rejects a second enable" {
        $caseRoot = Join-Path $testRoot "transaction-success"
        [void][IO.Directory]::CreateDirectory($caseRoot)
        $configPath = Join-Path $caseRoot "config.local.json"
        $config = New-TestEventConfig $caseRoot -IncludeEventNode $false
        [IO.File]::WriteAllText($configPath, (($config | ConvertTo-Json -Depth 32) + "`n"), (New-Object Text.UTF8Encoding($false, $true)))
        $result = Enable-FeishuEventReceiverConfigTransactional $configPath $repositoryRoot
        Assert-True ([bool]$result.success) "The real atomic configuration transaction failed."
        $confirmed = Read-FeishuLocalConfig $configPath
        Assert-True ([bool]$confirmed.valid) "The committed config is unreadable."
        Assert-Equal "configured" ([string](Get-FeishuEventReceiverSettings $confirmed.value $repositoryRoot).status) "The committed event node is not configured."
        Assert-Equal 0 @((Get-ChildItem -LiteralPath $caseRoot -Force -File | Where-Object { $_.Name -ne "config.local.json" })).Count "Atomic commit left temporary files."

        $before = [IO.File]::ReadAllText($configPath)
        $again = Enable-FeishuEventReceiverConfigTransactional $configPath $repositoryRoot
        Assert-False ([bool]$again.success) "An already-enabled node was overwritten."
        Assert-Equal "already_enabled" ([string]$again.stage) "Already-enabled rejection used the wrong fixed stage."
        Assert-Equal $before ([IO.File]::ReadAllText($configPath)) "Already-enabled rejection changed the config."
    }

    Invoke-Case "post-commit verification failure restores the original config" {
        $caseRoot = Join-Path $testRoot "transaction-rollback"
        $memory = New-TestEventConfig $caseRoot -IncludeEventNode $false
        $readerCount = [pscustomobject]@{ value = 0 }
        $writerCount = [pscustomobject]@{ value = 0 }
        $reader = {
            param($IgnoredPath)
            $readerCount.value++
            if ($readerCount.value -eq 2) { return [pscustomobject]@{ valid = $false; value = $null } }
            return [pscustomobject]@{ valid = $true; value = ($memory | ConvertTo-Json -Depth 32 | ConvertFrom-Json) }
        }.GetNewClosure()
        $writer = {
            param($IgnoredPath, $Value)
            $writerCount.value++
            $memory = $Value | ConvertTo-Json -Depth 32 | ConvertFrom-Json
            return $true
        }.GetNewClosure()
        $result = Enable-FeishuEventReceiverConfigTransactional "config.local.json" $repositoryRoot $reader $writer
        Assert-False ([bool]$result.success) "A failed post-commit check reported success."
        Assert-Equal "post_commit_verification" ([string]$result.stage) "The failure stage changed."
        Assert-True ([bool]$result.rolledBack) "The original config was not restored."
        Assert-Equal 2 ([int]$writerCount.value) "The transaction did not perform exactly one commit and one rollback."
        Assert-True ($null -eq $memory.PSObject.Properties["feishuEventReceiver"]) "Rollback retained the enabled event node."
    }

    Invoke-Case "initializer public CLI accepts only ConfigPath and failure output leaks no path or identifier" {
        $initializerPath = Join-Path $scriptsRoot "Initialize-FeishuEventReceiver.ps1"
        $tokens = $null; $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($initializerPath, [ref]$tokens, [ref]$errors)
        Assert-Equal 0 @($errors).Count "Initializer AST has parse errors."
        $parameters = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        Assert-Equal "ConfigPath" ($parameters -join "|") "Initializer exposes a caller-controlled override."
        $source = [IO.File]::ReadAllText($initializerPath)
        Assert-True ($source.Contains("Rebuild both local policy assertions before collection.")) "Success output no longer requires both policy assertions to be rebuilt."

        $privateName = "private-secret-cli_fixture_app.json"
        $privatePath = Join-Path $testRoot $privateName
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = "powershell.exe"
        $start.Arguments = ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -ConfigPath "{1}"' -f $initializerPath, $privatePath)
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($start)
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        Assert-True ($process.ExitCode -ne 0) "Invalid CLI invocation unexpectedly succeeded."
        $combined = $stdout + "`n" + $stderr
        Assert-False ($combined.Contains($privateName)) "CLI output leaked the supplied private filename."
        Assert-False ($combined.Contains($testRoot)) "CLI output leaked the supplied private path."
        Assert-False ($combined.Contains("cli_fixture_app")) "CLI output leaked an identifier-like value."
        Assert-False ($combined.Contains($initializerPath)) "CLI output leaked the script path."
    }
} finally {
    if ([IO.Directory]::Exists($testRoot)) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}

Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) { exit 1 }
