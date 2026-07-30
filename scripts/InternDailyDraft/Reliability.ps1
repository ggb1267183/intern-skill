function New-SourceStatus {
    [pscustomobject]@{
        codexSessionsScanned = 0
        codexSessionsIncluded = 0
        codexSessionsSkipped = 0
        codexRecordsIncluded = 0
        gitRepositoriesConfigured = 0
        gitCommitsFound = 0
        gitWorkspaceChanges = 0
        gitStatus = "ok"
        manualNotesStatus = "missing"
        feishuCommunicationStatus = "disabled"
        feishuCommunicationRecordsRead = 0
        feishuCommunicationRecordsAccepted = 0
        feishuCommunicationRecordsFiltered = 0
        feishuCommunicationRecordsHidden = 0
        feishuCommunicationRecordsRejected = 0
        feishuCommunicationConflicts = 0
        feishuReadOnlyCollectionStatus = "disabled"
        topicWindowStatus = "not_applicable"
        directChatsConfigured = 0
        groupChatsDiscovered = 0
        chatsProcessed = 0
        messagesFetched = 0
        messagesDeduplicated = 0
        messagesWithdrawn = 0
        messagesSubmittedToModel = 0
        candidatesReturned = 0
        candidatesCommunication = 0
        candidatesReviewOnly = 0
        candidatesHidden = 0
        candidatesRejected = 0
        fetchFailures = 0
        modelBatchFailures = 0
        unsupportedMessages = 0
        feishuEventReceiverStatus = "disabled"
        feishuEventCoverageMode = "not_configured"
        feishuEventCoverageStatus = "not_available"
        feishuEventCoverageStart = "not_available"
        feishuEventWatermark = "not_available"
        feishuEventHadGap = $false
        feishuEventGapReason = "none"
        feishuEventEditCoverage = "not_configured"
        feishuEventMessagesActive = 0
        feishuEventRecalls = 0
        feishuEventRecallReconciliation = "not_available"
        feishuEventCandidatesAccepted = 0
        feishuEventCandidatesWithdrawn = 0
        feishuEventCandidatesRejected = 0
        githubStatus = "disabled"
        eventsCollected = 0
        eventsAfterDedup = 0
        duplicatesCollapsed = 0
        dedupKeyCollisions = 0
    }
}

function Get-GitRepositoryPath {
    param([object]$RepositoryConfig)

    if ($null -eq $RepositoryConfig) {
        return ""
    }
    if ($RepositoryConfig -is [string]) {
        return [string]$RepositoryConfig
    }
    foreach ($name in @("path", "repositoryPath", "repo", "fullName")) {
        if ($RepositoryConfig.PSObject.Properties.Name -contains $name -and
            -not [string]::IsNullOrWhiteSpace([string]$RepositoryConfig.$name)) {
            return [string]$RepositoryConfig.$name
        }
    }
    return [string]$RepositoryConfig
}

function Get-GitStatusChangedFiles {
    param([string[]]$StatusLines)

    $files = New-Object System.Collections.Generic.List[string]
    foreach ($line in @($StatusLines)) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.Length -lt 4) {
            continue
        }
        $path = $line.Substring(3).Trim()
        if ($path.Contains(" -> ")) {
            $parts = $path.Split(@(" -> "), [System.StringSplitOptions]::None)
            $path = $parts[$parts.Count - 1].Trim()
        }
        $path = $path.Trim('"')
        if (Test-IgnoredGitPath $path) {
            continue
        }
        if (-not $files.Contains($path)) {
            [void]$files.Add($path)
        }
    }
    return @($files.ToArray())
}

function Get-GitEvents {
    param(
        [object]$RepositoryPath,
        [datetime]$StartTime,
        [datetime]$EndTime,
        [string]$Date,
        [object]$SourceStatus = $null
    )

    $configuredRepoPath = Get-GitRepositoryPath $RepositoryPath
    $repo = ConvertTo-AbsolutePath $configuredRepoPath
    $repoName = Split-Path -Leaf $repo
    $result = New-Object System.Collections.Generic.List[object]

    if (-not (Test-Path -LiteralPath $repo -PathType Container)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.gitStatus = "unavailable: repository not found"
        }
        return $result
    }

    $gitDir = Join-Path $repo ".git"
    if (-not (Test-Path -LiteralPath $gitDir)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.gitStatus = "unavailable: not a Git repository"
        }
        return $result
    }

    if (-not $script:GitExecutable) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.gitStatus = "unavailable: Git executable not found"
        }
        return $result
    }

    $since = $StartTime.ToString("yyyy-MM-ddTHH:mm:ss")
    $until = $EndTime.ToString("yyyy-MM-ddTHH:mm:ss")
    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $branch = (& $script:GitExecutable -C $repo branch --show-current 2>$null)
        $status = @(& $script:GitExecutable -C $repo status --short 2>$null)
        $diffFiles = @(& $script:GitExecutable -C $repo diff --name-only 2>$null)
        $cachedDiffFiles = @(& $script:GitExecutable -C $repo diff --cached --name-only 2>$null)
        $log = @(& $script:GitExecutable -C $repo log "--since=$since" "--until=$until" "--date=iso-strict" "--pretty=format:__INTERN_COMMIT__%H%x09%h%x09%cd%x09%s" --name-only 2>$null)
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }

    $evidence = "Repository: $repo"
    if ($branch) {
        $evidence = "$evidence`nBranch: $branch"
    }

    if ($status) {
        $statusFiles = @(Get-GitStatusChangedFiles $status)
        $allWorkspaceFiles = New-Object System.Collections.Generic.List[string]
        foreach ($path in @($statusFiles + $diffFiles + $cachedDiffFiles)) {
            if ([string]::IsNullOrWhiteSpace($path) -or (Test-IgnoredGitPath $path)) {
                continue
            }
            if (-not $allWorkspaceFiles.Contains($path)) {
                [void]$allWorkspaceFiles.Add($path)
            }
        }
        $workspaceFiles = @($allWorkspaceFiles.ToArray())
        if ($workspaceFiles.Count -gt 0) {
            $collectedTime = Get-Date
            $collectedAt = $collectedTime.ToString("yyyy-MM-ddTHH:mm:ssK")
            $collectedDate = $collectedTime.ToString("yyyy-MM-dd")
            $workspaceInclude = ($collectedDate -eq $Date)
            $workspaceNeedsReview = -not $workspaceInclude
            $workspaceNote = "workspace changes are current scan state, not historical commit evidence."
            if (-not $workspaceInclude) {
                $workspaceNote = "$workspaceNote Collected date $collectedDate differs from target log date $Date, so this event needs human review."
            }
            $groups = $workspaceFiles | Group-Object { Get-ArtifactType $_ }
            foreach ($group in $groups) {
                $artifactType = [string]$group.Name
                if ($artifactType -eq "build") {
                    continue
                }
                $files = @($group.Group)
                $fileText = ($files | Select-Object -First 14) -join ", "
                if ($files.Count -gt 14) {
                    $fileText = "$fileText, ... and $($files.Count - 14) more"
                }
                $title = Get-ActivityTitle "working tree $repoName $fileText" $files $artifactType $true 50
                $details = "Repository: $repoName`nBranch: $branch`nWorkspace changed files ($($files.Count)): $fileText`nCollected at: $collectedAt`nNote: $workspaceNote"
                $workspaceEvidence = "$evidence`nEvidence: git status and git diff --name-only`nCollected at: $collectedAt"
                $category = Get-EventCategory "$title`n$fileText"
                $relevance = Get-EventRelevance "$title`n$details" $artifactType
                $workspaceFileIdentity = (@($files | ForEach-Object { ConvertTo-DedupIdentity $_ } | Sort-Object) -join "`n")
                $eventKey = New-StableEventKey "git" "workspace" @($repo, $Date, $artifactType, $workspaceFileIdentity)
                if (-not $workspaceInclude) {
                    $relevance = "low"
                }
                [void]$result.Add((New-InternEvent -Date $Date -Source "git" -Category $category -Actor "human" -Title $title -Details $details -Evidence $workspaceEvidence -Confidence "high" -Include $workspaceInclude -NeedsHumanReview $workspaceNeedsReview -Relevance $relevance -ArtifactType $artifactType -EventKey $eventKey))
                if ($null -ne $SourceStatus) {
                    $SourceStatus.gitWorkspaceChanges += $files.Count
                }
            }
        }
    }

    if ($log) {
        $commits = New-Object System.Collections.Generic.List[object]
        $currentCommit = $null
        foreach ($line in $log) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }
            if ($line.StartsWith("__INTERN_COMMIT__")) {
                if ($null -ne $currentCommit) {
                    [void]$commits.Add($currentCommit)
                }
                $parts = $line.Substring("__INTERN_COMMIT__".Length).Split("`t", 4)
                $fullHash = ""
                $shortHash = ""
                $commitTime = ""
                $message = ""
                if ($parts.Count -ge 1) { $fullHash = $parts[0] }
                if ($parts.Count -ge 2) { $shortHash = $parts[1] }
                if ($parts.Count -ge 3) { $commitTime = $parts[2] }
                if ($parts.Count -ge 4) { $message = $parts[3] }
                $currentCommit = [pscustomobject]@{
                    fullHash = $fullHash
                    shortHash = $shortHash
                    commitTime = $commitTime
                    message = $message
                    files = New-Object System.Collections.Generic.List[string]
                }
            } elseif ($null -ne $currentCommit) {
                $filePath = $line.Trim()
                if (-not (Test-IgnoredGitPath $filePath) -and -not $currentCommit.files.Contains($filePath)) {
                    [void]$currentCommit.files.Add($filePath)
                }
            }
        }
        if ($null -ne $currentCommit) {
            [void]$commits.Add($currentCommit)
        }

        foreach ($commit in $commits) {
            $files = @($commit.files.ToArray())
            $fileCount = $files.Count
            $artifactType = Get-DominantArtifactType $files
            $visibleFiles = @($files | Select-Object -First 12)
            $fileText = "none"
            if ($visibleFiles.Count -gt 0) {
                $fileText = $visibleFiles -join ", "
                if ($fileCount -gt $visibleFiles.Count) {
                    $fileText = "$fileText, ... and $($fileCount - $visibleFiles.Count) more"
                }
            }

            $message = ConvertTo-SafeSingleLine $commit.message 120
            if ([string]::IsNullOrWhiteSpace($message)) {
                $message = "Git commit in $repoName"
            }
            $title = Get-ActivityTitle $message $files $artifactType $false 50
            $details = "Repository: $repoName`nBranch: $branch`nCommit message: $message`nArtifact type: $artifactType`nChanged files ($fileCount): $fileText"
            $commitEvidence = "$evidence`nCommit: $($commit.fullHash)`nShort hash: $($commit.shortHash)`nCommit time: $($commit.commitTime)"
            $category = Get-EventCategory "$message`n$fileText"
            $relevance = Get-EventRelevance "$title`n$details" $artifactType
            $eventKey = New-StableEventKey "git" "commit" @($repo, $commit.fullHash)
            [void]$result.Add((New-InternEvent -Date $Date -Source "git" -Category $category -Actor "human" -Title $title -Details $details -Evidence $commitEvidence -Confidence "high" -Include $true -NeedsHumanReview $false -Relevance $relevance -ArtifactType $artifactType -EventKey $eventKey))
            if ($null -ne $SourceStatus) {
                $SourceStatus.gitCommitsFound++
            }
        }
    }
    return $result
}

function Get-CodexSessionFileIdentity {
    param([System.IO.FileInfo]$File)

    $sessionIdMatch = [regex]::Match(
        $File.Name,
        '(?i)([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jsonl$'
    )
    if ($sessionIdMatch.Success) {
        return "session-id:$($sessionIdMatch.Groups[1].Value.ToLowerInvariant())"
    }
    return [System.IO.Path]::GetFullPath($File.FullName)
}

function Get-CodexSessionEvents {
    param(
        [object]$CodexConfig,
        [datetime]$StartTime,
        [datetime]$EndTime,
        [string]$Date,
        [object]$Filters,
        [object]$SourceStatus = $null
    )

    $SessionsDirectory = ""
    if ($null -ne $CodexConfig -and $CodexConfig.PSObject.Properties.Name -contains "sessionsDirectory") {
        $SessionsDirectory = $CodexConfig.sessionsDirectory
    }
    $parseSessionContent = Get-ConfigBool $CodexConfig "parseSessionContent" $true
    $maxSessions = Get-ConfigInt $CodexConfig "maxSessions" 0
    $maxSessionLines = Get-ConfigInt $CodexConfig "maxSessionLines" 1200
    $maxTitleChars = Get-ConfigInt $CodexConfig "maxTitleChars" 50
    $maxDetailsChars = Get-ConfigInt $CodexConfig "maxDetailsChars" 200

    $dir = ConvertTo-AbsolutePath $SessionsDirectory
    $result = New-Object System.Collections.Generic.List[object]

    $scanDirectories = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $dir -PathType Container) {
        [void]$scanDirectories.Add([pscustomobject]@{
            path = $dir
            evidencePrefix = ""
        })
    }

    $sessionsLeaf = Split-Path -Leaf $dir
    if ([string]::Equals($sessionsLeaf, "sessions", [System.StringComparison]::OrdinalIgnoreCase)) {
        $archivedSessionsDirectory = Join-Path (Split-Path -Parent $dir) "archived_sessions"
        if (Test-Path -LiteralPath $archivedSessionsDirectory -PathType Container) {
            [void]$scanDirectories.Add([pscustomobject]@{
                path = $archivedSessionsDirectory
                evidencePrefix = "archived_sessions"
            })
        }
    }

    if ($scanDirectories.Count -eq 0) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.codexSessionsScanned = 0
        }
        return $result
    }

    $targetDate = $StartTime.ToString("yyyy-MM-dd")
    $datePathA = $StartTime.ToString("yyyy\\MM\\dd")
    $datePathB = $StartTime.ToString("yyyy/MM/dd")
    $fileCandidates = New-Object System.Collections.Generic.List[object]
    foreach ($scanDirectory in @($scanDirectories.ToArray())) {
        $scanRoot = [string]$scanDirectory.path
        foreach ($candidate in @(Get-ChildItem -LiteralPath $scanRoot -Recurse -File -ErrorAction SilentlyContinue)) {
            $matchesDate =
                ($candidate.LastWriteTime -ge $StartTime -and $candidate.LastWriteTime -lt $EndTime) -or
                ($candidate.FullName.IndexOf($targetDate, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                ($candidate.FullName.IndexOf($datePathA, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                ($candidate.FullName.Replace("\", "/").IndexOf($datePathB, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
            if (-not $matchesDate) {
                continue
            }

            $relative = $candidate.FullName.Substring($scanRoot.Length).TrimStart("\", "/")
            if (-not [string]::IsNullOrWhiteSpace([string]$scanDirectory.evidencePrefix)) {
                $relative = Join-Path ([string]$scanDirectory.evidencePrefix) $relative
            }
            [void]$fileCandidates.Add([pscustomobject]@{
                file = $candidate
                evidence = $relative
                identity = (Get-CodexSessionFileIdentity $candidate)
            })
        }
    }

    $seenSessionIdentities = @{}
    $uniqueFiles = New-Object System.Collections.Generic.List[object]
    foreach ($candidate in @($fileCandidates.ToArray() | Sort-Object -Property @{ Expression = { $_.file.LastWriteTime }; Descending = $true })) {
        $identity = ConvertTo-DedupIdentity ([string]$candidate.identity)
        if ($seenSessionIdentities.ContainsKey($identity)) {
            continue
        }
        $seenSessionIdentities[$identity] = $true
        [void]$uniqueFiles.Add($candidate)
    }

    $files = @($uniqueFiles.ToArray())
    if ($maxSessions -gt 0) {
        $files = @($files | Select-Object -First $maxSessions)
    }

    if ($null -ne $SourceStatus) {
        $SourceStatus.codexSessionsScanned = @($files).Count
    }

    if (-not $files) {
        return $result
    }

    foreach ($fileEntry in $files) {
        $file = $fileEntry.file
        $relative = [string]$fileEntry.evidence
        if (-not $parseSessionContent) {
            if ($null -ne $SourceStatus) {
                $SourceStatus.codexSessionsSkipped++
            }
            continue
        }

        $tasks = New-Object System.Collections.Generic.List[string]
        $actions = New-Object System.Collections.Generic.List[string]
        $results = New-Object System.Collections.Generic.List[string]
        $humanActions = New-Object System.Collections.Generic.List[string]
        $keywordCorpus = New-Object System.Collections.Generic.List[string]
        $lineCount = 0
        $includedRecordCount = 0

        foreach ($line in (Get-Content -LiteralPath $file.FullName -Encoding UTF8 -TotalCount $maxSessionLines -ErrorAction SilentlyContinue)) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }
            $lineCount++
            try {
                $record = $line | ConvertFrom-Json
            } catch {
                continue
            }
            $recordTime = Get-CodexRecordTime $record
            if ($null -ne $recordTime) {
                if ($recordTime -lt $StartTime -or $recordTime -ge $EndTime) {
                    continue
                }
            } elseif ($file.LastWriteTime -lt $StartTime -or $file.LastWriteTime -ge $EndTime) {
                continue
            }
            if ($null -eq $record.payload -or -not ($record.payload.PSObject.Properties.Name -contains "type")) {
                continue
            }

            $payload = $record.payload
            $payloadType = [string]$payload.type
            $role = ""
            if ($payload.PSObject.Properties.Name -contains "role" -and $payload.role) {
                $role = [string]$payload.role
            }
            if ($role -eq "developer" -or $role -eq "system") {
                continue
            }
            $includedRecordCount++

            if ($payloadType -eq "user_message" -or ($payloadType -eq "message" -and $role -eq "user")) {
                foreach ($text in (Get-PayloadText $payload)) {
                    $summary = Get-FirstUsefulLine $text 90
                    Add-UniqueLimited $tasks $summary 3
                    Add-UniqueLimited $keywordCorpus $summary 20
                    if (Test-KeywordMatch $summary @("我决定", "我修改", "根据反馈", "重新提交", "确认", "选择", "手动")) {
                        Add-UniqueLimited $humanActions $summary 3
                    }
                }
                continue
            }

            if ($payloadType -eq "agent_message" -or ($payloadType -eq "message" -and $role -eq "assistant")) {
                foreach ($text in (Get-PayloadText $payload)) {
                    $summary = Get-FirstUsefulLine $text 80
                    if (Test-KeywordMatch $summary @("读取", "检查", "分析", "修改", "实现", "测试", "生成", "备份", "同步", "完成")) {
                        Add-UniqueLimited $actions $summary 4
                    }
                }
                continue
            }

            $toolAction = Get-ToolActionSummary $payload
            if (-not [string]::IsNullOrWhiteSpace($toolAction)) {
                Add-UniqueLimited $actions $toolAction 6
            }

            if ($payloadType -eq "task_complete") {
                Add-UniqueLimited $results "任务完成" 2
                foreach ($text in (Get-PayloadText $payload)) {
                    Add-UniqueLimited $results (Get-FirstUsefulLine $text 80) 2
                }
            }
        }

        if ($includedRecordCount -eq 0) {
            if ($null -ne $SourceStatus) {
                $SourceStatus.codexSessionsSkipped++
            }
            continue
        }
        if ($null -ne $SourceStatus) {
            $SourceStatus.codexRecordsIncluded += $includedRecordCount
        }

        $corpus = (@($keywordCorpus.ToArray()) -join " ") + " " + $relative
        $keywords = @(Get-KeywordMatches $corpus $Filters.includeKeywords 6)
        $primaryTask = ""
        if ($tasks.Count -gt 0) {
            $primaryTask = $tasks[0]
        }
        $actionArray = @($actions.ToArray())
        $title = Get-CodexSessionTitle $primaryTask $keywords $actionArray $maxTitleChars

        $detailParts = New-Object System.Collections.Generic.List[string]
        if ($tasks.Count -gt 0) {
            [void]$detailParts.Add("用户任务: $($tasks[0])")
        }
        if ($actions.Count -gt 0) {
            [void]$detailParts.Add("Agent动作: $((@($actions.ToArray()) | Select-Object -First 4) -join '、')")
        }
        if ($results.Count -gt 0) {
            [void]$detailParts.Add("结果: $($results[0])")
        }
        if ($keywords.Count -gt 0) {
            [void]$detailParts.Add("关键词: $($keywords -join '、')")
        }
        if ($lineCount -ge $maxSessionLines) {
            [void]$detailParts.Add("提示: session内容已按行数上限截断")
        }

        $details = ConvertTo-SafeSingleLine (@($detailParts.ToArray()) -join "；") $maxDetailsChars
        if ([string]::IsNullOrWhiteSpace($details)) {
            $details = "未提取到足够明确的任务摘要，请人工确认。"
        }
        $category = Get-EventCategory "$title`n$details"
        $artifactType = Get-ArtifactType "$title`n$details"
        $relevance = Get-EventRelevance "$title`n$details" $artifactType
        $needsReview = ($keywords.Count -eq 0 -or $tasks.Count -eq 0)
        $agentEventKey = New-StableEventKey "codex" "session" @($fileEntry.identity, $Date, "agent")
        [void]$result.Add((New-InternEvent -Date $Date -Source "codex" -Category $category -Actor "agent" -Title $title -Details $details -Evidence $relative -Confidence "medium" -Include $false -NeedsHumanReview $needsReview -Relevance $relevance -ArtifactType $artifactType -EventKey $agentEventKey))
        if ($null -ne $SourceStatus) {
            $SourceStatus.codexSessionsIncluded++
        }

        if ($humanActions.Count -gt 0) {
            $humanSummary = ConvertTo-SafeSingleLine ((@($humanActions.ToArray()) | Select-Object -First 2) -join "；") $maxDetailsChars
            $humanTitle = Get-ShortTitle "人工确认和判断：$title" $maxTitleChars
            $humanRelevance = Get-EventRelevance "$humanTitle`n$humanSummary" $artifactType
            $humanEventKey = New-StableEventKey "codex" "session" @($fileEntry.identity, $Date, "human")
            [void]$result.Add((New-InternEvent -Date $Date -Source "codex" -Category $category -Actor "human" -Title $humanTitle -Details "人工介入: $humanSummary" -Evidence $relative -Confidence "medium" -Include $false -NeedsHumanReview $false -Relevance $humanRelevance -ArtifactType $artifactType -EventKey $humanEventKey))
        }
    }
    return $result
}

function Get-ManualFeishuEvents {
    param(
        [object]$FeishuConfig,
        [string]$Date,
        [object]$SourceStatus = $null
    )

    $result = New-Object System.Collections.Generic.List[object]

    if (-not (Get-ConfigBool $FeishuConfig "enabled" $false)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "disabled"
        }
        return $result
    }

    $manualNotesPath = ""
    if ($null -ne $FeishuConfig -and $FeishuConfig.PSObject.Properties.Name -contains "manualNotesPath") {
        $manualNotesPath = [string]$FeishuConfig.manualNotesPath
    }
    $manualNotesDirectory = ""
    if ($null -ne $FeishuConfig -and $FeishuConfig.PSObject.Properties.Name -contains "manualNotesDirectory") {
        $manualNotesDirectory = [string]$FeishuConfig.manualNotesDirectory
    }

    if ([string]::IsNullOrWhiteSpace($manualNotesPath) -and [string]::IsNullOrWhiteSpace($manualNotesDirectory)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        return $result
    }

    $notesPath = ""
    if (-not [string]::IsNullOrWhiteSpace($manualNotesPath)) {
        $notesPath = ConvertTo-AbsolutePath $manualNotesPath
    } else {
        $notesPath = Join-Path (ConvertTo-AbsolutePath $manualNotesDirectory) ("$Date.md")
    }

    if (-not (Test-Path -LiteralPath $notesPath -PathType Leaf)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        return $result
    }

    $content = Get-Content -LiteralPath $notesPath -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($content)) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.manualNotesStatus = "missing"
        }
        return $result
    }

    if ($null -ne $SourceStatus) {
        $SourceStatus.manualNotesStatus = "loaded"
    }

    foreach ($line in ($content.TrimEnd() -split "`r?`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        $displayLine = ConvertTo-FeishuPrivacySafeDisplayText $line
        $title = Get-ShortTitle $displayLine
        $category = Get-EventCategory $line
        $artifactType = Get-ArtifactType $line
        $relevance = Get-EventRelevance $line $artifactType
        $eventKey = New-StableEventKey "feishu" "note" @($notesPath, $Date, $line)
        [void]$result.Add((New-InternEvent -Date $Date -Source "feishu" -Category $category -Actor "human" -Title $title -Details $displayLine -Evidence "" -Confidence "medium" -Relevance $relevance -ArtifactType $artifactType -EventKey $eventKey))
    }
    return $result
}

function Reset-FeishuCommunicationCounts {
    param([object]$SourceStatus)

    $SourceStatus.feishuCommunicationRecordsRead = 0
    $SourceStatus.feishuCommunicationRecordsAccepted = 0
    $SourceStatus.feishuCommunicationRecordsFiltered = 0
    $SourceStatus.feishuCommunicationRecordsHidden = 0
    $SourceStatus.feishuCommunicationRecordsRejected = 0
    $SourceStatus.feishuCommunicationConflicts = 0
}

function Get-FeishuCommunicationOutcomeText {
    param([string]$Outcome)

    switch ($Outcome) {
        "confirmed" { return "沟通结论已确认" }
        "pending" { return "沟通事项待跟进" }
        "blocked" { return "沟通事项存在阻塞" }
        default { return "沟通内容已讨论" }
    }
}

function Get-FeishuCommunicationTypeText {
    param([string]$CommunicationType)

    switch ($CommunicationType) {
        "technical_discussion" { return "技术讨论" }
        "collaboration" { return "协作沟通" }
        "requirement_confirmation" { return "需求确认" }
        "conclusion_confirmation" { return "结论确认" }
        default { return "研发沟通" }
    }
}

function Get-FeishuCommunicationTitle {
    param(
        [string]$CounterpartyRole,
        [string]$CommunicationType
    )

    $roleText = switch ($CounterpartyRole) {
        "mentor" { "与指导老师" }
        "peer" { "与同学" }
        default { "与研发协作方" }
    }
    $actionText = switch ($CommunicationType) {
        "technical_discussion" { "讨论技术问题" }
        "collaboration" { "开展研发协作沟通" }
        "requirement_confirmation" { "确认需求" }
        "conclusion_confirmation" { "确认沟通结论" }
        default { "开展研发沟通" }
    }
    return "$roleText$actionText"
}

function Get-FeishuCommunicationEvents {
    param(
        [object]$Config,
        [string]$Date,
        [string]$RepositoryRoot,
        [object]$SourceStatus
    )

    $result = New-Object System.Collections.Generic.List[object]
    $limits = Get-FeishuCommunicationLimits
    Reset-FeishuCommunicationCounts $SourceStatus

    try {
        $settings = Get-FeishuCommunicationSettings $Config $RepositoryRoot
    } catch {
        $SourceStatus.feishuCommunicationStatus = "misconfigured"
        return $result
    }
    $SourceStatus.feishuCommunicationStatus = $settings.status
    if ($settings.status -ne "configured") {
        return $result
    }

    try {
        $recordPath = Get-FeishuRecordPath $settings.recordsDirectory $Date
    } catch {
        $SourceStatus.feishuCommunicationStatus = "misconfigured"
        return $result
    }
    if (-not (Test-FeishuRecordTargetSafety $recordPath $settings.recordsDirectory)) {
        $SourceStatus.feishuCommunicationStatus = "misconfigured"
        return $result
    }
    if (-not (Test-Path -LiteralPath $recordPath -PathType Leaf)) {
        $SourceStatus.feishuCommunicationStatus = "missing_input"
        return $result
    }

    $bytes = $null
    $stream = $null
    try {
        $stream = Open-FeishuCommunicationReadStream $recordPath
    } catch {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "read_error"
        return $result
    }

    try {
        try {
            $postOpenTargetSafe = Test-FeishuRecordTargetSafety `
                -RecordPath $recordPath `
                -RecordsDirectory $settings.recordsDirectory `
                -RequireExistingFile $true
        } catch {
            $postOpenTargetSafe = $false
        }
        if (-not $postOpenTargetSafe) {
            Reset-FeishuCommunicationCounts $SourceStatus
            $SourceStatus.feishuCommunicationStatus = "misconfigured"
            return $result
        }

        $streamRead = Read-FeishuCommunicationBytesFromStream $stream
        if (-not $streamRead.valid) {
            Reset-FeishuCommunicationCounts $SourceStatus
            if ($streamRead.code -eq "file_boundary") {
                $SourceStatus.feishuCommunicationStatus = "invalid_input"
            } else {
                $SourceStatus.feishuCommunicationStatus = "read_error"
            }
            return $result
        }
        $bytes = $streamRead.bytes
    } catch {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "read_error"
        return $result
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }

    try {
        $text = ConvertFrom-FeishuUtf8Bytes $bytes
    } catch {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "invalid_input"
        return $result
    }

    $physicalLines = New-Object System.Collections.Generic.List[string]
    $rawLines = @([regex]::Split($text, "\n"))
    for ($lineIndex = 0; $lineIndex -lt $rawLines.Count; $lineIndex++) {
        $line = $rawLines[$lineIndex]
        if ($lineIndex -lt ($rawLines.Count - 1) -and
            $line.EndsWith("`r", [System.StringComparison]::Ordinal)) {
            $line = $line.Substring(0, $line.Length - 1)
        }
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            [void]$physicalLines.Add($line)
        }
    }
    if ($physicalLines.Count -eq 0) {
        $SourceStatus.feishuCommunicationStatus = "missing_input"
        return $result
    }
    if ($physicalLines.Count -gt $limits.maxRecords) {
        Reset-FeishuCommunicationCounts $SourceStatus
        $SourceStatus.feishuCommunicationStatus = "invalid_input"
        return $result
    }

    foreach ($line in @($physicalLines.ToArray())) {
        $SourceStatus.feishuCommunicationRecordsRead++

        if ($line.IndexOf("`r", [System.StringComparison]::Ordinal) -ge 0) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        try {
            $lineBytes = ConvertTo-FeishuUtf8Bytes $line
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if ($lineBytes.Length -gt $limits.maxLineBytes) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if (-not (Test-FeishuCommunicationJsonShape $line)) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        try {
            $record = $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        try {
            $validation = Test-FeishuCommunicationRecord $record
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if (-not $validation.valid) {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        $sensitiveCategory = Get-FeishuSensitiveCategory $validation.normalizedSummary
        if ([string]$record.scope -eq "private" -or -not [string]::IsNullOrWhiteSpace($sensitiveCategory)) {
            $SourceStatus.feishuCommunicationRecordsHidden++
            continue
        }

        try {
            $localTime = [System.TimeZoneInfo]::ConvertTime($validation.occurredAt, $settings.timeZone)
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }
        if ($localTime.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture) -ne $Date) {
            $SourceStatus.feishuCommunicationRecordsFiltered++
            continue
        }

        $normalizedRecord = [pscustomobject][ordered]@{
            schemaVersion = 1
            recordId = [string]$record.recordId
            occurredAt = [string]$record.occurredAt
            counterpartyRole = [string]$record.counterpartyRole
            communicationType = [string]$record.communicationType
            safeSummary = [string]$validation.normalizedSummary
            outcome = [string]$record.outcome
            scope = [string]$record.scope
        }
        try {
            $fingerprint = Get-FeishuCommunicationFingerprint $normalizedRecord
        } catch {
            $SourceStatus.feishuCommunicationRecordsRejected++
            continue
        }

        $disposition = Get-FeishuCommunicationDisposition $normalizedRecord.scope $normalizedRecord.safeSummary
        $include = ($disposition -eq "communication")
        $needsReview = ($disposition -eq "review_only")
        $title = Get-FeishuCommunicationTitle $normalizedRecord.counterpartyRole $normalizedRecord.communicationType
        $details = "沟通摘要：$($normalizedRecord.safeSummary)；沟通类型：$(Get-FeishuCommunicationTypeText $normalizedRecord.communicationType)；结果：$(Get-FeishuCommunicationOutcomeText $normalizedRecord.outcome)"
        $eventKey = New-StableEventKey "feishu" "communication" @($normalizedRecord.recordId)
        [void]$result.Add((New-InternEvent `
            -Date $Date `
            -Source "feishu" `
            -Category "communication" `
            -Actor "human" `
            -Title $title `
            -Details $details `
            -Evidence "" `
            -Confidence "medium" `
            -Include $include `
            -NeedsHumanReview $needsReview `
            -Relevance $(if ($include) { "high" } else { "medium" }) `
            -ArtifactType "communication" `
            -EventKey $eventKey `
            -ReportDisposition $disposition `
            -EventFingerprint $fingerprint
        ))
        $SourceStatus.feishuCommunicationRecordsAccepted++
    }

    if ($SourceStatus.feishuCommunicationRecordsRejected -eq $SourceStatus.feishuCommunicationRecordsRead) {
        $SourceStatus.feishuCommunicationStatus = "invalid_input"
    } elseif ($SourceStatus.feishuCommunicationRecordsRejected -gt 0) {
        $SourceStatus.feishuCommunicationStatus = "partial"
    } else {
        $SourceStatus.feishuCommunicationStatus = "loaded"
    }

    return $result
}

function Reset-FeishuEventSourceStatus {
    param([object]$SourceStatus)

    $SourceStatus.feishuEventReceiverStatus = "disabled"
    $SourceStatus.feishuEventCoverageMode = "not_configured"
    $SourceStatus.feishuEventCoverageStatus = "not_available"
    $SourceStatus.feishuEventCoverageStart = "not_available"
    $SourceStatus.feishuEventWatermark = "not_available"
    $SourceStatus.feishuEventHadGap = $false
    $SourceStatus.feishuEventGapReason = "none"
    $SourceStatus.feishuEventEditCoverage = "not_configured"
    $SourceStatus.feishuEventMessagesActive = 0
    $SourceStatus.feishuEventRecalls = 0
    $SourceStatus.feishuEventRecallReconciliation = "not_available"
    $SourceStatus.feishuEventCandidatesAccepted = 0
    $SourceStatus.feishuEventCandidatesWithdrawn = 0
    $SourceStatus.feishuEventCandidatesRejected = 0
}

function Get-FeishuEventEventsFromState {
    param(
        [object]$Config,
        [string]$Date,
        [string]$RepositoryRoot,
        [object]$SourceStatus,
        [scriptblock]$EventSettingsProvider = {
            param($ConfigValue, $RepositoryRootValue)
            Get-FeishuEventReceiverSettings -Config $ConfigValue -RepositoryRoot $RepositoryRootValue
        },
        [scriptblock]$MainSettingsProvider = {
            param($ConfigValue, $RepositoryRootValue)
            Get-FeishuReadOnlySettings -Config $ConfigValue -RepositoryRoot $RepositoryRootValue
        },
        [scriptblock]$CredentialProvider = {
            param($Reference)
            Get-InternCredential -Reference $Reference
        },
        [scriptblock]$StateReader = {
            param($StateDirectory, $DateValue, $ConfigHash, $HmacKey)
            Read-FeishuEventState -StateDirectory $StateDirectory -Date $DateValue -ConfigHash $ConfigHash -HmacKey $HmacKey
        },
        [DateTimeOffset]$Now = [DateTimeOffset]::UtcNow
    )

    $events = New-Object System.Collections.Generic.List[object]
    Reset-FeishuEventSourceStatus $SourceStatus
    $eventSettings = $null
    try {
        $values = @(& $EventSettingsProvider $Config $RepositoryRoot)
        if ($values.Count -ne 1 -or $null -eq $values[0]) { throw "invalid" }
        $eventSettings = $values[0]
    } catch {
        $SourceStatus.feishuEventReceiverStatus = "misconfigured"
        return @()
    }

    $eventStatus = [string]$eventSettings.status
    if (@("disabled", "misconfigured", "configured") -cnotcontains $eventStatus) {
        $SourceStatus.feishuEventReceiverStatus = "misconfigured"
        return @()
    }
    $SourceStatus.feishuEventReceiverStatus = $eventStatus
    if ($eventStatus -ceq "disabled") {
        $SourceStatus.feishuEventCoverageMode = [string]$eventSettings.coverageMode
        $SourceStatus.feishuEventEditCoverage = [string]$eventSettings.editCoverage
        return @()
    }
    if ($eventStatus -cne "configured") {
        return @()
    }
    $SourceStatus.feishuEventCoverageMode = [string]$eventSettings.coverageMode
    $SourceStatus.feishuEventEditCoverage = [string]$eventSettings.editCoverage

    $mainSettings = $null
    try {
        $values = @(& $MainSettingsProvider $Config $RepositoryRoot)
        if ($values.Count -ne 1 -or $null -eq $values[0] -or [string]$values[0].status -cne "configured") {
            throw "invalid"
        }
        $mainSettings = $values[0]
    } catch {
        $SourceStatus.feishuEventReceiverStatus = "misconfigured"
        return @()
    }

    $credential = $null
    [byte[]]$hmacKey = $null
    $stateRead = $null
    $subsequentTombstoneRefs = @{}
    $recallLookaheadExceeded = $false
    $recallReconciliationUnsafe = $false
    $recallReconciliationStatus = "checked_through_current_state"
    try {
        $credentialValues = @(& $CredentialProvider ([string]$mainSettings.hmacCredentialReference))
        if ($credentialValues.Count -ne 1 -or $null -eq $credentialValues[0] -or
            -not ($credentialValues[0].kind -is [string]) -or [string]$credentialValues[0].kind -cne "hmac_key" -or
            -not ($credentialValues[0].key -is [byte[]]) -or ([byte[]]$credentialValues[0].key).Length -lt 32) {
            throw "invalid"
        }
        $credential = $credentialValues[0]
        $hmacKey = New-Object byte[] ([byte[]]$credential.key).Length
        [Array]::Copy([byte[]]$credential.key, $hmacKey, $hmacKey.Length)
        $configHash = Get-FeishuReadOnlyCanonicalHash $Config
        $stateValues = @(& $StateReader ([string]$mainSettings.stateDirectory) $Date $configHash $hmacKey)
        if ($stateValues.Count -ne 1 -or $null -eq $stateValues[0]) { throw "invalid" }
        $stateRead = $stateValues[0]
        if ($stateRead.valid -is [bool] -and [bool]$stateRead.valid -and
            ($null -eq $stateRead.value -or
             -not (Test-FeishuEventStateObject -State $stateRead.value -ExpectedDate $Date -ExpectedConfigHash $configHash -HmacKey $hmacKey))) {
            $stateRead = [pscustomobject]@{ valid = $false; status = "invalid"; value = $null }
        }

        $targetDateValue = [DateTime]::MinValue
        if (-not [DateTime]::TryParseExact(
            $Date,
            "yyyy-MM-dd",
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref]$targetDateValue
        )) { throw "invalid" }
        $currentLocalDate = [TimeZoneInfo]::ConvertTime($Now.ToUniversalTime(), $mainSettings.timeZone).Date
        $lookaheadDays = [int]($currentLocalDate - $targetDateValue.Date).TotalDays
        if ($lookaheadDays -gt 31) {
            $recallLookaheadExceeded = $true
            $recallReconciliationStatus = "lookahead_limit_exceeded"
        } elseif ($lookaheadDays -gt 0) {
            for ($offset = 1; $offset -le $lookaheadDays; $offset++) {
                $laterDate = $targetDateValue.AddDays($offset).ToString("yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture)
                $laterValues = @(& $StateReader ([string]$mainSettings.stateDirectory) $laterDate $configHash $hmacKey)
                if ($laterValues.Count -ne 1 -or $null -eq $laterValues[0] -or
                    -not ($laterValues[0].valid -is [bool])) {
                    $recallReconciliationUnsafe = $true
                    $recallReconciliationStatus = "invalid_later_state"
                    continue
                }
                if (-not [bool]$laterValues[0].valid) {
                    if ([string]$laterValues[0].status -ceq "missing") {
                        if ($recallReconciliationStatus -cne "invalid_later_state") {
                            $recallReconciliationStatus = "partial"
                        }
                    } else {
                        $recallReconciliationUnsafe = $true
                        $recallReconciliationStatus = "invalid_later_state"
                    }
                    continue
                }
                if ($null -eq $laterValues[0].value -or
                    -not (Test-FeishuEventStateObject -State $laterValues[0].value -ExpectedDate $laterDate -ExpectedConfigHash $configHash -HmacKey $hmacKey)) {
                    $recallReconciliationUnsafe = $true
                    $recallReconciliationStatus = "invalid_later_state"
                    continue
                }
                foreach ($tombstone in @($laterValues[0].value.tombstones)) {
                    $subsequentTombstoneRefs[[string]$tombstone.messageRef] = $true
                }
            }
        } elseif ($lookaheadDays -lt 0) {
            $recallReconciliationStatus = "not_applicable"
        }
    } catch {
        $SourceStatus.feishuEventReceiverStatus = "credential_or_state_unavailable"
        return @()
    } finally {
        if ($null -ne $hmacKey) { [Array]::Clear($hmacKey, 0, $hmacKey.Length) }
        if ($null -ne $credential -and $credential.key -is [byte[]]) {
            [Array]::Clear($credential.key, 0, $credential.key.Length)
        }
    }

    if (-not ($stateRead.valid -is [bool]) -or -not [bool]$stateRead.valid -or $null -eq $stateRead.value) {
        $readStatus = [string]$stateRead.status
        $SourceStatus.feishuEventReceiverStatus = switch ($readStatus) {
            "missing" { "missing_state" }
            "misconfigured" { "misconfigured" }
            default { "invalid_state" }
        }
        return @()
    }

    $state = $stateRead.value
    $SourceStatus.feishuEventRecallReconciliation = $recallReconciliationStatus
    $SourceStatus.feishuEventCoverageStatus = [string]$state.coverageStatus
    $SourceStatus.feishuEventCoverageStart = $(
        if ([string]::IsNullOrWhiteSpace([string]$state.coverageStart)) { "not_available" } else { [string]$state.coverageStart }
    )
    $SourceStatus.feishuEventWatermark = $(
        if ([string]::IsNullOrWhiteSpace([string]$state.watermark)) { "not_available" } else { [string]$state.watermark }
    )
    $SourceStatus.feishuEventHadGap = [bool]$state.hadGap
    $SourceStatus.feishuEventGapReason = [string]$state.gapReason
    $SourceStatus.feishuEventMessagesActive = @($state.messages).Count
    $SourceStatus.feishuEventRecalls = @($state.tombstones).Count
    $SourceStatus.feishuEventReceiverStatus = $(
        if ([string]$state.coverageStatus -ceq "continuous") { "loaded" } else { "partial" }
    )
    if ([string]$SourceStatus.feishuEventRecallReconciliation -in @("partial", "lookahead_limit_exceeded", "invalid_later_state")) {
        $SourceStatus.feishuEventReceiverStatus = "partial"
    }
    if ($recallLookaheadExceeded -or $recallReconciliationUnsafe) {
        $SourceStatus.feishuEventCandidatesRejected = @($state.candidates).Count
        return @()
    }

    foreach ($candidate in @($state.candidates)) {
        $withdrawnLater = $false
        foreach ($messageRef in @($candidate.messageRefs)) {
            if ($subsequentTombstoneRefs.ContainsKey([string]$messageRef)) {
                $withdrawnLater = $true
                break
            }
        }
        if ($withdrawnLater) {
            $SourceStatus.feishuEventCandidatesWithdrawn++
            continue
        }
        $candidateValid = (Test-FeishuReadOnlyPersistedCandidate $candidate @($mainSettings.sensitiveAliases))
        if (-not $candidateValid -or [string]$candidate.counterpartyRole -cne "group") {
            $SourceStatus.feishuEventCandidatesRejected++
            $SourceStatus.feishuEventReceiverStatus = "partial"
            continue
        }

        $disposition = [string]$candidate.reportDisposition
        if ([bool]$candidate.completionClaim -or
            (Test-FeishuCompletionClaim ([string]$candidate.safeSummary)) -or
            (Test-FeishuAmbiguousClaim ([string]$candidate.safeSummary))) {
            $disposition = "review_only"
        }
        $title = "与项目成员$(switch ([string]$candidate.communicationType) {
            "technical_discussion" { "讨论技术问题" }
            "collaboration" { "开展研发协作沟通" }
            "requirement_confirmation" { "确认需求" }
            default { "确认沟通结论" }
        })"
        $details = "沟通摘要：$([string]$candidate.safeSummary)；沟通类型：$(Get-FeishuCommunicationTypeText ([string]$candidate.communicationType))；结果：$(Get-FeishuCommunicationOutcomeText ([string]$candidate.outcome))"
        $eventKey = New-StableEventKey "feishu_event_group" "communication" @([string]$candidate.candidateId)
        [void]$events.Add((New-InternEvent `
            -Date $Date -Source "feishu_event_group" -Category "communication" -Actor "human" `
            -Title $title -Details $details -Evidence "" -Confidence "low" `
            -Include ($disposition -ceq "communication") -NeedsHumanReview $true -Relevance "medium" `
            -ArtifactType "communication" -EventKey $eventKey -ReportDisposition $disposition `
            -EventFingerprint $eventKey -SummaryOrigin "model"))
        $SourceStatus.feishuEventCandidatesAccepted++
    }
    return @($events.ToArray())
}

function Get-GitHubEvents {
    param(
        [object]$GitHubConfig,
        [string]$Date,
        [object]$SourceStatus = $null
    )

    $result = New-Object System.Collections.Generic.List[object]
    $enabled = Get-ConfigBool $GitHubConfig "enabled" $false
    if (-not $enabled) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "disabled"
        }
        return $result
    }

    $useGhCli = Get-ConfigBool $GitHubConfig "useGhCli" $true
    if (-not $useGhCli) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "unavailable: gh CLI disabled"
        }
        return $result
    }

    $ghCommand = Get-Command gh -ErrorAction SilentlyContinue
    if (-not $ghCommand) {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "unavailable: gh CLI not found"
        }
        return $result
    }

    try {
        & $ghCommand.Source auth status *> $null
        if ($LASTEXITCODE -eq 0) {
            if ($null -ne $SourceStatus) {
                $SourceStatus.githubStatus = "enabled"
            }
        } else {
            if ($null -ne $SourceStatus) {
                $SourceStatus.githubStatus = "unavailable: gh auth required"
            }
        }
    } catch {
        if ($null -ne $SourceStatus) {
            $SourceStatus.githubStatus = "unavailable: gh auth check failed"
        }
    }

    return $result
}
