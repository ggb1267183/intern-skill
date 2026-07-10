$ErrorActionPreference = "Stop"

$script:TestsPassed = 0
$script:TestsFailed = 0
$script:TestGitExecutable = ""

function Write-TestUtf8File {
    param(
        [string]$Path,
        [string]$Content
    )

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8WithoutBom)
}

function Write-TestJsonFile {
    param(
        [string]$Path,
        [object]$Value
    )

    Write-TestUtf8File $Path ($Value | ConvertTo-Json -Depth 12)
}

function Write-TestJsonLines {
    param(
        [string]$Path,
        [object[]]$Records
    )

    $lines = @($Records | ForEach-Object { $_ | ConvertTo-Json -Depth 12 -Compress })
    Write-TestUtf8File $Path ($lines -join [System.Environment]::NewLine)
}

function Assert-TestEqual {
    param(
        [object]$Expected,
        [object]$Actual,
        [string]$Message
    )

    if ($Expected -ne $Actual) {
        throw "$Message Expected=[$Expected] Actual=[$Actual]"
    }
}

function Assert-TestTrue {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-TestCase {
    param(
        [string]$Name,
        [scriptblock]$Body
    )

    try {
        & $Body
        $script:TestsPassed++
        Write-Host "[PASS] $Name"
    } catch {
        $script:TestsFailed++
        Write-Host "[FAIL] $Name"
        Write-Host "       $($_.Exception.Message)"
        if (-not [string]::IsNullOrWhiteSpace($_.ScriptStackTrace)) {
            Write-Host "       $($_.ScriptStackTrace)"
        }
    }
}

function Invoke-TestGit {
    param([string[]]$Arguments)

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = @(& $script:TestGitExecutable @Arguments 2>&1)
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($exitCode -ne 0) {
        $outputText = $output -join [System.Environment]::NewLine
        throw "git command failed ($exitCode): git $($Arguments -join ' ') $([System.Environment]::NewLine)$outputText"
    }
    return $output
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
            content = @(
                [pscustomobject]@{
                    text = $Text
                }
            )
        }
    }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$generatorPath = Join-Path $repositoryRoot "scripts\New-InternDailyDraft.ps1"
$fixtureDate = "2026-07-10"
$fixtureStart = [datetime]::ParseExact($fixtureDate, "yyyy-MM-dd", $null)
$fixtureEnd = $fixtureStart.AddDays(1)
$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testRoot = Join-Path $tempBase ("intern-skill-v09-离线 测试-" + [guid]::NewGuid().ToString("N"))
$originalAuthorDate = $env:GIT_AUTHOR_DATE
$originalCommitterDate = $env:GIT_COMMITTER_DATE
$fatalFailure = $false

try {
    if (-not (Test-Path -LiteralPath $generatorPath -PathType Leaf)) {
        throw "Generator not found: $generatorPath"
    }

    $gitCommand = Get-Command git -ErrorAction SilentlyContinue
    if (-not $gitCommand) {
        throw "git executable is required for the offline Git fixture."
    }
    $script:TestGitExecutable = $gitCommand.Source

    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    $repoPath = Join-Path $testRoot "中文 空格\项目 Repo"
    New-Item -ItemType Directory -Path $repoPath -Force | Out-Null
    Invoke-TestGit -Arguments @("-C", $repoPath, "init") | Out-Null

    $sourcePath = Join-Path $repoPath "src\main.cpp"
    Write-TestUtf8File $sourcePath "int main() { return 0; }"
    Invoke-TestGit -Arguments @("-C", $repoPath, "add", "--", "src/main.cpp") | Out-Null

    $env:GIT_AUTHOR_DATE = "2026-07-10T09:00:00"
    $env:GIT_COMMITTER_DATE = "2026-07-10T09:00:00"
    Invoke-TestGit -Arguments @(
        "-C", $repoPath,
        "-c", "user.name=Intern Skill Tests",
        "-c", "user.email=tests@example.invalid",
        "commit", "-m", "feature: improve intern-skill log generation"
    ) | Out-Null
    $env:GIT_AUTHOR_DATE = $originalAuthorDate
    $env:GIT_COMMITTER_DATE = $originalCommitterDate

    $workspacePath = Join-Path $repoPath "tests\workspace_test.cpp"
    Write-TestUtf8File $workspacePath "void workspace_test() {}"

    $manualDirectory = Join-Path $testRoot "中文 空格\人工笔记"
    $manualPath = Join-Path $manualDirectory "$fixtureDate.md"
    Write-TestUtf8File $manualPath (@(
        "完善intern-skill日志生成能力",
        "完善intern-skill日志生成能力",
        "整理intern-skill测试文档",
        "补充intern-skill配置说明"
    ) -join [System.Environment]::NewLine)

    $sessionsDirectory = Join-Path $testRoot "中文 空格\Codex Sessions"
    $datedSessionsDirectory = Join-Path $sessionsDirectory "2026\07\10"
    $sessionAPath = Join-Path $datedSessionsDirectory "session-a.jsonl"
    $sessionBPath = Join-Path $datedSessionsDirectory "session-b.jsonl"
    $sessionRecords = @(
        (New-TestCodexRecord "2026-07-10T10:00:00" "user_message" "user" "完善 intern-skill 测试"),
        (New-TestCodexRecord "2026-07-10T10:05:00" "agent_message" "assistant" "完成 intern-skill 测试整理")
    )
    Write-TestJsonLines $sessionAPath $sessionRecords
    Write-TestJsonLines $sessionBPath $sessionRecords

    $oldOutputDirectory = Join-Path $testRoot "中文 空格\输出 旧配置"
    $oldConfigPath = Join-Path $testRoot "中文 空格\config old.json"
    $repoPathCaseVariant = $repoPath.ToUpperInvariant()
    $oldConfigFixture = [ordered]@{
        timezone = "Asia/Shanghai"
        outputDirectory = $oldOutputDirectory
        gitExecutable = $script:TestGitExecutable
        gitRepositories = @($repoPath, $repoPathCaseVariant)
        filters = [ordered]@{
            includeKeywords = @("intern-skill", "测试", "文档", "配置", "代码")
            projectKeywords = @("intern-skill")
            excludeKeywords = @("无关项目")
        }
        codex = [ordered]@{
            sessionsDirectory = $sessionsDirectory
            parseSessionContent = $true
            maxSessions = 20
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
        github = [ordered]@{
            enabled = $false
            useGhCli = $true
            repositories = @()
        }
    }
    Write-TestJsonFile $oldConfigPath $oldConfigFixture

    $oldConfigRaw = Get-Content -LiteralPath $oldConfigPath -Raw -Encoding UTF8
    $fixtureConfig = $oldConfigRaw | ConvertFrom-Json
    $oldDraftPath = . $generatorPath -ConfigPath $oldConfigPath -Date $fixtureDate
    $oldDraftPath = [string]$oldDraftPath
    $oldDraftContent = Get-Content -LiteralPath $oldDraftPath -Raw -Encoding UTF8
    $filters = Get-DefaultFilters $fixtureConfig
    $script:InternIncludeKeywords = @($filters.includeKeywords)
    $script:InternProjectKeywords = @($filters.projectKeywords)

    Invoke-TestCase "旧 config 缺少新增节点时仍可运行" {
        Assert-TestTrue (-not $oldConfigRaw.Contains('"deduplication"')) "Fixture unexpectedly contains deduplication config."
        Assert-TestTrue (-not $oldConfigRaw.Contains('"summary"')) "Fixture unexpectedly contains summary config."
        Assert-TestTrue (Test-Path -LiteralPath $oldDraftPath -PathType Leaf) "Old config did not generate a draft."
        Assert-TestTrue ($oldDraftContent.Contains("# 今日摘要")) "Default summary was not enabled for the old config."
        $pipelineLine = @($oldDraftContent -split '\r?\n' | Where-Object { $_ -like "- Event pipeline:*" } | Select-Object -First 1)
        Assert-TestEqual 1 $pipelineLine.Count "Event pipeline status line is missing."
        $match = [regex]::Match([string]$pipelineLine[0], '(\d+) duplicates collapsed')
        Assert-TestTrue $match.Success "Old config output does not report duplicate counts."
        Assert-TestTrue ([int]$match.Groups[1].Value -gt 0) "Old config did not use default deduplication."
    }

    Invoke-TestCase "Manual 完全重复行折叠" {
        $status = New-SourceStatus
        $events = @(Get-ManualFeishuEvents $fixtureConfig.feishu $fixtureDate $status)
        Assert-TestEqual 4 $events.Count "Manual fixture event count is incorrect before dedup."

        $dedupStatus = New-SourceStatus
        $deduped = @(Remove-DuplicateInternEvents $events $dedupStatus $true)
        Assert-TestEqual 3 $deduped.Count "Manual duplicate line was not collapsed."
        Assert-TestEqual 1 $dedupStatus.duplicatesCollapsed "Manual duplicate collapse count is incorrect."
        $primary = @($deduped | Where-Object { $_.title -eq "完善intern-skill日志生成能力" })
        Assert-TestEqual 1 $primary.Count "Manual canonical event count is incorrect."
        Assert-TestEqual 2 $primary[0].duplicateCount "Manual duplicateCount is incorrect."
    }

    Invoke-TestCase "Git 相同 commit 折叠且 commit 与 workspace 保留" {
        $status = New-SourceStatus
        $firstScan = @(Get-GitEvents $repoPath $fixtureStart $fixtureEnd $fixtureDate $status)
        $secondScan = @(Get-GitEvents $repoPathCaseVariant $fixtureStart $fixtureEnd $fixtureDate $status)
        $rawEvents = @($firstScan + $secondScan)
        Assert-TestEqual 4 $rawEvents.Count "Expected one commit and one workspace event from each Git scan."

        $dedupStatus = New-SourceStatus
        $deduped = @(Remove-DuplicateInternEvents $rawEvents $dedupStatus $true)
        Assert-TestEqual 2 $deduped.Count "Git duplicate events were not collapsed correctly."
        Assert-TestEqual 2 $dedupStatus.duplicatesCollapsed "Git duplicate collapse count is incorrect."

        $commitEvents = @($deduped | Where-Object { $_.eventKey -like "git|commit|*" })
        $workspaceEvents = @($deduped | Where-Object { $_.eventKey -like "git|workspace|*" })
        Assert-TestEqual 1 $commitEvents.Count "Canonical Git commit event is missing."
        Assert-TestEqual 1 $workspaceEvents.Count "Canonical Git workspace event is missing."
        Assert-TestEqual 2 $commitEvents[0].duplicateCount "Git commit duplicateCount is incorrect."
        Assert-TestEqual 2 $workspaceEvents[0].duplicateCount "Git workspace duplicateCount is incorrect."
        Assert-TestTrue ($commitEvents[0].eventKey -ne $workspaceEvents[0].eventKey) "Commit and workspace event keys must differ."
    }

    Invoke-TestCase "不同 Codex session 即使标题相同也保留" {
        $status = New-SourceStatus
        $events = @(Get-CodexSessionEvents $fixtureConfig.codex $fixtureStart $fixtureEnd $fixtureDate $filters $status)
        Assert-TestEqual 2 $events.Count "Codex fixture should produce one event per session."
        Assert-TestEqual $events[0].title $events[1].title "Codex fixture titles should be identical."
        Assert-TestTrue ($events[0].eventKey -ne $events[1].eventKey) "Different Codex sessions must have different event keys."

        $dedupStatus = New-SourceStatus
        $deduped = @(Remove-DuplicateInternEvents $events $dedupStatus $true)
        Assert-TestEqual 2 $deduped.Count "Different Codex sessions were incorrectly merged."
        Assert-TestEqual 0 $dedupStatus.duplicatesCollapsed "Codex duplicate count should remain zero."
    }

    Invoke-TestCase "Git Codex Manual 标题相同但不合并" {
        $gitEvents = @(Get-GitEvents $repoPath $fixtureStart $fixtureEnd $fixtureDate (New-SourceStatus))
        $codexEvents = @(Get-CodexSessionEvents $fixtureConfig.codex $fixtureStart $fixtureEnd $fixtureDate $filters (New-SourceStatus))
        $manualEvents = @(Get-ManualFeishuEvents $fixtureConfig.feishu $fixtureDate (New-SourceStatus))

        $gitEvent = @($gitEvents | Where-Object { $_.eventKey -like "git|commit|*" } | Select-Object -First 1)[0]
        $codexEvent = @($codexEvents | Select-Object -First 1)[0]
        $manualEvent = @($manualEvents | Where-Object { $_.title -eq "完善intern-skill日志生成能力" } | Select-Object -First 1)[0]
        Assert-TestTrue ($null -ne $gitEvent -and $null -ne $codexEvent -and $null -ne $manualEvent) "Cross-source fixtures are incomplete."

        $sharedTitle = "跨来源同标题事件"
        $gitShared = New-InternEvent -Date $fixtureDate -Source "git" -Category "skill" -Actor "human" -Title $sharedTitle -Confidence "high" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "source_code" -EventKey $gitEvent.eventKey
        $codexShared = New-InternEvent -Date $fixtureDate -Source "codex" -Category "skill" -Actor "agent" -Title $sharedTitle -Confidence "medium" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "source_code" -EventKey $codexEvent.eventKey
        $manualShared = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "skill" -Actor "human" -Title $sharedTitle -Confidence "medium" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "source_code" -EventKey $manualEvent.eventKey

        $dedupStatus = New-SourceStatus
        $deduped = @(Remove-DuplicateInternEvents @($gitShared, $codexShared, $manualShared) $dedupStatus $true)
        Assert-TestEqual 3 $deduped.Count "Cross-source events with matching titles were incorrectly merged."
        Assert-TestEqual 0 $dedupStatus.duplicatesCollapsed "Cross-source events must not increment duplicate count."
    }

    Invoke-TestCase "eventKey 冲突保留事件并进入人工确认" {
        $sharedKey = New-StableEventKey "git" "commit" @($repoPath, "collision-fixture")
        $first = New-InternEvent -Date $fixtureDate -Source "git" -Category "skill" -Actor "human" -Title "事件键冲突 A" -Confidence "high" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "source_code" -EventKey $sharedKey
        $second = New-InternEvent -Date $fixtureDate -Source "git" -Category "skill" -Actor "human" -Title "事件键冲突 B" -Confidence "high" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "source_code" -EventKey $sharedKey

        $status = New-SourceStatus
        $result = @(Remove-DuplicateInternEvents @($first, $second) $status $true)
        Assert-TestEqual 2 $result.Count "Colliding events must both be retained."
        Assert-TestEqual 0 $status.duplicatesCollapsed "Colliding events must not be counted as collapsed."
        Assert-TestEqual 1 $status.dedupKeyCollisions "Collision count is incorrect."
        Assert-TestTrue ($result[0].needsHumanReview -and $result[1].needsHumanReview) "Colliding events must enter human review."
    }

    $summaryOutputDirectory = Join-Path $testRoot "中文 空格\输出 Summary"
    $summaryConfigPath = Join-Path $testRoot "中文 空格\config summary.json"
    $summaryConfigFixture = $oldConfigRaw | ConvertFrom-Json
    $summaryConfigFixture.outputDirectory = $summaryOutputDirectory
    $summaryConfigFixture | Add-Member -NotePropertyName "deduplication" -NotePropertyValue ([pscustomobject]@{ enabled = $true })
    $summaryConfigFixture | Add-Member -NotePropertyName "summary" -NotePropertyValue ([pscustomobject]@{ enabled = $true; maxItems = 2 })
    Write-TestJsonFile $summaryConfigPath $summaryConfigFixture

    Invoke-TestCase "summary.maxItems 限制且结果确定" {
        $firstDraftPath = [string](& $generatorPath -ConfigPath $summaryConfigPath -Date $fixtureDate)
        $firstContent = Get-Content -LiteralPath $firstDraftPath -Raw -Encoding UTF8
        $summaryLine = @($firstContent -split '\r?\n' | Where-Object { $_ -like "- 工作重点：*" } | Select-Object -First 1)
        Assert-TestEqual 1 $summaryLine.Count "Summary focus line is missing."
        $prefix = "- 工作重点："
        $items = @(($summaryLine[0].Substring($prefix.Length)) -split "；")
        Assert-TestEqual 2 $items.Count "summary.maxItems was not applied."

        $secondDraftPath = [string](& $generatorPath -ConfigPath $summaryConfigPath -Date $fixtureDate)
        $secondContent = Get-Content -LiteralPath $secondDraftPath -Raw -Encoding UTF8
        $secondSummaryLine = @($secondContent -split '\r?\n' | Where-Object { $_ -like "- 工作重点：*" } | Select-Object -First 1)
        Assert-TestEqual $summaryLine[0] $secondSummaryLine[0] "Summary focus ordering is not deterministic."
    }

    Invoke-TestCase "中文 空格和大小写路径兼容" {
        Assert-TestTrue ($testRoot.Contains("离线 测试")) "Temporary root does not contain the expected Chinese and space fixture."
        Assert-TestTrue (Test-Path -LiteralPath $repoPath -PathType Container) "Chinese and space repository path is unavailable."
        Assert-TestTrue (Test-Path -LiteralPath $repoPathCaseVariant -PathType Container) "Case-variant repository path is unavailable on Windows."
        Assert-TestEqual (Get-StableEventHash $repoPath) (Get-StableEventHash $repoPathCaseVariant) "Case-variant paths should normalize to the same identity."
        Assert-TestTrue (Test-Path -LiteralPath $oldDraftPath -PathType Leaf) "Draft was not generated under a Chinese and space output path."
    }
} catch {
    $fatalFailure = $true
    $script:TestsFailed++
    Write-Host "[FATAL] Test setup or execution failed."
    Write-Host "        $($_.Exception.Message)"
    if (-not [string]::IsNullOrWhiteSpace($_.ScriptStackTrace)) {
        Write-Host "        $($_.ScriptStackTrace)"
    }
} finally {
    $env:GIT_AUTHOR_DATE = $originalAuthorDate
    $env:GIT_COMMITTER_DATE = $originalCommitterDate

    try {
        $resolvedTestRoot = [System.IO.Path]::GetFullPath($testRoot)
        if (-not $resolvedTestRoot.StartsWith($tempBase, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove unexpected test path: $resolvedTestRoot"
        }
        if (Test-Path -LiteralPath $resolvedTestRoot) {
            Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
        }
    } catch {
        $script:TestsFailed++
        Write-Host "[FAIL] Temporary fixture cleanup"
        Write-Host "       $($_.Exception.Message)"
    }
}

Write-Host ""
Write-Host "Passed: $($script:TestsPassed)"
Write-Host "Failed: $($script:TestsFailed)"

if ($fatalFailure -or $script:TestsFailed -gt 0) {
    exit 1
}

Write-Host "All offline tests passed."
