[CmdletBinding()]
param(
    [string]$ConfigPath = "",
    [switch]$Apply
)

$ErrorActionPreference = "Stop"
$script:InternDailyScheduleScriptRoot = $PSScriptRoot

function Read-InternDailyScheduleConfiguration {
    param([string]$PathValue)

    $commonPath = Join-Path $script:InternDailyScheduleScriptRoot "FeishuCommunication.Common.ps1"
    if (-not (Test-Path -LiteralPath $commonPath -PathType Leaf)) {
        return [pscustomobject]@{ valid = $false; path = ""; value = $null }
    }

    . $commonPath
    $resolved = Resolve-FeishuLocalConfigPath $PathValue
    if (-not $resolved.valid) {
        return [pscustomobject]@{ valid = $false; path = ""; value = $null }
    }
    $read = Read-FeishuLocalConfig $resolved.path
    if (-not $read.valid) {
        return [pscustomobject]@{ valid = $false; path = ""; value = $null }
    }
    return [pscustomobject]@{ valid = $true; path = $resolved.path; value = $read.value }
}

function Assert-InternDailyScheduleConfiguration {
    param([object]$Config)

    if ($null -eq $Config) {
        throw "The daily schedule configuration is invalid."
    }

    $collectionProperty = $Config.PSObject.Properties["feishuReadOnlyCollection"]
    if ($null -eq $collectionProperty -or $null -eq $collectionProperty.Value) {
        throw "The daily schedule configuration is invalid."
    }
    $collection = $collectionProperty.Value
    $collectionEnabled = $collection.PSObject.Properties["enabled"]
    if ($null -eq $collectionEnabled -or
        -not ($collectionEnabled.Value -is [bool]) -or
        -not [bool]$collectionEnabled.Value) {
        throw "The daily schedule configuration is invalid."
    }
    $credentialProviderProperty = $collection.PSObject.Properties["credentialProvider"]
    $stateDirectoryProperty = $collection.PSObject.Properties["stateDirectory"]
    if ($null -eq $credentialProviderProperty -or
        -not ($credentialProviderProperty.Value -is [string]) -or
        -not [string]::Equals(
            [string]$credentialProviderProperty.Value,
            "windows_dpapi_file",
            [System.StringComparison]::Ordinal
        ) -or
        $null -eq $stateDirectoryProperty -or
        -not ($stateDirectoryProperty.Value -is [string]) -or
        [string]::IsNullOrWhiteSpace([string]$stateDirectoryProperty.Value)) {
        throw "The daily schedule configuration is invalid."
    }

    $scheduleProperty = $collection.PSObject.Properties["schedule"]
    if ($null -eq $scheduleProperty -or $null -eq $scheduleProperty.Value) {
        throw "The daily schedule configuration is invalid."
    }
    $schedule = $scheduleProperty.Value
    $enabledProperty = $schedule.PSObject.Properties["enabled"]
    $localTimeProperty = $schedule.PSObject.Properties["localTime"]
    $timeZoneProperty = $schedule.PSObject.Properties["timezone"]
    $dateModeProperty = $schedule.PSObject.Properties["dateMode"]

    if ($null -eq $enabledProperty -or
        -not ($enabledProperty.Value -is [bool]) -or
        -not [bool]$enabledProperty.Value) {
        throw "The daily schedule configuration is invalid."
    }
    if ($null -eq $localTimeProperty -or
        -not ($localTimeProperty.Value -is [string]) -or
        -not [string]::Equals([string]$localTimeProperty.Value, "18:00", [System.StringComparison]::Ordinal)) {
        throw "The daily schedule configuration is invalid."
    }
    if ($null -eq $timeZoneProperty -or
        -not ($timeZoneProperty.Value -is [string]) -or
        -not [string]::Equals([string]$timeZoneProperty.Value, "Asia/Shanghai", [System.StringComparison]::Ordinal)) {
        throw "The daily schedule configuration is invalid."
    }
    if ($null -eq $dateModeProperty -or
        -not ($dateModeProperty.Value -is [string]) -or
        -not [string]::Equals([string]$dateModeProperty.Value, "same_day", [System.StringComparison]::Ordinal)) {
        throw "The daily schedule configuration is invalid."
    }
    $limitsProperty = $collection.PSObject.Properties["limits"]
    if ($null -eq $limitsProperty -or $null -eq $limitsProperty.Value -or
        -not ($limitsProperty.Value.maxRuntimeSeconds -is [int]) -or
        [int]$limitsProperty.Value.maxRuntimeSeconds -lt 1 -or
        [int]$limitsProperty.Value.maxRuntimeSeconds -gt 86400) {
        throw "The daily schedule configuration is invalid."
    }
    try {
        . (Join-Path $script:InternDailyScheduleScriptRoot "FeishuCommunication.Common.ps1")
        . (Join-Path $script:InternDailyScheduleScriptRoot "FeishuReadOnly.Common.ps1")
        $repositoryRoot = Split-Path -Parent $script:InternDailyScheduleScriptRoot
        $completeSettings = Get-FeishuReadOnlySettings $Config $repositoryRoot
        if ([string]$completeSettings.status -cne "configured" -or -not [bool]$completeSettings.scheduleEnabled) {
            throw "invalid"
        }
    } catch {
        throw "The daily schedule configuration is invalid."
    }
}

function Get-InternDailyCurrentTimeZone {
    return [System.TimeZoneInfo]::Local
}

function Test-InternDailyShanghaiMachineTimeZone {
    param([object]$TimeZoneValue)

    if ($TimeZoneValue -is [System.TimeZoneInfo]) {
        $timeZoneId = ([System.TimeZoneInfo]$TimeZoneValue).Id
    } elseif ($TimeZoneValue -is [string]) {
        $timeZoneId = [string]$TimeZoneValue
    } else {
        return $false
    }

    return [bool](
        [string]::Equals($timeZoneId, "China Standard Time", [System.StringComparison]::Ordinal) -or
        [string]::Equals($timeZoneId, "Asia/Shanghai", [System.StringComparison]::Ordinal)
    )
}

function Get-InternDailyCurrentUser {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        return $identity.Name
    } finally {
        $identity.Dispose()
    }
}

function Get-InternDailyStateDirectoryOwner {
    param(
        [string]$StateDirectory,
        [object]$Config
    )

    $commonPath = Join-Path $script:InternDailyScheduleScriptRoot "FeishuCommunication.Common.ps1"
    if (-not (Test-Path -LiteralPath $commonPath -PathType Leaf)) {
        throw "The schedule user context is unavailable."
    }
    . $commonPath

    $repositoryRoot = Split-Path -Parent $script:InternDailyScheduleScriptRoot
    $resolved = Resolve-FeishuRecordsDirectory $StateDirectory $Config $repositoryRoot
    if (-not $resolved.valid -or -not $resolved.exists) {
        throw "The schedule user context is unavailable."
    }
    try {
        $acl = Get-Acl -LiteralPath $resolved.path -ErrorAction Stop
        if ($null -eq $acl -or [string]::IsNullOrWhiteSpace([string]$acl.Owner)) {
            throw "Owner unavailable."
        }
        return [string]$acl.Owner
    } catch {
        throw "The schedule user context is unavailable."
    }
}

function ConvertTo-InternDailyScheduleActionArgument {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) {
        $Value = ""
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $pendingBackslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]92) {
            $pendingBackslashes++
            continue
        }
        if ($character -eq [char]34) {
            if ($pendingBackslashes -gt 0) {
                [void]$builder.Append(('\' * ($pendingBackslashes * 2)))
            }
            [void]$builder.Append('\"')
            $pendingBackslashes = 0
            continue
        }
        if ($pendingBackslashes -gt 0) {
            [void]$builder.Append(('\' * $pendingBackslashes))
            $pendingBackslashes = 0
        }
        [void]$builder.Append($character)
    }
    if ($pendingBackslashes -gt 0) {
        [void]$builder.Append(('\' * ($pendingBackslashes * 2)))
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Test-InternDailyScheduleArgumentsSafe {
    param(
        [string[]]$ArgumentList,
        [string]$ExpectedWrapperPath,
        [string]$ExpectedConfigPath
    )

    $expectedArguments = @(
        "-NoLogo",
        "-NoProfile",
        "-NonInteractive",
        "-WindowStyle",
        "Hidden",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        $ExpectedWrapperPath,
        "-ConfigPath",
        $ExpectedConfigPath
    )
    if ($ArgumentList.Count -ne $expectedArguments.Count) {
        return $false
    }
    for ($index = 0; $index -lt $expectedArguments.Count; $index++) {
        if (-not [string]::Equals(
            [string]$ArgumentList[$index],
            [string]$expectedArguments[$index],
            [System.StringComparison]::Ordinal
        )) {
            return $false
        }
    }
    return $true
}

function New-InternDailyScheduleDefinition {
    param(
        [string]$ResolvedConfigPath,
        [string]$WrapperPath,
        [string]$PowerShellExecutable,
        [string]$RunAsUser,
        [int]$MaxRuntimeSeconds = 1800,
        [scriptblock]$FileProbe = {
            param([string]$Path)
            return (Test-Path -LiteralPath $Path -PathType Leaf)
        }
    )

    if ([string]::IsNullOrWhiteSpace($ResolvedConfigPath) -or
        [string]::IsNullOrWhiteSpace($WrapperPath) -or
        [string]::IsNullOrWhiteSpace($PowerShellExecutable) -or
        [string]::IsNullOrWhiteSpace($RunAsUser) -or
        $MaxRuntimeSeconds -lt 1 -or $MaxRuntimeSeconds -gt 86400) {
        throw "The daily schedule definition is invalid."
    }

    try {
        $absoluteWrapperPath = [System.IO.Path]::GetFullPath($WrapperPath)
        $absolutePowerShellPath = [System.IO.Path]::GetFullPath($PowerShellExecutable)
    } catch {
        throw "The daily schedule definition is invalid."
    }

    $wrapperProbeValues = @(& $FileProbe -Path $absoluteWrapperPath)
    $powerShellProbeValues = @(& $FileProbe -Path $absolutePowerShellPath)
    if ($wrapperProbeValues.Count -ne 1 -or
        -not ($wrapperProbeValues[0] -is [bool]) -or
        -not [bool]$wrapperProbeValues[0] -or
        $powerShellProbeValues.Count -ne 1 -or
        -not ($powerShellProbeValues[0] -is [bool]) -or
        -not [bool]$powerShellProbeValues[0]) {
        throw "The daily schedule definition is invalid."
    }

    $argumentList = @(
        "-NoLogo",
        "-NoProfile",
        "-NonInteractive",
        "-WindowStyle",
        "Hidden",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        $absoluteWrapperPath,
        "-ConfigPath",
        $ResolvedConfigPath
    )
    if (-not (Test-InternDailyScheduleArgumentsSafe `
        -ArgumentList $argumentList `
        -ExpectedWrapperPath $absoluteWrapperPath `
        -ExpectedConfigPath $ResolvedConfigPath)) {
        throw "The daily schedule action contains a forbidden argument."
    }

    $quotedArguments = @($argumentList | ForEach-Object {
        ConvertTo-InternDailyScheduleActionArgument ([string]$_)
    })

    return [pscustomobject][ordered]@{
        schemaVersion = 1
        taskName = "InternSkill-Daily-1800-AsiaShanghai"
        description = "Generate an intern daily candidate draft at 18:00 Asia/Shanghai (same_day)."
        action = [pscustomobject][ordered]@{
            executable = $absolutePowerShellPath
            argumentList = @($argumentList)
            arguments = ($quotedArguments -join " ")
        }
        trigger = [pscustomobject][ordered]@{
            type = "daily"
            localTime = "18:00"
            timezone = "Asia/Shanghai"
            dateMode = "same_day"
        }
        settings = [pscustomobject][ordered]@{
            startWhenAvailable = $true
            multipleInstances = "IgnoreNew"
            executionTimeLimitSeconds = [int]($MaxRuntimeSeconds + 300)
        }
        principal = [pscustomobject][ordered]@{
            userId = $RunAsUser
            logonType = "Interactive"
            runLevel = "Limited"
            contextBinding = "current_user_dpapi_and_state_owner"
        }
        registration = [pscustomobject][ordered]@{
            mode = "replace_same_name"
            force = $true
        }
    }
}

function Invoke-InternDailyTaskRegistrar {
    param([object]$Definition)

    $action = New-ScheduledTaskAction `
        -Execute $Definition.action.executable `
        -Argument $Definition.action.arguments
    $triggerTime = [datetime]::ParseExact(
        "2000-01-01 18:00",
        "yyyy-MM-dd HH:mm",
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None
    )
    $trigger = New-ScheduledTaskTrigger -Daily -At $triggerTime
    $settings = New-ScheduledTaskSettingsSet `
        -StartWhenAvailable `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit ([TimeSpan]::FromSeconds([int]$Definition.settings.executionTimeLimitSeconds))
    $principal = New-ScheduledTaskPrincipal `
        -UserId $Definition.principal.userId `
        -LogonType Interactive `
        -RunLevel Limited

    Register-ScheduledTask `
        -TaskName $Definition.taskName `
        -Description $Definition.description `
        -Action $action `
        -Trigger $trigger `
        -Settings $settings `
        -Principal $principal `
        -Force | Out-Null
}

function Register-InternDailySchedule {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,

        [switch]$Apply,

        [string]$WrapperPath = (Join-Path $script:InternDailyScheduleScriptRoot "Invoke-InternDailyScheduledRun.ps1"),
        [string]$PowerShellExecutable = (Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"),

        [scriptblock]$ConfigReader = {
            param([string]$PathValue)
            return Read-InternDailyScheduleConfiguration $PathValue
        },
        [scriptblock]$CurrentTimeZoneProvider = { return Get-InternDailyCurrentTimeZone },
        [scriptblock]$CurrentUserProvider = { return Get-InternDailyCurrentUser },
        [scriptblock]$StateOwnerProvider = {
            param([string]$StateDirectory, [object]$Config)
            return Get-InternDailyStateDirectoryOwner `
                -StateDirectory $StateDirectory `
                -Config $Config
        },
        [scriptblock]$FileProbe = {
            param([string]$Path)
            return (Test-Path -LiteralPath $Path -PathType Leaf)
        },
        [scriptblock]$TaskRegistrar = {
            param([object]$Definition)
            Invoke-InternDailyTaskRegistrar $Definition
        }
    )

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        throw "The daily schedule configuration is unavailable."
    }

    $configReadValues = @(& $ConfigReader -PathValue $ConfigPath)
    if ($configReadValues.Count -ne 1 -or $null -eq $configReadValues[0]) {
        throw "The daily schedule configuration is invalid."
    }
    $configRead = $configReadValues[0]
    if ($null -eq $configRead.PSObject.Properties["valid"] -or
        -not ($configRead.valid -is [bool]) -or
        -not [bool]$configRead.valid -or
        [string]::IsNullOrWhiteSpace([string]$configRead.path)) {
        throw "The daily schedule configuration is invalid."
    }
    Assert-InternDailyScheduleConfiguration $configRead.value

    $timeZoneValues = @(& $CurrentTimeZoneProvider)
    if ($timeZoneValues.Count -ne 1 -or
        -not (Test-InternDailyShanghaiMachineTimeZone $timeZoneValues[0])) {
        throw "The machine timezone does not match Asia/Shanghai."
    }

    $userValues = @(& $CurrentUserProvider)
    if ($userValues.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$userValues[0])) {
        throw "The schedule user context is unavailable."
    }
    $runAsUser = [string]$userValues[0]
    $stateDirectory = [string]$configRead.value.feishuReadOnlyCollection.stateDirectory
    $stateOwnerValues = @(& $StateOwnerProvider `
        -StateDirectory $stateDirectory `
        -Config $configRead.value)
    if ($stateOwnerValues.Count -ne 1 -or
        [string]::IsNullOrWhiteSpace([string]$stateOwnerValues[0]) -or
        -not [string]::Equals(
            $runAsUser,
            [string]$stateOwnerValues[0],
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
        throw "The schedule user does not own the configured private state."
    }

    $definition = New-InternDailyScheduleDefinition `
        -ResolvedConfigPath ([string]$configRead.path) `
        -WrapperPath $WrapperPath `
        -PowerShellExecutable $PowerShellExecutable `
        -RunAsUser $runAsUser `
        -MaxRuntimeSeconds ([int]$configRead.value.feishuReadOnlyCollection.limits.maxRuntimeSeconds) `
        -FileProbe $FileProbe

    if ($Apply) {
        $null = @(& $TaskRegistrar -Definition $definition)
    }

    return [pscustomobject][ordered]@{
        applied = [bool]$Apply
        taskName = $definition.taskName
        definition = $definition
    }
}

if ($MyInvocation.InvocationName -ne ".") {
    try {
        $registrationResult = Register-InternDailySchedule `
            -ConfigPath $ConfigPath `
            -Apply:$Apply
        if ($registrationResult.applied) {
            [Console]::Out.WriteLine("Intern daily schedule was registered or updated.")
        } else {
            [Console]::Out.WriteLine("Intern daily schedule definition was validated but not applied. Use -Apply to register it.")
        }
        exit 0
    } catch {
        [Console]::Error.WriteLine("Intern daily schedule registration failed.")
        exit 1
    }
}
