function Get-FeishuEventStateContracts {
    return [pscustomobject][ordered]@{
        sdkContract = "official_feishu_sdk_long_connection_v1"
        eventContract = "im.message.recalled_v1+im.message.receive_v1"
    }
}

function Get-FeishuEventStateGapReasons {
    return @(
        "none",
        "reconnect",
        "restart",
        "queue_overflow",
        "sequence_gap",
        "worker_failure",
        "state_write_failure"
    )
}

function Get-FeishuEventStateCountFields {
    return @(
        "controlEvents",
        "readyEvents",
        "eventsCommitted",
        "messagesUpserted",
        "messageDuplicates",
        "messageEdits",
        "recallsApplied",
        "recallDuplicates",
        "candidateUpserts",
        "candidatesRemoved",
        "gaps"
    )
}

function Get-FeishuEventStateFields {
    return @(
        "schemaVersion",
        "date",
        "configHash",
        "sdkContract",
        "eventContract",
        "coverageStart",
        "watermark",
        "epochId",
        "coverageStatus",
        "gapReason",
        "hadGap",
        "lastSequence",
        "counts",
        "messages",
        "tombstones",
        "candidates",
        "mac"
    )
}

function Test-FeishuEventDate {
    param([AllowNull()][object]$Value)

    if (-not ($Value -is [string]) -or [string]$Value -cnotmatch '^\d{4}-\d{2}-\d{2}$') {
        return $false
    }
    $parsed = [DateTime]::MinValue
    return [bool]([DateTime]::TryParseExact(
        [string]$Value,
        "yyyy-MM-dd",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None,
        [ref]$parsed
    ) -and $parsed.ToString("yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture) -ceq [string]$Value)
}

function ConvertTo-FeishuEventTimestamp {
    param([AllowNull()][object]$Value)

    $parsed = [DateTimeOffset]::MinValue
    if ($Value -is [DateTimeOffset]) {
        $parsed = [DateTimeOffset]$Value
    } elseif ($Value -is [string] -and [DateTimeOffset]::TryParseExact(
        [string]$Value,
        "o",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None,
        [ref]$parsed
    )) {
    } else {
        throw "invalid"
    }
    return $parsed.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
}

function Test-FeishuEventTimestamp {
    param([AllowNull()][object]$Value, [bool]$AllowEmpty = $false)

    if ($AllowEmpty -and $Value -is [string] -and [string]$Value -ceq "") {
        return $true
    }
    if (-not ($Value -is [string])) {
        return $false
    }
    try {
        return (ConvertTo-FeishuEventTimestamp $Value) -ceq [string]$Value
    } catch {
        return $false
    }
}

function Test-FeishuEventInteger {
    param([AllowNull()][object]$Value, [long]$Minimum = 0)

    if ($Value -is [byte] -or $Value -is [int16] -or $Value -is [int32] -or $Value -is [int64]) {
        return ([long]$Value -ge $Minimum)
    }
    return $false
}

function Test-FeishuEventHmacRef {
    param([AllowNull()][object]$Value)
    return [bool]($Value -is [string] -and [string]$Value -cmatch '^h1:[0-9a-f]{64}$')
}

function Copy-FeishuEventStateObject {
    param([object]$State)

    try {
        $json = $State | ConvertTo-Json -Depth 32 -Compress
        return ($json | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        throw "invalid"
    }
}

function Get-FeishuEventUnsignedState {
    param([object]$State)

    $unsigned = [ordered]@{}
    foreach ($field in @(Get-FeishuEventStateFields)) {
        if ($field -cne "mac") {
            $unsigned[$field] = $State.PSObject.Properties[$field].Value
        }
    }
    return [pscustomobject]$unsigned
}

function Set-FeishuEventStateMac {
    param([object]$State, [byte[]]$HmacKey)

    if ($null -eq $HmacKey -or $HmacKey.Length -lt 32) {
        throw "invalid"
    }
    $State.mac = Get-FeishuReadOnlyHmacHex -Key $HmacKey -Value (Get-FeishuEventUnsignedState $State)
    return $State
}

function Test-FeishuEventMacEqual {
    param([string]$Expected, [string]$Actual)

    if ($null -eq $Expected -or $null -eq $Actual -or $Expected.Length -ne $Actual.Length) {
        return $false
    }
    $difference = 0
    for ($index = 0; $index -lt $Expected.Length; $index++) {
        $difference = $difference -bor ([int][char]$Expected[$index] -bxor [int][char]$Actual[$index])
    }
    return ($difference -eq 0)
}

function Test-FeishuEventStateObject {
    param(
        [AllowNull()][object]$State,
        [string]$ExpectedDate = "",
        [string]$ExpectedConfigHash = "",
        [byte[]]$HmacKey
    )

    try {
        $fields = @(Get-FeishuEventStateFields)
        if (-not (Test-FeishuReadOnlyAllowedProperties -Object $State -Allowed $fields) -or
            @($State.PSObject.Properties.Name).Count -ne $fields.Count -or
            -not ($State.schemaVersion -is [int]) -or [int]$State.schemaVersion -ne 1 -or
            -not (Test-FeishuEventDate $State.date) -or
            (-not [string]::IsNullOrWhiteSpace($ExpectedDate) -and [string]$State.date -cne $ExpectedDate) -or
            -not ($State.configHash -is [string]) -or [string]$State.configHash -cnotmatch '^[0-9a-f]{64}$' -or
            (-not [string]::IsNullOrWhiteSpace($ExpectedConfigHash) -and [string]$State.configHash -cne $ExpectedConfigHash) -or
            -not ($State.sdkContract -is [string]) -or [string]$State.sdkContract -cne "official_feishu_sdk_long_connection_v1" -or
            -not ($State.eventContract -is [string]) -or [string]$State.eventContract -cne "im.message.recalled_v1+im.message.receive_v1" -or
            -not (Test-FeishuEventTimestamp $State.coverageStart $true) -or
            -not (Test-FeishuEventTimestamp $State.watermark $true) -or
            -not (Test-FeishuEventHmacRef $State.epochId) -or
            -not ($State.coverageStatus -is [string]) -or @("establishing", "continuous", "gap") -cnotcontains [string]$State.coverageStatus -or
            -not ($State.gapReason -is [string]) -or @(Get-FeishuEventStateGapReasons) -cnotcontains [string]$State.gapReason -or
            -not ($State.hadGap -is [bool]) -or
            -not (Test-FeishuEventInteger $State.lastSequence -1) -or
            -not ($State.counts -is [pscustomobject]) -or
            -not ($State.messages -is [System.Array]) -or
            -not ($State.tombstones -is [System.Array]) -or
            -not ($State.candidates -is [System.Array]) -or
            -not ($State.mac -is [string]) -or [string]$State.mac -cnotmatch '^[0-9a-f]{64}$' -or
            $null -eq $HmacKey -or $HmacKey.Length -lt 32) {
            return $false
        }

        $countFields = @(Get-FeishuEventStateCountFields)
        if (-not (Test-FeishuReadOnlyAllowedProperties -Object $State.counts -Allowed $countFields) -or
            @($State.counts.PSObject.Properties.Name).Count -ne $countFields.Count) {
            return $false
        }
        foreach ($name in $countFields) {
            if (-not (Test-FeishuEventInteger $State.counts.$name 0) -or [long]$State.counts.$name -gt [int]::MaxValue) {
                return $false
            }
        }

        if ((-not [bool]$State.hadGap -and [string]$State.gapReason -cne "none") -or
            ([bool]$State.hadGap -and [string]$State.gapReason -ceq "none") -or
            ([string]$State.coverageStatus -ceq "gap" -and -not [bool]$State.hadGap) -or
            ([string]$State.coverageStatus -cne "gap" -and [bool]$State.hadGap) -or
            ([string]$State.coverageStatus -ceq "continuous" -and
                ([string]::IsNullOrWhiteSpace([string]$State.coverageStart) -or
                 [string]::IsNullOrWhiteSpace([string]$State.watermark) -or
                 [long]$State.lastSequence -lt 0)) -or
            ([string]::IsNullOrWhiteSpace([string]$State.coverageStart) -and [long]$State.lastSequence -ne -1) -or
            ([long]$State.counts.eventsCommitted -eq 0 -and -not [string]::IsNullOrWhiteSpace([string]$State.watermark)) -or
            ([long]$State.counts.eventsCommitted -gt 0 -and [string]::IsNullOrWhiteSpace([string]$State.watermark))) {
            return $false
        }

        $messageFields = @("messageRef", "chatRef", "occurredAt", "observedVersion", "withdrawn")
        $activeRefs = @{}
        $previousRef = ""
        foreach ($message in @($State.messages)) {
            if (-not (Test-FeishuReadOnlyAllowedProperties -Object $message -Allowed $messageFields) -or
                @($message.PSObject.Properties.Name).Count -ne $messageFields.Count -or
                -not (Test-FeishuEventHmacRef $message.messageRef) -or
                -not (Test-FeishuEventHmacRef $message.chatRef) -or
                -not (Test-FeishuEventTimestamp $message.occurredAt) -or
                -not (Test-FeishuEventHmacRef $message.observedVersion) -or
                -not ($message.withdrawn -is [bool]) -or [bool]$message.withdrawn -or
                $activeRefs.ContainsKey([string]$message.messageRef) -or
                (-not [string]::IsNullOrEmpty($previousRef) -and [string]::CompareOrdinal($previousRef, [string]$message.messageRef) -ge 0)) {
                return $false
            }
            $activeRefs[[string]$message.messageRef] = $true
            $previousRef = [string]$message.messageRef
        }

        $tombstoneRefs = @{}
        $previousRef = ""
        foreach ($tombstone in @($State.tombstones)) {
            if (-not (Test-FeishuReadOnlyAllowedProperties -Object $tombstone -Allowed $messageFields) -or
                @($tombstone.PSObject.Properties.Name).Count -ne $messageFields.Count -or
                -not (Test-FeishuEventHmacRef $tombstone.messageRef) -or
                -not (Test-FeishuEventHmacRef $tombstone.chatRef) -or
                -not (Test-FeishuEventTimestamp $tombstone.occurredAt) -or
                -not (Test-FeishuEventHmacRef $tombstone.observedVersion) -or
                -not ($tombstone.withdrawn -is [bool]) -or -not [bool]$tombstone.withdrawn -or
                $tombstoneRefs.ContainsKey([string]$tombstone.messageRef) -or
                $activeRefs.ContainsKey([string]$tombstone.messageRef) -or
                (-not [string]::IsNullOrEmpty($previousRef) -and [string]::CompareOrdinal($previousRef, [string]$tombstone.messageRef) -ge 0)) {
                return $false
            }
            $tombstoneRefs[[string]$tombstone.messageRef] = $true
            $previousRef = [string]$tombstone.messageRef
        }

        $candidateIds = @{}
        $previousCandidateId = ""
        foreach ($candidate in @($State.candidates)) {
            if (-not (Test-FeishuReadOnlyPersistedCandidate $candidate) -or
                -not ($candidate.messageRefs -is [System.Array]) -or
                $candidateIds.ContainsKey([string]$candidate.candidateId) -or
                (-not [string]::IsNullOrEmpty($previousCandidateId) -and [string]::CompareOrdinal($previousCandidateId, [string]$candidate.candidateId) -ge 0)) {
                return $false
            }
            $candidateRefs = @{}
            foreach ($messageRef in @($candidate.messageRefs)) {
                if ($candidateRefs.ContainsKey([string]$messageRef) -or -not $activeRefs.ContainsKey([string]$messageRef)) {
                    return $false
                }
                $candidateRefs[[string]$messageRef] = $true
            }
            $candidateIds[[string]$candidate.candidateId] = $true
            $previousCandidateId = [string]$candidate.candidateId
        }

        if ([long]$State.counts.messagesUpserted -lt @($State.messages).Count -or
            [long]$State.counts.messageEdits -gt [long]$State.counts.messagesUpserted -or
            [long]$State.counts.recallsApplied -lt @($State.tombstones).Count -or
            [long]$State.counts.candidateUpserts -lt @($State.candidates).Count -or
            [long]$State.counts.eventsCommitted -ne
                ([long]$State.counts.messagesUpserted + [long]$State.counts.messageDuplicates +
                 [long]$State.counts.recallsApplied + [long]$State.counts.recallDuplicates) -or
            [long]$State.counts.controlEvents -lt [long]$State.counts.readyEvents) {
            return $false
        }

        $expectedMac = Get-FeishuReadOnlyHmacHex -Key $HmacKey -Value (Get-FeishuEventUnsignedState $State)
        return (Test-FeishuEventMacEqual $expectedMac ([string]$State.mac))
    } catch {
        return $false
    }
}

function Test-FeishuEventState {
    param(
        [AllowNull()][object]$State,
        [string]$ExpectedDate = "",
        [string]$ExpectedConfigHash = "",
        [byte[]]$HmacKey
    )

    return Test-FeishuEventStateObject -State $State -ExpectedDate $ExpectedDate -ExpectedConfigHash $ExpectedConfigHash -HmacKey $HmacKey
}

function New-FeishuEventStateObject {
    param(
        [string]$Date,
        [string]$ConfigHash,
        [byte[]]$HmacKey,
        [DateTimeOffset]$Now = [DateTimeOffset]::UtcNow
    )

    if (-not (Test-FeishuEventDate $Date) -or $ConfigHash -cnotmatch '^[0-9a-f]{64}$' -or
        $null -eq $HmacKey -or $HmacKey.Length -lt 32) {
        throw "invalid"
    }
    $contracts = Get-FeishuEventStateContracts
    $epochId = New-FeishuReadOnlyHmacReference -Key $HmacKey -Kind "feishu_event_epoch" -Value "$Date`0$ConfigHash`0unready"
    $counts = [ordered]@{}
    foreach ($name in @(Get-FeishuEventStateCountFields)) {
        $counts[$name] = 0
    }
    $state = [pscustomobject][ordered]@{
        schemaVersion = 1
        date = $Date
        configHash = $ConfigHash
        sdkContract = [string]$contracts.sdkContract
        eventContract = [string]$contracts.eventContract
        coverageStart = ""
        watermark = ""
        epochId = $epochId
        coverageStatus = "establishing"
        gapReason = "none"
        hadGap = $false
        lastSequence = -1
        counts = [pscustomobject]$counts
        messages = @()
        tombstones = @()
        candidates = @()
        mac = ("0" * 64)
    }
    $state = Set-FeishuEventStateMac -State $state -HmacKey $HmacKey
    if (-not (Test-FeishuEventStateObject -State $state -ExpectedDate $Date -ExpectedConfigHash $ConfigHash -HmacKey $HmacKey)) {
        throw "invalid"
    }
    return $state
}

function Add-FeishuEventStateCount {
    param([object]$State, [string]$Name, [int]$Amount = 1)

    if (@(Get-FeishuEventStateCountFields) -cnotcontains $Name -or $Amount -lt 0) {
        throw "invalid"
    }
    $current = [long]$State.counts.$Name
    if ($current + $Amount -gt [int]::MaxValue) {
        throw "invalid"
    }
    $State.counts.$Name = [int]($current + $Amount)
}

function Set-FeishuEventStateGap {
    param([object]$State, [string]$Reason)

    if (@(Get-FeishuEventStateGapReasons) -cnotcontains $Reason -or $Reason -ceq "none") {
        throw "invalid"
    }
    if (-not [bool]$State.hadGap) {
        $State.gapReason = $Reason
    }
    $State.hadGap = $true
    $State.coverageStatus = "gap"
    Add-FeishuEventStateCount -State $State -Name "gaps"
}

function Complete-FeishuEventLedgerStep {
    param(
        [object]$State,
        [long]$Sequence,
        [string]$OccurredAt
    )

    if ([string]::IsNullOrWhiteSpace([string]$State.coverageStart) -or $Sequence -lt 0) {
        throw "invalid"
    }
    $last = [long]$State.lastSequence
    if ($last -ge 0 -and $Sequence -le $last) {
        throw "invalid"
    }
    if ($last -ge 0 -and $Sequence -ne ($last + 1)) {
        Set-FeishuEventStateGap -State $State -Reason "sequence_gap"
    }
    $eventTime = [DateTimeOffset]::ParseExact(
        $OccurredAt,
        "o",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None
    )
    $coverageStart = [DateTimeOffset]::ParseExact(
        [string]$State.coverageStart,
        "o",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None
    )
    if ($eventTime -lt $coverageStart) {
        throw "invalid"
    }
    if ([string]::IsNullOrWhiteSpace([string]$State.watermark)) {
        $State.watermark = $OccurredAt
    } else {
        $watermark = [DateTimeOffset]::ParseExact(
            [string]$State.watermark,
            "o",
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None
        )
        if ($eventTime -gt $watermark) {
            $State.watermark = $OccurredAt
        }
    }
    $State.lastSequence = $Sequence
    Add-FeishuEventStateCount -State $State -Name "eventsCommitted"
    if (-not [bool]$State.hadGap) {
        $State.coverageStatus = "continuous"
    }
}

function Remove-FeishuEventDependentCandidates {
    param([object]$State, [string]$MessageRef)

    $kept = New-Object System.Collections.Generic.List[object]
    $removed = 0
    foreach ($candidate in @($State.candidates)) {
        if (@($candidate.messageRefs) -ccontains $MessageRef) {
            $removed++
        } else {
            [void]$kept.Add($candidate)
        }
    }
    $State.candidates = @($kept.ToArray())
    if ($removed -gt 0) {
        Add-FeishuEventStateCount -State $State -Name "candidatesRemoved" -Amount $removed
    }
}

function Apply-FeishuEventStateControl {
    param(
        [object]$State,
        [string]$Control,
        [long]$Sequence = -1,
        [AllowNull()][object]$OccurredAt,
        [byte[]]$HmacKey
    )

    if (-not (Test-FeishuEventStateObject -State $State -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey) -or
        @("ready", "reconnect", "restart", "queue_overflow", "sequence_gap", "worker_failure", "state_write_failure") -cnotcontains $Control -or
        $Sequence -lt -1) {
        throw "invalid"
    }
    $timestamp = ConvertTo-FeishuEventTimestamp $OccurredAt
    $next = Copy-FeishuEventStateObject $State
    Add-FeishuEventStateCount -State $next -Name "controlEvents"
    if ($Control -ceq "ready") {
        if (-not [string]::IsNullOrWhiteSpace([string]$next.watermark)) {
            $readyTime = [DateTimeOffset]::ParseExact($timestamp, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None)
            $watermark = [DateTimeOffset]::ParseExact([string]$next.watermark, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None)
            if ($readyTime -lt $watermark) {
                throw "invalid"
            }
        }
        Add-FeishuEventStateCount -State $next -Name "readyEvents"
        $next.coverageStart = $timestamp
        $next.lastSequence = -1
        $readyOrdinal = [int]$next.counts.readyEvents
        $next.epochId = New-FeishuReadOnlyHmacReference -Key $HmacKey -Kind "feishu_event_epoch" -Value "$([string]$next.date)`0$([string]$next.configHash)`0$timestamp`0$readyOrdinal"
        if ([bool]$next.hadGap) {
            $next.coverageStatus = "gap"
        } else {
            $next.coverageStatus = "establishing"
        }
    } else {
        Set-FeishuEventStateGap -State $next -Reason $Control
    }
    $next = Set-FeishuEventStateMac -State $next -HmacKey $HmacKey
    if (-not (Test-FeishuEventStateObject -State $next -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey)) {
        throw "invalid"
    }
    return $next
}

function Upsert-FeishuEventStateMessage {
    param(
        [object]$State,
        [object]$MessageState,
        [long]$Sequence,
        [AllowNull()][object]$OccurredAt,
        [byte[]]$HmacKey
    )

    if (-not (Test-FeishuEventStateObject -State $State -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey) -or
        -not (Test-FeishuReadOnlyAllowedProperties -Object $MessageState -Allowed @("messageRef", "chatRef", "observedVersion")) -or
        @($MessageState.PSObject.Properties.Name).Count -ne 3 -or
        -not (Test-FeishuEventHmacRef $MessageState.messageRef) -or
        -not (Test-FeishuEventHmacRef $MessageState.chatRef) -or
        -not (Test-FeishuEventHmacRef $MessageState.observedVersion) -or
        $Sequence -lt 0) {
        throw "invalid"
    }
    $timestamp = ConvertTo-FeishuEventTimestamp $OccurredAt
    $next = Copy-FeishuEventStateObject $State
    foreach ($tombstone in @($next.tombstones)) {
        if ([string]$tombstone.messageRef -ceq [string]$MessageState.messageRef) {
            throw "invalid"
        }
    }

    $messages = New-Object System.Collections.Generic.List[object]
    $found = $false
    foreach ($message in @($next.messages)) {
        if ([string]$message.messageRef -cne [string]$MessageState.messageRef) {
            [void]$messages.Add($message)
            continue
        }
        $found = $true
        if ([string]$message.chatRef -cne [string]$MessageState.chatRef) {
            throw "invalid"
        }
        if ([string]$message.observedVersion -ceq [string]$MessageState.observedVersion) {
            [void]$messages.Add($message)
            Add-FeishuEventStateCount -State $next -Name "messageDuplicates"
        } else {
            [void]$messages.Add([pscustomobject][ordered]@{
                messageRef = [string]$MessageState.messageRef
                chatRef = [string]$MessageState.chatRef
                occurredAt = $timestamp
                observedVersion = [string]$MessageState.observedVersion
                withdrawn = $false
            })
            Add-FeishuEventStateCount -State $next -Name "messagesUpserted"
            Add-FeishuEventStateCount -State $next -Name "messageEdits"
            Remove-FeishuEventDependentCandidates -State $next -MessageRef ([string]$MessageState.messageRef)
        }
    }
    if (-not $found) {
        [void]$messages.Add([pscustomobject][ordered]@{
            messageRef = [string]$MessageState.messageRef
            chatRef = [string]$MessageState.chatRef
            occurredAt = $timestamp
            observedVersion = [string]$MessageState.observedVersion
            withdrawn = $false
        })
        Add-FeishuEventStateCount -State $next -Name "messagesUpserted"
    }
    $next.messages = @($messages.ToArray() | Sort-Object -Property messageRef)
    Complete-FeishuEventLedgerStep -State $next -Sequence $Sequence -OccurredAt $timestamp
    $next = Set-FeishuEventStateMac -State $next -HmacKey $HmacKey
    if (-not (Test-FeishuEventStateObject -State $next -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey)) {
        throw "invalid"
    }
    return $next
}

function Apply-FeishuEventStateRecall {
    param(
        [object]$State,
        [string]$MessageRef,
        [string]$ChatRef,
        [long]$Sequence,
        [AllowNull()][object]$OccurredAt,
        [byte[]]$HmacKey
    )

    if (-not (Test-FeishuEventStateObject -State $State -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey) -or
        -not (Test-FeishuEventHmacRef $MessageRef) -or -not (Test-FeishuEventHmacRef $ChatRef) -or $Sequence -lt 0) {
        throw "invalid"
    }
    $timestamp = ConvertTo-FeishuEventTimestamp $OccurredAt
    $next = Copy-FeishuEventStateObject $State
    $tombstones = New-Object System.Collections.Generic.List[object]
    $alreadyWithdrawn = $false
    foreach ($tombstone in @($next.tombstones)) {
        if ([string]$tombstone.messageRef -ceq $MessageRef) {
            if ([string]$tombstone.chatRef -cne $ChatRef) {
                throw "invalid"
            }
            $alreadyWithdrawn = $true
        }
        [void]$tombstones.Add($tombstone)
    }

    $messages = New-Object System.Collections.Generic.List[object]
    foreach ($message in @($next.messages)) {
        if ([string]$message.messageRef -ceq $MessageRef) {
            if ([string]$message.chatRef -cne $ChatRef) {
                throw "invalid"
            }
        } else {
            [void]$messages.Add($message)
        }
    }
    $next.messages = @($messages.ToArray() | Sort-Object -Property messageRef)
    Remove-FeishuEventDependentCandidates -State $next -MessageRef $MessageRef
    if ($alreadyWithdrawn) {
        Add-FeishuEventStateCount -State $next -Name "recallDuplicates"
    } else {
        $recallVersion = New-FeishuReadOnlyHmacReference -Key $HmacKey -Kind "feishu_event_recall_version" -Value "$MessageRef`0$ChatRef`0$timestamp`0$Sequence"
        [void]$tombstones.Add([pscustomobject][ordered]@{
            messageRef = $MessageRef
            chatRef = $ChatRef
            occurredAt = $timestamp
            observedVersion = $recallVersion
            withdrawn = $true
        })
        Add-FeishuEventStateCount -State $next -Name "recallsApplied"
    }
    $next.tombstones = @($tombstones.ToArray() | Sort-Object -Property messageRef)
    Complete-FeishuEventLedgerStep -State $next -Sequence $Sequence -OccurredAt $timestamp
    $next = Set-FeishuEventStateMac -State $next -HmacKey $HmacKey
    if (-not (Test-FeishuEventStateObject -State $next -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey)) {
        throw "invalid"
    }
    return $next
}

function Upsert-FeishuEventStateCandidates {
    param(
        [object]$State,
        [object[]]$Candidates,
        [byte[]]$HmacKey
    )

    if (-not (Test-FeishuEventStateObject -State $State -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey) -or
        $null -eq $Candidates) {
        throw "invalid"
    }
    $activeRefs = @{}
    foreach ($message in @($State.messages)) {
        $activeRefs[[string]$message.messageRef] = $true
    }
    $incomingIds = @{}
    foreach ($candidate in @($Candidates)) {
        if (-not (Test-FeishuReadOnlyPersistedCandidate $candidate) -or $incomingIds.ContainsKey([string]$candidate.candidateId)) {
            throw "invalid"
        }
        $refs = @{}
        foreach ($messageRef in @($candidate.messageRefs)) {
            if ($refs.ContainsKey([string]$messageRef) -or -not $activeRefs.ContainsKey([string]$messageRef)) {
                throw "invalid"
            }
            $refs[[string]$messageRef] = $true
        }
        $incomingIds[[string]$candidate.candidateId] = $candidate
    }

    $next = Copy-FeishuEventStateObject $State
    $merged = @{}
    foreach ($candidate in @($next.candidates)) {
        $merged[[string]$candidate.candidateId] = $candidate
    }
    foreach ($candidate in @($Candidates)) {
        $merged[[string]$candidate.candidateId] = $candidate
    }
    $candidateList = New-Object System.Collections.Generic.List[object]
    foreach ($candidateId in @($merged.Keys | Sort-Object)) {
        [void]$candidateList.Add($merged[$candidateId])
    }
    $next.candidates = @($candidateList.ToArray())
    if (@($Candidates).Count -gt 0) {
        Add-FeishuEventStateCount -State $next -Name "candidateUpserts" -Amount @($Candidates).Count
    }
    $next = Set-FeishuEventStateMac -State $next -HmacKey $HmacKey
    if (-not (Test-FeishuEventStateObject -State $next -ExpectedDate ([string]$State.date) -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey)) {
        throw "invalid"
    }
    return $next
}

function Get-FeishuEventStatePath {
    param([string]$StateDirectory, [string]$Date)

    if (-not (Test-FeishuEventDate $Date)) {
        throw "invalid"
    }
    return Join-Path $StateDirectory ("feishu-event-{0}.state.json" -f $Date)
}

function Test-FeishuEventStateStorage {
    param([string]$StateDirectory, [string]$Path, [bool]$RequireExisting = $false)

    try {
        if (-not [IO.Directory]::Exists($StateDirectory) -or
            -not (Test-FeishuReadOnlyPrivateDirectoryOwner $StateDirectory) -or
            -not (Test-FeishuPathWithin $Path $StateDirectory)) {
            return $false
        }
        $safety = Test-FeishuExistingPathSafety -Path $Path -RejectGitAncestor $true -RejectHardLink $true
        if (-not $safety.valid -or ($RequireExisting -and (-not $safety.exists -or $safety.isContainer))) {
            return $false
        }
        return $true
    } catch {
        return $false
    }
}

function Read-FeishuEventState {
    param(
        [string]$StateDirectory,
        [string]$Date,
        [string]$ConfigHash,
        [byte[]]$HmacKey
    )

    $handle = $null
    $guard = $null
    try {
        if (-not (Test-FeishuEventDate $Date) -or $ConfigHash -cnotmatch '^[0-9a-f]{64}$') {
            return [pscustomobject]@{ valid = $false; status = "misconfigured"; value = $null }
        }
        $path = Get-FeishuEventStatePath -StateDirectory $StateDirectory -Date $Date
        if (-not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $path)) {
            return [pscustomobject]@{ valid = $false; status = "misconfigured"; value = $null }
        }
        if (-not [IO.File]::Exists($path)) {
            return [pscustomobject]@{ valid = $false; status = "missing"; value = $null }
        }
        $guard = Open-FeishuReadOnlyDirectoryGuard $StateDirectory
        $handle = Open-FeishuReadOnlyAtomicStateHandle $path $false
        if ($null -eq $guard -or $null -eq $handle -or
            -not [bool]$guard.MatchesPath($StateDirectory) -or
            -not [bool]$handle.IsSafeRegularSingleLink() -or
            -not [bool]$handle.MatchesPath($path) -or
            -not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $path -RequireExisting $true)) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        [byte[]]$bytes = $handle.ReadAll(4194304)
        if ($null -eq $bytes -or $bytes.Length -lt 2 -or $bytes.Length -gt 4194304 -or
            -not [bool]$handle.MatchesPathAndBytes($path, $bytes) -or
            -not [bool]$guard.MatchesPath($StateDirectory)) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        $text = ConvertFrom-FeishuUtf8Bytes $bytes
        $shape = Get-FeishuJsonObjectShape $text
        if (-not $shape.valid) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        $value = $text | ConvertFrom-Json -ErrorAction Stop
        if (-not (Test-FeishuEventStateObject -State $value -ExpectedDate $Date -ExpectedConfigHash $ConfigHash -HmacKey $HmacKey)) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        return [pscustomobject]@{ valid = $true; status = "loaded"; value = $value }
    } catch {
        return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
    } finally {
        if ($null -ne $handle) { $handle.Dispose() }
        if ($null -ne $guard) { $guard.Dispose() }
    }
}

function Write-FeishuEventStateAtomic {
    param(
        [string]$StateDirectory,
        [string]$Date,
        [string]$ConfigHash,
        [object]$State,
        [byte[]]$HmacKey
    )

    $handle = $null
    $guard = $null
    $committed = $false
    $renamed = $false
    try {
        if (-not (Test-FeishuEventStateObject -State $State -ExpectedDate $Date -ExpectedConfigHash $ConfigHash -HmacKey $HmacKey)) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        $target = Get-FeishuEventStatePath -StateDirectory $StateDirectory -Date $Date
        if (-not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $target)) {
            return [pscustomobject]@{ valid = $false; status = "misconfigured"; value = $null }
        }
        $json = $State | ConvertTo-Json -Depth 32 -Compress
        [byte[]]$bytes = (New-Object Text.UTF8Encoding($false, $true)).GetBytes($json)
        if ($bytes.Length -lt 2 -or $bytes.Length -gt 4194304) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        $temporary = Join-Path $StateDirectory (".feishu-event-{0}.{1}.tmp" -f $Date, [guid]::NewGuid().ToString("N"))
        if (-not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $temporary)) {
            return [pscustomobject]@{ valid = $false; status = "misconfigured"; value = $null }
        }
        $guard = Open-FeishuReadOnlyDirectoryGuard $StateDirectory
        $handle = Open-FeishuReadOnlyAtomicStateHandle $temporary $true
        if ($null -eq $guard -or $null -eq $handle -or
            -not [bool]$guard.MatchesPath($StateDirectory) -or
            -not [bool]$handle.IsSafeRegularSingleLink()) {
            return [pscustomobject]@{ valid = $false; status = "write_failed"; value = $null }
        }
        $temporaryMatches = $false
        for ($attempt = 0; $attempt -lt 50; $attempt++) {
            if ([bool]$handle.MatchesPath($temporary)) {
                $temporaryMatches = $true
                break
            }
            [Threading.Thread]::Sleep(1)
        }
        if (-not $temporaryMatches -or
            -not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $temporary -RequireExisting $true) -or
            -not [bool]$handle.WriteAll($bytes)) {
            return [pscustomobject]@{ valid = $false; status = "write_failed"; value = $null }
        }
        $bytesMatch = $false
        for ($attempt = 0; $attempt -lt 50; $attempt++) {
            if ([bool]$handle.MatchesPathAndBytes($temporary, $bytes)) {
                $bytesMatch = $true
                break
            }
            [Threading.Thread]::Sleep(1)
        }
        if (-not $bytesMatch -or -not [bool]$guard.MatchesPath($StateDirectory) -or
            -not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $target)) {
            return [pscustomobject]@{ valid = $false; status = "write_failed"; value = $null }
        }
        # A Windows directory guard intentionally denies rename sharing. Keep it
        # through validation and the complete temporary-file write, then release
        # it for the handle-based atomic rename and immediately reacquire it for
        # post-commit identity and ACL verification.
        $guard.Dispose()
        $guard = $null
        $targetExists = [IO.File]::Exists($target)
        $script:FeishuReadOnlyAtomicWriteHandle = $handle
        try {
            $moveSucceeded = Move-FeishuReadOnlyFileAtomic -SourcePath $temporary -DestinationPath $target -ReplaceExisting $targetExists
            if (-not $moveSucceeded) {
                # Rename can have reached the destination even if a subsequent
                # handle verification failed. Never mark-delete a handle that
                # may already name the real daily state.
                if ([bool]$handle.MatchesPath($target)) {
                    $renamed = $true
                }
                return [pscustomobject]@{ valid = $false; status = "write_failed"; value = $null }
            }
            $renamed = $true
        } finally {
            $script:FeishuReadOnlyAtomicWriteHandle = $null
        }
        $guard = Open-FeishuReadOnlyDirectoryGuard $StateDirectory
        $targetMatches = $false
        for ($attempt = 0; $attempt -lt 50; $attempt++) {
            if ([bool]$handle.MatchesPathAndBytes($target, $bytes)) {
                $targetMatches = $true
                break
            }
            [Threading.Thread]::Sleep(1)
        }
        if ($null -eq $guard -or -not $targetMatches -or -not [bool]$handle.MatchesBytes($bytes) -or
            -not [bool]$guard.MatchesPath($StateDirectory) -or
            -not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $target -RequireExisting $true)) {
            return [pscustomobject]@{ valid = $false; status = "write_failed"; value = $null }
        }
        $committed = $true
        return [pscustomobject]@{ valid = $true; status = "written"; value = $null }
    } catch {
        return [pscustomobject]@{ valid = $false; status = "write_failed"; value = $null }
    } finally {
        $script:FeishuReadOnlyAtomicWriteHandle = $null
        if ($null -ne $handle) {
            if (-not $committed -and -not $renamed) {
                try { [void]$handle.MarkDelete() } catch { }
            }
            $handle.Dispose()
        }
        if ($null -ne $guard) { $guard.Dispose() }
    }
}
