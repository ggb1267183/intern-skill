$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0

$repositoryRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..\.."))
. (Join-Path $repositoryRoot "scripts\InternDailyDraft\Core.ps1")
. (Join-Path $repositoryRoot "scripts\InternDailyDraft\EventWorkstream.ps1")
. (Join-Path $repositoryRoot "scripts\InternDailyDraft\Evaluation.ps1")
. (Join-Path $repositoryRoot "scripts\InternDailyDraft\Reliability.ps1")

function ConvertTo-FeishuPrivacySafeDisplayText {
    param([string]$Text)
    return [string]$Text
}

$script:GitExecutable = (Get-Command git -ErrorAction Stop).Source
$script:Passed = 0
$script:Failed = 0
$script:FixtureDate = "2026-07-20"
$script:StartTime = [DateTime]::ParseExact(
    $script:FixtureDate,
    "yyyy-MM-dd",
    [Globalization.CultureInfo]::InvariantCulture
)
$script:EndTime = $script:StartTime.AddDays(1)
$script:Filters = Get-DefaultFilters ([pscustomobject]@{ filters = $null })
$script:InternIncludeKeywords = @($script:Filters.includeKeywords)
$script:InternProjectKeywords = @($script:Filters.projectKeywords)

$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testRoot = Join-Path $tempBase ("intern-v012-reliability-" + [Guid]::NewGuid().ToString("N"))
[void][System.IO.Directory]::CreateDirectory($testRoot)

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param(
        [object]$Expected,
        [object]$Actual,
        [string]$Message
    )
    if ($Expected -is [array] -or $Actual -is [array]) {
        $expectedJson = @($Expected) | ConvertTo-Json -Compress
        $actualJson = @($Actual) | ConvertTo-Json -Compress
        if ($expectedJson -cne $actualJson) {
            throw "$Message Expected=$expectedJson Actual=$actualJson"
        }
        return
    }
    if ($Expected -cne $Actual) {
        throw "$Message Expected=$Expected Actual=$Actual"
    }
}

function Assert-NotContains {
    param(
        [string]$Text,
        [string]$Marker,
        [string]$Message
    )
    if ($Text.IndexOf($Marker, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        throw $Message
    }
}

function Invoke-Case {
    param(
        [string]$Name,
        [scriptblock]$Body
    )
    try {
        & $Body
        $script:Passed++
        Write-Output "[PASS] $Name"
    } catch {
        $script:Failed++
        Write-Output "[FAIL] $Name"
        Write-Output ([string]$_.Exception.Message)
    }
}

function Write-Utf8File {
    param(
        [string]$Path,
        [string]$Content
    )
    $parent = Split-Path -Parent $Path
    [void][System.IO.Directory]::CreateDirectory($parent)
    $encoding = New-Object System.Text.UTF8Encoding($false, $true)
    [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function New-CodexJsonLine {
    param(
        [string]$Message,
        [string]$Type = "user_message",
        [string]$Role = ""
    )
    $payload = [ordered]@{
        type = $Type
        message = $Message
    }
    if (-not [string]::IsNullOrWhiteSpace($Role)) {
        $payload.role = $Role
    }
    return ([ordered]@{
        timestamp = "$($script:FixtureDate)T08:00:00Z"
        payload = $payload
    } | ConvertTo-Json -Depth 8 -Compress)
}

function New-CodexFixtureRoot {
    param([string]$Name)

    $caseRoot = Join-Path $testRoot $Name
    $codexRoot = Join-Path $caseRoot ".codex"
    $sessions = Join-Path $codexRoot "sessions"
    $archived = Join-Path $codexRoot "archived_sessions"
    [void][System.IO.Directory]::CreateDirectory((Join-Path $sessions "2026\07\20"))
    [void][System.IO.Directory]::CreateDirectory((Join-Path $archived "2026\07\20"))
    return [pscustomobject]@{
        root = $caseRoot
        sessions = $sessions
        archived = $archived
        sessionsDate = Join-Path $sessions "2026\07\20"
        archivedDate = Join-Path $archived "2026\07\20"
    }
}

function New-CodexConfig {
    param(
        [string]$SessionsDirectory,
        [int]$MaxSessions = 0,
        [int]$MaxSessionLines = 1200,
        [bool]$ParseSessionContent = $true
    )
    return [pscustomobject]@{
        sessionsDirectory = $SessionsDirectory
        parseSessionContent = $ParseSessionContent
        maxSessions = $MaxSessions
        maxSessionLines = $MaxSessionLines
        maxTitleChars = 50
        maxDetailsChars = 200
    }
}

function Get-SourceRecord {
    param(
        [object]$Status,
        [string]$InstanceId
    )
    $matches = @(
        Get-SourceStatusRecords $Status |
            Where-Object { [string]$_.sourceInstanceId -ceq $InstanceId }
    )
    Assert-Equal 1 $matches.Count "Expected exactly one source status instance."
    return $matches[0]
}

function Get-CutoffRecord {
    param(
        [object]$Status,
        [object]$SourceRecord
    )
    $matches = @(
        Get-CutoffMetadataRecords $Status |
            Where-Object { [string]$_.cutoffMetadataId -ceq [string]$SourceRecord.cutoffMetadataId }
    )
    Assert-Equal 1 $matches.Count "Expected exactly one cutoff record."
    return $matches[0]
}

function Invoke-GitChecked {
    param([string[]]$Arguments)
    & $script:GitExecutable @Arguments *> $null
    if ($LASTEXITCODE -ne 0) {
        throw "Synthetic Git fixture command failed."
    }
}

try {
    Invoke-Case "maxSessions detects real truncation" {
        $fixture = New-CodexFixtureRoot "max-sessions-truncated"
        Write-Utf8File (Join-Path $fixture.sessionsDate "rollout-11111111-1111-1111-1111-111111111111.jsonl") (New-CodexJsonLine "intern-skill reliability one")
        Write-Utf8File (Join-Path $fixture.sessionsDate "rollout-22222222-2222-2222-2222-222222222222.jsonl") (New-CodexJsonLine "intern-skill reliability two")
        $status = New-SourceStatus
        [void](Get-CodexSessionEvents (New-CodexConfig $fixture.sessions 1 1200) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $status)
        $record = Get-SourceRecord $status "codex:sessions"
        $cutoff = Get-CutoffRecord $status $record
        Assert-Equal "truncated" $record.status "maxSessions overflow did not produce truncated."
        Assert-Equal "item_limit" $cutoff.cutoffKind "maxSessions overflow used the wrong cutoff kind."
        Assert-Equal "limit_reached" $cutoff.reasonCode "maxSessions overflow lost limit_reached."
        Assert-True ([bool]$cutoff.wasTruncated) "maxSessions overflow was not marked truncated."
    }

    Invoke-Case "maxSessions equality remains complete" {
        $fixture = New-CodexFixtureRoot "max-sessions-equal"
        Write-Utf8File (Join-Path $fixture.sessionsDate "rollout-33333333-3333-3333-3333-333333333333.jsonl") (New-CodexJsonLine "intern-skill equality")
        $status = New-SourceStatus
        [void](Get-CodexSessionEvents (New-CodexConfig $fixture.sessions 1 1200) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $status)
        $record = Get-SourceRecord $status "codex:sessions"
        $cutoff = Get-CutoffRecord $status $record
        Assert-Equal "ok" $record.status "Exactly maxSessions was incorrectly truncated."
        Assert-True ([bool]$cutoff.isComplete) "Exactly maxSessions was not complete."
        Assert-True (-not [bool]$cutoff.wasTruncated) "Exactly maxSessions was marked truncated."
    }

    Invoke-Case "maxSessionLines uses limit plus one" {
        $fixture = New-CodexFixtureRoot "max-lines-truncated"
        $lines = @(
            (New-CodexJsonLine "intern-skill line one"),
            (New-CodexJsonLine "intern-skill line two" "agent_message" "assistant")
        )
        Write-Utf8File (Join-Path $fixture.sessionsDate "rollout-44444444-4444-4444-4444-444444444444.jsonl") ($lines -join "`n")
        $status = New-SourceStatus
        [void](Get-CodexSessionEvents (New-CodexConfig $fixture.sessions 0 1) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $status)
        $record = Get-SourceRecord $status "codex:sessions"
        $cutoff = Get-CutoffRecord $status $record
        Assert-Equal "truncated" $record.status "A real line overflow did not produce truncated."
        Assert-Equal "line_limit" $cutoff.cutoffKind "A line overflow used the wrong cutoff kind."
        Assert-Equal 1 $cutoff.configuredLimit "A line overflow lost the configured limit."
    }

    Invoke-Case "maxSessionLines equality remains complete" {
        $fixture = New-CodexFixtureRoot "max-lines-equal"
        Write-Utf8File (Join-Path $fixture.sessionsDate "rollout-55555555-5555-5555-5555-555555555555.jsonl") (New-CodexJsonLine "intern-skill exact line")
        $status = New-SourceStatus
        [void](Get-CodexSessionEvents (New-CodexConfig $fixture.sessions 0 1) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $status)
        $record = Get-SourceRecord $status "codex:sessions"
        $cutoff = Get-CutoffRecord $status $record
        Assert-Equal "ok" $record.status "Exactly maxSessionLines was incorrectly truncated."
        Assert-True ([bool]$cutoff.isComplete) "Exactly maxSessionLines was not complete."
    }

    Invoke-Case "active succeeds while archived JSONL is partial" {
        $fixture = New-CodexFixtureRoot "active-archived-partial"
        Write-Utf8File (Join-Path $fixture.sessionsDate "rollout-66666666-6666-6666-6666-666666666666.jsonl") (New-CodexJsonLine "intern-skill active evidence")
        $archivedLines = @(
            (New-CodexJsonLine "intern-skill archived evidence"),
            '{"timestamp":',
            (New-CodexJsonLine "intern-skill archived result" "agent_message" "assistant")
        )
        Write-Utf8File (Join-Path $fixture.archivedDate "rollout-77777777-7777-7777-7777-777777777777.jsonl") ($archivedLines -join "`n")
        $status = New-SourceStatus
        $events = @(Get-CodexSessionEvents (New-CodexConfig $fixture.sessions) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $status)
        $active = Get-SourceRecord $status "codex:sessions"
        $archived = Get-SourceRecord $status "codex:archived_sessions"
        Assert-Equal "ok" $active.status "The active instance did not remain successful."
        Assert-Equal "partial" $archived.status "The archived instance did not report partial."
        Assert-Equal 1 $archived.parseFailures "The JSON parse failure count is wrong."
        Assert-Equal 1 $archived.recordsRejected "The rejected JSON record count is wrong."
        Assert-True ($events.Count -ge 2) "Safe events around a damaged JSONL line were lost."
        Assert-Equal "partial" $status.codexStatus "The aggregate Codex compatibility status is wrong."
    }

    Invoke-Case "Codex open decode and JSON failures use separate counters" {
        $missingRead = Read-ReliabilityUtf8Lines -Path (Join-Path $testRoot "not-present.jsonl") -LineLimit 1
        Assert-Equal 1 $missingRead.openFailures "A missing file did not increment openFailures."
        Assert-Equal 0 $missingRead.readFailures "A missing file incorrectly incremented readFailures."
        Assert-Equal 0 $missingRead.decodeFailures "A missing file incorrectly incremented decodeFailures."

        $fixture = New-CodexFixtureRoot "codex-decode"
        $invalidPath = Join-Path $fixture.sessionsDate "rollout-88888888-8888-8888-8888-888888888888.jsonl"
        [System.IO.File]::WriteAllBytes($invalidPath, [byte[]](0xC3, 0x28))
        $status = New-SourceStatus
        [void](Get-CodexSessionEvents (New-CodexConfig $fixture.sessions) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $status)
        $record = Get-SourceRecord $status "codex:sessions"
        Assert-Equal 0 $record.openFailures "A decode failure incorrectly incremented openFailures."
        Assert-Equal 1 $record.decodeFailures "A strict Codex decode failure was not counted."
        Assert-Equal 0 $record.parseFailures "A decode failure incorrectly incremented parseFailures."
        Assert-Equal "read_failed" $record.status "A strict Codex decode failure did not fail closed."
    }

    Invoke-Case "missing disabled not configured and policy blocked are distinct" {
        $missingStatus = New-SourceStatus
        $missingPath = Join-Path $testRoot "missing-codex\sessions"
        [void](Get-CodexSessionEvents (New-CodexConfig $missingPath) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $missingStatus)
        Assert-Equal "unavailable" (Get-SourceRecord $missingStatus "codex:sessions").status "Missing directory was not unavailable."

        $disabledStatus = New-SourceStatus
        $disabledConfig = [pscustomobject]@{ enabled = $false; sessionsDirectory = $missingPath }
        [void](Get-CodexSessionEvents $disabledConfig $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $disabledStatus)
        Assert-Equal "disabled" (Get-SourceRecord $disabledStatus "codex:sessions").status "Disabled source was not disabled."

        $notConfiguredStatus = New-SourceStatus
        [void](Get-CodexSessionEvents $null $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $notConfiguredStatus)
        Assert-Equal "not_configured" (Get-SourceRecord $notConfiguredStatus "codex:sessions").status "Missing configuration was not not_configured."

        $fixture = New-CodexFixtureRoot "policy-blocked"
        $blockedStatus = New-SourceStatus
        [void](Get-CodexSessionEvents (New-CodexConfig $fixture.sessions 0 1200 $false) $script:StartTime $script:EndTime $script:FixtureDate $script:Filters $blockedStatus)
        Assert-Equal "policy_blocked" (Get-SourceRecord $blockedStatus "codex:sessions").status "Content policy block was not policy_blocked."
    }

    Invoke-Case "two Git repositories preserve success when one fails" {
        $today = Get-Date
        $date = $today.ToString("yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture)
        $start = $today.Date
        $end = $start.AddDays(1)
        $goodRepo = Join-Path $testRoot "git-good"
        [void][System.IO.Directory]::CreateDirectory($goodRepo)
        Invoke-GitChecked @("-C", $goodRepo, "init", "-q")
        Invoke-GitChecked @("-C", $goodRepo, "config", "user.email", "fixture@example.invalid")
        Invoke-GitChecked @("-C", $goodRepo, "config", "user.name", "Reliability Fixture")
        Write-Utf8File (Join-Path $goodRepo "baseline.txt") "baseline"
        Invoke-GitChecked @("-C", $goodRepo, "add", "baseline.txt")
        Invoke-GitChecked @("-C", $goodRepo, "commit", "-q", "-m", "fixture baseline")
        Write-Utf8File (Join-Path $goodRepo "evidence.txt") "safe evidence"

        $status = New-SourceStatus
        $goodEvents = @(Get-GitEvents $goodRepo $start $end $date $status)
        $badEvents = @(Get-GitEvents (Join-Path $testRoot "git-missing") $start $end $date $status)
        $records = @(Get-SourceStatusRecords $status | Where-Object { $_.sourceType -ceq "git" })
        Assert-Equal 2 $records.Count "Git did not create one status per configured repository."
        Assert-Equal 1 @($records | Where-Object { $_.status -in @("ok", "empty") }).Count "The successful Git repository lost its status."
        Assert-Equal 1 @($records | Where-Object { $_.status -eq "unavailable" }).Count "The failed Git repository did not remain independent."
        Assert-True ($goodEvents.Count -gt 0) "Successful Git evidence was discarded."
        Assert-Equal 0 $badEvents.Count "A missing repository produced evidence."
        Assert-Equal "partial" $status.gitStatus "Mixed Git results did not aggregate to partial."
    }

    Invoke-Case "Git checks every subprocess exit code and preserves safe evidence" {
        $fakeRepo = Join-Path $testRoot "git-command-failure"
        [void][System.IO.Directory]::CreateDirectory($fakeRepo)
        $previousGitExecutable = $script:GitExecutable
        try {
            $script:GitExecutable = Join-Path $PSScriptRoot "fixtures\git-log-failure.cmd"
            $status = New-SourceStatus
            $events = @(Get-GitEvents $fakeRepo $script:StartTime $script:EndTime $script:FixtureDate $status)
            $record = Get-SourceRecord $status "git:1"
            Assert-Equal 1 $record.commandFailures "The failing Git log exit code was not counted."
            Assert-Equal "partial" $record.status "A single Git subprocess failure did not produce partial."
            Assert-True ($events.Count -gt 0) "Safe workspace evidence was discarded after a Git subprocess failure."
        } finally {
            $script:GitExecutable = $previousGitExecutable
        }
    }

    Invoke-Case "unconfigured Git does not scan" {
        $status = New-SourceStatus
        $events = @(Get-GitEvents $null $script:StartTime $script:EndTime $script:FixtureDate $status)
        $record = Get-SourceRecord $status "git:1"
        Assert-Equal 0 $events.Count "Unconfigured Git produced evidence."
        Assert-Equal "not_configured" $record.status "Unconfigured Git did not report not_configured."
        Assert-Equal 0 $record.commandFailures "Unconfigured Git executed a command."
    }

    Invoke-Case "Manual Notes rejects non-strict UTF-8 safely" {
        $notesPath = Join-Path $testRoot "manual-invalid\notes.md"
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $notesPath))
        [System.IO.File]::WriteAllBytes($notesPath, [byte[]](0xC3, 0x28))
        $status = New-SourceStatus
        $config = [pscustomobject]@{ enabled = $true; manualNotesPath = $notesPath }
        $events = @(Get-ManualFeishuEvents $config $script:FixtureDate $status)
        $record = Get-SourceRecord $status "manual_notes:configured"
        $cutoff = Get-CutoffRecord $status $record
        Assert-Equal 0 $events.Count "Invalid UTF-8 Manual Notes produced evidence."
        Assert-Equal "read_failed" $record.status "Invalid UTF-8 did not fail closed."
        Assert-Equal 1 $record.decodeFailures "Invalid UTF-8 did not increment decodeFailures."
        Assert-True (-not [bool]$cutoff.isComplete) "Invalid UTF-8 claimed complete coverage."
        Assert-Equal "read_failed" $cutoff.reasonCode "Invalid UTF-8 used an unsafe cutoff reason."
    }

    Invoke-Case "Manual Notes parse failure preserves other safe lines" {
        $notesPath = Join-Path $testRoot "manual-partial\notes.md"
        Write-Utf8File $notesPath ("safe manual evidence`n" + [char]0 + "invalid")
        $status = New-SourceStatus
        $config = [pscustomobject]@{ enabled = $true; manualNotesPath = $notesPath }
        $events = @(Get-ManualFeishuEvents $config $script:FixtureDate $status)
        $record = Get-SourceRecord $status "manual_notes:configured"
        Assert-Equal 1 $events.Count "A safe Manual Notes line was lost."
        Assert-Equal "partial" $record.status "A Manual Notes parse failure did not produce partial."
        Assert-Equal 1 $record.parseFailures "Manual Notes parseFailures is wrong."
    }

    Invoke-Case "empty completeness gate cannot be bypassed" {
        $notesPath = Join-Path $testRoot "manual-empty\notes.md"
        Write-Utf8File $notesPath ""
        $status = New-SourceStatus
        $config = [pscustomobject]@{ enabled = $true; manualNotesPath = $notesPath }
        [void](Get-ManualFeishuEvents $config $script:FixtureDate $status)
        $record = Get-SourceRecord $status "manual_notes:configured"
        $cutoff = Get-CutoffRecord $status $record
        Assert-Equal "empty" $record.status "A complete zero-accept source was not empty."
        Assert-Equal 0 $record.recordsAccepted "Empty accepted records is not zero."
        Assert-True ([bool]$cutoff.isComplete) "Empty did not require complete coverage."
        Assert-True (-not [bool]$cutoff.wasTruncated) "Empty allowed truncation."

        $threw = $false
        try {
            [void](New-SourceStatusRecord `
                -SourceType "manual_notes" `
                -SourceInstanceId "manual_notes:bypass" `
                -Configured $true `
                -Enabled $true `
                -Status "empty" `
                -Completeness "complete" `
                -DecodeFailures 1 `
                -SafeFailureCodes @("decode_failed") `
                -WindowStart "$($script:FixtureDate)T00:00:00Z" `
                -WindowEnd "$($script:FixtureDate)T23:59:59Z" `
                -IsComplete $true `
                -ReasonCode "complete")
        } catch {
            $threw = $true
        }
        Assert-True $threw "Runtime construction allowed an invalid empty status."
    }

    Invoke-Case "CutoffMetadata distinguishes all reliability outcomes" {
        $windowStart = "$($script:FixtureDate)T00:00:00Z"
        $windowEnd = "$($script:FixtureDate)T23:59:59Z"
        $cases = @(
            [pscustomobject]@{ status = "not_configured"; configured = $false; enabled = $false; completeness = "not_attempted"; reason = "not_configured"; failures = @("source_not_configured") },
            [pscustomobject]@{ status = "disabled"; configured = $true; enabled = $false; completeness = "not_attempted"; reason = "disabled"; failures = @("source_disabled") },
            [pscustomobject]@{ status = "empty"; configured = $true; enabled = $true; completeness = "complete"; reason = "complete"; failures = @() },
            [pscustomobject]@{ status = "partial"; configured = $true; enabled = $true; completeness = "partial"; reason = "partial_failure"; failures = @("verification_failed") },
            [pscustomobject]@{ status = "policy_blocked"; configured = $true; enabled = $true; completeness = "not_attempted"; reason = "policy_blocked"; failures = @("policy_blocked") },
            [pscustomobject]@{ status = "read_failed"; configured = $true; enabled = $true; completeness = "partial"; reason = "read_failed"; failures = @("read_failed") }
        )
        foreach ($case in $cases) {
            $result = New-SourceStatusRecord `
                -SourceType "manual_notes" `
                -SourceInstanceId ("manual_notes:" + [string]$case.status) `
                -Configured ([bool]$case.configured) `
                -Enabled ([bool]$case.enabled) `
                -Status ([string]$case.status) `
                -Completeness ([string]$case.completeness) `
                -SafeFailureCodes @($case.failures) `
                -WindowStart $windowStart `
                -WindowEnd $windowEnd `
                -IsComplete ([string]$case.completeness -ceq "complete") `
                -ReasonCode ([string]$case.reason)
            Assert-Equal ([string]$case.reason) $result.cutoff.reasonCode "A reliability outcome lost its distinct cutoff reason."
            Assert-Equal ([string]$case.status) $result.status.status "A reliability outcome changed status."
        }
    }

    Invoke-Case "CutoffMetadata rejects private paths cursors and error text" {
        $privateMarker = "C:\private\sentinel\secret.txt"
        $errorMarker = "remote said secret body"
        $cutoff = New-CutoffMetadata `
            -SourceStatusId "source-status:codex:codex:test:20260720000000" `
            -WindowStart $privateMarker `
            -WindowEnd $errorMarker `
            -IsComplete $false `
            -LastObservedCursor $privateMarker `
            -CoverageStart $errorMarker `
            -Watermark $privateMarker `
            -ReasonCode $errorMarker
        $json = $cutoff | ConvertTo-Json -Depth 8 -Compress
        Assert-NotContains $json $privateMarker "CutoffMetadata retained a private path or cursor."
        Assert-NotContains $json $errorMarker "CutoffMetadata retained raw error text."
        Assert-Equal "unknown_failure" $cutoff.reasonCode "Unsafe reason text was not normalized."
        Assert-Equal $null $cutoff.lastObservedCursor "Unsafe cursor text was retained."
        Assert-Equal $null $cutoff.coverageStart "Unsafe coverage text was retained."
        Assert-Equal $null $cutoff.watermark "Unsafe watermark text was retained."

        $sourceResult = New-SourceStatusRecord `
            -SourceType "manual_notes" `
            -SourceInstanceId ("manual_notes:" + $privateMarker) `
            -Configured $true `
            -Enabled $true `
            -Status "read_failed" `
            -Completeness "partial" `
            -SafeFailureCodes @("read_failed") `
            -WindowStart "$($script:FixtureDate)T00:00:00Z" `
            -WindowEnd "$($script:FixtureDate)T23:59:59Z" `
            -IsComplete $false `
            -ReasonCode "read_failed"
        $sourceJson = $sourceResult | ConvertTo-Json -Depth 8 -Compress
        Assert-NotContains $sourceJson $privateMarker "SourceStatus retained a private source instance path."
    }

    Invoke-Case "all Feishu sources disabled remain disabled in audit" {
        $status = New-SourceStatus
        $records = @(
            Get-SourceStatusRecords $status |
                Where-Object { [string]$_.sourceType -in @(
                    "feishu_communication",
                    "feishu_polling",
                    "feishu_event"
                ) }
        )
        Assert-Equal 3 $records.Count "The three Feishu audit source instances were not present."
        Assert-Equal 3 @($records | Where-Object { $_.status -eq "disabled" }).Count "A disabled Feishu source changed audit status."
    }

    Invoke-Case "legacy Feishu statuses map to unified safe statuses" {
        $status = New-SourceStatus
        $status.feishuCommunicationStatus = "partial"
        $status.feishuCommunicationRecordsRead = 2
        $status.feishuCommunicationRecordsAccepted = 1
        $status.feishuCommunicationRecordsRejected = 1
        $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        $status.feishuEventReceiverStatus = "partial"
        $status.feishuEventMessagesActive = 2
        $status.feishuEventCandidatesAccepted = 1
        $status.feishuEventHadGap = $true
        $records = @(Get-SourceStatusRecords $status)
        $communication = @($records | Where-Object { $_.sourceType -ceq "feishu_communication" })[0]
        $polling = @($records | Where-Object { $_.sourceType -ceq "feishu_polling" })[0]
        $event = @($records | Where-Object { $_.sourceType -ceq "feishu_event" })[0]
        Assert-Equal "partial" $communication.status "Feishu communication did not map to partial."
        Assert-Equal "policy_blocked" $polling.status "Feishu polling policy status did not map to policy_blocked."
        Assert-Equal "partial" $event.status "Feishu event gap did not map to partial."
        $serialized = $records | ConvertTo-Json -Depth 10 -Compress
        Assert-NotContains $serialized "policy_unconfirmed" "A legacy diagnostic escaped into unified SourceStatus."
    }

    Invoke-Case "runtime records match strict schema property surfaces" {
        $sourceSchema = Get-Content `
            -LiteralPath (Join-Path $repositoryRoot "references\source-status.schema.json") `
            -Raw `
            -Encoding UTF8 |
            ConvertFrom-Json -ErrorAction Stop
        $cutoffSchema = Get-Content `
            -LiteralPath (Join-Path $repositoryRoot "references\cutoff-metadata.schema.json") `
            -Raw `
            -Encoding UTF8 |
            ConvertFrom-Json -ErrorAction Stop
        Assert-Equal "https://json-schema.org/draft/2020-12/schema" $sourceSchema.'$schema' "SourceStatus schema draft changed."
        Assert-Equal "https://json-schema.org/draft/2020-12/schema" $cutoffSchema.'$schema' "CutoffMetadata schema draft changed."
        Assert-True (-not [bool]$sourceSchema.additionalProperties) "SourceStatus schema is not strict."
        Assert-True (-not [bool]$cutoffSchema.additionalProperties) "CutoffMetadata schema is not strict."

        $status = New-SourceStatus
        $sourceRecords = @(Get-SourceStatusRecords $status)
        $cutoffRecords = @(Get-CutoffMetadataRecords $status)
        $requiredSourceNames = @($sourceSchema.required | Sort-Object)
        $requiredCutoffNames = @($cutoffSchema.required | Sort-Object)
        foreach ($record in $sourceRecords) {
            $actualNames = @($record.PSObject.Properties.Name | Sort-Object)
            Assert-Equal $requiredSourceNames $actualNames "A SourceStatus record has missing or extra properties."
            foreach ($countName in @(
                "recordsObserved",
                "recordsAccepted",
                "recordsRejected",
                "recordsWithdrawn",
                "openFailures",
                "readFailures",
                "decodeFailures",
                "parseFailures",
                "commandFailures",
                "enumerationFailures",
                "verificationFailures"
            )) {
                Assert-True ($record.$countName -is [int]) "A SourceStatus count is not an integer."
                Assert-True ([int]$record.$countName -ge 0) "A SourceStatus count is negative."
            }
        }
        foreach ($cutoff in $cutoffRecords) {
            $actualNames = @($cutoff.PSObject.Properties.Name | Sort-Object)
            Assert-Equal $requiredCutoffNames $actualNames "A CutoffMetadata record has missing or extra properties."
        }
        Assert-Equal $sourceRecords.Count $cutoffRecords.Count "SourceStatus and CutoffMetadata are not one-to-one."
    }
} finally {
    $resolvedRoot = [System.IO.Path]::GetFullPath($testRoot)
    $expectedPrefix = [System.IO.Path]::Combine($tempBase, "intern-v012-reliability-")
    if ($resolvedRoot.StartsWith($expectedPrefix, [StringComparison]::OrdinalIgnoreCase) -and
        (Test-Path -LiteralPath $resolvedRoot -PathType Container)) {
        Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
    }
}

Write-Output ""
Write-Output "Passed: $script:Passed"
Write-Output "Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
Write-Output "All v0.12 Reliability tests passed."
