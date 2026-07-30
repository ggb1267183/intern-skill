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
        [bool]$IncludeFeishuSources = $true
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
    Add-Line $Lines "- Event pipeline: $($SourceStatus.eventsCollected) collected, $($SourceStatus.eventsAfterDedup) after dedup, $($SourceStatus.duplicatesCollapsed) duplicates collapsed, $($SourceStatus.dedupKeyCollisions) key collisions"
}
