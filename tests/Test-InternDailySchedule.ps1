$ErrorActionPreference = "Stop"

$script:TestsPassed = 0
$script:TestsFailed = 0

function Write-TestUtf8File {
    param([string]$Path, [string]$Content)

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText(
        $Path,
        $Content,
        (New-Object System.Text.UTF8Encoding($false, $true))
    )
}

function Assert-TestEqual {
    param([object]$Expected, [object]$Actual, [string]$Message)

    if ([object]::ReferenceEquals($Expected, $null) -or
        [object]::ReferenceEquals($Actual, $null)) {
        if (-not [object]::ReferenceEquals($Expected, $Actual)) {
            throw "$Message Nullability differs."
        }
        return
    }
    if (-not [object]::ReferenceEquals($Expected.GetType(), $Actual.GetType())) {
        throw "$Message ExpectedType=[$($Expected.GetType().FullName)] ActualType=[$($Actual.GetType().FullName)]"
    }
    if ($Expected -is [string]) {
        if (-not [string]::Equals(
            [string]$Expected,
            [string]$Actual,
            [System.StringComparison]::Ordinal
        )) {
            throw "$Message String values differ."
        }
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) {
        throw "$Message Values differ."
    }
}

function Assert-TestTrue {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-TestFalse {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        throw $Message
    }
}

function Assert-TestNotContains {
    param([string]$Text, [string]$Unexpected, [string]$Message)
    if ($Text.IndexOf($Unexpected, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        throw $Message
    }
}

function Invoke-TestCase {
    param([string]$Name, [scriptblock]$Body)

    try {
        & $Body
        $script:TestsPassed++
        Write-Host "[PASS] $Name"
    } catch {
        $script:TestsFailed++
        Write-Host "[FAIL] $Name"
        Write-Host "       $($_.Exception.Message)"
        if (-not [string]::IsNullOrWhiteSpace($_.ScriptStackTrace)) {
            Write-Host "       $($_.ScriptStackTrace)"
        }
    }
}

function Get-TestArgumentValue {
    param([string[]]$ArgumentList, [string]$Name)

    for ($index = 0; $index -lt $ArgumentList.Count - 1; $index++) {
        if ([string]::Equals(
            [string]$ArgumentList[$index],
            $Name,
            [System.StringComparison]::Ordinal
        )) {
            return [string]$ArgumentList[$index + 1]
        }
    }
    return ""
}

function New-TestScheduleConfig {
    param(
        [bool]$CollectionEnabled = $true,
        [bool]$ScheduleEnabled = $true,
        [string]$LocalTime = "18:00",
        [string]$TimeZone = "Asia/Shanghai",
        [string]$DateMode = "same_day",
        [string]$StateDirectory = ""
    )

    return [pscustomobject][ordered]@{
        feishuReadOnlyCollection = [pscustomobject][ordered]@{
            enabled = $CollectionEnabled
            identityMode = "user"
            identityBinding = [pscustomobject][ordered]@{
                expectedAppId = "cli_fixture_app"
                requiredScopes = @("im:chat:read", "im:message.group_msg:get_as_user", "im:message.p2p_msg:get_as_user", "im:message:readonly", "offline_access")
            }
            directChats = @()
            groupScope = "authorized_user_visible_groups"
            groupCoverageMode = "event_subscription_topic_index"
            groupScopeAcknowledged = $true
            messageHistoryAsserted = $true
            messageHistoryAssertionReference = "fixture-history-assertion"
            excludedChatIds = @()
            credentialProvider = "windows_dpapi_file"
            credentialReference = "fixture-feishu-user"
            hmacCredentialReference = "fixture-hmac"
            modelProcessing = [pscustomobject][ordered]@{
                enabled = $true
                provider = "deepseek_chat_completions"
                model = "deepseek-v4-flash"
                credentialReference = "fixture-deepseek"
                dataPolicyMode = "deepseek_public_data_policy_accepted"
                dataPolicyAccepted = $true
                groupScopeAcknowledged = $true
                dataPolicyAssertionReference = "fixture-deepseek-data-policy"
            }
            stateDirectory = $StateDirectory
            limits = [pscustomobject][ordered]@{
                maxPages = 200
                maxMessages = 5000
                maxBatchBytes = 32768
                maxModelTokens = 2048
                maxModelBatches = 100
                maxRetries = 3
                maxRuntimeSeconds = 1800
            }
            schedule = [pscustomobject][ordered]@{
                enabled = $ScheduleEnabled
                localTime = $LocalTime
                timezone = $TimeZone
                dateMode = $DateMode
            }
        }
    }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$scheduledRunPath = Join-Path $repositoryRoot "scripts\Invoke-InternDailyScheduledRun.ps1"
$registerPath = Join-Path $repositoryRoot "scripts\Register-InternDailySchedule.ps1"
$testPath = $MyInvocation.MyCommand.Path

$testRunId = [guid]::NewGuid().ToString("N")
$testRootPrefix = "intern-skill-v011-schedule-fixture-"
$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testRoot = Join-Path $tempBase ($testRootPrefix + $testRunId)

$fatalFailure = $false
try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
    $fixtureScripts = Join-Path $testRoot ("scripts-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $fixtureScripts -Force | Out-Null
    $collectorPath = Join-Path $fixtureScripts "Collect-FeishuDailyCommunication.ps1"
    $draftPath = Join-Path $fixtureScripts "New-InternDailyDraft.ps1"
    $wrapperPath = Join-Path $fixtureScripts "Invoke-InternDailyScheduledRun.ps1"
    $powerShellPath = Join-Path $fixtureScripts "powershell-fixture.exe"
    $fixtureConfigPath = Join-Path $testRoot (([guid]::NewGuid().ToString("N")) + ".json")
    foreach ($fixtureFile in @($collectorPath, $draftPath, $wrapperPath, $powerShellPath, $fixtureConfigPath)) {
        Write-TestUtf8File $fixtureFile ("fixture-" + [guid]::NewGuid().ToString("N"))
    }

    . $scheduledRunPath
    . $registerPath
    $getTestArgumentValue = ${function:Get-TestArgumentValue}

    $fixtureShanghaiZone = [System.TimeZoneInfo]::CreateCustomTimeZone(
        "Asia/Shanghai",
        [TimeSpan]::FromHours(8),
        "Asia/Shanghai",
        "Asia/Shanghai"
    )
    $fixtureClock = {
        return [DateTimeOffset]::Parse(
            "2026-07-12T10:00:00Z",
            [System.Globalization.CultureInfo]::InvariantCulture
        )
    }
    $fixtureTimeZoneProvider = { return $fixtureShanghaiZone }.GetNewClosure()

    Invoke-TestCase "Windows PowerShell 5.1 AST compatibility" {
        Assert-TestEqual 5 ([int]$PSVersionTable.PSVersion.Major) "The suite is not running under Windows PowerShell 5.1."
        foreach ($path in @($scheduledRunPath, $registerPath, $testPath)) {
            $tokens = $null
            $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile(
                $path,
                [ref]$tokens,
                [ref]$errors
            )
            Assert-TestEqual 0 ([int]$errors.Count) "A schedule script has AST errors."
        }
    }

    Invoke-TestCase "Scheduled wrapper calls collector once and always generates draft" {
        $calls = New-Object System.Collections.Generic.List[object]
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            [void]$calls.Add([pscustomobject]@{
                executable = $Executable
                arguments = @($ArgumentList)
            })
            if ($calls.Count -eq 1) {
                return [pscustomobject]@{ exitCode = 7 }
            }
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()

        $result = Invoke-InternDailyScheduledRun `
            -ConfigPath $fixtureConfigPath `
            -Date "2026-07-12" `
            -CollectorPath $collectorPath `
            -DraftGeneratorPath $draftPath `
            -PowerShellExecutable $powerShellPath `
            -Clock $fixtureClock `
            -TimeZoneProvider $fixtureTimeZoneProvider `
            -ProcessInvoker $processInvoker

        Assert-TestEqual 2 ([int]$calls.Count) "The wrapper did not make exactly two child calls."
        Assert-TestEqual $collectorPath (Get-TestArgumentValue $calls[0].arguments "-File") "The first child was not the collector."
        Assert-TestEqual $draftPath (Get-TestArgumentValue $calls[1].arguments "-File") "The draft generator did not run after collector failure."
        Assert-TestEqual "2026-07-12" (Get-TestArgumentValue $calls[0].arguments "-Date") "The collector did not receive the explicit date."
        Assert-TestEqual "2026-07-12" (Get-TestArgumentValue $calls[1].arguments "-Date") "The draft generator did not receive the explicit date."
        Assert-TestEqual "" (Get-TestArgumentValue $calls[1].arguments "-FeishuRunId") "A collector failure exposed an unauthenticated generator handoff."
        Assert-TestTrue ((Get-TestArgumentValue $calls[0].arguments "-RunId") -cmatch '^[0-9a-f]{64}$') "The collector did not receive a cryptographic run ID."
        Assert-TestEqual 7 ([int]$result.collectorExitCode) "The collector result was lost."
        Assert-TestEqual "fetch_error" ([string]$result.feishuStatus) "A missing collector status did not fail closed."
        Assert-TestEqual 0 ([int]$result.draftExitCode) "The draft result was incorrect."
        Assert-TestEqual 7 ([int]$result.exitCode) "The wrapper hid the collector failure."

        $collectorCalls = @($calls | Where-Object {
            (Get-TestArgumentValue $_.arguments "-File") -eq $collectorPath
        })
        Assert-TestEqual 1 ([int]$collectorCalls.Count) "The collector was invoked more than once."
    }

    Invoke-TestCase "Scheduled wrapper does not forward an unauthenticated collector failure status" {
        $calls = New-Object System.Collections.Generic.List[object]
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            [void]$calls.Add([pscustomobject]@{ arguments = @($ArgumentList) })
            if ($calls.Count -eq 1) {
                return [pscustomobject]@{
                    exitCode = 2
                    standardOutput = '{"feishuReadOnlyCollectionStatus":"policy_unconfirmed"}'
                }
            }
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()
        $invokeParameters = @{
            ConfigPath = $fixtureConfigPath
            Date = "2026-07-12"
            CollectorPath = $collectorPath
            DraftGeneratorPath = $draftPath
            PowerShellExecutable = $powerShellPath
            Clock = $fixtureClock
            TimeZoneProvider = $fixtureTimeZoneProvider
            ProcessInvoker = $processInvoker
        }
        $result = Invoke-InternDailyScheduledRun @invokeParameters

        Assert-TestEqual "policy_unconfirmed" ([string]$result.feishuStatus) "The fixed collector status was not parsed."
        Assert-TestEqual "" (Get-TestArgumentValue $calls[1].arguments "-FeishuRunId") "The generator received a run ID after collector failure."
        Assert-TestEqual "" (Get-TestArgumentValue $calls[0].arguments "-HandoffPath") "The collector still exposed a caller-controlled handoff path."
        Assert-TestEqual "" (Get-TestArgumentValue $calls[1].arguments "-FeishuHandoffPath") "The generator still exposed a caller-controlled handoff path."
        Assert-TestNotContains (@($calls[1].arguments) -join " ") "candidates" "The scheduled command forwarded candidate data."
    }

    Invoke-TestCase "Scheduled wrapper hands the current loaded status to the generator" {
        $calls = New-Object System.Collections.Generic.List[object]
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            [void]$calls.Add([pscustomobject]@{ arguments = @($ArgumentList) })
            if ($calls.Count -eq 1) {
                return [pscustomobject]@{
                    exitCode = 0
                    standardOutput = '{"feishuReadOnlyCollectionStatus":"loaded"}'
                }
            }
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()
        $invokeParameters = @{
            ConfigPath = $fixtureConfigPath
            Date = "2026-07-12"
            CollectorPath = $collectorPath
            DraftGeneratorPath = $draftPath
            PowerShellExecutable = $powerShellPath
            Clock = $fixtureClock
            TimeZoneProvider = $fixtureTimeZoneProvider
            ProcessInvoker = $processInvoker
        }
        $result = Invoke-InternDailyScheduledRun @invokeParameters

        Assert-TestEqual "loaded" ([string]$result.feishuStatus) "A loaded collector status was not retained."
        $collectorRunId = Get-TestArgumentValue $calls[0].arguments "-RunId"
        Assert-TestTrue ($collectorRunId -cmatch '^[0-9a-f]{64}$') "A successful run did not use a cryptographic run ID."
        Assert-TestEqual $collectorRunId (Get-TestArgumentValue $calls[1].arguments "-FeishuRunId") "Collector and generator run IDs were mismatched."
        Assert-TestEqual "" (Get-TestArgumentValue $calls[0].arguments "-HandoffPath") "The collector exposed a handoff path."
        Assert-TestEqual "" (Get-TestArgumentValue $calls[1].arguments "-FeishuHandoffPath") "The generator exposed a handoff path."
    }

    Invoke-TestCase "Scheduled wrapper rejects exit-status contradictions" {
        foreach ($contradiction in @(
            [pscustomobject]@{ exitCode = 9; status = 'loaded'; expectedStatus = 'fetch_error'; expectedExit = 9 },
            [pscustomobject]@{ exitCode = 0; status = 'policy_unconfirmed'; expectedStatus = 'policy_unconfirmed'; expectedExit = 1 }
        )) {
            $calls = New-Object System.Collections.Generic.List[object]
            $processInvoker = {
                param([string]$Executable, [string[]]$ArgumentList)
                [void]$calls.Add([pscustomobject]@{ arguments = @($ArgumentList) })
                if ($calls.Count -eq 1) {
                    return [pscustomobject]@{
                        exitCode = [int]$contradiction.exitCode
                        standardOutput = ('{"feishuReadOnlyCollectionStatus":"' + [string]$contradiction.status + '"}')
                    }
                }
                return [pscustomobject]@{ exitCode = 0 }
            }.GetNewClosure()
            $result = Invoke-InternDailyScheduledRun `
                -ConfigPath $fixtureConfigPath `
                -Date '2026-07-12' `
                -CollectorPath $collectorPath `
                -DraftGeneratorPath $draftPath `
                -PowerShellExecutable $powerShellPath `
                -Clock $fixtureClock `
                -TimeZoneProvider $fixtureTimeZoneProvider `
                -ProcessInvoker $processInvoker

            Assert-TestEqual ([string]$contradiction.expectedStatus) ([string]$result.feishuStatus) 'A contradictory collector status was trusted.'
            Assert-TestEqual ([int]$contradiction.expectedExit) ([int]$result.collectorExitCode) 'A contradictory collector exit code was trusted.'
            Assert-TestEqual '' (Get-TestArgumentValue $calls[1].arguments '-FeishuRunId') 'A contradiction exposed a generator handoff.'
        }
    }

    Invoke-TestCase "Scheduled wrapper computes the default date in Asia Shanghai" {
        $calls = New-Object System.Collections.Generic.List[object]
        $clockState = [pscustomobject]@{ clockCalls = 0; zoneCalls = 0 }
        $clock = {
            $clockState.clockCalls++
            return [DateTimeOffset]::Parse("2026-07-12T16:05:00Z", [System.Globalization.CultureInfo]::InvariantCulture)
        }.GetNewClosure()
        $zone = [System.TimeZoneInfo]::CreateCustomTimeZone(
            "Asia/Shanghai",
            [TimeSpan]::FromHours(8),
            "Asia/Shanghai",
            "Asia/Shanghai"
        )
        $timeZoneProvider = {
            $clockState.zoneCalls++
            return $zone
        }.GetNewClosure()
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            [void]$calls.Add([pscustomobject]@{ arguments = @($ArgumentList) })
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()

        $result = Invoke-InternDailyScheduledRun `
            -ConfigPath $fixtureConfigPath `
            -CollectorPath $collectorPath `
            -DraftGeneratorPath $draftPath `
            -PowerShellExecutable $powerShellPath `
            -Clock $clock `
            -TimeZoneProvider $timeZoneProvider `
            -ProcessInvoker $processInvoker

        Assert-TestEqual 1 ([int]$clockState.clockCalls) "The default date clock was not called exactly once."
        Assert-TestEqual 1 ([int]$clockState.zoneCalls) "The timezone provider was not called exactly once."
        Assert-TestEqual "2026-07-13" $result.date "The default date did not use Asia/Shanghai."
        Assert-TestEqual "2026-07-13" (Get-TestArgumentValue $calls[0].arguments "-Date") "The collector received the machine-local date."
        Assert-TestEqual "2026-07-13" (Get-TestArgumentValue $calls[1].arguments "-Date") "The generator received the machine-local date."
    }

    Invoke-TestCase "Scheduled wrapper still generates a draft when collector invocation throws" {
        $processState = [pscustomobject]@{ calls = 0 }
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            $processState.calls++
            if ($processState.calls -eq 1) {
                throw "Fictional collector invocation failure."
            }
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()

        $result = Invoke-InternDailyScheduledRun `
            -ConfigPath $fixtureConfigPath `
            -Date "2026-07-12" `
            -CollectorPath $collectorPath `
            -DraftGeneratorPath $draftPath `
            -PowerShellExecutable $powerShellPath `
            -Clock $fixtureClock `
            -TimeZoneProvider $fixtureTimeZoneProvider `
            -ProcessInvoker $processInvoker

        Assert-TestEqual 2 ([int]$processState.calls) "The draft generator did not run after a thrown collector invocation."
        Assert-TestEqual 1 ([int]$result.collectorExitCode) "A thrown collector invocation was not mapped to failure."
        Assert-TestEqual 0 ([int]$result.draftExitCode) "The draft generator failed after an independent collector exception."
    }

    Invoke-TestCase "Scheduled wrapper still generates a draft when collector returns no result" {
        $processState = [pscustomobject]@{ calls = 0 }
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            $processState.calls++
            if ($processState.calls -eq 1) {
                return
            }
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()

        $result = Invoke-InternDailyScheduledRun `
            -ConfigPath $fixtureConfigPath `
            -Date "2026-07-12" `
            -CollectorPath $collectorPath `
            -DraftGeneratorPath $draftPath `
            -PowerShellExecutable $powerShellPath `
            -Clock $fixtureClock `
            -TimeZoneProvider $fixtureTimeZoneProvider `
            -ProcessInvoker $processInvoker

        Assert-TestEqual 2 ([int]$processState.calls) "The draft generator did not run after an empty collector result."
        Assert-TestEqual 1 ([int]$result.collectorExitCode) "An empty collector result was not mapped to failure."
        Assert-TestEqual 0 ([int]$result.draftExitCode) "The draft generator failed after an empty collector result."
    }

    Invoke-TestCase "Scheduled wrapper still generates a draft when collector result is malformed" {
        $processState = [pscustomobject]@{ calls = 0 }
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            $processState.calls++
            if ($processState.calls -eq 1) {
                return [pscustomobject]@{ fictionalStatus = "malformed" }
            }
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()

        $result = Invoke-InternDailyScheduledRun `
            -ConfigPath $fixtureConfigPath `
            -Date "2026-07-12" `
            -CollectorPath $collectorPath `
            -DraftGeneratorPath $draftPath `
            -PowerShellExecutable $powerShellPath `
            -Clock $fixtureClock `
            -TimeZoneProvider $fixtureTimeZoneProvider `
            -ProcessInvoker $processInvoker

        Assert-TestEqual 2 ([int]$processState.calls) "The draft generator did not run after a malformed collector result."
        Assert-TestEqual 1 ([int]$result.collectorExitCode) "A malformed collector result was not mapped to failure."
        Assert-TestEqual 0 ([int]$result.draftExitCode) "The draft generator failed after a malformed collector result."
    }

    Invoke-TestCase "Scheduled wrapper command contains no credential material" {
        $calls = New-Object System.Collections.Generic.List[object]
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            [void]$calls.Add([pscustomobject]@{ arguments = @($ArgumentList) })
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()
        $null = Invoke-InternDailyScheduledRun `
            -ConfigPath $fixtureConfigPath `
            -Date "2026-07-12" `
            -CollectorPath $collectorPath `
            -DraftGeneratorPath $draftPath `
            -PowerShellExecutable $powerShellPath `
            -Clock $fixtureClock `
            -TimeZoneProvider $fixtureTimeZoneProvider `
            -ProcessInvoker $processInvoker

        foreach ($call in $calls) {
            $commandText = @($call.arguments) -join " "
            foreach ($forbidden in @("credential", "token", "secret", "api_key", "api-key", "authorization", "bearer")) {
                Assert-TestNotContains $commandText $forbidden "A child command contains forbidden credential material."
            }
        }
    }

    Invoke-TestCase "Scheduled wrapper rejects a future explicit date before child calls" {
        $processState = [pscustomobject]@{ calls = 0 }
        $processInvoker = {
            param([string]$Executable, [string[]]$ArgumentList)
            $processState.calls++
            return [pscustomobject]@{ exitCode = 0 }
        }.GetNewClosure()
        $rejected = $false
        try {
            $null = Invoke-InternDailyScheduledRun `
                -ConfigPath $fixtureConfigPath `
                -Date "2026-07-13" `
                -CollectorPath $collectorPath `
                -DraftGeneratorPath $draftPath `
                -PowerShellExecutable $powerShellPath `
                -Clock $fixtureClock `
                -TimeZoneProvider $fixtureTimeZoneProvider `
                -ProcessInvoker $processInvoker
        } catch {
            $rejected = $true
        }
        Assert-TestTrue $rejected "A future explicit date was accepted."
        Assert-TestEqual 0 ([int]$processState.calls) "Future-date rejection occurred after a child process call."
    }

    $fixtureStateDirectory = Join-Path $testRoot ("state-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $fixtureStateDirectory -Force | Out-Null
    $scheduleConfig = New-TestScheduleConfig -StateDirectory $fixtureStateDirectory
    $configReader = {
        param([string]$PathValue)
        return [pscustomobject]@{
            valid = $true
            path = $fixtureConfigPath
            value = $scheduleConfig
        }
    }.GetNewClosure()
    $timeZoneProvider = { return "China Standard Time" }
    $fixtureUser = "fixture-user-" + [guid]::NewGuid().ToString("N")
    $userProvider = { return $fixtureUser }.GetNewClosure()
    $stateOwnerProvider = {
        param([string]$StateDirectory, [object]$Config)
        return $fixtureUser
    }.GetNewClosure()

    Invoke-TestCase "Default config reader remains preview-only without Apply" {
        Write-TestUtf8File $fixtureConfigPath ($scheduleConfig | ConvertTo-Json -Depth 12)
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
            throw "Preview must not call the registrar seam."
        }.GetNewClosure()

        $preview = Register-InternDailySchedule `
            -ConfigPath $fixtureConfigPath `
            -WrapperPath $wrapperPath `
            -PowerShellExecutable $powerShellPath `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider `
            -TaskRegistrar $registrar

        Assert-TestFalse $preview.applied "The default config reader bypassed the -Apply gate."
        Assert-TestEqual 0 ([int]$registrarState.calls) "Preview mode accessed the task scheduler seam."
        Assert-TestEqual "18:00" $preview.definition.trigger.localTime "The default reader changed the schedule definition."
    }

    Invoke-TestCase "Schedule definition fixes 18:00 same_day and single instance" {
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
            throw "Preview must not call the registrar seam."
        }.GetNewClosure()

        $preview = Register-InternDailySchedule `
            -ConfigPath $fixtureConfigPath `
            -WrapperPath $wrapperPath `
            -PowerShellExecutable $powerShellPath `
            -ConfigReader $configReader `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider `
            -TaskRegistrar $registrar

        Assert-TestFalse $preview.applied "Registration applied without -Apply."
        Assert-TestEqual 0 ([int]$registrarState.calls) "Preview mode called the task registrar."
        Assert-TestEqual "daily" $preview.definition.trigger.type "The trigger is not daily."
        Assert-TestEqual "18:00" $preview.definition.trigger.localTime "The trigger time changed."
        Assert-TestEqual "Asia/Shanghai" $preview.definition.trigger.timezone "The trigger timezone changed."
        Assert-TestEqual "same_day" $preview.definition.trigger.dateMode "The date mode changed."
        Assert-TestTrue $preview.definition.settings.startWhenAvailable "Missed-run recovery is disabled."
        Assert-TestEqual "IgnoreNew" $preview.definition.settings.multipleInstances "Overlapping instances are not blocked."
        Assert-TestEqual $fixtureUser $preview.definition.principal.userId "The task principal is not the registering user."
        Assert-TestEqual "Interactive" $preview.definition.principal.logonType "The same-user interactive logon contract changed."
        Assert-TestEqual "current_user_dpapi_and_state_owner" $preview.definition.principal.contextBinding "The user-context binding changed."

        $actionArguments = @($preview.definition.action.argumentList)
        $expectedArguments = @(
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            $wrapperPath,
            "-ConfigPath",
            $fixtureConfigPath
        )
        Assert-TestEqual ([int]$expectedArguments.Count) ([int]$actionArguments.Count) "The task action is not the strict argument allowlist."
        for ($index = 0; $index -lt $expectedArguments.Count; $index++) {
            Assert-TestEqual $expectedArguments[$index] $actionArguments[$index] "The task action argument order changed."
        }
        Assert-TestEqual $wrapperPath (Get-TestArgumentValue $actionArguments "-File") "The task does not call the one-shot wrapper."
        Assert-TestEqual $fixtureConfigPath (Get-TestArgumentValue $actionArguments "-ConfigPath") "The task does not pass the private config reference."
        Assert-TestEqual "" (Get-TestArgumentValue $actionArguments "-Date") "The daily task unexpectedly pins a date."
        $actionText = $actionArguments -join " "
        Assert-TestNotContains $actionText "Collect-FeishuDailyCommunication" "The task bypasses the one-shot wrapper."
        Assert-TestNotContains $actionText "New-InternDailyDraft" "The task bypasses the one-shot wrapper."
        foreach ($forbidden in @("credential", "token", "secret", "api_key", "api-key", "authorization", "bearer")) {
            Assert-TestNotContains $actionText $forbidden "The task action contains forbidden credential material."
        }
    }

    Invoke-TestCase "Schedule definition file probes are injectable" {
        $virtualWrapperPath = Join-Path $testRoot (([guid]::NewGuid().ToString("N")) + ".ps1")
        $virtualPowerShellPath = Join-Path $testRoot (([guid]::NewGuid().ToString("N")) + ".exe")
        $probeState = [pscustomobject]@{
            calls = New-Object System.Collections.Generic.List[string]
            registrarCalls = 0
        }
        $fileProbe = {
            param([string]$Path)
            [void]$probeState.calls.Add($Path)
            return $true
        }.GetNewClosure()
        $registrar = {
            param([object]$Definition)
            $probeState.registrarCalls++
        }.GetNewClosure()

        $preview = Register-InternDailySchedule `
            -ConfigPath $fixtureConfigPath `
            -WrapperPath $virtualWrapperPath `
            -PowerShellExecutable $virtualPowerShellPath `
            -ConfigReader $configReader `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider `
            -FileProbe $fileProbe `
            -TaskRegistrar $registrar

        Assert-TestFalse $preview.applied "A file-probe test unexpectedly applied a task."
        Assert-TestEqual 2 ([int]$probeState.calls.Count) "The file probe did not receive exactly the two executable paths."
        Assert-TestEqual ([System.IO.Path]::GetFullPath($virtualWrapperPath)) $probeState.calls[0] "The wrapper path bypassed the file probe."
        Assert-TestEqual ([System.IO.Path]::GetFullPath($virtualPowerShellPath)) $probeState.calls[1] "The PowerShell path bypassed the file probe."
        Assert-TestEqual 0 ([int]$probeState.registrarCalls) "Preview mode reached the registrar during file-probe testing."
    }

    Invoke-TestCase "Schedule registration is idempotent through same-name replacement" {
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registry = @{}
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
            $registry[$Definition.taskName] = $Definition
        }.GetNewClosure()

        $first = Register-InternDailySchedule `
            -ConfigPath $fixtureConfigPath `
            -Apply `
            -WrapperPath $wrapperPath `
            -PowerShellExecutable $powerShellPath `
            -ConfigReader $configReader `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider `
            -TaskRegistrar $registrar
        $second = Register-InternDailySchedule `
            -ConfigPath $fixtureConfigPath `
            -Apply `
            -WrapperPath $wrapperPath `
            -PowerShellExecutable $powerShellPath `
            -ConfigReader $configReader `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider `
            -TaskRegistrar $registrar

        Assert-TestTrue $first.applied "Explicit -Apply did not use the registrar seam."
        Assert-TestTrue $second.applied "The repeat -Apply did not use the registrar seam."
        Assert-TestEqual 2 ([int]$registrarState.calls) "The fake registrar did not observe both replace operations."
        Assert-TestEqual 1 ([int]$registry.Count) "Repeated registration created more than one task identity."
        Assert-TestEqual $first.taskName $second.taskName "Repeated registration changed the task name."
        Assert-TestEqual "replace_same_name" $second.definition.registration.mode "The idempotent replace contract changed."
        Assert-TestTrue $second.definition.registration.force "The force-replace flag is disabled."
        Assert-TestEqual `
            $first.definition.action.arguments `
            $second.definition.action.arguments `
            "Repeated registration changed the action command."
    }

    Invoke-TestCase "Default task registrar emits the fixed scheduler command" {
        $preview = Register-InternDailySchedule `
            -ConfigPath $fixtureConfigPath `
            -WrapperPath $wrapperPath `
            -PowerShellExecutable $powerShellPath `
            -ConfigReader $configReader `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider
        $definition = $preview.definition

        $schedulerState = [pscustomobject]@{
            actionCalls = 0
            triggerCalls = 0
            settingsCalls = 0
            principalCalls = 0
            registerCalls = 0
            execute = ""
            arguments = ""
            daily = $false
            at = $null
            startWhenAvailable = $false
            multipleInstances = ""
            executionTimeLimit = [TimeSpan]::Zero
            userId = ""
            logonType = ""
            runLevel = ""
            taskName = ""
            force = $false
        }

        & {
            function New-ScheduledTaskAction {
                param([string]$Execute, [string]$Argument)
                $schedulerState.actionCalls++
                $schedulerState.execute = $Execute
                $schedulerState.arguments = $Argument
                return [pscustomobject]@{ kind = "action" }
            }
            function New-ScheduledTaskTrigger {
                param([switch]$Daily, [datetime]$At)
                $schedulerState.triggerCalls++
                $schedulerState.daily = [bool]$Daily
                $schedulerState.at = $At
                return [pscustomobject]@{ kind = "trigger" }
            }
            function New-ScheduledTaskSettingsSet {
                param([switch]$StartWhenAvailable, [object]$MultipleInstances, [TimeSpan]$ExecutionTimeLimit)
                $schedulerState.settingsCalls++
                $schedulerState.startWhenAvailable = [bool]$StartWhenAvailable
                $schedulerState.multipleInstances = [string]$MultipleInstances
                $schedulerState.executionTimeLimit = $ExecutionTimeLimit
                return [pscustomobject]@{ kind = "settings" }
            }
            function New-ScheduledTaskPrincipal {
                param([string]$UserId, [object]$LogonType, [object]$RunLevel)
                $schedulerState.principalCalls++
                $schedulerState.userId = $UserId
                $schedulerState.logonType = [string]$LogonType
                $schedulerState.runLevel = [string]$RunLevel
                return [pscustomobject]@{ kind = "principal" }
            }
            function Register-ScheduledTask {
                param(
                    [string]$TaskName,
                    [string]$Description,
                    [object]$Action,
                    [object]$Trigger,
                    [object]$Settings,
                    [object]$Principal,
                    [switch]$Force
                )
                $schedulerState.registerCalls++
                $schedulerState.taskName = $TaskName
                $schedulerState.force = [bool]$Force
            }

            Invoke-InternDailyTaskRegistrar $definition
        }

        Assert-TestEqual 1 ([int]$schedulerState.actionCalls) "The default registrar created an unexpected action count."
        Assert-TestEqual 1 ([int]$schedulerState.triggerCalls) "The default registrar created an unexpected trigger count."
        Assert-TestEqual 1 ([int]$schedulerState.settingsCalls) "The default registrar created an unexpected settings count."
        Assert-TestEqual 1 ([int]$schedulerState.principalCalls) "The default registrar created an unexpected principal count."
        Assert-TestEqual 1 ([int]$schedulerState.registerCalls) "The default registrar did not issue exactly one replace command."
        Assert-TestEqual $definition.action.executable $schedulerState.execute "The scheduler executable changed."
        Assert-TestEqual $definition.action.arguments $schedulerState.arguments "The scheduler arguments changed."
        Assert-TestTrue $schedulerState.daily "The scheduler trigger is not daily."
        Assert-TestEqual 18 ([int]$schedulerState.at.Hour) "The scheduler trigger hour changed."
        Assert-TestEqual 0 ([int]$schedulerState.at.Minute) "The scheduler trigger minute changed."
        Assert-TestTrue $schedulerState.startWhenAvailable "The scheduler command disables missed-run recovery."
        Assert-TestEqual "IgnoreNew" $schedulerState.multipleInstances "The scheduler command allows overlap."
        Assert-TestEqual 2100 ([int]$schedulerState.executionTimeLimit.TotalSeconds) "The scheduler execution deadline changed."
        Assert-TestEqual $fixtureUser $schedulerState.userId "The scheduler command changed the run user."
        Assert-TestEqual "Interactive" $schedulerState.logonType "The scheduler logon type changed."
        Assert-TestEqual "Limited" $schedulerState.runLevel "The scheduler run level changed."
        Assert-TestEqual $definition.taskName $schedulerState.taskName "The scheduler task name changed."
        Assert-TestTrue $schedulerState.force "The scheduler command is not an idempotent force replacement."
    }

    Invoke-TestCase "Serialized task action preserves a GUID path containing spaces" {
        $serializedRoot = Join-Path $testRoot ("serialized action " + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $serializedRoot -Force | Out-Null
        $serializedWrapperPath = Join-Path $serializedRoot "Invoke fixture wrapper.ps1"
        $serializedConfigPath = Join-Path $serializedRoot (([guid]::NewGuid().ToString("N")) + " config.json")
        Write-TestUtf8File $serializedConfigPath ($scheduleConfig | ConvertTo-Json -Depth 12)
        $escapedConfigPath = $serializedConfigPath.Replace("'", "''")
        $wrapperContent = @"
param([string]`$ConfigPath)
if (-not [string]::Equals(`$ConfigPath, '$escapedConfigPath', [System.StringComparison]::Ordinal)) { exit 41 }
if (`$args.Count -ne 0) { exit 42 }
exit 0
"@
        Write-TestUtf8File $serializedWrapperPath $wrapperContent
        $realPowerShellPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
        $serializedConfigValue = $scheduleConfig
        $serializedReader = {
            param([string]$PathValue)
            return [pscustomobject]@{
                valid = $true
                path = $serializedConfigPath
                value = $serializedConfigValue
            }
        }.GetNewClosure()

        $preview = Register-InternDailySchedule `
            -ConfigPath $serializedConfigPath `
            -WrapperPath $serializedWrapperPath `
            -PowerShellExecutable $realPowerShellPath `
            -ConfigReader $serializedReader `
            -CurrentTimeZoneProvider $timeZoneProvider `
            -CurrentUserProvider $userProvider `
            -StateOwnerProvider $stateOwnerProvider

        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $preview.definition.action.executable
        $startInfo.Arguments = $preview.definition.action.arguments
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        try {
            [void]$process.Start()
            $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
            $standardErrorTask = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(30000)) {
                $process.Kill()
                $process.WaitForExit()
                throw "Serialized action fixture process timed out."
            }
            $null = $standardOutputTask.Result
            $null = $standardErrorTask.Result
            Assert-TestEqual 0 ([int]$process.ExitCode) "The serialized task action did not preserve its GUID fixture arguments."
        } finally {
            $process.Dispose()
        }
    }

    Invoke-TestCase "Default process adapter preserves a trailing backslash argument" {
        $probeRoot = Join-Path $testRoot ("process probe " + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $probeRoot -Force | Out-Null
        $probePath = Join-Path $probeRoot "argument probe.ps1"
        $probeValue = "fictional value " + [guid]::NewGuid().ToString("N") + " with space\"
        $escapedProbeValue = $probeValue.Replace("'", "''")
        $probeContent = @"
param([string]`$Value)
if (-not [string]::Equals(`$Value, '$escapedProbeValue', [System.StringComparison]::Ordinal)) { exit 51 }
if (`$args.Count -ne 0) { exit 52 }
exit 0
"@
        Write-TestUtf8File $probePath $probeContent
        $realPowerShellPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
        $processResult = Invoke-InternDailyScheduledChildProcess `
            -Executable $realPowerShellPath `
            -ArgumentList @(
                "-NoLogo",
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                $probePath,
                "-Value",
                $probeValue
            )
        Assert-TestEqual 0 ([int]$processResult.exitCode) "The default process adapter changed a quoted argument."
    }

    Invoke-TestCase "Machine timezone mismatch fails before registration" {
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
        }.GetNewClosure()
        $rejected = $false
        try {
            $null = Register-InternDailySchedule `
                -ConfigPath $fixtureConfigPath `
                -Apply `
                -WrapperPath $wrapperPath `
                -PowerShellExecutable $powerShellPath `
                -ConfigReader $configReader `
                -CurrentTimeZoneProvider { return "Pacific Standard Time" } `
                -CurrentUserProvider $userProvider `
                -StateOwnerProvider $stateOwnerProvider `
                -TaskRegistrar $registrar
        } catch {
            $rejected = $true
        }
        Assert-TestTrue $rejected "A non-Shanghai machine timezone was accepted."
        Assert-TestEqual 0 ([int]$registrarState.calls) "Timezone rejection occurred after task registration."
    }

    Invoke-TestCase "State owner mismatch fails before registration" {
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
        }.GetNewClosure()
        $otherOwner = "fixture-owner-" + [guid]::NewGuid().ToString("N")
        $otherOwnerProvider = {
            param([string]$StateDirectory, [object]$Config)
            return $otherOwner
        }.GetNewClosure()
        $rejected = $false
        try {
            $null = Register-InternDailySchedule `
                -ConfigPath $fixtureConfigPath `
                -Apply `
                -WrapperPath $wrapperPath `
                -PowerShellExecutable $powerShellPath `
                -ConfigReader $configReader `
                -CurrentTimeZoneProvider $timeZoneProvider `
                -CurrentUserProvider $userProvider `
                -StateOwnerProvider $otherOwnerProvider `
                -TaskRegistrar $registrar
        } catch {
            $rejected = $true
        }
        Assert-TestTrue $rejected "A task user different from the private state owner was accepted."
        Assert-TestEqual 0 ([int]$registrarState.calls) "State-owner rejection occurred after task registration."
    }

    Invoke-TestCase "Default state owner adapter is covered by a filesystem fake" {
        $fictionalOwner = "fixture-owner-" + [guid]::NewGuid().ToString("N")
        $aclState = [pscustomobject]@{ calls = 0; path = "" }
        $owner = & {
            function Get-Acl {
                param([string]$LiteralPath, [object]$ErrorAction)
                $aclState.calls++
                $aclState.path = $LiteralPath
                return [pscustomobject]@{ Owner = $fictionalOwner }
            }
            Get-InternDailyStateDirectoryOwner `
                -StateDirectory $fixtureStateDirectory `
                -Config $scheduleConfig
        }
        Assert-TestEqual 1 ([int]$aclState.calls) "The default owner adapter did not call the filesystem fake exactly once."
        Assert-TestEqual ([System.IO.Path]::GetFullPath($fixtureStateDirectory)) $aclState.path "The owner adapter probed an unexpected path."
        Assert-TestEqual $fictionalOwner $owner "The owner adapter changed the filesystem owner's identity."
    }

    Invoke-TestCase "Non-current-user credential provider fails before registration" {
        $invalidConfig = New-TestScheduleConfig -StateDirectory $fixtureStateDirectory
        $invalidConfig.feishuReadOnlyCollection.credentialProvider = "fictional_unsupported_provider"
        $invalidReader = {
            param([string]$PathValue)
            return [pscustomobject]@{
                valid = $true
                path = $fixtureConfigPath
                value = $invalidConfig
            }
        }.GetNewClosure()
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
        }.GetNewClosure()
        $rejected = $false
        try {
            $null = Register-InternDailySchedule `
                -ConfigPath $fixtureConfigPath `
                -Apply `
                -WrapperPath $wrapperPath `
                -PowerShellExecutable $powerShellPath `
                -ConfigReader $invalidReader `
                -CurrentTimeZoneProvider $timeZoneProvider `
                -CurrentUserProvider $userProvider `
                -StateOwnerProvider $stateOwnerProvider `
                -TaskRegistrar $registrar
        } catch {
            $rejected = $true
        }
        Assert-TestTrue $rejected "A credential provider not bound to the current Windows user was accepted."
        Assert-TestEqual 0 ([int]$registrarState.calls) "Credential-context rejection occurred after task registration."
    }

    Invoke-TestCase "Invalid schedule configuration fails closed" {
        $invalidConfig = New-TestScheduleConfig -LocalTime "17:59" -StateDirectory $fixtureStateDirectory
        $invalidReader = {
            param([string]$PathValue)
            return [pscustomobject]@{
                valid = $true
                path = $fixtureConfigPath
                value = $invalidConfig
            }
        }.GetNewClosure()
        $registrarState = [pscustomobject]@{ calls = 0 }
        $registrar = {
            param([object]$Definition)
            $registrarState.calls++
        }.GetNewClosure()
        $rejected = $false
        try {
            $null = Register-InternDailySchedule `
                -ConfigPath $fixtureConfigPath `
                -Apply `
                -WrapperPath $wrapperPath `
                -PowerShellExecutable $powerShellPath `
                -ConfigReader $invalidReader `
                -CurrentTimeZoneProvider $timeZoneProvider `
                -CurrentUserProvider $userProvider `
                -StateOwnerProvider $stateOwnerProvider `
                -TaskRegistrar $registrar
        } catch {
            $rejected = $true
        }
        Assert-TestTrue $rejected "A non-18:00 schedule was accepted."
        Assert-TestEqual 0 ([int]$registrarState.calls) "Invalid configuration reached task registration."
    }

    Invoke-TestCase "Disabled collection or schedule fails before environment probes and registration" {
        foreach ($disabledConfig in @(
            (New-TestScheduleConfig -CollectionEnabled $false -ScheduleEnabled $true -StateDirectory (Join-Path $testRoot "disabled-collection-state")),
            (New-TestScheduleConfig -CollectionEnabled $true -ScheduleEnabled $false -StateDirectory (Join-Path $testRoot "disabled-schedule-state"))
        )) {
            $probes = [pscustomobject]@{
                timezone = 0
                user = 0
                owner = 0
                file = 0
                registrar = 0
            }
            $configReader = {
                param([string]$PathValue)
                return [pscustomobject]@{
                    valid = $true
                    path = $fixtureConfigPath
                    value = $disabledConfig
                }
            }.GetNewClosure()
            $timeZoneProvider = { $probes.timezone++; return $fixtureShanghaiZone }.GetNewClosure()
            $userProvider = { $probes.user++; return 'fixture\user' }.GetNewClosure()
            $ownerProvider = { param($StateDirectory, $Config); $probes.owner++; return 'fixture\user' }.GetNewClosure()
            $fileProbe = { param($Path); $probes.file++; return $true }.GetNewClosure()
            $registrar = { param($Definition); $probes.registrar++ }.GetNewClosure()

            $threw = $false
            try {
                $null = Register-InternDailySchedule `
                    -ConfigPath $fixtureConfigPath `
                    -WrapperPath $wrapperPath `
                    -PowerShellExecutable $powerShellPath `
                    -ConfigReader $configReader `
                    -CurrentTimeZoneProvider $timeZoneProvider `
                    -CurrentUserProvider $userProvider `
                    -StateOwnerProvider $ownerProvider `
                    -FileProbe $fileProbe `
                    -TaskRegistrar $registrar
            } catch {
                $threw = $true
            }
            Assert-TestTrue $threw "A disabled schedule configuration was accepted."
            Assert-TestEqual 0 ([int]$probes.timezone) "Disabled configuration probed the machine timezone."
            Assert-TestEqual 0 ([int]$probes.user) "Disabled configuration probed the current user."
            Assert-TestEqual 0 ([int]$probes.owner) "Disabled configuration probed the state owner."
            Assert-TestEqual 0 ([int]$probes.file) "Disabled configuration probed files."
            Assert-TestEqual 0 ([int]$probes.registrar) "Disabled configuration attempted registration."
        }
    }
} catch {
    $fatalFailure = $true
    $script:TestsFailed++
    Write-Host "[FATAL] Test setup or execution failed."
    Write-Host "        $($_.Exception.Message)"
    if (-not [string]::IsNullOrWhiteSpace($_.ScriptStackTrace)) {
        Write-Host "        $($_.ScriptStackTrace)"
    }
} finally {
    try {
        $resolvedTestRoot = [System.IO.Path]::GetFullPath($testRoot)
        $resolvedTempBase = [System.IO.Path]::GetFullPath($tempBase).TrimEnd('\', '/')
        $resolvedParent = [System.IO.Path]::GetFullPath((Split-Path -Parent $resolvedTestRoot)).TrimEnd('\', '/')
        $leaf = Split-Path -Leaf $resolvedTestRoot
        if (-not [string]::Equals(
                $resolvedParent,
                $resolvedTempBase,
                [System.StringComparison]::OrdinalIgnoreCase
            ) -or
            -not $leaf.StartsWith($testRootPrefix, [System.StringComparison]::Ordinal) -or
            -not $leaf.EndsWith($testRunId, [System.StringComparison]::Ordinal)) {
            throw "Refusing to remove an unexpected schedule fixture directory."
        }
        if (Test-Path -LiteralPath $resolvedTestRoot) {
            Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
        }
        if (Test-Path -LiteralPath $resolvedTestRoot) {
            throw "Schedule fixture cleanup did not complete."
        }
    } catch {
        $script:TestsFailed++
        Write-Host "[FAIL] Temporary fixture cleanup"
        Write-Host "       $($_.Exception.Message)"
    }
}

Write-Host ""
Write-Host "Passed: $($script:TestsPassed)"
Write-Host "Failed: $($script:TestsFailed)"

if ($fatalFailure -or $script:TestsFailed -gt 0) {
    exit 1
}

Write-Host "All schedule offline tests passed."
