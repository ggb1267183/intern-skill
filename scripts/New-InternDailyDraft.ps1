param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath,

    [string]$Date = (Get-Date -Format "yyyy-MM-dd"),

    [string]$FeishuRunId = ""
)

$ErrorActionPreference = "Stop"

$internDailyDraftDirectFileInvocation =
    -not [string]::Equals($MyInvocation.InvocationName, ".", [System.StringComparison]::Ordinal) -and
    (-not [string]::Equals($MyInvocation.InvocationName, "&", [System.StringComparison]::Ordinal) -or
     [string]::IsNullOrWhiteSpace([string]$MyInvocation.ScriptName))

try {
    $feishuCommunicationCommonPath = Join-Path $PSScriptRoot "FeishuCommunication.Common.ps1"
    if (-not (Test-Path -LiteralPath $feishuCommunicationCommonPath -PathType Leaf)) {
        throw "Required communication helper is unavailable."
    }
    . $feishuCommunicationCommonPath
    $internCredentialCommonPath = Join-Path $PSScriptRoot "InternCredential.Common.ps1"
    if (-not (Test-Path -LiteralPath $internCredentialCommonPath -PathType Leaf)) {
        throw "Required credential helper is unavailable."
    }
    . $internCredentialCommonPath
    $deepSeekCommunicationCommonPath = Join-Path $PSScriptRoot "DeepSeekCommunicationExtraction.Common.ps1"
    if (-not (Test-Path -LiteralPath $deepSeekCommunicationCommonPath -PathType Leaf)) {
        throw "Required model-output validation helper is unavailable."
    }
    . $deepSeekCommunicationCommonPath
    $feishuReadOnlyCommonPath = Join-Path $PSScriptRoot "FeishuReadOnly.Common.ps1"
    if (-not (Test-Path -LiteralPath $feishuReadOnlyCommonPath -PathType Leaf)) {
        throw "Required read-only collection helper is unavailable."
    }
    . $feishuReadOnlyCommonPath
    $feishuEventSettingsCommonPath = Join-Path $PSScriptRoot "FeishuEventSettings.Common.ps1"
    if (-not (Test-Path -LiteralPath $feishuEventSettingsCommonPath -PathType Leaf)) {
        throw "Required Feishu event settings helper is unavailable."
    }
    . $feishuEventSettingsCommonPath
    $feishuEventStateCommonPath = Join-Path $PSScriptRoot "FeishuEventState.Common.ps1"
    if (-not (Test-Path -LiteralPath $feishuEventStateCommonPath -PathType Leaf)) {
        throw "Required Feishu event state helper is unavailable."
    }
    . $feishuEventStateCommonPath
    if (-not [string]::IsNullOrWhiteSpace($FeishuRunId) -and $FeishuRunId -cnotmatch '^[0-9a-f]{64}$') {
        throw "Feishu handoff is invalid."
    }

    $internDailyDraftModuleRoot = Join-Path $PSScriptRoot "InternDailyDraft"
    foreach ($internDailyDraftModuleName in @(
        "Core.ps1",
        "Reliability.ps1",
        "Evaluation.ps1",
        "EventWorkstream.ps1",
        "Rendering.ps1",
        "Invoke.ps1"
    )) {
        $internDailyDraftModulePath = Join-Path $internDailyDraftModuleRoot $internDailyDraftModuleName
        if (-not (Test-Path -LiteralPath $internDailyDraftModulePath -PathType Leaf)) {
            throw "Required daily draft module is unavailable."
        }
        . $internDailyDraftModulePath
    }

    Invoke-InternDailyDraft `
        -ConfigPath $ConfigPath `
        -Date $Date `
        -FeishuRunId $FeishuRunId `
        -GeneratorScriptRoot $PSScriptRoot
} catch {
    if ($internDailyDraftDirectFileInvocation) {
        [Console]::Error.WriteLine("Intern daily draft generation failed.")
        exit 1
    }
    throw
}
