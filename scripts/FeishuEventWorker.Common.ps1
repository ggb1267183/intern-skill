function ConvertTo-FeishuEventProtocolTimestamp {
    param([AllowNull()][object]$Value)

    if (-not ($Value -is [string]) -or [string]::IsNullOrWhiteSpace([string]$Value) -or
        ([string]$Value).Length -gt 64) {
        throw "invalid"
    }
    $parsed = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse(
        [string]$Value,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal,
        [ref]$parsed
    )) {
        throw "invalid"
    }
    return $parsed.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
}

function ConvertFrom-FeishuEventProtocolHandshake {
    param(
        [AllowNull()][string]$Line,
        [string]$ExpectedToken
    )

    try {
        if ([string]::IsNullOrWhiteSpace($Line) -or $Line.Length -gt 1024 -or
            $ExpectedToken -cnotmatch '^[A-Za-z0-9_-]{32,256}$') {
            throw "invalid"
        }
        $parsed = ConvertFrom-InternCredentialStrictJson $Line
        if (-not $parsed.valid -or
            -not (Test-InternCredentialExactProperties $parsed.value @("handshakeToken")) -or
            -not ($parsed.value.handshakeToken -is [string]) -or
            -not [string]::Equals(
                [string]$parsed.value.handshakeToken,
                $ExpectedToken,
                [StringComparison]::Ordinal
            )) {
            throw "invalid"
        }
        return $true
    } catch {
        return $false
    }
}

function ConvertFrom-FeishuEventProtocolRecord {
    param([AllowNull()][string]$Line)

    try {
        if ([string]::IsNullOrWhiteSpace($Line) -or $Line.Length -gt 262144 -or
            $Line -match '[\r\n]') {
            throw "invalid"
        }
        $parsed = ConvertFrom-InternCredentialStrictJson $Line
        if (-not $parsed.valid -or
            -not (Test-InternCredentialExactProperties $parsed.value @("sequence", "receivedAt", "kind", "payload")) -or
            -not ($parsed.value.sequence -is [int]) -or [int]$parsed.value.sequence -lt 1 -or
            -not ($parsed.value.kind -is [string]) -or
            @("receive", "recalled", "ready", "reconnecting", "reconnected", "gap", "fatal") -cnotcontains [string]$parsed.value.kind) {
            throw "invalid"
        }
        $receivedAt = ConvertTo-FeishuEventProtocolTimestamp $parsed.value.receivedAt
        $kind = [string]$parsed.value.kind
        if (@("ready", "reconnecting", "reconnected") -ccontains $kind) {
            if ($null -ne $parsed.value.payload) { throw "invalid" }
        } elseif ($kind -ceq "gap") {
            if (-not (Test-InternCredentialExactProperties $parsed.value.payload @("reason")) -or
                -not ($parsed.value.payload.reason -is [string]) -or
                [string]$parsed.value.payload.reason -cne "queue_overflow") { throw "invalid" }
        } elseif ($kind -ceq "fatal") {
            if (-not (Test-InternCredentialExactProperties $parsed.value.payload @("reason")) -or
                -not ($parsed.value.payload.reason -is [string]) -or
                [string]$parsed.value.payload.reason -cne "sdk_error") { throw "invalid" }
        } elseif ($null -eq $parsed.value.payload -or -not ($parsed.value.payload -is [pscustomobject])) {
            throw "invalid"
        }
        return [pscustomobject][ordered]@{
            valid = $true
            sequence = [int]$parsed.value.sequence
            receivedAt = $receivedAt
            kind = $kind
            payload = $parsed.value.payload
        }
    } catch {
        return [pscustomobject][ordered]@{
            valid = $false
            sequence = 0
            receivedAt = ""
            kind = ""
            payload = $null
        }
    }
}

function ConvertFrom-FeishuEventEpochMilliseconds {
    param([AllowNull()][object]$Value)

    if (-not ($Value -is [string]) -or [string]$Value -cnotmatch '^[0-9]{10,13}$') {
        throw "invalid"
    }
    [long]$number = 0
    if (-not [long]::TryParse([string]$Value, [ref]$number)) { throw "invalid" }
    if ([string]$Value -cmatch '^[0-9]{10}$') { $number *= 1000 }
    try {
        return [DateTimeOffset]::FromUnixTimeMilliseconds($number).ToUniversalTime().ToString(
            "o",
            [Globalization.CultureInfo]::InvariantCulture
        )
    } catch {
        throw "invalid"
    }
}

function ConvertFrom-FeishuEventReceivePayload {
    param([AllowNull()][object]$Payload)

    try {
        if ($null -eq $Payload -or -not ($Payload -is [pscustomobject]) -or
            $null -eq $Payload.message -or -not ($Payload.message -is [pscustomobject]) -or
            $null -eq $Payload.sender -or -not ($Payload.sender -is [pscustomobject])) {
            throw "invalid"
        }
        $message = $Payload.message
        $sender = $Payload.sender
        foreach ($name in @("message_id", "chat_id", "chat_type", "message_type", "content", "create_time")) {
            $property = $message.PSObject.Properties[$name]
            if ($null -eq $property -or -not ($property.Value -is [string])) { throw "invalid" }
        }
        if ([string]$message.message_id -cnotmatch '^(?:om|omt)_[A-Za-z0-9_-]{4,256}$' -or
            [string]$message.chat_id -cnotmatch '^oc_[A-Za-z0-9_-]{4,256}$' -or
            @("group", "p2p") -cnotcontains [string]$message.chat_type -or
            @("text", "post") -cnotcontains [string]$message.message_type -or
            [string]::IsNullOrWhiteSpace([string]$message.content) -or
            ([string]$message.content).Length -gt 131072) {
            throw "invalid"
        }
        if (-not ($sender.sender_type -is [string]) -or
            [string]$sender.sender_type -cne "user" -or
            $null -eq $sender.sender_id -or -not ($sender.sender_id -is [pscustomobject]) -or
            -not ($sender.sender_id.open_id -is [string]) -or
            [string]$sender.sender_id.open_id -cnotmatch '^ou_[A-Za-z0-9_-]{4,256}$') {
            throw "invalid"
        }
        return [pscustomobject][ordered]@{
            valid = $true
            messageId = [string]$message.message_id
            chatId = [string]$message.chat_id
            chatType = [string]$message.chat_type
            messageType = [string]$message.message_type
            content = [string]$message.content
            createdAt = ConvertFrom-FeishuEventEpochMilliseconds $message.create_time
            senderOpenId = [string]$sender.sender_id.open_id
        }
    } catch {
        return [pscustomobject][ordered]@{
            valid = $false
            messageId = ""
            chatId = ""
            chatType = ""
            messageType = ""
            content = ""
            createdAt = ""
            senderOpenId = ""
        }
    }
}

function ConvertFrom-FeishuEventRecallPayload {
    param([AllowNull()][object]$Payload)

    try {
        if ($null -eq $Payload -or -not ($Payload -is [pscustomobject])) { throw "invalid" }
        foreach ($name in @("message_id", "chat_id", "recall_time")) {
            $property = $Payload.PSObject.Properties[$name]
            if ($null -eq $property -or -not ($property.Value -is [string])) { throw "invalid" }
        }
        if ([string]$Payload.message_id -cnotmatch '^(?:om|omt)_[A-Za-z0-9_-]{4,256}$' -or
            [string]$Payload.chat_id -cnotmatch '^oc_[A-Za-z0-9_-]{4,256}$') {
            throw "invalid"
        }
        return [pscustomobject][ordered]@{
            valid = $true
            messageId = [string]$Payload.message_id
            chatId = [string]$Payload.chat_id
            recalledAt = ConvertFrom-FeishuEventEpochMilliseconds $Payload.recall_time
        }
    } catch {
        return [pscustomobject][ordered]@{
            valid = $false
            messageId = ""
            chatId = ""
            recalledAt = ""
        }
    }
}

function New-FeishuEventMessageState {
    param(
        [string]$MessageId,
        [string]$ChatId,
        [string]$UpdatedAt,
        [AllowNull()][string]$RawContent,
        [byte[]]$HmacKey
    )

    $messageRef = New-FeishuReadOnlyHmacReference $HmacKey "message" $MessageId
    $chatRef = New-FeishuReadOnlyHmacReference $HmacKey "chat" $ChatId
    $contentRef = New-FeishuReadOnlyHmacReference $HmacKey "content" ([string]$RawContent)
    $versionRef = New-FeishuReadOnlyHmacReference $HmacKey "version" "$messageRef|$UpdatedAt|$contentRef"
    return [pscustomobject][ordered]@{
        messageRef = $messageRef
        chatRef = $chatRef
        observedVersion = $versionRef
    }
}

function Test-FeishuEventChatAllowed {
    param(
        [string]$ChatId,
        [AllowNull()][object]$AllowedChatIds
    )

    if ($null -eq $AllowedChatIds) { return $false }
    try { return [bool]$AllowedChatIds.Contains($ChatId) } catch { return $false }
}

function Get-FeishuEventMessageLedgerDisposition {
    param(
        [object]$State,
        [object]$MessageState
    )

    foreach ($tombstone in @($State.tombstones)) {
        if ([string]$tombstone.messageRef -ceq [string]$MessageState.messageRef) {
            if ([string]$tombstone.chatRef -cne [string]$MessageState.chatRef) { return "conflict" }
            return "tombstoned"
        }
    }
    foreach ($message in @($State.messages)) {
        if ([string]$message.messageRef -cne [string]$MessageState.messageRef) { continue }
        if ([string]$message.chatRef -cne [string]$MessageState.chatRef) { return "conflict" }
        if ([string]$message.observedVersion -ceq [string]$MessageState.observedVersion) { return "duplicate" }
        return "edit"
    }
    return "new"
}

function Initialize-FeishuEventConnectedDateState {
    param(
        [object]$State,
        [string]$DayStart,
        [string]$ConnectionReadyAt,
        [string]$RecordReceivedAt,
        [string]$RecordKind,
        [byte[]]$HmacKey
    )

    if (-not [string]::IsNullOrWhiteSpace([string]$State.coverageStart) -or
        @("ready", "reconnected") -ccontains $RecordKind) {
        return $State
    }
    if (@("receive", "recalled", "reconnecting", "gap", "fatal") -cnotcontains $RecordKind) {
        throw "invalid"
    }
    $day = [DateTimeOffset]::ParseExact(
        (ConvertTo-FeishuEventProtocolTimestamp $DayStart), "o",
        [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None
    )
    $ready = [DateTimeOffset]::ParseExact(
        (ConvertTo-FeishuEventProtocolTimestamp $ConnectionReadyAt), "o",
        [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None
    )
    $received = [DateTimeOffset]::ParseExact(
        (ConvertTo-FeishuEventProtocolTimestamp $RecordReceivedAt), "o",
        [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None
    )
    $effective = $(if ($ready -gt $day) { $ready } else { $day })
    if ($effective -gt $received) { throw "invalid" }
    return Apply-FeishuEventStateControl `
        -State $State -Control "ready" -OccurredAt $effective -HmacKey $HmacKey
}

function Apply-FeishuEventCrossDateRecall {
    param(
        [object]$State,
        [string]$MessageRef,
        [string]$ChatRef,
        [string]$RecalledAt,
        [long]$Sequence,
        [byte[]]$HmacKey
    )

    if (-not (Test-FeishuEventStateObject `
            -State $State -ExpectedDate ([string]$State.date) `
            -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey) -or
        -not (Test-FeishuEventHmacRef $MessageRef) -or
        -not (Test-FeishuEventHmacRef $ChatRef) -or $Sequence -lt 0) {
        throw "invalid"
    }
    $timestamp = ConvertTo-FeishuEventTimestamp $RecalledAt
    $found = $false
    foreach ($message in @($State.messages)) {
        if ([string]$message.messageRef -cne $MessageRef) { continue }
        if ([string]$message.chatRef -cne $ChatRef) { throw "invalid" }
        $found = $true
    }
    if (-not $found) {
        return [pscustomobject]@{ changed = $false; state = $State }
    }

    $next = Copy-FeishuEventStateObject $State
    $messages = New-Object System.Collections.Generic.List[object]
    foreach ($message in @($next.messages)) {
        if ([string]$message.messageRef -cne $MessageRef) { [void]$messages.Add($message) }
    }
    $next.messages = @($messages.ToArray() | Sort-Object -Property messageRef)
    Remove-FeishuEventDependentCandidates -State $next -MessageRef $MessageRef
    $version = New-FeishuReadOnlyHmacReference `
        -Key $HmacKey -Kind "feishu_event_cross_date_recall_version" `
        -Value "$MessageRef`0$ChatRef`0$timestamp`0$Sequence"
    $tombstones = New-Object System.Collections.Generic.List[object]
    foreach ($tombstone in @($next.tombstones)) { [void]$tombstones.Add($tombstone) }
    [void]$tombstones.Add([pscustomobject][ordered]@{
        messageRef = $MessageRef
        chatRef = $ChatRef
        occurredAt = $timestamp
        observedVersion = $version
        withdrawn = $true
    })
    $next.tombstones = @($tombstones.ToArray() | Sort-Object -Property messageRef)
    Add-FeishuEventStateCount -State $next -Name "recallsApplied"
    Add-FeishuEventStateCount -State $next -Name "eventsCommitted"
    $next = Set-FeishuEventStateMac -State $next -HmacKey $HmacKey
    if (-not (Test-FeishuEventStateObject `
            -State $next -ExpectedDate ([string]$State.date) `
            -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey)) {
        throw "invalid"
    }
    return [pscustomobject]@{ changed = $true; state = $next }
}

function Advance-FeishuEventIgnoredRecord {
    param(
        [object]$State,
        [long]$Sequence,
        [string]$OccurredAt,
        [byte[]]$HmacKey
    )

    if (-not (Test-FeishuEventStateObject `
            -State $State -ExpectedDate ([string]$State.date) `
            -ExpectedConfigHash ([string]$State.configHash) -HmacKey $HmacKey) -or
        $Sequence -lt 0) {
        throw "invalid"
    }
    return Apply-FeishuEventStateControl `
        -State $State -Control "worker_failure" -OccurredAt $OccurredAt -HmacKey $HmacKey
}

function Invoke-FeishuEventReceiveRecord {
    param(
        [object]$Record,
        [object]$State,
        [object]$Config,
        [object]$Settings,
        [object]$ModelCredential,
        [byte[]]$HmacKey,
        [object]$AllowedChatIds,
        [AllowNull()][scriptblock]$ModelInvoker = $null
    )

    $payload = $null
    $next = $State
    $safeText = ""
    $contentMessage = $null
    $unit = $null
    $modelMessages = $null
    $modelResult = $null
    try {
        $payload = ConvertFrom-FeishuEventReceivePayload $Record.payload
        if (-not $payload.valid) { throw "invalid" }
        if ([string]$payload.chatType -cne "group" -or
            -not (Test-FeishuEventChatAllowed $payload.chatId $AllowedChatIds)) {
            $next = Advance-FeishuEventIgnoredRecord `
                -State $State -Sequence ([long]$Record.sequence) `
                -OccurredAt ([string]$Record.receivedAt) -HmacKey $HmacKey
            return [pscustomobject]@{ success = $true; skipped = $true; state = $next; candidates = 0; hidden = 0; unsupported = 0; modelFailed = $false }
        }
        $messageState = New-FeishuEventMessageState `
            -MessageId $payload.messageId -ChatId $payload.chatId -UpdatedAt $payload.createdAt `
            -RawContent $payload.content -HmacKey $HmacKey
        $disposition = Get-FeishuEventMessageLedgerDisposition -State $State -MessageState $messageState
        if ($disposition -ceq "conflict") { throw "invalid" }
        if ($disposition -ceq "tombstoned") {
            $next = Apply-FeishuEventStateRecall `
                -State $State -MessageRef ([string]$messageState.messageRef) `
                -ChatRef ([string]$messageState.chatRef) -Sequence ([long]$Record.sequence) `
                -OccurredAt ([string]$Record.receivedAt) -HmacKey $HmacKey
            return [pscustomobject]@{ success = $true; skipped = $false; state = $next; candidates = 0; hidden = 0; unsupported = 0; modelFailed = $false }
        }
        if ($disposition -ceq "duplicate") {
            $next = Upsert-FeishuEventStateMessage `
                -State $State -MessageState $messageState -Sequence ([long]$Record.sequence) `
                -OccurredAt ([string]$Record.receivedAt) -HmacKey $HmacKey
            return [pscustomobject]@{ success = $true; skipped = $false; state = $next; candidates = 0; hidden = 0; unsupported = 0; modelFailed = $false }
        }

        $contentMessage = [pscustomobject]@{
            msg_type = [string]$payload.messageType
            deleted = $false
            body = [pscustomobject]@{ content = [string]$payload.content }
        }
        $content = ConvertFrom-FeishuReadOnlyMessageContent $contentMessage
        $hidden = $false
        $unsupported = $false
        if (-not $content.supported -or $content.withdrawn) {
            $unsupported = $true
        } else {
            $hidden = Test-FeishuReadOnlyLocalHiddenContent ([string]$content.text)
            if (-not $hidden -and $null -ne $Config.filters) {
                foreach ($keyword in @($Config.filters.excludeKeywords)) {
                    if ($keyword -is [string] -and -not [string]::IsNullOrWhiteSpace([string]$keyword) -and
                        ([string]$content.text).IndexOf([string]$keyword, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $hidden = $true
                        break
                    }
                }
            }
            if (-not $hidden) {
                $safe = ConvertTo-FeishuReadOnlySafeText ([string]$content.text) "participant_1" @($Settings.sensitiveAliases)
                if (-not $safe.valid -or
                    (Test-DeepSeekCommunicationSensitiveResidual ([string]$safe.value) -SensitiveAliases @($Settings.sensitiveAliases) -AllowRoleAliases)) {
                    $hidden = $true
                } else {
                    $safeText = [string]$safe.value
                }
            }
        }

        $next = Upsert-FeishuEventStateMessage `
            -State $State -MessageState $messageState -Sequence ([long]$Record.sequence) `
            -OccurredAt ([string]$Record.receivedAt) -HmacKey $HmacKey
        $persistedCandidates = @()
        if (-not $hidden -and -not $unsupported) {
            $unit = [pscustomobject]@{
                role = "group_1"
                content = "participant_1 $safeText"
                messageRef = [string]$messageState.messageRef
                versionRef = [string]$messageState.observedVersion
                counterpartyRole = "group"
                groupAlias = "group_1"
                contextRef = [string]$messageState.chatRef
            }
            $modelMessages = @([pscustomobject][ordered]@{
                index = "m1"
                role = [string]$unit.role
                content = [string]$unit.content
            })
            $modelResult = Invoke-DeepSeekCommunicationExtraction `
                -Model ([string]$Settings.model) `
                -Messages $modelMessages `
                -ApiKey ([string]$ModelCredential.apiKey) `
                -MaxOutputTokens ([int]$Settings.limits.maxModelTokens) `
                -ModelInvoker $ModelInvoker `
                -TimeoutSeconds 60 `
                -SensitiveAliases @($Settings.sensitiveAliases)
            if ([string]$modelResult.result -cne "success") {
                return [pscustomobject]@{ success = $false; skipped = $false; state = $next; candidates = 0; hidden = 0; unsupported = 0; modelFailed = $true }
            }
            $candidateList = New-Object System.Collections.Generic.List[object]
            foreach ($candidate in @($modelResult.candidates)) {
                $routing = Get-FeishuReadOnlyCandidateRouting $candidate @($unit) $Config
                if ($routing.hidden) { continue }
                $persisted = ConvertTo-FeishuReadOnlyPersistedCandidate `
                    -Candidate $candidate -BatchUnits @($unit) -HmacKey $HmacKey `
                    -Date ([string]$State.date) -RelevanceUnclear ([bool]$routing.relevanceUnclear)
                if (-not (Test-FeishuReadOnlyPersistedCandidate `
                        -Candidate $persisted -SensitiveAliases @($Settings.sensitiveAliases))) { throw "invalid" }
                [void]$candidateList.Add($persisted)
            }
            $persistedCandidates = @($candidateList.ToArray())
        }

        if (@($persistedCandidates).Count -gt 0) {
            $next = Upsert-FeishuEventStateCandidates -State $next -Candidates $persistedCandidates -HmacKey $HmacKey
        }
        return [pscustomobject]@{
            success = $true
            skipped = $false
            state = $next
            candidates = @($persistedCandidates).Count
            hidden = $(if ($hidden) { 1 } else { 0 })
            unsupported = $(if ($unsupported) { 1 } else { 0 })
            modelFailed = $false
        }
    } catch {
        return [pscustomobject]@{ success = $false; skipped = $false; state = $next; candidates = 0; hidden = 0; unsupported = 0; modelFailed = $false }
    } finally {
        if ($null -ne $payload) {
            $payload.content = ""
            $payload.messageId = ""
            $payload.chatId = ""
            $payload.senderOpenId = ""
        }
        $safeText = ""
        $contentMessage = $null
        $unit = $null
        $modelMessages = $null
        $modelResult = $null
    }
}

function Invoke-FeishuEventRecallRecord {
    param(
        [object]$Record,
        [object]$State,
        [byte[]]$HmacKey,
        [object]$AllowedChatIds,
        [object[]]$PriorStates = @()
    )

    $payload = $null
    try {
        $payload = ConvertFrom-FeishuEventRecallPayload $Record.payload
        if (-not $payload.valid) { throw "invalid" }
        if (-not (Test-FeishuEventChatAllowed $payload.chatId $AllowedChatIds)) {
            $next = Advance-FeishuEventIgnoredRecord `
                -State $State -Sequence ([long]$Record.sequence) `
                -OccurredAt ([string]$Record.receivedAt) -HmacKey $HmacKey
            return [pscustomobject]@{ success = $true; skipped = $true; state = $next; priorStates = @() }
        }
        $messageRef = New-FeishuReadOnlyHmacReference $HmacKey "message" $payload.messageId
        $chatRef = New-FeishuReadOnlyHmacReference $HmacKey "chat" $payload.chatId
        $next = Apply-FeishuEventStateRecall `
            -State $State -MessageRef $messageRef -ChatRef $chatRef `
            -Sequence ([long]$Record.sequence) -OccurredAt ([string]$Record.receivedAt) -HmacKey $HmacKey
        $changedPrior = New-Object System.Collections.Generic.List[object]
        foreach ($prior in @($PriorStates)) {
            if ($null -eq $prior -or [string]$prior.date -ceq [string]$State.date) { continue }
            $changed = Apply-FeishuEventCrossDateRecall `
                -State $prior -MessageRef $messageRef -ChatRef $chatRef `
                -RecalledAt ([string]$Record.receivedAt) -Sequence ([long]$Record.sequence) `
                -HmacKey $HmacKey
            if ($changed.changed) { [void]$changedPrior.Add($changed.state) }
        }
        return [pscustomobject]@{
            success = $true
            skipped = $false
            state = $next
            priorStates = @($changedPrior.ToArray())
        }
    } catch {
        return [pscustomobject]@{ success = $false; skipped = $false; state = $State; priorStates = @() }
    } finally {
        if ($null -ne $payload) {
            $payload.messageId = ""
            $payload.chatId = ""
        }
    }
}
