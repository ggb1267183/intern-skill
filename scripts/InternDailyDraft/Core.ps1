function ConvertTo-AbsolutePath {
    param([string]$PathValue)
    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return ""
    }
    $expanded = [System.Environment]::ExpandEnvironmentVariables($PathValue)
    $resolved = Resolve-Path -LiteralPath $expanded -ErrorAction SilentlyContinue
    if ($resolved) {
        return [System.IO.Path]::GetFullPath($resolved.Path)
    }
    return [System.IO.Path]::GetFullPath($expanded)
}

function Resolve-InternGitExecutable {
    param([AllowEmptyString()][string]$ConfiguredValue = "")

    $candidate = [Environment]::ExpandEnvironmentVariables(
        [string]$ConfiguredValue
    ).Trim()
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = "git"
    }

    if ([IO.Path]::IsPathRooted($candidate) -or
        $candidate.Contains([IO.Path]::DirectorySeparatorChar) -or
        $candidate.Contains([IO.Path]::AltDirectorySeparatorChar)) {
        try {
            $resolvedPath = ConvertTo-AbsolutePath $candidate
        } catch {
            return ""
        }
        if (Test-Path -LiteralPath $resolvedPath -PathType Leaf) {
            return $resolvedPath
        }
        return ""
    }

    if ($candidate -cnotmatch '^[A-Za-z0-9._-]+$') {
        return ""
    }
    $command = @(
        Get-Command -Name $candidate -CommandType Application `
            -ErrorAction SilentlyContinue
    ) | Select-Object -First 1
    if ($null -eq $command -or
        [string]::IsNullOrWhiteSpace([string]$command.Source)) {
        return ""
    }
    return [string]$command.Source
}

function ConvertTo-RecordDateTime {
    param([object]$Value)

    if ($null -eq $Value) {
        return $null
    }

    if ($Value -is [datetime]) {
        return [datetime]$Value
    }

    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }

    $number = 0.0
    if ([double]::TryParse($text, [ref]$number)) {
        try {
            if ($number -gt 100000000000) {
                return [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$number).LocalDateTime
            }
            if ($number -gt 1000000000) {
                return [DateTimeOffset]::FromUnixTimeSeconds([int64]$number).LocalDateTime
            }
        } catch {
            return $null
        }
    }

    try {
        return ([DateTimeOffset]::Parse($text)).LocalDateTime
    } catch {
        try {
            return [datetime]::Parse($text)
        } catch {
            return $null
        }
    }
}

function Get-CodexRecordTime {
    param([object]$Record)

    if ($null -eq $Record) {
        return $null
    }

    foreach ($name in @("timestamp", "created_at", "createdAt", "time", "ts")) {
        if ($Record.PSObject.Properties.Name -contains $name) {
            $parsed = ConvertTo-RecordDateTime $Record.$name
            if ($null -ne $parsed) {
                return $parsed
            }
        }
    }

    if ($Record.PSObject.Properties.Name -contains "payload" -and $null -ne $Record.payload) {
        foreach ($name in @("timestamp", "created_at", "createdAt", "time", "ts")) {
            if ($Record.payload.PSObject.Properties.Name -contains $name) {
                $parsed = ConvertTo-RecordDateTime $Record.payload.$name
                if ($null -ne $parsed) {
                    return $parsed
                }
            }
        }
    }

    return $null
}

function Get-ConfigStringArray {
    param(
        [object]$Object,
        [string]$Name,
        [string[]]$Default = @()
    )

    if ($null -eq $Object) {
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) {
        return $Default
    }
    return @($property.Value | ForEach-Object { [string]$_ })
}

function Get-ConfigInt {
    param(
        [object]$Object,
        [string]$Name,
        [int]$Default
    )

    if ($null -eq $Object) {
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) {
        return $Default
    }
    try {
        return [int]$property.Value
    } catch {
        return $Default
    }
}

function Get-ConfigBool {
    param(
        [object]$Object,
        [string]$Name,
        [bool]$Default
    )

    if ($null -eq $Object) {
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $Default
    }
    if ($property.Value -isnot [bool]) {
        throw "Configuration boolean is invalid."
    }
    return [bool]$property.Value
}

function Get-InternV012Utf8Sha256 {
    param([AllowEmptyString()][string]$Text)

    $encoding = New-Object System.Text.UTF8Encoding($true, $true)
    $payload = $encoding.GetBytes($Text + [Environment]::NewLine)
    $preamble = $encoding.GetPreamble()
    $bytes = New-Object byte[] ($preamble.Length + $payload.Length)
    [Array]::Copy($preamble, 0, $bytes, 0, $preamble.Length)
    [Array]::Copy($payload, 0, $bytes, $preamble.Length, $payload.Length)
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha256.ComputeHash($bytes)
        return (($hash | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally {
        $sha256.Dispose()
    }
}

function Get-ShortTitle {
    param(
        [string]$Text,
        [int]$MaxLength = 100
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "Untitled event"
    }
    $clean = $Text.Trim()
    if ($clean.Length -le $MaxLength) {
        return $clean
    }
    return $clean.Substring(0, $MaxLength - 3) + "..."
}

function Remove-InternalLogFragments {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $clean = $Text
    $clean = [regex]::Replace($clean, '(?i)(^|[；;]\s*)\[\d+\]\s*tool\s+[\w\.-]+\s+(call|result):\s*.*?(?=；|;|$)', '$1')
    $clean = [regex]::Replace($clean, '(?i)(^|[；;]\s*)\[\d+\]\s*(?!user:|assistant:).*?(?=；|;|$)', '$1')
    $clean = [regex]::Replace($clean, '(?i)\btool\s+[\w\.-]+\s+(call|result):\s*.*?(?=；|;|$)', "")
    $clean = [regex]::Replace($clean, '(?i)调用(run|js|create_goal|update_plan|shell_command|apply_patch|view_image|open|click|find|read_thread_terminal)[、，,；;]?\s*', "")
    $clean = [regex]::Replace($clean, '\s*[；;]\s*[；;]\s*', "；")
    return $clean.Trim(" ", "；", ";")
}

function ConvertTo-SafeSingleLine {
    param(
        [string]$Text,
        [int]$MaxLength = 120
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $clean = [regex]::Replace($Text, '(?s)<environment_context>.*?</environment_context>', " ")
    $clean = [regex]::Replace($clean, '(?s)```.*?```', " ")
    $clean = [regex]::Replace($clean, '[A-Za-z]:\\[^\s，。；;]+', "[local path]")
    $clean = [regex]::Replace($clean, 'https?://\S+', "[url]")
    $clean = [regex]::Replace($clean, '(?i)(token|password|passwd|secret|api[_-]?key)\s*[:=]\s*[^\s，。；;]+', '$1=[redacted]')
    $clean = [regex]::Replace($clean, '(?i)(HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|NO_PROXY|PATH|CONDA_[A-Z_]+)=\S+', '$1=[redacted]')
    $clean = Remove-InternalLogFragments $clean
    $clean = [regex]::Replace($clean, '\s+', " ").Trim()
    $clean = [regex]::Replace($clean, '^\[\d+\]\s+(user|assistant):\s*', "", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

    if ($MaxLength -gt 0 -and $clean.Length -gt $MaxLength) {
        return $clean.Substring(0, $MaxLength - 3) + "..."
    }
    return $clean
}

function Get-FirstUsefulLine {
    param(
        [string]$Text,
        [int]$MaxLength = 100
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $withoutContext = [regex]::Replace($Text, '(?s)<environment_context>.*?</environment_context>', " ")
    $withoutBlocks = [regex]::Replace($withoutContext, '(?s)```.*?```', " ")
    $requestMarker = "## My request for Codex:"
    $markerIndex = $withoutBlocks.IndexOf($requestMarker, [System.StringComparison]::OrdinalIgnoreCase)
    if ($markerIndex -ge 0) {
        $withoutBlocks = $withoutBlocks.Substring($markerIndex + $requestMarker.Length)
    }
    $singleLineFallback = ConvertTo-SafeSingleLine $withoutBlocks $MaxLength
    if ($singleLineFallback -match "request action you are assessing") {
        return ""
    }
    if ($singleLineFallback -match "^>>> TRANSCRIPT") {
        return ""
    }
    if ($singleLineFallback -eq "[url]") {
        return ""
    }

    foreach ($line in ($withoutBlocks -split "`r?`n")) {
        $candidate = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($candidate)) {
            continue
        }
        if ($candidate.StartsWith("<") -or $candidate.StartsWith('```')) {
            continue
        }
        if ($candidate -match "^(Knowledge cutoff|Current date|cwd=|timezone=)") {
            continue
        }
        if ($candidate -match "^The following is the Codex agent history whose request action you are assessing") {
            continue
        }
        if ($candidate -match "^>>> TRANSCRIPT" -or $candidate -match "^<<< TRANSCRIPT") {
            continue
        }
        if ($candidate -eq "[url]") {
            continue
        }
        $cleanCandidate = ConvertTo-SafeSingleLine $candidate $MaxLength
        if ([string]::IsNullOrWhiteSpace($cleanCandidate) -or $cleanCandidate -eq "[url]") {
            continue
        }
        return $cleanCandidate
    }

    return $singleLineFallback
}

function Add-UniqueLimited {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Value,
        [int]$Limit
    )

    $clean = ConvertTo-SafeSingleLine $Value 120
    if ([string]::IsNullOrWhiteSpace($clean)) {
        return
    }
    if ($List.Count -ge $Limit) {
        return
    }
    if (-not $List.Contains($clean)) {
        [void]$List.Add($clean)
    }
}

function Get-PayloadText {
    param([object]$Payload)

    $texts = New-Object System.Collections.Generic.List[string]
    if ($null -eq $Payload) {
        return @()
    }

    if ($Payload.PSObject.Properties.Name -contains "message" -and $Payload.message) {
        Add-UniqueLimited $texts ([string]$Payload.message) 6
    }

    if ($Payload.PSObject.Properties.Name -contains "last_agent_message" -and $Payload.last_agent_message) {
        Add-UniqueLimited $texts ([string]$Payload.last_agent_message) 6
    }

    if ($Payload.PSObject.Properties.Name -contains "content" -and $Payload.content) {
        foreach ($content in @($Payload.content)) {
            if ($content.PSObject.Properties.Name -contains "text" -and $content.text) {
                Add-UniqueLimited $texts ([string]$content.text) 6
            }
        }
    }

    return @($texts.ToArray())
}

function Get-ToolActionSummary {
    param([object]$Payload)

    if ($null -eq $Payload -or -not ($Payload.PSObject.Properties.Name -contains "type")) {
        return ""
    }

    $type = [string]$Payload.type
    $name = ""
    if ($Payload.PSObject.Properties.Name -contains "name" -and $Payload.name) {
        $name = [string]$Payload.name
    }

    $combined = ""
    if ($Payload.PSObject.Properties.Name -contains "arguments" -and $Payload.arguments) {
        $combined = "$combined $($Payload.arguments)"
    }
    if ($Payload.PSObject.Properties.Name -contains "input" -and $Payload.input) {
        $combined = "$combined $($Payload.input)"
    }

    if ($type -eq "patch_apply_end") {
        if ($Payload.PSObject.Properties.Name -contains "success" -and $Payload.success) {
            return "应用补丁成功"
        }
        return "应用补丁失败"
    }

    if ($type -eq "custom_tool_call" -and $name -eq "apply_patch") {
        return "修改skill文件"
    }

    if ($type -eq "function_call") {
        if ($name -eq "shell_command") {
            if (Test-KeywordMatch $combined @("git ")) {
                return "读取Git记录"
            }
            if (Test-KeywordMatch $combined @("Get-Content", "Get-ChildItem", "rg", "Select-String")) {
                return "读取本地证据"
            }
            if (Test-KeywordMatch $combined @("New-InternDailyDraft", "intern-log")) {
                return "运行日志生成测试"
            }
            return "执行本地命令"
        }
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            return "调用$name"
        }
    }

    return ""
}

function Test-IgnoredGitPath {
    param([string]$PathValue)

    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return $true
    }

    $normalized = $PathValue.Replace("\", "/").Trim()
    if ($normalized -match '(^|/)(build|out|\.ind_build|\.cache|__pycache__|\.git)(/|$)') {
        return $true
    }
    if ($normalized -match '(^|/)(CMakeFiles|Testing|Debug|Release|RelWithDebInfo)(/|$)') {
        return $true
    }
    if ($normalized -match '\.(tmp|temp|cache|log|obj|o|pdb|ilk|exe|dll|lib|a|so|dylib|class|pyc)$') {
        return $true
    }
    if ($normalized -match '(^|/)(generated|autogen)(/|$)') {
        return $true
    }
    return $false
}

function Get-ArtifactType {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "unknown"
    }

    $normalized = $Text.Replace("\", "/")
    if ($normalized -match '(^|/)(build|out|\.ind_build|CMakeFiles)(/|$)') {
        return "build"
    }
    if ($normalized -match '(^|/)(tests?|test)(/|$)|(_test|test_).*\.(c|cc|cpp|cxx|h|hpp)$') {
        return "test"
    }
    if ($normalized -match '(^|/)demo(s)?(/|$)') {
        return "demo"
    }
    if ($normalized -match '(^|/)bench(s|mark)?(/|$)') {
        return "bench"
    }
    if ($normalized -match '(^|/)(src|source|include)(/|$)|\.(c|cc|cpp|cxx|h|hpp|hh|ipp)$') {
        return "source_code"
    }
    if ($normalized -match '(^|/)(docs?|doc)(/|$)|\.(md|markdown|docx|pdf|txt|rst)$|README') {
        return "document"
    }
    if ($normalized -match '\.(json|ya?ml|toml|ini|cmake|ps1|sh|bat)$|CMakeLists\.txt|\.clang-format|\.gitignore|config') {
        return "config"
    }
    return "unknown"
}

function Get-DominantArtifactType {
    param([string[]]$Files)

    if (-not $Files -or $Files.Count -eq 0) {
        return "unknown"
    }

    $types = @($Files | ForEach-Object { Get-ArtifactType $_ } | Where-Object { $_ -ne "build" })
    if (-not $types -or $types.Count -eq 0) {
        return "unknown"
    }

    foreach ($preferred in @("source_code", "test", "demo", "bench", "document", "config")) {
        if ($types -contains $preferred) {
            return $preferred
        }
    }

    $ranked = $types | Group-Object | Sort-Object Count -Descending | Select-Object -First 1
    if ($ranked) {
        return [string]$ranked.Name
    }
    return "unknown"
}

function Get-ActivityTitle {
    param(
        [string]$Text,
        [string[]]$Files = @(),
        [string]$ArtifactType = "unknown",
        [bool]$IsWorkspace = $false,
        [int]$MaxLength = 50
    )

    $combined = "$Text $($Files -join ' ')"
    $projectTokens = @(Get-ProjectTokens $combined @() 4)
    $project = ""
    if ($projectTokens.Count -gt 0) {
        $project = $projectTokens[0]
    }

    $hasPR = Test-KeywordMatch $combined @("PR", "pull request", "review")
    $hasTest = ($ArtifactType -eq "test" -or (Test-KeywordMatch $combined @("测试", "test", "tests", "_test", "bench")))
    $hasInterface = (Test-KeywordMatch $combined @("接口", "api", "src/", "include/"))
    $hasDoc = ($ArtifactType -eq "document" -or (Test-KeywordMatch $combined @("文档", "Markdown", ".md", "README", "调研")))
    $verb = "修改"
    if ($IsWorkspace) {
        $verb = "调整"
    }

    if (-not [string]::IsNullOrWhiteSpace($project)) {
        if ($project -eq "intern-skill") {
            return Get-ShortTitle "完善intern-skill日志生成能力" $MaxLength
        }
        if ($hasPR -and $hasTest) {
            return Get-ShortTitle "$verb $project PR并完善测试" $MaxLength
        }
        if ($hasInterface -and $hasTest) {
            return Get-ShortTitle "$verb $project 接口实现并完善测试" $MaxLength
        }
        if ($hasTest) {
            return Get-ShortTitle "完善$project 测试" $MaxLength
        }
        if ($hasInterface) {
            return Get-ShortTitle "$verb $project 接口实现" $MaxLength
        }
        if ($hasDoc) {
            return Get-ShortTitle "整理$project 研发文档" $MaxLength
        }
        return Get-ShortTitle "$verb $project 相关研发内容" $MaxLength
    }

    switch ($ArtifactType) {
        "source_code" { return Get-ShortTitle "${verb}接口相关源码" $MaxLength }
        "test" { return Get-ShortTitle "完善测试代码" $MaxLength }
        "demo" { return Get-ShortTitle "${verb}示例程序" $MaxLength }
        "bench" { return Get-ShortTitle "${verb}性能测试代码" $MaxLength }
        "document" { return Get-ShortTitle "整理研发文档" $MaxLength }
        "config" { return Get-ShortTitle "${verb}项目配置" $MaxLength }
        default {
            $task = Get-FirstUsefulLine $Text $MaxLength
            if (-not [string]::IsNullOrWhiteSpace($task)) {
                return Get-ShortTitle $task $MaxLength
            }
            return Get-ShortTitle "整理研发活动" $MaxLength
        }
    }
}

function Get-CodexSessionTitle {
    param(
        [string]$Task,
        [string[]]$Keywords,
        [string[]]$Actions = @(),
        [int]$MaxLength
    )

    $text = "$Task $($Keywords -join ' ') $($Actions -join ' ')"
    if (Test-KeywordMatch $text @("intern-skill") -and Test-KeywordMatch $text @("第二阶段", "优化", "修改")) {
        return Get-ShortTitle "推进intern-skill第二阶段优化" $MaxLength
    }
    $artifactType = Get-ArtifactType $text
    $activityTitle = Get-ActivityTitle $text @() $artifactType $false $MaxLength
    if ($activityTitle -ne "整理研发活动") {
        return $activityTitle
    }
    return Get-ShortTitle "整理会话中的研发活动" $MaxLength
}
