param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath
)

$ErrorActionPreference = "Stop"

$feishuCommunicationCommonPath = Join-Path $PSScriptRoot "FeishuCommunication.Common.ps1"
if (-not (Test-Path -LiteralPath $feishuCommunicationCommonPath -PathType Leaf)) {
    if ($MyInvocation.InvocationName -ne '.') {
        [Console]::Error.WriteLine("录入失败；本地辅助组件不可用。未写入新的沟通记录。")
        exit 1
    }
    return
}
. $feishuCommunicationCommonPath

function New-FeishuAssistantResult {
    param(
        [ValidateSet("Success", "Error", "Cancelled")]
        [string]$Status,
        [string]$Code
    )

    $exitCode = switch ($Status) {
        "Success" { 0 }
        "Cancelled" { 2 }
        default { 1 }
    }
    return [pscustomobject]@{
        status = $Status
        exitCode = $exitCode
        code = $Code
    }
}

function Read-FeishuAssistantInput {
    param(
        [scriptblock]$ReadValue,
        [string]$Field,
        [string]$Prompt
    )

    try {
        $values = @(& $ReadValue $Field $Prompt)
    } catch {
        return [pscustomobject]@{ available = $false; value = "" }
    }
    if ($values.Count -ne 1 -or $null -eq $values[0]) {
        return [pscustomobject]@{ available = $false; value = "" }
    }
    return [pscustomobject]@{ available = $true; value = [string]$values[0] }
}

function Read-FeishuAssistantChoice {
    param(
        [scriptblock]$ReadValue,
        [string]$Field,
        [string]$Prompt,
        [string[]]$AllowedValues,
        [bool]$AllowEmpty = $false,
        [string]$EmptyValue = ""
    )

    $currentPrompt = $Prompt
    while ($true) {
        $inputResult = Read-FeishuAssistantInput $ReadValue $Field $currentPrompt
        if (-not $inputResult.available) {
            return [pscustomobject]@{ cancelled = $true; value = "" }
        }
        $value = $inputResult.value.Trim()
        if ([string]::IsNullOrWhiteSpace($value)) {
            if ($AllowEmpty) {
                return [pscustomobject]@{ cancelled = $false; value = $EmptyValue }
            }
            return [pscustomobject]@{ cancelled = $true; value = "" }
        }
        if ($value -ieq "q") {
            return [pscustomobject]@{ cancelled = $true; value = "" }
        }
        if ($AllowedValues -ccontains $value) {
            return [pscustomobject]@{ cancelled = $false; value = $value }
        }
        $currentPrompt = "输入无效，请按提示选择，或输入 q 取消"
    }
}

function Read-FeishuAssistantSummary {
    param([scriptblock]$ReadValue)

    $prompt = "请输入 1-200 字符的单行安全摘要，或输入 q 取消"
    while ($true) {
        $inputResult = Read-FeishuAssistantInput $ReadValue "safeSummary" $prompt
        if (-not $inputResult.available) {
            return [pscustomobject]@{ cancelled = $true; value = "" }
        }
        $value = $inputResult.value
        if ([string]::IsNullOrWhiteSpace($value) -or $value.Trim() -ieq "q") {
            return [pscustomobject]@{ cancelled = $true; value = "" }
        }
        $validation = Test-FeishuSafeSummary $value
        if ($validation.status -eq "valid") {
            return [pscustomobject]@{ cancelled = $false; value = $validation.value }
        }
        if ($validation.status -eq "sensitive") {
            $prompt = "摘要可能包含受保护信息（类别：$($validation.category)），请改写，或输入 q 取消"
        } else {
            $prompt = "摘要格式无效，请改写为 1-200 字符单行文本，或输入 q 取消"
        }
    }
}

function Invoke-AddFeishuCommunication {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,
        [Parameter(Mandatory = $true)]
        [scriptblock]$ReadValue,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Confirm,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Clock,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Guid
    )

    try {
        $configRead = Read-FeishuLocalConfig $ConfigPath
        if (-not $configRead.valid) {
            return New-FeishuAssistantResult "Error" "configuration"
        }
        $config = $configRead.value
    } catch {
        return New-FeishuAssistantResult "Error" "configuration"
    }

    $repositoryRoot = Split-Path -Parent $PSScriptRoot
    try {
        $settings = Get-FeishuCommunicationSettings $config $repositoryRoot
    } catch {
        return New-FeishuAssistantResult "Error" "setup"
    }
    if ($settings.status -ne "configured" -or
        -not (Test-Path -LiteralPath $settings.recordsDirectory -PathType Container)) {
        return New-FeishuAssistantResult "Error" "setup"
    }

    $role = Read-FeishuAssistantChoice `
        -ReadValue $ReadValue `
        -Field "counterpartyRole" `
        -Prompt "沟通对象角色（mentor / peer，q 取消）" `
        -AllowedValues @(Get-FeishuCommunicationRoles)
    if ($role.cancelled) {
        return New-FeishuAssistantResult "Cancelled" "input"
    }

    $communicationType = Read-FeishuAssistantChoice `
        -ReadValue $ReadValue `
        -Field "communicationType" `
        -Prompt "沟通类型（technical_discussion / collaboration / requirement_confirmation / conclusion_confirmation，q 取消）" `
        -AllowedValues @(Get-FeishuCommunicationTypes)
    if ($communicationType.cancelled) {
        return New-FeishuAssistantResult "Cancelled" "input"
    }

    $summary = Read-FeishuAssistantSummary $ReadValue
    if ($summary.cancelled) {
        return New-FeishuAssistantResult "Cancelled" "input"
    }

    $outcome = Read-FeishuAssistantChoice `
        -ReadValue $ReadValue `
        -Field "outcome" `
        -Prompt "沟通结果（discussed / confirmed / pending / blocked，q 取消）" `
        -AllowedValues @(Get-FeishuCommunicationOutcomes)
    if ($outcome.cancelled) {
        return New-FeishuAssistantResult "Cancelled" "input"
    }

    $scope = Read-FeishuAssistantChoice `
        -ReadValue $ReadValue `
        -Field "scope" `
        -Prompt "范围（engineering / mixed / private；直接回车默认 mixed；q 取消）" `
        -AllowedValues @(Get-FeishuCommunicationScopes) `
        -AllowEmpty $true `
        -EmptyValue "mixed"
    if ($scope.cancelled -or $scope.value -eq "private") {
        return New-FeishuAssistantResult "Cancelled" "privacy"
    }

    try {
        $confirmValues = @(& $Confirm "confirm" "确认写入一条本地私有沟通记录？[y/N]")
    } catch {
        return New-FeishuAssistantResult "Cancelled" "confirmation"
    }
    if ($confirmValues.Count -ne 1 -or -not ($confirmValues[0] -is [bool]) -or -not [bool]$confirmValues[0]) {
        return New-FeishuAssistantResult "Cancelled" "confirmation"
    }

    try {
        $clockValues = @(& $Clock)
        if ($clockValues.Count -ne 1) {
            return New-FeishuAssistantResult "Error" "clock"
        }
        if ($clockValues[0] -is [DateTimeOffset]) {
            $utcInstant = ([DateTimeOffset]$clockValues[0]).ToUniversalTime()
        } elseif ($clockValues[0] -is [datetime] -and ([datetime]$clockValues[0]).Kind -ne [DateTimeKind]::Unspecified) {
            $utcInstant = [DateTimeOffset]([datetime]$clockValues[0]).ToUniversalTime()
        } else {
            return New-FeishuAssistantResult "Error" "clock"
        }
        $localInstant = [System.TimeZoneInfo]::ConvertTime($utcInstant, $settings.timeZone)
        $recordId = New-FeishuCommunicationRecordId $Guid
        $record = ConvertTo-FeishuRecordObject `
            -RecordId $recordId `
            -OccurredAt $localInstant `
            -CounterpartyRole $role.value `
            -CommunicationType $communicationType.value `
            -SafeSummary $summary.value `
            -Outcome $outcome.value `
            -Scope $scope.value
        $localDate = $localInstant.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
        $recordPath = Get-FeishuRecordPath $settings.recordsDirectory $localDate
    } catch {
        return New-FeishuAssistantResult "Error" "record"
    }

    $writeResult = Write-FeishuCommunicationRecordLocked `
        -RecordPath $recordPath `
        -RecordsDirectory $settings.recordsDirectory `
        -Record $record
    if (-not $writeResult.success) {
        return New-FeishuAssistantResult "Error" "write"
    }
    return New-FeishuAssistantResult "Success" "success"
}

function Invoke-AddFeishuCommunicationCli {
    param([string]$ConfigPath)

    [Console]::Out.WriteLine("交互终端中的摘要通过 Read-Host 输入，不进入普通 PSReadLine 命令历史；终端转录或审计仍可能记录输入。")
    $readValue = {
        param($Field, $Prompt)
        if ([string]::Equals([string]$Field, "safeSummary", [System.StringComparison]::Ordinal) -and
            [Console]::IsInputRedirected) {
            $originalOut = [Console]::Out
            try {
                [Console]::SetOut([System.IO.TextWriter]::Null)
                return Read-Host -Prompt $Prompt
            } finally {
                [Console]::SetOut($originalOut)
            }
        }
        return Read-Host -Prompt $Prompt
    }
    $confirm = {
        param($Field, $Prompt)
        $answer = Read-Host -Prompt $Prompt
        if ($null -eq $answer) {
            return $false
        }
        return ([string]$answer).Trim() -ieq "y"
    }
    $clock = { return [DateTimeOffset]::UtcNow }
    $guidProvider = { return [guid]::NewGuid() }

    try {
        $result = Invoke-AddFeishuCommunication `
            -ConfigPath $ConfigPath `
            -ReadValue $readValue `
            -Confirm $confirm `
            -Clock $clock `
            -Guid $guidProvider
    } catch {
        $result = New-FeishuAssistantResult "Error" "unexpected"
    }

    switch ($result.status) {
        "Success" {
            [Console]::Out.WriteLine("本地沟通记录已写入。")
        }
        "Cancelled" {
            [Console]::Out.WriteLine("已取消，未写入本地沟通记录。")
        }
        default {
            [Console]::Error.WriteLine("录入失败；请检查本地设置、目录状态或记录文件。未写入新的沟通记录。")
        }
    }
    return [int]$result.exitCode
}

if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = Invoke-AddFeishuCommunicationCli -ConfigPath $ConfigPath
    exit $exitCode
}
