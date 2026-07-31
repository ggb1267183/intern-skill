[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ConfigPath
)

$ErrorActionPreference = "Stop"
foreach ($name in @(
    "FeishuCommunication.Common.ps1",
    "InternCredential.Common.ps1",
    "FeishuReadOnly.Common.ps1",
    "FeishuOAuth.Common.ps1",
    "FeishuEventSettings.Common.ps1"
)) {
    . (Join-Path $PSScriptRoot $name)
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    [IO.Path]::GetFileName($ConfigPath) -cne "config.local.json") {
    [Console]::Error.WriteLine("Feishu event receiver initialization parameters or runtime are invalid.")
    exit 1
}
try {
    if ([Console]::IsInputRedirected) { throw "invalid" }
} catch {
    [Console]::Error.WriteLine("Feishu event receiver initialization must run in a local interactive terminal.")
    exit 1
}

$failureStage = "config"
$answers = New-Object System.Collections.Generic.List[string]
try {
    $configRead = Read-FeishuLocalConfig $ConfigPath
    if (-not $configRead.valid -or $null -eq $configRead.value -or
        [string](Get-FeishuReadOnlySettings -Config $configRead.value -RepositoryRoot (Split-Path -Parent $PSScriptRoot)).status -cne "configured") {
        throw "invalid"
    }
    $existingProperty = $configRead.value.PSObject.Properties["feishuEventReceiver"]
    if ($null -ne $existingProperty) {
        $existing = Get-FeishuEventReceiverSettings -Config $configRead.value -RepositoryRoot (Split-Path -Parent $PSScriptRoot)
        if ([bool]$existing.enabled) {
            $failureStage = "already_enabled"
            throw "invalid"
        }
        if ([string]$existing.status -cne "disabled") {
            throw "invalid"
        }
    }

    Write-Warning "This enables the official Feishu Node SDK long connection for two read-only message events. No identifier or secret will be displayed."
    $failureStage = "local_confirmation"
    [void]$answers.Add((Read-Host "Step 1/4: type uppercase YES only if the Feishu app bot capability is enabled").Trim())
    [void]$answers.Add((Read-Host "Step 2/4: type uppercase YES to select the official Node SDK long connection").Trim())
    [void]$answers.Add((Read-Host "Step 3/4: type uppercase YES only after both required message events are published").Trim())
    [void]$answers.Add((Read-Host "Step 4/4: type uppercase YES only after required application permissions have administrator approval").Trim())
    foreach ($answer in $answers) {
        if ([string]$answer -cne "YES") { throw "invalid" }
    }

    $failureStage = "config_transaction"
    $transaction = Enable-FeishuEventReceiverConfigTransactional `
        -ConfigPath $ConfigPath `
        -RepositoryRoot (Split-Path -Parent $PSScriptRoot)
    if (-not $transaction.success) {
        $failureStage = [string]$transaction.stage
        throw "invalid"
    }
    Write-Output "Feishu event receiver configuration was enabled. Rebuild both local policy assertions before collection."
} catch {
    [Console]::Error.WriteLine(("Feishu event receiver initialization failed at fixed stage '{0}'; no secret, identifier, or path was printed." -f $failureStage))
    exit 1
} finally {
    for ($index = 0; $index -lt $answers.Count; $index++) { $answers[$index] = "" }
    $answers.Clear()
    $configRead = $null; $existing = $null; $existingProperty = $null; $transaction = $null
}
