[CmdletBinding()]
param(
    [string]$ConfigPath = "",
    [string]$Date = ""
)

$ErrorActionPreference = "Stop"
$script:InternDailyScheduledRunScriptRoot = $PSScriptRoot

function Get-InternDailyScheduledRunTimeZone {
    foreach ($candidateId in @("China Standard Time", "Asia/Shanghai")) {
        try {
            return [System.TimeZoneInfo]::FindSystemTimeZoneById($candidateId)
        } catch {
        }
    }
    throw "The required schedule timezone is unavailable."
}

function New-InternDailyScheduledRunId {
    $bytes = New-Object byte[] 32
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($bytes) } finally { $random.Dispose() }
    return (($bytes | ForEach-Object { $_.ToString("x2") }) -join "")
}

function ConvertTo-InternDailyScheduledProcessArgument {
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

function Invoke-InternDailyScheduledChildProcess {
    param(
        [string]$Executable,
        [string[]]$ArgumentList
    )

    if ([string]::IsNullOrWhiteSpace($Executable)) {
        throw "The child process executable is unavailable."
    }

    $quotedArguments = New-Object System.Collections.Generic.List[string]
    foreach ($argument in @($ArgumentList)) {
        [void]$quotedArguments.Add((ConvertTo-InternDailyScheduledProcessArgument ([string]$argument)))
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $Executable
    $startInfo.Arguments = @($quotedArguments.ToArray()) -join " "
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::Default
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::Default

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
        $standardErrorTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        # Child streams are deliberately drained but never forwarded. This keeps a
        # scheduled task from copying child diagnostics into task history or logs.
        $standardOutput = [string]$standardOutputTask.Result
        $null = $standardErrorTask.Result
        return [pscustomobject]@{
            exitCode = [int]$process.ExitCode
            standardOutput = $standardOutput
        }
    } finally {
        $process.Dispose()
    }
}

function Get-InternDailyScheduledRunDate {
    param(
        [AllowNull()][string]$DateValue,
        [scriptblock]$Clock,
        [scriptblock]$TimeZoneProvider
    )

    $explicitDate = $null
    if (-not [string]::IsNullOrWhiteSpace($DateValue)) {
        $parsedDate = [datetime]::MinValue
        $parsed = [datetime]::TryParseExact(
            $DateValue,
            "yyyy-MM-dd",
            [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::None,
            [ref]$parsedDate
        )
        if (-not $parsed -or
            -not [string]::Equals(
                $DateValue,
                $parsedDate.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture),
                [System.StringComparison]::Ordinal
            )) {
            throw "The scheduled run date is invalid."
        }
        $explicitDate = $parsedDate.Date
    }

    $clockValues = @(& $Clock)
    if ($clockValues.Count -ne 1) {
        throw "The scheduled run clock returned an invalid value."
    }

    if ($clockValues[0] -is [DateTimeOffset]) {
        $utcInstant = ([DateTimeOffset]$clockValues[0]).ToUniversalTime()
    } elseif ($clockValues[0] -is [datetime] -and
        ([datetime]$clockValues[0]).Kind -ne [System.DateTimeKind]::Unspecified) {
        $utcInstant = ([DateTimeOffset]([datetime]$clockValues[0])).ToUniversalTime()
    } else {
        throw "The scheduled run clock returned an invalid value."
    }

    $timeZoneValues = @(& $TimeZoneProvider)
    if ($timeZoneValues.Count -ne 1 -or -not ($timeZoneValues[0] -is [System.TimeZoneInfo])) {
        throw "The required schedule timezone is unavailable."
    }

    $shanghaiInstant = [System.TimeZoneInfo]::ConvertTime(
        $utcInstant,
        [System.TimeZoneInfo]$timeZoneValues[0]
    )
    if ($null -ne $explicitDate) {
        if ($explicitDate -gt $shanghaiInstant.Date) {
            throw "The scheduled run date must not be in the future."
        }
        return $DateValue
    }
    return $shanghaiInstant.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
}

function ConvertTo-InternDailyScheduledExitCode {
    param([object[]]$InvocationOutput)

    if ($InvocationOutput.Count -ne 1 -or $null -eq $InvocationOutput[0]) {
        return 1
    }
    $exitCodeProperty = $InvocationOutput[0].PSObject.Properties["exitCode"]
    if ($null -eq $exitCodeProperty -or $null -eq $exitCodeProperty.Value) {
        return 1
    }
    try {
        return [int]$exitCodeProperty.Value
    } catch {
        return 1
    }
}

function Get-InternDailyScheduledCollectorStatus {
    param([object[]]$InvocationOutput)

    $fallback = "fetch_error"
    if ($InvocationOutput.Count -ne 1 -or $null -eq $InvocationOutput[0]) {
        return $fallback
    }
    $outputProperty = $InvocationOutput[0].PSObject.Properties["standardOutput"]
    if ($null -eq $outputProperty -or -not ($outputProperty.Value -is [string])) {
        return $fallback
    }
    $text = ([string]$outputProperty.Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text.Length -gt 65536 -or $text -match '[\r\n]') {
        return $fallback
    }
    try {
        $value = $text | ConvertFrom-Json -ErrorAction Stop
    } catch {
        return $fallback
    }
    $statusProperty = $value.PSObject.Properties["feishuReadOnlyCollectionStatus"]
    if ($null -eq $statusProperty -or -not ($statusProperty.Value -is [string])) {
        return $fallback
    }
    $allowed = @(
        "disabled", "misconfigured", "policy_unconfirmed", "credential_unavailable",
        "permission_denied", "rate_limited", "fetch_error", "no_messages", "model_error",
        "invalid_model_output", "partial", "loaded"
    )
    if ($allowed -cnotcontains [string]$statusProperty.Value) {
        return $fallback
    }
    return [string]$statusProperty.Value
}

function Invoke-InternDailyScheduledRun {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,

        [string]$Date = "",

        [string]$CollectorPath = (Join-Path $script:InternDailyScheduledRunScriptRoot "Collect-FeishuDailyCommunication.ps1"),
        [string]$DraftGeneratorPath = (Join-Path $script:InternDailyScheduledRunScriptRoot "New-InternDailyDraft.ps1"),
        [string]$PowerShellExecutable = (Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"),

        [scriptblock]$Clock = { return [DateTimeOffset]::UtcNow },
        [scriptblock]$TimeZoneProvider = { return Get-InternDailyScheduledRunTimeZone },
        [scriptblock]$ProcessInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            return Invoke-InternDailyScheduledChildProcess -Executable $Executable -ArgumentList $ArgumentList
        }
    )

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        throw "The scheduled run configuration is unavailable."
    }
    if ([string]::IsNullOrWhiteSpace($CollectorPath) -or
        [string]::IsNullOrWhiteSpace($DraftGeneratorPath) -or
        [string]::IsNullOrWhiteSpace($PowerShellExecutable)) {
        throw "A required scheduled run component is unavailable."
    }

    $runDate = Get-InternDailyScheduledRunDate `
        -DateValue $Date `
        -Clock $Clock `
        -TimeZoneProvider $TimeZoneProvider
    $runId = New-InternDailyScheduledRunId

    $commonArguments = @(
        "-NoLogo",
        "-NoProfile",
        "-NonInteractive",
        "-ExecutionPolicy",
        "Bypass"
    )
    $collectorArguments = @($commonArguments) + @(
        "-File",
        $CollectorPath,
        "-ConfigPath",
        $ConfigPath,
        "-Date",
        $runDate,
        "-RunId",
        $runId
    )
    $draftArguments = @($commonArguments) + @(
        "-File",
        $DraftGeneratorPath,
        "-ConfigPath",
        $ConfigPath,
        "-Date",
        $runDate
    )

    $collectorExitCode = 1
    $collectorStatus = "fetch_error"
    try {
        $collectorOutput = @(& $ProcessInvoker `
            -Executable $PowerShellExecutable `
            -ArgumentList $collectorArguments)
        $collectorExitCode = ConvertTo-InternDailyScheduledExitCode $collectorOutput
        $collectorStatus = Get-InternDailyScheduledCollectorStatus $collectorOutput
        # A partial result can still be a successful best-effort collection
        # when the collector created an authenticated handoff containing
        # candidates from the sources that did succeed.
        $collectorSucceeded = @("disabled", "no_messages", "partial", "loaded") -ccontains $collectorStatus
        if ($collectorExitCode -ne 0 -and $collectorSucceeded) {
            $collectorStatus = "fetch_error"
        } elseif ($collectorExitCode -eq 0 -and -not $collectorSucceeded) {
            $collectorExitCode = 1
        }
    } catch {
        $collectorExitCode = 1
        $collectorStatus = "fetch_error"
    }

    # Only a successful collector may create the HMAC-authenticated, one-shot
    # handoff.  Failed runs pass no status override, so the generator cannot be
    # tricked into replaying an older loaded state.
    if (@("loaded", "no_messages", "partial") -ccontains $collectorStatus -and $collectorExitCode -eq 0) {
        $draftArguments += @("-FeishuRunId", $runId)
    }

    # Draft generation is intentionally independent from the Feishu result. A
    # disabled, partial, or failed Feishu source must not block local evidence.
    $draftExitCode = 1
    try {
        $draftOutput = @(& $ProcessInvoker `
            -Executable $PowerShellExecutable `
            -ArgumentList $draftArguments)
        $draftExitCode = ConvertTo-InternDailyScheduledExitCode $draftOutput
    } catch {
        $draftExitCode = 1
    }

    $overallExitCode = $collectorExitCode
    if ($draftExitCode -ne 0) {
        $overallExitCode = $draftExitCode
    }

    return [pscustomobject][ordered]@{
        date = $runDate
        collectorExitCode = [int]$collectorExitCode
        feishuStatus = $collectorStatus
        draftExitCode = [int]$draftExitCode
        exitCode = [int]$overallExitCode
    }
}

if ($MyInvocation.InvocationName -ne ".") {
    try {
        $scheduledResult = Invoke-InternDailyScheduledRun -ConfigPath $ConfigPath -Date $Date
        if ($scheduledResult.exitCode -ne 0) {
            [Console]::Error.WriteLine("Intern daily scheduled run completed with a failed component.")
        }
        exit [int]$scheduledResult.exitCode
    } catch {
        [Console]::Error.WriteLine("Intern daily scheduled run failed.")
        exit 1
    }
}
