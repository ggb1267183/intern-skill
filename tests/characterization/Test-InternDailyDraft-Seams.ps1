$ErrorActionPreference = "Stop"

$script:Passed = 0
$script:Failed = 0

function Write-TestUtf8File {
    param(
        [string]$Path,
        [string]$Content
    )

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false, $true)))
}

function Write-TestJson {
    param(
        [string]$Path,
        [object]$Value
    )

    Write-TestUtf8File $Path ($Value | ConvertTo-Json -Depth 20)
}

function Write-TestJsonLines {
    param(
        [string]$Path,
        [object[]]$Values
    )

    $lines = @($Values | ForEach-Object { $_ | ConvertTo-Json -Depth 20 -Compress })
    Write-TestUtf8File $Path ($lines -join [Environment]::NewLine)
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Assert-False {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { throw $Message }
}

function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)
    if ($Expected -is [array] -or $Actual -is [array]) {
        $expectedJson = $Expected | ConvertTo-Json -Compress
        $actualJson = $Actual | ConvertTo-Json -Compress
        if (-not [string]::Equals($expectedJson, $actualJson, [StringComparison]::Ordinal)) {
            throw $Message
        }
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) { throw $Message }
}

function Assert-Contains {
    param([string]$Text, [string]$Expected, [string]$Message)
    if ($Text.IndexOf($Expected, [StringComparison]::Ordinal) -lt 0) { throw $Message }
}

function Assert-NotContains {
    param([string]$Text, [string]$Unexpected, [string]$Message)
    if ($Text.IndexOf($Unexpected, [StringComparison]::Ordinal) -ge 0) { throw $Message }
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

function New-TestCodexRecord {
    param(
        [string]$Timestamp,
        [string]$Type,
        [string]$Role,
        [string]$Text
    )

    return [pscustomobject]@{
        timestamp = $Timestamp
        payload = [pscustomobject]@{
            type = $Type
            role = $Role
            content = @([pscustomobject]@{ text = $Text })
        }
    }
}

function ConvertTo-NativeArgument {
    param([string]$Value)
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

function Invoke-TestPowerShell {
    param(
        [string]$ScriptPath,
        [string[]]$Arguments
    )

    $powerShell = (Get-Command powershell.exe -ErrorAction Stop).Source
    $allArguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $ScriptPath) + @($Arguments)
    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $powerShell
    $startInfo.Arguments = (@($allArguments | ForEach-Object { ConvertTo-NativeArgument ([string]$_) }) -join " ")
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        return [pscustomobject]@{
            exitCode = [int]$process.ExitCode
            stdout = [string]$stdout
            stderr = [string]$stderr
        }
    } finally {
        $process.Dispose()
    }
}

function Get-MarkdownHeadings {
    param([string]$Text)
    return @($Text -split "`r?`n" | Where-Object { $_ -cmatch '^# ' })
}

function New-FilterEvent {
    param(
        [string]$Title,
        [string]$Relevance = "medium",
        [string]$Confidence = "medium",
        [string]$ReportDisposition = "standard"
    )

    return New-InternEvent `
        -Date "2026-07-10" -Source "manual" -Category "general" -Actor "human" `
        -Title $Title -Details $Title -Confidence $Confidence -Relevance $Relevance `
        -ArtifactType "document" -ReportDisposition $ReportDisposition
}

$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$generatorPath = Join-Path $repositoryRoot "scripts\New-InternDailyDraft.ps1"
$fixtureDate = "2026-07-10"
$fixtureStart = [datetime]::ParseExact($fixtureDate, "yyyy-MM-dd", $null)
$fixtureEnd = $fixtureStart.AddDays(1)
$tempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testRunId = [guid]::NewGuid().ToString("N")
$testRoot = Join-Path $tempBase ("intern-skill-v012-seam-" + $testRunId)
$originalAuthorDate = $env:GIT_AUTHOR_DATE
$originalCommitterDate = $env:GIT_COMMITTER_DATE

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    $sessionsRoot = Join-Path $testRoot ".codex\sessions"
    $activeSession = Join-Path $sessionsRoot "2026\07\10\rollout-11111111-1111-1111-1111-111111111111.jsonl"
    $archivedRoot = Join-Path $testRoot ".codex\archived_sessions"
    $archivedSession = Join-Path $archivedRoot "rollout-2026-07-10-22222222-2222-2222-2222-222222222222.jsonl"
    $sessionRecords = @(
        (New-TestCodexRecord "2026-07-10T09:00:00+08:00" "user_message" "user" "推进 seam 测试"),
        (New-TestCodexRecord "2026-07-10T09:05:00+08:00" "agent_message" "assistant" "检查 seam 测试")
    )
    Write-TestJsonLines $activeSession $sessionRecords
    Write-TestJsonLines $archivedSession $sessionRecords

    $manualDirectory = Join-Path $testRoot "manual-notes"
    $manualPath = Join-Path $manualDirectory "$fixtureDate.md"
    Write-TestUtf8File $manualPath "完善 seam characterization"

    $gitExecutable = (Get-Command git.exe -ErrorAction Stop).Source
    $gitRepository = Join-Path $testRoot "git-fixture"
    New-Item -ItemType Directory -Path $gitRepository -Force | Out-Null
    & $gitExecutable -C $gitRepository init *> $null
    Assert-Equal 0 $LASTEXITCODE "git init failed."
    Write-TestUtf8File (Join-Path $gitRepository "seam.txt") "seam fixture"
    & $gitExecutable -C $gitRepository add -- seam.txt
    Assert-Equal 0 $LASTEXITCODE "git add failed."
    $env:GIT_AUTHOR_DATE = "2026-07-10T10:00:00+08:00"
    $env:GIT_COMMITTER_DATE = "2026-07-10T10:00:00+08:00"
    & $gitExecutable -C $gitRepository -c "user.name=Intern Skill Tests" -c "user.email=tests@example.invalid" commit -m "test: characterize seam" *> $null
    Assert-Equal 0 $LASTEXITCODE "git commit failed."
    $env:GIT_AUTHOR_DATE = $originalAuthorDate
    $env:GIT_COMMITTER_DATE = $originalCommitterDate

    $disabledOutput = Join-Path $testRoot "output-disabled"
    $disabledConfigPath = Join-Path $testRoot "config-disabled.json"
    $disabledConfig = [ordered]@{
        timezone = "Asia/Shanghai"
        outputDirectory = $disabledOutput
        gitExecutable = $gitExecutable
        gitRepositories = @()
        filters = [ordered]@{
            includeKeywords = @("INCLUDE", "seam")
            projectKeywords = @("seam")
            excludeKeywords = @("EXCLUDE")
        }
        codex = [ordered]@{
            sessionsDirectory = (Join-Path $testRoot "empty-sessions")
            parseSessionContent = $true
            maxSessions = 0
            maxSessionLines = 100
        }
        feishu = [ordered]@{ enabled = $false }
        feishuCommunication = [ordered]@{ enabled = $false; recordsDirectory = "" }
        feishuReadOnlyCollection = [ordered]@{ enabled = $false }
        feishuEventReceiver = [ordered]@{ enabled = $false }
        github = [ordered]@{ enabled = $false; useGhCli = $true; repositories = @() }
    }
    New-Item -ItemType Directory -Path $disabledConfig.codex.sessionsDirectory -Force | Out-Null
    Write-TestJson $disabledConfigPath $disabledConfig

    $disabledDraftPath = [string](. $generatorPath -ConfigPath $disabledConfigPath -Date $fixtureDate)
    $disabledDraft = [IO.File]::ReadAllText($disabledDraftPath, (New-Object Text.UTF8Encoding($false, $true)))

    Invoke-Case "public CLI parameters and dot-source functions remain available" {
        $tokens = $null
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($generatorPath, [ref]$tokens, [ref]$errors)
        Assert-Equal 0 @($errors).Count "Generator AST has parse errors."
        $parameters = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        $expectedParameters = @("ConfigPath", "Date", "FeishuRunId")
        Assert-Equal $expectedParameters $parameters "Public parameter order changed."
        foreach ($name in @(
            "New-SourceStatus", "New-InternEvent", "Remove-DuplicateInternEvents",
            "Resolve-InternEventFilterPolicy", "Set-EventFilterState",
            "Get-InternFeishuPresentationPolicy", "Add-SourceStatusSection"
        )) {
            Assert-True ($null -ne (Get-Command $name -CommandType Function -ErrorAction SilentlyContinue)) "Dot-source function is unavailable: $name"
        }
    }

    Invoke-Case "all Feishu sources disabled hide human zero-value noise but retain policy states" {
        Assert-NotContains $disabledDraft "飞书沟通摘要" "Disabled Feishu summary noise was rendered."
        Assert-NotContains $disabledDraft "Feishu communication:" "Disabled manual communication status was rendered."
        Assert-NotContains $disabledDraft "Feishu read-only collection:" "Disabled polling status was rendered."
        Assert-NotContains $disabledDraft "Feishu long-connection events:" "Disabled event status was rendered."
        $disabledConfigObject = ($disabledConfig | ConvertTo-Json -Depth 20) | ConvertFrom-Json
        $policy = Get-InternFeishuPresentationPolicy $disabledConfigObject
        Assert-False $policy.includeHumanSummary "Disabled sources enabled the summary."
        Assert-False $policy.includeHumanSourceStatus "Disabled sources enabled SourceStatus."
        Assert-Equal "disabled" $policy.sourceStates.manualNotes "Manual source state was lost."
        Assert-Equal "disabled" $policy.sourceStates.manualCommunication "Communication source state was lost."
        Assert-Equal "disabled" $policy.sourceStates.readOnlyCollection "Polling source state was lost."
        Assert-Equal "disabled" $policy.sourceStates.eventReceiver "Event source state was lost."
    }

    Invoke-Case "each Feishu source independently enables human Feishu details" {
        foreach ($nodeName in @("feishu", "feishuCommunication", "feishuReadOnlyCollection", "feishuEventReceiver")) {
            $config = [pscustomobject]@{}
            $config | Add-Member -NotePropertyName $nodeName -NotePropertyValue ([pscustomobject]@{ enabled = $true })
            $policy = Get-InternFeishuPresentationPolicy $config
            Assert-True $policy.includeHumanSummary "Source did not enable summary visibility: $nodeName"
            Assert-True $policy.includeHumanSourceStatus "Source did not enable status visibility: $nodeName"
        }
    }

    Invoke-Case "exclude wins over include and high relevance without entering review" {
        $filters = [pscustomobject]@{ includeKeywords = @("INCLUDE"); excludeKeywords = @("EXCLUDE") }
        $both = New-FilterEvent "INCLUDE EXCLUDE" -Relevance "high"
        $high = New-FilterEvent "EXCLUDE" -Relevance "high"
        $result = @(Set-EventFilterState @($both, $high) $filters)
        foreach ($event in $result) {
            Assert-False $event.include "Excluded event entered the main report."
            Assert-False $event.needsHumanReview "Excluded event entered human review."
            Assert-Equal "excluded" $event.visibility "Excluded visibility lineage is missing."
            Assert-Equal "exclude_keyword" $event.reasonCode "Excluded reason lineage is missing."
        }
    }

    Invoke-Case "low relevance remains review-only when no exclude matches" {
        $filters = [pscustomobject]@{ includeKeywords = @("INCLUDE"); excludeKeywords = @("EXCLUDE") }
        $event = New-FilterEvent "ordinary evidence" -Relevance "low"
        [void](Set-EventFilterState @($event) $filters)
        Assert-False $event.include "Low relevance event entered the main report."
        Assert-True $event.needsHumanReview "Low relevance event skipped review."
        Assert-Equal "review_only" $event.visibility "Low relevance visibility changed."
        Assert-Equal "low_relevance" $event.reasonCode "Low relevance reason changed."
    }

    Invoke-Case "communication and review-only dispositions retain precedence over exclude" {
        $filters = [pscustomobject]@{ includeKeywords = @(); excludeKeywords = @("EXCLUDE") }
        $communication = New-FilterEvent "EXCLUDE" -ReportDisposition "communication"
        $review = New-FilterEvent "EXCLUDE" -ReportDisposition "review_only"
        [void](Set-EventFilterState @($communication, $review) $filters)
        Assert-True $communication.include "Communication disposition was excluded."
        Assert-Equal "report_disposition_communication" $communication.reasonCode "Communication reason changed."
        Assert-False $review.include "Review-only disposition entered the body."
        Assert-True $review.needsHumanReview "Review-only disposition skipped review."
        Assert-Equal "report_disposition_review_only" $review.reasonCode "Review-only reason changed."
    }

    Invoke-Case "excluded manual evidence is absent from body and human review" {
        $excludedNotes = Join-Path $testRoot "excluded-notes.md"
        Write-TestUtf8File $excludedNotes "INCLUDE EXCLUDE"
        $config = $disabledConfig | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $config.outputDirectory = Join-Path $testRoot "output-excluded"
        $config.feishu.enabled = $true
        $config.feishu | Add-Member -NotePropertyName manualNotesPath -NotePropertyValue $excludedNotes -Force
        $path = Join-Path $testRoot "config-excluded.json"
        Write-TestJson $path $config
        $draftPath = [string](. $generatorPath -ConfigPath $path -Date $fixtureDate)
        $draft = [IO.File]::ReadAllText($draftPath, (New-Object Text.UTF8Encoding($false, $true)))
        Assert-NotContains $draft "INCLUDE EXCLUDE" "Excluded lineage leaked into human Markdown."
    }

    $oldOutput = Join-Path $testRoot "output-v010"
    $oldConfigPath = Join-Path $testRoot "config-v010.json"
    $oldConfig = [ordered]@{
        timezone = "Asia/Shanghai"
        outputDirectory = $oldOutput
        gitExecutable = $gitExecutable
        gitRepositories = @($gitRepository)
        filters = [ordered]@{
            includeKeywords = @("seam", "测试", "完善", "characterization")
            projectKeywords = @("seam")
            excludeKeywords = @("EXCLUDE")
        }
        codex = [ordered]@{
            sessionsDirectory = $sessionsRoot
            parseSessionContent = $true
            maxSessions = 0
            maxSessionLines = 100
            maxTitleChars = 50
            maxDetailsChars = 200
        }
        feishu = [ordered]@{
            enabled = $true
            mode = "manual"
            manualNotesPath = ""
            manualNotesDirectory = $manualDirectory
        }
        github = [ordered]@{ enabled = $false; useGhCli = $true; repositories = @() }
    }
    Write-TestJson $oldConfigPath $oldConfig
    $oldDraftPath = [string](. $generatorPath -ConfigPath $oldConfigPath -Date $fixtureDate)
    $oldDraft = [IO.File]::ReadAllText($oldDraftPath, (New-Object Text.UTF8Encoding($false, $true)))

    Invoke-Case "v0.10 configuration, Git, Codex, Manual, and archived sessions remain compatible" {
        Assert-Contains $oldDraft "完善 seam characterization" "v0.10 manual note disappeared."
        Assert-Contains $oldDraft "Git repositories: 1 configured" "Git source status disappeared."
        Assert-Contains $oldDraft "2 sessions included" "Active and archived Codex sessions were not retained."
        $configObject = $oldConfig | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $status = New-SourceStatus
        $filters = Get-DefaultFilters $configObject
        $events = @(Get-CodexSessionEvents $configObject.codex $fixtureStart $fixtureEnd $fixtureDate $filters $status)
        Assert-Equal 2 $status.codexSessionsIncluded "Active and archived session count changed."
        Assert-Equal 2 $events.Count "Unexpected Codex event count."
    }

    Invoke-Case "exact dedup collapses while collisions remain reviewable" {
        $exactStatus = New-SourceStatus
        $first = New-InternEvent -Date $fixtureDate -Source "git" -Category "test" -Actor "human" -Title "same" -ArtifactType "test" -EventKey "fixture|exact"
        $second = New-InternEvent -Date $fixtureDate -Source "git" -Category "test" -Actor "human" -Title "same" -ArtifactType "test" -EventKey "fixture|exact"
        $exact = @(Remove-DuplicateInternEvents @($first, $second) $exactStatus $true)
        Assert-Equal 1 $exact.Count "Exact duplicate was not collapsed."
        Assert-Equal 2 $exact[0].duplicateCount "Duplicate count changed."

        $collisionStatus = New-SourceStatus
        $left = New-InternEvent -Date $fixtureDate -Source "git" -Category "test" -Actor "human" -Title "left" -ArtifactType "test" -EventKey "fixture|collision"
        $right = New-InternEvent -Date $fixtureDate -Source "git" -Category "test" -Actor "human" -Title "right" -ArtifactType "test" -EventKey "fixture|collision"
        $collision = @(Remove-DuplicateInternEvents @($left, $right) $collisionStatus $true)
        Assert-Equal 2 $collision.Count "Collision event was discarded."
        Assert-Equal 1 $collisionStatus.dedupKeyCollisions "Collision count changed."
        Assert-True ($collision[0].needsHumanReview -and $collision[1].needsHumanReview) "Collision skipped review."
    }

    Invoke-Case "Markdown remains strict UTF-8 with the fixed ten sections" {
        $bytes = [IO.File]::ReadAllBytes($oldDraftPath)
        $offset = 0
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $offset = 3
        }
        $strict = New-Object Text.UTF8Encoding($false, $true)
        [void]$strict.GetString($bytes, $offset, $bytes.Length - $offset)
        $expected = @(
            "# 今日摘要", "# 今日完成工作", "# 沟通与协作", "# 遇到的问题",
            "# Agent解决部分", "# 人工介入点", "# 失败原因", "# 明日改进计划",
            "# 数据源状态", "# 人工确认区"
        )
        Assert-Equal $expected (Get-MarkdownHeadings $oldDraft) "Markdown section contract changed."
    }

    Invoke-Case "direct CLI success and generic failure behavior remain stable" {
        $success = Invoke-TestPowerShell $generatorPath @("-ConfigPath", $disabledConfigPath, "-Date", $fixtureDate)
        Assert-Equal 0 $success.exitCode "Generator CLI success exit code changed."
        Assert-True ([string]::IsNullOrWhiteSpace($success.stderr)) "Generator CLI success emitted stderr."
        $successPath = $success.stdout.Trim()
        Assert-True (Test-Path -LiteralPath $successPath -PathType Leaf) "Generator CLI did not return a draft path."

        $missingConfig = Join-Path $testRoot "missing-config.json"
        $failure = Invoke-TestPowerShell $generatorPath @("-ConfigPath", $missingConfig, "-Date", $fixtureDate)
        Assert-Equal 1 $failure.exitCode "Generator CLI failure exit code changed."
        Assert-Equal "Intern daily draft generation failed." $failure.stderr.Trim() "Generic failure text changed."
        Assert-False ($failure.stderr.Contains($missingConfig)) "Failure text leaked ConfigPath."
        Assert-False ($failure.stderr.Contains($generatorPath)) "Failure text leaked the script path."
    }
} finally {
    $env:GIT_AUTHOR_DATE = $originalAuthorDate
    $env:GIT_COMMITTER_DATE = $originalCommitterDate
    if (Test-Path -LiteralPath $testRoot) {
        $resolved = [IO.Path]::GetFullPath($testRoot)
        $resolvedParent = [IO.Path]::GetFullPath((Split-Path -Parent $resolved))
        $leaf = Split-Path -Leaf $resolved
        if (-not [string]::Equals($resolvedParent.TrimEnd('\'), $tempBase.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or
            -not $leaf.StartsWith("intern-skill-v012-seam-", [StringComparison]::Ordinal)) {
            throw "Refusing to remove an unexpected characterization directory."
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

Write-Host ""
Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) { exit 1 }
Write-Host "All v0.12 seam characterization tests passed."
