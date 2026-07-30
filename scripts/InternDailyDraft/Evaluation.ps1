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
        $Event.title,
        $Event.details,
        $Event.evidence,
        $Event.category,
        $Event.artifactType,
        $Event.relevance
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
