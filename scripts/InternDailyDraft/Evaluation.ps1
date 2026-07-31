function Get-DefaultFilters {
    param([object]$Config)

    $defaultInclude = @(
        "接口",
        "测试",
        "PR",
        "GitHub Actions",
        "Codex",
        "intern-skill",
        "kernel",
        "demo",
        "bench",
        "构建"
    )
    $defaultProjectKeywords = @(
        "intern-skill"
    )
    $defaultExclude = @(
        "网络排查",
        "VPN",
        "代理",
        "DNS",
        "无关项目",
        "工具内部日志"
    )

    $filters = $null
    if ($Config.PSObject.Properties.Name -contains "filters") {
        $filters = $Config.filters
    }

    [pscustomobject]@{
        includeKeywords = Get-ConfigStringArray $filters "includeKeywords" $defaultInclude
        projectKeywords = Get-ConfigStringArray $filters "projectKeywords" $defaultProjectKeywords
        excludeKeywords = Get-ConfigStringArray $filters "excludeKeywords" $defaultExclude
    }
}

function Get-InternFeishuPresentationPolicy {
    param([object]$Config)

    $manualNotesConfig = $null
    $manualCommunicationConfig = $null
    $readOnlyCollectionConfig = $null
    $eventReceiverConfig = $null
    if ($null -ne $Config) {
        if ($Config.PSObject.Properties.Name -contains "feishu") {
            $manualNotesConfig = $Config.feishu
        }
        if ($Config.PSObject.Properties.Name -contains "feishuCommunication") {
            $manualCommunicationConfig = $Config.feishuCommunication
        }
        if ($Config.PSObject.Properties.Name -contains "feishuReadOnlyCollection") {
            $readOnlyCollectionConfig = $Config.feishuReadOnlyCollection
        }
        if ($Config.PSObject.Properties.Name -contains "feishuEventReceiver") {
            $eventReceiverConfig = $Config.feishuEventReceiver
        }
    }

    $sourceEnabled = [ordered]@{
        manualNotes = (Get-ConfigBool $manualNotesConfig "enabled" $false)
        manualCommunication = (Get-ConfigBool $manualCommunicationConfig "enabled" $false)
        readOnlyCollection = (Get-ConfigBool $readOnlyCollectionConfig "enabled" $false)
        eventReceiver = (Get-ConfigBool $eventReceiverConfig "enabled" $false)
    }
    $includeFeishuDetails = (
        $sourceEnabled.manualNotes -or
        $sourceEnabled.manualCommunication -or
        $sourceEnabled.readOnlyCollection -or
        $sourceEnabled.eventReceiver
    )

    return [pscustomobject]@{
        includeHumanSummary = [bool]$includeFeishuDetails
        includeHumanSourceStatus = [bool]$includeFeishuDetails
        sourceStates = [pscustomobject]@{
            manualNotes = $(if ($sourceEnabled.manualNotes) { "enabled" } else { "disabled" })
            manualCommunication = $(if ($sourceEnabled.manualCommunication) { "enabled" } else { "disabled" })
            readOnlyCollection = $(if ($sourceEnabled.readOnlyCollection) { "enabled" } else { "disabled" })
            eventReceiver = $(if ($sourceEnabled.eventReceiver) { "enabled" } else { "disabled" })
        }
    }
}

function Get-KeywordMatches {
    param(
        [string]$Text,
        [object[]]$Keywords,
        [int]$Limit = 6
    )

    $matches = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text) -or -not $Keywords) {
        return @()
    }

    foreach ($keyword in $Keywords) {
        $value = [string]$keyword
        if ([string]::IsNullOrWhiteSpace($value)) {
            continue
        }
        if ($Text.IndexOf($value, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and -not $matches.Contains($value)) {
            [void]$matches.Add($value)
        }
        if ($matches.Count -ge $Limit) {
            break
        }
    }
    return @($matches.ToArray())
}

function Test-KeywordMatch {
    param(
        [string]$Text,
        [object[]]$Keywords
    )

    if ([string]::IsNullOrWhiteSpace($Text) -or -not $Keywords) {
        return $false
    }

    foreach ($keyword in $Keywords) {
        $value = [string]$keyword
        if (-not [string]::IsNullOrWhiteSpace($value) -and
            $Text.IndexOf($value, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            return $true
        }
    }
    return $false
}

function Get-EventRelevance {
    param(
        [string]$Text,
        [string]$ArtifactType = "unknown"
    )

    $lowSignals = @("网络排查", "VPN", "代理", "DNS", "连接超时", "reconnecting", "浏览器代理", "Steam", "个人网络")
    $highSignals = @("接口", "测试", "PR", "GitHub Actions", "代码", "文档", "src/", "include/", "tests/", "demo", "bench") + @($script:InternIncludeKeywords) + @($script:InternProjectKeywords)
    $mediumSignals = @("学习", "技术讨论", "工具调试", "排查", "配置", "构建")

    $hasLow = Test-KeywordMatch $Text $lowSignals
    $hasHigh = Test-KeywordMatch $Text $highSignals
    $hasMedium = Test-KeywordMatch $Text $mediumSignals
    $hasStrongHigh = Test-KeywordMatch $Text (@("src/", "include/", "tests/", "Commit:", "Changed files") + @($script:InternProjectKeywords))

    if ($hasLow -and -not $hasStrongHigh -and $ArtifactType -notin @("source_code", "test", "demo", "bench", "document")) {
        return "low"
    }
    if ($ArtifactType -in @("source_code", "test", "demo", "bench", "document") -or $hasHigh) {
        return "high"
    }
    if ($ArtifactType -eq "config" -or $hasMedium) {
        return "medium"
    }
    if ($hasLow) {
        return "low"
    }
    return "medium"
}

function Get-EventCategory {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "general"
    }
    if (Test-KeywordMatch $Text @("GitHub Actions", "CI")) { return "CI" }
    if (Test-KeywordMatch $Text @("PR", "review")) { return "PR" }
    if (Test-KeywordMatch $Text @("接口")) { return "interface" }
    if (Test-KeywordMatch $Text @("测试", "bench")) { return "test" }
    if (Test-KeywordMatch $Text @("Codex", "intern-skill")) { return "skill" }
    if (Test-KeywordMatch $Text @("构建", "kernel", "demo", "bench", "src/", "include/")) { return "code" }
    if (Test-KeywordMatch $Text @("问题", "失败", "error", "fail", "blocker")) { return "issue" }
    return "general"
}

function Get-DefaultConfidence {
    param(
        [string]$Source,
        [string]$Evidence = ""
    )

    $text = "$Source`n$Evidence"
    if (Test-KeywordMatch $text @("git", "commit", "PR review", "CI", "GitHub Actions", "file modified")) {
        return "high"
    }
    if (Test-KeywordMatch $text @("codex", "feishu", "manual")) {
        return "medium"
    }
    return "low"
}

function Get-EventFilterText {
    param([object]$Event)
    return @(
        (Get-InternEvaluationProperty $Event "title" ""),
        (Get-InternEvaluationProperty $Event "details" ""),
        (Get-InternEvaluationProperty $Event "evidence" ""),
        (Get-InternEvaluationProperty $Event "category" ""),
        (Get-InternEvaluationProperty $Event "artifactType" ""),
        (Get-InternEvaluationProperty $Event "relevance" "")
    ) -join "`n"
}

function Resolve-InternEventFilterPolicy {
    param(
        [object]$Event,
        [object]$Filters
    )

    $reportDisposition = "standard"
    if ($Event.PSObject.Properties.Name -contains "reportDisposition" -and
        -not [string]::IsNullOrWhiteSpace([string]$Event.reportDisposition)) {
        $reportDisposition = [string]$Event.reportDisposition
    }
    if ($reportDisposition -eq "review_only") {
        return [pscustomobject]@{
            include = $false
            needsHumanReview = $true
            visibility = "review_only"
            reasonCode = "report_disposition_review_only"
        }
    }
    if ($reportDisposition -eq "communication") {
        return [pscustomobject]@{
            include = $true
            needsHumanReview = [bool]$Event.needsHumanReview
            visibility = "eligible"
            reasonCode = "report_disposition_communication"
        }
    }

    $text = Get-EventFilterText $Event
    $includeMatch = Test-KeywordMatch $text $Filters.includeKeywords
    $excludeMatch = Test-KeywordMatch $text $Filters.excludeKeywords

    if ($excludeMatch) {
        return [pscustomobject]@{
            include = $false
            needsHumanReview = $false
            visibility = "excluded"
            reasonCode = "exclude_keyword"
        }
    }
    if ($Event.relevance -eq "low") {
        return [pscustomobject]@{
            include = $false
            needsHumanReview = $true
            visibility = "review_only"
            reasonCode = "low_relevance"
        }
    }
    if ($includeMatch -or $Event.relevance -eq "high") {
        return [pscustomobject]@{
            include = $true
            needsHumanReview = [bool]($Event.needsHumanReview -or $Event.confidence -eq "low")
            visibility = "eligible"
            reasonCode = $(if ($includeMatch) { "include_keyword" } else { "high_relevance" })
        }
    }
    return [pscustomobject]@{
        include = $false
        needsHumanReview = $true
        visibility = "review_only"
        reasonCode = "no_include_match"
    }
}

function Set-EventFilterState {
    param(
        [object[]]$Events,
        [object]$Filters
    )

    foreach ($event in $Events) {
        $decision = Resolve-InternEventFilterPolicy $event $Filters
        $event.include = [bool]$decision.include
        $event.needsHumanReview = [bool]$decision.needsHumanReview
        $event | Add-Member -NotePropertyName visibility -NotePropertyValue ([string]$decision.visibility) -Force
        $event | Add-Member -NotePropertyName reasonCode -NotePropertyValue ([string]$decision.reasonCode) -Force
    }
    return @($Events)
}

function Test-ProblemEvent {
    param([object]$Event)
    if ((ConvertTo-DedupIdentity ([string]$Event.artifactType)) -eq "communication") {
        return $false
    }
    $text = Get-EventFilterText $Event
    return ($Event.category -eq "issue" -or (Test-KeywordMatch $text @("问题", "失败", "error", "fail", "blocker")))
}

function Get-LightweightDailySummary {
    param(
        [object[]]$Events,
        [int]$MaxItems = 3,
        [object]$SourceStatus = $null
    )

    if ($MaxItems -lt 1) {
        $MaxItems = 3
    }

    $filteredEvents = @($Events)
    $includedEvents = @($filteredEvents | Where-Object { $_.include })
    $standardIncludedEvents = @($includedEvents | Where-Object {
        -not ($_.PSObject.Properties.Name -contains "reportDisposition") -or
        [string]::IsNullOrWhiteSpace([string]$_.reportDisposition) -or
        $_.reportDisposition -eq "standard"
    })
    $communicationEvents = @($includedEvents | Where-Object {
        $_.artifactType -eq "communication" -and $_.reportDisposition -eq "communication"
    })
    $problemEvents = @($standardIncludedEvents | Where-Object { Test-ProblemEvent $_ })
    $completedEvents = @($standardIncludedEvents | Where-Object { -not (Test-ProblemEvent $_) })
    $reviewEvents = @($filteredEvents | Where-Object {
        $_.needsHumanReview -or
        ($_.PSObject.Properties.Name -contains "reportDisposition" -and $_.reportDisposition -eq "review_only")
    })
    $focusCommunicationEvents = @($communicationEvents | Where-Object {
        -not ($_.PSObject.Properties.Name -contains "summaryOrigin") -or
        [string]$_.summaryOrigin -cne "model"
    })
    $focusEvents = @($completedEvents + $focusCommunicationEvents)

    $rankedEvents = New-Object System.Collections.Generic.List[object]
    foreach ($event in $focusEvents) {
        $relevanceRank = switch ([string]$event.relevance) {
            "high" { 0 }
            "medium" { 1 }
            "low" { 2 }
            default { 3 }
        }
        $confidenceRank = switch ([string]$event.confidence) {
            "high" { 0 }
            "medium" { 1 }
            "low" { 2 }
            default { 3 }
        }
        $sourceRank = switch ([string]$event.source) {
            "git" { 0 }
            "feishu" { 1 }
            "codex" { 2 }
            default { 3 }
        }
        $stableKey = ""
        if ($event.PSObject.Properties.Name -contains "eventKey") {
            $stableKey = ConvertTo-DedupIdentity ([string]$event.eventKey)
        }
        if ([string]::IsNullOrWhiteSpace($stableKey)) {
            $stableKey = Get-StableEventHash "$($event.source)`n$($event.actor)`n$($event.title)`n$($event.evidence)"
        }
        [void]$rankedEvents.Add([pscustomobject]@{
            event = $event
            relevanceRank = $relevanceRank
            confidenceRank = $confidenceRank
            sourceRank = $sourceRank
            stableKey = $stableKey
        })
    }

    $focusTitles = New-Object System.Collections.Generic.List[string]
    $seenTitles = @{}
    $orderedEvents = @($rankedEvents | Sort-Object relevanceRank, confidenceRank, sourceRank, stableKey)
    foreach ($item in $orderedEvents) {
        $title = [string]$item.event.title
        $titleIdentity = ConvertTo-DedupIdentity $title
        if ([string]::IsNullOrWhiteSpace($titleIdentity) -or $seenTitles.ContainsKey($titleIdentity)) {
            continue
        }
        $seenTitles[$titleIdentity] = $true
        [void]$focusTitles.Add($title)
        if ($focusTitles.Count -ge $MaxItems) {
            break
        }
    }

    $duplicatesCollapsed = 0
    if ($null -ne $SourceStatus) {
        $duplicatesCollapsed = [int]$SourceStatus.duplicatesCollapsed
    }

    return [pscustomobject]@{
        focusTitles = @($focusTitles.ToArray())
        gitCount = @($includedEvents | Where-Object { $_.source -eq "git" }).Count
        codexCount = @($includedEvents | Where-Object { $_.source -eq "codex" }).Count
        manualCount = @($includedEvents | Where-Object { $_.source -eq "feishu" -and $_.artifactType -ne "communication" }).Count
        feishuCommunicationCount = $communicationEvents.Count
        problemCount = $problemEvents.Count
        reviewCount = $reviewEvents.Count
        duplicatesCollapsed = $duplicatesCollapsed
    }
}

function Get-InternEvaluationDefaultPolicy {
    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        policyId = "intern-skill.v0.12.evaluation"
        policyVersion = "1"
        filterPrecedence = @(
            "report_disposition",
            "exclude_keyword",
            "low_relevance",
            "include_or_high_relevance",
            "default_review"
        )
        evaluationPrecedence = @(
            "safety_or_lifecycle_invalid",
            "source_contract",
            "exclude_keyword",
            "claim_kind",
            "relevance_and_confidence",
            "review_decision"
        )
        outcomeClasses = @(
            "completed",
            "progress",
            "problem_discovered",
            "blocked",
            "evidence_only"
        )
        completionEvidenceKinds = @(
            "acceptance_result",
            "artifact_result",
            "deployment_result",
            "task_result",
            "test_result"
        )
        insufficientCompletionSignals = @(
            "agent_test_pass_claim",
            "codex_task_complete",
            "feishu_outcome_confirmed",
            "git_commit",
            "model_completion_claim",
            "natural_language_completed",
            "workspace_change"
        )
        modelCandidateMaximumClaim = "evidence_only"
        lowRelevanceDisposition = "review_only"
        deterministicSummaryMode = "safe_title_only"
        requiresLinkedEvidenceForCompleted = $true
        preserveAuditEvents = $true
        excludedEntersHumanReview = $false
        automaticCrossSourceMerge = $false
        titleSimilarityCanMerge = $false
        currentEventAttributionCardinality = "exactly_one"
        preserveLegacyEventKey = $true
        allFeishuDisabledMarkdown = "hide_zero_value_noise"
        allFeishuDisabledAudit = "record_each_source_disabled"
    }
}

function Get-InternEvaluationProperty {
    param(
        [object]$InputObject,
        [string]$Name,
        [object]$DefaultValue = $null
    )

    if ($null -ne $InputObject -and
        $InputObject.PSObject.Properties.Name -contains $Name) {
        return $InputObject.$Name
    }
    return $DefaultValue
}

function Test-InternEvaluationExactArray {
    param(
        [object[]]$Actual,
        [string[]]$Expected
    )

    $actualArray = @($Actual)
    if ($actualArray.Count -ne $Expected.Count) {
        return $false
    }
    for ($index = 0; $index -lt $Expected.Count; $index++) {
        if (-not [string]::Equals(
                [string]$actualArray[$index],
                [string]$Expected[$index],
                [StringComparison]::Ordinal
            )) {
            return $false
        }
    }
    return $true
}

function Test-InternEvaluationPolicy {
    param([object]$Policy)

    if ($null -eq $Policy) {
        return $false
    }

    $expected = Get-InternEvaluationDefaultPolicy
    foreach ($name in @(
        "schemaVersion",
        "policyVersion",
        "modelCandidateMaximumClaim",
        "lowRelevanceDisposition",
        "deterministicSummaryMode",
        "currentEventAttributionCardinality",
        "allFeishuDisabledMarkdown",
        "allFeishuDisabledAudit"
    )) {
        if (-not [string]::Equals(
                [string](Get-InternEvaluationProperty $Policy $name ""),
                [string]$expected.$name,
                [StringComparison]::Ordinal
            )) {
            return $false
        }
    }

    foreach ($name in @(
        "requiresLinkedEvidenceForCompleted",
        "preserveAuditEvents",
        "excludedEntersHumanReview",
        "automaticCrossSourceMerge",
        "titleSimilarityCanMerge",
        "preserveLegacyEventKey"
    )) {
        $actualValue = Get-InternEvaluationProperty $Policy $name $null
        if ($actualValue -isnot [bool] -or
            [bool]$actualValue -ne [bool]$expected.$name) {
            return $false
        }
    }

    foreach ($name in @(
        "filterPrecedence",
        "evaluationPrecedence",
        "outcomeClasses",
        "completionEvidenceKinds",
        "insufficientCompletionSignals"
    )) {
        if (-not (Test-InternEvaluationExactArray `
                -Actual @(Get-InternEvaluationProperty $Policy $name @()) `
                -Expected @($expected.$name))) {
            return $false
        }
    }

    $policyId = [string](Get-InternEvaluationProperty $Policy "policyId" "")
    return (
        -not [string]::IsNullOrWhiteSpace($policyId) -and
        $policyId.Length -le 128 -and
        $policyId -cmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$'
    )
}

function ConvertTo-InternEvaluationIdentity {
    param([object]$Value)

    if ($null -eq $Value) {
        return ""
    }
    return ([string]$Value).Trim().ToLowerInvariant()
}

function Test-InternEvaluationSafeEvent {
    param([object]$Event)

    if ($null -eq $Event) {
        return $false
    }
    $contentSafety = Get-InternEvaluationProperty $Event "contentSafety" $null
    $sanitized = Get-InternEvaluationProperty $contentSafety "sanitized" $null
    $containsRawPrivateContent = Get-InternEvaluationProperty $contentSafety "containsRawPrivateContent" $null
    if ($null -eq $contentSafety -or
        $sanitized -isnot [bool] -or
        $containsRawPrivateContent -isnot [bool] -or
        -not [bool]$sanitized -or
        [bool]$containsRawPrivateContent) {
        return $false
    }

    $title = [string](Get-InternEvaluationProperty $Event "title" "")
    return (
        -not [string]::IsNullOrWhiteSpace($title) -and
        $title.Length -le 200 -and
        $title.IndexOf("`r", [StringComparison]::Ordinal) -lt 0 -and
        $title.IndexOf("`n", [StringComparison]::Ordinal) -lt 0
    )
}

function Get-InternEvaluationEvidenceProfile {
    param(
        [object]$Event,
        [object[]]$EvidenceFacts = @()
    )

    $referenceKinds = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
    $hasProgress = $false
    $hasWorkspaceSnapshot = $false
    foreach ($reference in @(Get-InternEvaluationProperty $Event "evidenceRefs" @())) {
        $evidenceId = [string](Get-InternEvaluationProperty $reference "evidenceId" "")
        $kind = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $reference "kind" "")
        if (-not [string]::IsNullOrWhiteSpace($evidenceId) -and
            -not $referenceKinds.ContainsKey($evidenceId)) {
            $referenceKinds.Add($evidenceId, $kind)
        }
        if ($kind -eq "workspace_change") {
            $hasWorkspaceSnapshot = $true
        }
    }

    $hasCompletion = $false
    $hasProblem = $false
    $hasBlocker = $false
    $hasUnverifiedCompletion = $false
    $hasModelCandidate = $false
    $hasModelCompletionClaim = $false
    $hasAgentTestPassClaim = $false
    $hasInvalidFact = $false
    $hasFeishuConfirmedOutcome = $false

    foreach ($fact in @($EvidenceFacts)) {
        if ($null -eq $fact) {
            $hasInvalidFact = $true
            continue
        }
        $kind = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $fact "kind" "")
        $status = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $fact "status" "")
        $verification = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $fact "verification" "asserted")
        $origin = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $fact "origin" "source")
        $evidenceId = [string](Get-InternEvaluationProperty $fact "evidenceId" "")
        $isLinked = (
            -not [string]::IsNullOrWhiteSpace($evidenceId) -and
            $referenceKinds.ContainsKey($evidenceId)
        )
        $linkedKind = if ($isLinked) { [string]$referenceKinds[$evidenceId] } else { "" }
        $compatibleReferenceKinds = switch ($kind) {
            "test_result" { @("test_result"); break }
            "commit" { @("commit"); break }
            "workspace_change" { @("workspace_change"); break }
            "implementation_change" { @("workspace_change"); break }
            "communication_outcome" { @("manual_note", "message_candidate", "source_record"); break }
            "acceptance_result" { @("manual_note", "source_record", "test_result"); break }
            "artifact_result" { @("manual_note", "source_record", "test_result"); break }
            "deployment_result" { @("manual_note", "source_record", "test_result"); break }
            "task_result" { @("manual_note", "source_record", "test_result"); break }
            "problem" { @("manual_note", "source_record", "test_result"); break }
            "blocker" { @("manual_note", "source_record", "test_result"); break }
            "review_activity" { @("manual_note", "message_candidate", "session", "source_record"); break }
            "task_activity" { @("manual_note", "message_candidate", "session", "source_record"); break }
            "completion_claim" { @("manual_note", "message_candidate", "session", "source_record"); break }
            default { @(); break }
        }
        $hasCompatibleLink = (
            $isLinked -and
            $compatibleReferenceKinds -contains $linkedKind
        )
        $isVerified = $verification -eq "verified"

        if ($origin -eq "model") {
            $hasModelCandidate = $true
        }
        if ($kind -eq "communication_outcome" -and $status -eq "confirmed") {
            $hasFeishuConfirmedOutcome = $true
        }

        $isSuccessfulCompletionFact = (
            $kind -in @(
                "acceptance_result",
                "artifact_result",
                "deployment_result",
                "task_result",
                "test_result"
            ) -and
            $status -in @("accepted", "passed", "succeeded")
        )
        if ($isSuccessfulCompletionFact) {
            if ($isVerified -and $hasCompatibleLink) {
                $hasCompletion = $true
            } else {
                $hasUnverifiedCompletion = $true
                if ($origin -eq "model") {
                    $hasModelCompletionClaim = $true
                }
                if ($origin -eq "agent" -and $kind -eq "test_result") {
                    $hasAgentTestPassClaim = $true
                }
                if ($isVerified -and -not $hasCompatibleLink) {
                    $hasInvalidFact = $true
                }
            }
            continue
        }

        if ($kind -eq "completion_claim") {
            $hasUnverifiedCompletion = $true
            if ($origin -eq "model") {
                $hasModelCompletionClaim = $true
            }
            continue
        }

        if ($isVerified -and $hasCompatibleLink) {
            if (($kind -eq "test_result" -and $status -eq "failed") -or
                ($kind -eq "problem" -and $status -in @("failed", "observed"))) {
                $hasProblem = $true
                continue
            }
            if ($kind -eq "blocker" -and $status -eq "active") {
                $hasBlocker = $true
                continue
            }
            if (($kind -eq "commit" -and $status -eq "recorded") -or
                ($kind -eq "implementation_change" -and $status -eq "changed") -or
                ($kind -in @("review_activity", "task_activity") -and
                    $status -in @("changed", "progressed", "recorded"))) {
                $hasProgress = $true
                continue
            }
        } elseif ($isVerified -and -not $hasCompatibleLink) {
            $hasInvalidFact = $true
        }
    }

    $sourceType = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "sourceType" (
            Get-InternEvaluationProperty $Event "source" ""
        )
    )
    $category = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $Event "category" "")
    $artifactType = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $Event "artifactType" "")
    $summaryOrigin = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "summaryOrigin" (
            Get-InternEvaluationProperty $Event "candidateOrigin" (
                Get-InternEvaluationProperty $Event "evidenceOrigin" ""
            )
        )
    )
    $actor = ConvertTo-InternEvaluationIdentity (Get-InternEvaluationProperty $Event "actor" "")
    $text = @(
        [string](Get-InternEvaluationProperty $Event "title" ""),
        [string](Get-InternEvaluationProperty $Event "details" "")
    ) -join "`n"

    $isCodexTaskComplete = (
        $sourceType -eq "codex" -and
        ($category -in @("task_complete", "completion_claim") -or
            $artifactType -in @("task_complete", "completion_claim"))
    )
    if ($isCodexTaskComplete) {
        $hasUnverifiedCompletion = $true
    }
    if ($summaryOrigin -eq "model") {
        $hasModelCandidate = $true
    }

    $hasNaturalLanguageCompletion = [regex]::IsMatch(
        $text,
        '(?:已完成|完成了|完成任务|task[_ ]complete|\bcompleted\b|\bfinished\b)',
        [Text.RegularExpressions.RegexOptions]::IgnoreCase -bor
            [Text.RegularExpressions.RegexOptions]::CultureInvariant
    )
    if ($hasNaturalLanguageCompletion -and -not $hasCompletion) {
        $hasUnverifiedCompletion = $true
    }

    $isAgentTestPassClaim = (
        $actor -eq "agent" -and
        ($category -in @("agent_test_pass_claim", "test_claim") -or
            $artifactType -in @("agent_test_pass_claim", "test_claim"))
    )
    if ($isAgentTestPassClaim -and -not $hasCompletion) {
        $hasAgentTestPassClaim = $true
        $hasUnverifiedCompletion = $true
    }

    return [pscustomobject][ordered]@{
        hasCompletion = [bool]$hasCompletion
        hasProgress = [bool]$hasProgress
        hasWorkspaceSnapshot = [bool]$hasWorkspaceSnapshot
        hasProblem = [bool]$hasProblem
        hasBlocker = [bool]$hasBlocker
        hasUnverifiedCompletion = [bool]$hasUnverifiedCompletion
        hasModelCandidate = [bool]$hasModelCandidate
        hasModelCompletionClaim = [bool]$hasModelCompletionClaim
        hasAgentTestPassClaim = [bool]$hasAgentTestPassClaim
        hasInvalidFact = [bool]$hasInvalidFact
        hasFeishuConfirmedOutcome = [bool]$hasFeishuConfirmedOutcome
        isCodexTaskComplete = [bool]$isCodexTaskComplete
        hasNaturalLanguageCompletion = [bool]$hasNaturalLanguageCompletion
    }
}

function Resolve-InternEventClaimKind {
    param(
        [object]$Event,
        [object]$EvidenceProfile,
        [string]$ReportDisposition = "standard",
        [bool]$IsPolicyExcluded = $false,
        [bool]$IsLifecycleWithheld = $false
    )

    if ($IsLifecycleWithheld) {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "lifecycle_withheld"
            hasConflict = $false
        }
    }
    if ($IsPolicyExcluded) {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "policy_excluded"
            hasConflict = $false
        }
    }
    if ($ReportDisposition -eq "communication") {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "communication_contract"
            hasConflict = $false
        }
    }
    if ([bool]$EvidenceProfile.hasModelCandidate) {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "model_candidate_maximum"
            hasConflict = $false
        }
    }

    $strongClaimCount = 0
    foreach ($value in @(
        [bool]$EvidenceProfile.hasCompletion,
        [bool]$EvidenceProfile.hasProblem,
        [bool]$EvidenceProfile.hasBlocker
    )) {
        if ($value) {
            $strongClaimCount++
        }
    }
    if ($strongClaimCount -gt 1) {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "conflicting_claim_evidence"
            hasConflict = $true
        }
    }
    if ([bool]$EvidenceProfile.hasBlocker) {
        return [pscustomobject]@{
            claimKind = "blocked"
            reasonCode = "verified_active_blocker"
            hasConflict = $false
        }
    }
    if ([bool]$EvidenceProfile.hasProblem) {
        return [pscustomobject]@{
            claimKind = "problem_discovered"
            reasonCode = "verified_problem_evidence"
            hasConflict = $false
        }
    }
    if ([bool]$EvidenceProfile.hasCompletion) {
        return [pscustomobject]@{
            claimKind = "completed"
            reasonCode = "verified_completion_evidence"
            hasConflict = $false
        }
    }
    if ([bool]$EvidenceProfile.hasProgress) {
        return [pscustomobject]@{
            claimKind = "progress"
            reasonCode = "progress_evidence"
            hasConflict = $false
        }
    }
    if ([bool]$EvidenceProfile.hasWorkspaceSnapshot) {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "workspace_snapshot_unverified"
            hasConflict = $false
        }
    }
    if ([bool]$EvidenceProfile.hasUnverifiedCompletion) {
        return [pscustomobject]@{
            claimKind = "evidence_only"
            reasonCode = "insufficient_completion_evidence"
            hasConflict = $false
        }
    }
    return [pscustomobject]@{
        claimKind = "evidence_only"
        reasonCode = "context_only"
        hasConflict = $false
    }
}

function Add-InternEvaluationReason {
    param(
        [System.Collections.Generic.List[string]]$Reasons,
        [string]$Reason
    )

    if (-not [string]::IsNullOrWhiteSpace($Reason) -and
        -not $Reasons.Contains($Reason)) {
        [void]$Reasons.Add($Reason)
    }
}

function Resolve-InternEventEvaluation {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Event,

        [object[]]$EvidenceFacts = @(),

        [object]$Filters = $null,

        [object]$Policy = $null
    )

    if ($null -eq $Policy) {
        $Policy = Get-InternEvaluationDefaultPolicy
    }
    if (-not (Test-InternEvaluationPolicy $Policy)) {
        throw "Evaluation policy is invalid."
    }

    $eventId = [string](Get-InternEvaluationProperty $Event "eventId" "")
    if ([string]::IsNullOrWhiteSpace($eventId)) {
        throw "Evaluation event identity is invalid."
    }

    $rawConfidence = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "confidence" "unknown"
    )
    $confidence = if ($rawConfidence -in @("high", "medium", "low")) {
        $rawConfidence
    } else {
        "low"
    }
    $rawRelevance = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "relevance" "unknown"
    )
    $relevance = if ($rawRelevance -in @("high", "medium", "low")) {
        $rawRelevance
    } else {
        "unknown"
    }
    $reportDisposition = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "reportDisposition" "standard"
    )
    if ($reportDisposition -notin @("standard", "communication", "review_only")) {
        $reportDisposition = "review_only"
    }

    $profile = Get-InternEvaluationEvidenceProfile $Event $EvidenceFacts
    if ($profile.hasModelCandidate) {
        $confidence = "low"
    }

    $isSafe = Test-InternEvaluationSafeEvent $Event
    $validityState = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "validityState" ""
    )
    $dedupState = ConvertTo-InternEvaluationIdentity (
        Get-InternEvaluationProperty $Event "dedupState" "unique"
    )
    $eventReasonCodes = @(
        Get-InternEvaluationProperty $Event "reasonCodes" @() |
            ForEach-Object { ConvertTo-InternEvaluationIdentity $_ }
    )
    $isNotObservedCurrentGeneration = (
        $eventReasonCodes -contains "not_observed_current_generation"
    )
    $isLifecycleWithheld = (
        -not $isSafe -or
        $validityState -ne "current" -or
        $dedupState -eq "duplicate" -or
        $isNotObservedCurrentGeneration
    )

    $filterText = Get-EventFilterText $Event
    $includeKeywords = @()
    $excludeKeywords = @()
    if ($null -ne $Filters) {
        $includeKeywords = @(Get-InternEvaluationProperty $Filters "includeKeywords" @())
        $excludeKeywords = @(Get-InternEvaluationProperty $Filters "excludeKeywords" @())
    }
    $includeMatch = Test-KeywordMatch $filterText $includeKeywords
    $excludeMatch = Test-KeywordMatch $filterText $excludeKeywords

    $visibility = "review_only"
    $visibilityReasonCode = "no_include_match"
    $isPolicyExcluded = $false
    if (-not $isSafe) {
        $visibility = "excluded"
        $visibilityReasonCode = "unsafe_event"
    } elseif ($validityState -ne "current") {
        $visibility = "excluded"
        $visibilityReasonCode = "lifecycle_not_current"
    } elseif ($isNotObservedCurrentGeneration) {
        $visibility = "excluded"
        $visibilityReasonCode = "not_observed_current_generation"
    } elseif ($dedupState -eq "duplicate") {
        $visibility = "excluded"
        $visibilityReasonCode = "exact_duplicate"
    } elseif ($reportDisposition -eq "communication") {
        $visibility = "eligible"
        $visibilityReasonCode = "report_disposition_communication"
    } elseif ($reportDisposition -eq "review_only") {
        $visibility = "review_only"
        $visibilityReasonCode = "report_disposition_review_only"
    } elseif ($excludeMatch) {
        $visibility = "excluded"
        $visibilityReasonCode = "exclude_keyword"
        $isPolicyExcluded = $true
    } elseif ($dedupState -eq "collision") {
        $visibility = "review_only"
        $visibilityReasonCode = "dedup_key_collision"
    } elseif ($relevance -eq "low") {
        $visibility = "review_only"
        $visibilityReasonCode = "low_relevance"
    } elseif ($includeMatch) {
        $visibility = "eligible"
        $visibilityReasonCode = "include_keyword"
    } elseif ($relevance -eq "high") {
        $visibility = "eligible"
        $visibilityReasonCode = "high_relevance"
    }

    $claim = Resolve-InternEventClaimKind `
        -Event $Event `
        -EvidenceProfile $profile `
        -ReportDisposition $reportDisposition `
        -IsPolicyExcluded $isPolicyExcluded `
        -IsLifecycleWithheld $isLifecycleWithheld

    $reviewReasons = New-Object System.Collections.Generic.List[string]
    if (-not $isLifecycleWithheld -and -not $isPolicyExcluded) {
        if ($reportDisposition -eq "review_only") {
            Add-InternEvaluationReason $reviewReasons "report_disposition_review_only"
        }
        if ($dedupState -eq "collision") {
            Add-InternEvaluationReason $reviewReasons "dedup_key_collision"
        }
        if ($visibilityReasonCode -eq "low_relevance") {
            Add-InternEvaluationReason $reviewReasons "low_relevance"
        }
        if ($visibilityReasonCode -eq "no_include_match") {
            Add-InternEvaluationReason $reviewReasons "no_include_match"
        }
        if ($profile.hasModelCandidate) {
            Add-InternEvaluationReason $reviewReasons "model_candidate"
        }
        if ($profile.hasModelCompletionClaim) {
            Add-InternEvaluationReason $reviewReasons "model_completion_claim"
        }
        if ($profile.isCodexTaskComplete) {
            Add-InternEvaluationReason $reviewReasons "codex_task_complete_unverified"
        }
        if ($profile.hasAgentTestPassClaim) {
            Add-InternEvaluationReason $reviewReasons "agent_test_pass_claim_unverified"
        }
        if ($profile.hasNaturalLanguageCompletion -and -not $profile.hasCompletion) {
            Add-InternEvaluationReason $reviewReasons "natural_language_completion_unverified"
        }
        if ($profile.hasUnverifiedCompletion -and
            -not $profile.hasModelCompletionClaim -and
            -not $profile.isCodexTaskComplete -and
            -not $profile.hasAgentTestPassClaim -and
            -not $profile.hasNaturalLanguageCompletion) {
            Add-InternEvaluationReason $reviewReasons "completion_evidence_unverified"
        }
        if ($profile.hasInvalidFact) {
            Add-InternEvaluationReason $reviewReasons "evidence_fact_unlinked"
        }
        if ($claim.hasConflict) {
            Add-InternEvaluationReason $reviewReasons "conflicting_claim_evidence"
        }
        if ($confidence -eq "low") {
            Add-InternEvaluationReason $reviewReasons "low_confidence"
        }
        if ([bool](Get-InternEvaluationProperty $Event "needsHumanReview" $false)) {
            Add-InternEvaluationReason $reviewReasons "source_requested_review"
        }
    }

    $needsHumanReview = $reviewReasons.Count -gt 0
    $blocksAutomaticDraft = (
        $profile.hasModelCandidate -or
        $profile.hasUnverifiedCompletion -or
        $profile.hasInvalidFact -or
        $claim.hasConflict
    )
    $includeInDraft = (
        $visibility -eq "eligible" -and
        -not $blocksAutomaticDraft
    )
    $summaryTitle = $null
    if ($includeInDraft -and $isSafe) {
        $summaryTitle = [string](Get-InternEvaluationProperty $Event "title" "")
    }

    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        eventId = $eventId
        claimKind = [string]$claim.claimKind
        confidence = $confidence
        relevance = $relevance
        visibility = $visibility
        visibilityReasonCode = $visibilityReasonCode
        claimReasonCode = [string]$claim.reasonCode
        needsHumanReview = [bool]$needsHumanReview
        reviewReasonCodes = @($reviewReasons.ToArray())
        includeInDraft = [bool]$includeInDraft
        includeInReviewQueue = [bool]$needsHumanReview
        includeInAudit = $true
        summaryTitle = $summaryTitle
        decisionBasis = "deterministic_rule"
    }
}

function Get-InternEvaluationFactsForEvent {
    param(
        [object]$EvidenceFactsByEventId,
        [string]$EventId
    )

    if ($null -eq $EvidenceFactsByEventId) {
        return @()
    }
    if ($EvidenceFactsByEventId -is [System.Collections.IDictionary]) {
        foreach ($key in @($EvidenceFactsByEventId.Keys)) {
            if ([string]::Equals([string]$key, $EventId, [StringComparison]::Ordinal)) {
                return @($EvidenceFactsByEventId[$key])
            }
        }
        return @()
    }
    foreach ($property in @($EvidenceFactsByEventId.PSObject.Properties)) {
        if ([string]::Equals([string]$property.Name, $EventId, [StringComparison]::Ordinal)) {
            return @($property.Value)
        }
    }
    return @()
}

function Resolve-InternEventEvaluations {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Events,

        [object]$EvidenceFactsByEventId = $null,

        [object]$Filters = $null,

        [object]$Policy = $null
    )

    $eventsById = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($event in @($Events)) {
        $eventId = [string](Get-InternEvaluationProperty $event "eventId" "")
        if ([string]::IsNullOrWhiteSpace($eventId) -or $eventsById.ContainsKey($eventId)) {
            throw "Evaluation event identities must be present and unique."
        }
        $eventsById.Add($eventId, $event)
    }

    [string[]]$eventIds = @($eventsById.Keys)
    [Array]::Sort($eventIds, [StringComparer]::Ordinal)
    $results = New-Object System.Collections.Generic.List[object]
    foreach ($eventId in $eventIds) {
        $facts = @(Get-InternEvaluationFactsForEvent $EvidenceFactsByEventId $eventId)
        [void]$results.Add((Resolve-InternEventEvaluation `
            -Event $eventsById[$eventId] `
            -EvidenceFacts $facts `
            -Filters $Filters `
            -Policy $Policy))
    }
    return @($results.ToArray())
}
