function New-SourceStatus {
    $sourceStatuses = New-Object System.Collections.Generic.List[object]
    $cutoffMetadata = New-Object System.Collections.Generic.List[object]
    $legacyStatus = [pscustomobject][ordered]@{
        codexSessionsScanned = 0
        codexSessionsIncluded = 0
        codexSessionsSkipped = 0
        codexRecordsIncluded = 0
        codexStatus = "not_configured"
        gitRepositoriesConfigured = 0
        gitCommitsFound = 0
        gitWorkspaceChanges = 0
        gitStatus = "ok"
        manualNotesStatus = "missing"
        feishuCommunicationStatus = "disabled"
        feishuCommunicationRecordsRead = 0
        feishuCommunicationRecordsAccepted = 0
        feishuCommunicationRecordsFiltered = 0
        feishuCommunicationRecordsHidden = 0
        feishuCommunicationRecordsRejected = 0
        feishuCommunicationConflicts = 0
        feishuReadOnlyCollectionStatus = "disabled"
        topicWindowStatus = "not_applicable"
        directChatsConfigured = 0
        groupChatsDiscovered = 0
        chatsProcessed = 0
        messagesFetched = 0
        messagesDeduplicated = 0
        messagesWithdrawn = 0
        messagesSubmittedToModel = 0
        candidatesReturned = 0
        candidatesCommunication = 0
        candidatesReviewOnly = 0
        candidatesHidden = 0
        candidatesRejected = 0
        fetchFailures = 0
        modelBatchFailures = 0
        unsupportedMessages = 0
        feishuEventReceiverStatus = "disabled"
        feishuEventCoverageMode = "not_configured"
        feishuEventCoverageStatus = "not_available"
        feishuEventCoverageStart = "not_available"
        feishuEventWatermark = "not_available"
        feishuEventHadGap = $false
        feishuEventGapReason = "none"
        feishuEventEditCoverage = "not_configured"
        feishuEventMessagesActive = 0
        feishuEventRecalls = 0
        feishuEventRecallReconciliation = "not_available"
        feishuEventCandidatesAccepted = 0
        feishuEventCandidatesWithdrawn = 0
        feishuEventCandidatesRejected = 0
        githubStatus = "disabled"
        eventsCollected = 0
        eventsAfterDedup = 0
        duplicatesCollapsed = 0
        dedupKeyCollisions = 0
        _reliabilitySourceStatuses = $sourceStatuses
        _reliabilityCutoffMetadata = $cutoffMetadata
        _reliabilityInstanceCounters = @{}
        _reliabilityWindowStart = "1970-01-01T00:00:00.0000000+00:00"
        _reliabilityWindowEnd = "1970-01-02T00:00:00.0000000+00:00"
    }
    $legacyStatus | Add-Member -MemberType ScriptProperty -Name sourceStatuses -Value {
        @(Get-SourceStatusRecords -SourceStatus $this)
    }
    $legacyStatus | Add-Member -MemberType ScriptProperty -Name cutoffMetadata -Value {
        @(Get-CutoffMetadataRecords -SourceStatus $this)
    }
    return $legacyStatus
}

function ConvertTo-ReliabilityDateTimeString {
    param([object]$Value)

    if ($Value -is [DateTimeOffset]) {
        return ([DateTimeOffset]$Value).ToUniversalTime().ToString(
            "o",
            [Globalization.CultureInfo]::InvariantCulture
        )
    }

    $dateTime = [DateTime]$Value
    if ($dateTime.Kind -eq [DateTimeKind]::Utc) {
        return $dateTime.ToString("o", [Globalization.CultureInfo]::InvariantCulture)
    }
    $unspecified = [DateTime]::SpecifyKind($dateTime, [DateTimeKind]::Unspecified)
    $offsetValue = New-Object DateTimeOffset($unspecified, [TimeSpan]::FromHours(8))
    return $offsetValue.ToString("o", [Globalization.CultureInfo]::InvariantCulture)
}

function Get-ReliabilityDateWindow {
    param([string]$Date)

    $start = [DateTime]::MinValue
    if (-not [DateTime]::TryParseExact(
        $Date,
        "yyyy-MM-dd",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None,
        [ref]$start
    )) {
        $start = [DateTime]::SpecifyKind([DateTime]"1970-01-01", [DateTimeKind]::Unspecified)
    }
    return [pscustomobject][ordered]@{
        start = ConvertTo-ReliabilityDateTimeString $start
        end = ConvertTo-ReliabilityDateTimeString $start.AddDays(1)
    }
}

function Get-ReliabilitySafeWindow {
    param(
        [string]$WindowStart,
        [string]$WindowEnd
    )

    $startValue = [DateTimeOffset]::MinValue
    $endValue = [DateTimeOffset]::MinValue
    $startValid = [DateTimeOffset]::TryParse(
        [string]$WindowStart,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind,
        [ref]$startValue
    )
    if (-not $startValid) {
        $startValue = [DateTimeOffset]::Parse(
            "1970-01-01T00:00:00Z",
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind
        )
    }
    $endValid = [DateTimeOffset]::TryParse(
        [string]$WindowEnd,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind,
        [ref]$endValue
    )
    if (-not $endValid -or $endValue -le $startValue) {
        $endValue = $startValue.AddDays(1)
    }
    return [pscustomobject][ordered]@{
        start = $startValue.ToString(
            "o",
            [Globalization.CultureInfo]::InvariantCulture
        )
        end = $endValue.ToString(
            "o",
            [Globalization.CultureInfo]::InvariantCulture
        )
    }
}

function Get-ReliabilitySafeFailureCodes {
    param([string[]]$Codes)

    $allowed = @(
        "command_failed",
        "coverage_gap",
        "credential_unavailable",
        "decode_failed",
        "directory_missing",
        "enumeration_failed",
        "git_executable_unavailable",
        "input_invalid",
        "input_missing",
        "json_parse_failed",
        "limit_reached",
        "not_git_repository",
        "open_failed",
        "policy_blocked",
        "read_failed",
        "repository_missing",
        "settings_invalid",
        "source_disabled",
        "source_not_configured",
        "state_unavailable",
        "unknown_failure",
        "verification_failed"
    )
    $safe = New-Object System.Collections.Generic.List[string]
    foreach ($code in @($Codes)) {
        $normalized = [string]$code
        if ($allowed -cnotcontains $normalized) {
            $normalized = "unknown_failure"
        }
        if (-not $safe.Contains($normalized)) {
            [void]$safe.Add($normalized)
        }
    }
    return @($safe.ToArray() | Sort-Object)
}

function Get-ReliabilitySafeReasonCode {
    param([string]$ReasonCode)

    $allowed = @(
        "complete",
        "coverage_gap",
        "disabled",
        "limit_reached",
        "not_configured",
        "partial_failure",
        "policy_blocked",
        "read_failed",
        "source_unavailable",
        "unknown_failure",
        "unverifiable_scope"
    )
    if ($allowed -ccontains [string]$ReasonCode) {
        return [string]$ReasonCode
    }
    return "unknown_failure"
}

function New-CutoffMetadata {
    param(
        [string]$SourceStatusId,
        [string]$WindowStart,
        [string]$WindowEnd,
        [bool]$IsComplete,
        [bool]$WasTruncated = $false,
        [string]$CutoffKind = "none",
        [Nullable[int]]$ConfiguredLimit = $null,
        [string]$LastObservedCursor = $null,
        [string]$CoverageStart = $null,
        [string]$Watermark = $null,
        [string[]]$UnverifiableScopes = @(),
        [string]$ReasonCode = "unknown_failure"
    )

    $safeWindow = Get-ReliabilitySafeWindow $WindowStart $WindowEnd
    $safeSourceStatusId = [string]$SourceStatusId
    $allowedSourceStatusIdPatterns = @(
        "^source-status:codex:codex:(sessions|archived_sessions):[0-9]{14}$",
        "^source-status:feishu_communication:feishu_communication:configured:[0-9]{14}$",
        "^source-status:feishu_event:feishu_event:configured:[0-9]{14}$",
        "^source-status:feishu_manual:feishu_manual:configured:[0-9]{14}$",
        "^source-status:feishu_polling:feishu_polling:configured:[0-9]{14}$",
        "^source-status:git:git:([1-9][0-9]*|configuration):[0-9]{14}$",
        "^source-status:github:github:configured:[0-9]{14}$",
        "^source-status:manual_notes:manual_notes:configured:[0-9]{14}$"
    )
    $sourceStatusIdAllowed = $false
    foreach ($pattern in $allowedSourceStatusIdPatterns) {
        if ([regex]::IsMatch($safeSourceStatusId, $pattern)) {
            $sourceStatusIdAllowed = $true
            break
        }
    }
    if (-not $sourceStatusIdAllowed) {
        $safeSourceStatusId = "source-status:manual_notes:manual_notes:configured:19700101000000"
    }

    $safeCursor = $null
    if (@("limit_boundary_observed", "not_available", "window_end_observed") -ccontains
        [string]$LastObservedCursor) {
        $safeCursor = [string]$LastObservedCursor
    }

    $safeCoverageStart = $null
    $coverageValue = [DateTimeOffset]::MinValue
    if (-not [string]::IsNullOrWhiteSpace([string]$CoverageStart) -and
        [DateTimeOffset]::TryParse(
            [string]$CoverageStart,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind,
            [ref]$coverageValue
        )) {
        $safeCoverageStart = $coverageValue.ToUniversalTime().ToString(
            "o",
            [Globalization.CultureInfo]::InvariantCulture
        )
    }

    $safeWatermark = $null
    $watermarkValue = [DateTimeOffset]::MinValue
    if (-not [string]::IsNullOrWhiteSpace([string]$Watermark) -and
        [DateTimeOffset]::TryParse(
            [string]$Watermark,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind,
            [ref]$watermarkValue
        )) {
        $safeWatermark = $watermarkValue.ToUniversalTime().ToString(
            "o",
            [Globalization.CultureInfo]::InvariantCulture
        )
    }

    $allowedScopes = @(
        "history_before_coverage_start",
        "old_topic_replies",
        "realtime_edits",
        "source_defined_unknown",
        "withdrawal_completeness"
    )
    $safeScopes = @(
        @($UnverifiableScopes) |
            Where-Object { $allowedScopes -ccontains [string]$_ } |
            ForEach-Object { [string]$_ } |
            Sort-Object -Unique
    )
    $allowedKinds = @(
        "byte_limit",
        "coverage_start",
        "item_limit",
        "line_limit",
        "multiple_limits",
        "none",
        "page_limit",
        "runtime_limit",
        "time_window",
        "unknown",
        "watermark"
    )
    $safeKind = [string]$CutoffKind
    if ($allowedKinds -cnotcontains $safeKind) {
        $safeKind = "unknown"
    }
    if ($safeKind -in @(
        "byte_limit",
        "item_limit",
        "line_limit",
        "multiple_limits",
        "page_limit",
        "runtime_limit",
        "time_window"
    )) {
        $WasTruncated = $true
    }
    if ($WasTruncated -and $safeKind -ceq "none") {
        $safeKind = "unknown"
    }
    if ($IsComplete) {
        $WasTruncated = $false
        $safeKind = "none"
        $ConfiguredLimit = $null
        $safeCursor = "window_end_observed"
        $safeScopes = @()
    }
    $safeReasonCode = Get-ReliabilitySafeReasonCode $ReasonCode
    if ($IsComplete) {
        $safeReasonCode = "complete"
    } elseif ($WasTruncated) {
        $safeReasonCode = "limit_reached"
    }

    $cutoffId = $safeSourceStatusId -replace "^source-status:", "cutoff:"
    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        cutoffMetadataId = $cutoffId
        sourceStatusId = $safeSourceStatusId
        windowStart = [string]$safeWindow.start
        windowEnd = [string]$safeWindow.end
        isComplete = [bool]$IsComplete
        wasTruncated = [bool]$WasTruncated
        cutoffKind = $safeKind
        configuredLimit = $ConfiguredLimit
        lastObservedCursor = $safeCursor
        coverageStart = $safeCoverageStart
        watermark = $safeWatermark
        unverifiableScopes = $safeScopes
        reasonCode = $safeReasonCode
    }
}

function New-SourceStatusRecord {
    param(
        [string]$SourceType,
        [string]$SourceInstanceId,
        [bool]$Configured,
        [bool]$Enabled,
        [string]$Status,
        [string]$Completeness,
        [int]$RecordsObserved = 0,
        [int]$RecordsAccepted = 0,
        [int]$RecordsRejected = 0,
        [int]$RecordsWithdrawn = 0,
        [int]$OpenFailures = 0,
        [int]$ReadFailures = 0,
        [int]$DecodeFailures = 0,
        [int]$ParseFailures = 0,
        [int]$CommandFailures = 0,
        [int]$EnumerationFailures = 0,
        [int]$VerificationFailures = 0,
        [string[]]$SafeFailureCodes = @(),
        [string]$WindowStart,
        [string]$WindowEnd,
        [bool]$IsComplete,
        [bool]$WasTruncated = $false,
        [string]$CutoffKind = "none",
        [Nullable[int]]$ConfiguredLimit = $null,
        [string]$LastObservedCursor = $null,
        [string]$CoverageStart = $null,
        [string]$Watermark = $null,
        [string[]]$UnverifiableScopes = @(),
        [string]$ReasonCode = "unknown_failure"
    )

    $allowedSourceTypes = @(
        "codex",
        "feishu_communication",
        "feishu_event",
        "feishu_manual",
        "feishu_polling",
        "git",
        "github",
        "manual_notes"
    )
    if ($allowedSourceTypes -cnotcontains [string]$SourceType) {
        throw "Reliability source type is not supported."
    }
    $allowedStatuses = @(
        "disabled",
        "empty",
        "not_configured",
        "ok",
        "partial",
        "policy_blocked",
        "read_failed",
        "truncated",
        "unavailable",
        "unverifiable"
    )
    if ($allowedStatuses -cnotcontains [string]$Status) {
        throw "Reliability source status is not supported."
    }
    $allowedCompleteness = @("complete", "not_attempted", "partial", "unverifiable")
    if ($allowedCompleteness -cnotcontains [string]$Completeness) {
        throw "Reliability completeness is not supported."
    }
    $failureTotal =
        [Math]::Max(0, [int]$OpenFailures) +
        [Math]::Max(0, [int]$ReadFailures) +
        [Math]::Max(0, [int]$DecodeFailures) +
        [Math]::Max(0, [int]$ParseFailures) +
        [Math]::Max(0, [int]$CommandFailures) +
        [Math]::Max(0, [int]$EnumerationFailures) +
        [Math]::Max(0, [int]$VerificationFailures)
    if ($Status -ceq "empty" -and (
        -not $Configured -or
        -not $Enabled -or
        $Completeness -cne "complete" -or
        $RecordsAccepted -ne 0 -or
        $failureTotal -ne 0 -or
        @($SafeFailureCodes).Count -ne 0 -or
        $WasTruncated -or
        @($UnverifiableScopes).Count -ne 0 -or
        -not $IsComplete
    )) {
        throw "Invalid empty SourceStatus."
    }
    if ($Status -ceq "ok" -and (
        -not $Configured -or
        -not $Enabled -or
        $Completeness -cne "complete" -or
        $RecordsAccepted -lt 1 -or
        $failureTotal -ne 0 -or
        @($SafeFailureCodes).Count -ne 0 -or
        $WasTruncated -or
        @($UnverifiableScopes).Count -ne 0 -or
        -not $IsComplete
    )) {
        throw "Invalid ok SourceStatus."
    }
    if ($Status -in @("disabled", "not_configured", "policy_blocked") -and
        $Completeness -cne "not_attempted") {
        throw "Invalid not-attempted SourceStatus."
    }

    $requestedInstanceId = [string]$SourceInstanceId
    $safeInstanceId = switch ($SourceType) {
        "codex" {
            if ($requestedInstanceId -in @("codex:sessions", "codex:archived_sessions")) {
                $requestedInstanceId
            } else {
                "codex:sessions"
            }
        }
        "git" {
            if ($requestedInstanceId -match "^git:([1-9][0-9]*|configuration)$") {
                $requestedInstanceId
            } else {
                "git:1"
            }
        }
        "manual_notes" { "manual_notes:configured" }
        "feishu_manual" { "feishu_manual:configured" }
        "feishu_communication" { "feishu_communication:configured" }
        "feishu_polling" { "feishu_polling:configured" }
        "feishu_event" { "feishu_event:configured" }
        "github" { "github:configured" }
    }
    $safeWindow = Get-ReliabilitySafeWindow $WindowStart $WindowEnd
    $windowKey = ([string]$safeWindow.start -replace "[^0-9]", "")
    if ($windowKey.Length -gt 14) {
        $windowKey = $windowKey.Substring(0, 14)
    }
    if ([string]::IsNullOrWhiteSpace($windowKey)) {
        $windowKey = "19700101000000"
    }
    $sourceStatusId = "source-status:${SourceType}:${safeInstanceId}:$windowKey"
    $cutoff = New-CutoffMetadata `
        -SourceStatusId $sourceStatusId `
        -WindowStart ([string]$safeWindow.start) `
        -WindowEnd ([string]$safeWindow.end) `
        -IsComplete $IsComplete `
        -WasTruncated $WasTruncated `
        -CutoffKind $CutoffKind `
        -ConfiguredLimit $ConfiguredLimit `
        -LastObservedCursor $LastObservedCursor `
        -CoverageStart $CoverageStart `
        -Watermark $Watermark `
        -UnverifiableScopes $UnverifiableScopes `
        -ReasonCode $ReasonCode

    $record = [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        sourceStatusId = $sourceStatusId
        sourceType = [string]$SourceType
        sourceInstanceId = $safeInstanceId
        configured = [bool]$Configured
        enabled = [bool]$Enabled
        status = [string]$Status
        completeness = [string]$Completeness
        recordsObserved = [Math]::Max(0, [int]$RecordsObserved)
        recordsAccepted = [Math]::Max(0, [int]$RecordsAccepted)
        recordsRejected = [Math]::Max(0, [int]$RecordsRejected)
        recordsWithdrawn = [Math]::Max(0, [int]$RecordsWithdrawn)
        openFailures = [Math]::Max(0, [int]$OpenFailures)
        readFailures = [Math]::Max(0, [int]$ReadFailures)
        decodeFailures = [Math]::Max(0, [int]$DecodeFailures)
        parseFailures = [Math]::Max(0, [int]$ParseFailures)
        commandFailures = [Math]::Max(0, [int]$CommandFailures)
        enumerationFailures = [Math]::Max(0, [int]$EnumerationFailures)
        verificationFailures = [Math]::Max(0, [int]$VerificationFailures)
        safeFailureCodes = @(Get-ReliabilitySafeFailureCodes $SafeFailureCodes)
        cutoffMetadataId = [string]$cutoff.cutoffMetadataId
        observedAt = [string]$safeWindow.end
    }
    return [pscustomobject][ordered]@{
        status = $record
        cutoff = $cutoff
    }
}

function Set-ReliabilityDateWindow {
    param(
        [object]$SourceStatus,
        [object]$WindowStart,
        [object]$WindowEnd
    )

    if ($null -eq $SourceStatus) {
        return
    }
    $SourceStatus._reliabilityWindowStart = ConvertTo-ReliabilityDateTimeString $WindowStart
    $SourceStatus._reliabilityWindowEnd = ConvertTo-ReliabilityDateTimeString $WindowEnd
}

function Get-ReliabilityNextInstanceId {
    param(
        [object]$SourceStatus,
        [string]$SourceType
    )

    $current = 0
    if ($SourceStatus._reliabilityInstanceCounters.ContainsKey($SourceType)) {
        $current = [int]$SourceStatus._reliabilityInstanceCounters[$SourceType]
    }
    $current++
    $SourceStatus._reliabilityInstanceCounters[$SourceType] = $current
    return "${SourceType}:$current"
}

function Set-ReliabilitySourceResult {
    param(
        [object]$SourceStatus,
        [object]$Result
    )

    if ($null -eq $SourceStatus -or $null -eq $Result) {
        return
    }

    $statusIndex = -1
    $previousSourceStatusId = ""
    for ($index = 0; $index -lt $SourceStatus._reliabilitySourceStatuses.Count; $index++) {
        if ([string]$SourceStatus._reliabilitySourceStatuses[$index].sourceType -ceq
            [string]$Result.status.sourceType -and
            [string]$SourceStatus._reliabilitySourceStatuses[$index].sourceInstanceId -ceq
            [string]$Result.status.sourceInstanceId) {
            $statusIndex = $index
            $previousSourceStatusId = [string]$SourceStatus._reliabilitySourceStatuses[$index].sourceStatusId
            break
        }
    }
    if ($statusIndex -ge 0) {
        $SourceStatus._reliabilitySourceStatuses[$statusIndex] = $Result.status
    } else {
        [void]$SourceStatus._reliabilitySourceStatuses.Add($Result.status)
    }

    $cutoffIndex = -1
    for ($index = 0; $index -lt $SourceStatus._reliabilityCutoffMetadata.Count; $index++) {
        if ([string]$SourceStatus._reliabilityCutoffMetadata[$index].cutoffMetadataId -ceq
            [string]$Result.cutoff.cutoffMetadataId -or
            (-not [string]::IsNullOrWhiteSpace($previousSourceStatusId) -and
             [string]$SourceStatus._reliabilityCutoffMetadata[$index].sourceStatusId -ceq
             $previousSourceStatusId)) {
            $cutoffIndex = $index
            break
        }
    }
    if ($cutoffIndex -ge 0) {
        $SourceStatus._reliabilityCutoffMetadata[$cutoffIndex] = $Result.cutoff
    } else {
        [void]$SourceStatus._reliabilityCutoffMetadata.Add($Result.cutoff)
    }
}

function Test-ReliabilitySourceInstanceExists {
    param(
        [object]$SourceStatus,
        [string]$SourceInstanceId
    )

    foreach ($record in @($SourceStatus._reliabilitySourceStatuses.ToArray())) {
        if ([string]$record.sourceInstanceId -ceq $SourceInstanceId) {
            return $true
        }
    }
    return $false
}

function ConvertFrom-LegacyReliabilityStatus {
    param(
        [string]$LegacyStatus,
        [int]$RecordsObserved = 0,
        [int]$RecordsAccepted = 0,
        [int]$RecordsRejected = 0
    )

    $status = [string]$LegacyStatus
    if ($status.StartsWith("unavailable:", [StringComparison]::Ordinal)) {
        return [pscustomobject]@{
            configured = $true
            enabled = $true
            status = "unavailable"
            completeness = "not_attempted"
            reasonCode = "source_unavailable"
            safeFailureCodes = @("command_failed")
        }
    }
    switch ($status) {
        "disabled" {
            return [pscustomobject]@{
                configured = $true; enabled = $false; status = "disabled"
                completeness = "not_attempted"; reasonCode = "disabled"
                safeFailureCodes = @("source_disabled")
            }
        }
        { $_ -in @("not_configured", "missing", "misconfigured") } {
            return [pscustomobject]@{
                configured = $false; enabled = $false; status = "not_configured"
                completeness = "not_attempted"; reasonCode = "not_configured"
                safeFailureCodes = @("source_not_configured")
            }
        }
        { $_ -in @("policy_blocked", "policy_unconfirmed") } {
            return [pscustomobject]@{
                configured = $true; enabled = $true; status = "policy_blocked"
                completeness = "not_attempted"; reasonCode = "policy_blocked"
                safeFailureCodes = @("policy_blocked")
            }
        }
        { $_ -in @("loaded", "no_messages", "enabled") } {
            $resolved = if ($RecordsAccepted -eq 0) { "empty" } else { "ok" }
            return [pscustomobject]@{
                configured = $true; enabled = $true; status = $resolved
                completeness = "complete"; reasonCode = "complete"
                safeFailureCodes = @()
            }
        }
        "partial" {
            return [pscustomobject]@{
                configured = $true; enabled = $true; status = "partial"
                completeness = "partial"; reasonCode = "partial_failure"
                safeFailureCodes = @("verification_failed")
            }
        }
        { $_ -in @(
            "credential_or_state_unavailable",
            "invalid_input",
            "invalid_model_output",
            "invalid_state",
            "missing_input",
            "missing_state",
            "read_error"
        ) } {
            $resolved = if ($RecordsAccepted -gt 0) { "partial" } else { "read_failed" }
            $reason = if ($resolved -eq "partial") { "partial_failure" } else { "read_failed" }
            return [pscustomobject]@{
                configured = $true; enabled = $true; status = $resolved
                completeness = "partial"; reasonCode = $reason
                safeFailureCodes = @("read_failed")
            }
        }
        default {
            return [pscustomobject]@{
                configured = $true; enabled = $true; status = "unverifiable"
                completeness = "unverifiable"; reasonCode = "unverifiable_scope"
                safeFailureCodes = @("verification_failed")
            }
        }
    }
}

function Set-LegacyReliabilitySourceResult {
    param(
        [object]$SourceStatus,
        [string]$SourceType,
        [string]$SourceInstanceId,
        [string]$LegacyStatus,
        [int]$RecordsObserved = 0,
        [int]$RecordsAccepted = 0,
        [int]$RecordsRejected = 0,
        [int]$RecordsWithdrawn = 0,
        [string]$CoverageStart = $null,
        [string]$Watermark = $null,
        [string[]]$UnverifiableScopes = @()
    )

    $mapping = ConvertFrom-LegacyReliabilityStatus `
        -LegacyStatus $LegacyStatus `
        -RecordsObserved $RecordsObserved `
        -RecordsAccepted $RecordsAccepted `
        -RecordsRejected $RecordsRejected
    $unverifiableScopeCount = 0
    foreach ($scope in @($UnverifiableScopes)) {
        $unverifiableScopeCount++
    }
    if ($unverifiableScopeCount -gt 0 -and
        [string]$mapping.completeness -ceq "complete") {
        $mapping = [pscustomobject]@{
            configured = $true
            enabled = $true
            status = "unverifiable"
            completeness = "unverifiable"
            reasonCode = "unverifiable_scope"
            safeFailureCodes = @("verification_failed")
        }
    }
    $isComplete = ([string]$mapping.completeness -ceq "complete")
    $result = New-SourceStatusRecord `
        -SourceType $SourceType `
        -SourceInstanceId $SourceInstanceId `
        -Configured ([bool]$mapping.configured) `
        -Enabled ([bool]$mapping.enabled) `
        -Status ([string]$mapping.status) `
        -Completeness ([string]$mapping.completeness) `
        -RecordsObserved $RecordsObserved `
        -RecordsAccepted $RecordsAccepted `
        -RecordsRejected $RecordsRejected `
        -RecordsWithdrawn $RecordsWithdrawn `
        -SafeFailureCodes @($mapping.safeFailureCodes) `
        -WindowStart ([string]$SourceStatus._reliabilityWindowStart) `
        -WindowEnd ([string]$SourceStatus._reliabilityWindowEnd) `
        -IsComplete $isComplete `
        -CoverageStart $CoverageStart `
        -Watermark $Watermark `
        -UnverifiableScopes $UnverifiableScopes `
        -ReasonCode ([string]$mapping.reasonCode)
    Set-ReliabilitySourceResult $SourceStatus $result
}

function Sync-LegacyReliabilitySources {
    param([object]$SourceStatus)

    if ($null -eq $SourceStatus) {
        return
    }
    Set-LegacyReliabilitySourceResult `
        -SourceStatus $SourceStatus `
        -SourceType "feishu_communication" `
        -SourceInstanceId "feishu_communication:configured" `
        -LegacyStatus ([string]$SourceStatus.feishuCommunicationStatus) `
        -RecordsObserved ([int]$SourceStatus.feishuCommunicationRecordsRead) `
        -RecordsAccepted ([int]$SourceStatus.feishuCommunicationRecordsAccepted) `
        -RecordsRejected ([int]$SourceStatus.feishuCommunicationRecordsRejected)
    Set-LegacyReliabilitySourceResult `
        -SourceStatus $SourceStatus `
        -SourceType "feishu_polling" `
        -SourceInstanceId "feishu_polling:configured" `
        -LegacyStatus ([string]$SourceStatus.feishuReadOnlyCollectionStatus) `
        -RecordsObserved ([int]$SourceStatus.messagesFetched) `
        -RecordsAccepted ([int]$SourceStatus.candidatesReturned) `
        -RecordsRejected ([int]$SourceStatus.candidatesRejected) `
        -RecordsWithdrawn ([int]$SourceStatus.messagesWithdrawn) `
        -UnverifiableScopes $(if ([string]$SourceStatus.topicWindowStatus -ceq "unverifiable") {
            @("old_topic_replies", "withdrawal_completeness")
        } else {
            @()
        })
    Set-LegacyReliabilitySourceResult `
        -SourceStatus $SourceStatus `
        -SourceType "feishu_event" `
        -SourceInstanceId "feishu_event:configured" `
        -LegacyStatus ([string]$SourceStatus.feishuEventReceiverStatus) `
        -RecordsObserved ([int]$SourceStatus.feishuEventMessagesActive) `
        -RecordsAccepted ([int]$SourceStatus.feishuEventCandidatesAccepted) `
        -RecordsRejected ([int]$SourceStatus.feishuEventCandidatesRejected) `
        -RecordsWithdrawn ([int]$SourceStatus.feishuEventCandidatesWithdrawn) `
        -CoverageStart ([string]$SourceStatus.feishuEventCoverageStart) `
        -Watermark ([string]$SourceStatus.feishuEventWatermark) `
        -UnverifiableScopes $(
            $eventScopes = New-Object System.Collections.Generic.List[string]
            if ([string]$SourceStatus.feishuEventReceiverStatus -notin @("disabled", "misconfigured")) {
                [void]$eventScopes.Add("history_before_coverage_start")
                [void]$eventScopes.Add("realtime_edits")
            }
            if ([bool]$SourceStatus.feishuEventHadGap) {
                [void]$eventScopes.Add("withdrawal_completeness")
            }
            @($eventScopes.ToArray())
        )
    Set-LegacyReliabilitySourceResult `
        -SourceStatus $SourceStatus `
        -SourceType "github" `
        -SourceInstanceId "github:configured" `
        -LegacyStatus ([string]$SourceStatus.githubStatus)
    $gitRecords = @(
        $SourceStatus._reliabilitySourceStatuses.ToArray() |
            Where-Object { [string]$_.sourceType -ceq "git" }
    )
    if ($gitRecords.Count -eq 0 -and
        [string]$SourceStatus.gitStatus -ceq "no repositories configured") {
        Set-LegacyReliabilitySourceResult `
            -SourceStatus $SourceStatus `
            -SourceType "git" `
            -SourceInstanceId "git:configuration" `
            -LegacyStatus "not_configured"
    }
}

function Get-SourceStatusRecords {
    param([object]$SourceStatus)

    Sync-LegacyReliabilitySources $SourceStatus
    return @(
        $SourceStatus._reliabilitySourceStatuses.ToArray() |
            Sort-Object -Property sourceType, sourceInstanceId, sourceStatusId
    )
}

function Get-CutoffMetadataRecords {
    param([object]$SourceStatus)

    Sync-LegacyReliabilitySources $SourceStatus
    return @(
        $SourceStatus._reliabilityCutoffMetadata.ToArray() |
            Sort-Object -Property sourceStatusId, cutoffMetadataId
    )
}

function Get-GitRepositoryPath {
    param([object]$RepositoryConfig)

    if ($null -eq $RepositoryConfig) {
        return ""
    }
    if ($RepositoryConfig -is [string]) {
        return [string]$RepositoryConfig
    }
    foreach ($name in @("path", "repositoryPath", "repo", "fullName")) {
        if ($RepositoryConfig.PSObject.Properties.Name -contains $name -and
            -not [string]::IsNullOrWhiteSpace([string]$RepositoryConfig.$name)) {
            return [string]$RepositoryConfig.$name
        }
    }
    return [string]$RepositoryConfig
}

function Get-GitStatusChangedFiles {
    param([string[]]$StatusLines)

    $files = New-Object System.Collections.Generic.List[string]
    foreach ($line in @($StatusLines)) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.Length -lt 4) {
            continue
        }
        $path = $line.Substring(3).Trim()
        if ($path.Contains(" -> ")) {
            $parts = $path.Split(@(" -> "), [System.StringSplitOptions]::None)
            $path = $parts[$parts.Count - 1].Trim()
        }
        $path = $path.Trim('"')
        if (Test-IgnoredGitPath $path) {
            continue
        }
        if (-not $files.Contains($path)) {
            [void]$files.Add($path)
        }
    }
    return @($files.ToArray())
}

function Invoke-ReliabilityGitCommand {
    param(
        [string]$Executable,
        [string[]]$Arguments
    )

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = @(& $Executable @Arguments 2>$null)
        $exitCode = $LASTEXITCODE
    } catch {
        $output = @()
        $exitCode = -1
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    return [pscustomobject][ordered]@{
        exitCode = [int]$exitCode
        output = @($output | ForEach-Object { [string]$_ })
    }
}

function Update-ReliabilityLegacyGitStatus {
    param([object]$SourceStatus)

    if ($null -eq $SourceStatus) {
        return
    }
    $records = @(
        $SourceStatus._reliabilitySourceStatuses.ToArray() |
            Where-Object { [string]$_.sourceType -ceq "git" }
    )
    if ($records.Count -eq 0) {
        return
    }
    $successful = @($records | Where-Object { [string]$_.status -in @("empty", "ok") }).Count
    $failed = @($records | Where-Object { [string]$_.status -notin @("empty", "ok") }).Count
    if ($successful -gt 0 -and $failed -gt 0) {
        $SourceStatus.gitStatus = "partial"
    } elseif ($failed -eq 0) {
        $SourceStatus.gitStatus = "ok"
    } elseif (@($records | Where-Object { [string]$_.status -eq "not_configured" }).Count -eq $records.Count) {
        $SourceStatus.gitStatus = "no repositories configured"
    } elseif (@($records | Where-Object { [string]$_.status -eq "disabled" }).Count -eq $records.Count) {
        $SourceStatus.gitStatus = "disabled"
    } elseif (@($records | Where-Object { [string]$_.status -eq "unavailable" }).Count -eq $records.Count) {
        $SourceStatus.gitStatus = "unavailable"
    } else {
        $SourceStatus.gitStatus = "read_failed"
    }
}

function Set-GitReliabilityResult {
    param(
        [object]$SourceStatus,
        [string]$SourceInstanceId,
        [bool]$Configured,
        [bool]$Enabled,
        [string]$Status,
        [string]$Completeness,
        [int]$RecordsObserved = 0,
        [int]$RecordsAccepted = 0,
        [int]$RecordsRejected = 0,
        [int]$CommandFailures = 0,
        [int]$VerificationFailures = 0,
        [string[]]$SafeFailureCodes = @(),
        [string]$ReasonCode
    )

    if ($null -eq $SourceStatus) {
        return
    }
    $result = New-SourceStatusRecord `
        -SourceType "git" `
        -SourceInstanceId $SourceInstanceId `
        -Configured $Configured `
        -Enabled $Enabled `
        -Status $Status `
        -Completeness $Completeness `
        -RecordsObserved $RecordsObserved `
        -RecordsAccepted $RecordsAccepted `
        -RecordsRejected $RecordsRejected `
        -CommandFailures $CommandFailures `
        -VerificationFailures $VerificationFailures `
        -SafeFailureCodes $SafeFailureCodes `
        -WindowStart ([string]$SourceStatus._reliabilityWindowStart) `
        -WindowEnd ([string]$SourceStatus._reliabilityWindowEnd) `
        -IsComplete ($Completeness -ceq "complete") `
        -ReasonCode $ReasonCode
    Set-ReliabilitySourceResult $SourceStatus $result
    Update-ReliabilityLegacyGitStatus $SourceStatus
}

function Get-GitEvents {
    param(
        [object]$RepositoryPath,
        [datetime]$StartTime,
        [datetime]$EndTime,
        [string]$Date,
        [object]$SourceStatus = $null
    )

    $result = New-Object System.Collections.Generic.List[object]
    $sourceInstanceId = if ($null -ne $SourceStatus) {
        Get-ReliabilityNextInstanceId $SourceStatus "git"
    } else {
        "git:1"
    }
    if ($null -ne $SourceStatus) {
        Set-ReliabilityDateWindow $SourceStatus $StartTime $EndTime
    }

    if ($null -eq $RepositoryPath) {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $false `
            -Enabled $false `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    if ($RepositoryPath -isnot [string] -and
        $RepositoryPath.PSObject.Properties.Name -contains "enabled" -and
        -not (Get-ConfigBool $RepositoryPath "enabled" $true)) {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $true `
            -Enabled $false `
            -Status "disabled" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_disabled") `
            -ReasonCode "disabled"
        return $result
    }

    $configuredRepoPath = Get-GitRepositoryPath $RepositoryPath
    if ([string]::IsNullOrWhiteSpace([string]$configuredRepoPath)) {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $false `
            -Enabled $false `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    try {
        $repo = ConvertTo-AbsolutePath $configuredRepoPath
    } catch {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $false `
            -Enabled $true `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }
    $repoName = Split-Path -Leaf $repo

    if (-not (Test-Path -LiteralPath $repo -PathType Container)) {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $true `
            -Enabled $true `
            -Status "unavailable" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("repository_missing") `
            -ReasonCode "source_unavailable"
        return $result
    }

    if (-not $script:GitExecutable) {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $true `
            -Enabled $true `
            -Status "unavailable" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("git_executable_unavailable") `
            -ReasonCode "source_unavailable"
        return $result
    }

    $since = $StartTime.ToString("yyyy-MM-ddTHH:mm:ss")
    $until = $EndTime.ToString("yyyy-MM-ddTHH:mm:ss")
    $verifyResult = Invoke-ReliabilityGitCommand `
        -Executable $script:GitExecutable `
        -Arguments @("-C", $repo, "rev-parse", "--is-inside-work-tree")
    if ($verifyResult.exitCode -ne 0 -or
        @($verifyResult.output | Where-Object { $_ -ceq "true" }).Count -eq 0) {
        Set-GitReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId $sourceInstanceId `
            -Configured $true `
            -Enabled $true `
            -Status "read_failed" `
            -Completeness "partial" `
            -CommandFailures 1 `
            -VerificationFailures 1 `
            -SafeFailureCodes @("not_git_repository") `
            -ReasonCode "read_failed"
        return $result
    }

    $branchResult = Invoke-ReliabilityGitCommand `
        -Executable $script:GitExecutable `
        -Arguments @("-C", $repo, "branch", "--show-current")
    $statusResult = Invoke-ReliabilityGitCommand `
        -Executable $script:GitExecutable `
        -Arguments @("-C", $repo, "status", "--short")
    $diffResult = Invoke-ReliabilityGitCommand `
        -Executable $script:GitExecutable `
        -Arguments @("-C", $repo, "diff", "--name-only")
    $cachedDiffResult = Invoke-ReliabilityGitCommand `
        -Executable $script:GitExecutable `
        -Arguments @("-C", $repo, "diff", "--cached", "--name-only")
    $logResult = Invoke-ReliabilityGitCommand `
        -Executable $script:GitExecutable `
        -Arguments @(
            "-C", $repo, "log", "--since=$since", "--until=$until", "--date=iso-strict",
            "--pretty=format:__INTERN_COMMIT__%H%x09%h%x09%cd%x09%s", "--name-only"
        )

    $commandResults = @(
        $branchResult,
        $statusResult,
        $diffResult,
        $cachedDiffResult,
        $logResult
    )
    $commandFailures = @($commandResults | Where-Object { $_.exitCode -ne 0 }).Count
    $successfulCommands = $commandResults.Count - $commandFailures
    $branch = if ($branchResult.exitCode -eq 0) { @($branchResult.output) | Select-Object -First 1 } else { "" }
    $status = if ($statusResult.exitCode -eq 0) { @($statusResult.output) } else { @() }
    $diffFiles = if ($diffResult.exitCode -eq 0) { @($diffResult.output) } else { @() }
    $cachedDiffFiles = if ($cachedDiffResult.exitCode -eq 0) { @($cachedDiffResult.output) } else { @() }
    $log = if ($logResult.exitCode -eq 0) { @($logResult.output) } else { @() }

    $evidence = "Repository: $repo"
    if ($branch) {
        $evidence = "$evidence`nBranch: $branch"
    }

    if ($status) {
        $statusFiles = @(Get-GitStatusChangedFiles $status)
        $allWorkspaceFiles = New-Object System.Collections.Generic.List[string]
        foreach ($path in @($statusFiles + $diffFiles + $cachedDiffFiles)) {
            if ([string]::IsNullOrWhiteSpace($path) -or (Test-IgnoredGitPath $path)) {
                continue
            }
            if (-not $allWorkspaceFiles.Contains($path)) {
                [void]$allWorkspaceFiles.Add($path)
            }
        }
        $workspaceFiles = @($allWorkspaceFiles.ToArray())
        if ($workspaceFiles.Count -gt 0) {
            $collectedTime = Get-Date
            $collectedDate = $collectedTime.ToString("yyyy-MM-dd")
            $workspaceInclude = ($collectedDate -eq $Date)
            $workspaceNeedsReview = -not $workspaceInclude
            $workspaceNote = "workspace changes are current scan state, not historical commit evidence."
            if (-not $workspaceInclude) {
                $workspaceNote = "$workspaceNote Collected date $collectedDate differs from target log date $Date, so this event needs human review."
            }
            $groups = $workspaceFiles | Group-Object { Get-ArtifactType $_ }
            foreach ($group in $groups) {
                $artifactType = [string]$group.Name
                if ($artifactType -eq "build") {
                    continue
                }
                $files = @($group.Group)
                $fileText = ($files | Select-Object -First 14) -join ", "
                if ($files.Count -gt 14) {
                    $fileText = "$fileText, ... and $($files.Count - 14) more"
                }
                $title = Get-ActivityTitle "working tree $repoName $fileText" $files $artifactType $true 50
                $details = "Repository: $repoName`nBranch: $branch`nWorkspace changed files ($($files.Count)): $fileText`nCollected date: $collectedDate`nNote: $workspaceNote"
                $workspaceEvidence = "$evidence`nEvidence: git status and git diff --name-only`nCollected date: $collectedDate"
                $category = Get-EventCategory "$title`n$fileText"
                $relevance = Get-EventRelevance "$title`n$details" $artifactType
                $workspaceFileIdentity = (@($files | ForEach-Object { ConvertTo-DedupIdentity $_ } | Sort-Object) -join "`n")
                $eventKey = New-StableEventKey "git" "workspace" @($repo, $Date, $artifactType, $workspaceFileIdentity)
                if (-not $workspaceInclude) {
                    $relevance = "low"
                }
                [void]$result.Add((New-InternEvent -Date $Date -Source "git" -Category $category -Actor "human" -Title $title -Details $details -Evidence $workspaceEvidence -Confidence "high" -Include $workspaceInclude -NeedsHumanReview $workspaceNeedsReview -Relevance $relevance -ArtifactType $artifactType -EventKey $eventKey))
                if ($null -ne $SourceStatus) {
                    $SourceStatus.gitWorkspaceChanges += $files.Count
                }
            }
        }
    }

    if ($log) {
        $commits = New-Object System.Collections.Generic.List[object]
        $currentCommit = $null
        foreach ($line in $log) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }
            if ($line.StartsWith("__INTERN_COMMIT__")) {
                if ($null -ne $currentCommit) {
                    [void]$commits.Add($currentCommit)
                }
                $parts = $line.Substring("__INTERN_COMMIT__".Length).Split("`t", 4)
                $fullHash = ""
                $shortHash = ""
                $commitTime = ""
                $message = ""
                if ($parts.Count -ge 1) { $fullHash = $parts[0] }
                if ($parts.Count -ge 2) { $shortHash = $parts[1] }
                if ($parts.Count -ge 3) { $commitTime = $parts[2] }
                if ($parts.Count -ge 4) { $message = $parts[3] }
                $currentCommit = [pscustomobject]@{
                    fullHash = $fullHash
                    shortHash = $shortHash
                    commitTime = $commitTime
                    message = $message
                    files = New-Object System.Collections.Generic.List[string]
                }
            } elseif ($null -ne $currentCommit) {
                $filePath = $line.Trim()
                if (-not (Test-IgnoredGitPath $filePath) -and -not $currentCommit.files.Contains($filePath)) {
                    [void]$currentCommit.files.Add($filePath)
                }
            }
        }
        if ($null -ne $currentCommit) {
            [void]$commits.Add($currentCommit)
        }

        foreach ($commit in $commits) {
            $files = @($commit.files.ToArray())
            $fileCount = $files.Count
            $artifactType = Get-DominantArtifactType $files
            $visibleFiles = @($files | Select-Object -First 12)
            $fileText = "none"
            if ($visibleFiles.Count -gt 0) {
                $fileText = $visibleFiles -join ", "
                if ($fileCount -gt $visibleFiles.Count) {
                    $fileText = "$fileText, ... and $($fileCount - $visibleFiles.Count) more"
                }
            }

            $message = ConvertTo-SafeSingleLine $commit.message 120
            if ([string]::IsNullOrWhiteSpace($message)) {
                $message = "Git commit in $repoName"
            }
            $title = Get-ActivityTitle $message $files $artifactType $false 50
            $details = "Repository: $repoName`nBranch: $branch`nCommit message: $message`nArtifact type: $artifactType`nChanged files ($fileCount): $fileText"
            $commitEvidence = "$evidence`nCommit: $($commit.fullHash)`nShort hash: $($commit.shortHash)`nCommit time: $($commit.commitTime)"
            $category = Get-EventCategory "$message`n$fileText"
            $relevance = Get-EventRelevance "$title`n$details" $artifactType
            $eventKey = New-StableEventKey "git" "commit" @($repo, $commit.fullHash)
            [void]$result.Add((New-InternEvent -Date $Date -Source "git" -Category $category -Actor "human" -Title $title -Details $details -Evidence $commitEvidence -Confidence "high" -Include $true -NeedsHumanReview $false -Relevance $relevance -ArtifactType $artifactType -EventKey $eventKey))
            if ($null -ne $SourceStatus) {
                $SourceStatus.gitCommitsFound++
            }
        }
    }

    $resolvedStatus = "ok"
    $completeness = "complete"
    $reasonCode = "complete"
    $safeFailureCodes = @()
    if ($commandFailures -gt 0) {
        $completeness = "partial"
        $reasonCode = if ($result.Count -gt 0 -or $successfulCommands -gt 0) {
            "partial_failure"
        } else {
            "read_failed"
        }
        $resolvedStatus = if ($reasonCode -ceq "partial_failure") { "partial" } else { "read_failed" }
        $safeFailureCodes = @("command_failed")
    } elseif ($result.Count -eq 0) {
        $resolvedStatus = "empty"
    }
    Set-GitReliabilityResult `
        -SourceStatus $SourceStatus `
        -SourceInstanceId $sourceInstanceId `
        -Configured $true `
        -Enabled $true `
        -Status $resolvedStatus `
        -Completeness $completeness `
        -RecordsObserved $result.Count `
        -RecordsAccepted $result.Count `
        -CommandFailures $commandFailures `
        -SafeFailureCodes $safeFailureCodes `
        -ReasonCode $reasonCode
    return $result
}

function Get-CodexSessionFileIdentity {
    param([System.IO.FileInfo]$File)

    $sessionIdMatch = [regex]::Match(
        $File.Name,
        '(?i)([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jsonl$'
    )
    if ($sessionIdMatch.Success) {
        return "session-id:$($sessionIdMatch.Groups[1].Value.ToLowerInvariant())"
    }
    return [System.IO.Path]::GetFullPath($File.FullName)
}

function Read-ReliabilityUtf8Lines {
    param(
        [string]$Path,
        [int]$LineLimit = 0
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $stream = $null
    $reader = $null
    $openFailures = 0
    $readFailures = 0
    $decodeFailures = 0
    $reachedEnd = $false
    $physicalLineCount = 0
    try {
        $stream = New-Object System.IO.FileStream(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
        )
    } catch {
        $openFailures = 1
    }

    if ($null -ne $stream) {
        try {
            $encoding = New-Object System.Text.UTF8Encoding($false, $true)
            $reader = New-Object System.IO.StreamReader($stream, $encoding, $false, 4096, $true)
            while ($true) {
                $line = $reader.ReadLine()
                if ($null -eq $line) {
                    $reachedEnd = $true
                    break
                }
                if ($physicalLineCount -eq 0 -and $line.Length -gt 0 -and $line[0] -eq [char]0xFEFF) {
                    $line = $line.Substring(1)
                }
                $physicalLineCount++
                [void]$lines.Add($line)
                if ($LineLimit -gt 0 -and $lines.Count -gt $LineLimit) {
                    $lines.RemoveAt(0)
                }
            }
        } catch [System.Text.DecoderFallbackException] {
            $decodeFailures = 1
        } catch {
            $readFailures = 1
        } finally {
            if ($null -ne $reader) {
                $reader.Dispose()
            }
            $stream.Dispose()
        }
    }

    $wasTruncated = ($LineLimit -gt 0 -and $physicalLineCount -gt $LineLimit)
    $selectedLines = @($lines.ToArray())
    return [pscustomobject][ordered]@{
        lines = $selectedLines
        openFailures = $openFailures
        readFailures = $readFailures
        decodeFailures = $decodeFailures
        reachedEnd = $reachedEnd
        wasTruncated = $wasTruncated
    }
}

function Get-ReliabilityCodexStructuredTestFact {
    param([object]$Record)

    # The local session format currently has no versioned, authenticated
    # call/result envelope that this skill can independently verify. In
    # particular, payload-level resultKind/exitCode fields can be forged or
    # detached from the command that allegedly produced them. Retain such
    # records only as low-trust session context; they must not create a
    # verified fact until a real envelope adapter can prove the top-level
    # record type, matching call identity, recognized test command, and
    # tool-owned exit status.
    return $null
}

function Update-ReliabilityLegacyCodexStatus {
    param([object]$SourceStatus)

    if ($null -eq $SourceStatus) {
        return
    }
    $records = @(
        $SourceStatus._reliabilitySourceStatuses.ToArray() |
            Where-Object { [string]$_.sourceType -ceq "codex" }
    )
    if ($records.Count -eq 0) {
        return
    }
    $successful = @($records | Where-Object { [string]$_.status -in @("empty", "ok") }).Count
    $limited = @($records | Where-Object { [string]$_.status -eq "truncated" }).Count
    $failed = $records.Count - $successful - $limited
    if (($successful + $limited) -gt 0 -and $failed -gt 0) {
        $SourceStatus.codexStatus = "partial"
    } elseif ($failed -gt 0) {
        $SourceStatus.codexStatus = if ($records.Count -eq 1) {
            [string]$records[0].status
        } else {
            "partial"
        }
    } elseif ($limited -gt 0) {
        $SourceStatus.codexStatus = "truncated"
    } elseif (@($records | Where-Object { [string]$_.status -eq "ok" }).Count -gt 0) {
        $SourceStatus.codexStatus = "ok"
    } else {
        $SourceStatus.codexStatus = "empty"
    }
}

function Set-CodexReliabilityResult {
    param(
        [object]$SourceStatus,
        [string]$SourceInstanceId,
        [bool]$Configured,
        [bool]$Enabled,
        [string]$Status,
        [string]$Completeness,
        [int]$RecordsObserved = 0,
        [int]$RecordsAccepted = 0,
        [int]$RecordsRejected = 0,
        [int]$OpenFailures = 0,
        [int]$ReadFailures = 0,
        [int]$DecodeFailures = 0,
        [int]$ParseFailures = 0,
        [int]$EnumerationFailures = 0,
        [string[]]$SafeFailureCodes = @(),
        [bool]$WasTruncated = $false,
        [string]$CutoffKind = "none",
        [Nullable[int]]$ConfiguredLimit = $null,
        [string]$ReasonCode
    )

    if ($null -eq $SourceStatus) {
        return
    }
    $result = New-SourceStatusRecord `
        -SourceType "codex" `
        -SourceInstanceId $SourceInstanceId `
        -Configured $Configured `
        -Enabled $Enabled `
        -Status $Status `
        -Completeness $Completeness `
        -RecordsObserved $RecordsObserved `
        -RecordsAccepted $RecordsAccepted `
        -RecordsRejected $RecordsRejected `
        -OpenFailures $OpenFailures `
        -ReadFailures $ReadFailures `
        -DecodeFailures $DecodeFailures `
        -ParseFailures $ParseFailures `
        -EnumerationFailures $EnumerationFailures `
        -SafeFailureCodes $SafeFailureCodes `
        -WindowStart ([string]$SourceStatus._reliabilityWindowStart) `
        -WindowEnd ([string]$SourceStatus._reliabilityWindowEnd) `
        -IsComplete ($Completeness -ceq "complete") `
        -WasTruncated $WasTruncated `
        -CutoffKind $CutoffKind `
        -ConfiguredLimit $ConfiguredLimit `
        -LastObservedCursor $(if ($WasTruncated) { "limit_boundary_observed" } else { $null }) `
        -ReasonCode $ReasonCode
    Set-ReliabilitySourceResult $SourceStatus $result
    Update-ReliabilityLegacyCodexStatus $SourceStatus
}

function Get-CodexSessionEvents {
    param(
        [object]$CodexConfig,
        [datetime]$StartTime,
        [datetime]$EndTime,
        [string]$Date,
        [object]$Filters,
        [object]$SourceStatus = $null
    )

    $result = New-Object System.Collections.Generic.List[object]
    if ($null -ne $SourceStatus) {
        Set-ReliabilityDateWindow $SourceStatus $StartTime $EndTime
    }

    if ($null -eq $CodexConfig) {
        Set-CodexReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId "codex:sessions" `
            -Configured $false `
            -Enabled $false `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    if ($CodexConfig.PSObject.Properties.Name -contains "enabled" -and
        -not (Get-ConfigBool $CodexConfig "enabled" $true)) {
        Set-CodexReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId "codex:sessions" `
            -Configured $true `
            -Enabled $false `
            -Status "disabled" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_disabled") `
            -ReasonCode "disabled"
        return $result
    }

    $SessionsDirectory = ""
    if ($CodexConfig.PSObject.Properties.Name -contains "sessionsDirectory") {
        $SessionsDirectory = [string]$CodexConfig.sessionsDirectory
    }
    if ([string]::IsNullOrWhiteSpace($SessionsDirectory)) {
        Set-CodexReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId "codex:sessions" `
            -Configured $false `
            -Enabled $true `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    $parseSessionContent = Get-ConfigBool $CodexConfig "parseSessionContent" $true
    $maxSessions = Get-ConfigInt $CodexConfig "maxSessions" 0
    $includeRecentDays = Get-ConfigInt $CodexConfig "includeRecentDays" 1
    $maxSessionLines = Get-ConfigInt $CodexConfig "maxSessionLines" 1200
    $maxTitleChars = Get-ConfigInt $CodexConfig "maxTitleChars" 50
    $maxDetailsChars = Get-ConfigInt $CodexConfig "maxDetailsChars" 200
    if ($maxSessions -lt 0) {
        $maxSessions = 0
    }
    if ($includeRecentDays -lt 1) {
        $includeRecentDays = 1
    }
    if ($maxSessionLines -le 0) {
        $maxSessionLines = 1200
    }

    try {
        $dir = ConvertTo-AbsolutePath $SessionsDirectory
    } catch {
        Set-CodexReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId "codex:sessions" `
            -Configured $false `
            -Enabled $true `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    $scanDirectories = New-Object System.Collections.Generic.List[object]
    $sessionsLeaf = Split-Path -Leaf $dir
    $sessionsParentLeaf = Split-Path -Leaf (Split-Path -Parent $dir)
    [void]$scanDirectories.Add([pscustomobject][ordered]@{
        path = $dir
        evidencePrefix = ""
        sourceInstanceId = "codex:sessions"
        exists = (Test-Path -LiteralPath $dir -PathType Container)
        enumerationFailures = 0
        recordsObserved = 0
        recordsAccepted = 0
        recordsRejected = 0
        openFailures = 0
        readFailures = 0
        decodeFailures = 0
        parseFailures = 0
        filesSelected = 0
        filesSucceeded = 0
        itemTruncated = $false
        lineTruncated = $false
    })
    if ([string]::Equals($sessionsLeaf, "sessions", [System.StringComparison]::OrdinalIgnoreCase) -and
        [string]::Equals($sessionsParentLeaf, ".codex", [System.StringComparison]::OrdinalIgnoreCase)) {
        $archivedSessionsDirectory = Join-Path (Split-Path -Parent $dir) "archived_sessions"
        [void]$scanDirectories.Add([pscustomobject][ordered]@{
            path = $archivedSessionsDirectory
            evidencePrefix = "archived_sessions"
            sourceInstanceId = "codex:archived_sessions"
            exists = (Test-Path -LiteralPath $archivedSessionsDirectory -PathType Container)
            enumerationFailures = 0
            recordsObserved = 0
            recordsAccepted = 0
            recordsRejected = 0
            openFailures = 0
            readFailures = 0
            decodeFailures = 0
            parseFailures = 0
            filesSelected = 0
            filesSucceeded = 0
            itemTruncated = $false
            lineTruncated = $false
        })
    }

    $candidateStartTime = $StartTime.AddDays(-1 * ($includeRecentDays - 1))
    $candidateDateTokens = @(
        for ($offset = 0; $offset -lt $includeRecentDays; $offset++) {
            $candidateDate = $StartTime.AddDays(-1 * $offset)
            [pscustomobject][ordered]@{
                plain = $candidateDate.ToString("yyyy-MM-dd")
                windows = $candidateDate.ToString("yyyy\\MM\\dd")
                portable = $candidateDate.ToString("yyyy/MM/dd")
            }
        }
    )
    $fileCandidates = New-Object System.Collections.Generic.List[object]
    foreach ($scanDirectory in @($scanDirectories.ToArray())) {
        if (-not [bool]$scanDirectory.exists) {
            continue
        }
        $scanRoot = [string]$scanDirectory.path
        try {
            $directoryCandidates = @(
                Get-ChildItem -LiteralPath $scanRoot -Recurse -File -Filter "*.jsonl" -ErrorAction Stop
            )
        } catch {
            $scanDirectory.enumerationFailures++
            continue
        }
        foreach ($candidate in $directoryCandidates) {
            $normalizedCandidatePath = $candidate.FullName.Replace("\", "/")
            $matchesDate = (
                $candidate.LastWriteTime -ge $candidateStartTime -and
                $candidate.LastWriteTime -lt $EndTime
            )
            if (-not $matchesDate) {
                foreach ($dateToken in $candidateDateTokens) {
                    if ($candidate.FullName.IndexOf(
                            [string]$dateToken.plain,
                            [System.StringComparison]::OrdinalIgnoreCase
                        ) -ge 0 -or
                        $candidate.FullName.IndexOf(
                            [string]$dateToken.windows,
                            [System.StringComparison]::OrdinalIgnoreCase
                        ) -ge 0 -or
                        $normalizedCandidatePath.IndexOf(
                            [string]$dateToken.portable,
                            [System.StringComparison]::OrdinalIgnoreCase
                        ) -ge 0) {
                        $matchesDate = $true
                        break
                    }
                }
            }
            if (-not $matchesDate) {
                continue
            }

            $relative = $candidate.FullName.Substring($scanRoot.Length).TrimStart("\", "/")
            if (-not [string]::IsNullOrWhiteSpace([string]$scanDirectory.evidencePrefix)) {
                $relative = Join-Path ([string]$scanDirectory.evidencePrefix) $relative
            }
            [void]$fileCandidates.Add([pscustomobject]@{
                file = $candidate
                evidence = $relative
                identity = (Get-CodexSessionFileIdentity $candidate)
                source = $scanDirectory
            })
        }
    }

    $seenSessionIdentities = @{}
    $uniqueFiles = New-Object System.Collections.Generic.List[object]
    foreach ($candidate in @(
        $fileCandidates.ToArray() |
            Sort-Object -Property `
                @{ Expression = { $_.file.LastWriteTimeUtc }; Descending = $true },
                @{ Expression = { [string]$_.identity }; Descending = $false }
    )) {
        $identity = ConvertTo-DedupIdentity ([string]$candidate.identity)
        if ($seenSessionIdentities.ContainsKey($identity)) {
            continue
        }
        $seenSessionIdentities[$identity] = $true
        [void]$uniqueFiles.Add($candidate)
    }

    $allFiles = @($uniqueFiles.ToArray())
    $files = $allFiles
    if ($maxSessions -gt 0 -and $allFiles.Count -gt $maxSessions) {
        $files = @($allFiles | Select-Object -First $maxSessions)
        foreach ($notSelected in @($allFiles | Select-Object -Skip $maxSessions)) {
            $notSelected.source.itemTruncated = $true
        }
    }

    if ($null -ne $SourceStatus) {
        $SourceStatus.codexSessionsScanned = @($files).Count
    }

    foreach ($fileEntry in $files) {
        $file = $fileEntry.file
        $relative = [string]$fileEntry.evidence
        $directoryStatus = $fileEntry.source
        $directoryStatus.filesSelected++
        if (-not $parseSessionContent) {
            if ($null -ne $SourceStatus) {
                $SourceStatus.codexSessionsSkipped++
            }
            continue
        }

        $tasks = New-Object System.Collections.Generic.List[string]
        $actions = New-Object System.Collections.Generic.List[string]
        $results = New-Object System.Collections.Generic.List[string]
        $humanActions = New-Object System.Collections.Generic.List[string]
        $keywordCorpus = New-Object System.Collections.Generic.List[string]
        $structuredEvidenceFacts = New-Object System.Collections.Generic.List[object]
        $hasStructuredTaskCompleteClaim = $false
        $lineCount = 0
        $includedRecordCount = 0

        $readResult = Read-ReliabilityUtf8Lines -Path $file.FullName -LineLimit $maxSessionLines
        $directoryStatus.openFailures += [int]$readResult.openFailures
        $directoryStatus.readFailures += [int]$readResult.readFailures
        $directoryStatus.decodeFailures += [int]$readResult.decodeFailures
        if ([bool]$readResult.wasTruncated) {
            $directoryStatus.lineTruncated = $true
        }
        if ($readResult.openFailures -eq 0 -and
            $readResult.readFailures -eq 0 -and
            ($readResult.decodeFailures -eq 0 -or @($readResult.lines).Count -gt 0)) {
            $directoryStatus.filesSucceeded++
        }

        foreach ($line in @($readResult.lines)) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }
            $lineCount++
            $directoryStatus.recordsObserved++
            try {
                $record = $line | ConvertFrom-Json -ErrorAction Stop
            } catch {
                $directoryStatus.parseFailures++
                $directoryStatus.recordsRejected++
                continue
            }
            $recordTime = Get-CodexRecordTime $record
            if ($null -ne $recordTime) {
                if ($recordTime -lt $StartTime -or $recordTime -ge $EndTime) {
                    continue
                }
            } elseif ($file.LastWriteTime -lt $StartTime -or $file.LastWriteTime -ge $EndTime) {
                continue
            }
            if ($null -eq $record.payload -or -not ($record.payload.PSObject.Properties.Name -contains "type")) {
                continue
            }

            $payload = $record.payload
            $payloadType = [string]$payload.type
            $role = ""
            if ($payload.PSObject.Properties.Name -contains "role" -and $payload.role) {
                $role = [string]$payload.role
            }
            if ($role -eq "developer" -or $role -eq "system") {
                continue
            }
            $includedRecordCount++
            $directoryStatus.recordsAccepted++

            if ($payloadType -eq "user_message" -or ($payloadType -eq "message" -and $role -eq "user")) {
                foreach ($text in (Get-PayloadText $payload)) {
                    $summary = Get-FirstUsefulLine $text 90
                    Add-UniqueLimited $tasks $summary 3
                    Add-UniqueLimited $keywordCorpus $summary 20
                    if (Test-KeywordMatch $summary @("我决定", "我修改", "根据反馈", "重新提交", "确认", "选择", "手动")) {
                        Add-UniqueLimited $humanActions $summary 3
                    }
                }
                continue
            }

            if ($payloadType -eq "agent_message" -or ($payloadType -eq "message" -and $role -eq "assistant")) {
                foreach ($text in (Get-PayloadText $payload)) {
                    $summary = Get-FirstUsefulLine $text 80
                    if (Test-KeywordMatch $summary @("读取", "检查", "分析", "修改", "实现", "测试", "生成", "备份", "同步", "完成")) {
                        Add-UniqueLimited $actions $summary 4
                    }
                }
                continue
            }

            $toolAction = Get-ToolActionSummary $payload
            if (-not [string]::IsNullOrWhiteSpace($toolAction)) {
                Add-UniqueLimited $actions $toolAction 6
            }
            $structuredTestFact = Get-ReliabilityCodexStructuredTestFact $record
            if ($null -ne $structuredTestFact) {
                [void]$structuredEvidenceFacts.Add($structuredTestFact)
            }

            if ($payloadType -eq "task_complete") {
                $hasStructuredTaskCompleteClaim = $true
                Add-UniqueLimited $results "任务完成" 2
                foreach ($text in (Get-PayloadText $payload)) {
                    Add-UniqueLimited $results (Get-FirstUsefulLine $text 80) 2
                }
            }
        }

        if ($includedRecordCount -eq 0) {
            if ($null -ne $SourceStatus) {
                $SourceStatus.codexSessionsSkipped++
            }
            continue
        }
        if ($null -ne $SourceStatus) {
            $SourceStatus.codexRecordsIncluded += $includedRecordCount
        }

        $corpus = (@($keywordCorpus.ToArray()) -join " ") + " " + $relative
        $keywords = @(Get-KeywordMatches $corpus $Filters.includeKeywords 6)
        $primaryTask = ""
        if ($tasks.Count -gt 0) {
            $primaryTask = $tasks[0]
        }
        $actionArray = @($actions.ToArray())
        $title = Get-CodexSessionTitle $primaryTask $keywords $actionArray $maxTitleChars

        $detailParts = New-Object System.Collections.Generic.List[string]
        if ($tasks.Count -gt 0) {
            [void]$detailParts.Add("用户任务: $($tasks[0])")
        }
        if ($actions.Count -gt 0) {
            [void]$detailParts.Add("Agent动作: $((@($actions.ToArray()) | Select-Object -First 4) -join '、')")
        }
        if ($results.Count -gt 0) {
            [void]$detailParts.Add("结果: $($results[0])")
        }
        if ($keywords.Count -gt 0) {
            [void]$detailParts.Add("关键词: $($keywords -join '、')")
        }
        if ([bool]$readResult.wasTruncated) {
            [void]$detailParts.Add("提示: session内容已按行数上限截断")
        }

        $details = ConvertTo-SafeSingleLine (@($detailParts.ToArray()) -join "；") $maxDetailsChars
        if ([string]::IsNullOrWhiteSpace($details)) {
            $details = "未提取到足够明确的任务摘要，请人工确认。"
        }
        $category = Get-EventCategory "$title`n$details"
        if ($hasStructuredTaskCompleteClaim) {
            $category = "task_complete"
        }
        $artifactType = Get-ArtifactType "$title`n$details"
        $relevance = Get-EventRelevance "$title`n$details" $artifactType
        $needsReview = ($keywords.Count -eq 0 -or $tasks.Count -eq 0)
        $agentEventKey = New-StableEventKey "codex" "session" @($fileEntry.identity, $Date, "agent")
        $agentEvent = New-InternEvent -Date $Date -Source "codex" -Category $category -Actor "agent" -Title $title -Details $details -Evidence $relative -Confidence "medium" -Include $false -NeedsHumanReview $needsReview -Relevance $relevance -ArtifactType $artifactType -EventKey $agentEventKey
        if ($structuredEvidenceFacts.Count -gt 0) {
            $agentEvent | Add-Member `
                -NotePropertyName "structuredEvidenceFacts" `
                -NotePropertyValue @($structuredEvidenceFacts.ToArray())
        }
        [void]$result.Add($agentEvent)
        if ($null -ne $SourceStatus) {
            $SourceStatus.codexSessionsIncluded++
        }

        if ($humanActions.Count -gt 0) {
            $humanSummary = ConvertTo-SafeSingleLine ((@($humanActions.ToArray()) | Select-Object -First 2) -join "；") $maxDetailsChars
            $humanTitle = Get-ShortTitle "人工确认和判断：$title" $maxTitleChars
            $humanRelevance = Get-EventRelevance "$humanTitle`n$humanSummary" $artifactType
            $humanEventKey = New-StableEventKey "codex" "session" @($fileEntry.identity, $Date, "human")
            [void]$result.Add((New-InternEvent -Date $Date -Source "codex" -Category $category -Actor "human" -Title $humanTitle -Details "人工介入: $humanSummary" -Evidence $relative -Confidence "medium" -Include $false -NeedsHumanReview $false -Relevance $humanRelevance -ArtifactType $artifactType -EventKey $humanEventKey))
        }
    }

    foreach ($directoryStatus in @($scanDirectories.ToArray())) {
        if (-not [bool]$directoryStatus.exists) {
            Set-CodexReliabilityResult `
                -SourceStatus $SourceStatus `
                -SourceInstanceId ([string]$directoryStatus.sourceInstanceId) `
                -Configured $true `
                -Enabled $true `
                -Status "unavailable" `
                -Completeness "not_attempted" `
                -SafeFailureCodes @("directory_missing") `
                -ReasonCode "source_unavailable"
            continue
        }

        if ([int]$directoryStatus.enumerationFailures -gt 0) {
            Set-CodexReliabilityResult `
                -SourceStatus $SourceStatus `
                -SourceInstanceId ([string]$directoryStatus.sourceInstanceId) `
                -Configured $true `
                -Enabled $true `
                -Status "read_failed" `
                -Completeness "partial" `
                -EnumerationFailures ([int]$directoryStatus.enumerationFailures) `
                -SafeFailureCodes @("enumeration_failed") `
                -ReasonCode "read_failed"
            continue
        }

        if (-not $parseSessionContent) {
            Set-CodexReliabilityResult `
                -SourceStatus $SourceStatus `
                -SourceInstanceId ([string]$directoryStatus.sourceInstanceId) `
                -Configured $true `
                -Enabled $true `
                -Status "policy_blocked" `
                -Completeness "not_attempted" `
                -SafeFailureCodes @("policy_blocked") `
                -ReasonCode "policy_blocked"
            continue
        }

        $failureCount =
            [int]$directoryStatus.openFailures +
            [int]$directoryStatus.readFailures +
            [int]$directoryStatus.decodeFailures +
            [int]$directoryStatus.parseFailures
        $wasTruncated = ([bool]$directoryStatus.itemTruncated -or [bool]$directoryStatus.lineTruncated)
        $status = "ok"
        $completeness = "complete"
        $reasonCode = "complete"
        $safeFailureCodes = New-Object System.Collections.Generic.List[string]
        if ([int]$directoryStatus.openFailures -gt 0) { [void]$safeFailureCodes.Add("open_failed") }
        if ([int]$directoryStatus.readFailures -gt 0) { [void]$safeFailureCodes.Add("read_failed") }
        if ([int]$directoryStatus.decodeFailures -gt 0) { [void]$safeFailureCodes.Add("decode_failed") }
        if ([int]$directoryStatus.parseFailures -gt 0) { [void]$safeFailureCodes.Add("json_parse_failed") }
        if ($wasTruncated) { [void]$safeFailureCodes.Add("limit_reached") }

        if ($failureCount -gt 0) {
            $completeness = "partial"
            if ([int]$directoryStatus.recordsAccepted -gt 0 -or
                [int]$directoryStatus.filesSucceeded -gt 0) {
                $status = "partial"
                $reasonCode = "partial_failure"
            } else {
                $status = "read_failed"
                $reasonCode = "read_failed"
            }
        } elseif ($wasTruncated) {
            $status = "truncated"
            $completeness = "partial"
            $reasonCode = "limit_reached"
        } elseif ([int]$directoryStatus.recordsAccepted -eq 0) {
            $status = "empty"
        }

        $cutoffKind = "none"
        $configuredLimit = $null
        if ([bool]$directoryStatus.itemTruncated -and [bool]$directoryStatus.lineTruncated) {
            $cutoffKind = "multiple_limits"
            $configuredLimit = $maxSessions
        } elseif ([bool]$directoryStatus.itemTruncated) {
            $cutoffKind = "item_limit"
            $configuredLimit = $maxSessions
        } elseif ([bool]$directoryStatus.lineTruncated) {
            $cutoffKind = "line_limit"
            $configuredLimit = $maxSessionLines
        }

        Set-CodexReliabilityResult `
            -SourceStatus $SourceStatus `
            -SourceInstanceId ([string]$directoryStatus.sourceInstanceId) `
            -Configured $true `
            -Enabled $true `
            -Status $status `
            -Completeness $completeness `
            -RecordsObserved ([int]$directoryStatus.recordsObserved) `
            -RecordsAccepted ([int]$directoryStatus.recordsAccepted) `
            -RecordsRejected ([int]$directoryStatus.recordsRejected) `
            -OpenFailures ([int]$directoryStatus.openFailures) `
            -ReadFailures ([int]$directoryStatus.readFailures) `
            -DecodeFailures ([int]$directoryStatus.decodeFailures) `
            -ParseFailures ([int]$directoryStatus.parseFailures) `
            -SafeFailureCodes @($safeFailureCodes.ToArray()) `
            -WasTruncated $wasTruncated `
            -CutoffKind $cutoffKind `
            -ConfiguredLimit $configuredLimit `
            -ReasonCode $reasonCode
    }
    return $result
}

function Set-ManualNotesReliabilityResult {
    param(
        [object]$SourceStatus,
        [bool]$Configured,
        [bool]$Enabled,
        [string]$Status,
        [string]$Completeness,
        [int]$RecordsObserved = 0,
        [int]$RecordsAccepted = 0,
        [int]$RecordsRejected = 0,
        [int]$OpenFailures = 0,
        [int]$ReadFailures = 0,
        [int]$DecodeFailures = 0,
        [int]$ParseFailures = 0,
        [string[]]$SafeFailureCodes = @(),
        [string]$ReasonCode
    )

    if ($null -eq $SourceStatus) {
        return
    }
    $result = New-SourceStatusRecord `
        -SourceType "manual_notes" `
        -SourceInstanceId "manual_notes:configured" `
        -Configured $Configured `
        -Enabled $Enabled `
        -Status $Status `
        -Completeness $Completeness `
        -RecordsObserved $RecordsObserved `
        -RecordsAccepted $RecordsAccepted `
        -RecordsRejected $RecordsRejected `
        -OpenFailures $OpenFailures `
        -ReadFailures $ReadFailures `
        -DecodeFailures $DecodeFailures `
        -ParseFailures $ParseFailures `
        -SafeFailureCodes $SafeFailureCodes `
        -WindowStart ([string]$SourceStatus._reliabilityWindowStart) `
        -WindowEnd ([string]$SourceStatus._reliabilityWindowEnd) `
        -IsComplete ($Completeness -ceq "complete") `
        -ReasonCode $ReasonCode
    Set-ReliabilitySourceResult $SourceStatus $result
}

function Get-ManualFeishuEvents {
    param(
        [object]$FeishuConfig,
        [string]$Date,
        [object]$SourceStatus = $null
    )

    $result = New-Object System.Collections.Generic.List[object]
    if ($null -ne $SourceStatus) {
        $dateWindow = Get-ReliabilityDateWindow $Date
        $SourceStatus._reliabilityWindowStart = [string]$dateWindow.start
        $SourceStatus._reliabilityWindowEnd = [string]$dateWindow.end
    }

    if ($null -eq $FeishuConfig) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $false `
            -Enabled $false `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    if (-not (Get-ConfigBool $FeishuConfig "enabled" $false)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "disabled"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $true `
            -Enabled $false `
            -Status "disabled" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_disabled") `
            -ReasonCode "disabled"
        return $result
    }

    $manualNotesPath = ""
    if ($null -ne $FeishuConfig -and $FeishuConfig.PSObject.Properties.Name -contains "manualNotesPath") {
        $manualNotesPath = [string]$FeishuConfig.manualNotesPath
    }
    $manualNotesDirectory = ""
    if ($null -ne $FeishuConfig -and $FeishuConfig.PSObject.Properties.Name -contains "manualNotesDirectory") {
        $manualNotesDirectory = [string]$FeishuConfig.manualNotesDirectory
    }

    if ([string]::IsNullOrWhiteSpace($manualNotesPath) -and [string]::IsNullOrWhiteSpace($manualNotesDirectory)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $false `
            -Enabled $true `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("source_not_configured") `
            -ReasonCode "not_configured"
        return $result
    }

    $notesPath = ""
    try {
        if (-not [string]::IsNullOrWhiteSpace($manualNotesPath)) {
            $notesPath = ConvertTo-AbsolutePath $manualNotesPath
        } else {
            $notesPath = Join-Path (ConvertTo-AbsolutePath $manualNotesDirectory) ("$Date.md")
        }
    } catch {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $false `
            -Enabled $true `
            -Status "not_configured" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("settings_invalid") `
            -ReasonCode "not_configured"
        return $result
    }

    if (-not (Test-Path -LiteralPath $notesPath -PathType Leaf -ErrorAction SilentlyContinue)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $true `
            -Enabled $true `
            -Status "unavailable" `
            -Completeness "not_attempted" `
            -SafeFailureCodes @("input_missing") `
            -ReasonCode "source_unavailable"
        return $result
    }

    $readResult = Read-ReliabilityUtf8Lines -Path $notesPath
    if ([int]$readResult.openFailures -gt 0) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "read_error"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $true `
            -Enabled $true `
            -Status "read_failed" `
            -Completeness "partial" `
            -OpenFailures ([int]$readResult.openFailures) `
            -SafeFailureCodes @("open_failed") `
            -ReasonCode "read_failed"
        return $result
    }
    if ([int]$readResult.readFailures -gt 0) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "read_error"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $true `
            -Enabled $true `
            -Status "read_failed" `
            -Completeness "partial" `
            -ReadFailures ([int]$readResult.readFailures) `
            -SafeFailureCodes @("read_failed") `
            -ReasonCode "read_failed"
        return $result
    }
    if ([int]$readResult.decodeFailures -gt 0) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "invalid_input"
        }
        Set-ManualNotesReliabilityResult `
            -SourceStatus $SourceStatus `
            -Configured $true `
            -Enabled $true `
            -Status "read_failed" `
            -Completeness "partial" `
            -DecodeFailures ([int]$readResult.decodeFailures) `
            -SafeFailureCodes @("decode_failed") `
            -ReasonCode "read_failed"
        return $result
    }

    $recordsObserved = 0
    $recordsAccepted = 0
    $recordsRejected = 0
    $parseFailures = 0
    foreach ($line in @($readResult.lines)) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        $recordsObserved++
        if ([regex]::IsMatch($line, "[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]")) {
            $recordsRejected++
            $parseFailures++
            continue
        }
        try {
            $displayLine = ConvertTo-FeishuPrivacySafeDisplayText $line
            if ([string]::IsNullOrWhiteSpace($displayLine)) {
                throw "invalid"
            }
            $title = Get-ShortTitle $displayLine
            $category = Get-EventCategory $line
            $artifactType = Get-ArtifactType $line
            $relevance = Get-EventRelevance $line $artifactType
            $eventKey = New-StableEventKey "feishu" "note" @($notesPath, $Date, $line)
            [void]$result.Add((New-InternEvent -Date $Date -Source "feishu" -Category $category -Actor "human" -Title $title -Details $displayLine -Evidence "" -Confidence "medium" -Relevance $relevance -ArtifactType $artifactType -EventKey $eventKey))
            $recordsAccepted++
        } catch {
            $recordsRejected++
            $parseFailures++
        }
    }

    $resolvedStatus = "ok"
    $completeness = "complete"
    $reasonCode = "complete"
    $safeFailureCodes = @()
    if ($parseFailures -gt 0) {
        $completeness = "partial"
        $safeFailureCodes = @("input_invalid")
        if ($recordsAccepted -gt 0) {
            $resolvedStatus = "partial"
            $reasonCode = "partial_failure"
        } else {
            $resolvedStatus = "read_failed"
            $reasonCode = "read_failed"
        }
    } elseif ($recordsAccepted -eq 0) {
        $resolvedStatus = "empty"
    }

    if ($null -ne $SourceStatus) {
        $SourceStatus.manualNotesStatus = switch ($resolvedStatus) {
            "ok" { "loaded" }
            "empty" { "loaded" }
            "partial" { "partial" }
            default { "invalid_input" }
        }
    }
    Set-ManualNotesReliabilityResult `
        -SourceStatus $SourceStatus `
        -Configured $true `
        -Enabled $true `
        -Status $resolvedStatus `
        -Completeness $completeness `
        -RecordsObserved $recordsObserved `
        -RecordsAccepted $recordsAccepted `
        -RecordsRejected $recordsRejected `
        -ParseFailures $parseFailures `
        -SafeFailureCodes $safeFailureCodes `
        -ReasonCode $reasonCode
    return $result
}

function Reset-FeishuCommunicationCounts {
    param([object]$SourceStatus)

    $SourceStatus.feishuCommunicationRecordsRead = 0
    $SourceStatus.feishuCommunicationRecordsAccepted = 0
    $SourceStatus.feishuCommunicationRecordsFiltered = 0
    $SourceStatus.feishuCommunicationRecordsHidden = 0
    $SourceStatus.feishuCommunicationRecordsRejected = 0
    $SourceStatus.feishuCommunicationConflicts = 0
}

function Get-FeishuCommunicationOutcomeText {
    param([string]$Outcome)

    switch ($Outcome) {
        "confirmed" { return "沟通结论已确认" }
        "pending" { return "沟通事项待跟进" }
        "blocked" { return "沟通事项存在阻塞" }
        default { return "沟通内容已讨论" }
    }
}

function Get-FeishuCommunicationTypeText {
    param([string]$CommunicationType)

    switch ($CommunicationType) {
        "technical_discussion" { return "技术讨论" }
        "collaboration" { return "协作沟通" }
        "requirement_confirmation" { return "需求确认" }
        "conclusion_confirmation" { return "结论确认" }
        default { return "研发沟通" }
    }
}

function Get-FeishuCommunicationTitle {
    param(
        [string]$CounterpartyRole,
        [string]$CommunicationType
    )

    $roleText = switch ($CounterpartyRole) {
        "mentor" { "与指导老师" }
        "peer" { "与同学" }
        default { "与研发协作方" }
    }
    $actionText = switch ($CommunicationType) {
        "technical_discussion" { "讨论技术问题" }
        "collaboration" { "开展研发协作沟通" }
        "requirement_confirmation" { "确认需求" }
        "conclusion_confirmation" { "确认沟通结论" }
        default { "开展研发沟通" }
    }
    return "$roleText$actionText"
}

function Get-FeishuCommunicationEvents {
    param(
        [object]$Config,
        [string]$Date,
        [string]$RepositoryRoot,
        [object]$SourceStatus
    )

    $result = New-Object System.Collections.Generic.List[object]
    $limits = Get-FeishuCommunicationLimits
    Reset-FeishuCommunicationCounts $SourceStatus

    try {
        $settings = Get-FeishuCommunicationSettings $Config $RepositoryRoot
    } catch {
        $SourceStatus.feishuCommunicationStatus = "misconfigured"
        return $result
    }
    $SourceStatus.feishuCommunicationStatus = $settings.status
    if ($settings.status -ne "configured") {
        return $result
    }

    try {
        $recordPath = Get-FeishuRecordPath $settings.recordsDirectory $Date
    } catch {
        $SourceStatus.feishuCommunicationStatus = "misconfigured"
        return $result
    }
    if (-not (Test-FeishuRecordTargetSafety $recordPath $settings.recordsDirectory)) {
        $SourceStatus.feishuCommunicationStatus = "misconfigured"
        return $result
    }
    if (-not (Test-Path -LiteralPath $recordPath -PathType Leaf)) {
        $SourceStatus.feishuCommunicationStatus = "missing_input"
        return $result
    }

    $bytes = $null
    $stream = $null
    try {
        $stream = Open-FeishuCommunicationReadStream $recordPath
    } catch {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "read_error"
        return $result
    }

    try {
        try {
            $postOpenTargetSafe = Test-FeishuRecordTargetSafety `
                -RecordPath $recordPath `
                -RecordsDirectory $settings.recordsDirectory `
                -RequireExistingFile $true
        } catch {
            $postOpenTargetSafe = $false
        }
        if (-not $postOpenTargetSafe) {
            Reset-FeishuCommunicationCounts $SourceStatus
            $SourceStatus.feishuCommunicationStatus = "misconfigured"
            return $result
        }

        $streamRead = Read-FeishuCommunicationBytesFromStream $stream
        if (-not $streamRead.valid) {
            Reset-FeishuCommunicationCounts $SourceStatus
            if ($streamRead.code -eq "file_boundary") {
                $SourceStatus.feishuCommunicationStatus = "invalid_input"
            } else {
                $SourceStatus.feishuCommunicationStatus = "read_error"
            }
            return $result
        }
        $bytes = $streamRead.bytes
    } catch {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "read_error"
        return $result
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }

    try {
        $text = ConvertFrom-FeishuUtf8Bytes $bytes
    } catch {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "invalid_input"
        return $result
    }

    $physicalLines = New-Object System.Collections.Generic.List[string]
    $rawLines = @([regex]::Split($text, "\n"))
    for ($lineIndex = 0; $lineIndex -lt $rawLines.Count; $lineIndex++) {
        $line = $rawLines[$lineIndex]
        if ($lineIndex -lt ($rawLines.Count - 1) -and
            $line.EndsWith("`r", [System.StringComparison]::Ordinal)) {
            $line = $line.Substring(0, $line.Length - 1)
        }
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            [void]$physicalLines.Add($line)
        }
    }
    if ($physicalLines.Count -eq 0) {
        $SourceStatus.feishuCommunicationStatus = "missing_input"
        return $result
    }
    if ($physicalLines.Count -gt $limits.maxRecords) {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "invalid_input"
        return $result
    }

    foreach ($line in @($physicalLines.ToArray())) {
        $SourceStatus.feishuCommunicationRecordsRead++

        if ($line.IndexOf("`r", [System.StringComparison]::Ordinal) -ge 0) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        try {
            $lineBytes = ConvertTo-FeishuUtf8Bytes $line
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if ($lineBytes.Length -gt $limits.maxLineBytes) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if (-not (Test-FeishuCommunicationJsonShape $line)) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        try {
            $record = $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        try {
            $validation = Test-FeishuCommunicationRecord $record
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if (-not $validation.valid) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        $sensitiveCategory = Get-FeishuSensitiveCategory $validation.normalizedSummary
        if ([string]$record.scope -eq "private" -or -not [string]::IsNullOrWhiteSpace($sensitiveCategory)) {
            $SourceStatus.feishuCommunicationRecordsHidden++
            continue
        }

        try {
            $localTime = [System.TimeZoneInfo]::ConvertTime($validation.occurredAt, $settings.timeZone)
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if ($localTime.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture) -ne $Date) {
            $SourceStatus.feishuCommunicationRecordsFiltered++
            continue
        }

        $normalizedRecord = [pscustomobject][ordered]@{
            schemaVersion = 1
            recordId = [string]$record.recordId
            occurredAt = [string]$record.occurredAt
            counterpartyRole = [string]$record.counterpartyRole
            communicationType = [string]$record.communicationType
            safeSummary = [string]$validation.normalizedSummary
            outcome = [string]$record.outcome
            scope = [string]$record.scope
        }
        try {
            $fingerprint = Get-FeishuCommunicationFingerprint $normalizedRecord
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        $disposition = Get-FeishuCommunicationDisposition $normalizedRecord.scope $normalizedRecord.safeSummary
        $include = ($disposition -eq "communication")
        $needsReview = ($disposition -eq "review_only")
        $title = Get-FeishuCommunicationTitle $normalizedRecord.counterpartyRole $normalizedRecord.communicationType
        $details = "沟通摘要：$($normalizedRecord.safeSummary)；沟通类型：$(Get-FeishuCommunicationTypeText $normalizedRecord.communicationType)；结果：$(Get-FeishuCommunicationOutcomeText $normalizedRecord.outcome)"
        $eventKey = New-StableEventKey "feishu" "communication" @($normalizedRecord.recordId)
        [void]$result.Add((New-InternEvent `
            -Date $Date `
            -Source "feishu" `
            -Category "communication" `
            -Actor "human" `
            -Title $title `
            -Details $details `
            -Evidence "" `
            -Confidence "medium" `
            -Include $include `
            -NeedsHumanReview $needsReview `
            -Relevance $(if ($include) { "high" } else { "medium" }) `
            -ArtifactType "communication" `
            -EventKey $eventKey `
            -ReportDisposition $disposition `
            -EventFingerprint $fingerprint
        ))
        $SourceStatus.feishuCommunicationRecordsAccepted++
    }

    if ($SourceStatus.feishuCommunicationRecordsRejected -eq $SourceStatus.feishuCommunicationRecordsRead) {
        $SourceStatus.feishuCommunicationStatus = "invalid_input"
    } elseif ($SourceStatus.feishuCommunicationRecordsRejected -gt 0) {
        $SourceStatus.feishuCommunicationStatus = "partial"
    } else {
        $SourceStatus.feishuCommunicationStatus = "loaded"
    }

    return $result
}

function Reset-FeishuEventSourceStatus {
    param([object]$SourceStatus)

    $SourceStatus.feishuEventReceiverStatus = "disabled"
    $SourceStatus.feishuEventCoverageMode = "not_configured"
    $SourceStatus.feishuEventCoverageStatus = "not_available"
    $SourceStatus.feishuEventCoverageStart = "not_available"
    $SourceStatus.feishuEventWatermark = "not_available"
    $SourceStatus.feishuEventHadGap = $false
    $SourceStatus.feishuEventGapReason = "none"
    $SourceStatus.feishuEventEditCoverage = "not_configured"
    $SourceStatus.feishuEventMessagesActive = 0
    $SourceStatus.feishuEventRecalls = 0
    $SourceStatus.feishuEventRecallReconciliation = "not_available"
    $SourceStatus.feishuEventCandidatesAccepted = 0
    $SourceStatus.feishuEventCandidatesWithdrawn = 0
    $SourceStatus.feishuEventCandidatesRejected = 0
}

function Get-FeishuEventEventsFromState {
    param(
        [object]$Config,
        [string]$Date,
        [string]$RepositoryRoot,
        [object]$SourceStatus,
        [scriptblock]$EventSettingsProvider = {
            param($ConfigValue, $RepositoryRootValue)
            Get-FeishuEventReceiverSettings -Config $ConfigValue -RepositoryRoot $RepositoryRootValue
        },
        [scriptblock]$MainSettingsProvider = {
            param($ConfigValue, $RepositoryRootValue)
            Get-FeishuReadOnlySettings -Config $ConfigValue -RepositoryRoot $RepositoryRootValue
        },
        [scriptblock]$CredentialProvider = {
            param($Reference)
            Get-InternCredential -Reference $Reference
        },
        [scriptblock]$StateReader = {
            param($StateDirectory, $DateValue, $ConfigHash, $HmacKey)
            Read-FeishuEventState -StateDirectory $StateDirectory -Date $DateValue -ConfigHash $ConfigHash -HmacKey $HmacKey
        },
        [DateTimeOffset]$Now = [DateTimeOffset]::UtcNow
    )

    $events = New-Object System.Collections.Generic.List[object]
    Reset-FeishuEventSourceStatus $SourceStatus
    $eventSettings = $null
    try {
        $values = @(& $EventSettingsProvider $Config $RepositoryRoot)
        if ($values.Count -ne 1 -or $null -eq $values[0]) { throw "invalid" }
        $eventSettings = $values[0]
    } catch {
        $SourceStatus.feishuEventReceiverStatus = "misconfigured"
        return @()
    }

    $eventStatus = [string]$eventSettings.status
    if (@("disabled", "misconfigured", "configured") -cnotcontains $eventStatus) {
        $SourceStatus.feishuEventReceiverStatus = "misconfigured"
        return @()
    }
    $SourceStatus.feishuEventReceiverStatus = $eventStatus
    if ($eventStatus -ceq "disabled") {
        $SourceStatus.feishuEventCoverageMode = [string]$eventSettings.coverageMode
        $SourceStatus.feishuEventEditCoverage = [string]$eventSettings.editCoverage
        return @()
    }
    if ($eventStatus -cne "configured") {
        return @()
    }
    $SourceStatus.feishuEventCoverageMode = [string]$eventSettings.coverageMode
    $SourceStatus.feishuEventEditCoverage = [string]$eventSettings.editCoverage

    $mainSettings = $null
    try {
        $values = @(& $MainSettingsProvider $Config $RepositoryRoot)
        if ($values.Count -ne 1 -or $null -eq $values[0] -or [string]$values[0].status -cne "configured") {
            throw "invalid"
        }
        $mainSettings = $values[0]
    } catch {
        $SourceStatus.feishuEventReceiverStatus = "misconfigured"
        return @()
    }

    $credential = $null
    [byte[]]$hmacKey = $null
    $stateRead = $null
    $subsequentTombstoneRefs = @{}
    $recallLookaheadExceeded = $false
    $recallReconciliationUnsafe = $false
    $recallReconciliationStatus = "checked_through_current_state"
    try {
        $credentialValues = @(& $CredentialProvider ([string]$mainSettings.hmacCredentialReference))
        if ($credentialValues.Count -ne 1 -or $null -eq $credentialValues[0] -or
            -not ($credentialValues[0].kind -is [string]) -or [string]$credentialValues[0].kind -cne "hmac_key" -or
            -not ($credentialValues[0].key -is [byte[]]) -or ([byte[]]$credentialValues[0].key).Length -lt 32) {
            throw "invalid"
        }
        $credential = $credentialValues[0]
        $hmacKey = New-Object byte[] ([byte[]]$credential.key).Length
        [Array]::Copy([byte[]]$credential.key, $hmacKey, $hmacKey.Length)
        $configHash = Get-FeishuReadOnlyCanonicalHash $Config
        $stateValues = @(& $StateReader ([string]$mainSettings.stateDirectory) $Date $configHash $hmacKey)
        if ($stateValues.Count -ne 1 -or $null -eq $stateValues[0]) { throw "invalid" }
        $stateRead = $stateValues[0]
        if ($stateRead.valid -is [bool] -and [bool]$stateRead.valid -and
            ($null -eq $stateRead.value -or
             -not (Test-FeishuEventStateObject -State $stateRead.value -ExpectedDate $Date -ExpectedConfigHash $configHash -HmacKey $hmacKey))) {
            $stateRead = [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }

        $targetDateValue = [DateTime]::MinValue
        if (-not [DateTime]::TryParseExact(
            $Date,
            "yyyy-MM-dd",
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref]$targetDateValue
        )) { throw "invalid" }
        $currentLocalDate = [TimeZoneInfo]::ConvertTime($Now.ToUniversalTime(), $mainSettings.timeZone).Date
        $lookaheadDays = [int]($currentLocalDate - $targetDateValue.Date).TotalDays
        if ($lookaheadDays -gt 31) {
            $recallLookaheadExceeded = $true
            $recallReconciliationStatus = "lookahead_limit_exceeded"
        } elseif ($lookaheadDays -gt 0) {
            for ($offset = 1; $offset -le $lookaheadDays; $offset++) {
                $laterDate = $targetDateValue.AddDays($offset).ToString("yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture)
                $laterValues = @(& $StateReader ([string]$mainSettings.stateDirectory) $laterDate $configHash $hmacKey)
                if ($laterValues.Count -ne 1 -or $null -eq $laterValues[0] -or
                    -not ($laterValues[0].valid -is [bool])) {
                    $recallReconciliationUnsafe = $true
                    $recallReconciliationStatus = "invalid_later_state"
                    continue
                }
                if (-not [bool]$laterValues[0].valid) {
                    if ([string]$laterValues[0].status -ceq "missing") {
                        if ($recallReconciliationStatus -cne "invalid_later_state") {
                            $recallReconciliationStatus = "partial"
                        }
                    } else {
                        $recallReconciliationUnsafe = $true
                        $recallReconciliationStatus = "invalid_later_state"
                    }
                    continue
                }
                if ($null -eq $laterValues[0].value -or
                    -not (Test-FeishuEventStateObject -State $laterValues[0].value -ExpectedDate $laterDate -ExpectedConfigHash $configHash -HmacKey $hmacKey)) {
                    $recallReconciliationUnsafe = $true
                    $recallReconciliationStatus = "invalid_later_state"
                    continue
                }
                foreach ($tombstone in @($laterValues[0].value.tombstones)) {
                    $subsequentTombstoneRefs[[string]$tombstone.messageRef] = $true
                }
            }
        } elseif ($lookaheadDays -lt 0) {
            $recallReconciliationStatus = "not_applicable"
        }
    } catch {
        $SourceStatus.feishuEventReceiverStatus = "credential_or_state_unavailable"
        return @()
    } finally {
        if ($null -ne $hmacKey) { [Array]::Clear($hmacKey, 0, $hmacKey.Length) }
        if ($null -ne $credential -and $credential.key -is [byte[]]) {
            [Array]::Clear($credential.key, 0, $credential.key.Length)
        }
    }

    if (-not ($stateRead.valid -is [bool]) -or -not [bool]$stateRead.valid -or $null -eq $stateRead.value) {
        $readStatus = [string]$stateRead.status
        $SourceStatus.feishuEventReceiverStatus = switch ($readStatus) {
            "missing" { "missing_state" }
            "misconfigured" { "misconfigured" }
            default { "invalid_state" }
        }
        return @()
    }

    $state = $stateRead.value
    $SourceStatus.feishuEventRecallReconciliation = $recallReconciliationStatus
    $SourceStatus.feishuEventCoverageStatus = [string]$state.coverageStatus
    $SourceStatus.feishuEventCoverageStart = $(
        if ([string]::IsNullOrWhiteSpace([string]$state.coverageStart)) { "not_available" } else { [string]$state.coverageStart }
    )
    $SourceStatus.feishuEventWatermark = $(
        if ([string]::IsNullOrWhiteSpace([string]$state.watermark)) { "not_available" } else { [string]$state.watermark }
    )
    $SourceStatus.feishuEventHadGap = [bool]$state.hadGap
    $SourceStatus.feishuEventGapReason = [string]$state.gapReason
    $SourceStatus.feishuEventMessagesActive = @($state.messages).Count
    $SourceStatus.feishuEventRecalls = @($state.tombstones).Count
    $SourceStatus.feishuEventReceiverStatus = $(
        if ([string]$state.coverageStatus -ceq "continuous") { "loaded" } else { "partial" }
    )
    if ([string]$SourceStatus.feishuEventRecallReconciliation -in @("partial", "lookahead_limit_exceeded", "invalid_later_state")) {
        $SourceStatus.feishuEventReceiverStatus = "partial"
    }
    if ($recallLookaheadExceeded -or $recallReconciliationUnsafe) {
        $SourceStatus.feishuEventCandidatesRejected = @($state.candidates).Count
        return @()
    }

    foreach ($candidate in @($state.candidates)) {
        $withdrawnLater = $false
        foreach ($messageRef in @($candidate.messageRefs)) {
            if ($subsequentTombstoneRefs.ContainsKey([string]$messageRef)) {
                $withdrawnLater = $true
                break
            }
        }
        if ($withdrawnLater) {
            $SourceStatus.feishuEventCandidatesWithdrawn++
            continue
        }
        $candidateValid = (Test-FeishuReadOnlyPersistedCandidate $candidate @($mainSettings.sensitiveAliases))
        if (-not $candidateValid -or [string]$candidate.counterpartyRole -cne "group") {
            $SourceStatus.feishuEventCandidatesRejected++
            $SourceStatus.feishuEventReceiverStatus = "partial"
            continue
        }

        $disposition = [string]$candidate.reportDisposition
        if ([bool]$candidate.completionClaim -or
            (Test-FeishuCompletionClaim ([string]$candidate.safeSummary)) -or
            (Test-FeishuAmbiguousClaim ([string]$candidate.safeSummary))) {
            $disposition = "review_only"
        }
        $title = "与项目成员$(switch ([string]$candidate.communicationType) {
            "technical_discussion" { "讨论技术问题" }
            "collaboration" { "开展研发协作沟通" }
            "requirement_confirmation" { "确认需求" }
            default { "确认沟通结论" }
        })"
        $details = "沟通摘要：$([string]$candidate.safeSummary)；沟通类型：$(Get-FeishuCommunicationTypeText ([string]$candidate.communicationType))；结果：$(Get-FeishuCommunicationOutcomeText ([string]$candidate.outcome))"
        $eventKey = New-StableEventKey "feishu_event_group" "communication" @([string]$candidate.candidateId)
        [void]$events.Add((New-InternEvent `
            -Date $Date -Source "feishu_event_group" -Category "communication" -Actor "human" `
            -Title $title -Details $details -Evidence "" -Confidence "low" `
            -Include ($disposition -ceq "communication") -NeedsHumanReview $true -Relevance "medium" `
            -ArtifactType "communication" -EventKey $eventKey -ReportDisposition $disposition `
            -EventFingerprint $eventKey -SummaryOrigin "model"))
        $SourceStatus.feishuEventCandidatesAccepted++
    }
    return @($events.ToArray())
}

function Get-GitHubEvents {
    param(
        [object]$GitHubConfig,
        [string]$Date,
        [object]$SourceStatus = $null
    )

    $result = New-Object System.Collections.Generic.List[object]
    $enabled = Get-ConfigBool $GitHubConfig "enabled" $false
    if (-not $enabled) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "disabled"
        }
        return $result
    }

    $useGhCli = Get-ConfigBool $GitHubConfig "useGhCli" $true
    if (-not $useGhCli) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "unavailable: gh CLI disabled"
        }
        return $result
    }

    $ghCommand = Get-Command gh -ErrorAction SilentlyContinue
    if (-not $ghCommand) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "unavailable: gh CLI not found"
        }
        return $result
    }

    try {
        & $ghCommand.Source auth status *> $null
        if ($LASTEXITCODE -eq 0) {
            if ($null -ne $SourceStatus) {
                $SourceStatus.githubStatus = "enabled"
            }
        } else {
            if ($null -ne $SourceStatus) {
                $SourceStatus.githubStatus = "unavailable: gh auth required"
            }
        }
    } catch {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "unavailable: gh auth check failed"
        }
    }

    return $result
}
