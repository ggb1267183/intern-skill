function Invoke-InternDailyDraft {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,

        [Parameter(Mandatory = $true)]
        [string]$Date,

        [string]$FeishuRunId = "",

        [Parameter(Mandatory = $true)]
        [string]$GeneratorScriptRoot
    )

    try {
        $configRead = Read-FeishuLocalConfig $ConfigPath
    } catch {
        throw "Config file is unavailable."
    }

    if (-not $configRead.valid) {
        throw "Config file is not valid strict UTF-8 JSON."
    }
    $config = $configRead.value
    $feishuPresentationPolicy = Get-InternFeishuPresentationPolicy $config
    $repositoryRoot = Split-Path -Parent $GeneratorScriptRoot
    $configuredGit = ""
    if ($config.PSObject.Properties.Name -contains "gitExecutable") {
        $configuredGit = $config.gitExecutable
    }
    if (-not [string]::IsNullOrWhiteSpace($configuredGit)) {
        $script:GitExecutable = ConvertTo-AbsolutePath $configuredGit
    } else {
        $gitCommand = Get-Command git -ErrorAction SilentlyContinue
        if ($gitCommand) {
            $script:GitExecutable = $gitCommand.Source
        } else {
            $script:GitExecutable = ""
        }
    }
    $targetDate = [datetime]::ParseExact($Date, "yyyy-MM-dd", $null)
    $startTime = $targetDate.Date
    $endTime = $startTime.AddDays(1)
    $filters = Get-DefaultFilters $config
    $script:InternIncludeKeywords = @($filters.includeKeywords)
    $script:InternProjectKeywords = @($filters.projectKeywords)

    $deduplicationConfig = $null
    if ($config.PSObject.Properties.Name -contains "deduplication") {
        $deduplicationConfig = $config.deduplication
    }
    $deduplicationEnabled = Get-ConfigBool $deduplicationConfig "enabled" $true

    $summaryConfig = $null
    if ($config.PSObject.Properties.Name -contains "summary") {
        $summaryConfig = $config.summary
    }
    $summaryEnabled = Get-ConfigBool $summaryConfig "enabled" $true
    $summaryMaxItems = Get-ConfigInt $summaryConfig "maxItems" 3
    if ($summaryMaxItems -lt 1) {
        $summaryMaxItems = 3
    }

    $outputDirectory = ConvertTo-AbsolutePath $config.outputDirectory
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $outputDirectory | Out-Null
    }

    $draftPath = Join-Path $outputDirectory ("intern-log-{0}.md" -f $Date)
    $lines = New-Object System.Collections.Generic.List[string]
    $events = New-Object System.Collections.Generic.List[object]
    $sourceStatus = New-SourceStatus

    foreach ($event in (Get-ManualFeishuEvents $config.feishu $Date $sourceStatus)) {
        [void]$events.Add($event)
    }

    foreach ($event in (Get-FeishuCommunicationEvents $config $Date $repositoryRoot $sourceStatus)) {
        [void]$events.Add($event)
    }

    if (-not [string]::IsNullOrWhiteSpace($FeishuRunId)) {
        $handoffSettings = Get-FeishuReadOnlySettings $config $repositoryRoot
        $handoff = [pscustomobject]@{ valid = $false; value = $null }
        if ([string]$handoffSettings.status -ceq "configured") {
            try {
                $handoff = Read-FeishuReadOnlyRunHandoffOnce `
                    -ExpectedRunId $FeishuRunId -ExpectedDate $Date `
                    -ExpectedConfigHash (Get-FeishuReadOnlyCanonicalHash $config) `
                    -Settings $handoffSettings -CredentialProvider { param($Reference); Get-InternCredential -Reference $Reference } `
                    -Now ([DateTimeOffset]::UtcNow)
            } catch { $handoff = [pscustomobject]@{ valid = $false; value = $null } }
        }
        if (-not $handoff.valid) {
            $sourceStatus.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        } else {
            $summary = $handoff.value.statusSummary
            $sourceStatus.feishuReadOnlyCollectionStatus = [string]$summary.feishuReadOnlyCollectionStatus
            $sourceStatus.topicWindowStatus = [string]$summary.topicWindowStatus
            if (@("loaded", "no_messages", "partial") -ccontains [string]$summary.feishuReadOnlyCollectionStatus) {
                $readOnlyEvents = @(Get-FeishuReadOnlyEventsFromState $config $Date $repositoryRoot $sourceStatus `
                    -ExpectedStateHash ([string]$handoff.value.stateHash) -ExpectedWindowHash ([string]$handoff.value.windowHash))
                $summaryMatches = ([string]$sourceStatus.feishuReadOnlyCollectionStatus -ceq [string]$summary.feishuReadOnlyCollectionStatus)
                foreach ($name in @(
                    "directChatsConfigured", "groupChatsDiscovered", "chatsProcessed", "messagesFetched",
                    "messagesDeduplicated", "messagesWithdrawn", "messagesSubmittedToModel", "candidatesReturned",
                    "candidatesCommunication", "candidatesReviewOnly", "candidatesHidden", "candidatesRejected",
                    "fetchFailures", "modelBatchFailures", "unsupportedMessages"
                )) {
                    if ([int]$sourceStatus.$name -ne [int]$summary.$name) { $summaryMatches = $false }
                }
                if (-not $summaryMatches) {
                    $sourceStatus.feishuReadOnlyCollectionStatus = "partial"
                } else {
                    foreach ($event in $readOnlyEvents) { [void]$events.Add($event) }
                }
            }
        }
    } else {
        # A standalone generator has no trustworthy evidence that an on-disk
        # read-only snapshot belongs to the current collection attempt.  The
        # v0.11 state is therefore consumed only through the one-shot handoff.
        # Missing/disabled v0.11 configuration retains the v0.10 public output.
        $standaloneSettings = Get-FeishuReadOnlySettings $config $repositoryRoot
        if ([string]$standaloneSettings.status -ceq "configured") {
            $sourceStatus.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        } else {
            $sourceStatus.feishuReadOnlyCollectionStatus = [string]$standaloneSettings.status
        }
    }

    foreach ($event in (Get-FeishuEventEventsFromState $config $Date $repositoryRoot $sourceStatus)) {
        [void]$events.Add($event)
    }

    foreach ($event in (Get-CodexSessionEvents $config.codex $startTime $endTime $Date $filters $sourceStatus)) {
        [void]$events.Add($event)
    }

    $gitRepositories = @()
    if ($config.PSObject.Properties.Name -contains "gitRepositories" -and $config.gitRepositories) {
        $gitRepositories = @($config.gitRepositories)
    }
    $sourceStatus.gitRepositoriesConfigured = $gitRepositories.Count

    if ($gitRepositories.Count -eq 0) {
        $sourceStatus.gitStatus = "no repositories configured"
    } else {
        foreach ($repo in $gitRepositories) {
            foreach ($event in (Get-GitEvents $repo $startTime $endTime $Date $sourceStatus)) {
                [void]$events.Add($event)
            }
        }
    }

    if ($config.PSObject.Properties.Name -contains "github") {
        foreach ($event in (Get-GitHubEvents $config.github $Date $sourceStatus)) {
            [void]$events.Add($event)
        }
    } else {
        $sourceStatus.githubStatus = "disabled"
    }

    $eventArray = @($events.ToArray())
    $eventArray = @(Remove-DuplicateInternEvents $eventArray $sourceStatus $deduplicationEnabled)
    $eventArray = @(Set-RelatedEvents $eventArray)
    $filteredEvents = @(Set-EventFilterState $eventArray $filters)
    $includedEvents = @($filteredEvents | Where-Object { $_.include })
    $standardIncludedEvents = @($includedEvents | Where-Object {
        -not ($_.PSObject.Properties.Name -contains "reportDisposition") -or
        [string]::IsNullOrWhiteSpace([string]$_.reportDisposition) -or
        $_.reportDisposition -eq "standard"
    })
    $communicationEvents = @($includedEvents | Where-Object {
        $_.artifactType -eq "communication" -and $_.reportDisposition -eq "communication"
    })
    $reviewEvents = @($filteredEvents | Where-Object {
        $_.needsHumanReview -or
        ($_.PSObject.Properties.Name -contains "reportDisposition" -and $_.reportDisposition -eq "review_only")
    })
    $problemEvents = @($standardIncludedEvents | Where-Object { Test-ProblemEvent $_ })
    $completedEvents = @($standardIncludedEvents | Where-Object { -not (Test-ProblemEvent $_) })
    $agentEvents = @($standardIncludedEvents | Where-Object { $_.actor -eq "agent" })
    $humanEvents = @($standardIncludedEvents | Where-Object { $_.actor -eq "human" -or $_.source -eq "feishu" -or $_.source -eq "git" })

    if ($summaryEnabled) {
        $summary = Get-LightweightDailySummary $filteredEvents $summaryMaxItems $sourceStatus
        Add-DailySummarySection $lines $summary $feishuPresentationPolicy.includeHumanSummary
        Add-Line $lines
    }

    Add-Line $lines "# 今日完成工作"
    Add-EventSection $lines $completedEvents "- [待人工确认] 暂无经过过滤确认的实习相关完成项，请结合人工确认区补充。"
    Add-Line $lines

    Add-Line $lines "# 沟通与协作"
    Add-EventSection $lines $communicationEvents "- 暂无进入正文的工程沟通摘要。"
    Add-Line $lines

    Add-Line $lines "# 遇到的问题"
    Add-EventSection $lines $problemEvents "- [待人工确认] 暂无明确问题记录，请人工补充当天遇到的问题。"
    Add-Line $lines

    Add-Line $lines "# Agent解决部分"
    Add-EventSection $lines $agentEvents "- [待人工确认] 暂无可直接确认的 Agent 解决记录，请根据 Codex 对话补充。"
    Add-Line $lines

    Add-Line $lines "# 人工介入点"
    Add-EventSection $lines $humanEvents "- [待人工确认] 暂无明确人工介入记录，请补充人工判断、确认或手动操作。"
    Add-Line $lines

    Add-Line $lines "# 失败原因"
    Add-Line $lines "- [待人工确认] 暂无足够高可信证据自动判断失败原因，请人工确认。"
    Add-Line $lines

    Add-Line $lines "# 明日改进计划"
    Add-Line $lines "- [待人工确认] 根据今日完成情况、问题记录和人工确认结果补充明日改进计划。"
    Add-Line $lines

    Add-SourceStatusSection $lines $sourceStatus $feishuPresentationPolicy.includeHumanSourceStatus
    Add-Line $lines

    Add-Line $lines "# 人工确认区"
    Add-Line $lines "- [ ] 是否删除无关内容"
    Add-Line $lines "- [ ] 是否确认Git记录"
    Add-Line $lines "- [ ] 是否确认Agent描述准确"
    Add-Line $lines "- [ ] 是否补充人工判断"
    if ($sourceStatus.feishuCommunicationStatus -eq "missing_input") {
        Add-Line $lines "- [ ] 今天是否有需要通过录入助手补充的飞书研发沟通"
    }
    if ($reviewEvents.Count -gt 0) {
        Add-Line $lines
        Add-Line $lines "待确认事件："
        Add-EventSection $lines $reviewEvents "- 暂无待确认事件。"
    }

    Set-Content -LiteralPath $draftPath -Value $lines -Encoding UTF8
    Write-Output $draftPath
}
