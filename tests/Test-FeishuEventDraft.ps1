$ErrorActionPreference = "Stop"

$script:Passed = 0
$script:Failed = 0

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Assert-Equal($Expected, $Actual, [string]$Message) {
    if ([string]$Expected -cne [string]$Actual) {
        throw "$Message Expected=[$Expected] Actual=[$Actual]"
    }
}

function Assert-Contains([string]$Text, [string]$Expected, [string]$Message) {
    if ($Text.IndexOf($Expected, [StringComparison]::Ordinal) -lt 0) { throw $Message }
}

function Assert-NotContains([string]$Text, [string]$Unexpected, [string]$Message) {
    if ($Text.IndexOf($Unexpected, [StringComparison]::OrdinalIgnoreCase) -ge 0) { throw $Message }
}

function Invoke-Case([string]$Name, [scriptblock]$Body) {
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

function Write-Utf8([string]$Path, [string]$Content) {
    $parent = Split-Path -Parent $Path
    if (-not [IO.Directory]::Exists($parent)) { [void][IO.Directory]::CreateDirectory($parent) }
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false, $true)))
}

function New-TestMessage([byte[]]$Key, [string]$OccurredAt) {
    return [pscustomobject][ordered]@{
        messageRef = New-FeishuReadOnlyHmacReference -Key $Key -Kind "event_test_message" -Value "message-one"
        chatRef = New-FeishuReadOnlyHmacReference -Key $Key -Kind "event_test_chat" -Value "chat-one"
        observedVersion = New-FeishuReadOnlyHmacReference -Key $Key -Kind "event_test_version" -Value "version-one"
    }
}

function New-TestCandidate([byte[]]$Key, [string]$MessageRef) {
    return [pscustomobject][ordered]@{
        candidateId = New-FeishuReadOnlyHmacReference -Key $Key -Kind "event_test_candidate" -Value "candidate-one"
        safeSummary = "讨论解析器缓存失效问题并确认修复验证步骤"
        communicationType = "technical_discussion"
        outcome = "discussed"
        counterpartyRole = "group"
        completionClaim = $false
        needsHumanReview = $true
        reportDisposition = "communication"
        messageRefs = @($MessageRef)
    }
}

function New-TestCandidateState(
    [string]$Date,
    [string]$ConfigHash,
    [byte[]]$Key,
    [bool]$Gap
) {
    $time = [DateTimeOffset]::Parse("${Date}T02:00:00.0000000+00:00")
    $state = New-FeishuEventStateObject -Date $Date -ConfigHash $ConfigHash -HmacKey $Key -Now $time
    $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $time -HmacKey $Key
    $message = New-TestMessage -Key $Key -OccurredAt $time.AddSeconds(1).ToString("o")
    $state = Upsert-FeishuEventStateMessage -State $state -MessageState $message -Sequence 1 -OccurredAt $time.AddSeconds(1) -HmacKey $Key
    $candidate = New-TestCandidate -Key $Key -MessageRef ([string]$message.messageRef)
    $state = Upsert-FeishuEventStateCandidates -State $state -Candidates @($candidate) -HmacKey $Key
    if ($Gap) {
        $state = Apply-FeishuEventStateControl -State $state -Control "reconnect" -Sequence 1 -OccurredAt $time.AddSeconds(2) -HmacKey $Key
    }
    return [pscustomobject]@{ state = $state; message = $message; candidate = $candidate }
}

function New-TestRecallState(
    [string]$Date,
    [string]$ConfigHash,
    [byte[]]$Key,
    [string]$MessageRef,
    [string]$ChatRef
) {
    $time = [DateTimeOffset]::Parse("${Date}T02:00:00.0000000+00:00")
    $state = New-FeishuEventStateObject -Date $Date -ConfigHash $ConfigHash -HmacKey $Key -Now $time
    $state = Apply-FeishuEventStateControl -State $state -Control "ready" -OccurredAt $time -HmacKey $Key
    return Apply-FeishuEventStateRecall -State $state -MessageRef $MessageRef -ChatRef $ChatRef -Sequence 1 -OccurredAt $time.AddSeconds(1) -HmacKey $Key
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$generator = Join-Path $repositoryRoot "scripts\New-InternDailyDraft.ps1"
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("intern-skill-event-draft-" + [guid]::NewGuid().ToString("N"))
[void][IO.Directory]::CreateDirectory($testRoot)

try {
    $sessions = Join-Path $testRoot "sessions"
    $output = Join-Path $testRoot "output"
    [void][IO.Directory]::CreateDirectory($sessions)
    $bootstrapConfig = Join-Path $testRoot "config.json"
    $bootstrap = [ordered]@{
        timezone = "Asia/Shanghai"
        outputDirectory = $output
        gitRepositories = @()
        summary = [ordered]@{ enabled = $true; maxItems = 3 }
        codex = [ordered]@{ sessionsDirectory = $sessions; parseSessionContent = $true }
        feishu = [ordered]@{ enabled = $false }
        feishuCommunication = [ordered]@{ enabled = $false }
        github = [ordered]@{ enabled = $false }
    }
    Write-Utf8 $bootstrapConfig ($bootstrap | ConvertTo-Json -Depth 12)
    [void](. $generator -ConfigPath $bootstrapConfig -Date "2026-07-10")

    [byte[]]$script:TestKey = 1..32
    $script:TestConfig = [pscustomobject][ordered]@{ fixture = "event-draft" }
    $script:TestConfigHash = Get-FeishuReadOnlyCanonicalHash $script:TestConfig
    $script:Target = New-TestCandidateState -Date "2026-07-10" -ConfigHash $script:TestConfigHash -Key $script:TestKey -Gap $false
    $script:States = @{ "2026-07-10" = $script:Target.state }
    $script:PrivateStateMarker = "PRIVATE-STATE-PATH-MUST-NOT-APPEAR"

    $eventSettingsProvider = {
        param($ConfigValue, $RepositoryRootValue)
        [pscustomobject]@{
            status = "configured"
            coverageMode = "continuous_from_ready_no_backfill"
            editCoverage = "daily_poll_reconciliation"
        }
    }
    $mainSettingsProvider = {
        param($ConfigValue, $RepositoryRootValue)
        [pscustomobject]@{
            status = "configured"
            hmacCredentialReference = "fixture-hmac"
            stateDirectory = $script:PrivateStateMarker
            sensitiveAliases = @()
            timeZone = [TimeZoneInfo]::Utc
        }
    }
    $credentialProvider = {
        param($Reference)
        [byte[]]$copy = New-Object byte[] $script:TestKey.Length
        [Array]::Copy($script:TestKey, $copy, $copy.Length)
        [pscustomobject]@{ kind = "hmac_key"; key = $copy }
    }
    $stateReader = {
        param($StateDirectory, $DateValue, $ConfigHash, $HmacKey)
        if ($StateDirectory -cne $script:PrivateStateMarker -or $ConfigHash -cne $script:TestConfigHash -or
            $null -eq $HmacKey -or $HmacKey.Length -ne 32) {
            return [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }
        if (-not $script:States.ContainsKey($DateValue)) {
            return [pscustomobject]@{ valid = $false; status = "missing"; value = $null }
        }
        return [pscustomobject]@{ valid = $true; status = "loaded"; value = $script:States[$DateValue] }
    }

    Invoke-Case "连续或 partial/gap 状态均保留已验证安全候选" {
        foreach ($gap in @($false, $true)) {
            $script:Target = New-TestCandidateState -Date "2026-07-10" -ConfigHash $script:TestConfigHash -Key $script:TestKey -Gap $gap
            $script:States = @{ "2026-07-10" = $script:Target.state }
            $status = New-SourceStatus
            $events = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
                -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
                -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-10T12:00:00Z"))
            Assert-Equal 1 $events.Count "Safe event candidate was not retained."
            Assert-Equal "feishu_event_group" $events[0].source "Event source was not isolated from polled Feishu evidence."
            Assert-Contains ([string]$events[0].details) "解析器缓存失效" "Meaning-preserving safe summary was lost."
            $expectedStatus = if ($gap) { "partial" } else { "loaded" }
            Assert-Equal $expectedStatus $status.feishuEventReceiverStatus "Coverage status was not propagated."
            Assert-Equal 1 $status.feishuEventCandidatesAccepted "Accepted count is wrong."
        }
    }

    Invoke-Case "草稿侧再次验证 configHash 与 HMAC" {
        $tampered = $script:Target.state | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        $tampered.candidates[0].safeSummary = "讨论被篡改的缓存结论"
        $script:States = @{ "2026-07-10" = $tampered }
        $status = New-SourceStatus
        $events = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-10T12:00:00Z"))
        Assert-Equal 0 $events.Count "Tampered HMAC state produced a draft event."
        Assert-Equal "invalid_state" $status.feishuEventReceiverStatus "Tampered state did not fail closed."
    }

    Invoke-Case "后续状态缺失导致 partial 时成功候选仍进入草稿" {
        $script:Target = New-TestCandidateState -Date "2026-07-10" -ConfigHash $script:TestConfigHash -Key $script:TestKey -Gap $false
        $script:States = @{ "2026-07-10" = $script:Target.state }
        $status = New-SourceStatus
        $events = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-11T12:00:00Z"))
        Assert-Equal 1 $events.Count "A successful candidate was discarded solely because later recall coverage was partial."
        Assert-Equal "partial" $status.feishuEventReceiverStatus "Missing later state did not lower event status."
        Assert-Equal "partial" $status.feishuEventRecallReconciliation "Missing later state did not mark recall reconciliation partial."
    }

    Invoke-Case "后续日期撤回 tombstone 会过滤旧日候选" {
        $script:Target = New-TestCandidateState -Date "2026-07-10" -ConfigHash $script:TestConfigHash -Key $script:TestKey -Gap $false
        $later = New-TestRecallState -Date "2026-07-11" -ConfigHash $script:TestConfigHash -Key $script:TestKey `
            -MessageRef ([string]$script:Target.message.messageRef) -ChatRef ([string]$script:Target.message.chatRef)
        $script:States = @{ "2026-07-10" = $script:Target.state; "2026-07-11" = $later }
        $status = New-SourceStatus
        $events = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-11T12:00:00Z"))
        Assert-Equal 0 $events.Count "A candidate with a later authenticated tombstone remained in the draft."
        Assert-Equal 1 $status.feishuEventCandidatesWithdrawn "Cross-day withdrawn count is wrong."
        Assert-Equal "checked_through_current_state" $status.feishuEventRecallReconciliation "Bounded cross-day reconciliation state was not reported."
    }

    Invoke-Case "后续事件状态 HMAC 无效时旧候选失败关闭" {
        $script:Target = New-TestCandidateState -Date "2026-07-10" -ConfigHash $script:TestConfigHash -Key $script:TestKey -Gap $false
        $later = New-TestRecallState -Date "2026-07-11" -ConfigHash $script:TestConfigHash -Key $script:TestKey `
            -MessageRef ([string]$script:Target.message.messageRef) -ChatRef ([string]$script:Target.message.chatRef)
        $later.mac = ("0" * 64)
        $script:States = @{ "2026-07-10" = $script:Target.state; "2026-07-11" = $later }
        $status = New-SourceStatus
        $events = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-11T12:00:00Z"))
        Assert-Equal 0 $events.Count "An old candidate survived an invalid later event state."
        Assert-Equal "invalid_later_state" $status.feishuEventRecallReconciliation "Invalid later state was not explicit."
        Assert-Equal 1 $status.feishuEventCandidatesRejected "Invalid later state did not fail closed for candidates."
    }

    Invoke-Case "跨日撤回扫描超过固定上限时旧候选失败关闭" {
        $script:States = @{ "2026-07-10" = $script:Target.state }
        $status = New-SourceStatus
        $events = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-08-11T12:00:00Z"))
        Assert-Equal 0 $events.Count "An old candidate bypassed the bounded recall reconciliation limit."
        Assert-Equal "lookahead_limit_exceeded" $status.feishuEventRecallReconciliation "Bounded lookahead failure was not explicit."
        Assert-Equal "partial" $status.feishuEventReceiverStatus "Bounded lookahead did not lower status."
    }

    Invoke-Case "长连接来源不与轮询飞书来源自动合并" {
        $script:States = @{ "2026-07-10" = $script:Target.state }
        $status = New-SourceStatus
        $eventValues = @(Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-10T12:00:00Z"))
        $event = $eventValues[0]
        $poll = New-InternEvent -Date "2026-07-10" -Source "feishu" -Category "communication" -Actor "human" `
            -Title $event.title -Details $event.details -Confidence "low" -Include $true -NeedsHumanReview $true `
            -Relevance "medium" -ArtifactType "communication" -EventKey $event.eventKey `
            -ReportDisposition "communication" -EventFingerprint $event.eventFingerprint -SummaryOrigin "model"
        $deduped = @(Remove-DuplicateInternEvents @($event, $poll) (New-SourceStatus) $true)
        Assert-Equal 2 $deduped.Count "Long-connection and polling evidence were automatically merged."
    }

    Invoke-Case "SourceStatus 只输出固定覆盖边界且不泄露私有值" {
        $script:States = @{ "2026-07-10" = $script:Target.state }
        $status = New-SourceStatus
        [void](Get-FeishuEventEventsFromState -Config $script:TestConfig -Date "2026-07-10" -RepositoryRoot $repositoryRoot -SourceStatus $status `
            -EventSettingsProvider $eventSettingsProvider -MainSettingsProvider $mainSettingsProvider `
            -CredentialProvider $credentialProvider -StateReader $stateReader -Now ([DateTimeOffset]"2026-07-10T12:00:00Z"))
        $lines = New-Object System.Collections.Generic.List[string]
        Add-SourceStatusSection -Lines $lines -SourceStatus $status
        $text = $lines -join "`n"
        Assert-Contains $text "historyBeforeCoverageStart not_covered" "Historical boundary disclaimer is missing."
        Assert-Contains $text "realtimeEditCompleteness not_claimed" "Edit completeness disclaimer is missing."
        Assert-Contains $text "coverageStart" "Coverage start is missing."
        Assert-Contains $text "watermark" "Watermark is missing."
        Assert-NotContains $text $script:PrivateStateMarker "Private state path leaked into SourceStatus."
        Assert-NotContains $text ([string]$script:Target.candidate.candidateId) "Candidate HMAC reference leaked into SourceStatus."
        Assert-NotContains $text ([string]$script:Target.message.messageRef) "Message HMAC reference leaked into SourceStatus."
    }
} finally {
    if ($null -ne $script:TestKey) { [Array]::Clear($script:TestKey, 0, $script:TestKey.Length) }
    if ([IO.Directory]::Exists($testRoot)) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}

Write-Host "Passed: $($script:Passed)"
Write-Host "Failed: $($script:Failed)"
if ($script:Failed -gt 0) { exit 1 }
Write-Host "All Feishu event draft tests passed."
