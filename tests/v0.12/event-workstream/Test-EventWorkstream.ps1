$ErrorActionPreference = "Stop"

$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-False {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)

    if ($Expected -is [array] -or $Actual -is [array]) {
        $expectedJson = $Expected | ConvertTo-Json -Depth 20 -Compress
        $actualJson = $Actual | ConvertTo-Json -Depth 20 -Compress
        if (-not [string]::Equals($expectedJson, $actualJson, [StringComparison]::Ordinal)) {
            throw $Message
        }
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) {
        throw $Message
    }
}

function Assert-Contains {
    param([string]$Text, [string]$Expected, [string]$Message)
    if ($Text.IndexOf($Expected, [StringComparison]::Ordinal) -lt 0) {
        throw $Message
    }
}

function Assert-NotContains {
    param([string]$Text, [string]$Unexpected, [string]$Message)
    if ($Text.IndexOf($Unexpected, [StringComparison]::Ordinal) -ge 0) {
        throw $Message
    }
}

function Assert-Throws {
    param([scriptblock]$Body, [string]$Message)

    $threw = $false
    try {
        & $Body
    } catch {
        $threw = $true
    }
    if (-not $threw) {
        throw $Message
    }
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

function Get-TextCount {
    param([string]$Text, [string]$Value)
    return [regex]::Matches($Text, [regex]::Escape($Value)).Count
}

function Get-MarkdownTopSection {
    param([string]$Markdown, [string]$Heading)

    $pattern = "(?ms)^# " + [regex]::Escape($Heading) + "\r?\n(?<body>.*?)(?=^# |\z)"
    $match = [regex]::Match($Markdown, $pattern)
    if (-not $match.Success) {
        return ""
    }
    return $match.Groups["body"].Value
}

function New-TestOccurrence {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [string]$SourceType = "git",
        [string]$SourceInstanceKey = "fixture-source",
        [string]$EventKey = "",
        [string]$Title = "",
        [string]$Details = "",
        [string]$StableProjectKey = "",
        [string]$Actor = "human",
        [string]$Category = "general",
        [string]$ArtifactType = "document",
        [string]$Confidence = "high",
        [string]$Relevance = "high",
        [string]$ReportDisposition = "standard",
        [string]$EvidenceOrigin = "source",
        [string]$ValidityState = "current",
        [string]$Visibility = "eligible",
        [bool]$ContentSafetySanitized = $true,
        [string[]]$ResolvesEventIds = @()
    )

    if ([string]::IsNullOrWhiteSpace($EventKey)) {
        $EventKey = "fixture|event|$Name"
    }
    if ([string]::IsNullOrWhiteSpace($Title)) {
        $Title = "Synthetic event $Name"
    }
    if ([string]::IsNullOrWhiteSpace($Details)) {
        $Details = "Synthetic detail $Name"
    }
    return [pscustomobject]@{
        sourceType = $SourceType
        sourceInstanceKey = $SourceInstanceKey
        sourceRecordKey = "fixture-record-$Name"
        occurrenceKey = "fixture-occurrence-$Name"
        eventKey = $EventKey
        contentSafetySanitized = $ContentSafetySanitized
        title = $Title
        details = $Details
        category = $Category
        artifactType = $ArtifactType
        actor = $Actor
        confidence = $Confidence
        relevance = $Relevance
        reportDisposition = $ReportDisposition
        evidenceOrigin = $EvidenceOrigin
        validityState = $ValidityState
        visibility = $Visibility
        stableProjectKey = $StableProjectKey
        resolvesEventIds = @($ResolvesEventIds)
        occurredAt = "2026-07-30T09:00:00+08:00"
        inputVersion = "v0.12"
        manualWorkflow = "not_applicable"
    }
}

function New-TestWorkstreamDefinition {
    param(
        [Parameter(Mandatory = $true)]
        [string]$WorkstreamId,

        [Parameter(Mandatory = $true)]
        [string]$Title,

        [string[]]$StableProjectKeys = @(),
        [string]$State = "evidence_only",
        [string[]]$CompletionBasisEventIds = @(),
        [string[]]$ResolutionBasisEventIds = @()
    )

    return [pscustomobject]@{
        workstreamId = $WorkstreamId
        title = $Title
        state = $State
        stableProjectKeys = @($StableProjectKeys)
        completionBasisEventIds = @($CompletionBasisEventIds)
        resolutionBasisEventIds = @($ResolutionBasisEventIds)
        createdAt = "2026-07-30T00:00:00Z"
        updatedAt = "2026-07-30T00:00:00Z"
        legacyManualLabel = $null
    }
}

function New-TestAttribution {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Event,

        [Parameter(Mandatory = $true)]
        [string]$OutcomeClass,

        [Parameter(Mandatory = $true)]
        [string]$PrimarySection,

        [string]$WorkstreamId = "",
        [string]$ActorKind = "unknown",
        [string]$Role = "unknown",
        [bool]$NeedsHumanReview = $false,
        [string[]]$SecondaryTags = @()
    )

    $arguments = @{
        Event = $Event
        OutcomeClass = $OutcomeClass
        PrimarySection = $PrimarySection
        AttributedAt = "2026-07-30T12:00:00Z"
        ActorKind = $ActorKind
        Role = $Role
        NeedsHumanReview = $NeedsHumanReview
        SecondaryTags = @($SecondaryTags)
    }
    if ([string]::IsNullOrWhiteSpace($WorkstreamId)) {
        $arguments.State = "unassigned"
    } else {
        $arguments.State = "assigned"
        $arguments.WorkstreamId = $WorkstreamId
    }
    return New-InternAttributionRecord @arguments
}

function New-TestSourceStatus {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceType,

        [Parameter(Mandatory = $true)]
        [string]$Name,

        [string]$Status = "disabled"
    )

    $configured = $true
    $enabled = $false
    $completeness = "not_attempted"
    if ($Status -eq "ok") {
        $enabled = $true
        $completeness = "complete"
    }
    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        sourceStatusId = Get-InternV012StableId "sts" @($SourceType, $Name)
        sourceType = $SourceType
        sourceInstanceId = Get-InternV012StableId "src" @($SourceType, $Name)
        configured = $configured
        enabled = $enabled
        status = $Status
        completeness = $completeness
        recordsObserved = 0
        recordsAccepted = 0
        recordsRejected = 0
        recordsWithdrawn = 0
        openFailures = 0
        readFailures = 0
        decodeFailures = 0
        parseFailures = 0
        commandFailures = 0
        enumerationFailures = 0
        verificationFailures = 0
        safeFailureCodes = @()
        cutoffMetadataId = $null
        observedAt = "2026-07-30T12:00:00.0000000Z"
    }
}

$repositoryRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$eventModulePath = Join-Path $repositoryRoot "scripts\InternDailyDraft\EventWorkstream.ps1"
$renderingModulePath = Join-Path $repositoryRoot "scripts\InternDailyDraft\Rendering.ps1"
$fixturePath = Join-Path $PSScriptRoot "fixtures\ledger-occurrences.json"
$strictUtf8 = New-Object Text.UTF8Encoding($false, $true)
$fixture = [IO.File]::ReadAllText($fixturePath, $strictUtf8) | ConvertFrom-Json

. $eventModulePath
. $renderingModulePath

Invoke-Case "exact duplicates retain canonical and duplicate events" {
    $occurrences = @($fixture.occurrences | Where-Object { $_.fixtureName -like "exact-*" })
    $events = @(ConvertTo-InternEventLedger $occurrences $fixture.date)
    Assert-Equal 2 $events.Count "An exact duplicate occurrence was discarded."

    $canonical = @($events | Where-Object { $_.dedupState -ceq "canonical" })
    $duplicates = @($events | Where-Object { $_.dedupState -ceq "duplicate" })
    Assert-Equal 1 $canonical.Count "Canonical event was not identified exactly once."
    Assert-Equal 1 $duplicates.Count "Duplicate event was not retained exactly once."
    Assert-Equal $canonical[0].eventId $duplicates[0].lineage.duplicateOfEventId "Duplicate does not point to canonical."
    Assert-True (@($canonical[0].lineage.duplicateEventIds) -ccontains $duplicates[0].eventId) "Canonical does not retain duplicate lineage."
    Assert-False ([string]::Equals($canonical[0].sourceOccurrenceId, $duplicates[0].sourceOccurrenceId, [StringComparison]::Ordinal)) "Source occurrences were collapsed."
    Assert-True ($canonical[0].eventId -cmatch '^evt:[0-9a-f]{64}$') "eventId is not a stable opaque identifier."
    Assert-True ($canonical[0].sourceOccurrenceId -cmatch '^occ:[0-9a-f]{64}$') "sourceOccurrenceId is not a stable opaque identifier."
    Assert-NotContains $canonical[0].sourceOccurrenceId "fixture-record" "sourceOccurrenceId exposed source identity."
}

Invoke-Case "dedup collisions retain every event and require human review" {
    $occurrences = @($fixture.occurrences | Where-Object { $_.fixtureName -like "collision-*" })
    $events = @(ConvertTo-InternEventLedger $occurrences $fixture.date)
    Assert-Equal 2 $events.Count "A collision member was discarded."
    Assert-True (@($events | Where-Object { $_.dedupState -cne "collision" }).Count -eq 0) "Collision state is incomplete."
    Assert-True (@($events | Where-Object { $_.visibility -cne "review_only" }).Count -eq 0) "Collision skipped human review."
    Assert-Equal 1 @($events | ForEach-Object { $_.lineage.collisionGroupId } | Sort-Object -Unique).Count "Collision group lineage is inconsistent."
}

Invoke-Case "deleting a workstream view never deletes an event" {
    $events = @(ConvertTo-InternEventLedger @(
        (New-TestOccurrence -Name "delete-view" -StableProjectKey "project-delete")
    ) "2026-07-30")
    $definition = New-TestWorkstreamDefinition "wst:delete" "Delete-safe view" @("project-delete")
    $views = New-InternWorkstreamViews $events @($definition)
    Assert-Equal 1 $views.workstreams.Count "Workstream was not created."
    Assert-True (@($views.workstreams[0].eventIds) -ccontains $events[0].eventId) "Workstream did not reference the event."

    $remainingViews = @(Remove-InternWorkstreamView $views.workstreams "wst:delete")
    Assert-Equal 0 $remainingViews.Count "Workstream view was not removed."
    Assert-Equal 1 $events.Count "Event ledger changed when a workstream was removed."
    Assert-Equal "Synthetic event delete-view" $events[0].title "Event content changed with view deletion."
}

Invoke-Case "similar titles with different project keys do not auto-associate" {
    $leftOccurrence = New-TestOccurrence `
        -Name "similar-left" `
        -EventKey "fixture|similar|left" `
        -Title "实现统一事件渲染" `
        -StableProjectKey "project-left"
    $rightOccurrence = New-TestOccurrence `
        -Name "similar-right" `
        -EventKey "fixture|similar|right" `
        -Title "实现统一事件渲染" `
        -StableProjectKey "project-right"
    $events = @(ConvertTo-InternEventLedger @($leftOccurrence, $rightOccurrence) "2026-07-30")
    $definitions = @(
        (New-TestWorkstreamDefinition "wst:left" "Left" @("project-left")),
        (New-TestWorkstreamDefinition "wst:right" "Right" @("project-right"))
    )
    $views = New-InternWorkstreamViews $events $definitions
    $leftEvent = @($events | Where-Object { $_.stableProjectKeyId -ceq (Get-InternV012StableId "prj" @("project-left")) })[0]
    $rightEvent = @($events | Where-Object { $_.stableProjectKeyId -ceq (Get-InternV012StableId "prj" @("project-right")) })[0]
    $leftView = @($views.workstreams | Where-Object { $_.workstreamId -ceq "wst:left" })[0]
    $rightView = @($views.workstreams | Where-Object { $_.workstreamId -ceq "wst:right" })[0]

    Assert-Equal @($leftEvent.eventId) @($leftView.eventIds) "Title similarity caused a cross-project link."
    Assert-Equal @($rightEvent.eventId) @($rightView.eventIds) "Title similarity caused a cross-project link."
}

Invoke-Case "cross-source links require a stable basis or human confirmation" {
    $git = New-TestOccurrence `
        -Name "cross-git" `
        -SourceType "git" `
        -SourceInstanceKey "fixture-git" `
        -StableProjectKey "project-shared" `
        -Title "推进共享工作流"
    $codex = New-TestOccurrence `
        -Name "cross-codex" `
        -SourceType "codex" `
        -SourceInstanceKey "fixture-codex" `
        -StableProjectKey "project-shared" `
        -Title "推进共享工作流"
    $unbased = New-TestOccurrence `
        -Name "cross-unbased" `
        -SourceType "manual_notes" `
        -SourceInstanceKey "fixture-manual" `
        -Title "推进共享工作流"
    $events = @(ConvertTo-InternEventLedger @($git, $codex, $unbased) "2026-07-30")
    $definition = New-TestWorkstreamDefinition "wst:shared" "Shared" @("project-shared")
    $views = New-InternWorkstreamViews $events @($definition)
    $unbasedEvent = @($events | Where-Object { $_.sourceType -ceq "manual_notes" })[0]

    Assert-Equal 2 @($views.workstreams[0].eventIds).Count "Stable cross-source project basis did not link both events."
    Assert-True (@($views.unassignedEventIds) -ccontains $unbasedEvent.eventId) "Unbased title similarity was auto-linked."

    $confirmed = New-InternWorkstreamViews `
        $events `
        @($definition) `
        @() `
        @([pscustomobject]@{ eventId = $unbasedEvent.eventId; workstreamId = "wst:shared" })
    Assert-Equal 3 @($confirmed.workstreams[0].eventIds).Count "Human confirmation did not establish the link."

    $ambiguousDefinitions = @(
        (New-TestWorkstreamDefinition "wst:ambiguous-a" "A" @("project-shared")),
        (New-TestWorkstreamDefinition "wst:ambiguous-b" "B" @("project-shared"))
    )
    $ambiguous = New-InternWorkstreamViews $events $ambiguousDefinitions
    Assert-Equal 2 @($ambiguous.humanReviewEventIds).Count "Ambiguous stable mappings did not route to review."
}

Invoke-Case "each current event has exactly one attribution" {
    $events = @(ConvertTo-InternEventLedger @(
        (New-TestOccurrence -Name "attribution-a"),
        (New-TestOccurrence -Name "attribution-b")
    ) "2026-07-30")
    $attributions = @(
        (New-TestAttribution $events[0] "progress" "progress" -ActorKind "human" -Role "owner"),
        (New-TestAttribution $events[1] "evidence_only" "evidence_only" -ActorKind "agent" -Role "contributor")
    )

    $audit = New-InternAuditModel $events @() $attributions
    Assert-Equal 2 @($audit.attributions).Count "Valid unique attributions were lost."
    Assert-Throws {
        [void](New-InternAuditModel $events @() @($attributions[0]))
    } "Missing attribution was accepted."
    Assert-Throws {
        [void](New-InternAuditModel $events @() @($attributions[0], $attributions[0], $attributions[1]))
    } "Duplicate attribution was accepted."
}

Invoke-Case "dangling event, workstream, and lineage references fail closed" {
    $events = @(ConvertTo-InternEventLedger @(
        (New-TestOccurrence -Name "reference-integrity" -StableProjectKey "project-reference")
    ) "2026-07-30")
    $definition = New-TestWorkstreamDefinition "wst:reference" "Reference" @("project-reference")
    $views = New-InternWorkstreamViews $events @($definition)
    $attribution = New-TestAttribution `
        $events[0] `
        "progress" `
        "progress" `
        -WorkstreamId "wst:reference" `
        -ActorKind "human" `
        -Role "owner"
    [void](New-InternAuditModel $events $views.workstreams @($attribution))

    $views.workstreams[0].eventIds = @("evt:ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    Assert-Throws {
        [void](New-InternAuditModel $events $views.workstreams @($attribution))
    } "Dangling Workstream eventId was accepted."
}

Invoke-Case "Markdown renders each event body and marker at most once" {
    $occurrences = @(
        (New-TestOccurrence -Name "render-completed" -Title "完成渲染测试" -Actor "agent" -Category "code" -ArtifactType "test"),
        (New-TestOccurrence -Name "render-progress" -Title "推进渲染测试" -Actor "agent" -Category "code" -ArtifactType "source_code"),
        (New-TestOccurrence -Name "render-collaboration" -Title "确认协作接口" -Actor "human" -ReportDisposition "communication"),
        (New-TestOccurrence -Name "render-problem" -Title "发现渲染问题" -Actor "human" -Category "issue"),
        (New-TestOccurrence -Name "render-blocked" -Title "等待明确依赖" -Actor "human" -Category "issue"),
        (New-TestOccurrence -Name "render-evidence" -Title "记录安全证据" -Actor "system"),
        (New-TestOccurrence -Name "render-review" -Title "复核碰撞候选" -Actor "human" -ReportDisposition "review_only" -Visibility "review_only")
    )
    $events = @(ConvertTo-InternEventLedger $occurrences "2026-07-30")
    $eventByTitle = @{}
    foreach ($event in $events) {
        $eventByTitle[[string]$event.title] = $event
    }
    $attributions = @(
        (New-TestAttribution $eventByTitle["完成渲染测试"] "completed" "completed_work" -ActorKind "agent" -Role "contributor" -SecondaryTags @("delivery")),
        (New-TestAttribution $eventByTitle["推进渲染测试"] "progress" "progress" -ActorKind "agent" -Role "contributor" -SecondaryTags @("implementation")),
        (New-TestAttribution $eventByTitle["确认协作接口"] "progress" "collaboration" -ActorKind "human" -Role "peer"),
        (New-TestAttribution $eventByTitle["发现渲染问题"] "problem_discovered" "problem" -ActorKind "human" -Role "owner"),
        (New-TestAttribution $eventByTitle["等待明确依赖"] "blocked" "blocked" -ActorKind "human" -Role "owner"),
        (New-TestAttribution $eventByTitle["记录安全证据"] "evidence_only" "evidence_only" -ActorKind "system" -Role "observer"),
        (New-TestAttribution $eventByTitle["复核碰撞候选"] "evidence_only" "human_review" -ActorKind "human" -Role "reviewer" -NeedsHumanReview $true)
    )
    $audit = New-InternAuditModel $events @() $attributions
    $markdown = ConvertTo-InternDailyMarkdown $audit

    foreach ($event in $events) {
        Assert-Equal 1 (Get-TextCount $markdown "<!-- intern-event:$($event.eventId) -->") "Event marker was missing or duplicated."
        Assert-Equal 1 (Get-TextCount $markdown $event.title) "Event title was copied into another section."
    }
    $agentSection = Get-MarkdownTopSection $markdown "Agent解决部分"
    $humanSection = Get-MarkdownTopSection $markdown "人工介入点"
    Assert-NotContains $agentSection "<!-- intern-event:" "Agent summary copied an event body."
    Assert-NotContains $humanSection "<!-- intern-event:" "Human summary copied an event body."
    Assert-NotContains $agentSection "推进渲染测试" "Agent summary copied event text."
    Assert-NotContains $humanSection "确认协作接口" "Human summary copied event text."

    $expectedHeadings = @(
        "# 今日摘要",
        "# 今日完成工作",
        "# 沟通与协作",
        "# 遇到的问题",
        "# Agent解决部分",
        "# 人工介入点",
        "# 失败原因",
        "# 明日改进计划",
        "# 数据源状态",
        "# 人工确认区"
    )
    $actualHeadings = @($markdown -split "`r?`n" | Where-Object { $_ -cmatch '^# ' })
    Assert-Equal $expectedHeadings $actualHeadings "Fixed ten-section Markdown contract changed."
    Assert-Contains $markdown "## 推进中" "Progress partition is missing."
    Assert-Contains $markdown "## 阻塞" "Blocked partition is missing."
    Assert-Contains $markdown "## 仅有证据" "Evidence-only partition is missing."
}

Invoke-Case "blocked remains sticky until explicit resolving evidence" {
    $events = @(ConvertTo-InternEventLedger @(
        (New-TestOccurrence -Name "state-blocker" -Title "依赖尚未满足" -Category "issue"),
        (New-TestOccurrence -Name "state-progress" -Title "继续普通推进" -Category "code"),
        (New-TestOccurrence -Name "state-resolution" -Title "验证依赖已解除" -Category "test" -ArtifactType "test"),
        (New-TestOccurrence -Name "state-verification" -Title "验证工作已完成" -Category "test" -ArtifactType "test")
    ) "2026-07-30")
    $byTitle = @{}
    foreach ($event in $events) {
        $byTitle[[string]$event.title] = $event
    }
    $blocker = $byTitle["依赖尚未满足"]
    $progress = $byTitle["继续普通推进"]
    $resolution = $byTitle["验证依赖已解除"]
    $verification = $byTitle["验证工作已完成"]

    $attributions = @(
        (New-TestAttribution $blocker "blocked" "blocked" -WorkstreamId "wst:state" -ActorKind "human" -Role "owner"),
        (New-TestAttribution $progress "progress" "progress" -WorkstreamId "wst:state" -ActorKind "agent" -Role "contributor"),
        (New-TestAttribution $resolution "progress" "progress" -WorkstreamId "wst:state" -ActorKind "human" -Role "reviewer"),
        (New-TestAttribution $verification "completed" "completed_work" -WorkstreamId "wst:state" -ActorKind "human" -Role "reviewer")
    )
    $stuck = [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        workstreamId = "wst:state"
        title = "State transitions"
        state = "blocked"
        eventIds = @($blocker.eventId, $progress.eventId)
        completionBasisEventIds = @()
        resolutionBasisEventIds = @()
        createdAt = "2026-07-30T00:00:00.0000000Z"
        updatedAt = "2026-07-30T00:00:00.0000000Z"
        legacyManualLabel = $null
    }
    $stuckResult = Resolve-InternWorkstreamState $stuck $events $attributions
    Assert-Equal "blocked" $stuckResult.state "Ordinary progress cleared blocked state."

    $events = @(Set-InternEventResolutionLineage $events $resolution.eventId @($blocker.eventId))
    $recovering = [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        workstreamId = "wst:state"
        title = "State transitions"
        state = "blocked"
        eventIds = @($blocker.eventId, $progress.eventId, $resolution.eventId)
        completionBasisEventIds = @()
        resolutionBasisEventIds = @()
        createdAt = "2026-07-30T00:00:00.0000000Z"
        updatedAt = "2026-07-30T00:00:00.0000000Z"
        legacyManualLabel = $null
    }
    $recovered = Resolve-InternWorkstreamState $recovering $events $attributions
    Assert-Equal "active" $recovered.state "Explicit resolving evidence did not clear blocked state."
    Assert-True (@($recovered.resolutionBasisEventIds) -ccontains $resolution.eventId) "Resolution basis was not retained."

    Add-InternV012ReasonCode $verification "completion_verification"
    $completionCandidate = [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        workstreamId = "wst:state"
        title = "State transitions"
        state = "active"
        eventIds = @($blocker.eventId, $progress.eventId, $resolution.eventId, $verification.eventId)
        completionBasisEventIds = @($verification.eventId)
        resolutionBasisEventIds = @()
        createdAt = "2026-07-30T00:00:00.0000000Z"
        updatedAt = "2026-07-30T00:00:00.0000000Z"
        legacyManualLabel = $null
    }
    $completed = Resolve-InternWorkstreamState $completionCandidate $events $attributions
    Assert-Equal "completed" $completed.state "Verified completion with explicit resolution did not complete."
    Assert-Equal @($verification.eventId) @($completed.completionBasisEventIds) "Completion verification basis was lost."
    Assert-Equal @($resolution.eventId) @($completed.resolutionBasisEventIds) "Resolution explanation was lost."
}

Invoke-Case "superseded and withdrawn events remain traceable" {
    $events = @(ConvertTo-InternEventLedger @(
        (New-TestOccurrence -Name "superseded-old" -Title "旧版本事件"),
        (New-TestOccurrence -Name "superseded-new" -Title "新版本事件"),
        (New-TestOccurrence -Name "withdrawn-target" -Title "待撤回事件"),
        (New-TestOccurrence -Name "withdrawal-record" -Title "撤回记录" -ValidityState "withdrawn")
    ) "2026-07-30")
    $byTitle = @{}
    foreach ($event in $events) {
        $byTitle[[string]$event.title] = $event
    }
    $old = $byTitle["旧版本事件"]
    $new = $byTitle["新版本事件"]
    $target = $byTitle["待撤回事件"]
    $withdrawal = $byTitle["撤回记录"]

    $events = @(Set-InternEventSupersession $events $old.eventId $new.eventId)
    $events = @(Set-InternEventWithdrawal $events $target.eventId $withdrawal.eventId)
    Assert-Equal 4 $events.Count "Lineage operation discarded an event."
    $oldAfter = @($events | Where-Object { $_.eventId -ceq $old.eventId })[0]
    $newAfter = @($events | Where-Object { $_.eventId -ceq $new.eventId })[0]
    $targetAfter = @($events | Where-Object { $_.eventId -ceq $target.eventId })[0]
    $withdrawalAfter = @($events | Where-Object { $_.eventId -ceq $withdrawal.eventId })[0]
    Assert-Equal "superseded" $oldAfter.validityState "Old event was overwritten instead of superseded."
    Assert-Equal $newAfter.eventId $oldAfter.lineage.supersededByEventId "Supersession backlink is missing."
    Assert-Equal $oldAfter.eventId $newAfter.lineage.supersedesEventId "Replacement lineage is missing."
    Assert-Equal "withdrawn" $targetAfter.validityState "Withdrawn event did not retain tombstone state."
    Assert-Equal $withdrawalAfter.eventId $targetAfter.lineage.withdrawnByEventId "Withdrawal backlink is missing."
    Assert-Equal $targetAfter.eventId $withdrawalAfter.lineage.withdrawsEventId "Withdrawal occurrence is not traceable."
}

Invoke-Case "all disabled Feishu sources stay in audit and disappear from Markdown" {
    $events = @(ConvertTo-InternEventLedger @(
        (New-TestOccurrence -Name "disabled-feishu-view" -Title "非飞书安全事件")
    ) "2026-07-30")
    $attribution = New-TestAttribution $events[0] "progress" "progress" -ActorKind "human" -Role "owner"
    $statuses = @(
        (New-TestSourceStatus "feishu_communication" "manual-communication"),
        (New-TestSourceStatus "feishu_polling" "polling"),
        (New-TestSourceStatus "feishu_event" "event-receiver")
    )
    $audit = New-InternAuditModel $events @() @($attribution) $statuses @()
    $json = ConvertTo-InternAuditJson $audit
    $markdown = ConvertTo-InternDailyMarkdown $audit
    $parsed = $json | ConvertFrom-Json

    Assert-Equal 3 @($parsed.sourceStatuses).Count "Disabled Feishu statuses were dropped from audit."
    Assert-True (@($parsed.sourceStatuses | Where-Object { $_.status -cne "disabled" }).Count -eq 0) "Disabled state changed in audit."
    Assert-NotContains $markdown "飞书安全摘要" "Disabled Feishu zero summary was rendered."
    Assert-NotContains $markdown "feishu_communication" "Disabled Feishu communication detail was rendered."
    Assert-NotContains $markdown "feishu_polling" "Disabled Feishu polling detail was rendered."
    Assert-NotContains $markdown "feishu_event" "Disabled Feishu event detail was rendered."
}

Invoke-Case "SourceStatus and CutoffMetadata remain strict one-to-one audit records" {
    $status = New-TestSourceStatus "git" "cutoff-source" "ok"
    $cutoffId = Get-InternV012StableId "cut" @("git", "cutoff-source")
    $status.cutoffMetadataId = $cutoffId
    $cutoff = [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        cutoffMetadataId = $cutoffId
        sourceStatusId = $status.sourceStatusId
        windowStart = "2026-07-29T16:00:00.0000000Z"
        windowEnd = "2026-07-30T16:00:00.0000000Z"
        isComplete = $true
        wasTruncated = $false
        cutoffKind = "none"
        configuredLimit = $null
        lastObservedCursor = $null
        coverageStart = $null
        watermark = $null
        unverifiableScopes = @()
        reasonCode = $null
    }
    $audit = New-InternAuditModel @() @() @() @($status) @($cutoff)
    Assert-Equal 1 @($audit.sourceStatuses).Count "SourceStatus was lost."
    Assert-Equal 1 @($audit.cutoffMetadata).Count "CutoffMetadata was lost."

    $status.cutoffMetadataId = Get-InternV012StableId "cut" @("mismatch")
    Assert-Throws {
        [void](New-InternAuditModel @() @() @() @($status) @($cutoff))
    } "Mismatched SourceStatus/CutoffMetadata references were accepted."
}

Invoke-Case "audit omits private paths, raw IDs, secrets, model raw output, and stacks" {
    $separator = [IO.Path]::DirectorySeparatorChar
    $windowsPrivatePath = "C:" + $separator + "fixture-private" + $separator + "source"
    $windowsPrivateFile = $windowsPrivatePath + $separator + "file.txt"
    $windowsPrivateScript = $windowsPrivatePath + $separator + "script.ps1"
    $posixPrivatePath = "/" + (@("home", "fixture-private", "source.txt") -join "/")
    $rawExternalId = ("o" + "c_" + "fixtureprivate123456")
    $rawOccurrenceId = ("o" + "m_" + "fixtureprivate123456")
    $sensitiveValue = "fixture-" + "sensitive-value"
    $bareCredential = "sk-" + "test-1234567890"
    $awsCredential = "AWS_ACCESS_KEY_ID=AKIA" + "ABCDEFGHIJKLMNOP"
    $stackPropertyName = "Script" + "StackTrace"
    $unsafe = [pscustomobject]@{
        sourceType = "feishu_polling"
        sourceInstanceKey = $windowsPrivatePath
        sourceRecordKey = $rawExternalId
        occurrenceKey = $rawOccurrenceId
        eventKey = $windowsPrivatePath + $separator + "event"
        contentSafetySanitized = $true
        title = "Reviewed $windowsPrivateFile and $posixPrivatePath and $rawExternalId token=$sensitiveValue $bareCredential $awsCredential"
        details = "Safe result`n${stackPropertyName}: at Invoke-Private ${windowsPrivateScript}: line 9"
        category = "communication"
        artifactType = "communication"
        actor = "human"
        confidence = "medium"
        relevance = "high"
        reportDisposition = "communication"
        evidenceOrigin = "source"
        validityState = "current"
        visibility = "eligible"
        stableProjectKey = $windowsPrivatePath + $separator + "project"
        occurredAt = "2026-07-30T09:00:00+08:00"
    }
    $events = @(ConvertTo-InternEventLedger @($unsafe) "2026-07-30")
    $attribution = New-TestAttribution $events[0] "evidence_only" "collaboration" -ActorKind "human" -Role "peer"
    $audit = New-InternAuditModel $events @() @($attribution)
    $json = ConvertTo-InternAuditJson $audit

    Assert-NotContains $json $windowsPrivatePath "Private path leaked into audit."
    Assert-NotContains $json $posixPrivatePath "POSIX private path leaked into audit."
    Assert-NotContains $json $rawExternalId "Raw external ID leaked into audit."
    Assert-NotContains $json $rawOccurrenceId "Raw source occurrence ID leaked into audit."
    Assert-NotContains $json $sensitiveValue "Secret leaked into audit."
    Assert-NotContains $json $bareCredential "Bare credential leaked into audit."
    Assert-NotContains $json $awsCredential "AWS access-key credential leaked into audit."
    Assert-True ($events[0].title.Contains("[credential]")) "Bare credential was not redacted before persistence."
    Assert-NotContains $json $stackPropertyName "Exception stack leaked into audit."
    Assert-NotContains $json "Invoke-Private" "Exception body leaked into audit."
    Assert-True ($events[0].eventKey -cmatch '^key:[0-9a-f]{64}$') "Unsafe eventKey was not replaced by an opaque identifier."
    $rawPropertyName = "raw" + "MessageText"
    $events[0] | Add-Member -NotePropertyName $rawPropertyName -NotePropertyValue "synthetic unsafe body"
    Assert-Throws {
        [void](New-InternAuditModel $events @() @($attribution))
    } "An undeclared raw-message field was accepted."
    $events[0].PSObject.Properties.Remove($rawPropertyName)

    $invalidOccurrence = New-TestOccurrence `
        -Name "invalid-content" `
        -Title ($windowsPrivatePath + $separator + "untrusted.txt") `
        -ContentSafetySanitized $false
    $invalidEvents = @(ConvertTo-InternEventLedger @($invalidOccurrence) "2026-07-30")
    Assert-Equal 1 $invalidEvents.Count "Invalid occurrence was discarded."
    Assert-Equal "invalid" $invalidEvents[0].validityState "Invalid occurrence did not become a safe tombstone."
    Assert-Equal "[invalid source occurrence]" $invalidEvents[0].title "Invalid source content was retained."

    $timestampWithoutOffset = New-TestOccurrence -Name "timestamp-without-offset"
    $timestampWithoutOffset.occurredAt = "2026-07-30T09:00:00"
    Assert-Throws {
        [void](ConvertTo-InternEventLedger @($timestampWithoutOffset) "2026-07-30")
    } "Timezone-free timestamp was accepted as environment-dependent input."
}

Invoke-Case "identical logical input is byte-stable independent of input order" {
    $forwardEvents = @(ConvertTo-InternEventLedger @($fixture.occurrences) $fixture.date)
    $reverseOccurrences = @($fixture.occurrences)
    [array]::Reverse($reverseOccurrences)
    $reverseEvents = @(ConvertTo-InternEventLedger $reverseOccurrences $fixture.date)

    function New-DeterministicAttributions {
        param([object[]]$Events)

        $result = New-Object System.Collections.Generic.List[object]
        foreach ($event in @($Events | Sort-Object eventId)) {
            if ($event.dedupState -ceq "duplicate") {
                [void]$result.Add((New-TestAttribution $event "progress" "audit_only" -ActorKind $event.actor -Role "contributor"))
            } elseif ($event.dedupState -ceq "collision") {
                [void]$result.Add((New-TestAttribution $event "evidence_only" "human_review" -ActorKind $event.actor -Role "reviewer" -NeedsHumanReview $true))
            } else {
                [void]$result.Add((New-TestAttribution $event "progress" "progress" -ActorKind $event.actor -Role "contributor"))
            }
        }
        return @($result.ToArray())
    }

    $forwardAudit = New-InternAuditModel $forwardEvents @() (New-DeterministicAttributions $forwardEvents)
    $reverseAudit = New-InternAuditModel $reverseEvents @() (New-DeterministicAttributions $reverseEvents)
    $forwardJson = ConvertTo-InternAuditJson $forwardAudit
    $reverseJson = ConvertTo-InternAuditJson $reverseAudit
    $forwardMarkdown = ConvertTo-InternDailyMarkdown $forwardAudit
    $reverseMarkdown = ConvertTo-InternDailyMarkdown $reverseAudit
    Assert-Equal $forwardJson $reverseJson "Audit JSON changed with input ordering."
    Assert-Equal $forwardMarkdown $reverseMarkdown "Markdown changed with input ordering."
    Assert-Equal (
        [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($forwardJson))
    ) (
        [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($reverseJson))
    ) "Audit UTF-8 bytes are not stable."
}

Invoke-Case "schemas freeze v0.12 states, attribution sections, and strict objects" {
    $internSchemaPath = Join-Path $repositoryRoot "references\intern-event.schema.json"
    $workstreamSchemaPath = Join-Path $repositoryRoot "references\workstream.schema.json"
    $attributionSchemaPath = Join-Path $repositoryRoot "references\attribution.schema.json"
    $internSchema = [IO.File]::ReadAllText($internSchemaPath, $strictUtf8) | ConvertFrom-Json
    $workstreamSchema = [IO.File]::ReadAllText($workstreamSchemaPath, $strictUtf8) | ConvertFrom-Json
    $attributionSchema = [IO.File]::ReadAllText($attributionSchemaPath, $strictUtf8) | ConvertFrom-Json

    foreach ($schema in @($internSchema, $workstreamSchema, $attributionSchema)) {
        Assert-Equal "https://json-schema.org/draft/2020-12/schema" $schema.'$schema' "Schema draft changed."
        Assert-False ([bool]$schema.additionalProperties) "Top-level schema is not strict."
    }
    Assert-True (@($internSchema.required) -ccontains "sourceOccurrenceId") "sourceOccurrenceId is not required."
    Assert-True (@($internSchema.properties.validityState.enum) -ccontains "invalid") "Invalid tombstone state is missing."
    Assert-True (@($internSchema.properties.dedupState.enum) -ccontains "canonical") "Canonical dedup state is missing."
    Assert-Equal @(
        "evidence_only", "active", "at_risk", "blocked", "completed"
    ) @($workstreamSchema.properties.state.enum) "Workstream states changed."
    Assert-Equal @(
        "completed_work", "progress", "collaboration", "problem",
        "blocked", "evidence_only", "human_review", "audit_only"
    ) @($attributionSchema.properties.primarySection.enum) "primarySection contract changed."
    Assert-True (@($attributionSchema.required) -ccontains "actorKind") "actorKind metadata is missing."
    Assert-True (@($attributionSchema.required) -ccontains "role") "role metadata is missing."
    Assert-True (@($attributionSchema.required) -ccontains "secondaryTags") "secondaryTags metadata is missing."
}

Write-Host ""
Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
Write-Host "All v0.12 Event/Workstream/Rendering tests passed."
