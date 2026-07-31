function Add-Line {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Text = ""
    )
    [void]$Lines.Add($Text)
}

function Add-DailySummarySection {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [object]$Summary,
        [bool]$IncludeFeishuSources = $true
    )

    Add-Line $Lines "# 今日摘要"
    if ($null -eq $Summary -or -not $Summary.focusTitles -or $Summary.focusTitles.Count -eq 0) {
        Add-Line $Lines "- [待人工确认] 暂无经过过滤确认的工作重点，请结合事件明细补充。"
    } else {
        Add-Line $Lines "- 工作重点：$($Summary.focusTitles -join '；')"
    }
    $evidenceOverview = "- 证据概况：Git $($Summary.gitCount) 项、Codex $($Summary.codexCount) 项、人工笔记 $($Summary.manualCount) 项"
    if ($IncludeFeishuSources) {
        $evidenceOverview = "$evidenceOverview、飞书沟通摘要 $($Summary.feishuCommunicationCount) 项"
    }
    Add-Line $Lines "$evidenceOverview；问题 $($Summary.problemCount) 项；待确认 $($Summary.reviewCount) 项；同源重复折叠 $($Summary.duplicatesCollapsed) 条"
}

function Format-EventLine {
    param([object]$Event)

    $marker = ""
    if ($Event.confidence -eq "low" -or $Event.needsHumanReview) {
        $marker = " [待人工确认]"
    }
    $meta = "来源：$($Event.source)；可信度：$($Event.confidence)；相关性：$($Event.relevance)"
    if (-not [string]::IsNullOrWhiteSpace($Event.artifactType) -and $Event.artifactType -ne "unknown") {
        $meta = "$meta；类型：$($Event.artifactType)"
    }
    if ($Event.related) {
        $meta = "$meta；已关联"
    }
    if ($Event.PSObject.Properties.Name -contains "duplicateCount" -and [int]$Event.duplicateCount -gt 1) {
        $meta = "$meta；同源记录：$($Event.duplicateCount) 条"
    }
    return "- $($Event.title)$marker（$meta）"
}

function Add-EventSection {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [object[]]$Events,
        [string]$Fallback
    )

    if (-not $Events -or $Events.Count -eq 0) {
        Add-Line $Lines $Fallback
        return
    }

    foreach ($event in $Events) {
        Add-Line $Lines (Format-EventLine $event)
        if (-not [string]::IsNullOrWhiteSpace($event.details) -and $event.details -ne $event.title) {
            foreach ($detailLine in ($event.details -split "`r?`n")) {
                if (-not [string]::IsNullOrWhiteSpace($detailLine)) {
                    Add-Line $Lines "  - $detailLine"
                }
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($event.evidence)) {
            Add-Line $Lines "  - evidence: $($event.evidence -replace "`r?`n", "; ")"
        }
    }
}

function Add-SourceStatusSection {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [object]$SourceStatus,
        [bool]$IncludeFeishuSources = $true,
        [int]$CurrentViewEventCount = 0
    )

    Add-Line $Lines "# 数据源状态"
    Add-Line $Lines "- Codex sessions: $($SourceStatus.codexSessionsScanned) scanned, $($SourceStatus.codexSessionsIncluded) sessions included, $($SourceStatus.codexSessionsSkipped) sessions skipped, $($SourceStatus.codexRecordsIncluded) records included"
    Add-Line $Lines "- Git repositories: $($SourceStatus.gitRepositoriesConfigured) configured, $($SourceStatus.gitCommitsFound) commits found, $($SourceStatus.gitWorkspaceChanges) workspace changes found"
    if ($SourceStatus.gitStatus -ne "ok") {
        Add-Line $Lines "- Git status: $($SourceStatus.gitStatus)"
    }
    Add-Line $Lines "- Manual notes: $($SourceStatus.manualNotesStatus)"
    if ($IncludeFeishuSources) {
        Add-Line $Lines "- Feishu communication: $($SourceStatus.feishuCommunicationStatus); $($SourceStatus.feishuCommunicationRecordsRead) read, $($SourceStatus.feishuCommunicationRecordsAccepted) accepted, $($SourceStatus.feishuCommunicationRecordsFiltered) filtered, $($SourceStatus.feishuCommunicationRecordsHidden) hidden, $($SourceStatus.feishuCommunicationRecordsRejected) rejected, $($SourceStatus.feishuCommunicationConflicts) conflicts"
        Add-Line $Lines "- Feishu read-only collection: $($SourceStatus.feishuReadOnlyCollectionStatus); topic window $($SourceStatus.topicWindowStatus); $($SourceStatus.directChatsConfigured) direct configured, $($SourceStatus.groupChatsDiscovered) groups discovered, $($SourceStatus.chatsProcessed) chats processed, $($SourceStatus.messagesFetched) messages fetched, $($SourceStatus.messagesDeduplicated) messages deduplicated, $($SourceStatus.messagesWithdrawn) withdrawn, $($SourceStatus.messagesSubmittedToModel) submitted to model, $($SourceStatus.candidatesReturned) candidates returned, $($SourceStatus.candidatesCommunication) communication, $($SourceStatus.candidatesReviewOnly) review only, $($SourceStatus.candidatesHidden) hidden, $($SourceStatus.candidatesRejected) rejected, $($SourceStatus.fetchFailures) fetch failures, $($SourceStatus.modelBatchFailures) model failures, $($SourceStatus.unsupportedMessages) unsupported"
        Add-Line $Lines "- Feishu long-connection events: $($SourceStatus.feishuEventReceiverStatus); coverageMode $($SourceStatus.feishuEventCoverageMode); coverage $($SourceStatus.feishuEventCoverageStatus); coverageStart $($SourceStatus.feishuEventCoverageStart); watermark $($SourceStatus.feishuEventWatermark); gap $(([bool]$SourceStatus.feishuEventHadGap).ToString().ToLowerInvariant()); gapReason $($SourceStatus.feishuEventGapReason); editCoverage $($SourceStatus.feishuEventEditCoverage); recallReconciliation $($SourceStatus.feishuEventRecallReconciliation); $($SourceStatus.feishuEventMessagesActive) active messages, $($SourceStatus.feishuEventRecalls) recalls, $($SourceStatus.feishuEventCandidatesAccepted) candidates accepted, $($SourceStatus.feishuEventCandidatesWithdrawn) candidates withdrawn, $($SourceStatus.feishuEventCandidatesRejected) candidates rejected; historyBeforeCoverageStart not_covered; realtimeEditCompleteness not_claimed"
    }
    Add-Line $Lines "- GitHub: $($SourceStatus.githubStatus)"
    Add-Line $Lines "- Event pipeline: $CurrentViewEventCount current-view events; audit ledger (current and historical): $($SourceStatus.eventsCollected) total events, $($SourceStatus.eventsAfterDedup) after dedup, $($SourceStatus.duplicatesCollapsed) duplicates collapsed, $($SourceStatus.dedupKeyCollisions) key collisions"
}

# v0.12 rendering is side-effect free. It returns the audit model, canonical
# JSON, or Markdown text; Invoke.ps1 owns the two validated file writes. This
# integration candidate does not claim cross-file transaction atomicity.

function New-InternAuditModel {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$InternEvents,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Workstreams,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Attributions,

        [object[]]$SourceStatuses = @(),

        [object[]]$CutoffMetadata = @(),

        [object[]]$EvidenceFacts = @(),

        [string]$GenerationId = "",

        [string]$GeneratedForDate = "",

        [AllowNull()]
        [object]$PreviousGenerationId = $null,

        [string]$MarkdownSha256 = "",

        [object[]]$GenerationHistory = @()
    )

    Assert-InternEventWorkstreamModel `
        -Events $InternEvents `
        -Workstreams $Workstreams `
        -Attributions $Attributions

    $invalidMessage = "Intern audit model is invalid."
    if ([string]::IsNullOrWhiteSpace($GeneratedForDate)) {
        $eventDates = @(
            $InternEvents |
                ForEach-Object { [string]$_.date } |
                Where-Object { Test-InternV012Date $_ } |
                Sort-Object -Unique
        )
        if ($eventDates.Count -eq 1) {
            $GeneratedForDate = [string]$eventDates[0]
        } else {
            $GeneratedForDate = "1970-01-01"
        }
    }
    if (-not (Test-InternV012Date $GeneratedForDate)) {
        throw $invalidMessage
    }
    if ([string]::IsNullOrWhiteSpace($GenerationId)) {
        $GenerationId = Get-InternV012StableId "gen" @(
            $GeneratedForDate,
            @($InternEvents).Count,
            @($Attributions).Count,
            @($SourceStatuses).Count
        )
    }
    if ($GenerationId -cnotmatch '^gen:[0-9a-f]{32,64}$' -or
        ($null -ne $PreviousGenerationId -and
            [string]$PreviousGenerationId -cnotmatch '^gen:[0-9a-f]{32,64}$')) {
        throw $invalidMessage
    }
    if ([string]::IsNullOrWhiteSpace($MarkdownSha256)) {
        $MarkdownSha256 = "0" * 64
    }
    if ($MarkdownSha256 -cnotmatch '^[0-9a-f]{64}$') {
        throw $invalidMessage
    }
    $sourceStatusProperties = @(
        "schemaVersion", "sourceStatusId", "sourceType", "sourceInstanceId",
        "configured", "enabled", "status", "completeness",
        "recordsObserved", "recordsAccepted", "recordsRejected", "recordsWithdrawn",
        "openFailures", "readFailures", "decodeFailures", "parseFailures",
        "commandFailures", "enumerationFailures", "verificationFailures",
        "safeFailureCodes", "cutoffMetadataId", "observedAt"
    )
    $sourceTypes = @(
        "git", "codex", "manual_notes", "feishu_manual",
        "feishu_communication", "feishu_polling", "feishu_event", "github"
    )
    $sourceStates = @(
        "disabled", "not_configured", "policy_blocked", "unavailable",
        "read_failed", "partial", "truncated", "unverifiable", "empty", "ok"
    )
    $completenessStates = @("not_attempted", "complete", "partial", "unverifiable")
    $sourceStatusById = @{}
    $sourceInstanceKeys = @{}
    foreach ($status in @($SourceStatuses)) {
        $sourceStatusId = [string](Get-InternV012PropertyValue $status "sourceStatusId" "")
        $sourceInstanceKey = "$([string]$status.sourceType)|$([string]$status.sourceInstanceId)"
        if (-not (Test-InternV012ExactPropertySet $status $sourceStatusProperties $sourceStatusProperties) -or
            -not (Test-InternV012SafeIdentifier $sourceStatusId) -or
            $sourceStatusById.ContainsKey($sourceStatusId) -or
            $sourceInstanceKeys.ContainsKey($sourceInstanceKey) -or
            -not ($sourceTypes -ccontains [string]$status.sourceType) -or
            -not ($sourceStates -ccontains [string]$status.status) -or
            -not ($completenessStates -ccontains [string]$status.completeness) -or
            -not (Test-InternV012AuditValueSafe $status)) {
            throw $invalidMessage
        }
        $sourceStatusById[$sourceStatusId] = $status
        $sourceInstanceKeys[$sourceInstanceKey] = $true
    }

    $cutoffProperties = @(
        "schemaVersion", "cutoffMetadataId", "sourceStatusId", "windowStart",
        "windowEnd", "isComplete", "wasTruncated", "cutoffKind", "configuredLimit",
        "lastObservedCursor", "coverageStart", "watermark", "unverifiableScopes",
        "reasonCode"
    )
    $cutoffIds = @{}
    $cutoffBySourceStatus = @{}
    foreach ($cutoff in @($CutoffMetadata)) {
        $cutoffId = [string](Get-InternV012PropertyValue $cutoff "cutoffMetadataId" "")
        $sourceStatusId = [string](Get-InternV012PropertyValue $cutoff "sourceStatusId" "")
        if (-not (Test-InternV012ExactPropertySet $cutoff $cutoffProperties $cutoffProperties) -or
            -not (Test-InternV012SafeIdentifier $cutoffId) -or
            $cutoffIds.ContainsKey($cutoffId) -or
            $cutoffBySourceStatus.ContainsKey($sourceStatusId) -or
            -not $sourceStatusById.ContainsKey($sourceStatusId) -or
            $null -eq $sourceStatusById[$sourceStatusId].cutoffMetadataId -or
            [string]$sourceStatusById[$sourceStatusId].cutoffMetadataId -cne $cutoffId -or
            -not (Test-InternV012AuditValueSafe $cutoff)) {
            throw $invalidMessage
        }
        $cutoffIds[$cutoffId] = $true
        $cutoffBySourceStatus[$sourceStatusId] = $cutoff
    }
    foreach ($status in @($SourceStatuses)) {
        $cutoffId = Get-InternV012PropertyValue $status "cutoffMetadataId" $null
        if ($null -ne $cutoffId -and -not $cutoffIds.ContainsKey([string]$cutoffId)) {
            throw $invalidMessage
        }
    }

    $eventById = @{}
    foreach ($event in @($InternEvents)) {
        $eventById[[string]$event.eventId] = $event
    }
    $evidenceFactProperties = @(
        "schemaVersion", "factId", "eventId", "kind", "status",
        "verification", "origin", "evidenceId"
    )
    $factKinds = @(
        "acceptance_result", "artifact_result", "deployment_result", "task_result",
        "test_result", "commit", "workspace_change", "implementation_change",
        "communication_outcome", "problem", "blocker", "review_activity",
        "task_activity", "completion_claim"
    )
    $factIds = @{}
    foreach ($fact in @($EvidenceFacts)) {
        $factId = [string](Get-InternV012PropertyValue $fact "factId" "")
        $eventId = [string](Get-InternV012PropertyValue $fact "eventId" "")
        $evidenceId = [string](Get-InternV012PropertyValue $fact "evidenceId" "")
        if (-not (Test-InternV012ExactPropertySet $fact $evidenceFactProperties $evidenceFactProperties) -or
            -not (Test-InternV012SafeIdentifier $factId) -or
            $factIds.ContainsKey($factId) -or
            -not $eventById.ContainsKey($eventId) -or
            -not ($factKinds -ccontains [string]$fact.kind) -or
            [string]$fact.verification -cne "verified" -or
            -not (Test-InternV012SafeIdentifier $evidenceId) -or
            @($eventById[$eventId].evidenceRefs | Where-Object {
                [string]$_.evidenceId -ceq $evidenceId
            }).Count -ne 1 -or
            -not (Test-InternV012AuditValueSafe $fact)) {
            throw $invalidMessage
        }
        $factIds[$factId] = $true
    }

    $historyProperties = @(
        "generationId", "generatedForDate", "previousGenerationId", "markdownSha256",
        "workstreams", "attributions", "sourceStatuses", "cutoffMetadata"
    )
    $historyWorkstreamProperties = @(
        "schemaVersion", "workstreamId", "title", "state", "eventIds",
        "completionBasisEventIds", "resolutionBasisEventIds", "createdAt",
        "updatedAt", "legacyManualLabel"
    )
    $historyAttributionProperties = @(
        "schemaVersion", "attributionId", "eventId", "state", "workstreamId",
        "isPrimary", "outcomeClass", "primarySection", "decisionBasis",
        "confidence", "needsHumanReview", "reasonCode", "actorKind", "role",
        "secondaryTags", "attributedAt"
    )
    $historyIds = @{}
    $expectedPreviousGenerationId = $null
    foreach ($history in @($GenerationHistory)) {
        $historyGenerationId = [string](Get-InternV012PropertyValue $history "generationId" "")
        $historyPreviousGenerationId = Get-InternV012PropertyValue $history "previousGenerationId" $null
        if (-not (Test-InternV012ExactPropertySet $history $historyProperties $historyProperties) -or
            $historyGenerationId -cnotmatch '^gen:[0-9a-f]{32,64}$' -or
            $historyIds.ContainsKey($historyGenerationId) -or
            [string](Get-InternV012PropertyValue $history "generatedForDate" "") -cne $GeneratedForDate -or
            [string](Get-InternV012PropertyValue $history "markdownSha256" "") -cnotmatch '^[0-9a-f]{64}$' -or
            (($null -eq $expectedPreviousGenerationId -and $null -ne $historyPreviousGenerationId) -or
             ($null -ne $expectedPreviousGenerationId -and
                [string]$historyPreviousGenerationId -cne [string]$expectedPreviousGenerationId)) -or
            -not (Test-InternV012AuditValueSafe $history)) {
            throw $invalidMessage
        }
        foreach ($historicalAttribution in @($history.attributions)) {
            if (-not (Test-InternV012ExactPropertySet `
                    $historicalAttribution `
                    $historyAttributionProperties `
                    $historyAttributionProperties) -or
                -not $eventById.ContainsKey([string]$historicalAttribution.eventId) -or
                [string]$historicalAttribution.state -notin @("assigned", "unassigned", "withheld") -or
                [string]$historicalAttribution.outcomeClass -notin @(
                    "completed", "progress", "problem_discovered", "blocked", "evidence_only"
                ) -or
                $historicalAttribution.isPrimary -isnot [bool] -or
                -not [bool]$historicalAttribution.isPrimary -or
                $historicalAttribution.needsHumanReview -isnot [bool]) {
                throw $invalidMessage
            }
        }
        foreach ($historicalWorkstream in @($history.workstreams)) {
            if (-not (Test-InternV012ExactPropertySet `
                    $historicalWorkstream `
                    $historyWorkstreamProperties `
                    $historyWorkstreamProperties) -or
                [string]$historicalWorkstream.state -notin @(
                    "evidence_only", "active", "at_risk", "blocked", "completed"
                )) {
                throw $invalidMessage
            }
            foreach ($eventId in @(
                @($historicalWorkstream.eventIds) +
                @($historicalWorkstream.completionBasisEventIds) +
                @($historicalWorkstream.resolutionBasisEventIds)
            )) {
                if (-not $eventById.ContainsKey([string]$eventId)) {
                    throw $invalidMessage
                }
            }
        }
        $historicalStatusById = @{}
        foreach ($historicalStatus in @($history.sourceStatuses)) {
            $historicalStatusId = [string]$historicalStatus.sourceStatusId
            if (-not (Test-InternV012ExactPropertySet `
                    $historicalStatus `
                    $sourceStatusProperties `
                    $sourceStatusProperties) -or
                $historicalStatusById.ContainsKey($historicalStatusId) -or
                -not ($sourceTypes -ccontains [string]$historicalStatus.sourceType) -or
                -not ($sourceStates -ccontains [string]$historicalStatus.status) -or
                -not ($completenessStates -ccontains [string]$historicalStatus.completeness)) {
                throw $invalidMessage
            }
            $historicalStatusById[$historicalStatusId] = $historicalStatus
        }
        $historicalCutoffByStatus = @{}
        foreach ($historicalCutoff in @($history.cutoffMetadata)) {
            $historicalStatusId = [string]$historicalCutoff.sourceStatusId
            if (-not (Test-InternV012ExactPropertySet `
                    $historicalCutoff `
                    $cutoffProperties `
                    $cutoffProperties) -or
                -not $historicalStatusById.ContainsKey($historicalStatusId) -or
                $historicalCutoffByStatus.ContainsKey($historicalStatusId) -or
                [string]$historicalStatusById[$historicalStatusId].cutoffMetadataId -cne
                    [string]$historicalCutoff.cutoffMetadataId) {
                throw $invalidMessage
            }
            $historicalCutoffByStatus[$historicalStatusId] = $historicalCutoff
        }
        foreach ($historicalStatus in @($history.sourceStatuses)) {
            if (-not $historicalCutoffByStatus.ContainsKey(
                    [string]$historicalStatus.sourceStatusId
                )) {
                throw $invalidMessage
            }
        }
        $historyIds[$historyGenerationId] = $true
        $expectedPreviousGenerationId = $historyGenerationId
    }
    if (($GenerationHistory.Count -eq 0 -and $null -ne $PreviousGenerationId) -or
        ($GenerationHistory.Count -gt 0 -and
            [string]$PreviousGenerationId -cne [string]$expectedPreviousGenerationId) -or
        $historyIds.ContainsKey($GenerationId)) {
        throw $invalidMessage
    }

    $model = [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        artifactSchemaVersion = "1"
        generationId = $GenerationId
        generatedForDate = $GeneratedForDate
        previousGenerationId = $PreviousGenerationId
        markdownSha256 = $MarkdownSha256
        internEvents = @($InternEvents | Sort-Object eventId)
        evidenceFacts = @($EvidenceFacts | Sort-Object eventId, factId)
        workstreams = @($Workstreams | Sort-Object workstreamId)
        attributions = @($Attributions | Sort-Object eventId, attributionId)
        sourceStatuses = @($SourceStatuses | Sort-Object sourceType, sourceInstanceId, sourceStatusId)
        cutoffMetadata = @($CutoffMetadata | Sort-Object sourceStatusId, cutoffMetadataId)
        generationHistory = @($GenerationHistory)
    }
    if (-not (Test-InternV012AuditValueSafe $model)) {
        throw $invalidMessage
    }
    return $model
}

function ConvertTo-InternV012ValidatedAuditArtifact {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Value
    )

    $rootProperties = @(
        "schemaVersion", "artifactSchemaVersion", "generationId",
        "generatedForDate", "previousGenerationId", "markdownSha256",
        "internEvents", "evidenceFacts", "workstreams", "attributions",
        "sourceStatuses", "cutoffMetadata", "generationHistory"
    )
    if (-not (Test-InternV012ExactPropertySet $Value $rootProperties $rootProperties) -or
        [string]$Value.schemaVersion -cne "0.12" -or
        [string]$Value.artifactSchemaVersion -cne "1") {
        throw "Intern audit artifact is invalid."
    }
    return New-InternAuditModel `
        -InternEvents @($Value.internEvents) `
        -EvidenceFacts @($Value.evidenceFacts) `
        -Workstreams @($Value.workstreams) `
        -Attributions @($Value.attributions) `
        -SourceStatuses @($Value.sourceStatuses) `
        -CutoffMetadata @($Value.cutoffMetadata) `
        -GenerationId ([string]$Value.generationId) `
        -GeneratedForDate ([string]$Value.generatedForDate) `
        -PreviousGenerationId $Value.previousGenerationId `
        -MarkdownSha256 ([string]$Value.markdownSha256) `
        -GenerationHistory @($Value.generationHistory)
}

function ConvertTo-InternV012CanonicalValue {
    param([object]$Value)

    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [string] -or $Value -is [ValueType]) {
        return $Value
    }
    if ($Value -is [Collections.IDictionary]) {
        $ordered = [ordered]@{}
        foreach ($key in @($Value.Keys | ForEach-Object { [string]$_ } | Sort-Object)) {
            $ordered[$key] = ConvertTo-InternV012CanonicalValue $Value[$key]
        }
        return [pscustomobject]$ordered
    }
    if ($Value -is [Collections.IEnumerable] -and -not ($Value -is [string])) {
        $items = New-Object System.Collections.Generic.List[object]
        foreach ($item in $Value) {
            [void]$items.Add((ConvertTo-InternV012CanonicalValue $item))
        }
        return ,@($items.ToArray())
    }

    $ordered = [ordered]@{}
    foreach ($property in @(
        $Value.PSObject.Properties |
            Where-Object { $_.MemberType -in @("NoteProperty", "Property", "AliasProperty", "ScriptProperty") } |
            Sort-Object Name
    )) {
        $ordered[$property.Name] = ConvertTo-InternV012CanonicalValue $property.Value
    }
    return [pscustomobject]$ordered
}

function ConvertTo-InternAuditJson {
    param(
        [Parameter(Mandatory = $true)]
        [object]$AuditModel
    )

    $stableModel = New-InternAuditModel `
        -InternEvents @($AuditModel.internEvents) `
        -EvidenceFacts @($AuditModel.evidenceFacts) `
        -Workstreams @($AuditModel.workstreams) `
        -Attributions @($AuditModel.attributions) `
        -SourceStatuses @($AuditModel.sourceStatuses) `
        -CutoffMetadata @($AuditModel.cutoffMetadata) `
        -GenerationId ([string]$AuditModel.generationId) `
        -GeneratedForDate ([string]$AuditModel.generatedForDate) `
        -PreviousGenerationId $AuditModel.previousGenerationId `
        -MarkdownSha256 ([string]$AuditModel.markdownSha256) `
        -GenerationHistory @($AuditModel.generationHistory)
    $canonical = ConvertTo-InternV012CanonicalValue $stableModel
    return ($canonical | ConvertTo-Json -Depth 64 -Compress)
}

function Add-InternV012MarkdownLine {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Text = ""
    )
    [void]$Lines.Add($Text)
}

function Add-InternV012EventBodies {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [object[]]$Items,
        [string]$Fallback
    )

    if (-not $Items -or @($Items).Count -eq 0) {
        Add-InternV012MarkdownLine $Lines $Fallback
        return
    }

    foreach ($item in @($Items | Sort-Object occurredAt, eventId)) {
        $event = $item.event
        $attribution = $item.attribution
        Add-InternV012MarkdownLine $Lines "<!-- intern-event:$($event.eventId) -->"
        $displaySource = [string]$event.sourceType
        if ($displaySource.StartsWith("feishu_", [StringComparison]::Ordinal)) {
            $displaySource = "feishu"
        }
        $metadata = @(
            "来源：$displaySource",
            "可信度：$($event.confidence)",
            "归属：$($attribution.actorKind)/$($attribution.role)"
        )
        if (@($attribution.secondaryTags).Count -gt 0) {
            $metadata += "标签：$(@($attribution.secondaryTags) -join ',')"
        }
        $reviewMarker = ""
        if ([bool]$attribution.needsHumanReview) {
            $reviewMarker = " [待人工确认]"
        }
        Add-InternV012MarkdownLine $Lines "- $($event.title)$reviewMarker（$($metadata -join '；')）"
        if (-not [string]::IsNullOrWhiteSpace([string]$event.details) -and
            -not [string]::Equals([string]$event.details, [string]$event.title, [StringComparison]::Ordinal)) {
            foreach ($detailLine in ([string]$event.details -split "`r?`n")) {
                if (-not [string]::IsNullOrWhiteSpace($detailLine)) {
                    Add-InternV012MarkdownLine $Lines "  - $detailLine"
                }
            }
        }
    }
}

function ConvertTo-InternDailyMarkdown {
    param(
        [Parameter(Mandatory = $true)]
        [object]$AuditModel,

        [object]$LegacySummary = $null,

        [object]$LegacySourceStatus = $null,

        [bool]$IncludeFeishuSummary = $true,

        [bool]$IncludeFeishuSourceStatus = $true
    )

    $stableModel = New-InternAuditModel `
        -InternEvents @($AuditModel.internEvents) `
        -EvidenceFacts @($AuditModel.evidenceFacts) `
        -Workstreams @($AuditModel.workstreams) `
        -Attributions @($AuditModel.attributions) `
        -SourceStatuses @($AuditModel.sourceStatuses) `
        -CutoffMetadata @($AuditModel.cutoffMetadata) `
        -GenerationId ([string]$AuditModel.generationId) `
        -GeneratedForDate ([string]$AuditModel.generatedForDate) `
        -PreviousGenerationId $AuditModel.previousGenerationId `
        -MarkdownSha256 ([string]$AuditModel.markdownSha256) `
        -GenerationHistory @($AuditModel.generationHistory)

    $eventById = @{}
    foreach ($event in @($stableModel.internEvents)) {
        $eventById[[string]$event.eventId] = $event
    }
    $renderItems = New-Object System.Collections.Generic.List[object]
    foreach ($attribution in @($stableModel.attributions | Sort-Object eventId, attributionId)) {
        $event = $eventById[[string]$attribution.eventId]
        if ([string]$event.validityState -cne "current" -or
            [string]$event.visibility -ceq "excluded" -or
            [string]$event.dedupState -ceq "duplicate" -or
            [string]$attribution.primarySection -ceq "audit_only") {
            continue
        }
        [void]$renderItems.Add([pscustomobject]@{
            eventId = [string]$event.eventId
            occurredAt = $(if ($null -eq $event.occurredAt) { "$($event.date)T00:00:00Z" } else { [string]$event.occurredAt })
            section = [string]$attribution.primarySection
            event = $event
            attribution = $attribution
        })
    }

    $bySection = @{}
    foreach ($section in @(
        "completed_work", "progress", "collaboration", "problem",
        "blocked", "evidence_only", "human_review", "audit_only"
    )) {
        $bySection[$section] = @(
            $renderItems.ToArray() |
                Where-Object { [string]$_.section -ceq $section } |
                Sort-Object occurredAt, eventId
        )
    }

    $feishuTypes = @(
        "feishu_manual",
        "feishu_communication",
        "feishu_polling",
        "feishu_event"
    )
    $feishuStatuses = @(
        $stableModel.sourceStatuses |
            Where-Object { $feishuTypes -ccontains [string]$_.sourceType }
    )
    $includeFeishuHumanDetails = (
        $feishuStatuses.Count -gt 0 -and
        @($feishuStatuses | Where-Object { [string]$_.status -cne "disabled" }).Count -gt 0
    )
    if ($null -ne $LegacySourceStatus) {
        $includeFeishuHumanDetails = $IncludeFeishuSourceStatus
    }

    $lines = New-Object System.Collections.Generic.List[string]
    Add-InternV012MarkdownLine $lines "<!-- intern-ledger-generation:$($stableModel.generationId) -->"

    if ($null -ne $LegacySummary) {
        Add-DailySummarySection $lines $LegacySummary $IncludeFeishuSummary
    } else {
        Add-InternV012MarkdownLine $lines "# 今日摘要"
    }
    $overview = "- 当前视图：完成 $(@($bySection.completed_work).Count) 项、推进 $(@($bySection.progress).Count) 项、沟通 $(@($bySection.collaboration).Count) 项、问题 $(@($bySection.problem).Count) 项、阻塞 $(@($bySection.blocked).Count) 项、仅有证据 $(@($bySection.evidence_only).Count) 项、待人工复核 $(@($bySection.human_review).Count) 项"
    Add-InternV012MarkdownLine $lines $overview
    if ($null -eq $LegacySummary -and $includeFeishuHumanDetails) {
        $feishuEventCount = @(
            $renderItems.ToArray() |
                Where-Object { $feishuTypes -ccontains [string]$_.event.sourceType }
        ).Count
        Add-InternV012MarkdownLine $lines "- 飞书安全摘要：$feishuEventCount 项。"
    }
    Add-InternV012MarkdownLine $lines

    Add-InternV012MarkdownLine $lines "# 今日完成工作"
    Add-InternV012MarkdownLine $lines "## 已完成"
    Add-InternV012EventBodies $lines $bySection.completed_work "- 暂无经验证的完成项。"
    Add-InternV012MarkdownLine $lines
    Add-InternV012MarkdownLine $lines "## 推进中"
    Add-InternV012EventBodies $lines $bySection.progress "- 暂无明确推进项。"
    Add-InternV012MarkdownLine $lines

    Add-InternV012MarkdownLine $lines "# 沟通与协作"
    Add-InternV012EventBodies $lines $bySection.collaboration "- 暂无进入正文的工程沟通摘要。"
    Add-InternV012MarkdownLine $lines

    Add-InternV012MarkdownLine $lines "# 遇到的问题"
    Add-InternV012MarkdownLine $lines "## 问题"
    Add-InternV012EventBodies $lines $bySection.problem "- 暂无明确问题记录。"
    Add-InternV012MarkdownLine $lines
    Add-InternV012MarkdownLine $lines "## 阻塞"
    Add-InternV012EventBodies $lines $bySection.blocked "- 暂无明确阻塞记录。"
    Add-InternV012MarkdownLine $lines

    $agentItems = @(
        $renderItems.ToArray() |
            Where-Object { [string]$_.attribution.actorKind -ceq "agent" }
    )
    Add-InternV012MarkdownLine $lines "# Agent解决部分"
    if ($agentItems.Count -eq 0) {
        Add-InternV012MarkdownLine $lines "- 暂无 Agent 归属事件；本节只汇总，不复制事件正文。"
    } else {
        $agentCompleted = @($agentItems | Where-Object { [string]$_.attribution.outcomeClass -ceq "completed" }).Count
        $agentProgress = @($agentItems | Where-Object { [string]$_.attribution.outcomeClass -ceq "progress" }).Count
        Add-InternV012MarkdownLine $lines "- Agent 归属事件 $($agentItems.Count) 项：完成 $agentCompleted 项、推进 $agentProgress 项；正文见各自主归属分区。"
    }
    Add-InternV012MarkdownLine $lines

    $humanItems = @(
        $renderItems.ToArray() |
            Where-Object {
                [string]$_.attribution.actorKind -ceq "human" -or
                [string]$_.attribution.role -in @("owner", "reviewer", "mentor", "peer")
            }
    )
    $reviewCount = @(
        $renderItems.ToArray() |
            Where-Object { [bool]$_.attribution.needsHumanReview }
    ).Count
    Add-InternV012MarkdownLine $lines "# 人工介入点"
    Add-InternV012MarkdownLine $lines "- 人工归属事件 $($humanItems.Count) 项；需要人工复核 $reviewCount 项；正文仅在主归属分区出现。"
    Add-InternV012MarkdownLine $lines

    Add-InternV012MarkdownLine $lines "# 失败原因"
    if (@($bySection.blocked).Count -eq 0 -and @($bySection.problem).Count -eq 0) {
        Add-InternV012MarkdownLine $lines "- 暂无足够证据确认失败原因。"
    } else {
        Add-InternV012MarkdownLine $lines "- 当前有 $(@($bySection.problem).Count) 项问题、$(@($bySection.blocked).Count) 项阻塞；原因与解决证据以事件 lineage 为准。"
    }
    Add-InternV012MarkdownLine $lines

    Add-InternV012MarkdownLine $lines "# 明日改进计划"
    Add-InternV012MarkdownLine $lines "- [待人工确认] 根据完成、推进、问题、阻塞和复核结果补充下一步。"
    Add-InternV012MarkdownLine $lines

    if ($null -ne $LegacySourceStatus) {
        Add-SourceStatusSection `
            -Lines $lines `
            -SourceStatus $LegacySourceStatus `
            -IncludeFeishuSources $IncludeFeishuSourceStatus `
            -CurrentViewEventCount $renderItems.Count
        Add-InternV012MarkdownLine $lines "## v0.12 审计状态"
    } else {
        Add-InternV012MarkdownLine $lines "# 数据源状态"
    }
    $humanStatuses = @(
        $stableModel.sourceStatuses |
            Where-Object {
                $includeFeishuHumanDetails -or
                -not ($feishuTypes -ccontains [string]$_.sourceType)
            } |
            Sort-Object sourceType, sourceInstanceId, sourceStatusId
    )
    if ($humanStatuses.Count -eq 0) {
        Add-InternV012MarkdownLine $lines "- 暂无数据源状态。"
    } else {
        foreach ($status in $humanStatuses) {
            Add-InternV012MarkdownLine $lines "- $($status.sourceType): $($status.status); observed $($status.recordsObserved), accepted $($status.recordsAccepted), rejected $($status.recordsRejected), withdrawn $($status.recordsWithdrawn)"
        }
    }
    Add-InternV012MarkdownLine $lines

    Add-InternV012MarkdownLine $lines "# 人工确认区"
    Add-InternV012MarkdownLine $lines "## 仅有证据"
    Add-InternV012EventBodies $lines $bySection.evidence_only "- 暂无仅有证据事件。"
    Add-InternV012MarkdownLine $lines
    Add-InternV012MarkdownLine $lines "## 待人工复核"
    Add-InternV012EventBodies $lines $bySection.human_review "- 暂无待人工复核事件。"
    Add-InternV012MarkdownLine $lines
    Add-InternV012MarkdownLine $lines "- [ ] 是否确认完成证据与阻塞解决关系"
    Add-InternV012MarkdownLine $lines "- [ ] 是否确认唯一主归属"
    Add-InternV012MarkdownLine $lines "- [ ] 是否删除无关内容"
    if ($null -ne $LegacySourceStatus -and
        [string]$LegacySourceStatus.feishuCommunicationStatus -ceq "missing_input") {
        Add-InternV012MarkdownLine $lines "- [ ] 今天是否有需要通过录入助手补充的飞书研发沟通"
    }

    return ($lines -join "`n")
}
