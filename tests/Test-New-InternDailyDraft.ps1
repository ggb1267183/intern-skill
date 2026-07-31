$ErrorActionPreference = "Stop"

$script:TestsPassed = 0
$script:TestsFailed = 0
$script:TestGitExecutable = ""
$script:TestWindowsPowerShellExecutable = ""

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

    if ([object]::ReferenceEquals($Expected, $null) -or [object]::ReferenceEquals($Actual, $null)) {
        if (-not [object]::ReferenceEquals($Expected, $Actual)) {
            throw "$Message Nullability differs."
        }
        return
    }
    if (-not [object]::ReferenceEquals($Expected.GetType(), $Actual.GetType())) {
        throw "$Message ExpectedType=[$($Expected.GetType().FullName)] ActualType=[$($Actual.GetType().FullName)]"
    }
    if ($Expected -is [string]) {
        if (-not [string]::Equals([string]$Expected, [string]$Actual, [System.StringComparison]::Ordinal)) {
            throw "$Message String values differ under ordinal comparison."
        }
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) {
        throw "$Message Values differ."
    }
}

function Assert-TestBytesEqual {
    param(
        [byte[]]$Expected,
        [byte[]]$Actual,
        [string]$Message
    )

    if ([object]::ReferenceEquals($Expected, $null) -or [object]::ReferenceEquals($Actual, $null)) {
        if (-not [object]::ReferenceEquals($Expected, $Actual)) {
            throw "$Message Byte array nullability differs."
        }
        return
    }
    if ($Expected.Length -ne $Actual.Length) {
        throw "$Message Byte lengths differ."
    }
    for ($index = 0; $index -lt $Expected.Length; $index++) {
        if ($Expected[$index] -ne $Actual[$index]) {
            throw "$Message Bytes differ at index $index."
        }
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

function Assert-TestFalse {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if ($Condition) {
        throw $Message
    }
}

function Assert-TestContains {
    param(
        [string]$Text,
        [string]$Expected,
        [string]$Message
    )

    if ($Text.IndexOf($Expected, [System.StringComparison]::Ordinal) -lt 0) {
        throw $Message
    }
}

function Assert-TestNotContains {
    param(
        [string]$Text,
        [string]$Unexpected,
        [string]$Message
    )

    if ($Text.IndexOf($Unexpected, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        throw $Message
    }
}

function New-TestCommunicationRecord {
    param(
        [string]$RecordId = "fc-00000000000000000000000000000001",
        [string]$OccurredAt = "2026-07-10T09:30:00+08:00",
        [string]$CounterpartyRole = "mentor",
        [string]$CommunicationType = "technical_discussion",
        [string]$SafeSummary = "讨论解析器边界处理",
        [string]$Outcome = "discussed",
        [string]$Scope = "engineering"
    )

    return [pscustomobject][ordered]@{
        schemaVersion = 1
        recordId = $RecordId
        occurredAt = $OccurredAt
        counterpartyRole = $CounterpartyRole
        communicationType = $CommunicationType
        safeSummary = $SafeSummary
        outcome = $Outcome
        scope = $Scope
    }
}

function Get-TestMarkdownSection {
    param(
        [string]$Content,
        [string]$Heading
    )

    $pattern = '(?ms)^# ' + [regex]::Escape($Heading) + '\r?\n(.*?)(?=^# |\z)'
    $match = [regex]::Match($Content, $pattern)
    if (-not $match.Success) {
        return ""
    }
    return $match.Groups[1].Value
}

function Read-TestStrictUtf8Markdown {
    param(
        [string]$Path,
        [string]$RequiredChineseFixture
    )

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 4 -and
        (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE -and $bytes[2] -eq 0x00 -and $bytes[3] -eq 0x00) -or
         ($bytes[0] -eq 0x00 -and $bytes[1] -eq 0x00 -and $bytes[2] -eq 0xFE -and $bytes[3] -eq 0xFF))) {
        throw "Markdown must not use a UTF-32 BOM."
    }
    if ($bytes.Length -ge 2 -and
        (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or
         ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))) {
        throw "Markdown must not use a UTF-16 BOM."
    }

    $offset = 0
    if ($bytes.Length -ge 3 -and
        $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $offset = 3
    }
    if ($bytes.Length -ge ($offset + 3) -and
        $bytes[$offset] -eq 0xEF -and $bytes[$offset + 1] -eq 0xBB -and $bytes[$offset + 2] -eq 0xBF) {
        throw "Markdown must contain at most one leading UTF-8 BOM."
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $text = $strictUtf8.GetString($bytes, $offset, $bytes.Length - $offset)
    } catch {
        throw "Markdown is not strict UTF-8."
    }
    if ($text.IndexOf([char]0x0000) -ge 0 -or $text.IndexOf([char]0xFEFF) -ge 0) {
        throw "Markdown contains a UTF-16/UTF-32 or misplaced BOM marker."
    }
    Assert-TestContains $text "# 今日摘要" "Strict UTF-8 Markdown is missing the fixed title."
    Assert-TestContains $text $RequiredChineseFixture "Strict UTF-8 Markdown is missing the Chinese fixture."
    return $text
}

function Assert-TestReviewOnlyMarkdown {
    param(
        [string]$Content,
        [string]$SafeSummary
    )

    $reviewHeadingIndex = $Content.IndexOf("# 人工确认区", [System.StringComparison]::Ordinal)
    Assert-TestTrue ($reviewHeadingIndex -ge 0) "Human confirmation heading is missing."
    $outsideReview = $Content.Substring(0, $reviewHeadingIndex)
    $communicationSection = Get-TestMarkdownSection $Content "沟通与协作"
    $summarySection = Get-TestMarkdownSection $Content "今日摘要"
    $reviewSection = Get-TestMarkdownSection $Content "人工确认区"
    Assert-TestNotContains $outsideReview $SafeSummary "A review-only summary appeared outside human confirmation."
    Assert-TestNotContains $communicationSection $SafeSummary "A review-only summary entered the communication body."
    Assert-TestNotContains $summarySection $SafeSummary "A review-only summary entered the deterministic summary."
    Assert-TestContains $reviewSection $SafeSummary "A review-only summary is missing from human confirmation."
    Assert-TestContains $summarySection "飞书沟通摘要 0 项" "A review-only summary increased the body communication count."
}

function Assert-TestOutcomeMarkdown {
    param(
        [string]$Content,
        [object[]]$Cases
    )

    $communicationSection = Get-TestMarkdownSection $Content "沟通与协作"
    foreach ($case in @($Cases)) {
        $matchingLines = @($communicationSection -split '\r?\n' | Where-Object {
            $_.IndexOf("沟通摘要：$($case.summary)", [System.StringComparison]::Ordinal) -ge 0
        })
        Assert-TestEqual 1 $matchingLines.Count "An outcome fixture did not render exactly once."
        Assert-TestContains $matchingLines[0] $case.expected "An outcome fixture rendered the wrong result text."
        foreach ($otherCase in @($Cases | Where-Object { $_.outcome -ne $case.outcome })) {
            Assert-TestNotContains $matchingLines[0] $otherCase.expected "Outcome mappings were cross-wired in one Markdown line."
        }
    }
    $summarySection = Get-TestMarkdownSection $Content "今日摘要"
    Assert-TestContains $summarySection "飞书沟通摘要 $($Cases.Count) 项" "The final Markdown communication count is incorrect."
}

function Get-TestGeneratorSourceText {
    param([string]$GeneratorPath)

    $sourcePaths = New-Object System.Collections.Generic.List[string]
    [void]$sourcePaths.Add($GeneratorPath)
    $moduleRoot = Join-Path (Split-Path -Parent $GeneratorPath) "InternDailyDraft"
    if (Test-Path -LiteralPath $moduleRoot -PathType Container) {
        foreach ($modulePath in @(Get-ChildItem -LiteralPath $moduleRoot -Filter "*.ps1" -File |
                Sort-Object Name |
                Select-Object -ExpandProperty FullName)) {
            [void]$sourcePaths.Add($modulePath)
        }
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    return (@($sourcePaths.ToArray() | ForEach-Object {
        [System.IO.File]::ReadAllText($_, $strictUtf8)
    }) -join [System.Environment]::NewLine)
}

function New-TestGeneratorShadow {
    param(
        [string]$Root,
        [string]$Name,
        [string]$RepositoryRoot
    )

    $shadowRoot = Join-Path $Root $Name
    $scriptsDirectory = Join-Path $shadowRoot "scripts"
    New-Item -ItemType Directory -Path $scriptsDirectory -Force | Out-Null
    $shadowGenerator = Join-Path $scriptsDirectory "New-InternDailyDraft.ps1"
    $shadowCommon = Join-Path $scriptsDirectory "FeishuCommunication.Common.ps1"
    $shadowReadOnlyCommon = Join-Path $scriptsDirectory "FeishuReadOnly.Common.ps1"
    $shadowCredentialCommon = Join-Path $scriptsDirectory "InternCredential.Common.ps1"
    $shadowOpenAICommon = Join-Path $scriptsDirectory "DeepSeekCommunicationExtraction.Common.ps1"
    $shadowEventSettingsCommon = Join-Path $scriptsDirectory "FeishuEventSettings.Common.ps1"
    $shadowEventStateCommon = Join-Path $scriptsDirectory "FeishuEventState.Common.ps1"
    $shadowModules = Join-Path $scriptsDirectory "InternDailyDraft"
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\New-InternDailyDraft.ps1") -Destination $shadowGenerator
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\FeishuCommunication.Common.ps1") -Destination $shadowCommon
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\FeishuReadOnly.Common.ps1") -Destination $shadowReadOnlyCommon
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\InternCredential.Common.ps1") -Destination $shadowCredentialCommon
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\DeepSeekCommunicationExtraction.Common.ps1") -Destination $shadowOpenAICommon
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\FeishuEventSettings.Common.ps1") -Destination $shadowEventSettingsCommon
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot "scripts\FeishuEventState.Common.ps1") -Destination $shadowEventStateCommon
    New-Item -ItemType Directory -Path $shadowModules -Force | Out-Null
    foreach ($modulePath in @(Get-ChildItem -LiteralPath (Join-Path $RepositoryRoot "scripts\InternDailyDraft") -Filter "*.ps1" -File)) {
        Copy-Item -LiteralPath $modulePath.FullName -Destination (Join-Path $shadowModules $modulePath.Name)
    }
    return [pscustomobject]@{
        root = $shadowRoot
        generator = $shadowGenerator
        common = $shadowCommon
    }
}

function Set-TestShadowMutation {
    param(
        [string]$Path,
        [string]$Original,
        [string]$Replacement
    )

    $candidatePaths = New-Object System.Collections.Generic.List[string]
    [void]$candidatePaths.Add($Path)
    if ([string]::Equals(
            [System.IO.Path]::GetFileName($Path),
            "New-InternDailyDraft.ps1",
            [System.StringComparison]::OrdinalIgnoreCase)) {
        $moduleRoot = Join-Path (Split-Path -Parent $Path) "InternDailyDraft"
        if (Test-Path -LiteralPath $moduleRoot -PathType Container) {
            foreach ($modulePath in @(Get-ChildItem -LiteralPath $moduleRoot -Filter "*.ps1" -File | Sort-Object Name)) {
                [void]$candidatePaths.Add($modulePath.FullName)
            }
        }
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $effectiveOriginal = $Original.Replace("`r`n", "`n")
    $effectiveReplacement = $Replacement.Replace("`r`n", "`n")
    $matches = New-Object System.Collections.Generic.List[object]
    foreach ($candidatePath in $candidatePaths.ToArray()) {
        $candidateText = [System.IO.File]::ReadAllText($candidatePath, $strictUtf8)
        $candidateNormalizedText = $candidateText.Replace("`r`n", "`n")
        $candidateOccurrences = [regex]::Matches(
            $candidateNormalizedText,
            [regex]::Escape($effectiveOriginal)
        ).Count
        if ($candidateOccurrences -gt 0) {
            [void]$matches.Add([pscustomobject]@{
                path = $candidatePath
                text = $candidateNormalizedText
                occurrences = $candidateOccurrences
            })
        }
    }
    $occurrences = [int](($matches.ToArray() | Measure-Object -Property occurrences -Sum).Sum)
    Assert-TestEqual 1 $occurrences "The requested shadow mutation target must be unique."

    $match = $matches[0]
    $originalBytes = [System.IO.File]::ReadAllBytes($match.path)
    $hadUtf8Bom = ($originalBytes.Length -ge 3 -and
        $originalBytes[0] -eq 0xEF -and $originalBytes[1] -eq 0xBB -and $originalBytes[2] -eq 0xBF)
    $shadowEncoding = New-Object System.Text.UTF8Encoding($hadUtf8Bom, $true)
    [System.IO.File]::WriteAllText(
        $match.path,
        $match.text.Replace($effectiveOriginal, $effectiveReplacement),
        $shadowEncoding
    )
}

function Invoke-TestWindowsPowerShellFile {
    param(
        [string]$ScriptPath,
        [string[]]$Arguments = @(),
        [AllowNull()][string]$StandardInput = $null,
        [string]$WorkingDirectory = ""
    )

    $processArguments = @("-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $ScriptPath) + @($Arguments)
    $quotedArguments = New-Object System.Collections.Generic.List[string]
    foreach ($argument in $processArguments) {
        $text = [string]$argument
        if ($text.IndexOf('"', [System.StringComparison]::Ordinal) -ge 0) {
            throw "Test process arguments must not contain quotation marks."
        }
        [void]$quotedArguments.Add(('"' + $text + '"'))
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $script:TestWindowsPowerShellExecutable
    $startInfo.Arguments = @($quotedArguments.ToArray()) -join " "
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    # A CreateNoWindow Windows PowerShell 5.1 child writes redirected text with
    # the machine's default ANSI code page, which can differ from the parent
    # host console encoding (for example, CP936 versus UTF-8).
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::Default
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::Default
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $startInfo.WorkingDirectory = $WorkingDirectory
    }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
        $standardErrorTask = $process.StandardError.ReadToEndAsync()
        if ($null -ne $StandardInput) {
            $process.StandardInput.Write($StandardInput)
        }
        $process.StandardInput.Close()
        if (-not $process.WaitForExit(30000)) {
            $process.Kill()
            $process.WaitForExit()
            throw "Windows PowerShell fixture process timed out."
        }
        $standardOutput = $standardOutputTask.Result
        $standardError = $standardErrorTask.Result
        return [pscustomobject]@{
            exitCode = [int]$process.ExitCode
            standardOutput = [string]$standardOutput
            standardError = [string]$standardError
        }
    } finally {
        $process.Dispose()
    }
}

function Invoke-TestWindowsPowerShellCommand {
    param([string]$CommandText)

    if ($CommandText.IndexOf('"', [System.StringComparison]::Ordinal) -ge 0) {
        throw "Test command text must not contain quotation marks."
    }
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $script:TestWindowsPowerShellExecutable
    $startInfo.Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -Command "' + $CommandText + '"'
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::Default
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::Default

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
        $standardErrorTask = $process.StandardError.ReadToEndAsync()
        $process.StandardInput.Close()
        if (-not $process.WaitForExit(30000)) {
            $process.Kill()
            $process.WaitForExit()
            throw "Windows PowerShell command fixture timed out."
        }
        return [pscustomobject]@{
            exitCode = [int]$process.ExitCode
            standardOutput = [string]$standardOutputTask.Result
            standardError = [string]$standardErrorTask.Result
        }
    } finally {
        $process.Dispose()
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
$helperPath = Join-Path $repositoryRoot "scripts\Add-FeishuCommunication.ps1"
$fixtureDate = "2026-07-10"
$fixtureStart = [datetime]::ParseExact($fixtureDate, "yyyy-MM-dd", $null)
$fixtureEnd = $fixtureStart.AddDays(1)
$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testRootPrefix = "intern-skill-v010-generator-离线 测试-"
$testRunId = [guid]::NewGuid().ToString("N")
$testRoot = Join-Path $tempBase ($testRootPrefix + $testRunId)
$originalAuthorDate = $env:GIT_AUTHOR_DATE
$originalCommitterDate = $env:GIT_COMMITTER_DATE
$fatalFailure = $false

try {
    if (-not (Test-Path -LiteralPath $generatorPath -PathType Leaf)) {
        throw "Generator not found: $generatorPath"
    }
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) {
        throw "Communication helper not found: $helperPath"
    }

    $windowsPowerShellPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    if (-not (Test-Path -LiteralPath $windowsPowerShellPath -PathType Leaf)) {
        throw "Windows PowerShell 5.1 is required for the subprocess gates."
    }
    $script:TestWindowsPowerShellExecutable = $windowsPowerShellPath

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

    Invoke-TestCase "测试断言使用序数且类型严格比较" {
        $caseMismatchRejected = $false
        try { Assert-TestEqual "AA==" "aA==" "Case mismatch must fail." } catch { $caseMismatchRejected = $true }
        Assert-TestTrue $caseMismatchRejected "String comparison was not ordinal and case-sensitive."

        $typeMismatchRejected = $false
        try { Assert-TestEqual 1 "1" "Type mismatch must fail." } catch { $typeMismatchRejected = $true }
        Assert-TestTrue $typeMismatchRejected "Numeric and string values were treated as equal."
        Assert-TestEqual $null $null "Null equality failed."
        Assert-TestEqual $false $false "Boolean equality failed."
    }

    Invoke-TestCase "真实公开配置模板为严格 UTF-8 JSON 且默认关闭" {
        $templatePath = Join-Path $repositoryRoot "references\config.template.json"
        $templateBytes = [System.IO.File]::ReadAllBytes($templatePath)
        $templateText = ConvertFrom-FeishuUtf8Bytes $templateBytes
        Assert-TestTrue $templateText.TrimStart().StartsWith('{', [System.StringComparison]::Ordinal) "The public template does not start with a JSON object."
        Assert-TestTrue $templateText.TrimEnd().EndsWith('}', [System.StringComparison]::Ordinal) "The public template does not end with a JSON object."
        $templateShape = Get-FeishuJsonObjectShape $templateText
        Assert-TestTrue $templateShape.valid "The public config template is not one strict JSON object."
        $template = $templateText | ConvertFrom-Json -ErrorAction Stop
        Assert-TestTrue ($template -is [pscustomobject]) "The public template top level is not a JSON object."
        Assert-TestTrue ($template.feishuCommunication.enabled -is [System.Boolean]) "The public template enabled value is not an actual System.Boolean."
        Assert-TestEqual $false ([bool]$template.feishuCommunication.enabled) "The public template must keep communication disabled."
        $recordsProperty = $template.feishuCommunication.PSObject.Properties['recordsDirectory']
        Assert-TestTrue ($null -ne $recordsProperty) "The public template is missing recordsDirectory."
        Assert-TestTrue ($recordsProperty.Value -is [string]) "The public template recordsDirectory is not an actual string."
        Assert-TestEqual "" $recordsProperty.Value "The public template must not contain a private records path."
        Assert-TestContains ([string]$template.feishu.note) "self-authored" "The public template does not require self-authored manual notes."
        Assert-TestContains ([string]$template.feishu.note) "already-sanitized" "The public template does not require pre-sanitized manual notes."
        Assert-TestNotContains ([string]$template.feishu.note) "Paste or export notes" "The public template still invites pasted or exported chat content."
    }

    Invoke-TestCase "旧 config 缺少新增节点时仍可运行" {
        Assert-TestTrue (-not $oldConfigRaw.Contains('"deduplication"')) "Fixture unexpectedly contains deduplication config."
        Assert-TestTrue (-not $oldConfigRaw.Contains('"summary"')) "Fixture unexpectedly contains summary config."
        Assert-TestTrue (Test-Path -LiteralPath $oldDraftPath -PathType Leaf) "Old config did not generate a draft."
        Assert-TestTrue ($oldDraftContent.Contains("# 今日摘要")) "Default summary was not enabled for the old config."
        Assert-TestContains $oldDraftContent "完善intern-skill日志生成能力" "The v0.10 manual communication path stopped rendering records."
        Assert-TestContains $oldDraftContent "Feishu read-only collection: disabled" "A missing v0.11 node changed the v0.10 read-only status."
        $pipelineLine = @($oldDraftContent -split '\r?\n' | Where-Object { $_ -like "- Event pipeline:*" } | Select-Object -First 1)
        Assert-TestEqual 1 $pipelineLine.Count "Event pipeline status line is missing."
        $match = [regex]::Match([string]$pipelineLine[0], '(\d+) duplicates collapsed')
        Assert-TestTrue $match.Success "Old config output does not report duplicate counts."
        Assert-TestTrue ([int]$match.Groups[1].Value -gt 0) "Old config did not use default deduplication."

        $disabledConfig = $oldConfigRaw | ConvertFrom-Json
        $disabledConfig.outputDirectory = Join-Path $testRoot "中文 空格\输出 禁用只读"
        $disabledConfig | Add-Member -MemberType NoteProperty -Name feishuReadOnlyCollection -Value ([pscustomobject]@{ enabled = $false })
        $disabledConfigPath = Join-Path $testRoot "中文 空格\config disabled readonly.json"
        Write-TestJsonFile $disabledConfigPath $disabledConfig
        $disabledDraftPath = [string](. $generatorPath -ConfigPath $disabledConfigPath -Date $fixtureDate)
        $disabledDraft = Get-Content -LiteralPath $disabledDraftPath -Raw -Encoding UTF8
        Assert-TestContains $disabledDraft "完善intern-skill日志生成能力" "Explicitly disabled v0.11 configuration changed the v0.10 manual path."
        Assert-TestContains $disabledDraft "Feishu read-only collection: disabled" "Explicitly disabled v0.11 configuration did not preserve disabled status."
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

    Invoke-TestCase "Codex 当日归档 session 全量采集" {
        $caseRoot = Join-Path $testRoot ("codex-archived-" + [guid]::NewGuid().ToString("N"))
        $codexRoot = Join-Path $caseRoot ".codex"
        $sessionsDirectory = Join-Path $codexRoot "sessions"
        $archivedSessionsDirectory = Join-Path $codexRoot "archived_sessions"
        New-Item -ItemType Directory -Path $sessionsDirectory, $archivedSessionsDirectory -Force | Out-Null

        for ($index = 0; $index -lt 21; $index++) {
            $sessionId = [guid]::NewGuid().ToString()
            $sessionPath = Join-Path $archivedSessionsDirectory ("rollout-2026-07-10T11-{0:D2}-00-{1}.jsonl" -f $index, $sessionId)
            Write-TestJsonLines $sessionPath @(
                (New-TestCodexRecord ("2026-07-10T11:{0:D2}:00" -f $index) "user_message" "user" "处理 intern-skill 归档会话 $index"),
                (New-TestCodexRecord ("2026-07-10T11:{0:D2}:30" -f $index) "agent_message" "assistant" "测试 intern-skill 归档会话 $index")
            )
        }

        $config = [pscustomobject]@{
            sessionsDirectory = $sessionsDirectory
            parseSessionContent = $true
            maxSessions = 0
            maxSessionLines = 100
            maxTitleChars = 50
            maxDetailsChars = 200
        }
        $status = New-SourceStatus
        $events = @(Get-CodexSessionEvents $config $fixtureStart $fixtureEnd $fixtureDate $filters $status)
        $archivedEvents = @($events | Where-Object {
            ([string]$_.evidence).StartsWith("archived_sessions\", [System.StringComparison]::OrdinalIgnoreCase)
        })

        Assert-TestEqual 21 $events.Count "maxSessions=0 should retain every same-day archived session."
        Assert-TestEqual 21 $archivedEvents.Count "Archived sessions were not identified in evidence."
        Assert-TestEqual 21 $status.codexSessionsScanned "Archived session scan count is incorrect."
        Assert-TestEqual 21 $status.codexSessionsIncluded "Archived session include count is incorrect."
    }

    Invoke-TestCase "Codex 活动与归档目录中的同一 session 只采集一次" {
        $caseRoot = Join-Path $testRoot ("codex-archive-race-" + [guid]::NewGuid().ToString("N"))
        $codexRoot = Join-Path $caseRoot ".codex"
        $sessionsDirectory = Join-Path $codexRoot "sessions"
        $datedSessionsDirectory = Join-Path $sessionsDirectory "2026\07\10"
        $archivedSessionsDirectory = Join-Path $codexRoot "archived_sessions"
        New-Item -ItemType Directory -Path $datedSessionsDirectory, $archivedSessionsDirectory -Force | Out-Null

        $sessionName = "rollout-2026-07-10T12-00-00-$([guid]::NewGuid().ToString()).jsonl"
        $records = @(
            (New-TestCodexRecord "2026-07-10T12:00:00" "user_message" "user" "处理 intern-skill 归档竞态"),
            (New-TestCodexRecord "2026-07-10T12:01:00" "agent_message" "assistant" "测试 intern-skill 归档竞态")
        )
        Write-TestJsonLines (Join-Path $datedSessionsDirectory $sessionName) $records
        Write-TestJsonLines (Join-Path $archivedSessionsDirectory $sessionName) $records

        $config = [pscustomobject]@{
            sessionsDirectory = $sessionsDirectory
            parseSessionContent = $true
            maxSessions = 0
            maxSessionLines = 100
            maxTitleChars = 50
            maxDetailsChars = 200
        }
        $status = New-SourceStatus
        $events = @(Get-CodexSessionEvents $config $fixtureStart $fixtureEnd $fixtureDate $filters $status)

        Assert-TestEqual 1 $events.Count "The same Codex rollout was collected twice across active and archived directories."
        Assert-TestEqual 1 $status.codexSessionsScanned "The same Codex rollout should count as one scanned session."
        Assert-TestEqual 1 $status.codexSessionsIncluded "The same Codex rollout should count as one included session."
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

    Invoke-TestCase "Git 与 Codex 项目 token 仅建立轻量关联" {
        $gitReference = New-InternEvent -Date $fixtureDate -Source "git" -Category "general" -Actor "human" -Title "推进 git-only-project" -Confidence "high" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "source_code" -EventKey "fixture|git-reference"
        $codexReference = New-InternEvent -Date $fixtureDate -Source "codex" -Category "general" -Actor "agent" -Title "推进 codex-only-project" -Confidence "medium" -Include $true -NeedsHumanReview $false -Relevance "medium" -ArtifactType "unknown" -EventKey "fixture|codex-reference"
        $feishuGit = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "general" -Actor "human" -Title "沟通甲" -Details "跟进 git-only-project" -Confidence "low" -Include $false -NeedsHumanReview $true -Relevance "low" -ArtifactType "communication" -EventKey "fixture|feishu-git"
        $feishuCodex = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "general" -Actor "human" -Title "沟通乙" -Details "跟进 codex-only-project" -Confidence "medium" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "communication" -EventKey "fixture|feishu-codex"
        $unrelated = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "general" -Actor "human" -Title "沟通丙" -Details "跟进 isolated-project" -Confidence "low" -Include $false -NeedsHumanReview $true -Relevance "low" -ArtifactType "communication" -EventKey "fixture|unrelated"
        $events = @($gitReference, $codexReference, $feishuGit, $feishuCodex, $unrelated)
        $snapshots = @($events | ForEach-Object {
            [pscustomobject]@{
                reference = $_
                source = [string]$_.source
                actor = [string]$_.actor
                title = [string]$_.title
                details = [string]$_.details
                confidence = [string]$_.confidence
                relevance = [string]$_.relevance
                include = [bool]$_.include
                needsHumanReview = [bool]$_.needsHumanReview
                eventKey = [string]$_.eventKey
            }
        })

        $result = @(Set-RelatedEvents $events)

        Assert-TestEqual 5 $result.Count "Lightweight relation must not merge or remove events."
        for ($index = 0; $index -lt $result.Count; $index++) {
            $snapshot = $snapshots[$index]
            $event = $result[$index]
            Assert-TestTrue ([object]::ReferenceEquals($snapshot.reference, $event)) "Lightweight relation replaced an event object."
            Assert-TestEqual $snapshot.source ([string]$event.source) "Lightweight relation changed source identity."
            Assert-TestEqual $snapshot.actor ([string]$event.actor) "Lightweight relation changed actor identity."
            Assert-TestEqual $snapshot.title ([string]$event.title) "Lightweight relation changed the title."
            Assert-TestEqual $snapshot.details ([string]$event.details) "Lightweight relation changed event details."
            Assert-TestEqual $snapshot.confidence ([string]$event.confidence) "Lightweight relation changed confidence."
            Assert-TestEqual $snapshot.relevance ([string]$event.relevance) "Lightweight relation changed relevance."
            Assert-TestEqual $snapshot.include ([bool]$event.include) "Lightweight relation changed include."
            Assert-TestEqual $snapshot.needsHumanReview ([bool]$event.needsHumanReview) "Lightweight relation changed human-review state."
            Assert-TestEqual $snapshot.eventKey ([string]$event.eventKey) "Lightweight relation changed event identity."
        }
        Assert-TestFalse $gitReference.related "Git reference must not relate to its own corpus."
        Assert-TestFalse $codexReference.related "Codex reference must not relate to its own corpus."
        Assert-TestTrue $feishuGit.related "Feishu event did not match the Git-only project token."
        Assert-TestTrue $feishuCodex.related "Feishu event did not match the Codex-only project token."
        Assert-TestFalse $unrelated.related "An unrelated event was marked related."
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

    $communicationDirectory = Join-Path $testRoot "中文 空格\飞书沟通 私有"
    New-Item -ItemType Directory -Path $communicationDirectory -Force | Out-Null

    Invoke-TestCase "Manual eventKey 旧公式冻结" {
        $frozen = New-StableEventKey "feishu" "note" @(
            'C:\Fixture Root\Manual Notes\2026-07-10.md',
            '2026-07-10',
            '完善intern-skill日志生成能力'
        )
        $expected = 'feishu|note|a7f60d233b11e7d4492124c6ae2c3eb6763c32456a89d134e4740fab57fd1d8a|a62a523cc487878e60d46d74888f630e9dfe39606676a5563ab0ce9a4c6f3f8e|fbb59ea8cd22ddc7f9284dbe1b67953005323de890fa5281c12aa3cf8d42754a'
        Assert-TestEqual $expected $frozen "The v0.9 Manual Notes eventKey formula changed."
        $driveDisplay = ConvertTo-FeishuPrivacySafeDisplayText '处理 C:\Fixture Root (Private)\SecretName.md 中的解析问题'
        $driveForwardDisplay = ConvertTo-FeishuPrivacySafeDisplayText '处理 C:/Private Group/Alice.md 中的解析问题'
        $driveRelativeDisplay = ConvertTo-FeishuPrivacySafeDisplayText '处理 C:Private Folder\RelativeSecret.md 中的解析问题'
        $uncDisplay = ConvertTo-FeishuPrivacySafeDisplayText '检查 \\fixture-server\Private Group\SecretTeam.md 后的测试'
        $relativeBackslashDisplay = ConvertTo-FeishuPrivacySafeDisplayText '检查 Private Group\Alice Secret.md 后的测试'
        $relativeForwardDisplay = ConvertTo-FeishuPrivacySafeDisplayText '检查 Private Group/Alice Secret.md 后的测试'
        Assert-TestNotContains $driveDisplay "SecretName.md" "A path suffix leaked from a parenthesized drive path."
        Assert-TestNotContains $driveForwardDisplay "Alice.md" "A forward-slash drive path leaked into display text."
        Assert-TestNotContains $driveRelativeDisplay "RelativeSecret.md" "A drive-relative path leaked into display text."
        Assert-TestNotContains $uncDisplay "SecretTeam.md" "A path suffix leaked from a UNC path."
        Assert-TestNotContains $relativeBackslashDisplay "Alice Secret.md" "A relative backslash path leaked into display text."
        Assert-TestNotContains $relativeForwardDisplay "Alice Secret.md" "A relative forward-slash path leaked into display text."

        $compatibilityRoot = Join-Path $testRoot ("manual-key-" + [guid]::NewGuid().ToString("N"))
        $compatibilityPath = Join-Path $compatibilityRoot "fixture-notes.md"
        $rawLine = '检查 C:\Fixture Root (Private)\SecretName.md 后完善接口测试'
        Write-TestUtf8File $compatibilityPath $rawLine
        $manualConfig = [pscustomobject]@{ enabled = $true; manualNotesPath = $compatibilityPath; manualNotesDirectory = "" }
        $events = @(Get-ManualFeishuEvents $manualConfig $fixtureDate (New-SourceStatus))
        Assert-TestEqual 1 $events.Count "Manual compatibility fixture did not create one event."
        Assert-TestEqual (New-StableEventKey "feishu" "note" @($compatibilityPath, $fixtureDate, $rawLine)) $events[0].eventKey "Manual eventKey no longer uses the original path and raw line."
        Assert-TestEqual "" $events[0].evidence "Manual evidence must not expose the notes path."
        Assert-TestNotContains $events[0].title "SecretName.md" "Manual title leaked a basename."
        Assert-TestNotContains $events[0].details "SecretName.md" "Manual details leaked a basename."
    }

    Invoke-TestCase "feishuCommunication 严格 Boolean 与优先级" {
        $missingSettings = Get-FeishuCommunicationSettings $fixtureConfig $repositoryRoot
        Assert-TestEqual "disabled" $missingSettings.status "Missing node must be disabled."

        $stringConfig = $oldConfigRaw | ConvertFrom-Json
        $stringConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = "false"
            recordsDirectory = $communicationDirectory
        })
        Assert-TestEqual "misconfigured" (Get-FeishuCommunicationSettings $stringConfig $repositoryRoot).status "String false must be rejected."

        $nullConfig = $oldConfigRaw | ConvertFrom-Json
        $nullConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = $null
            recordsDirectory = $communicationDirectory
        })
        Assert-TestEqual "misconfigured" (Get-FeishuCommunicationSettings $nullConfig $repositoryRoot).status "Null enabled must be rejected, not treated as missing."

        $falseConfig = $oldConfigRaw | ConvertFrom-Json
        $falseConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = $false
            recordsDirectory = ".\invalid-relative"
        })
        Assert-TestEqual "disabled" (Get-FeishuCommunicationSettings $falseConfig $repositoryRoot).status "Boolean false must short-circuit path validation."

        $relativeConfig = $oldConfigRaw | ConvertFrom-Json
        $relativeConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = $true
            recordsDirectory = ".\invalid-relative"
        })
        Assert-TestEqual "misconfigured" (Get-FeishuCommunicationSettings $relativeConfig $repositoryRoot).status "Relative recordsDirectory must be rejected."

        $validConfig = $oldConfigRaw | ConvertFrom-Json
        $validConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = $true
            recordsDirectory = $communicationDirectory
        })
        Assert-TestEqual "configured" (Get-FeishuCommunicationSettings $validConfig $repositoryRoot).status "Valid strict configuration was rejected."

        $validConfig.timezone = "Unknown/Test-Zone"
        Assert-TestEqual "misconfigured" (Get-FeishuCommunicationSettings $validConfig $repositoryRoot).status "Unknown timezone must not fall back to local time."

        $invalidUtf8ConfigPath = Join-Path $testRoot ("invalid-config-" + [guid]::NewGuid().ToString("N") + ".json")
        [System.IO.File]::WriteAllBytes($invalidUtf8ConfigPath, [byte[]](0x7B,0x22,0x78,0x22,0x3A,0x22,0xC3,0x28,0x22,0x7D))
        Assert-TestFalse (Read-FeishuStrictJsonFile $invalidUtf8ConfigPath).valid "Invalid UTF-8 config must fail strict parsing."
        $duplicateConfigPath = Join-Path $testRoot ("duplicate-config-" + [guid]::NewGuid().ToString("N") + ".json")
        Write-TestUtf8File $duplicateConfigPath '{"feishuCommunication":{"enabled":false,"enabled":true,"recordsDirectory":"C:\\fixture"}}'
        Assert-TestFalse (Read-FeishuStrictJsonFile $duplicateConfigPath).valid "Duplicate configuration keys must fail strict parsing."
    }

    Invoke-TestCase "生成器配置错误不回显 ConfigPath" {
        $privateConfigPath = Join-Path $testRoot "Private Config\Alice Secret config.json"
        $errorText = ""
        try {
            [void](& $generatorPath -ConfigPath $privateConfigPath -Date $fixtureDate)
        } catch {
            $errorText = [string]$_.Exception.Message
        }
        Assert-TestTrue (-not [string]::IsNullOrWhiteSpace($errorText)) "Missing config did not fail."
        Assert-TestNotContains $errorText $privateConfigPath "Generator error leaked ConfigPath."
        Assert-TestNotContains $errorText "Alice Secret config.json" "Generator error leaked a private filename."
    }

    Invoke-TestCase "ConfigPath 本地绝对相对 Git 祖先与重解析门禁" {
        $caseRoot = Join-Path $testRoot ("generator-config-path-" + [guid]::NewGuid().ToString("N"))
        $configRepository = Join-Path $caseRoot "config-repository"
        $recordsDirectory = Join-Path $caseRoot "records"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        $outputDirectory = Join-Path $caseRoot "output"
        New-Item -ItemType Directory -Path $configRepository, $recordsDirectory, $sessionsDirectory -Force | Out-Null
        Invoke-TestGit -Arguments @("-C", $configRepository, "init") | Out-Null
        $configPath = Join-Path $configRepository "config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitRepositories = @()
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        })
        $configBytes = [System.IO.File]::ReadAllBytes($configPath)

        $absoluteRead = Read-FeishuLocalConfig $configPath
        Assert-TestTrue $absoluteRead.valid "A local absolute ConfigPath inside a Git repository was rejected."
        $absoluteResult = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $absoluteResult.exitCode "The real generator rejected a local absolute ConfigPath."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($absoluteResult.standardError)) "Absolute ConfigPath generation wrote an error stream."

        $relativeResult = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", ".\config.json", "-Date", $fixtureDate) `
            -WorkingDirectory $configRepository
        Assert-TestEqual 0 $relativeResult.exitCode "The real generator rejected a normal local relative ConfigPath."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($relativeResult.standardError)) "Relative ConfigPath generation wrote an error stream."
        $relativeDraftPath = $relativeResult.standardOutput.Trim()
        Assert-TestTrue (Test-Path -LiteralPath $relativeDraftPath -PathType Leaf) "Relative ConfigPath generation did not create a draft."
        [void](Read-TestStrictUtf8Markdown $relativeDraftPath "暂无经过过滤确认的工作重点")
        Assert-TestBytesEqual $configBytes ([System.IO.File]::ReadAllBytes($configPath)) "Successful ConfigPath resolution changed config bytes."

        $junctionPath = Join-Path $caseRoot "config-link"
        New-Item -ItemType Junction -Path $junctionPath -Target $configRepository | Out-Null
        $junctionConfigPath = Join-Path $junctionPath "config.json"
        $readProbe = [pscustomobject]@{ open = 0; read = 0 }
        $junctionRead = & {
            function Open-FeishuLocalConfigReadStream {
                param([string]$ConfigPath)
                $readProbe.open++
                throw "A reparse-backed config reached File.Open."
            }
            function Read-FeishuStrictJsonFromStream {
                param([System.IO.Stream]$Stream)
                $readProbe.read++
                throw "A reparse-backed config reached strict JSON reading."
            }
            Read-FeishuLocalConfig $junctionConfigPath
        }
        Assert-TestFalse $junctionRead.valid "A ConfigPath below a junction was accepted."
        Assert-TestEqual 0 $readProbe.open "A junction ConfigPath reached File.Open."
        Assert-TestEqual 0 $readProbe.read "A junction ConfigPath reached strict JSON stream reading."

        $junctionResult = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", ".\config-link\config.json", "-Date", $fixtureDate) `
            -WorkingDirectory $caseRoot
        Assert-TestEqual 1 $junctionResult.exitCode "The real generator accepted a relative junction ConfigPath."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($junctionResult.standardOutput)) "A rejected junction ConfigPath wrote stdout."
        Assert-TestEqual "Intern daily draft generation failed." $junctionResult.standardError.Trim() "A rejected junction ConfigPath did not emit the fixed generic error."
        foreach ($privateMarker in @($junctionConfigPath, $junctionPath, $configRepository, $configPath)) {
            Assert-TestNotContains ($junctionResult.standardOutput + $junctionResult.standardError) $privateMarker "A rejected junction ConfigPath leaked a path."
        }
        Assert-TestBytesEqual $configBytes ([System.IO.File]::ReadAllBytes($configPath)) "A rejected junction ConfigPath changed config bytes."
    }

    Invoke-TestCase "根到叶 junction 纯桩在父级停止且 collector 零叶读取" {
        $syntheticConfigPath = 'C:\fixture\junction\config.json'
        $syntheticRecordsPath = 'C:\fixture\junction\records'
        $syntheticDailyPath = 'C:\fixture\junction\records\feishu-communication-2026-07-10.private.jsonl'
        $probe = [pscustomobject]@{
            itemCalls = New-Object System.Collections.Generic.List[string]
            operations = New-Object System.Collections.Generic.List[string]
            leafTest = 0
            leafItem = 0
            descendant = 0
            resolve = 0
            configOpen = 0
            configRead = 0
            recordOpen = 0
            recordRead = 0
            parse = 0
        }
        $outcome = & {
            function Get-FeishuLocalDriveType {
                param([string]$DriveRoot)
                return [System.IO.DriveType]::Fixed
            }
            function Test-Path {
                param([string]$LiteralPath, $PathType)
                $canonical = [System.IO.Path]::GetFullPath($LiteralPath)
                if ($canonical.StartsWith('C:\fixture\junction\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $probe.descendant++
                    throw "A descendant below the junction reached Test-Path."
                }
                if ($canonical.EndsWith('\.git', [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $false
                }
                if ($canonical -in @($syntheticConfigPath, $syntheticRecordsPath, $syntheticDailyPath)) {
                    $probe.leafTest++
                    throw "A leaf below the junction reached Test-Path."
                }
                if ($canonical -in @('C:\', 'C:\fixture', 'C:\fixture\junction')) {
                    [void]$probe.operations.Add(('T:' + $canonical))
                    return $true
                }
                throw "An unexpected synthetic path reached Test-Path."
            }
            function Get-Item {
                param([string]$LiteralPath, [switch]$Force, $ErrorAction)
                $canonical = [System.IO.Path]::GetFullPath($LiteralPath)
                if ($canonical.StartsWith('C:\fixture\junction\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $probe.descendant++
                    throw "A descendant below the junction reached Get-Item."
                }
                if ($canonical -in @($syntheticConfigPath, $syntheticRecordsPath, $syntheticDailyPath)) {
                    $probe.leafItem++
                    throw "A leaf below the junction reached Get-Item."
                }
                [void]$probe.itemCalls.Add($canonical)
                [void]$probe.operations.Add(('G:' + $canonical))
                $attributes = [System.IO.FileAttributes]::Directory
                if ($canonical -eq 'C:\fixture\junction') {
                    $attributes = $attributes -bor [System.IO.FileAttributes]::ReparsePoint
                }
                return [pscustomobject]@{
                    Attributes = $attributes
                    PSIsContainer = $true
                    FullName = $canonical
                    LinkType = $null
                }
            }
            function Resolve-Path {
                param([string]$LiteralPath, $ErrorAction)
                $probe.resolve++
                throw "A synthetic junction reached Resolve-Path."
            }
            function Open-FeishuLocalConfigReadStream {
                param([string]$ConfigPath)
                $probe.configOpen++
                throw "A synthetic junction config reached File.Open."
            }
            function Read-FeishuStrictJsonFromStream {
                param([System.IO.Stream]$Stream)
                $probe.configRead++
                throw "A synthetic junction config reached content reading."
            }
            function Open-FeishuCommunicationReadStream {
                param([string]$RecordPath)
                $probe.recordOpen++
                throw "A synthetic junction daily JSONL reached File.Open."
            }
            function Read-FeishuCommunicationBytesFromStream {
                param([System.IO.Stream]$Stream)
                $probe.recordRead++
                throw "A synthetic junction daily JSONL reached content reading."
            }
            function ConvertFrom-FeishuUtf8Bytes {
                param([byte[]]$Bytes)
                $probe.parse++
                throw "A synthetic junction daily JSONL reached parsing."
            }

            $configRead = Read-FeishuLocalConfig $syntheticConfigPath
            $syntheticConfig = [pscustomobject]@{
                timezone = 'Asia/Shanghai'
                gitRepositories = @()
                feishuCommunication = [pscustomobject]@{
                    enabled = $true
                    recordsDirectory = $syntheticRecordsPath
                }
            }
            $settings = Get-FeishuCommunicationSettings $syntheticConfig $repositoryRoot
            $status = New-SourceStatus
            $events = @(Get-FeishuCommunicationEvents $syntheticConfig $fixtureDate $repositoryRoot $status)
            return [pscustomobject]@{ configRead = $configRead; settings = $settings; status = $status; events = $events }
        }

        Assert-TestFalse $outcome.configRead.valid "A config below a synthetic junction was accepted."
        Assert-TestEqual "misconfigured" $outcome.settings.status "A records directory below a synthetic junction was accepted."
        Assert-TestEqual "misconfigured" $outcome.status.feishuCommunicationStatus "Collector did not fail closed for a synthetic junction ancestor."
        Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsRead "A synthetic junction collector read records."
        Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsAccepted "A synthetic junction collector accepted records."
        Assert-TestEqual 0 @($outcome.events).Count "A synthetic junction collector created events."
        Assert-TestEqual 0 $probe.leafTest "A leaf below a synthetic junction reached Test-Path."
        Assert-TestEqual 0 $probe.leafItem "A leaf below a synthetic junction reached Get-Item."
        Assert-TestEqual 0 $probe.descendant "A descendant below a synthetic junction reached the filesystem."
        Assert-TestEqual 0 $probe.resolve "A synthetic junction reached Resolve-Path."
        Assert-TestEqual 0 $probe.configOpen "A synthetic junction config reached File.Open."
        Assert-TestEqual 0 $probe.configRead "A synthetic junction config reached content reading."
        Assert-TestEqual 0 $probe.recordOpen "A synthetic junction daily JSONL reached File.Open."
        Assert-TestEqual 0 $probe.recordRead "A synthetic junction daily JSONL reached content reading."
        Assert-TestEqual 0 $probe.parse "A synthetic junction daily JSONL reached parsing."
        $expectedItems = @('C:\', 'C:\fixture', 'C:\fixture\junction', 'C:\', 'C:\fixture', 'C:\fixture\junction', 'C:\', 'C:\fixture', 'C:\fixture\junction')
        Assert-TestEqual ($expectedItems -join '|') (@($probe.itemCalls.ToArray()) -join '|') "Synthetic path components were not inspected strictly root-to-leaf."
        $expectedOperations = New-Object System.Collections.Generic.List[string]
        foreach ($iteration in 1..3) {
            foreach ($component in @('C:\', 'C:\fixture', 'C:\fixture\junction')) {
                [void]$expectedOperations.Add(('T:' + $component))
                [void]$expectedOperations.Add(('G:' + $component))
            }
        }
        Assert-TestEqual ($expectedOperations.ToArray() -join '|') (@($probe.operations.ToArray()) -join '|') "A child path was probed before its parent completed Test-Path/Get-Item safety inspection."

        $commonSource = Get-Content -LiteralPath (Join-Path $repositoryRoot 'scripts\FeishuCommunication.Common.ps1') -Raw -Encoding UTF8
        Assert-TestNotContains $commonSource '[System.IO.File]::ReadAllBytes' "Production common code restored a path-named ReadAllBytes call."
    }

    Invoke-TestCase "ConfigPath 同流二次复核与真实 HardLink 失败关闭" {
        $caseRoot = Join-Path $testRoot ("generator-config-stream-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot 'records'
        $sessionsDirectory = Join-Path $caseRoot 'sessions'
        $outputDirectory = Join-Path $caseRoot 'output'
        New-Item -ItemType Directory -Path $recordsDirectory, $sessionsDirectory -Force | Out-Null
        $configPath = Join-Path $caseRoot 'config.json'
        Write-TestJsonFile $configPath ([ordered]@{
            fixtureMarker = 'CONFIG-STREAM-PRIVATE-MARKER'
            timezone = 'Asia/Shanghai'
            outputDirectory = $outputDirectory
            gitRepositories = @()
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $false; recordsDirectory = '' }
            github = [ordered]@{ enabled = $false }
        })

        $originalConfigOpen = (Get-Command Open-FeishuLocalConfigReadStream).ScriptBlock
        $originalConfigReader = (Get-Command Read-FeishuStrictJsonFromStream).ScriptBlock
        foreach ($replacementKind in @('hard_link', 'reparse_point')) {
            $state = [pscustomobject]@{
                safety = 0
                open = 0
                read = 0
                writeBlocked = $false
                deleteBlocked = $false
                paths = New-Object System.Collections.Generic.List[string]
                hardLinkFlags = New-Object System.Collections.Generic.List[bool]
            }
            $readResult = & {
                function Test-FeishuExistingPathSafety {
                    param([string]$Path, [bool]$RejectGitAncestor, [bool]$RejectHardLink)
                    $state.safety++
                    [void]$state.paths.Add($Path)
                    [void]$state.hardLinkFlags.Add($RejectHardLink)
                    if ($state.safety -eq 1) {
                        return [pscustomobject]@{ valid = $true; reason = ''; exists = $true; isContainer = $false }
                    }
                    $competingWrite = $null
                    try {
                        $competingWrite = [System.IO.File]::Open(
                            $Path,
                            [System.IO.FileMode]::Open,
                            [System.IO.FileAccess]::Write,
                            ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
                        )
                    } catch [System.IO.IOException] {
                        $state.writeBlocked = $true
                    } finally {
                        if ($null -ne $competingWrite) { $competingWrite.Dispose() }
                    }
                    try {
                        [System.IO.File]::Delete($Path)
                    } catch [System.IO.IOException] {
                        $state.deleteBlocked = $true
                    } catch [System.UnauthorizedAccessException] {
                        $state.deleteBlocked = $true
                    }
                    return [pscustomobject]@{ valid = $false; reason = $replacementKind; exists = $true; isContainer = $false }
                }
                function Open-FeishuLocalConfigReadStream {
                    param([string]$ConfigPath)
                    $state.open++
                    return & $originalConfigOpen $ConfigPath
                }
                function Read-FeishuStrictJsonFromStream {
                    param([System.IO.Stream]$Stream)
                    $state.read++
                    throw "A failed post-open config check reached content reading."
                }
                Read-FeishuLocalConfig $configPath
            }
            Assert-TestFalse $readResult.valid "A simulated post-open $replacementKind replacement was accepted."
            Assert-TestEqual 2 $state.safety "ConfigPath safety was not checked exactly twice."
            Assert-TestEqual 1 $state.open "ConfigPath was not opened exactly once."
            Assert-TestEqual 0 $state.read "A failed post-open ConfigPath check reached content reading."
            Assert-TestEqual ($configPath + '|' + $configPath) (@($state.paths.ToArray()) -join '|') "ConfigPath pre/post checks did not use the same path."
            Assert-TestEqual 'True|True' ((@($state.hardLinkFlags.ToArray()) | ForEach-Object { $_.ToString() }) -join '|') "ConfigPath pre/post checks did not both reject HardLinks."
            Assert-TestTrue $state.writeBlocked "The held ConfigPath stream allowed a competing write handle."
            Assert-TestTrue $state.deleteBlocked "The held ConfigPath stream allowed deletion."
            $disposeProof = [System.IO.File]::Open($configPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            $disposeProof.Dispose()
        }

        $successState = [pscustomobject]@{ safety = 0; open = 0; read = 0; captured = $null; sameStream = $false }
        $successRead = & {
            function Test-FeishuExistingPathSafety {
                param([string]$Path, [bool]$RejectGitAncestor, [bool]$RejectHardLink)
                $successState.safety++
                return [pscustomobject]@{ valid = $true; reason = ''; exists = $true; isContainer = $false }
            }
            function Open-FeishuLocalConfigReadStream {
                param([string]$ConfigPath)
                $successState.open++
                $successState.captured = & $originalConfigOpen $ConfigPath
                return $successState.captured
            }
            function Read-FeishuStrictJsonFromStream {
                param([System.IO.Stream]$Stream)
                $successState.read++
                $successState.sameStream = [object]::ReferenceEquals($Stream, $successState.captured)
                return & $originalConfigReader $Stream
            }
            Read-FeishuLocalConfig $configPath
        }
        Assert-TestTrue $successRead.valid "A valid ConfigPath failed the same-stream success path."
        Assert-TestEqual 2 $successState.safety "A successful ConfigPath read did not perform two safety checks."
        Assert-TestEqual 1 $successState.open "A successful ConfigPath read opened more than one stream."
        Assert-TestEqual 1 $successState.read "A successful ConfigPath read did not invoke the stream reader exactly once."
        Assert-TestTrue $successState.sameStream "Config parsing did not receive the exact stream returned by File.Open."
        $successDisposeProof = [System.IO.File]::Open($configPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $successDisposeProof.Dispose()

        $commonPath = Join-Path $repositoryRoot 'scripts\FeishuCommunication.Common.ps1'
        $commonSource = Get-Content -LiteralPath $commonPath -Raw -Encoding UTF8
        $configOpenIndex = $commonSource.IndexOf('$stream = Open-FeishuLocalConfigReadStream $resolved.path', [System.StringComparison]::Ordinal)
        $configRecheckIndex = $commonSource.IndexOf('$postOpenSafety = Test-FeishuExistingPathSafety', [System.StringComparison]::Ordinal)
        $configReadIndex = $commonSource.IndexOf('$configRead = Read-FeishuStrictJsonFromStream $stream', [System.StringComparison]::Ordinal)
        Assert-TestTrue ($configOpenIndex -ge 0 -and $configRecheckIndex -gt $configOpenIndex -and $configReadIndex -gt $configRecheckIndex) "ConfigPath source order is not check-open-recheck-read."

        $outsideConfigPath = Join-Path $caseRoot 'outside-config.json'
        Copy-Item -LiteralPath $configPath -Destination $outsideConfigPath
        Remove-Item -LiteralPath $configPath -Force
        New-Item -ItemType HardLink -Path $configPath -Target $outsideConfigPath | Out-Null
        $hardLinkItem = Get-Item -LiteralPath $configPath -Force
        Assert-TestEqual 'HardLink' ([string]$hardLinkItem.LinkType) "The generator ConfigPath fixture is not a real HardLink."
        $outsideBefore = [System.IO.File]::ReadAllBytes($outsideConfigPath)
        $hardProbe = [pscustomobject]@{ open = 0; read = 0 }
        $hardRead = & {
            function Open-FeishuLocalConfigReadStream { param([string]$ConfigPath); $hardProbe.open++; throw "HardLink reached File.Open." }
            function Read-FeishuStrictJsonFromStream { param([System.IO.Stream]$Stream); $hardProbe.read++; throw "HardLink reached content reading." }
            Read-FeishuLocalConfig $configPath
        }
        Assert-TestFalse $hardRead.valid "A hard-linked ConfigPath passed the shared reader."
        Assert-TestEqual 0 $hardProbe.open "A hard-linked ConfigPath reached File.Open."
        Assert-TestEqual 0 $hardProbe.read "A hard-linked ConfigPath reached content reading."

        $generatorFailure = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @('-ConfigPath', $configPath, '-Date', $fixtureDate)
        Assert-TestEqual 1 $generatorFailure.exitCode "The real generator accepted a hard-linked ConfigPath."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($generatorFailure.standardOutput)) "A hard-linked ConfigPath wrote generator stdout."
        Assert-TestEqual 'Intern daily draft generation failed.' $generatorFailure.standardError.Trim() "A hard-linked ConfigPath did not produce the fixed generic error."
        foreach ($privateMarker in @($configPath, $outsideConfigPath, 'CONFIG-STREAM-PRIVATE-MARKER')) {
            Assert-TestNotContains ($generatorFailure.standardOutput + $generatorFailure.standardError) $privateMarker "A hard-linked ConfigPath failure leaked a private marker."
        }
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outsideConfigPath)) "HardLink rejection changed outside config bytes."
    }

    Invoke-TestCase "ConfigPath UNC slash 与映射盘均零目标文件系统探测" {
        $generatorText = Get-TestGeneratorSourceText $generatorPath
        $helperText = Get-Content -LiteralPath $helperPath -Raw -Encoding UTF8
        Assert-TestContains $generatorText '$configRead = Read-FeishuLocalConfig $ConfigPath' "Generator no longer uses the shared ConfigPath reader."
        Assert-TestContains $helperText '$configRead = Read-FeishuLocalConfig $ConfigPath' "Helper no longer uses the shared ConfigPath reader."
        Assert-TestNotContains $generatorText '$resolvedConfig = ConvertTo-AbsolutePath $ConfigPath' "Generator restored the legacy ConfigPath resolver."
        Assert-TestNotContains $helperText '$resolvedConfigPath = [System.IO.Path]::GetFullPath' "Helper restored a private ConfigPath resolver."

        $driveCases = @(
            [pscustomobject]@{ type = [System.IO.DriveType]::Fixed; allowed = $true },
            [pscustomobject]@{ type = [System.IO.DriveType]::Removable; allowed = $true },
            [pscustomobject]@{ type = [System.IO.DriveType]::Ram; allowed = $true },
            [pscustomobject]@{ type = [System.IO.DriveType]::Network; allowed = $false },
            [pscustomobject]@{ type = [System.IO.DriveType]::Unknown; allowed = $false },
            [pscustomobject]@{ type = [System.IO.DriveType]::NoRootDirectory; allowed = $false },
            [pscustomobject]@{ type = [System.IO.DriveType]::CDRom; allowed = $false }
        )
        foreach ($driveCase in $driveCases) {
            $decision = & {
                function Get-FeishuLocalDriveType { param([string]$DriveRoot); return $driveCase.type }
                Test-FeishuAllowedLocalDrive 'Z:\fixture\config.json'
            }
            Assert-TestEqual $driveCase.allowed $decision "The shared drive-type classifier returned the wrong decision."
        }

        $invalidConfigCases = @(
            '\\fixture.invalid\share\config.json',
            '//fixture.invalid/share',
            '//fixture.invalid/share/records',
            '//?/C:/fixture',
            '//./C:/fixture',
            '\\?\C:\fixture\config.json',
            '\\.\C:\fixture\config.json',
            'C:\%INTERN_SKILL_GENERATOR_UNRESOLVED%\config.json',
            '$env:INTERN_SKILL_GENERATOR_UNRESOLVED\config.json'
        )
        $originalUnresolvedVariable = [System.Environment]::GetEnvironmentVariable("INTERN_SKILL_GENERATOR_UNRESOLVED", [System.EnvironmentVariableTarget]::Process)
        [System.Environment]::SetEnvironmentVariable("INTERN_SKILL_GENERATOR_UNRESOLVED", $null, [System.EnvironmentVariableTarget]::Process)
        try {
            foreach ($invalidConfigPath in $invalidConfigCases) {
                $probe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0 }
                $filesBefore = @(Get-ChildItem -LiteralPath $testRoot -Recurse -File | ForEach-Object { $_.FullName } | Sort-Object)
                $readResult = & {
                    function Get-FeishuLocalDriveType { param([string]$DriveRoot); $probe.drive++; throw "Drive probing was not expected." }
                    function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $probe.test++; throw "Filesystem probing was not expected." }
                    function Get-Item { param($LiteralPath, $Force, $ErrorAction); $probe.item++; throw "Filesystem probing was not expected." }
                    function Resolve-Path { param($LiteralPath, $ErrorAction); $probe.resolve++; throw "Provider resolution was not expected." }
                    function Open-FeishuLocalConfigReadStream { param([string]$ConfigPath); $probe.open++; throw "File.Open was not expected." }
                    function Read-FeishuStrictJsonFromStream { param([System.IO.Stream]$Stream); $probe.read++; throw "Strict JSON reading was not expected." }
                    Read-FeishuLocalConfig $invalidConfigPath
                }
                Assert-TestFalse $readResult.valid "A non-local ConfigPath passed the generator's shared reader."
                Assert-TestEqual 0 $probe.drive "A non-local ConfigPath reached drive metadata."
                Assert-TestEqual 0 $probe.test "A non-local ConfigPath reached Test-Path."
                Assert-TestEqual 0 $probe.item "A non-local ConfigPath reached Get-Item."
                Assert-TestEqual 0 $probe.resolve "A non-local ConfigPath reached Resolve-Path."
                Assert-TestEqual 0 $probe.open "A non-local ConfigPath reached File.Open."
                Assert-TestEqual 0 $probe.read "A non-local ConfigPath reached strict JSON stream reading."
                $filesAfter = @(Get-ChildItem -LiteralPath $testRoot -Recurse -File | ForEach-Object { $_.FullName } | Sort-Object)
                Assert-TestEqual ($filesBefore -join '|') ($filesAfter -join '|') "A non-local ConfigPath created a file anywhere in the generator fixture."
            }
        } finally {
            [System.Environment]::SetEnvironmentVariable("INTERN_SKILL_GENERATOR_UNRESOLVED", $originalUnresolvedVariable, [System.EnvironmentVariableTarget]::Process)
        }

        $mappedProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0 }
        $mappedRead = & {
            function Get-FeishuLocalDriveType { param([string]$DriveRoot); $mappedProbe.drive++; return [System.IO.DriveType]::Network }
            function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $mappedProbe.test++; throw "Mapped target reached Test-Path." }
            function Get-Item { param($LiteralPath, $Force, $ErrorAction); $mappedProbe.item++; throw "Mapped target reached Get-Item." }
            function Resolve-Path { param($LiteralPath, $ErrorAction); $mappedProbe.resolve++; throw "Mapped target reached Resolve-Path." }
            function Open-FeishuLocalConfigReadStream { param([string]$ConfigPath); $mappedProbe.open++; throw "Mapped target reached File.Open." }
            function Read-FeishuStrictJsonFromStream { param([System.IO.Stream]$Stream); $mappedProbe.read++; throw "Mapped target reached strict JSON reading." }
            Read-FeishuLocalConfig 'Z:\fixture-mapped\config.json'
        }
        Assert-TestFalse $mappedRead.valid "A simulated mapped-network ConfigPath passed the generator's shared reader."
        Assert-TestEqual 1 $mappedProbe.drive "A mapped ConfigPath did not stop after drive classification."
        Assert-TestEqual 0 $mappedProbe.test "A mapped ConfigPath reached Test-Path."
        Assert-TestEqual 0 $mappedProbe.item "A mapped ConfigPath reached Get-Item."
        Assert-TestEqual 0 $mappedProbe.resolve "A mapped ConfigPath reached Resolve-Path."
        Assert-TestEqual 0 $mappedProbe.open "A mapped ConfigPath reached File.Open."
        Assert-TestEqual 0 $mappedProbe.read "A mapped ConfigPath reached strict JSON stream reading."
    }

    Invoke-TestCase "真实 generator CLI 成功失败与错误隐私" {
        $caseRoot = Join-Path $testRoot ("generator-cli-" + [guid]::NewGuid().ToString("N"))
        $outputDirectory = Join-Path $caseRoot "output"
        $recordsDirectory = Join-Path $caseRoot "records"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        New-Item -ItemType Directory -Path $recordsDirectory, $sessionsDirectory -Force | Out-Null
        $configPath = Join-Path $caseRoot "complete-fixture-config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitExecutable = $script:TestGitExecutable
            gitRepositories = @()
            filters = [ordered]@{
                includeKeywords = @("intern-skill", "测试")
                projectKeywords = @("intern-skill")
                excludeKeywords = @("无关项目")
            }
            deduplication = [ordered]@{ enabled = $true }
            summary = [ordered]@{ enabled = $true; maxItems = 3 }
            codex = [ordered]@{
                sessionsDirectory = $sessionsDirectory
                parseSessionContent = $true
                maxSessions = 20
                maxSessionLines = 100
                maxTitleChars = 50
                maxDetailsChars = 200
            }
            feishu = [ordered]@{
                enabled = $false
                mode = "manual"
                manualNotesPath = ""
                manualNotesDirectory = ""
            }
            feishuCommunication = [ordered]@{
                enabled = $true
                recordsDirectory = $recordsDirectory
            }
            github = [ordered]@{
                enabled = $false
                useGhCli = $true
                repositories = @()
            }
        })

        $success = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $success.exitCode "Real generator CLI success exit code changed."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($success.standardError)) "Real generator CLI success wrote an error stream."
        $draftOutputLines = @($success.standardOutput -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        Assert-TestEqual 1 $draftOutputLines.Count "Real generator CLI success did not emit exactly one draft path."
        $draftPath = $draftOutputLines[0].Trim()
        Assert-TestTrue (Test-Path -LiteralPath $draftPath -PathType Leaf) "Real generator CLI stdout did not identify an existing draft."
        $draftContent = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        Assert-TestContains $draftContent "# 今日摘要" "Real generator CLI draft is not readable."

        $successDiagnostics = $success.standardOutput + $success.standardError
        foreach ($diagnosticMarker in @("CategoryInfo", "ScriptStackTrace", "FullyQualifiedErrorId", "所在位置", "At line:")) {
            Assert-TestNotContains $successDiagnostics $diagnosticMarker "Real generator CLI success exposed a PowerShell diagnostic stack."
        }

        $privateConfigPath = Join-Path $caseRoot "Private Config\Alice Secret config.json"
        $failure = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", $privateConfigPath, "-Date", $fixtureDate)
        Assert-TestEqual 1 $failure.exitCode "Real generator CLI failure exit code changed."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($failure.standardOutput)) "Real generator CLI failure wrote unexpected stdout."
        Assert-TestEqual "Intern daily draft generation failed." $failure.standardError.Trim() "Real generator CLI failure did not emit only the fixed generic error."

        $failureDiagnostics = $failure.standardOutput + $failure.standardError
        foreach ($privateMarker in @($privateConfigPath, $repositoryRoot, $generatorPath)) {
            Assert-TestNotContains $failureDiagnostics $privateMarker "Real generator CLI failure leaked a private or repository path."
        }
        foreach ($diagnosticMarker in @("CategoryInfo", "ScriptStackTrace", "FullyQualifiedErrorId", "所在位置", "At line:")) {
            Assert-TestNotContains $failureDiagnostics $diagnosticMarker "Real generator CLI failure exposed a PowerShell diagnostic stack."
        }

        $quotedGeneratorPath = $generatorPath.Replace("'", "''")
        $quotedPrivateConfigPath = $privateConfigPath.Replace("'", "''")
        $ampersandCommand = "& '$quotedGeneratorPath' -ConfigPath '$quotedPrivateConfigPath' -Date '$fixtureDate'"
        $ampersandFailure = Invoke-TestWindowsPowerShellCommand $ampersandCommand
        Assert-TestEqual 1 $ampersandFailure.exitCode "Top-level ampersand invocation failure exit code changed."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($ampersandFailure.standardOutput)) "Top-level ampersand invocation wrote unexpected stdout."
        Assert-TestEqual "Intern daily draft generation failed." $ampersandFailure.standardError.Trim() "Top-level ampersand invocation did not emit only the fixed generic error."
        $ampersandDiagnostics = $ampersandFailure.standardOutput + $ampersandFailure.standardError
        foreach ($privateMarker in @($privateConfigPath, $repositoryRoot, $generatorPath)) {
            Assert-TestNotContains $ampersandDiagnostics $privateMarker "Top-level ampersand invocation leaked a private or repository path."
        }
        foreach ($diagnosticMarker in @("CategoryInfo", "ScriptStackTrace", "FullyQualifiedErrorId", "所在位置", "At line:")) {
            Assert-TestNotContains $ampersandDiagnostics $diagnosticMarker "Top-level ampersand invocation exposed a PowerShell diagnostic stack."
        }
    }

    Invoke-TestCase "communication canonical fingerprint 与 eventKey" {
        $record = New-TestCommunicationRecord `
            -RecordId "fc-00000000000000000000000000000001" `
            -OccurredAt "2026-07-10T09:30:00+08:00" `
            -SafeSummary "Reviewed parser boundary handling"
        $canonical = ConvertTo-FeishuCanonicalJson $record
        $expectedJson = '{"schemaVersion":1,"recordId":"fc-00000000000000000000000000000001","occurredAt":"2026-07-10T09:30:00+08:00","counterpartyRole":"mentor","communicationType":"technical_discussion","safeSummary":"Reviewed parser boundary handling","outcome":"discussed","scope":"engineering"}'
        Assert-TestEqual $expectedJson $canonical "Canonical communication JSON changed."
        Assert-TestEqual "v1:sha256:ad2b54ce7b7be12b9ba4b4452ce14c8f631b0f928720b17c5bf4d64113d2161a" (Get-FeishuCommunicationFingerprint $record) "Communication fingerprint changed."
        Assert-TestEqual "feishu|communication|2e27e6d1785d02e1c2846f3ccce2c36a9c19f76477385a379a009563063027be" (New-StableEventKey "feishu" "communication" @($record.recordId)) "Communication eventKey changed."
    }

    Invoke-TestCase "communication 身份完整性不受 dedup 开关绕过" {
        $key = New-StableEventKey "feishu" "communication" @("fc-11111111111111111111111111111111")
        $fpA = "v1:sha256:" + ("a" * 64)
        $fpB = "v1:sha256:" + ("b" * 64)
        $fpC = "v1:sha256:" + ("c" * 64)

        $events = @(
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A" -Confidence "medium" -Relevance "high" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "B" -Confidence "medium" -Relevance "high" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpB),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A2" -Confidence "medium" -Relevance "high" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA)
        )
        $status = New-SourceStatus
        $status.feishuCommunicationStatus = "loaded"
        $kept = @(Remove-DuplicateInternEvents $events $status $false)
        Assert-TestEqual 3 $kept.Count "dedup=false must retain physical communication events."
        Assert-TestEqual 1 $status.feishuCommunicationConflicts "A/B/A must count one semantic conflict."
        Assert-TestEqual 1 $status.dedupKeyCollisions "Communication conflict must update the global collision count."
        Assert-TestEqual "partial" $status.feishuCommunicationStatus "Conflict must promote loaded to partial."
        Assert-TestEqual 3 @($kept | Where-Object { $_.reportDisposition -eq "review_only" -and -not $_.include -and $_.needsHumanReview }).Count "Every conflicting event must be review_only."

        $eventsC = @(
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "B" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpB),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "C" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpC)
        )
        $statusC = New-SourceStatus
        [void](Remove-DuplicateInternEvents $eventsC $statusC $false)
        Assert-TestEqual 2 $statusC.feishuCommunicationConflicts "A/B/C must count two semantic conflicts."

        $sameEvents = @(
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A copy" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA)
        )
        $sameStatus = New-SourceStatus
        $sameResult = @(Remove-DuplicateInternEvents $sameEvents $sameStatus $true)
        Assert-TestEqual 1 $sameResult.Count "Same fingerprint must collapse when dedup is enabled."
        Assert-TestEqual 0 $sameStatus.feishuCommunicationConflicts "Exact semantic duplicates are not conflicts."

        $enabledConflictEvents = @(
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "B" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpB),
            (New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "A duplicate" -ArtifactType "communication" -EventKey $key -ReportDisposition "communication" -EventFingerprint $fpA)
        )
        $enabledConflictStatus = New-SourceStatus
        $enabledConflictResult = @(Remove-DuplicateInternEvents $enabledConflictEvents $enabledConflictStatus $true)
        Assert-TestEqual 2 $enabledConflictResult.Count "A/B/A should collapse the exact A duplicate when dedup is enabled."
        Assert-TestEqual 1 $enabledConflictStatus.feishuCommunicationConflicts "A/B/A enabled conflict count is incorrect."
        Assert-TestEqual 2 @($enabledConflictResult | Where-Object { $_.reportDisposition -eq "review_only" -and -not $_.include -and $_.needsHumanReview }).Count "Exact duplicate folding re-enabled a review_only conflict event."
    }

    Invoke-TestCase "collector 状态计数与严格 UTF-8" {
        $collectorConfig = $oldConfigRaw | ConvertFrom-Json
        $collectorConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = $true
            recordsDirectory = $communicationDirectory
        })
        $recordPath = Get-FeishuRecordPath $communicationDirectory $fixtureDate
        $records = @(
            (New-TestCommunicationRecord -RecordId "fc-10000000000000000000000000000001" -SafeSummary "讨论接口边界"),
            (New-TestCommunicationRecord -RecordId "fc-10000000000000000000000000000002" -OccurredAt "2026-07-09T23:00:00+08:00" -SafeSummary "讨论前一日方案"),
            (New-TestCommunicationRecord -RecordId "fc-10000000000000000000000000000003" -SafeSummary "仅本人可见" -Scope "private")
        )
        $validLines = @($records | ForEach-Object { $_ | ConvertTo-Json -Compress })
        Write-TestUtf8File $recordPath (($validLines + '{"truncated":') -join "`n")

        $status = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents $collectorConfig $fixtureDate $repositoryRoot $status)
        Assert-TestEqual "partial" $status.feishuCommunicationStatus "Mixed valid and rejected rows must be partial."
        Assert-TestEqual 4 $status.feishuCommunicationRecordsRead "Collector read count is incorrect."
        Assert-TestEqual 1 $status.feishuCommunicationRecordsAccepted "Collector accepted count is incorrect."
        Assert-TestEqual 1 $status.feishuCommunicationRecordsFiltered "Collector filtered count is incorrect."
        Assert-TestEqual 1 $status.feishuCommunicationRecordsHidden "Collector hidden count is incorrect."
        Assert-TestEqual 1 $status.feishuCommunicationRecordsRejected "Collector rejected count is incorrect."
        Assert-TestEqual $status.feishuCommunicationRecordsRead ($status.feishuCommunicationRecordsAccepted + $status.feishuCommunicationRecordsFiltered + $status.feishuCommunicationRecordsHidden + $status.feishuCommunicationRecordsRejected) "Collector read identity is broken."
        Assert-TestEqual 1 $events.Count "Only one physical record should create an event."
        Assert-TestEqual "communication" $events[0].reportDisposition "Engineering communication must enter the communication disposition."
        Assert-TestEqual "" $events[0].evidence "Communication evidence must be empty."

        Write-TestUtf8File $recordPath ($validLines[0] + "`n")
        $loadedStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $collectorConfig $fixtureDate $repositoryRoot $loadedStatus)
        Assert-TestEqual "loaded" $loadedStatus.feishuCommunicationStatus "Valid input must load."

        $lock = [System.IO.File]::Open($recordPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $lockedStatus = New-SourceStatus
            [void](Get-FeishuCommunicationEvents $collectorConfig $fixtureDate $repositoryRoot $lockedStatus)
            Assert-TestEqual "read_error" $lockedStatus.feishuCommunicationStatus "Exclusive lock must produce read_error."
        } finally {
            $lock.Dispose()
        }

        [System.IO.File]::WriteAllBytes($recordPath, [byte[]](0xC3, 0x28))
        $invalidStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $collectorConfig $fixtureDate $repositoryRoot $invalidStatus)
        Assert-TestEqual "invalid_input" $invalidStatus.feishuCommunicationStatus "Invalid UTF-8 must be file-level invalid_input."
        Assert-TestEqual 0 $invalidStatus.feishuCommunicationRecordsRead "File-level invalid input must zero all counts."

        Remove-Item -LiteralPath $recordPath -Force
        $missingStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $collectorConfig $fixtureDate $repositoryRoot $missingStatus)
        Assert-TestEqual "missing_input" $missingStatus.feishuCommunicationStatus "Missing daily record file must be missing_input."
    }

    Invoke-TestCase "collector 持流二次安全复核先于 Length 读取与解析" {
        $caseRoot = Join-Path $testRoot ("collector-post-open-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot 'records'
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $recordPath = Get-FeishuRecordPath $recordsDirectory $fixtureDate
        $privateMarker = '讨论 COLLECTOR-POSTOPEN-PRIVATE-MARKER'
        Write-TestJsonLines $recordPath @(
            (New-TestCommunicationRecord -RecordId 'fc-91000000000000000000000000000001' -SafeSummary $privateMarker)
        )
        $before = [System.IO.File]::ReadAllBytes($recordPath)
        $config = $oldConfigRaw | ConvertFrom-Json
        $config | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{
            enabled = $true
            recordsDirectory = $recordsDirectory
        })
        $originalRecordOpen = (Get-Command Open-FeishuCommunicationReadStream).ScriptBlock

        foreach ($replacementKind in @('hard_link', 'reparse_point')) {
            $probe = [pscustomobject]@{
                safety = 0
                open = 0
                read = 0
                parse = 0
                writeBlocked = $false
                deleteBlocked = $false
            }
            $outcome = & {
                function Test-FeishuRecordTargetSafety {
                    param([string]$RecordPath, [string]$RecordsDirectory, [bool]$RequireExistingFile = $false)
                    $probe.safety++
                    if ($probe.safety -eq 1) {
                        Assert-TestFalse $RequireExistingFile "Collector pre-open safety unexpectedly required an existing leaf."
                        return $true
                    }
                    Assert-TestTrue $RequireExistingFile "Collector post-open safety did not require the opened leaf to remain present."
                    $competingWrite = $null
                    try {
                        $competingWrite = [System.IO.File]::Open(
                            $RecordPath,
                            [System.IO.FileMode]::Open,
                            [System.IO.FileAccess]::Write,
                            ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
                        )
                    } catch [System.IO.IOException] {
                        $probe.writeBlocked = $true
                    } finally {
                        if ($null -ne $competingWrite) { $competingWrite.Dispose() }
                    }
                    try {
                        [System.IO.File]::Delete($RecordPath)
                    } catch [System.IO.IOException] {
                        $probe.deleteBlocked = $true
                    } catch [System.UnauthorizedAccessException] {
                        $probe.deleteBlocked = $true
                    }
                    return $false
                }
                function Open-FeishuCommunicationReadStream {
                    param([string]$RecordPath)
                    $probe.open++
                    return & $originalRecordOpen $RecordPath
                }
                function Read-FeishuCommunicationBytesFromStream {
                    param([System.IO.Stream]$Stream)
                    $probe.read++
                    throw "A failed post-open collector check reached Length or Read."
                }
                function ConvertFrom-FeishuUtf8Bytes {
                    param([byte[]]$Bytes)
                    $probe.parse++
                    throw "A failed post-open collector check reached parsing."
                }
                $status = New-SourceStatus
                $events = @(Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $status)
                return [pscustomobject]@{ status = $status; events = $events; replacement = $replacementKind }
            }

            Assert-TestEqual 2 $probe.safety "Collector target safety was not checked exactly before and after open."
            Assert-TestEqual 1 $probe.open "Collector did not open the daily JSONL exactly once."
            Assert-TestEqual 0 $probe.read "A failed post-open collector check reached Length or Read."
            Assert-TestEqual 0 $probe.parse "A failed post-open collector check reached UTF-8 or JSON parsing."
            Assert-TestTrue $probe.writeBlocked "The held collector stream allowed a competing write handle."
            Assert-TestTrue $probe.deleteBlocked "The held collector stream allowed deletion."
            Assert-TestEqual 'misconfigured' $outcome.status.feishuCommunicationStatus "A failed post-open collector check did not become misconfigured."
            Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsRead "A failed post-open collector check retained a read count."
            Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsAccepted "A failed post-open collector check retained an accepted count."
            Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsFiltered "A failed post-open collector check retained a filtered count."
            Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsHidden "A failed post-open collector check retained a hidden count."
            Assert-TestEqual 0 $outcome.status.feishuCommunicationRecordsRejected "A failed post-open collector check retained a rejected count."
            Assert-TestEqual 0 $outcome.status.feishuCommunicationConflicts "A failed post-open collector check retained a conflict count."
            Assert-TestEqual 0 @($outcome.events).Count "A failed post-open collector check created an event."
            $outcomeText = $outcome | Out-String
            Assert-TestNotContains $outcomeText $privateMarker "A failed post-open collector check leaked record content."
            Assert-TestNotContains $outcomeText $recordPath "A failed post-open collector check leaked the daily path."
            Assert-TestNotContains $outcomeText 'fc-91000000000000000000000000000001' "A failed post-open collector check leaked a recordId."
            Assert-TestBytesEqual $before ([System.IO.File]::ReadAllBytes($recordPath)) "A failed post-open collector check changed daily bytes."
            $disposeProof = [System.IO.File]::Open($recordPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            $disposeProof.Dispose()
        }

        $generatorSource = Get-TestGeneratorSourceText $generatorPath
        $collectorOpenIndex = $generatorSource.IndexOf('$stream = Open-FeishuCommunicationReadStream $recordPath', [System.StringComparison]::Ordinal)
        $collectorRecheckIndex = $generatorSource.IndexOf('$postOpenTargetSafe = Test-FeishuRecordTargetSafety', [System.StringComparison]::Ordinal)
        $collectorReadIndex = $generatorSource.IndexOf('$streamRead = Read-FeishuCommunicationBytesFromStream $stream', [System.StringComparison]::Ordinal)
        Assert-TestTrue ($collectorOpenIndex -ge 0 -and $collectorRecheckIndex -gt $collectorOpenIndex -and $collectorReadIndex -gt $collectorRecheckIndex) "Collector source order is not precheck-open-recheck-read."
    }

    Invoke-TestCase "collector 与 generator 拒绝 HardLink daily JSONL 且零打开读取" {
        $caseRoot = Join-Path $testRoot ("collector-hardlink-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outsideDirectory = Join-Path $caseRoot "outside"
        $outputDirectory = Join-Path $caseRoot "output"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        New-Item -ItemType Directory -Path $recordsDirectory, $outsideDirectory, $sessionsDirectory -Force | Out-Null
        $outsideMarker = "讨论硬链接外部身份夹具"
        $outsidePath = Join-Path $outsideDirectory "outside.private.jsonl"
        Write-TestJsonLines $outsidePath @(
            (New-TestCommunicationRecord -RecordId "fc-90000000000000000000000000000001" -SafeSummary $outsideMarker)
        )
        $recordPath = Get-FeishuRecordPath $recordsDirectory $fixtureDate
        New-Item -ItemType HardLink -Path $recordPath -Target $outsidePath | Out-Null
        $hardLinkItem = Get-Item -LiteralPath $recordPath -Force
        Assert-TestEqual "HardLink" ([string]$hardLinkItem.LinkType) "The collector fixture is not a real HardLink."
        Assert-TestFalse (($hardLinkItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) "The HardLink fixture unexpectedly became a reparse point."
        $outsideBefore = [System.IO.File]::ReadAllBytes($outsidePath)
        $linkBefore = [System.IO.File]::ReadAllBytes($recordPath)

        $config = [ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitRepositories = @()
            summary = [ordered]@{ enabled = $true; maxItems = 5 }
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        }
        $configObject = $config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath $config
        $openProbe = [pscustomobject]@{ calls = 0; read = 0; parse = 0 }
        $collectorResult = & {
            function Open-FeishuCommunicationReadStream {
                param([string]$RecordPath)
                $openProbe.calls++
                throw "Collector attempted to open a rejected HardLink."
            }
            function Read-FeishuCommunicationBytesFromStream {
                param([System.IO.Stream]$Stream)
                $openProbe.read++
                throw "Collector attempted to read a rejected HardLink."
            }
            function ConvertFrom-FeishuUtf8Bytes {
                param([byte[]]$Bytes)
                $openProbe.parse++
                throw "Collector attempted to parse a rejected HardLink."
            }
            $status = New-SourceStatus
            $events = @(Get-FeishuCommunicationEvents $configObject $fixtureDate $repositoryRoot $status)
            return [pscustomobject]@{ status = $status; events = $events }
        }
        Assert-TestEqual 0 $openProbe.calls "Collector opened a hard-linked daily JSONL."
        Assert-TestEqual 0 $openProbe.read "Collector read a hard-linked daily JSONL."
        Assert-TestEqual 0 $openProbe.parse "Collector parsed a hard-linked daily JSONL."
        Assert-TestEqual "misconfigured" $collectorResult.status.feishuCommunicationStatus "Collector accepted a hard-linked daily JSONL."
        Assert-TestEqual 0 $collectorResult.status.feishuCommunicationRecordsRead "Collector read a hard-linked daily JSONL."
        Assert-TestEqual 0 $collectorResult.status.feishuCommunicationRecordsAccepted "Collector accepted a hard-linked daily JSONL."
        Assert-TestEqual 0 @($collectorResult.events).Count "Collector created an event from a hard-linked daily JSONL."
        $statusText = $collectorResult.status | Out-String
        Assert-TestNotContains $statusText $outsideMarker "HardLink rejection leaked record content into SourceStatus."
        Assert-TestNotContains $statusText $outsidePath "HardLink rejection leaked the outside path into SourceStatus."
        Assert-TestNotContains $statusText $recordPath "HardLink rejection leaked the record path into SourceStatus."

        $generatorSource = Get-TestGeneratorSourceText $generatorPath
        Assert-TestContains $generatorSource '$stream = Open-FeishuCommunicationReadStream $recordPath' "Generator bypassed the shadowable collector-open seam."
        Assert-TestNotContains $generatorSource '[System.IO.File]::Open(' "Generator contains a direct collector file-open bypass."
        $generatorResult = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $generatorResult.exitCode "Generator did not render a fail-closed HardLink source status."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($generatorResult.standardError)) "Generator wrote an error stream for a rejected HardLink source."
        $draftPath = $generatorResult.standardOutput.Trim()
        Assert-TestTrue (Test-Path -LiteralPath $draftPath -PathType Leaf) "Generator did not create a draft after rejecting HardLink input."
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        Assert-TestContains $content "Feishu communication: misconfigured; 0 read" "Rendered SourceStatus did not preserve pre-open HardLink rejection."
        foreach ($privateMarker in @($outsideMarker, $outsidePath, $recordPath)) {
            Assert-TestNotContains $content $privateMarker "HardLink source content or path entered Markdown."
            Assert-TestNotContains ($generatorResult.standardOutput + $generatorResult.standardError) $privateMarker "HardLink source content or path entered generator streams."
        }
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outsidePath)) "Collector or generator changed outside HardLink bytes."
        Assert-TestBytesEqual $linkBefore ([System.IO.File]::ReadAllBytes($recordPath)) "Collector or generator changed linked daily bytes."
    }

    Invoke-TestCase "沟通分区摘要与 Manual 路径脱敏确定性" {
        $reportRoot = Join-Path $testRoot "报告 隐私 fixture"
        $reportRecords = Join-Path $reportRoot "records"
        $reportNotes = Join-Path $reportRoot "notes"
        $reportOutput = Join-Path $reportRoot "output"
        New-Item -ItemType Directory -Path $reportRecords, $reportNotes -Force | Out-Null

        $secretPathText = 'C:\Fixture Root (Private)\SecretName.md'
        Write-TestUtf8File (Join-Path $reportNotes "$fixtureDate.md") "检查 $secretPathText 后完善接口测试"
        $recordPath = Get-FeishuRecordPath $reportRecords $fixtureDate
        $reportRecordsData = @(
            (New-TestCommunicationRecord -RecordId "fc-20000000000000000000000000000001" -SafeSummary "讨论接口边界" -Outcome "confirmed" -Scope "engineering"),
            (New-TestCommunicationRecord -RecordId "fc-20000000000000000000000000000002" -SafeSummary "待确认需求取舍" -Scope "mixed"),
            (New-TestCommunicationRecord -RecordId "fc-20000000000000000000000000000003" -SafeSummary "可能需要调整虚构接口" -Scope "engineering"),
            (New-TestCommunicationRecord -RecordId "fc-20000000000000000000000000000004" -SafeSummary "已完成虚构接口测试" -Scope "engineering")
        )
        Write-TestJsonLines $recordPath $reportRecordsData

        $reportConfig = [ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $reportOutput
            gitRepositories = @()
            filters = [ordered]@{
                includeKeywords = @("接口", "测试", "沟通")
                projectKeywords = @("intern-skill")
                excludeKeywords = @("无关项目")
            }
            deduplication = [ordered]@{ enabled = $true }
            summary = [ordered]@{ enabled = $true; maxItems = 5 }
            codex = [ordered]@{
                sessionsDirectory = (Join-Path $reportRoot "missing-sessions")
                parseSessionContent = $true
            }
            feishu = [ordered]@{
                enabled = $true
                mode = "manual"
                manualNotesPath = ""
                manualNotesDirectory = $reportNotes
            }
            feishuCommunication = [ordered]@{
                enabled = $true
                recordsDirectory = $reportRecords
            }
            github = [ordered]@{ enabled = $false; useGhCli = $true; repositories = @() }
        }
        $reportConfigPath = Join-Path $reportRoot "config.json"
        Write-TestJsonFile $reportConfigPath $reportConfig

        $firstPath = [string](& $generatorPath -ConfigPath $reportConfigPath -Date $fixtureDate)
        $firstContent = Get-Content -LiteralPath $firstPath -Raw -Encoding UTF8
        $reportAuditPath = Join-Path $reportOutput "intern-log-$fixtureDate.audit.json"
        $firstAudit = Get-Content -LiteralPath $reportAuditPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $communicationSection = Get-TestMarkdownSection $firstContent "沟通与协作"
        $completedSection = Get-TestMarkdownSection $firstContent "今日完成工作"
        $problemSection = Get-TestMarkdownSection $firstContent "遇到的问题"
        $humanSection = Get-TestMarkdownSection $firstContent "人工介入点"
        $reviewSection = Get-TestMarkdownSection $firstContent "人工确认区"

        Assert-TestContains $communicationSection "与指导老师讨论技术问题" "Fixed role/type communication title is missing."
        Assert-TestContains $communicationSection "沟通摘要：讨论接口边界" "Accepted sanitized summary is missing from details."
        Assert-TestContains $communicationSection "沟通结论已确认" "Confirmed outcome must use communication-only wording."
        Assert-TestNotContains $completedSection "讨论接口边界" "Communication leaked into completed work."
        Assert-TestNotContains $problemSection "讨论接口边界" "Communication leaked into problems."
        Assert-TestNotContains $humanSection "讨论接口边界" "Communication leaked into human events."
        Assert-TestContains $reviewSection "待确认需求取舍" "Mixed communication must enter human review."
        Assert-TestContains $reviewSection "可能需要调整虚构接口" "Ambiguous engineering communication must enter human review."
        Assert-TestContains $reviewSection "已完成虚构接口测试" "Completion-claim communication must enter human review."
        Assert-TestNotContains $communicationSection "可能需要调整虚构接口" "Ambiguous communication leaked into the body."
        Assert-TestNotContains $communicationSection "已完成虚构接口测试" "Completion claim leaked into the body."
        Assert-TestContains $firstContent "人工笔记 1 项、飞书沟通摘要 1 项" "Manual and communication summary counts were not separated."
        $summarySection = Get-TestMarkdownSection $firstContent "今日摘要"
        Assert-TestContains $summarySection "与指导老师讨论技术问题" "Deterministic summary did not use the fixed communication title."
        Assert-TestNotContains $summarySection "讨论接口边界" "safeSummary leaked into deterministic focus titles."
        Assert-TestNotContains $firstContent $secretPathText "Drive path leaked into Markdown."
        Assert-TestNotContains $firstContent "SecretName.md" "Sensitive basename leaked into Markdown."
        Assert-TestNotContains $firstContent $reportNotes "Manual notes source path leaked into Markdown."

        $secondPath = [string](& $generatorPath -ConfigPath $reportConfigPath -Date $fixtureDate)
        $secondContent = Get-Content -LiteralPath $secondPath -Raw -Encoding UTF8
        $secondAudit = Get-Content -LiteralPath $reportAuditPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $markerPattern = '\A<!-- intern-ledger-generation:gen:[0-9a-f]{32,64} -->\r?\n'
        $firstHumanPayload = [regex]::Replace($firstContent, $markerPattern, "")
        $secondHumanPayload = [regex]::Replace($secondContent, $markerPattern, "")
        Assert-TestEqual $firstHumanPayload $secondHumanPayload "Complete fixture human payload is not deterministic."
        Assert-TestTrue ([string]$firstAudit.generationId -cne [string]$secondAudit.generationId) "Same-date rerun reused a generation ID."
        Assert-TestEqual ([string]$firstAudit.generationId) ([string]$secondAudit.previousGenerationId) "Same-date generation chain is broken."
        Assert-TestEqual 1 @($secondAudit.generationHistory).Count "Same-date rerun did not retain the prior generation."
    }

    Invoke-TestCase "collector 严格 schema 枚举 ID 时间控制字符与敏感隐藏" {
        $caseRoot = Join-Path $testRoot ("schema-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $config = $oldConfigRaw | ConvertFrom-Json
        $config | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{ enabled = $true; recordsDirectory = $recordsDirectory })
        $path = Get-FeishuRecordPath $recordsDirectory $fixtureDate

        $valid = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000001" -SafeSummary "讨论有效记录"
        $unknown = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000002"
        $unknown | Add-Member -NotePropertyName unexpected -NotePropertyValue "fixture"
        $missing = [pscustomobject][ordered]@{
            schemaVersion = 1; recordId = "fc-30000000000000000000000000000003"; occurredAt = "2026-07-10T09:30:00+08:00"
            counterpartyRole = "mentor"; communicationType = "technical_discussion"; safeSummary = "缺字段"; outcome = "discussed"
        }
        $schemaType = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000004"
        $schemaType.schemaVersion = "1"
        $badEnum = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000005" -CounterpartyRole "manager"
        $badId = New-TestCommunicationRecord -RecordId "FC-30000000000000000000000000000006"
        $badTime = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000007" -OccurredAt "2026-07-10T09:30:00"
        $control = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000008" -SafeSummary "包含`t控制"
        $sensitive = New-TestCommunicationRecord -RecordId "fc-30000000000000000000000000000009" -SafeSummary "参考 https://fixture.invalid/private"
        $badTimeTab = New-TestCommunicationRecord -RecordId "fc-3000000000000000000000000000000a" -OccurredAt "2026-07-10T09:30:00`t+08:00"
        $badTimeWords = New-TestCommunicationRecord -RecordId "fc-3000000000000000000000000000000b" -OccurredAt "July 10, 2026 09:30:00 +08:00"
        $badTimeSlashes = New-TestCommunicationRecord -RecordId "fc-3000000000000000000000000000000c" -OccurredAt "2026/07/10 09:30:00+08:00"
        $whitespaceSummary = New-TestCommunicationRecord -RecordId "fc-3000000000000000000000000000000d" -SafeSummary " 讨论原始空格 "
        $decomposedSummary = New-TestCommunicationRecord -RecordId "fc-3000000000000000000000000000000e" -SafeSummary "Cafe$([char]0x0301)"
        $serialized = @(@($valid, $unknown, $missing, $schemaType, $badEnum, $badId, $badTime, $control, $sensitive, $badTimeTab, $badTimeWords, $badTimeSlashes, $whitespaceSummary, $decomposedSummary) | ForEach-Object { $_ | ConvertTo-Json -Compress })
        $duplicatePropertyLine = ($valid | ConvertTo-Json -Compress).Replace('"safeSummary":"讨论有效记录"', '"safeSummary":"first","safeSummary":"second"')
        Write-TestUtf8File $path (($serialized + $duplicatePropertyLine) -join "`n")

        $status = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $status)
        Assert-TestEqual 15 $status.feishuCommunicationRecordsRead "Schema fixture read count is incorrect."
        Assert-TestEqual 1 $status.feishuCommunicationRecordsAccepted "Valid schema record was not accepted."
        Assert-TestEqual 1 $status.feishuCommunicationRecordsHidden "Sensitive valid record must be hidden."
        Assert-TestEqual 13 $status.feishuCommunicationRecordsRejected "Strict schema rejection count is incorrect."
        Assert-TestEqual "partial" $status.feishuCommunicationStatus "Schema mixture must be partial."
        Assert-TestEqual 1 $events.Count "Rejected or hidden schema records created events."
    }

    Invoke-TestCase "collector 对 U+FEFF 手工篡改文件级失败关闭" {
        $caseRoot = Join-Path $testRoot ("feff-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $config = $oldConfigRaw | ConvertFrom-Json
        $config | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{ enabled = $true; recordsDirectory = $recordsDirectory })
        $path = Get-FeishuRecordPath $recordsDirectory $fixtureDate
        $record = New-TestCommunicationRecord -RecordId "fc-31000000000000000000000000000001" -SafeSummary ("讨论" + [char]0xFEFF + "边界")
        Write-TestUtf8File $path (($record | ConvertTo-Json -Compress) + "`n")

        $status = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $status)
        Assert-TestEqual "invalid_input" $status.feishuCommunicationStatus "U+FEFF file must fail closed."
        Assert-TestEqual 0 $status.feishuCommunicationRecordsRead "File-level U+FEFF failure must zero counts."
        Assert-TestEqual 0 $events.Count "U+FEFF file created an event."
    }

    Invoke-TestCase "敏感记录逐类 hidden 且不进入 Markdown" {
        $caseRoot = Join-Path $testRoot ("hidden-matrix-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $sensitiveValues = @(
            "https://private.example/path",
            "www.private.example/path",
            "fixture.user@example.invalid",
            "+8613812345678",
            "Bearer abcdef123456",
            "Authorization: Bearer abcdef123456",
            "eyJmaXh0dXJl.eyJwYXlsb2Fk.Zml4dHVyZVNpZw",
            "jwt=fixture-secret",
            "token=fixture-value",
            "password=fixture-value",
            "secret=fixture-value",
            "api_key=fixture-value",
            "tenant_access_token=abc12345",
            "user_access_token=abc12345",
            "refresh_token=abc12345",
            "client_secret=abc12345",
            "app_secret=abc12345",
            "om_12345678",
            "@fixture_user",
            'C:\Private Group\Alice.md',
            'C:/Private Group/Alice.md',
            '\\server\share\Alice.md',
            'Private Group\Alice Secret.md',
            'Private Group/Alice Secret.md',
            "王老师建议调整接口"
        )
        $records = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $sensitiveValues.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord `
                -RecordId ("fc-32{0}" -f $index.ToString("x30")) `
                -SafeSummary $sensitiveValues[$index]))
        }
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @($records.ToArray())
        $config = [ordered]@{
            timezone = "Asia/Shanghai"; outputDirectory = $outputDirectory; gitRepositories = @()
            codex = [ordered]@{ sessionsDirectory = (Join-Path $caseRoot "missing-sessions"); parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        }
        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath $config

        $draftPath = [string](& $generatorPath -ConfigPath $configPath -Date $fixtureDate)
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        Assert-TestContains $content "$($sensitiveValues.Count) hidden" "Sensitive hidden count is missing."
        foreach ($sensitiveValue in $sensitiveValues) {
            Assert-TestNotContains $content $sensitiveValue "Sensitive content entered Markdown."
        }
        $collectorStatus = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents ($config | ConvertTo-Json -Depth 12 | ConvertFrom-Json) $fixtureDate $repositoryRoot $collectorStatus)
        Assert-TestEqual $sensitiveValues.Count $collectorStatus.feishuCommunicationRecordsHidden "Sensitive records were not all hidden."
        Assert-TestEqual 0 $events.Count "Hidden records created InternEvents."
    }

    Invoke-TestCase "bare JWT/Bearer 允许与凭据形态阻断" {
        $caseRoot = Join-Path $testRoot ("credential-shape-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $allowedConcepts = @(
            "JWT",
            "Bearer",
            "讨论 JWT 解析策略",
            "分析 Bearer 认证头处理",
            "讨论 token 解析策略",
            "研究 password 字段命名",
            "研究 API key 校验逻辑"
        )
        $credentialShapes = @(
            "Bearer abcdef123456",
            "Authorization: Bearer abcdef123456",
            "eyJmaXh0dXJl.eyJwYXlsb2Fk.Zml4dHVyZVNpZw",
            "jwt=fixture-secret",
            "token=fixture-secret",
            "client_secret=fixture-secret"
        )
        foreach ($allowedConcept in $allowedConcepts) {
            Assert-TestEqual "" (Get-FeishuSensitiveCategory $allowedConcept) "A bare credential concept was incorrectly treated as a credential value."
        }
        foreach ($credentialShape in $credentialShapes) {
            Assert-TestEqual "credential" (Get-FeishuSensitiveCategory $credentialShape) "A credential-shaped fixture was not classified as credential."
        }

        $records = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $allowedConcepts.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord `
                -RecordId ("fc-71{0}" -f $index.ToString("x30")) `
                -SafeSummary $allowedConcepts[$index]))
        }
        for ($index = 0; $index -lt $credentialShapes.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord `
                -RecordId ("fc-72{0}" -f $index.ToString("x30")) `
                -SafeSummary $credentialShapes[$index]))
        }
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @($records.ToArray())
        $config = [ordered]@{
            timezone = "Asia/Shanghai"; outputDirectory = $outputDirectory; gitRepositories = @()
            summary = [ordered]@{ enabled = $true; maxItems = 10 }
            codex = [ordered]@{ sessionsDirectory = (Join-Path $caseRoot "missing-sessions"); parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        }
        $configObject = $config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $collectorStatus = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents $configObject $fixtureDate $repositoryRoot $collectorStatus)
        Assert-TestEqual $allowedConcepts.Count $collectorStatus.feishuCommunicationRecordsAccepted "Allowed credential concepts were not accepted."
        Assert-TestEqual $credentialShapes.Count $collectorStatus.feishuCommunicationRecordsHidden "Credential-shaped records were not hidden."
        Assert-TestEqual $allowedConcepts.Count $events.Count "Credential-shaped records created events or allowed concepts were lost."
        foreach ($event in $events) {
            Assert-TestEqual "communication" $event.reportDisposition "An allowed credential concept did not remain ordinary engineering communication."
            Assert-TestTrue $event.include "An allowed credential concept was excluded from the communication body."
            Assert-TestFalse $event.needsHumanReview "An allowed credential concept was sent to human review."
        }

        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath $config
        $draftPath = [string](& $generatorPath -ConfigPath $configPath -Date $fixtureDate)
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        $communicationSection = Get-TestMarkdownSection $content "沟通与协作"
        foreach ($allowedConcept in $allowedConcepts) {
            Assert-TestContains $communicationSection $allowedConcept "An allowed credential concept is missing from the communication body."
        }
        foreach ($credentialShape in $credentialShapes) {
            Assert-TestNotContains $content $credentialShape "A credential-shaped fixture entered Markdown."
        }
    }

    Invoke-TestCase "相对路径端到端阻断（真实 helper CLI 到 Markdown）" {
        $caseRoot = Join-Path $testRoot ("relative-path-e2e-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        New-Item -ItemType Directory -Path $recordsDirectory, $sessionsDirectory -Force | Out-Null
        $configPath = Join-Path $caseRoot "config.json"
        $config = [ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitRepositories = @()
            filters = [ordered]@{
                includeKeywords = @("沟通", "测试")
                projectKeywords = @("intern-skill")
                excludeKeywords = @("无关项目")
            }
            deduplication = [ordered]@{ enabled = $true }
            summary = [ordered]@{ enabled = $true; maxItems = 5 }
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        }
        Write-TestJsonFile $configPath $config

        $pathMarkers = @(
            "src/main.cs",
            'src\main.cs',
            '.\secret.txt',
            "./secret.txt",
            '..\secret.txt',
            "../secret.txt",
            'folder\file.txt',
            "folder/file.txt"
        )
        $recordPath = Get-FeishuRecordPath $recordsDirectory $fixtureDate
        foreach ($pathMarker in $pathMarkers) {
            Assert-TestEqual "local_path" (Get-FeishuSensitiveCategory $pathMarker) "A required relative-path marker was not classified as local_path."
            $helperInput = (@("peer", "collaboration", $pathMarker, "q") -join "`r`n") + "`r`n"
            $helperResult = Invoke-TestWindowsPowerShellFile `
                -ScriptPath $helperPath `
                -Arguments @("-ConfigPath", $configPath) `
                -StandardInput $helperInput
            Assert-TestEqual 2 $helperResult.exitCode "Real helper CLI did not reject a relative-path summary."
            Assert-TestTrue (-not (Test-Path -LiteralPath $recordPath)) "Real helper CLI wrote a rejected relative-path summary."
        }

        foreach ($ordinaryExpression in @("Git/Codex 协作方式", "HTTP/2 行为", "通过/失败统计")) {
            Assert-TestEqual "" (Get-FeishuSensitiveCategory $ordinaryExpression) "An ordinary slash expression was misclassified as a local path."
        }

        $tamperedRecords = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $pathMarkers.Count; $index++) {
            [void]$tamperedRecords.Add((New-TestCommunicationRecord `
                -RecordId ("fc-70{0}" -f $index.ToString("x30")) `
                -SafeSummary $pathMarkers[$index]))
        }
        Write-TestJsonLines $recordPath @($tamperedRecords.ToArray())

        $collectorStatus = New-SourceStatus
        $collectorConfig = $config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $events = @(Get-FeishuCommunicationEvents $collectorConfig $fixtureDate $repositoryRoot $collectorStatus)
        Assert-TestEqual $pathMarkers.Count $collectorStatus.feishuCommunicationRecordsHidden "Collector did not hide every relative-path record."
        Assert-TestEqual 0 $events.Count "Collector created events from relative-path records."

        $generatorResult = Invoke-TestWindowsPowerShellFile `
            -ScriptPath $generatorPath `
            -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $generatorResult.exitCode "Generator failed after real helper rejection and tampered JSONL collection."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($generatorResult.standardError)) "Generator wrote an error stream in the relative-path end-to-end gate."
        $draftPath = $generatorResult.standardOutput.Trim()
        Assert-TestTrue (Test-Path -LiteralPath $draftPath -PathType Leaf) "Relative-path end-to-end gate did not produce a draft."
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        Assert-TestContains $content "$($pathMarkers.Count) hidden" "Relative-path hidden count is missing from Markdown."
        foreach ($pathMarker in $pathMarkers) {
            Assert-TestNotContains $content $pathMarker "A relative-path marker entered Markdown."
        }
    }

    Invoke-TestCase "collector 文件行数单行长度与截断边界" {
        $caseRoot = Join-Path $testRoot ("boundary-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $config = $oldConfigRaw | ConvertFrom-Json
        $config | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{ enabled = $true; recordsDirectory = $recordsDirectory })
        $path = Get-FeishuRecordPath $recordsDirectory $fixtureDate
        $record = New-TestCommunicationRecord -RecordId "fc-40000000000000000000000000000001" -SafeSummary "讨论边界记录"
        $json = $record | ConvertTo-Json -Compress

        $line4096 = $json + (" " * (4096 - ([System.Text.Encoding]::UTF8.GetByteCount($json))))
        $line4097 = $line4096 + " "
        Write-TestUtf8File $path (($json, $line4096, $line4097) -join "`n")
        $lineStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $lineStatus)
        Assert-TestEqual 3 $lineStatus.feishuCommunicationRecordsRead "Line boundary read count is incorrect."
        Assert-TestEqual 2 $lineStatus.feishuCommunicationRecordsAccepted "4096-byte line should remain valid."
        Assert-TestEqual 1 $lineStatus.feishuCommunicationRecordsRejected "4097-byte line should reject only itself."

        Write-TestUtf8File $path ($json + "`n" + '{"schemaVersion":1')
        $truncatedStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $truncatedStatus)
        Assert-TestEqual 1 $truncatedStatus.feishuCommunicationRecordsAccepted "Valid line before a truncated tail was lost."
        Assert-TestEqual 1 $truncatedStatus.feishuCommunicationRecordsRejected "Truncated tail should reject only itself."
        Assert-TestEqual "partial" $truncatedStatus.feishuCommunicationStatus "Truncated tail should produce partial."

        Write-TestUtf8File $path ((1..200 | ForEach-Object { $json }) -join "`n")
        $twoHundredStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $twoHundredStatus)
        Assert-TestEqual "loaded" $twoHundredStatus.feishuCommunicationStatus "Exactly 200 records should load."
        Assert-TestEqual 200 $twoHundredStatus.feishuCommunicationRecordsAccepted "Exactly 200 records were not processed."

        Write-TestUtf8File $path ((1..201 | ForEach-Object { $json }) -join "`n")
        $tooManyStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $tooManyStatus)
        Assert-TestEqual "invalid_input" $tooManyStatus.feishuCommunicationStatus "201 records must be file-level invalid_input."
        Assert-TestEqual 0 $tooManyStatus.feishuCommunicationRecordsRead "File-level record overflow must zero counts."

        $exactBytes = New-Object byte[] 1048576
        for ($index = 0; $index -lt $exactBytes.Length; $index++) { $exactBytes[$index] = 0x20 }
        [System.IO.File]::WriteAllBytes($path, $exactBytes)
        $exactStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $exactStatus)
        Assert-TestEqual "missing_input" $exactStatus.feishuCommunicationStatus "Exactly 1 MiB of empty physical input must not be treated as overflow."

        [System.IO.File]::WriteAllBytes($path, [byte[]](@($exactBytes) + @(0x20)))
        $tooLargeStatus = New-SourceStatus
        [void](Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $tooLargeStatus)
        Assert-TestEqual "invalid_input" $tooLargeStatus.feishuCommunicationStatus "More than 1 MiB must be file-level invalid_input."
        Assert-TestEqual 0 $tooLargeStatus.feishuCommunicationRecordsRead "File-size overflow must zero counts."
    }

    Invoke-TestCase "recordsDirectory 拒绝仓库范围与 reparse point" {
        $insideRepository = Join-Path $repoPath "private-communication"
        New-Item -ItemType Directory -Path $insideRepository -Force | Out-Null
        $repoConfig = $oldConfigRaw | ConvertFrom-Json
        $repoConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{ enabled = $true; recordsDirectory = $insideRepository })
        Assert-TestEqual "misconfigured" (Get-FeishuCommunicationSettings $repoConfig $repositoryRoot).status "Repository-contained recordsDirectory must be rejected."

        $junctionRoot = Join-Path $testRoot ("junction-" + [guid]::NewGuid().ToString("N"))
        $junctionTarget = Join-Path $junctionRoot "target"
        $junctionPath = Join-Path $junctionRoot "records-link"
        New-Item -ItemType Directory -Path $junctionTarget -Force | Out-Null
        New-Item -ItemType Junction -Path $junctionPath -Target $junctionTarget | Out-Null
        $junctionConfig = $oldConfigRaw | ConvertFrom-Json
        $junctionConfig | Add-Member -NotePropertyName feishuCommunication -NotePropertyValue ([pscustomobject]@{ enabled = $true; recordsDirectory = $junctionPath })
        Assert-TestEqual "misconfigured" (Get-FeishuCommunicationSettings $junctionConfig $repositoryRoot).status "Reparse-point recordsDirectory must be rejected."
    }

    Invoke-TestCase "单侧 fingerprint 冲突及不同 recordId 同摘要保留" {
        $sharedKey = New-StableEventKey "feishu" "communication" @("fc-50000000000000000000000000000001")
        $fingerprinted = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "同一摘要" -ArtifactType "communication" -EventKey $sharedKey -ReportDisposition "communication" -EventFingerprint ("v1:sha256:" + ("d" * 64))
        $missingFingerprint = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "同一摘要" -ArtifactType "communication" -EventKey $sharedKey -ReportDisposition "communication" -EventFingerprint ""
        $status = New-SourceStatus
        $result = @(Remove-DuplicateInternEvents @($fingerprinted, $missingFingerprint) $status $false)
        Assert-TestEqual 1 $status.feishuCommunicationConflicts "Single-sided fingerprint must be a conflict."
        Assert-TestEqual 2 @($result | Where-Object { $_.reportDisposition -eq "review_only" }).Count "Single-sided conflict group was not isolated."

        $firstKey = New-StableEventKey "feishu" "communication" @("fc-50000000000000000000000000000002")
        $secondKey = New-StableEventKey "feishu" "communication" @("fc-50000000000000000000000000000003")
        $sameFingerprint = "v1:sha256:" + ("e" * 64)
        $first = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "相同摘要" -ArtifactType "communication" -EventKey $firstKey -ReportDisposition "communication" -EventFingerprint $sameFingerprint
        $second = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "相同摘要" -ArtifactType "communication" -EventKey $secondKey -ReportDisposition "communication" -EventFingerprint $sameFingerprint
        $separate = @(Remove-DuplicateInternEvents @($first, $second) (New-SourceStatus) $true)
        Assert-TestEqual 2 $separate.Count "Different recordIds with the same summary must both be retained."
    }

    Invoke-TestCase "冲突 JSONL 端到端在 dedup 开关下均隔离" {
        $caseRoot = Join-Path $testRoot ("conflict-e2e-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $sharedId = "fc-60000000000000000000000000000001"
        $firstSummary = "讨论虚构接口边界方案"
        $secondSummary = "讨论虚构接口回退方案"
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @(
            (New-TestCommunicationRecord -RecordId $sharedId -SafeSummary $firstSummary),
            (New-TestCommunicationRecord -RecordId $sharedId -SafeSummary $secondSummary)
        )

        foreach ($dedupEnabled in @($true, $false)) {
            $mode = if ($dedupEnabled) { "enabled" } else { "disabled" }
            $outputDirectory = Join-Path $caseRoot ("output-" + $mode)
            $config = [ordered]@{
                timezone = "Asia/Shanghai"; outputDirectory = $outputDirectory; gitRepositories = @()
                deduplication = [ordered]@{ enabled = $dedupEnabled }
                summary = [ordered]@{ enabled = $true; maxItems = 5 }
                codex = [ordered]@{ sessionsDirectory = (Join-Path $caseRoot "missing-sessions"); parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
                github = [ordered]@{ enabled = $false }
            }
            $configObject = $config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
            $status = New-SourceStatus
            $collected = @(Get-FeishuCommunicationEvents $configObject $fixtureDate $repositoryRoot $status)
            Assert-TestEqual "loaded" $status.feishuCommunicationStatus "Conflict fixture did not load before dedup."
            Assert-TestEqual 2 $collected.Count "Conflict fixture collector count is incorrect."
            $deduped = @(Remove-DuplicateInternEvents $collected $status $dedupEnabled)
            Assert-TestEqual "partial" $status.feishuCommunicationStatus "Conflict did not promote SourceStatus to partial."
            Assert-TestEqual 1 $status.feishuCommunicationConflicts "End-to-end conflict count is incorrect."
            Assert-TestEqual 2 $deduped.Count "Conflicting semantic variants must both remain."
            foreach ($event in $deduped) {
                Assert-TestEqual "review_only" $event.reportDisposition "A conflicting event was not review_only."
                Assert-TestFalse $event.include "A conflicting event remained included."
                Assert-TestTrue $event.needsHumanReview "A conflicting event lost human review."
            }

            $configPath = Join-Path $caseRoot ("config-" + $mode + ".json")
            Write-TestJsonFile $configPath $config
            $draftPath = [string](& $generatorPath -ConfigPath $configPath -Date $fixtureDate)
            $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
            $communicationSection = Get-TestMarkdownSection $content "沟通与协作"
            $summarySection = Get-TestMarkdownSection $content "今日摘要"
            $reviewSection = Get-TestMarkdownSection $content "人工确认区"
            Assert-TestNotContains $communicationSection $firstSummary "Conflict content entered the communication body."
            Assert-TestNotContains $communicationSection $secondSummary "Conflict content entered the communication body."
            Assert-TestNotContains $summarySection $firstSummary "Conflict content entered the deterministic summary."
            Assert-TestNotContains $summarySection $secondSummary "Conflict content entered the deterministic summary."
            Assert-TestContains $reviewSection $firstSummary "First conflict variant is missing from human confirmation."
            Assert-TestContains $reviewSection $secondSummary "Second conflict variant is missing from human confirmation."
            Assert-TestContains $content "Feishu communication: partial" "Rendered SourceStatus did not retain partial."
            Assert-TestContains $content "1 conflicts" "Rendered SourceStatus did not report the conflict."
        }
    }

    Invoke-TestCase "固定沟通标题按角色和类型映射" {
        $titleCases = @(
            [pscustomobject]@{ role = "mentor"; type = "technical_discussion"; expected = "与指导老师讨论技术问题" },
            [pscustomobject]@{ role = "peer"; type = "collaboration"; expected = "与同学开展研发协作沟通" },
            [pscustomobject]@{ role = "mentor"; type = "requirement_confirmation"; expected = "与指导老师确认需求" },
            [pscustomobject]@{ role = "peer"; type = "conclusion_confirmation"; expected = "与同学确认沟通结论" }
        )
        foreach ($titleCase in $titleCases) {
            Assert-TestEqual $titleCase.expected (Get-FeishuCommunicationTitle $titleCase.role $titleCase.type) "Fixed communication title mapping changed."
        }
    }

    Invoke-TestCase "completion ambiguity 固定词表仅进入人工确认" {
        $claimValues = @(
            "代码已实现",
            "完成接口调整",
            "接口已经改好",
            "已通过测试",
            "Tests pass",
            "Deployment complete",
            "结论待测试验证",
            "方案尚未验证",
            "需要进一步确认",
            "或许需要调整",
            "应该需要调整",
            "implemented",
            "implementation complete"
        )
        foreach ($claimValue in $claimValues) {
            Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" $claimValue) "A fixed review-only phrase was not isolated."
        }

        $caseRoot = Join-Path $testRoot ("claim-lexicon-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $records = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $claimValues.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord `
                -RecordId ("fc-61{0}" -f $index.ToString("x30")) `
                -SafeSummary $claimValues[$index]))
        }
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @($records.ToArray())
        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"; outputDirectory = $outputDirectory; gitRepositories = @()
            summary = [ordered]@{ enabled = $true; maxItems = 20 }
            codex = [ordered]@{ sessionsDirectory = (Join-Path $caseRoot "missing-sessions"); parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        })
        $draftPath = [string](& $generatorPath -ConfigPath $configPath -Date $fixtureDate)
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        $communicationSection = Get-TestMarkdownSection $content "沟通与协作"
        $summarySection = Get-TestMarkdownSection $content "今日摘要"
        $reviewSection = Get-TestMarkdownSection $content "人工确认区"
        foreach ($claimValue in $claimValues) {
            Assert-TestNotContains $communicationSection $claimValue "A review-only phrase entered the communication body."
            Assert-TestNotContains $summarySection $claimValue "A review-only phrase entered the deterministic summary."
            Assert-TestContains $reviewSection $claimValue "A review-only phrase is missing from human confirmation details."
        }
    }

    Invoke-TestCase "completion/ambiguity 正反例成对分流" {
        $reviewOnlyPhrases = @(
            "接口调整完成",
            "测试均已通过",
            "功能实现完毕",
            "接口已调整完成",
            "测试结果通过",
            "测试已通过",
            "功能已经上线",
            "代码改完了",
            "功能已开发完成",
            "修复好了",
            "The feature is complete",
            "仍需确认接口边界",
            "还需验证测试结论",
            "暂未验证部署结果",
            "同学提出需要复核",
            "结论待复核",
            "大概需要调整接口",
            "后续验证结论",
            "待测接口行为",
            "疑似存在问题",
            "预计需要修改"
        )
        $ordinaryPhrases = @(
            "讨论测试通过率统计口径",
            "分析构建成功率变化",
            "讨论故障复现可能性",
            "评审完成条件定义",
            "讨论成功状态字段"
        )
        foreach ($reviewOnlyPhrase in $reviewOnlyPhrases) {
            Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" $reviewOnlyPhrase) "A required completion or ambiguity phrase was not review_only."
        }
        foreach ($ordinaryPhrase in $ordinaryPhrases) {
            Assert-TestEqual "communication" (Get-FeishuCommunicationDisposition "engineering" $ordinaryPhrase) "An ordinary engineering metric or definition phrase was misclassified."
        }

        $caseRoot = Join-Path $testRoot ("paired-disposition-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $records = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $reviewOnlyPhrases.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord `
                -RecordId ("fc-73{0}" -f $index.ToString("x30")) `
                -SafeSummary $reviewOnlyPhrases[$index]))
        }
        for ($index = 0; $index -lt $ordinaryPhrases.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord `
                -RecordId ("fc-74{0}" -f $index.ToString("x30")) `
                -SafeSummary $ordinaryPhrases[$index]))
        }
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @($records.ToArray())
        $config = [ordered]@{
            timezone = "Asia/Shanghai"; outputDirectory = $outputDirectory; gitRepositories = @()
            summary = [ordered]@{ enabled = $true; maxItems = 30 }
            codex = [ordered]@{ sessionsDirectory = (Join-Path $caseRoot "missing-sessions"); parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        }
        $configObject = $config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $collectorStatus = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents $configObject $fixtureDate $repositoryRoot $collectorStatus)
        Assert-TestEqual ($reviewOnlyPhrases.Count + $ordinaryPhrases.Count) $events.Count "Paired disposition fixture did not collect every record."
        for ($index = 0; $index -lt $reviewOnlyPhrases.Count; $index++) {
            Assert-TestEqual "review_only" $events[$index].reportDisposition "A required review-only event changed disposition."
            Assert-TestFalse $events[$index].include "A required review-only event remained included."
            Assert-TestTrue $events[$index].needsHumanReview "A required review-only event lost human review."
        }
        for ($index = 0; $index -lt $ordinaryPhrases.Count; $index++) {
            $event = $events[$reviewOnlyPhrases.Count + $index]
            Assert-TestEqual "communication" $event.reportDisposition "An ordinary engineering communication changed disposition."
            Assert-TestTrue $event.include "An ordinary engineering communication was excluded."
            Assert-TestFalse $event.needsHumanReview "An ordinary engineering communication was sent to review."
        }

        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath $config
        $draftPath = [string](& $generatorPath -ConfigPath $configPath -Date $fixtureDate)
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        $communicationSection = Get-TestMarkdownSection $content "沟通与协作"
        $summarySection = Get-TestMarkdownSection $content "今日摘要"
        $reviewSection = Get-TestMarkdownSection $content "人工确认区"
        $reviewHeadingIndex = $content.IndexOf("# 人工确认区", [System.StringComparison]::Ordinal)
        Assert-TestTrue ($reviewHeadingIndex -ge 0) "Human confirmation heading is missing."
        $outsideReviewSection = $content.Substring(0, $reviewHeadingIndex)
        foreach ($reviewOnlyPhrase in $reviewOnlyPhrases) {
            Assert-TestNotContains $communicationSection $reviewOnlyPhrase "A review-only phrase entered the communication body."
            Assert-TestNotContains $summarySection $reviewOnlyPhrase "A review-only phrase entered the daily summary or focus."
            Assert-TestNotContains $outsideReviewSection $reviewOnlyPhrase "A review-only phrase appeared outside human confirmation."
            Assert-TestContains $reviewSection $reviewOnlyPhrase "A review-only phrase is missing from human confirmation."
        }
        foreach ($ordinaryPhrase in $ordinaryPhrases) {
            Assert-TestContains $communicationSection $ordinaryPhrase "An ordinary engineering communication is missing from the body."
            Assert-TestNotContains $reviewSection $ordinaryPhrase "An ordinary engineering communication entered human confirmation."
        }
    }

    Invoke-TestCase "review_only 不可重放且 missing_input 给出补充清单" {
        Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" "All tests passed") "English completion claim must be review_only."
        Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" "功能开发完毕") "Chinese completion claim must be review_only."
        Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" "Maybe adjust the parser") "English ambiguity must be review_only."
        Assert-TestEqual "communication" (Get-FeishuCommunicationDisposition "engineering" "Discuss parser boundary handling") "Neutral engineering discussion should remain communication."
        $filters = [pscustomobject]@{ includeKeywords = @("沟通"); excludeKeywords = @() }
        $review = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "沟通待确认" -Confidence "medium" -Include $true -NeedsHumanReview $false -Relevance "high" -ArtifactType "communication" -EventKey "fixture-review" -ReportDisposition "review_only"
        $communication = New-InternEvent -Date $fixtureDate -Source "feishu" -Category "communication" -Actor "human" -Title "普通摘要" -Confidence "medium" -Include $false -NeedsHumanReview $false -Relevance "medium" -ArtifactType "communication" -EventKey "fixture-body" -ReportDisposition "communication"
        $filtered = @(Set-EventFilterState @($review, $communication) $filters)
        Assert-TestFalse $filtered[0].include "review_only was re-enabled by filters."
        Assert-TestTrue $filtered[0].needsHumanReview "review_only lost its review flag."
        Assert-TestTrue $filtered[1].include "communication disposition should enter the dedicated body even without keywords."

        $caseRoot = Join-Path $testRoot ("missing-checklist-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"; outputDirectory = $outputDirectory; gitRepositories = @()
            codex = [ordered]@{ sessionsDirectory = (Join-Path $caseRoot "missing-sessions"); parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        })
        $draftPath = [string](& $generatorPath -ConfigPath $configPath -Date $fixtureDate)
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        Assert-TestContains $content "今天是否有需要通过录入助手补充的飞书研发沟通" "missing_input checklist item is missing."
    }

    Invoke-TestCase "中文紧邻与标点包裹敏感标记全链路隐藏" {
        $caseRoot = Join-Path $testRoot ("ascii-boundary-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $manualDirectory = Join-Path $caseRoot "manual"
        $outputDirectory = Join-Path $caseRoot "output"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        New-Item -ItemType Directory -Path $recordsDirectory, $manualDirectory, $sessionsDirectory -Force | Out-Null

        $sensitiveCases = @(
            [pscustomobject]@{ category = "local_path"; marker = '修改C:\Fixture\secret.txt后验证' },
            [pscustomobject]@{ category = "local_path"; marker = '讨论_C:\Private\Alice.md后续' },
            [pscustomobject]@{ category = "local_path"; marker = '-./secret' },
            [pscustomobject]@{ category = "local_path"; marker = "调整src/main.cs中的接口" },
            [pscustomobject]@{ category = "local_path"; marker = "文件:src/main.cs" },
            [pscustomobject]@{ category = "local_path"; marker = [string]::Concat("讨论 ", [char]0x60, "src/main.cs", [char]0x60, " 边界") },
            [pscustomobject]@{ category = "local_path"; marker = "查看（src/main.cs）" },
            [pscustomobject]@{ category = "local_path"; marker = '【src\main.cs】' },
            [pscustomobject]@{ category = "url"; marker = "访问https://example.invalid/api后讨论" },
            [pscustomobject]@{ category = "url"; marker = "讨论-https://private.example/path后续" },
            [pscustomobject]@{ category = "email"; marker = "联系alice@example.invalid确认" },
            [pscustomobject]@{ category = "email"; marker = "联系alice@example.invalid.后续" },
            [pscustomobject]@{ category = "mention"; marker = "与@fixture讨论接口" },
            [pscustomobject]@{ category = "mention"; marker = "联系_@fixture后续" },
            [pscustomobject]@{ category = "message_id"; marker = "提到om_12345678需要确认" },
            [pscustomobject]@{ category = "message_id"; marker = "说明_message_id=abcdefghi后续" },
            [pscustomobject]@{ category = "credential"; marker = "更新token=AUDITVALUE1234后重试" },
            [pscustomobject]@{ category = "credential"; marker = "说明-token=fixture-secret后续" },
            [pscustomobject]@{ category = "credential"; marker = "使用Bearer ABCDEFGH调试" },
            [pscustomobject]@{ category = "credential"; marker = '"token": "AUDITVALUE1234"' },
            [pscustomobject]@{ category = "credential"; marker = "'token'='AUDITVALUE1234'" },
            [pscustomobject]@{ category = "credential"; marker = '"tenant_access_token":"AUDITVALUE1234"' },
            [pscustomobject]@{ category = "credential"; marker = "Authorization: Bearer abc" },
            [pscustomobject]@{ category = "credential"; marker = "Authorization: Bearer ABCDEFGH" },
            [pscustomobject]@{ category = "credential"; marker = "eyJhbGciOiJub25lIn0.eyJzdWIiOiJmaXh0dXJlIn0.Zml4dHVyZS1zaWduYXR1cmU" },
            [pscustomobject]@{ category = "credential"; marker = "jwt=fixture-secret" }
        )
        foreach ($case in $sensitiveCases) {
            Assert-TestEqual $case.category (Get-FeishuSensitiveCategory $case.marker) "A Chinese-adjacent or punctuation-wrapped sensitive marker mapped to the wrong category."
            Assert-TestEqual "sensitive" (Test-FeishuSafeSummary $case.marker).status "A required sensitive marker was accepted by summary validation."
        }
        foreach ($allowed in @(
            "Git/Codex 协作方式",
            "HTTP/2 行为",
            "通过/失败统计",
            "C++/CLI 互操作",
            "讨论 JWT 解析策略",
            "分析 Bearer 认证头处理",
            "讨论 token 字段命名"
        )) {
            Assert-TestEqual "" (Get-FeishuSensitiveCategory $allowed) "An allowed technical expression was marked sensitive."
            Assert-TestEqual "valid" (Test-FeishuSafeSummary $allowed).status "An allowed technical expression was rejected."
        }

        $manualMarkers = @($sensitiveCases | Where-Object { $_.category -eq "local_path" } | ForEach-Object { $_.marker })
        Write-TestUtf8File (Join-Path $manualDirectory "$fixtureDate.md") ($manualMarkers -join [System.Environment]::NewLine)
        $tamperedRecords = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $sensitiveCases.Count; $index++) {
            [void]$tamperedRecords.Add((New-TestCommunicationRecord -RecordId ("fc-80{0}" -f $index.ToString("x30")) -SafeSummary $sensitiveCases[$index].marker))
        }
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @($tamperedRecords.ToArray())

        $config = [ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitRepositories = @()
            filters = [ordered]@{
                includeKeywords = @("接口", "测试", "沟通")
                projectKeywords = @("intern-skill")
                excludeKeywords = @("无关项目")
            }
            deduplication = [ordered]@{ enabled = $true }
            summary = [ordered]@{ enabled = $true; maxItems = 5 }
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{
                enabled = $true
                mode = "manual"
                manualNotesPath = ""
                manualNotesDirectory = $manualDirectory
            }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        }
        $configObject = $config | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $collectorStatus = New-SourceStatus
        $events = @(Get-FeishuCommunicationEvents $configObject $fixtureDate $repositoryRoot $collectorStatus)
        Assert-TestEqual $sensitiveCases.Count $collectorStatus.feishuCommunicationRecordsRead "The tampered sensitive matrix read count is incorrect."
        Assert-TestEqual $sensitiveCases.Count $collectorStatus.feishuCommunicationRecordsHidden "Every tampered sensitive record must be hidden."
        Assert-TestEqual 0 $collectorStatus.feishuCommunicationRecordsAccepted "A tampered sensitive record was accepted."
        Assert-TestEqual 0 $events.Count "A tampered sensitive record created an event."
        $sourceStatusObjectText = $collectorStatus | Out-String

        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath $config
        $generatorResult = Invoke-TestWindowsPowerShellFile -ScriptPath $generatorPath -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $generatorResult.exitCode "Real generator CLI failed for the tampered sensitive matrix."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($generatorResult.standardError)) "Real generator CLI emitted an error for hidden sensitive records."
        $draftOutputLines = @($generatorResult.standardOutput -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        Assert-TestEqual 1 $draftOutputLines.Count "Real generator CLI did not emit exactly one draft path."
        $draftPath = $draftOutputLines[0].Trim()
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        $sourceStatusSection = Get-TestMarkdownSection $content "数据源状态"
        Assert-TestContains $sourceStatusSection "$($sensitiveCases.Count) hidden" "Rendered SourceStatus lost the hidden count."
        foreach ($case in $sensitiveCases) {
            Assert-TestNotContains $content $case.marker "A sensitive marker entered final Markdown."
            Assert-TestNotContains $sourceStatusSection $case.marker "A sensitive marker entered rendered SourceStatus."
            Assert-TestNotContains $sourceStatusObjectText $case.marker "A sensitive marker entered the SourceStatus object."
            Assert-TestNotContains ($generatorResult.standardOutput + $generatorResult.standardError) $case.marker "A sensitive marker entered real generator CLI output."
        }
        foreach ($manualMarker in $manualMarkers) {
            Assert-TestNotContains $content $manualMarker "A legacy Manual Notes path boundary leaked into Markdown."
        }
    }

    Invoke-TestCase "上标 DOS 设备名在 generator 与 collector 中零文件系统探测" {
        $generatorSource = Get-TestGeneratorSourceText $generatorPath
        Assert-TestContains $generatorSource '$configRead = Read-FeishuLocalConfig $ConfigPath' "Generator no longer uses the shared ConfigPath gate."

        $reservedNames = @('COM¹', 'COM²', 'COM³', 'LPT¹', 'LPT²', 'LPT³')
        $pathCases = New-Object System.Collections.Generic.List[object]
        foreach ($reservedName in $reservedNames) {
            [void]$pathCases.Add([pscustomobject]@{
                configPath = "C:\$reservedName\config.json"
                recordsDirectory = "C:\$reservedName\records"
            })
            [void]$pathCases.Add([pscustomobject]@{
                configPath = "C:\fixture\$($reservedName.ToLowerInvariant()).txt\nested\config.json"
                recordsDirectory = "C:\fixture\nested\$($reservedName.ToLowerInvariant()).log\records"
            })
        }

        foreach ($pathCase in $pathCases) {
            Assert-TestFalse (Test-FeishuLocalDriveAbsolutePathShape $pathCase.configPath) "A superscript DOS device ConfigPath passed the pure string gate."
            Assert-TestFalse (Test-FeishuLocalDriveAbsolutePathShape $pathCase.recordsDirectory) "A superscript DOS device recordsDirectory passed the pure string gate."

            $configProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0 }
            $configRead = & {
                function Get-FeishuLocalDriveType { param([string]$DriveRoot); $configProbe.drive++; throw "DriveType must not be queried." }
                function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $configProbe.test++; throw "Test-Path must not be called." }
                function Get-Item { param($LiteralPath, $Force, $ErrorAction); $configProbe.item++; throw "Get-Item must not be called." }
                function Resolve-Path { param($LiteralPath, $ErrorAction); $configProbe.resolve++; throw "Resolve-Path must not be called." }
                function Open-FeishuLocalConfigReadStream { param([string]$ConfigPath); $configProbe.open++; throw "Config open must not be called." }
                function Read-FeishuStrictJsonFromStream { param([System.IO.Stream]$Stream); $configProbe.read++; throw "Config read must not be called." }
                Read-FeishuLocalConfig $pathCase.configPath
            }
            Assert-TestFalse $configRead.valid "A superscript DOS device ConfigPath was accepted by the generator's shared reader."
            Assert-TestEqual 0 ($configProbe.drive + $configProbe.test + $configProbe.item + $configProbe.resolve + $configProbe.open + $configProbe.read) "A superscript DOS device ConfigPath reached generator filesystem probing."

            $config = [pscustomobject]@{
                timezone = 'Asia/Shanghai'
                gitRepositories = @()
                feishuCommunication = [pscustomobject]@{
                    enabled = $true
                    recordsDirectory = $pathCase.recordsDirectory
                }
            }
            $collectorProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0; parse = 0 }
            $collectorOutcome = & {
                function Get-FeishuLocalDriveType { param([string]$DriveRoot); $collectorProbe.drive++; throw "DriveType must not be queried." }
                function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $collectorProbe.test++; throw "Test-Path must not be called." }
                function Get-Item { param($LiteralPath, $Force, $ErrorAction); $collectorProbe.item++; throw "Get-Item must not be called." }
                function Resolve-Path { param($LiteralPath, $ErrorAction); $collectorProbe.resolve++; throw "Resolve-Path must not be called." }
                function Open-FeishuCommunicationReadStream { param([string]$RecordPath); $collectorProbe.open++; throw "Record open must not be called." }
                function Read-FeishuCommunicationBytesFromStream { param([System.IO.Stream]$Stream); $collectorProbe.read++; throw "Record read must not be called." }
                function ConvertFrom-FeishuUtf8Bytes { param([byte[]]$Bytes); $collectorProbe.parse++; throw "Record parse must not be called." }
                $settings = Get-FeishuCommunicationSettings $config $repositoryRoot
                $status = New-SourceStatus
                $events = @(Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $status)
                return [pscustomobject]@{ settings = $settings; status = $status; events = $events }
            }
            Assert-TestEqual 'misconfigured' $collectorOutcome.settings.status "Settings accepted a superscript DOS device recordsDirectory."
            Assert-TestEqual 'misconfigured' $collectorOutcome.status.feishuCommunicationStatus "Collector did not fail closed for a superscript DOS device recordsDirectory."
            Assert-TestEqual 0 $collectorOutcome.status.feishuCommunicationRecordsRead "Collector read a superscript DOS device recordsDirectory."
            Assert-TestEqual 0 @($collectorOutcome.events).Count "Collector created an event from a superscript DOS device recordsDirectory."
            Assert-TestEqual 0 ($collectorProbe.drive + $collectorProbe.test + $collectorProbe.item + $collectorProbe.resolve + $collectorProbe.open + $collectorProbe.read + $collectorProbe.parse) "A superscript DOS device recordsDirectory reached collector filesystem probing."
        }
    }

    Invoke-TestCase "recordsDirectory UNC 纯字符串拒绝且零文件系统探测" {
        $shapeCases = @(
            [pscustomobject]@{ path = 'C:\Fixture\records'; expected = $true },
            [pscustomobject]@{ path = '\\fixture.invalid\share'; expected = $false },
            [pscustomobject]@{ path = '//fixture.invalid/share'; expected = $false },
            [pscustomobject]@{ path = '//fixture.invalid/share/records'; expected = $false },
            [pscustomobject]@{ path = '//?/C:/fixture'; expected = $false },
            [pscustomobject]@{ path = '//./C:/fixture'; expected = $false },
            [pscustomobject]@{ path = '\\?\C:\Fixture\records'; expected = $false },
            [pscustomobject]@{ path = '\\.\C:\Fixture\records'; expected = $false },
            [pscustomobject]@{ path = 'C:\CON'; expected = $false },
            [pscustomobject]@{ path = 'C:\NUL.txt'; expected = $false },
            [pscustomobject]@{ path = 'C:\fixture-reserved\AUX'; expected = $false },
            [pscustomobject]@{ path = 'C:\fixture-reserved\COM1'; expected = $false },
            [pscustomobject]@{ path = 'C:\fixture-reserved\LPT9.log'; expected = $false },
            [pscustomobject]@{ path = '.\relative-records'; expected = $false },
            [pscustomobject]@{ path = '\root-relative-records'; expected = $false },
            [pscustomobject]@{ path = '%FIXTURE_UNEXPANDED%\records'; expected = $false }
        )
        foreach ($shapeCase in $shapeCases) {
            Assert-TestEqual $shapeCase.expected (Test-FeishuLocalDriveAbsolutePathShape $shapeCase.path) "The pure local-drive path shape decision is incorrect."
        }

        $caseRoot = Join-Path $testRoot ("unc-rejection-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $caseRoot -Force | Out-Null
        foreach ($uncValue in @(
            '\\fixture.invalid\share',
            '//fixture.invalid/share',
            '//fixture.invalid/share/records',
            '//?/C:/fixture',
            '//./C:/fixture'
        )) {
            $config = [pscustomobject]@{
                timezone = "Asia/Shanghai"
                feishuCommunication = [pscustomobject]@{
                    enabled = $true
                    recordsDirectory = $uncValue
                }
            }
            $probe = [pscustomobject]@{ drive = 0; calls = 0; open = 0; read = 0; parse = 0 }
            $result = & {
                function Get-FeishuLocalDriveType {
                    param([string]$DriveRoot)
                    $probe.drive++
                    throw "Drive metadata was requested for an invalid UNC shape."
                }
                function Test-Path {
                    param($LiteralPath, $PathType, $ErrorAction)
                    $probe.calls++
                    throw "A filesystem probe was attempted."
                }
                function Get-Item {
                    param($LiteralPath, $Force, $ErrorAction)
                    $probe.calls++
                    throw "A filesystem probe was attempted."
                }
                function Resolve-Path {
                    param($LiteralPath, $ErrorAction)
                    $probe.calls++
                    throw "A filesystem probe was attempted."
                }
                function Open-FeishuCommunicationReadStream {
                    param([string]$RecordPath)
                    $probe.open++
                    throw "A fictional UNC path reached File.Open."
                }
                function Read-FeishuCommunicationBytesFromStream {
                    param([System.IO.Stream]$Stream)
                    $probe.read++
                    throw "A fictional UNC path reached content reading."
                }
                function ConvertFrom-FeishuUtf8Bytes {
                    param([byte[]]$Bytes)
                    $probe.parse++
                    throw "A fictional UNC path reached parsing."
                }
                $settings = Get-FeishuCommunicationSettings $config $repositoryRoot
                $status = New-SourceStatus
                $events = @(Get-FeishuCommunicationEvents $config $fixtureDate $repositoryRoot $status)
                return [pscustomobject]@{
                    settings = $settings
                    status = $status
                    events = $events
                }
            }
            Assert-TestEqual 0 $probe.drive "UNC rejection reached drive metadata."
            Assert-TestEqual 0 $probe.calls "UNC rejection reached a filesystem command."
            Assert-TestEqual 0 $probe.open "UNC rejection reached File.Open."
            Assert-TestEqual 0 $probe.read "UNC rejection reached content reading."
            Assert-TestEqual 0 $probe.parse "UNC rejection reached parsing."
            Assert-TestEqual "misconfigured" $result.settings.status "enabled=true plus UNC must be misconfigured."
            Assert-TestEqual "misconfigured" $result.status.feishuCommunicationStatus "Collector did not preserve UNC misconfiguration."
            Assert-TestEqual 0 @($result.events).Count "UNC misconfiguration created events."
            Assert-TestEqual 0 $result.status.feishuCommunicationRecordsRead "UNC misconfiguration read records."
        }

        $mappedConfig = [pscustomobject]@{
            timezone = "Asia/Shanghai"
            feishuCommunication = [pscustomobject]@{
                enabled = $true
                recordsDirectory = 'Z:\fixture-mapped\records'
            }
        }
        $mappedProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0 }
        $mappedResult = & {
            function Get-FeishuLocalDriveType {
                param([string]$DriveRoot)
                $mappedProbe.drive++
                return [System.IO.DriveType]::Network
            }
            function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $mappedProbe.test++; throw "Mapped recordsDirectory reached Test-Path." }
            function Get-Item { param($LiteralPath, $Force, $ErrorAction); $mappedProbe.item++; throw "Mapped recordsDirectory reached Get-Item." }
            function Resolve-Path { param($LiteralPath, $ErrorAction); $mappedProbe.resolve++; throw "Mapped recordsDirectory reached Resolve-Path." }
            function Open-FeishuCommunicationReadStream { param([string]$RecordPath); $mappedProbe.open++; throw "Mapped recordsDirectory reached File.Open." }
            function Read-FeishuCommunicationBytesFromStream { param([System.IO.Stream]$Stream); $mappedProbe.read++; throw "Mapped recordsDirectory reached content reading." }
            $settings = Get-FeishuCommunicationSettings $mappedConfig $repositoryRoot
            $status = New-SourceStatus
            $events = @(Get-FeishuCommunicationEvents $mappedConfig $fixtureDate $repositoryRoot $status)
            return [pscustomobject]@{ settings = $settings; status = $status; events = $events }
        }
        Assert-TestEqual 2 $mappedProbe.drive "Mapped recordsDirectory classification did not run once per settings entry point."
        Assert-TestEqual 0 $mappedProbe.test "Mapped recordsDirectory reached Test-Path."
        Assert-TestEqual 0 $mappedProbe.item "Mapped recordsDirectory reached Get-Item."
        Assert-TestEqual 0 $mappedProbe.resolve "Mapped recordsDirectory reached Resolve-Path."
        Assert-TestEqual 0 $mappedProbe.open "Mapped recordsDirectory reached File.Open."
        Assert-TestEqual 0 $mappedProbe.read "Mapped recordsDirectory reached content reading."
        Assert-TestEqual "misconfigured" $mappedResult.settings.status "A mapped recordsDirectory was not rejected by settings."
        Assert-TestEqual "misconfigured" $mappedResult.status.feishuCommunicationStatus "Collector did not preserve mapped-drive misconfiguration."
        Assert-TestEqual 0 @($mappedResult.events).Count "Mapped-drive misconfiguration created events."
        Assert-TestEqual 0 $mappedResult.status.feishuCommunicationRecordsRead "Mapped-drive misconfiguration read records."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $caseRoot -Force).Count "UNC misconfiguration created a local file or directory."
    }

    Invoke-TestCase "完整 completion/ambiguity 词表与真实 CLI 分流" {
        $completionPhrases = @(
            "测试完成",
            "功能完成",
            "功能实现完成",
            "接口完成",
            "接口调整完毕",
            "接口修改完成",
            "接口改好了",
            "构建完成",
            "部署完毕",
            "已成功部署",
            "开发完成",
            "实现完成",
            "Feature complete",
            "Implementation is complete",
            "Tests complete"
        )
        $ambiguityPhrases = @(
            "可能调整接口边界",
            "需要确认接口边界",
            "需确认接口边界",
            "未确认接口行为",
            "还没确认接口",
            "结果不明",
            "无法确认结论",
            "建议进一步确认",
            "需要测试验证",
            "测试是否通过"
        )
        $ordinaryPhrases = @(
            "讨论测试完成率统计口径",
            "评审接口完成条件",
            "分析部署完成时长",
            "讨论功能完成状态字段",
            "讨论故障复现可能性",
            "分析调整可能性指标",
            "讨论确认机制",
            "定义测试通过条件"
        )

        foreach ($phrase in $completionPhrases) {
            Assert-TestTrue (Test-FeishuCompletionClaim $phrase) "A required completion phrase was not detected."
            Assert-TestFalse (Test-FeishuAmbiguousClaim $phrase) "A completion phrase was also marked ambiguous."
            Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" $phrase) "A required completion phrase was not review_only."
        }
        foreach ($phrase in $ambiguityPhrases) {
            Assert-TestFalse (Test-FeishuCompletionClaim $phrase) "An ambiguity phrase was marked complete."
            Assert-TestTrue (Test-FeishuAmbiguousClaim $phrase) "A required ambiguity phrase was not detected."
            Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" $phrase) "A required ambiguity phrase was not review_only."
        }
        foreach ($phrase in $ordinaryPhrases) {
            Assert-TestFalse (Test-FeishuCompletionClaim $phrase) "An ordinary metric or definition phrase was marked complete."
            Assert-TestFalse (Test-FeishuAmbiguousClaim $phrase) "An ordinary metric or definition phrase was marked ambiguous."
            Assert-TestEqual "communication" (Get-FeishuCommunicationDisposition "engineering" $phrase) "An ordinary engineering phrase left the communication disposition."
        }

        $realCliCases = @(
            [pscustomobject]@{ name = "completion"; summary = "功能完成" },
            [pscustomobject]@{ name = "ambiguity"; summary = "结果不明" }
        )
        foreach ($realCliCase in $realCliCases) {
            $caseRoot = Join-Path $testRoot ("claim-cli-" + $realCliCase.name + "-" + [guid]::NewGuid().ToString("N"))
            $recordsDirectory = Join-Path $caseRoot "records"
            $outputDirectory = Join-Path $caseRoot "output"
            $sessionsDirectory = Join-Path $caseRoot "sessions"
            New-Item -ItemType Directory -Path $recordsDirectory, $sessionsDirectory -Force | Out-Null
            $configPath = Join-Path $caseRoot "config.json"
            Write-TestJsonFile $configPath ([ordered]@{
                timezone = "Asia/Shanghai"
                outputDirectory = $outputDirectory
                gitRepositories = @()
                filters = [ordered]@{
                    includeKeywords = @("接口", "测试", "沟通")
                    projectKeywords = @("intern-skill")
                    excludeKeywords = @("无关项目")
                }
                deduplication = [ordered]@{ enabled = $true }
                summary = [ordered]@{ enabled = $true; maxItems = 5 }
                codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
                github = [ordered]@{ enabled = $false }
            })

            $inputLines = @("peer", "collaboration", $realCliCase.summary, "pending", "engineering", "y")
            $standardInput = ($inputLines -join [System.Environment]::NewLine) + [System.Environment]::NewLine
            $helperResult = Invoke-TestWindowsPowerShellFile -ScriptPath $helperPath -Arguments @("-ConfigPath", $configPath) -StandardInput $standardInput
            Assert-TestEqual 0 $helperResult.exitCode "Real helper CLI did not write a review-only phrase."
            Assert-TestNotContains ($helperResult.standardOutput + $helperResult.standardError) $realCliCase.summary "Real helper CLI echoed a review-only summary."
            $recordFiles = @(Get-ChildItem -LiteralPath $recordsDirectory -File -Filter "feishu-communication-*.private.jsonl")
            Assert-TestEqual 1 $recordFiles.Count "Real helper CLI did not create exactly one JSONL file."
            $recordLines = @(Get-Content -LiteralPath $recordFiles[0].FullName -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            Assert-TestEqual 1 $recordLines.Count "Real helper CLI did not create exactly one JSONL record."
            $record = $recordLines[0] | ConvertFrom-Json
            Assert-TestEqual $realCliCase.summary $record.safeSummary "Real helper CLI JSONL lost the review-only summary."

            $dateMatch = [regex]::Match($recordFiles[0].Name, '^feishu-communication-(\d{4}-\d{2}-\d{2})\.private\.jsonl$')
            Assert-TestTrue $dateMatch.Success "Real helper CLI selected an unexpected record filename."
            $recordDate = $dateMatch.Groups[1].Value
            $generatorResult = Invoke-TestWindowsPowerShellFile -ScriptPath $generatorPath -Arguments @("-ConfigPath", $configPath, "-Date", $recordDate)
            Assert-TestEqual 0 $generatorResult.exitCode "Real generator CLI failed after helper JSONL creation."
            Assert-TestTrue ([string]::IsNullOrWhiteSpace($generatorResult.standardError)) "Real generator CLI wrote an error for a review-only phrase."
            Assert-TestNotContains ($generatorResult.standardOutput + $generatorResult.standardError) $realCliCase.summary "Real generator CLI output echoed a review-only summary."
            $draftPath = $generatorResult.standardOutput.Trim()
            Assert-TestTrue (Test-Path -LiteralPath $draftPath -PathType Leaf) "Real generator CLI did not create the review-only draft."
            $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
            Assert-TestReviewOnlyMarkdown $content $realCliCase.summary
        }
    }

    Invoke-TestCase "outcome 四映射函数与最终 Markdown 不串线" {
        $outcomeCases = @(
            [pscustomobject]@{ outcome = "discussed"; expected = "沟通内容已讨论"; summary = "讨论结果映射甲" },
            [pscustomobject]@{ outcome = "confirmed"; expected = "沟通结论已确认"; summary = "讨论结果映射乙" },
            [pscustomobject]@{ outcome = "pending"; expected = "沟通事项待跟进"; summary = "讨论结果映射丙" },
            [pscustomobject]@{ outcome = "blocked"; expected = "沟通事项存在阻塞"; summary = "讨论结果映射丁" }
        )
        foreach ($outcomeCase in $outcomeCases) {
            Assert-TestEqual $outcomeCase.expected (Get-FeishuCommunicationOutcomeText $outcomeCase.outcome) "The outcome mapping function is incorrect."
        }

        $caseRoot = Join-Path $testRoot ("outcome-matrix-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        New-Item -ItemType Directory -Path $recordsDirectory, $sessionsDirectory -Force | Out-Null
        $records = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt $outcomeCases.Count; $index++) {
            [void]$records.Add((New-TestCommunicationRecord -RecordId ("fc-81{0}" -f $index.ToString("x30")) -SafeSummary $outcomeCases[$index].summary -Outcome $outcomeCases[$index].outcome))
        }
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @($records.ToArray())
        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitRepositories = @()
            summary = [ordered]@{ enabled = $true; maxItems = 10 }
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        })
        $generatorResult = Invoke-TestWindowsPowerShellFile -ScriptPath $generatorPath -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $generatorResult.exitCode "Real generator CLI failed for the outcome matrix."
        Assert-TestTrue ([string]::IsNullOrWhiteSpace($generatorResult.standardError)) "Real generator CLI wrote an error for the outcome matrix."
        $draftPath = $generatorResult.standardOutput.Trim()
        $content = Get-Content -LiteralPath $draftPath -Raw -Encoding UTF8
        Assert-TestOutcomeMarkdown $content $outcomeCases
    }

    Invoke-TestCase "Markdown 独立严格 UTF-8 oracle" {
        $caseRoot = Join-Path $testRoot ("markdown-utf8-" + [guid]::NewGuid().ToString("N"))
        $recordsDirectory = Join-Path $caseRoot "records"
        $outputDirectory = Join-Path $caseRoot "output"
        $sessionsDirectory = Join-Path $caseRoot "sessions"
        New-Item -ItemType Directory -Path $recordsDirectory, $sessionsDirectory -Force | Out-Null
        $chineseFixture = "讨论编码契约中文夹具"
        Write-TestJsonLines (Get-FeishuRecordPath $recordsDirectory $fixtureDate) @(
            (New-TestCommunicationRecord -RecordId "fc-82000000000000000000000000000001" -SafeSummary $chineseFixture)
        )
        $configPath = Join-Path $caseRoot "config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = $outputDirectory
            gitRepositories = @()
            summary = [ordered]@{ enabled = $true; maxItems = 5 }
            codex = [ordered]@{ sessionsDirectory = $sessionsDirectory; parseSessionContent = $true }
            feishu = [ordered]@{ enabled = $false }
            feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $recordsDirectory }
            github = [ordered]@{ enabled = $false }
        })
        $generatorResult = Invoke-TestWindowsPowerShellFile -ScriptPath $generatorPath -Arguments @("-ConfigPath", $configPath, "-Date", $fixtureDate)
        Assert-TestEqual 0 $generatorResult.exitCode "Real generator CLI failed for the encoding oracle."
        $draftPath = $generatorResult.standardOutput.Trim()
        [void](Read-TestStrictUtf8Markdown $draftPath $chineseFixture)

        $oracleText = "# 今日摘要" + [System.Environment]::NewLine + "- " + $chineseFixture
        $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
        $utf8Payload = $strictUtf8.GetBytes($oracleText)
        $utf8NoBomPath = Join-Path $caseRoot "oracle-utf8-no-bom.md"
        $utf8BomPath = Join-Path $caseRoot "oracle-utf8-one-bom.md"
        [System.IO.File]::WriteAllBytes($utf8NoBomPath, $utf8Payload)
        [System.IO.File]::WriteAllBytes($utf8BomPath, [byte[]](@(0xEF, 0xBB, 0xBF) + @($utf8Payload)))
        [void](Read-TestStrictUtf8Markdown $utf8NoBomPath $chineseFixture)
        [void](Read-TestStrictUtf8Markdown $utf8BomPath $chineseFixture)

        $utf16Le = [System.Text.Encoding]::Unicode
        $utf16Be = [System.Text.Encoding]::BigEndianUnicode
        $utf32Le = New-Object System.Text.UTF32Encoding($false, $true, $true)
        $utf32Be = New-Object System.Text.UTF32Encoding($true, $true, $true)
        $invalidFixtures = @(
            [pscustomobject]@{ name = "utf16-le-bom"; bytes = [byte[]](@($utf16Le.GetPreamble()) + @($utf16Le.GetBytes($oracleText))) },
            [pscustomobject]@{ name = "utf16-be-bom"; bytes = [byte[]](@($utf16Be.GetPreamble()) + @($utf16Be.GetBytes($oracleText))) },
            [pscustomobject]@{ name = "utf16-le-no-bom"; bytes = [byte[]]$utf16Le.GetBytes($oracleText) },
            [pscustomobject]@{ name = "utf32-le-bom"; bytes = [byte[]](@($utf32Le.GetPreamble()) + @($utf32Le.GetBytes($oracleText))) },
            [pscustomobject]@{ name = "utf32-be-bom"; bytes = [byte[]](@($utf32Be.GetPreamble()) + @($utf32Be.GetBytes($oracleText))) },
            [pscustomobject]@{ name = "double-utf8-bom"; bytes = [byte[]](@(0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF) + @($utf8Payload)) }
        )
        foreach ($invalidFixture in $invalidFixtures) {
            $invalidPath = Join-Path $caseRoot ("oracle-" + $invalidFixture.name + ".md")
            [System.IO.File]::WriteAllBytes($invalidPath, $invalidFixture.bytes)
            $rejected = $false
            try {
                [void](Read-TestStrictUtf8Markdown $invalidPath $chineseFixture)
            } catch {
                $rejected = $true
            }
            Assert-TestTrue $rejected "The independent oracle accepted $($invalidFixture.name)."
        }
    }

    Invoke-TestCase "七类 shadow mutation 均被门禁捕获并清理" {
        $mutationRoot = Join-Path $testRoot ("shadow-mutations-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $mutationRoot -Force | Out-Null
        try {
            $encodingShadow = New-TestGeneratorShadow $mutationRoot "encoding-shadow" $repositoryRoot
            Set-TestShadowMutation $encodingShadow.generator '$bytes = ConvertTo-InternV012ArtifactBytes -Text $Text -IncludeBom $IncludeBom' '$bytes = [Text.Encoding]::Unicode.GetBytes($Text)'
            $encodingFixtureRoot = Join-Path $mutationRoot "encoding-fixture"
            $encodingRecords = Join-Path $encodingFixtureRoot "records"
            $encodingOutput = Join-Path $encodingFixtureRoot "output"
            New-Item -ItemType Directory -Path $encodingRecords -Force | Out-Null
            $encodingSummary = "讨论影子编码中文夹具"
            Write-TestJsonLines (Get-FeishuRecordPath $encodingRecords $fixtureDate) @(
                (New-TestCommunicationRecord -RecordId "fc-83000000000000000000000000000001" -SafeSummary $encodingSummary)
            )
            $encodingConfigPath = Join-Path $encodingFixtureRoot "config.json"
            Write-TestJsonFile $encodingConfigPath ([ordered]@{
                timezone = "Asia/Shanghai"; outputDirectory = $encodingOutput; gitRepositories = @()
                summary = [ordered]@{ enabled = $true; maxItems = 5 }
                codex = [ordered]@{ sessionsDirectory = (Join-Path $encodingFixtureRoot "sessions"); parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $encodingRecords }
                github = [ordered]@{ enabled = $false }
            })
            $encodingResult = Invoke-TestWindowsPowerShellFile -ScriptPath $encodingShadow.generator -Arguments @("-ConfigPath", $encodingConfigPath, "-Date", $fixtureDate)
            Assert-TestEqual 1 $encodingResult.exitCode "The durable writer accepted UTF-16 artifact bytes."
            Assert-TestEqual 0 @(
                Get-ChildItem -LiteralPath $encodingOutput -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -like "intern-log-*" }
            ).Count "The UTF-16 mutation left a published artifact."

            $outcomeShadow = New-TestGeneratorShadow $mutationRoot "outcome-shadow" $repositoryRoot
            Set-TestShadowMutation $outcomeShadow.generator '"pending" { return "沟通事项待跟进" }' '"pending" { return "沟通事项存在阻塞" }'
            $outcomeFixtureRoot = Join-Path $mutationRoot "outcome-fixture"
            $outcomeRecords = Join-Path $outcomeFixtureRoot "records"
            $outcomeOutput = Join-Path $outcomeFixtureRoot "output"
            New-Item -ItemType Directory -Path $outcomeRecords -Force | Out-Null
            $pendingCase = [pscustomobject]@{ outcome = "pending"; expected = "沟通事项待跟进"; summary = "讨论影子待办映射" }
            Write-TestJsonLines (Get-FeishuRecordPath $outcomeRecords $fixtureDate) @(
                (New-TestCommunicationRecord -RecordId "fc-83000000000000000000000000000002" -SafeSummary $pendingCase.summary -Outcome "pending")
            )
            $outcomeConfigPath = Join-Path $outcomeFixtureRoot "config.json"
            Write-TestJsonFile $outcomeConfigPath ([ordered]@{
                timezone = "Asia/Shanghai"; outputDirectory = $outcomeOutput; gitRepositories = @()
                summary = [ordered]@{ enabled = $true; maxItems = 5 }
                codex = [ordered]@{ sessionsDirectory = (Join-Path $outcomeFixtureRoot "sessions"); parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $outcomeRecords }
                github = [ordered]@{ enabled = $false }
            })
            $outcomeResult = Invoke-TestWindowsPowerShellFile -ScriptPath $outcomeShadow.generator -Arguments @("-ConfigPath", $outcomeConfigPath, "-Date", $fixtureDate)
            Assert-TestEqual 0 $outcomeResult.exitCode "The pending-to-blocked shadow generator did not run."
            $outcomeMutationCaught = $false
            try {
                $outcomeContent = Get-Content -LiteralPath $outcomeResult.standardOutput.Trim() -Raw -Encoding UTF8
                Assert-TestOutcomeMarkdown $outcomeContent @($pendingCase)
            } catch {
                $outcomeMutationCaught = $true
            }
            Assert-TestTrue $outcomeMutationCaught "The outcome gate did not catch pending mapped to blocked."

            $completionShadow = New-TestGeneratorShadow $mutationRoot "completion-shadow" $repositoryRoot
            Set-TestShadowMutation $completionShadow.common '(?:测试|功能|功能实现|接口|接口调整|接口已调整|接口修改|构建|部署|开发|实现)完成' '(?:功能|功能实现|接口|接口调整|接口已调整|接口修改|构建|部署|开发|实现)完成'
            $completionFixtureRoot = Join-Path $mutationRoot "completion-fixture"
            $completionRecords = Join-Path $completionFixtureRoot "records"
            $completionOutput = Join-Path $completionFixtureRoot "output"
            New-Item -ItemType Directory -Path $completionRecords -Force | Out-Null
            $completionSummary = "测试完成"
            Write-TestJsonLines (Get-FeishuRecordPath $completionRecords $fixtureDate) @(
                (New-TestCommunicationRecord -RecordId "fc-83000000000000000000000000000003" -SafeSummary $completionSummary)
            )
            $completionConfigPath = Join-Path $completionFixtureRoot "config.json"
            Write-TestJsonFile $completionConfigPath ([ordered]@{
                timezone = "Asia/Shanghai"; outputDirectory = $completionOutput; gitRepositories = @()
                summary = [ordered]@{ enabled = $true; maxItems = 5 }
                codex = [ordered]@{ sessionsDirectory = (Join-Path $completionFixtureRoot "sessions"); parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $completionRecords }
                github = [ordered]@{ enabled = $false }
            })
            $completionResult = Invoke-TestWindowsPowerShellFile -ScriptPath $completionShadow.generator -Arguments @("-ConfigPath", $completionConfigPath, "-Date", $fixtureDate)
            Assert-TestEqual 0 $completionResult.exitCode "The completion-lexicon shadow generator did not run."
            $completionMutationCaught = $false
            try {
                $completionContent = Get-Content -LiteralPath $completionResult.standardOutput.Trim() -Raw -Encoding UTF8
                Assert-TestReviewOnlyMarkdown $completionContent $completionSummary
            } catch {
                $completionMutationCaught = $true
            }
            Assert-TestTrue $completionMutationCaught "The completion gate did not catch removal of the 测试完成 production rule."

            $pathShapeShadow = New-TestGeneratorShadow $mutationRoot "path-shape-shadow" $repositoryRoot
            Set-TestShadowMutation `
                $pathShapeShadow.common `
                "if (`$Path -notmatch '^[A-Za-z]:[\\/]') {" `
                "if (`$Path -notmatch '^[A-Za-z]:[\\/]' -and `$Path -notmatch '^//') {"
            $pathShapeMutationCaught = $false
            try {
                $mutatedShapeAccepted = & {
                    . $pathShapeShadow.common
                    Test-FeishuLocalDriveAbsolutePathShape '//fixture.invalid/share'
                }
                Assert-TestFalse $mutatedShapeAccepted "The mutated pure shape gate accepted slash-form UNC."
            } catch {
                $pathShapeMutationCaught = $true
            }
            Assert-TestTrue $pathShapeMutationCaught "The pure path-shape oracle did not catch allowance of ^//."

            $rootOrderShadow = New-TestGeneratorShadow $mutationRoot "root-order-shadow" $repositoryRoot
            Set-TestShadowMutation `
                $rootOrderShadow.common `
                'for ($index = 0; $index -lt $chain.Count; $index++) {' `
                'for ($index = $chain.Count - 1; $index -ge 0; $index--) {'
            $rootTokens = $null
            $rootErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($rootOrderShadow.common, [ref]$rootTokens, [ref]$rootErrors)
            Assert-TestEqual 0 $rootErrors.Count "The root-order shadow mutation is not syntactically valid."
            $rootOrderMutationCaught = $false
            try {
                $rootProbe = [pscustomobject]@{ leaf = 0 }
                $rootOrderResult = & {
                    . $rootOrderShadow.common
                    function Test-Path {
                        param([string]$LiteralPath, $PathType)
                        $canonical = [System.IO.Path]::GetFullPath($LiteralPath)
                        if ($canonical -eq 'C:\fixture\junction\config.json') {
                            $rootProbe.leaf++
                            throw "The reversed path walk probed the leaf first."
                        }
                        if ($canonical -in @('C:\', 'C:\fixture', 'C:\fixture\junction')) {
                            return $true
                        }
                        return $false
                    }
                    function Get-Item {
                        param([string]$LiteralPath, [switch]$Force, $ErrorAction)
                        $canonical = [System.IO.Path]::GetFullPath($LiteralPath)
                        $attributes = [System.IO.FileAttributes]::Directory
                        if ($canonical -eq 'C:\fixture\junction') {
                            $attributes = $attributes -bor [System.IO.FileAttributes]::ReparsePoint
                        }
                        return [pscustomobject]@{ Attributes = $attributes; PSIsContainer = $true; FullName = $canonical; LinkType = $null }
                    }
                    Test-FeishuExistingPathSafety -Path 'C:\fixture\junction\config.json' -RejectGitAncestor $false -RejectHardLink $true
                }
                Assert-TestEqual 0 $rootProbe.leaf "The root-to-leaf oracle allowed a leaf-first probe."
                Assert-TestFalse $rootOrderResult.valid "The root-to-leaf oracle lost junction rejection."
            } catch {
                $rootOrderMutationCaught = $true
            }
            Assert-TestTrue $rootOrderMutationCaught "The root-to-leaf oracle did not catch a reversed component walk."

            $configPostOpenShadow = New-TestGeneratorShadow $mutationRoot "config-post-open-shadow" $repositoryRoot
            $configPostOpenCall = @(
                '        $postOpenSafety = Test-FeishuExistingPathSafety `',
                '            -Path $resolved.path `',
                '            -RejectGitAncestor $false `',
                '            -RejectHardLink $true'
            ) -join "`n"
            Set-TestShadowMutation `
                $configPostOpenShadow.common `
                $configPostOpenCall `
                '        $postOpenSafety = [pscustomobject]@{ valid = $true; reason = ""; exists = $true; isContainer = $false } # deleted second check'
            $configOverride = @'

$script:ConfigPostOpenMutationSafetyCalls = 0
function Test-FeishuExistingPathSafety {
    param([string]$Path, [bool]$RejectGitAncestor = $true, [bool]$RejectHardLink = $false)
    $script:ConfigPostOpenMutationSafetyCalls++
    if ($script:ConfigPostOpenMutationSafetyCalls -eq 1) {
        return [pscustomobject]@{ valid = $true; reason = ""; exists = $true; isContainer = $false }
    }
    return [pscustomobject]@{ valid = $false; reason = "hard_link"; exists = $true; isContainer = $false }
}
'@
            [System.IO.File]::AppendAllText($configPostOpenShadow.common, $configOverride, (New-Object System.Text.UTF8Encoding($false, $true)))
            $configMutationTokens = $null
            $configMutationErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($configPostOpenShadow.common, [ref]$configMutationTokens, [ref]$configMutationErrors)
            Assert-TestEqual 0 $configMutationErrors.Count "The ConfigPath post-open shadow mutation is not syntactically valid."
            $configMutationRoot = Join-Path $mutationRoot 'config-post-open-fixture'
            $configMutationOutput = Join-Path $configMutationRoot 'output'
            $configMutationSessions = Join-Path $configMutationRoot 'sessions'
            New-Item -ItemType Directory -Path $configMutationSessions -Force | Out-Null
            $configMutationPath = Join-Path $configMutationRoot 'config.json'
            Write-TestJsonFile $configMutationPath ([ordered]@{
                timezone = 'Asia/Shanghai'; outputDirectory = $configMutationOutput; gitRepositories = @()
                codex = [ordered]@{ sessionsDirectory = $configMutationSessions; parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $false; recordsDirectory = '' }
                github = [ordered]@{ enabled = $false }
            })
            $configPostOpenResult = Invoke-TestWindowsPowerShellFile `
                -ScriptPath $configPostOpenShadow.generator `
                -Arguments @('-ConfigPath', $configMutationPath, '-Date', $fixtureDate)
            Assert-TestEqual 0 $configPostOpenResult.exitCode "The executable ConfigPath post-open mutant did not run successfully."
            Assert-TestTrue ([string]::IsNullOrWhiteSpace($configPostOpenResult.standardError)) "The executable ConfigPath post-open mutant emitted an unrelated error."
            $configPostOpenMutationCaught = $false
            try {
                Assert-TestEqual 1 $configPostOpenResult.exitCode "A deleted ConfigPath post-open check was not caught."
            } catch {
                $configPostOpenMutationCaught = $true
            }
            Assert-TestTrue $configPostOpenMutationCaught "The executable oracle did not catch bypass of the ConfigPath second check."

            $collectorPostOpenShadow = New-TestGeneratorShadow $mutationRoot "collector-post-open-shadow" $repositoryRoot
            $collectorPostOpenCall = @(
                '            $postOpenTargetSafe = Test-FeishuRecordTargetSafety `',
                '                -RecordPath $recordPath `',
                '                -RecordsDirectory $settings.recordsDirectory `',
                '                -RequireExistingFile $true'
            ) -join "`n"
            Set-TestShadowMutation `
                $collectorPostOpenShadow.generator `
                $collectorPostOpenCall `
                '            $postOpenTargetSafe = $true # deleted second check'
            $collectorOverride = @'

$script:CollectorPostOpenMutationSafetyCalls = 0
function Test-FeishuRecordTargetSafety {
    param([string]$RecordPath, [string]$RecordsDirectory, [bool]$RequireExistingFile = $false)
    $script:CollectorPostOpenMutationSafetyCalls++
    return ($script:CollectorPostOpenMutationSafetyCalls -eq 1)
}
'@
            [System.IO.File]::AppendAllText($collectorPostOpenShadow.common, $collectorOverride, (New-Object System.Text.UTF8Encoding($false, $true)))
            $collectorMutationTokens = $null
            $collectorMutationErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($collectorPostOpenShadow.generator, [ref]$collectorMutationTokens, [ref]$collectorMutationErrors)
            Assert-TestEqual 0 $collectorMutationErrors.Count "The collector post-open shadow generator is not syntactically valid."
            [void][System.Management.Automation.Language.Parser]::ParseFile($collectorPostOpenShadow.common, [ref]$collectorMutationTokens, [ref]$collectorMutationErrors)
            Assert-TestEqual 0 $collectorMutationErrors.Count "The collector post-open shadow common script is not syntactically valid."
            $collectorMutationRoot = Join-Path $mutationRoot 'collector-post-open-fixture'
            $collectorMutationRecords = Join-Path $collectorMutationRoot 'records'
            $collectorMutationOutput = Join-Path $collectorMutationRoot 'output'
            $collectorMutationSessions = Join-Path $collectorMutationRoot 'sessions'
            New-Item -ItemType Directory -Path $collectorMutationRecords, $collectorMutationSessions -Force | Out-Null
            $collectorMutationMarker = '讨论 COLLECTOR-POSTOPEN-MUTATION-MARKER'
            Write-TestJsonLines (Get-FeishuRecordPath $collectorMutationRecords $fixtureDate) @(
                (New-TestCommunicationRecord -RecordId 'fc-92000000000000000000000000000001' -SafeSummary $collectorMutationMarker)
            )
            $collectorMutationConfig = Join-Path $collectorMutationRoot 'config.json'
            Write-TestJsonFile $collectorMutationConfig ([ordered]@{
                timezone = 'Asia/Shanghai'; outputDirectory = $collectorMutationOutput; gitRepositories = @()
                summary = [ordered]@{ enabled = $true; maxItems = 5 }
                codex = [ordered]@{ sessionsDirectory = $collectorMutationSessions; parseSessionContent = $true }
                feishu = [ordered]@{ enabled = $false }
                feishuCommunication = [ordered]@{ enabled = $true; recordsDirectory = $collectorMutationRecords }
                github = [ordered]@{ enabled = $false }
            })
            $collectorPostOpenResult = Invoke-TestWindowsPowerShellFile `
                -ScriptPath $collectorPostOpenShadow.generator `
                -Arguments @('-ConfigPath', $collectorMutationConfig, '-Date', $fixtureDate)
            Assert-TestEqual 0 $collectorPostOpenResult.exitCode "The executable collector post-open mutant did not run successfully."
            Assert-TestTrue ([string]::IsNullOrWhiteSpace($collectorPostOpenResult.standardError)) "The executable collector post-open mutant emitted an unrelated error."
            $collectorMutationDraft = $collectorPostOpenResult.standardOutput.Trim()
            Assert-TestTrue (Test-Path -LiteralPath $collectorMutationDraft -PathType Leaf) "The executable collector post-open mutant did not create a draft."
            $collectorMutationContent = Get-Content -LiteralPath $collectorMutationDraft -Raw -Encoding UTF8
            $collectorPostOpenMutationCaught = $false
            try {
                Assert-TestNotContains $collectorMutationContent $collectorMutationMarker "A bypassed collector post-open check admitted record content."
            } catch {
                $collectorPostOpenMutationCaught = $true
            }
            Assert-TestTrue $collectorPostOpenMutationCaught "The executable oracle did not catch bypass of the collector second check."
        } finally {
            if (Test-Path -LiteralPath $mutationRoot) {
                $resolvedMutationRoot = [System.IO.Path]::GetFullPath($mutationRoot)
                $resolvedMutationParent = [System.IO.Path]::GetFullPath((Split-Path -Parent $resolvedMutationRoot))
                $resolvedExpectedParent = [System.IO.Path]::GetFullPath($testRoot)
                $mutationLeaf = Split-Path -Leaf $resolvedMutationRoot
                if (-not [string]::Equals($resolvedMutationParent, $resolvedExpectedParent, [System.StringComparison]::OrdinalIgnoreCase) -or
                    -not $mutationLeaf.StartsWith("shadow-mutations-", [System.StringComparison]::Ordinal)) {
                    throw "Refusing to remove an unexpected mutation fixture directory."
                }
                Remove-Item -LiteralPath $resolvedMutationRoot -Recurse -Force
            }
        }
        Assert-TestFalse (Test-Path -LiteralPath $mutationRoot) "Shadow mutation fixtures were not cleaned."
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
        $separators = [char[]]@([char]92, [char]47)
        $resolvedTempBase = ([System.IO.Path]::GetFullPath($tempBase)).TrimEnd($separators)
        $resolvedParent = ([System.IO.Path]::GetFullPath((Split-Path -Parent $resolvedTestRoot))).TrimEnd($separators)
        $leaf = Split-Path -Leaf $resolvedTestRoot
        if ([string]::Equals($resolvedTestRoot.TrimEnd($separators), $resolvedTempBase, [System.StringComparison]::OrdinalIgnoreCase) -or
            -not [string]::Equals($resolvedParent, $resolvedTempBase, [System.StringComparison]::OrdinalIgnoreCase) -or
            -not $leaf.StartsWith($testRootPrefix, [System.StringComparison]::Ordinal) -or
            -not $leaf.EndsWith($testRunId, [System.StringComparison]::Ordinal)) {
            throw "Refusing to remove an unexpected test fixture directory."
        }
        if (Test-Path -LiteralPath $resolvedTestRoot) {
            Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
        }
        if (Test-Path -LiteralPath $resolvedTestRoot) {
            throw "Temporary fixture cleanup did not complete."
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
