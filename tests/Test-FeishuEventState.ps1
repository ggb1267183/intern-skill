$ErrorActionPreference = "Stop"
$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Value, [string]$Message)
    if (-not $Value) { throw $Message }
}

function Assert-False {
    param([bool]$Value, [string]$Message)
    if ($Value) { throw $Message }
}

function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)
    if (-not [object]::Equals($Expected, $Actual)) {
        throw "$Message Expected=[$Expected] Actual=[$Actual]"
    }
}

function Assert-Throws {
    param([scriptblock]$Body, [string]$Message)
    $threw = $false
    try { & $Body } catch { $threw = $true }
    if (-not $threw) { throw $Message }
}

function Invoke-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:Passed++
        Write-Host "[PASS] $Name"
    } catch {
        $script:Failed++
        Write-Host "[FAIL] $Name"
        Write-Host "       $($_.Exception.Message)"
    }
}

function New-TestReference {
    param([byte[]]$Key, [string]$Kind, [string]$Value)
    return New-FeishuReadOnlyHmacReference -Key $Key -Kind $Kind -Value $Value
}

function New-TestMessageState {
    param([byte[]]$Key, [string]$Message, [string]$Chat, [string]$Version)
    return [pscustomobject][ordered]@{
        messageRef = New-TestReference $Key "message" $Message
        chatRef = New-TestReference $Key "chat" $Chat
        observedVersion = New-TestReference $Key "version" $Version
    }
}

function New-TestCandidate {
    param([byte[]]$Key, [string]$Name, [string[]]$MessageRefs, [string]$Summary = "Located a parser boundary issue and decided to add a regression test")
    return [pscustomobject][ordered]@{
        candidateId = New-TestReference $Key "candidate" $Name
        safeSummary = $Summary
        communicationType = "technical_discussion"
        outcome = "discussed"
        counterpartyRole = "group"
        completionClaim = $false
        needsHumanReview = $true
        reportDisposition = "communication"
        messageRefs = @($MessageRefs)
    }
}

function Reset-TestDirectoryAcl {
    param([string]$Path)
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $security = [IO.Directory]::GetAccessControl($Path)
        $security.SetAccessRuleProtection($false, $true)
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $identity,
            [Security.AccessControl.FileSystemRights]::FullControl,
            ([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),
            [Security.AccessControl.PropagationFlags]::None,
            [Security.AccessControl.AccessControlType]::Allow
        )
        $security.AddAccessRule($rule)
        [IO.Directory]::SetAccessControl($Path, $security)
    } catch {
    }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
foreach ($name in @(
    "FeishuCommunication.Common.ps1",
    "DeepSeekCommunicationExtraction.Common.ps1",
    "FeishuReadOnly.Common.ps1",
    "FeishuEventState.Common.ps1"
)) {
    . (Join-Path (Join-Path $repositoryRoot "scripts") $name)
}

[byte[]]$hmacKey = 1..32
$configHash = "a" * 64
$date = "2026-07-14"
$t0 = [DateTimeOffset]::Parse("2026-07-14T01:00:00Z")
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("intern-skill-event-state-tests-" + [guid]::NewGuid().ToString("N"))

try {
    Invoke-Case "new state is HMAC-authenticated and cannot claim coverage" {
        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        Assert-True (Test-FeishuEventStateObject -State $state -ExpectedDate $date -ExpectedConfigHash $configHash -HmacKey $hmacKey) "New event state failed strict validation."
        Assert-True (Test-FeishuEventState -State $state -ExpectedDate $date -ExpectedConfigHash $configHash -HmacKey $hmacKey) "Public strict Test wrapper rejected a valid state."
        Assert-Equal 1 ([int]$state.schemaVersion) "Schema version changed."
        Assert-Equal "official_feishu_sdk_long_connection_v1" ([string]$state.sdkContract) "SDK contract changed."
        Assert-Equal "im.message.recalled_v1+im.message.receive_v1" ([string]$state.eventContract) "Event contract changed."
        Assert-Equal "establishing" ([string]$state.coverageStatus) "A new state claimed coverage before ready."
        Assert-Equal "" ([string]$state.coverageStart) "A new state set coverageStart before ready."
        Assert-Equal "" ([string]$state.watermark) "A new state advanced its watermark without an event."
        Assert-True ([string]$state.epochId -cmatch '^h1:[0-9a-f]{64}$') "Epoch ID is not an HMAC reference."
        Assert-Throws {
            $message = New-TestMessageState $hmacKey "raw-message-before-ready" "raw-chat" "v1"
            [void](Upsert-FeishuEventStateMessage -State $state -MessageState $message -Sequence 1 -OccurredAt $t0 -HmacKey $hmacKey)
        } "An event was accepted before the SDK ready signal."
    }

    Invoke-Case "ready plus one safely accounted event establishes continuous coverage" {
        $initial = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $ready = Apply-FeishuEventStateControl -State $initial -Control "ready" -Sequence -1 -OccurredAt $t0 -HmacKey $hmacKey
        Assert-Equal "establishing" ([string]$ready.coverageStatus) "Ready alone established continuous coverage."
        Assert-Equal "" ([string]$ready.watermark) "Ready advanced the data watermark."
        Assert-Equal "establishing" ([string]$initial.coverageStatus) "Control mutation modified its input object."

        $message = New-TestMessageState $hmacKey "om_raw_fixture_one" "oc_raw_fixture_group" "version-one"
        $committed = Upsert-FeishuEventStateMessage -State $ready -MessageState $message -Sequence 40 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey
        Assert-Equal "continuous" ([string]$committed.coverageStatus) "First safely accounted event did not establish coverage."
        Assert-Equal 1 @($committed.messages).Count "Message ledger count mismatch."
        Assert-Equal 1 ([int]$committed.counts.eventsCommitted) "Committed event count mismatch."
        Assert-Equal 40 ([int]$committed.lastSequence) "Last sequence did not advance."
        Assert-Equal (ConvertTo-FeishuEventTimestamp $t0.AddSeconds(1)) ([string]$committed.watermark) "Watermark did not advance after accounting."

        $duplicate = Upsert-FeishuEventStateMessage -State $committed -MessageState $message -Sequence 41 -OccurredAt $t0.AddSeconds(2) -HmacKey $hmacKey
        Assert-Equal 1 @($duplicate.messages).Count "Duplicate messageRef produced a second ledger entry."
        Assert-Equal 1 ([int]$duplicate.counts.messageDuplicates) "Duplicate message was not counted."
        Assert-Equal 2 ([int]$duplicate.counts.eventsCommitted) "A safely accounted duplicate event was not committed."
        Assert-True (Test-FeishuEventStateObject -State $duplicate -ExpectedDate $date -ExpectedConfigHash $configHash -HmacKey $hmacKey) "Duplicate state failed validation."
    }

    Invoke-Case "message edit removes all candidates that depend on the old message" {
        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0 -HmacKey $hmacKey
        $messageV1 = New-TestMessageState $hmacKey "message-edit" "chat-edit" "version-one"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $messageV1 -Sequence 1 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey
        $candidate = New-TestCandidate $hmacKey "candidate-edit" @([string]$messageV1.messageRef)
        $state = Upsert-FeishuEventStateCandidates -State $state -Candidates @($candidate) -HmacKey $hmacKey
        Assert-Equal 1 @($state.candidates).Count "Safe candidate was not persisted."

        $messageV2 = New-TestMessageState $hmacKey "message-edit" "chat-edit" "version-two"
        $edited = Upsert-FeishuEventStateMessage -State $state -MessageState $messageV2 -Sequence 2 -OccurredAt $t0.AddSeconds(2) -HmacKey $hmacKey
        Assert-Equal 1 @($edited.messages).Count "Edit produced duplicate message state."
        Assert-Equal ([string]$messageV2.observedVersion) ([string]$edited.messages[0].observedVersion) "Observed version did not change."
        Assert-Equal 0 @($edited.candidates).Count "Candidate depending on an edited message survived."
        Assert-Equal 1 ([int]$edited.counts.messageEdits) "Edit count mismatch."
        Assert-Equal 1 ([int]$edited.counts.candidatesRemoved) "Dependent candidate removal count mismatch."
    }

    Invoke-Case "recall writes one tombstone and removes message-dependent candidates" {
        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0 -HmacKey $hmacKey
        $message = New-TestMessageState $hmacKey "message-recall" "chat-recall" "version-one"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $message -Sequence 5 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey
        $candidate = New-TestCandidate $hmacKey "candidate-recall" @([string]$message.messageRef)
        $state = Upsert-FeishuEventStateCandidates -State $state -Candidates @($candidate) -HmacKey $hmacKey

        $recalled = Apply-FeishuEventStateRecall -State $state -MessageRef ([string]$message.messageRef) -ChatRef ([string]$message.chatRef) -Sequence 6 -OccurredAt $t0.AddSeconds(2) -HmacKey $hmacKey
        Assert-Equal 0 @($recalled.messages).Count "Recalled message remains active."
        Assert-Equal 1 @($recalled.tombstones).Count "Recall did not write exactly one tombstone."
        Assert-True ([bool]$recalled.tombstones[0].withdrawn) "Recall record is not a withdrawn tombstone."
        Assert-True ([string]$recalled.tombstones[0].observedVersion -cmatch '^h1:[0-9a-f]{64}$') "Recall version is not an HMAC reference."
        Assert-Equal 0 @($recalled.candidates).Count "Candidate depending on recalled message survived."

        $again = Apply-FeishuEventStateRecall -State $recalled -MessageRef ([string]$message.messageRef) -ChatRef ([string]$message.chatRef) -Sequence 7 -OccurredAt $t0.AddSeconds(3) -HmacKey $hmacKey
        Assert-Equal 1 @($again.tombstones).Count "Duplicate recall produced a second tombstone."
        Assert-Equal 1 ([int]$again.counts.recallDuplicates) "Duplicate recall count mismatch."
        Assert-Throws {
            [void](Upsert-FeishuEventStateMessage -State $again -MessageState $message -Sequence 8 -OccurredAt $t0.AddSeconds(4) -HmacKey $hmacKey)
        } "A tombstoned message was resurrected."
    }

    Invoke-Case "all failure controls latch gap and a new epoch cannot erase it" {
        foreach ($reason in @("reconnect", "restart", "queue_overflow", "sequence_gap", "worker_failure", "state_write_failure")) {
            $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
            $gapped = Apply-FeishuEventStateControl -State $state -Control $reason -OccurredAt $t0 -HmacKey $hmacKey
            Assert-Equal "gap" ([string]$gapped.coverageStatus) "Control $reason did not latch gap."
            Assert-Equal $reason ([string]$gapped.gapReason) "Control $reason recorded the wrong fixed reason."
            Assert-True ([bool]$gapped.hadGap) "Control $reason did not set hadGap."
        }

        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0 -HmacKey $hmacKey
        $message = New-TestMessageState $hmacKey "message-before-gap" "chat-gap" "v1"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $message -Sequence 10 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey
        $oldEpoch = [string]$state.epochId
        $oldWatermark = [string]$state.watermark
        $state = Apply-FeishuEventStateControl -State $state -Control "reconnect" -Sequence 10 -OccurredAt $t0.AddSeconds(2) -HmacKey $hmacKey
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0.AddSeconds(3) -HmacKey $hmacKey
        Assert-False ([string]$state.epochId -ceq $oldEpoch) "Ready after reconnect reused the old epoch."
        Assert-Equal "gap" ([string]$state.coverageStatus) "New epoch erased the historical gap."
        Assert-True ([bool]$state.hadGap) "New epoch erased hadGap."
        Assert-Equal $oldWatermark ([string]$state.watermark) "Ready moved or reset the data watermark."
        Assert-Equal ([int]-1) ([int]$state.lastSequence) "New epoch did not reset its sequence baseline."
        $nextMessage = New-TestMessageState $hmacKey "message-after-gap" "chat-gap" "v1"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $nextMessage -Sequence 100 -OccurredAt $t0.AddSeconds(4) -HmacKey $hmacKey
        Assert-Equal "gap" ([string]$state.coverageStatus) "A later event cleared the latched gap."
    }

    Invoke-Case "sequence discontinuity is detected while the safe event still advances the ledger" {
        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0 -HmacKey $hmacKey
        $first = New-TestMessageState $hmacKey "message-sequence-one" "chat-sequence" "v1"
        $second = New-TestMessageState $hmacKey "message-sequence-two" "chat-sequence" "v1"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $first -Sequence 20 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $second -Sequence 22 -OccurredAt $t0.AddSeconds(2) -HmacKey $hmacKey
        Assert-Equal "gap" ([string]$state.coverageStatus) "Sequence discontinuity did not latch gap."
        Assert-Equal "sequence_gap" ([string]$state.gapReason) "Sequence discontinuity recorded the wrong reason."
        Assert-Equal 22 ([int]$state.lastSequence) "Safely accounted post-gap event did not advance lastSequence."
        Assert-Equal (ConvertTo-FeishuEventTimestamp $t0.AddSeconds(2)) ([string]$state.watermark) "Safely accounted post-gap event did not advance watermark."
    }

    Invoke-Case "tampering and sensitive residual attempts are rejected" {
        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0 -HmacKey $hmacKey
        $message = New-TestMessageState $hmacKey "message-sensitive-test" "chat-sensitive-test" "v1"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $message -Sequence 1 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey

        $tampered = ($state | ConvertTo-Json -Depth 32 -Compress) | ConvertFrom-Json
        $tampered.counts.eventsCommitted = 999
        Assert-False (Test-FeishuEventStateObject -State $tampered -ExpectedDate $date -ExpectedConfigHash $configHash -HmacKey $hmacKey) "MAC tampering was accepted."

        $badReference = [pscustomobject][ordered]@{
            messageRef = "om_raw_identifier_must_not_persist"
            chatRef = [string]$message.chatRef
            observedVersion = [string]$message.observedVersion
        }
        Assert-Throws {
            [void](Upsert-FeishuEventStateMessage -State $state -MessageState $badReference -Sequence 2 -OccurredAt $t0.AddSeconds(2) -HmacKey $hmacKey)
        } "Raw message ID was accepted."

        $badCandidate = New-TestCandidate $hmacKey "candidate-sensitive" @([string]$message.messageRef) "Read C:\private\secret.txt and call 13800138000"
        Assert-Throws {
            [void](Upsert-FeishuEventStateCandidates -State $state -Candidates @($badCandidate) -HmacKey $hmacKey)
        } "Candidate with a path and phone number was accepted."
    }

    Invoke-Case "atomic persistence uses only the fixed daily path and rejects on-disk tampering" {
        [void][IO.Directory]::CreateDirectory($testRoot)
        Assert-True (Set-FeishuReadOnlyPrivateDirectoryAcl $testRoot $false) "Could not secure the isolated test directory."
        Assert-True (Test-FeishuReadOnlyPrivateDirectoryOwner $testRoot) "Isolated test directory ACL is not private."

        $state = New-FeishuEventStateObject -Date $date -ConfigHash $configHash -HmacKey $hmacKey -Now $t0
        $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $t0 -HmacKey $hmacKey
        $rawMessage = "om_fixture_private_marker"
        $rawChat = "oc_fixture_private_marker"
        $message = New-TestMessageState $hmacKey $rawMessage $rawChat "version-private-marker"
        $state = Upsert-FeishuEventStateMessage -State $state -MessageState $message -Sequence 1 -OccurredAt $t0.AddSeconds(1) -HmacKey $hmacKey
        $candidate = New-TestCandidate $hmacKey "candidate-atomic" @([string]$message.messageRef)
        $state = Upsert-FeishuEventStateCandidates -State $state -Candidates @($candidate) -HmacKey $hmacKey

        $unrelatedPath = Join-Path $testRoot "feishu-event-2026-07-15.state.json"
        [IO.File]::WriteAllText($unrelatedPath, "unrelated-real-state-marker", (New-Object Text.UTF8Encoding($false, $true)))
        $write = Write-FeishuEventStateAtomic -StateDirectory $testRoot -Date $date -ConfigHash $configHash -State $state -HmacKey $hmacKey
        Assert-True ([bool]$write.valid) "Atomic event-state write failed."
        Assert-Equal "written" ([string]$write.status) "Atomic writer returned the wrong status."
        $fixedPath = Join-Path $testRoot "feishu-event-2026-07-14.state.json"
        Assert-True ([IO.File]::Exists($fixedPath)) "Fixed daily event-state filename was not used."
        Assert-True ([IO.File]::Exists($unrelatedPath)) "Writer deleted an unrelated real state file."
        Assert-Equal "unrelated-real-state-marker" ([IO.File]::ReadAllText($unrelatedPath)) "Writer modified an unrelated real state file."

        $read = Read-FeishuEventState -StateDirectory $testRoot -Date $date -ConfigHash $configHash -HmacKey $hmacKey
        Assert-True ([bool]$read.valid) "Persisted event state could not be read."
        Assert-Equal "loaded" ([string]$read.status) "Reader returned the wrong success status."
        $persisted = [IO.File]::ReadAllText($fixedPath, (New-Object Text.UTF8Encoding($false, $true)))
        foreach ($marker in @($rawMessage, $rawChat, "version-private-marker", "C:\private\secret.txt", "13800138000")) {
            Assert-False ($persisted.Contains($marker)) "Persisted state leaked a raw marker."
        }

        $tampered = $persisted | ConvertFrom-Json
        $tampered.counts.eventsCommitted = 77
        [IO.File]::WriteAllText($fixedPath, ($tampered | ConvertTo-Json -Depth 32 -Compress), (New-Object Text.UTF8Encoding($false, $true)))
        $rejected = Read-FeishuEventState -StateDirectory $testRoot -Date $date -ConfigHash $configHash -HmacKey $hmacKey
        Assert-False ([bool]$rejected.valid) "Reader accepted a tampered state file."
        Assert-Equal "invalid" ([string]$rejected.status) "Tampered state did not return the fixed invalid status."

        $restored = Write-FeishuEventStateAtomic -StateDirectory $testRoot -Date $date -ConfigHash $configHash -State $state -HmacKey $hmacKey
        Assert-True ([bool]$restored.valid) "Atomic writer could not replace a tampered target with a valid state."
        Assert-True ([IO.File]::Exists($unrelatedPath)) "Recovery write deleted an unrelated real state file."
        Assert-Equal 0 @([IO.Directory]::EnumerateFiles($testRoot, ".feishu-event-*.tmp", [IO.SearchOption]::TopDirectoryOnly)).Count "Atomic writer left a temporary file."
    }
} finally {
    if ([IO.Directory]::Exists($testRoot)) {
        Reset-TestDirectoryAcl $testRoot
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
    [Array]::Clear($hmacKey, 0, $hmacKey.Length)
}

Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) { exit 1 }
