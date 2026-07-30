param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath,

    [string]$Date = (Get-Date -Format "yyyy-MM-dd"),

    [string]$FeishuRunId = ""
)

$ErrorActionPreference = "Stop"

$internDailyDraftDirectFileInvocation =
    -not [string]::Equals($MyInvocation.InvocationName, ".", [System.StringComparison]::Ordinal) -and
    (-not [string]::Equals($MyInvocation.InvocationName, "&", [System.StringComparison]::Ordinal) -or
     [string]::IsNullOrWhiteSpace([string]$MyInvocation.ScriptName))

try {
$feishuCommunicationCommonPath = Join-Path $PSScriptRoot "FeishuCommunication.Common.ps1"
if (-not (Test-Path -LiteralPath $feishuCommunicationCommonPath -PathType Leaf)) {
    throw "Required communication helper is unavailable."
}
. $feishuCommunicationCommonPath
$internCredentialCommonPath = Join-Path $PSScriptRoot "InternCredential.Common.ps1"
if (-not (Test-Path -LiteralPath $internCredentialCommonPath -PathType Leaf)) {
    throw "Required credential helper is unavailable."
}
. $internCredentialCommonPath
$deepSeekCommunicationCommonPath = Join-Path $PSScriptRoot "DeepSeekCommunicationExtraction.Common.ps1"
if (-not (Test-Path -LiteralPath $deepSeekCommunicationCommonPath -PathType Leaf)) {
    throw "Required model-output validation helper is unavailable."
}
. $deepSeekCommunicationCommonPath
$feishuReadOnlyCommonPath = Join-Path $PSScriptRoot "FeishuReadOnly.Common.ps1"
if (-not (Test-Path -LiteralPath $feishuReadOnlyCommonPath -PathType Leaf)) {
    throw "Required read-only collection helper is unavailable."
}
. $feishuReadOnlyCommonPath
$feishuEventSettingsCommonPath = Join-Path $PSScriptRoot "FeishuEventSettings.Common.ps1"
if (-not (Test-Path -LiteralPath $feishuEventSettingsCommonPath -PathType Leaf)) {
    throw "Required Feishu event settings helper is unavailable."
}
. $feishuEventSettingsCommonPath
$feishuEventStateCommonPath = Join-Path $PSScriptRoot "FeishuEventState.Common.ps1"
if (-not (Test-Path -LiteralPath $feishuEventStateCommonPath -PathType Leaf)) {
    throw "Required Feishu event state helper is unavailable."
}
. $feishuEventStateCommonPath
if (-not [string]::IsNullOrWhiteSpace($FeishuRunId) -and $FeishuRunId -cnotmatch '^[0-9a-f]{64}$') {
    throw "Feishu handoff is invalid."
}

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

function Add-Line {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Text = ""
    )
    [void]$Lines.Add($Text)
}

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
    if ($null -eq $property -or $null -eq $property.Value) {
        return $Default
    }
    try {
        return [bool]$property.Value
    } catch {
        return $Default
    }
}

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

function ConvertTo-DedupIdentity {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $normalized = $Text.Trim().Replace("\", "/")
    $normalized = [regex]::Replace($normalized, '^\s*(?:[-*+]\s+|\d+[.)]\s+)', "")
    $normalized = [regex]::Replace($normalized, '^\s*\[[ xX]\]\s*', "")
    $normalized = [regex]::Replace($normalized, '\s+', " ")
    return $normalized.Trim().ToLowerInvariant()
}

function Get-StableEventHash {
    param([string]$Text)

    $identity = ConvertTo-DedupIdentity $Text
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($identity)
        $hash = $sha256.ComputeHash($bytes)
        return (($hash | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally {
        $sha256.Dispose()
    }
}

function New-StableEventKey {
    param(
        [string]$Source,
        [string]$RecordType,
        [object[]]$IdentityParts
    )

    $sourceIdentity = ConvertTo-DedupIdentity $Source
    $typeIdentity = ConvertTo-DedupIdentity $RecordType
    if ([string]::IsNullOrWhiteSpace($sourceIdentity) -or
        [string]::IsNullOrWhiteSpace($typeIdentity) -or
        -not $IdentityParts) {
        return ""
    }

    $partHashes = New-Object System.Collections.Generic.List[string]
    foreach ($part in @($IdentityParts)) {
        $partIdentity = ConvertTo-DedupIdentity ([string]$part)
        if ([string]::IsNullOrWhiteSpace($partIdentity)) {
            return ""
        }
        [void]$partHashes.Add((Get-StableEventHash $partIdentity))
    }
    return "$sourceIdentity|$typeIdentity|$($partHashes -join '|')"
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

function Get-ProjectTokens {
    param(
        [string]$Text,
        [string[]]$Candidates = @(),
        [int]$Limit = 6
    )

    $tokens = New-Object System.Collections.Generic.List[string]
    $ordered = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in @($Candidates + $script:InternProjectKeywords + $script:InternIncludeKeywords)) {
        $token = [string]$candidate
        if ($token.Length -ge 3 -and -not $ordered.Contains($token)) {
            [void]$ordered.Add($token)
        }
    }
    foreach ($match in [regex]::Matches([string]$Text, '\b[A-Za-z][A-Za-z0-9]+(?:[_-][A-Za-z0-9]+)+\b')) {
        $token = [string]$match.Value
        if ($token.Length -ge 3 -and -not $ordered.Contains($token)) {
            [void]$ordered.Add($token)
        }
    }

    foreach ($token in $ordered) {
        if (-not [string]::IsNullOrWhiteSpace($Text) -and
            $Text.IndexOf($token, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and
            -not $tokens.Contains($token)) {
            [void]$tokens.Add($token)
        }
        if ($tokens.Count -ge $Limit) {
            break
        }
    }
    return @($tokens.ToArray())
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

function New-InternEvent {
    param(
        [string]$Date,
        [string]$Source,
        [string]$Category,
        [string]$Actor,
        [string]$Title,
        [string]$Details = "",
        [string]$Evidence = "",
        [string]$Confidence = "",
        [bool]$Include = $true,
        [bool]$NeedsHumanReview = $false,
        [string]$Relevance = "",
        [string]$ArtifactType = "",
        [bool]$Related = $false,
        [string]$EventKey = "",
        [int]$DuplicateCount = 1,
        [ValidateSet("standard", "communication", "review_only")]
        [string]$ReportDisposition = "standard",
        [string]$EventFingerprint = "",
        [ValidateSet("source", "model")]
        [string]$SummaryOrigin = "source"
    )

    if ([string]::IsNullOrWhiteSpace($Category)) {
        $Category = Get-EventCategory "$Title`n$Details`n$Evidence"
    }
    if ([string]::IsNullOrWhiteSpace($Confidence)) {
        $Confidence = Get-DefaultConfidence $Source $Evidence
    }
    if ([string]::IsNullOrWhiteSpace($ArtifactType)) {
        $ArtifactType = Get-ArtifactType "$Title`n$Details`n$Evidence"
    }
    if ([string]::IsNullOrWhiteSpace($Relevance)) {
        $Relevance = Get-EventRelevance "$Title`n$Details`n$Evidence" $ArtifactType
    }
    if ($DuplicateCount -lt 1) {
        $DuplicateCount = 1
    }
    if ($ReportDisposition -eq "review_only") {
        $Include = $false
        $NeedsHumanReview = $true
    }

    [pscustomobject]@{
        date = $Date
        source = $Source
        confidence = $Confidence
        relevance = $Relevance
        category = $Category
        artifactType = $ArtifactType
        actor = $Actor
        title = $Title
        details = $Details
        evidence = $Evidence
        include = $Include
        needsHumanReview = $NeedsHumanReview
        related = $Related
        eventKey = $EventKey
        eventFingerprint = $EventFingerprint
        reportDisposition = $ReportDisposition
        summaryOrigin = $SummaryOrigin
        duplicateCount = $DuplicateCount
    }
}

function Remove-DuplicateInternEvents {
    param(
        [object[]]$Events,
        [object]$SourceStatus = $null,
        [bool]$Enabled = $true
    )

    $eventArray = @($Events)
    if ($null -ne $SourceStatus) {
        $SourceStatus.eventsCollected = $eventArray.Count
        $SourceStatus.eventsAfterDedup = $eventArray.Count
        $SourceStatus.duplicatesCollapsed = 0
        $SourceStatus.dedupKeyCollisions = 0
        if ($SourceStatus.PSObject.Properties.Name -contains "feishuCommunicationConflicts") {
            $SourceStatus.feishuCommunicationConflicts = 0
        }
    }
    if ($eventArray.Count -eq 0) {
        return $eventArray
    }

    # Pre-scan communication keys so a missing fingerprint is still compared when
    # another event with the same key has a fingerprint. This phase is mandatory
    # even when ordinary deduplication is disabled.
    $fingerprintedCommunicationKeys = @{}
    foreach ($event in $eventArray) {
        $isCommunication =
            (ConvertTo-DedupIdentity ([string]$event.source)) -eq "feishu" -and
            (ConvertTo-DedupIdentity ([string]$event.artifactType)) -eq "communication"
        if (-not $isCommunication) {
            continue
        }
        $eventKey = ""
        if ($event.PSObject.Properties.Name -contains "eventKey") {
            $eventKey = ConvertTo-DedupIdentity ([string]$event.eventKey)
        }
        $fingerprint = ""
        if ($event.PSObject.Properties.Name -contains "eventFingerprint") {
            $fingerprint = ([string]$event.eventFingerprint).Trim().ToLowerInvariant()
        }
        if (-not [string]::IsNullOrWhiteSpace($eventKey) -and
            -not [string]::IsNullOrWhiteSpace($fingerprint)) {
            $fingerprintedCommunicationKeys[$eventKey] = $true
        }
    }

    $result = New-Object System.Collections.Generic.List[object]
    $groups = @{}
    $communicationGroups = @{}

    foreach ($event in $eventArray) {
        $eventKey = ""
        if ($event.PSObject.Properties.Name -contains "eventKey") {
            $eventKey = ConvertTo-DedupIdentity ([string]$event.eventKey)
        }
        if ([string]::IsNullOrWhiteSpace($eventKey)) {
            [void]$result.Add($event)
            continue
        }

        $isCommunication =
            (ConvertTo-DedupIdentity ([string]$event.source)) -eq "feishu" -and
            (ConvertTo-DedupIdentity ([string]$event.artifactType)) -eq "communication"

        if ($isCommunication -and $fingerprintedCommunicationKeys.ContainsKey($eventKey)) {
            if (-not $communicationGroups.ContainsKey($eventKey)) {
                $communicationGroups[$eventKey] = [pscustomobject]@{
                    variants = @{}
                    retained = New-Object System.Collections.Generic.List[object]
                }
            }
            $group = $communicationGroups[$eventKey]
            $fingerprint = ""
            if ($event.PSObject.Properties.Name -contains "eventFingerprint") {
                $fingerprint = ([string]$event.eventFingerprint).Trim().ToLowerInvariant()
            }
            $variantKey = "missing"
            if (-not [string]::IsNullOrWhiteSpace($fingerprint)) {
                $variantKey = "fingerprint:$fingerprint"
            }

            if ($group.variants.ContainsKey($variantKey)) {
                if ($Enabled) {
                    $matchingEvent = $group.variants[$variantKey]
                    $incomingCount = 1
                    if ($event.PSObject.Properties.Name -contains "duplicateCount") {
                        $incomingCount = [Math]::Max(1, [int]$event.duplicateCount)
                    }
                    $matchingEvent.duplicateCount = [Math]::Max(1, [int]$matchingEvent.duplicateCount) + $incomingCount
                    $forceReviewOnly =
                        ($matchingEvent.PSObject.Properties.Name -contains "reportDisposition" -and $matchingEvent.reportDisposition -eq "review_only") -or
                        ($event.PSObject.Properties.Name -contains "reportDisposition" -and $event.reportDisposition -eq "review_only") -or
                        $group.variants.Count -gt 1
                    if ($forceReviewOnly) {
                        $matchingEvent.include = $false
                        $matchingEvent.needsHumanReview = $true
                        if ($matchingEvent.PSObject.Properties.Name -contains "reportDisposition") {
                            $matchingEvent.reportDisposition = "review_only"
                        } else {
                            $matchingEvent | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                        }
                    } else {
                        $matchingEvent.include = [bool]($matchingEvent.include -or $event.include)
                        $matchingEvent.needsHumanReview = [bool]($matchingEvent.needsHumanReview -or $event.needsHumanReview)
                    }
                    $matchingEvent.related = [bool]($matchingEvent.related -or $event.related)
                    if ($null -ne $SourceStatus) {
                        $SourceStatus.duplicatesCollapsed += $incomingCount
                    }
                    continue
                }
                if ($group.variants.Count -gt 1) {
                    $event.include = $false
                    $event.needsHumanReview = $true
                    if ($event.PSObject.Properties.Name -contains "reportDisposition") {
                        $event.reportDisposition = "review_only"
                    } else {
                        $event | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                    }
                }
                [void]$group.retained.Add($event)
                [void]$result.Add($event)
                continue
            }

            if ($group.variants.Count -gt 0) {
                foreach ($candidate in $group.retained) {
                    $candidate.include = $false
                    $candidate.needsHumanReview = $true
                    if ($candidate.PSObject.Properties.Name -contains "reportDisposition") {
                        $candidate.reportDisposition = "review_only"
                    } else {
                        $candidate | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                    }
                }
                $event.include = $false
                $event.needsHumanReview = $true
                if ($event.PSObject.Properties.Name -contains "reportDisposition") {
                    $event.reportDisposition = "review_only"
                } else {
                    $event | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                }
                if ($null -ne $SourceStatus) {
                    $SourceStatus.dedupKeyCollisions++
                    if ($SourceStatus.PSObject.Properties.Name -contains "feishuCommunicationConflicts") {
                        $SourceStatus.feishuCommunicationConflicts++
                    }
                }
            }

            $group.variants[$variantKey] = $event
            [void]$group.retained.Add($event)
            [void]$result.Add($event)
            continue
        }

        if (-not $Enabled) {
            [void]$result.Add($event)
            continue
        }

        if (-not $groups.ContainsKey($eventKey)) {
            $groups[$eventKey] = New-Object System.Collections.Generic.List[object]
        }

        $matchingEvent = $null
        foreach ($candidate in $groups[$eventKey]) {
            $sameIdentity =
                (ConvertTo-DedupIdentity ([string]$candidate.source)) -eq (ConvertTo-DedupIdentity ([string]$event.source)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.actor)) -eq (ConvertTo-DedupIdentity ([string]$event.actor)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.category)) -eq (ConvertTo-DedupIdentity ([string]$event.category)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.artifactType)) -eq (ConvertTo-DedupIdentity ([string]$event.artifactType)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.title)) -eq (ConvertTo-DedupIdentity ([string]$event.title))
            if ($sameIdentity) {
                $matchingEvent = $candidate
                break
            }
        }

        if ($null -ne $matchingEvent) {
            $incomingCount = 1
            if ($event.PSObject.Properties.Name -contains "duplicateCount") {
                $incomingCount = [Math]::Max(1, [int]$event.duplicateCount)
            }
            $matchingEvent.duplicateCount = [Math]::Max(1, [int]$matchingEvent.duplicateCount) + $incomingCount
            $matchingEvent.include = [bool]($matchingEvent.include -or $event.include)
            $matchingEvent.needsHumanReview = [bool]($matchingEvent.needsHumanReview -or $event.needsHumanReview)
            $matchingEvent.related = [bool]($matchingEvent.related -or $event.related)
            if ($null -ne $SourceStatus) {
                $SourceStatus.duplicatesCollapsed += $incomingCount
            }
            continue
        }

        if ($groups[$eventKey].Count -gt 0) {
            foreach ($candidate in $groups[$eventKey]) {
                $candidate.needsHumanReview = $true
            }
            $event.needsHumanReview = $true
            if ($null -ne $SourceStatus) {
                $SourceStatus.dedupKeyCollisions++
            }
        }

        [void]$groups[$eventKey].Add($event)
        [void]$result.Add($event)
    }

    if ($null -ne $SourceStatus) {
        $SourceStatus.eventsAfterDedup = $result.Count
        if ($SourceStatus.PSObject.Properties.Name -contains "feishuCommunicationConflicts" -and
            $SourceStatus.feishuCommunicationConflicts -gt 0 -and
            $SourceStatus.feishuCommunicationStatus -eq "loaded") {
            $SourceStatus.feishuCommunicationStatus = "partial"
        }
    }
    return @($result.ToArray())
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

function Set-RelatedEvents {
    param([object[]]$Events)

    $referenceCorpora = [ordered]@{
        git = New-Object System.Collections.Generic.List[string]
        codex = New-Object System.Collections.Generic.List[string]
    }
    foreach ($event in @($Events)) {
        $sourceIdentity = ConvertTo-DedupIdentity ([string]$event.source)
        if ($referenceCorpora.Contains($sourceIdentity)) {
            [void]$referenceCorpora[$sourceIdentity].Add((Get-EventFilterText $event))
        }
    }

    $tokensBySource = @{}
    foreach ($sourceIdentity in @($referenceCorpora.Keys)) {
        $corpusText = $referenceCorpora[$sourceIdentity] -join "`n"
        $tokensBySource[$sourceIdentity] = @(Get-ProjectTokens $corpusText @() 12)
    }

    foreach ($event in @($Events)) {
        $eventSourceIdentity = ConvertTo-DedupIdentity ([string]$event.source)
        $text = Get-EventFilterText $event
        foreach ($referenceSourceIdentity in @($referenceCorpora.Keys)) {
            if ($eventSourceIdentity -eq $referenceSourceIdentity) {
                continue
            }
            foreach ($token in @($tokensBySource[$referenceSourceIdentity])) {
                if ($text.IndexOf($token, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $event.related = $true
                    break
                }
            }
            if ($event.related) {
                break
            }
        }
    }

    return @($Events)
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
$repositoryRoot = Split-Path -Parent $PSScriptRoot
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
} catch {
    if ($internDailyDraftDirectFileInvocation) {
        [Console]::Error.WriteLine("Intern daily draft generation failed.")
        exit 1
    }
    throw
}














