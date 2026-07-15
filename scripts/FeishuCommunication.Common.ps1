function Get-FeishuCommunicationLimits {
    return [pscustomobject]@{
        maxFileBytes = 1048576
        maxRecords = 200
        maxLineBytes = 4096
    }
}

function Get-FeishuCommunicationSchemaFields {
    return @(
        "schemaVersion",
        "recordId",
        "occurredAt",
        "counterpartyRole",
        "communicationType",
        "safeSummary",
        "outcome",
        "scope"
    )
}

function Get-FeishuCommunicationRoles {
    return @("mentor", "peer")
}

function Get-FeishuCommunicationTypes {
    return @(
        "technical_discussion",
        "collaboration",
        "requirement_confirmation",
        "conclusion_confirmation"
    )
}

function Get-FeishuCommunicationOutcomes {
    return @("discussed", "confirmed", "pending", "blocked")
}

function Get-FeishuCommunicationScopes {
    return @("engineering", "mixed", "private")
}

function ConvertTo-FeishuCanonicalPath {
    param([string]$Path)

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $pathRoot = [System.IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Length -gt $pathRoot.Length) {
        return $fullPath.TrimEnd('\', '/')
    }
    return $fullPath
}

function Get-FeishuJsonObjectShape {
    param([AllowNull()][string]$Json)

    $topLevelNames = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Json)) {
        return [pscustomobject]@{ valid = $false; topLevelNames = @() }
    }

    $stack = New-Object System.Collections.Generic.List[object]
    $inString = $false
    $escaped = $false
    $stringStart = -1
    $stringContainerDepth = 0

    for ($index = 0; $index -lt $Json.Length; $index++) {
        $character = $Json[$index]
        if ($inString) {
            if ($escaped) {
                $escaped = $false
                continue
            }
            if ($character -eq '\') {
                $escaped = $true
                continue
            }
            if ($character -ne '"') {
                continue
            }

            $rawString = $Json.Substring($stringStart, $index - $stringStart)
            $inString = $false
            $lookAhead = $index + 1
            while ($lookAhead -lt $Json.Length -and [char]::IsWhiteSpace($Json[$lookAhead])) {
                $lookAhead++
            }
            if ($lookAhead -lt $Json.Length -and $Json[$lookAhead] -eq ':' -and
                $stack.Count -gt 0 -and $stringContainerDepth -eq $stack.Count -and
                $stack[$stack.Count - 1].kind -eq "object") {
                if ($rawString.IndexOf('\') -ge 0 -or $stack[$stack.Count - 1].names.Contains($rawString)) {
                    return [pscustomobject]@{ valid = $false; topLevelNames = @() }
                }
                [void]$stack[$stack.Count - 1].names.Add($rawString)
                if ($stack.Count -eq 1) {
                    [void]$topLevelNames.Add($rawString)
                }
            }
            continue
        }

        switch ($character) {
            '"' {
                $inString = $true
                $escaped = $false
                $stringStart = $index + 1
                $stringContainerDepth = $stack.Count
            }
            '{' {
                [void]$stack.Add([pscustomobject]@{
                    kind = "object"
                    names = New-Object System.Collections.Generic.List[string]
                })
            }
            '[' {
                [void]$stack.Add([pscustomobject]@{ kind = "array"; names = $null })
            }
            '}' {
                if ($stack.Count -eq 0 -or $stack[$stack.Count - 1].kind -ne "object") {
                    return [pscustomobject]@{ valid = $false; topLevelNames = @() }
                }
                $stack.RemoveAt($stack.Count - 1)
            }
            ']' {
                if ($stack.Count -eq 0 -or $stack[$stack.Count - 1].kind -ne "array") {
                    return [pscustomobject]@{ valid = $false; topLevelNames = @() }
                }
                $stack.RemoveAt($stack.Count - 1)
            }
        }
    }

    if ($inString -or $escaped -or $stack.Count -ne 0) {
        return [pscustomobject]@{ valid = $false; topLevelNames = @() }
    }
    return [pscustomobject]@{ valid = $true; topLevelNames = @($topLevelNames.ToArray()) }
}

function Test-FeishuCommunicationJsonShape {
    param([AllowNull()][string]$Json)

    $shape = Get-FeishuJsonObjectShape $Json
    if (-not $shape.valid) {
        return $false
    }
    $expected = @(Get-FeishuCommunicationSchemaFields)
    $actual = @($shape.topLevelNames)
    if ($actual.Count -ne $expected.Count) {
        return $false
    }
    for ($index = 0; $index -lt $expected.Count; $index++) {
        if ($actual[$index] -cne $expected[$index]) {
            return $false
        }
    }
    return $true
}

function Read-FeishuStrictJsonFromStream {
    param([AllowNull()][System.IO.Stream]$Stream)

    try {
        if ($null -eq $Stream -or -not $Stream.CanRead) {
            return [pscustomobject]@{ valid = $false; value = $null }
        }
        if ($Stream.CanSeek) {
            [void]$Stream.Seek(0, [System.IO.SeekOrigin]::Begin)
        }

        $memory = New-Object System.IO.MemoryStream
        try {
            $buffer = New-Object byte[] 8192
            while ($true) {
                $read = $Stream.Read($buffer, 0, $buffer.Length)
                if ($read -le 0) {
                    break
                }
                $memory.Write($buffer, 0, $read)
            }
            $bytes = $memory.ToArray()
        } finally {
            $memory.Dispose()
        }

        $text = ConvertFrom-FeishuUtf8Bytes $bytes
        $shape = Get-FeishuJsonObjectShape $text
        if (-not $shape.valid) {
            return [pscustomobject]@{ valid = $false; value = $null }
        }
        $value = $text | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $value -or -not ($value -is [pscustomobject])) {
            return [pscustomobject]@{ valid = $false; value = $null }
        }
        return [pscustomobject]@{ valid = $true; value = $value }
    } catch {
        return [pscustomobject]@{ valid = $false; value = $null }
    }
}

function Read-FeishuStrictJsonFile {
    param([string]$Path)

    $stream = $null
    try {
        $stream = [System.IO.File]::Open(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::Read
        )
        return Read-FeishuStrictJsonFromStream $stream
    } catch {
        return [pscustomobject]@{ valid = $false; value = $null }
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function ConvertTo-FeishuNfcText {
    param([AllowNull()][string]$Text)

    if ($null -eq $Text) {
        return ""
    }
    return $Text.Normalize([System.Text.NormalizationForm]::FormC)
}

function Test-FeishuForbiddenControlCharacter {
    param([AllowNull()][string]$Text)

    if ($null -eq $Text) {
        return $false
    }

    foreach ($character in $Text.ToCharArray()) {
        $value = [int][char]$character
        if (($value -ge 0 -and $value -le 31) -or
            ($value -ge 127 -and $value -le 159) -or
            $value -in @(0x061C, 0x200E, 0x200F, 0x2028, 0x2029, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF)) {
            return $true
        }
    }
    return $false
}

function Test-FeishuSafeSummary {
    param([AllowNull()][string]$Text)

    if ($null -eq $Text) {
        return [pscustomobject]@{ status = "invalid"; category = ""; value = "" }
    }
    try {
        $normalized = ConvertTo-FeishuNfcText ($Text.Trim())
    } catch {
        return [pscustomobject]@{ status = "invalid"; category = ""; value = "" }
    }
    if ($normalized.Length -lt 1 -or $normalized.Length -gt 200 -or
        $normalized -match '[\r\n]' -or
        (Test-FeishuForbiddenControlCharacter $normalized)) {
        return [pscustomobject]@{ status = "invalid"; category = ""; value = "" }
    }
    $category = Get-FeishuSensitiveCategory $normalized
    if (-not [string]::IsNullOrWhiteSpace($category)) {
        return [pscustomobject]@{ status = "sensitive"; category = $category; value = "" }
    }
    return [pscustomobject]@{ status = "valid"; category = ""; value = $normalized }
}

function Test-FeishuPathLikeText {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $false
    }

    # These are deliberately ASCII boundaries. .NET treats CJK characters as
    # word characters, so Unicode word-boundary constructs would miss a path
    # immediately next to Chinese prose. A drive, UNC, or device prefix is sensitive no matter
    # which non-ASCII punctuation or prose surrounds it.
    $drivePathPattern = '(?<![A-Za-z0-9])[A-Za-z]:(?:[\\/]|[^\s:，。；;])[^\r\n]*'
    $uncPathPattern = '(?:(?<![\\])\\\\|(?<![:/])//)[^\r\n]+'
    if ($Text -match $drivePathPattern -or $Text -match $uncPathPattern) {
        return $true
    }

    # Relative paths must have an auditable shape: either an explicit dot-relative
    # prefix with at least one path component, or one or more directory segments
    # followed by a filename extension. This intentionally does not treat every
    # slash as a path (for example, "Git/Codex", "HTTP/2", and ratios remain text).
    # The lookarounds exclude only ASCII path-token characters. CJK text,
    # full-width brackets, quotes, and backticks are therefore valid wrappers.
    $explicitDotRelativePattern = '(?<![A-Za-z0-9])\.\.?[\\/][^\\/\r\n:<>|?*]+(?:[\\/][^\\/\r\n:<>|?*]+)*(?![A-Za-z0-9])'
    $relativeFilePathPattern = '(?<![A-Za-z0-9])(?:[^\\/\r\n:<>|?*]+[\\/])+[^\\/\r\n:<>|?*]+\.[A-Za-z][A-Za-z0-9]{0,15}(?![A-Za-z0-9])'
    if ($Text -match $explicitDotRelativePattern -or $Text -match $relativeFilePathPattern) {
        return $true
    }
    return $false
}

function Get-FeishuSensitiveCategory {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    if (Test-FeishuPathLikeText $Text) {
        return "local_path"
    }
    $urlPattern = '(?<![A-Za-z0-9])(?:[A-Za-z][A-Za-z0-9+.-]*://[^\s"''`()\[\]{}<>《》【】（）]+|(?i:www)\.[A-Za-z0-9.-]+(?:/[^\s"''`()\[\]{}<>《》【】（）]*)?)'
    if ($Text -match $urlPattern) {
        return "url"
    }
    $emailPattern = '(?<![A-Za-z0-9])[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}(?![A-Za-z0-9])'
    if ($Text -match $emailPattern) {
        return "email"
    }
    if ($Text -match '(?<!\d)(?:\+?86[-\s]?)?1[3-9]\d[-\s]?\d{4}[-\s]?\d{4}(?!\d)') {
        return "phone"
    }
    $authorizationBearerPattern = '(?<![A-Za-z0-9])(?i:Authorization)[ \t]*:[ \t]*(?i:Bearer)[ \t]+\S+'
    $standaloneBearerPattern = '(?<![A-Za-z0-9])(?i:Bearer)[ \t]+[A-Za-z0-9._~+/=\-]{8,}(?![A-Za-z0-9])'
    $jwtPattern = '(?<![A-Za-z0-9])[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?![A-Za-z0-9])'
    $credentialAssignmentPattern = '(?<![A-Za-z0-9])["'']?(?i:tenant[_-]?access[_-]?token|user[_-]?access[_-]?token|refresh[_-]?token|access[_-]?token|client[_-]?secret|app[_-]?secret|jwt|token|password|passwd|secret|api[_ -]?key)["'']?[ \t]*[:=][ \t]*(?:"[^"\r\n]+"|''[^''\r\n]+''|[^\s"'',，。；;!?！？)\]】}]+)'
    if ($Text -match $authorizationBearerPattern -or
        $Text -match $standaloneBearerPattern -or
        $Text -match $jwtPattern -or
        $Text -match $credentialAssignmentPattern) {
        return "credential"
    }
    $messageIdPattern = '(?<![A-Za-z0-9])(?i:om|oc|ou|on|chat|msg)_[A-Za-z0-9]{8,}(?![A-Za-z0-9])'
    $messageIdAssignmentPattern = '(?<![A-Za-z0-9])["'']?(?i:message[_ -]?id)["'']?[ \t]*[:=][ \t]*\S+'
    if ($Text -match $messageIdPattern -or $Text -match $messageIdAssignmentPattern) {
        return "message_id"
    }
    $mentionPattern = '(?<![A-Za-z0-9@])@[^\s@，。；;:!?！？"''`()\[\]{}<>《》【】（）]+'
    if ($Text -match $mentionPattern) {
        return "mention"
    }
    if ($Text -match '(?:欧阳|司马|上官|诸葛|[赵钱孙李周吴郑王冯陈褚卫蒋沈韩杨朱秦尤许何吕施张孔曹严华金魏陶姜戚谢邹喻柏水窦章云苏潘葛奚范彭郎鲁韦昌马苗凤方俞任袁柳鲍史唐费廉岑薛雷贺倪汤滕殷罗毕郝邬安常乐于时傅皮卞齐康伍余元卜顾孟平黄穆萧尹姚邵汪祁毛禹狄米贝明臧计伏成戴谈宋茅庞熊纪舒屈项祝董梁杜阮蓝闵席季麻强贾路娄江童颜郭梅盛林刁钟徐邱骆高夏蔡田樊胡凌霍虞万支柯管卢莫房裘缪解应宗丁宣邓郁单杭洪包诸左石崔吉龚程邢裴陆荣翁荀羊甄曲封靳段富巫乌焦巴牧山谷车侯全班秋仲伊宫宁仇栾甘厉祖武符刘景詹束龙叶黎乔闻党翟谭贡劳姬申冉雍桑桂牛通边燕温庄晏柴瞿阎连习艾鱼容向古易慎廖耿满弘匡国文寇广东利蔚越隆师聂晁辛阚简饶曾沙鞠关相查红游权])[\p{IsCJKUnifiedIdeographs}]{0,2}(?:老师|同学)') {
        return "personal_name"
    }
    return ""
}

function ConvertTo-FeishuPrivacySafeDisplayText {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "人工补充研发记录"
    }

    # A filename can itself contain a person or group name, and path boundaries
    # in free-form prose are ambiguous. Once a Windows or UNC path prefix is
    # present, fail closed to a fixed display line instead of retaining a suffix.
    if (Test-FeishuPathLikeText $Text) {
        return "人工补充研发记录（本地路径已隐藏）"
    }
    $display = [regex]::Replace($Text, '\s+', ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($display)) {
        return "人工补充研发记录（本地路径已隐藏）"
    }
    return $display
}

function Test-FeishuCompletionClaim {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $false
    }
    $chinesePatterns = @(
        '(?:测试|功能|功能实现|接口|接口调整|接口已调整|接口修改|构建|部署|开发|实现)完成(?!率|统计|口径|条件|定义|状态|字段|时长|指标)',
        '(?:接口调整|部署|功能实现|功能开发|开发)完毕(?!率|统计|口径|条件|定义|状态|字段|时长|指标)',
        '(?:接口改好了|已成功部署)(?!率|统计|口径|条件|定义|状态|字段|时长|指标)',
        '(?:测试均已通过|测试结果通过|测试已通过|测试通过|已通过测试|全部通过)(?!率|统计|口径|条件|定义|状态|字段|时长|指标)',
        '(?:功能已经上线|已上线|已发布)',
        '(?:代码改完了|代码完成|代码已实现)',
        '(?:修复好了|已修复|修复完成)',
        '(?:已完成|完成了|任务完成|通过验收|验收通过|交付完成|已交付|执行成功|构建成功|部署成功)(?!率|统计|口径|条件|定义|状态|字段|时长|指标)',
        '完成(?:接口|代码|功能|模块|调整|开发|实现|修复|测试|部署|交付)',
        '(?:接口|代码|功能|模块).{0,8}(?:已经|已)(?:改好|实现|完成|修复)'
    )
    foreach ($pattern in $chinesePatterns) {
        if ($Text -match $pattern) {
            return $true
        }
    }
    return [bool](
        $Text -match '(?i)(?<![A-Z0-9_])(?:the[ \t]+)?feature(?:[ \t]+is)?[ \t]+complete(?![A-Z0-9_])' -or
        $Text -match '(?i)(?<![A-Z0-9_])implementation(?:[ \t]+is)?[ \t]+(?:complete|completed)(?![A-Z0-9_])' -or
        $Text -match '(?i)(?<![A-Z0-9_])tests?[ \t]+(?:complete|completed|pass|passed)(?![A-Z0-9_])' -or
        $Text -match '(?i)(?<![A-Z0-9_])(?:completed|finished|done|passed|fixed|released|deployed|delivered|shipped|succeeded|successful|implemented)(?![A-Z0-9_])' -or
        $Text -match '(?i)(?<![A-Z0-9_])deployment[ \t]+(?:complete|completed)(?![A-Z0-9_])'
    )
}

function Test-FeishuAmbiguousClaim {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $false
    }
    $chinesePatterns = @(
        '(?:仍需|还需|需要|需)(?:进一步)?(?:确认|验证|复核|测试)',
        '(?:尚未|暂未|未|还没)(?:验证|确认|测试)',
        '(?:建议进一步|无法)(?:确认|验证|复核|测试)',
        '(?:结论|结果)(?:待(?:复核|确认|验证)|不明)',
        '(?:大概|预计)需要(?:调整|修改|确认|验证|复核|测试)',
        '后续(?:需要)?(?:确认|验证|复核|测试)',
        '测试是否(?:通过|完成|成功)',
        '待测(?:接口|功能|行为|结果)?',
        '待(?:确认|验证|复核)',
        '疑似(?:存在|出现|有)?(?:问题|异常|故障)?',
        '(?:不确定(?!性|指标|字段|定义|统计|口径)|也许|或许|似乎|推测)',
        '可能(?:需要|调整|修改|存在|出现|有|无法|尚未|未能|会)',
        '应该(?:需要|调整|修改|确认|验证|复核|测试)'
    )
    foreach ($pattern in $chinesePatterns) {
        if ($Text -match $pattern) {
            return $true
        }
    }
    return [bool](
        $Text -match '(?i)(?<![A-Z0-9_])(?:maybe|might|possibly|uncertain|unclear|appears|seems|probably)(?![A-Z0-9_])' -or
        $Text -match '(?i)(?<![A-Z0-9_])(?:pending[ \t]+confirmation|to[ \t]+be[ \t]+confirmed)(?![A-Z0-9_])'
    )
}

function Get-FeishuCommunicationDisposition {
    param(
        [string]$Scope,
        [string]$SafeSummary
    )

    if ($Scope -ne "engineering" -or
        (Test-FeishuCompletionClaim $SafeSummary) -or
        (Test-FeishuAmbiguousClaim $SafeSummary)) {
        return "review_only"
    }
    return "communication"
}

function Test-FeishuPathWithin {
    param(
        [string]$Candidate,
        [string]$Root
    )

    if ([string]::IsNullOrWhiteSpace($Candidate) -or [string]::IsNullOrWhiteSpace($Root)) {
        return $false
    }

    try {
        $candidateFull = ConvertTo-FeishuCanonicalPath $Candidate
        $rootFull = ConvertTo-FeishuCanonicalPath $Root
    } catch {
        return $false
    }

    if ($candidateFull.Equals($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }
    $prefix = $rootFull
    if (-not $prefix.EndsWith([string][System.IO.Path]::DirectorySeparatorChar) -and
        -not $prefix.EndsWith([string][System.IO.Path]::AltDirectorySeparatorChar)) {
        $prefix += [System.IO.Path]::DirectorySeparatorChar
    }
    return $candidateFull.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-FeishuExistingPathSafety {
    param(
        [string]$Path,
        [bool]$RejectGitAncestor = $true,
        [bool]$RejectHardLink = $false
    )

    try {
        $fullPath = ConvertTo-FeishuCanonicalPath $Path
        $root = [System.IO.Path]::GetPathRoot($fullPath)
    } catch {
        return [pscustomobject]@{ valid = $false; reason = "invalid"; exists = $false; isContainer = $false }
    }
    if ([string]::IsNullOrWhiteSpace($root)) {
        return [pscustomobject]@{ valid = $false; reason = "invalid"; exists = $false; isContainer = $false }
    }

    # Build the chain lexically. A child is never handed to the filesystem until
    # its parent has been confirmed to exist, be a directory, and not be reparse-backed.
    $chain = New-Object System.Collections.Generic.List[string]
    [void]$chain.Add($root)
    $current = $root
    $tail = $fullPath.Substring($root.Length)
    foreach ($segment in @($tail -split '[\\/]')) {
        if ([string]::IsNullOrEmpty($segment)) {
            continue
        }
        $current = [System.IO.Path]::Combine($current, $segment)
        [void]$chain.Add($current)
    }

    for ($index = 0; $index -lt $chain.Count; $index++) {
        $current = $chain[$index]
        $isLeaf = ($index -eq ($chain.Count - 1))
        try {
            $exists = [bool](Test-Path -LiteralPath $current)
        } catch {
            return [pscustomobject]@{ valid = $false; reason = "path_access"; exists = $false; isContainer = $false }
        }
        if (-not $exists) {
            if ($isLeaf) {
                return [pscustomobject]@{ valid = $true; reason = ""; exists = $false; isContainer = $false }
            }
            return [pscustomobject]@{ valid = $false; reason = "missing_ancestor"; exists = $false; isContainer = $false }
        }

        try {
            $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
        } catch {
            return [pscustomobject]@{ valid = $false; reason = "path_access"; exists = $false; isContainer = $false }
        }
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            return [pscustomobject]@{ valid = $false; reason = "reparse_point"; exists = $false; isContainer = $false }
        }
        if (-not $isLeaf -and -not $item.PSIsContainer) {
            return [pscustomobject]@{ valid = $false; reason = "not_directory_ancestor"; exists = $false; isContainer = $false }
        }
        if ($RejectHardLink -and -not $item.PSIsContainer) {
            $linkTypeProperty = $item.PSObject.Properties["LinkType"]
            if ($null -eq $linkTypeProperty) {
                return [pscustomobject]@{ valid = $false; reason = "link_metadata"; exists = $true; isContainer = $false }
            }
            if ([string]::Equals(
                [string]$linkTypeProperty.Value,
                "HardLink",
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
                return [pscustomobject]@{ valid = $false; reason = "hard_link"; exists = $true; isContainer = $false }
            }
        }
        if ($RejectGitAncestor -and $item.PSIsContainer) {
            $gitMarker = [System.IO.Path]::Combine($current, ".git")
            try {
                if (Test-Path -LiteralPath $gitMarker) {
                    return [pscustomobject]@{ valid = $false; reason = "git_ancestor"; exists = $true; isContainer = $true }
                }
            } catch {
                return [pscustomobject]@{ valid = $false; reason = "path_access"; exists = $true; isContainer = $true }
            }
        }

        if ($isLeaf) {
            return [pscustomobject]@{ valid = $true; reason = ""; exists = $true; isContainer = [bool]$item.PSIsContainer }
        }
    }

    return [pscustomobject]@{ valid = $false; reason = "invalid"; exists = $false; isContainer = $false }
}

function Get-FeishuConfiguredRepositoryPath {
    param([AllowNull()][object]$Repository)

    if ($null -eq $Repository) {
        return ""
    }
    if ($Repository -is [string]) {
        return [string]$Repository
    }
    foreach ($name in @("path", "repositoryPath", "repo", "fullName")) {
        $property = $Repository.PSObject.Properties[$name]
        if ($null -ne $property -and $property.Value -is [string] -and
            -not [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            return [string]$property.Value
        }
    }
    return ""
}

function Test-FeishuLocalDriveAbsolutePathShape {
    param([AllowNull()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path) -or
        $Path -match '[\r\n\x00]' -or
        $Path -match '%[^%\r\n]+%' -or
        $Path -match '(?i)\$(?:env:[A-Z_][A-Z0-9_]*|\{[^}\r\n]+\}|\([^\r\n]*\)|[A-Z_][A-Z0-9_:]*)') {
        return $false
    }

    # Requiring a drive letter and separator rejects UNC (including slash-form),
    # device paths, root-relative paths, drive-relative paths, and ordinary
    # relative paths without asking the file system to resolve any of them.
    if ($Path -notmatch '^[A-Za-z]:[\\/]') {
        return $false
    }
    if (-not [System.IO.Path]::IsPathRooted($Path)) {
        return $false
    }

    # DOS device names remain devices even below a drive-qualified directory
    # and even when a filename extension is appended. Reject them, alternate
    # data-stream syntax, and Win32-normalized trailing dot/space segments before
    # any call that could touch the filesystem.
    $tail = $Path.Substring(3)
    foreach ($segment in @($tail -split '[\\/]')) {
        if ([string]::IsNullOrEmpty($segment)) {
            continue
        }
        $trimmedSegment = $segment.TrimEnd([char[]]@([char]32, [char]46))
        if ($trimmedSegment -cne $segment -or
            $segment -match '[<>:"|?*]' -or
            $trimmedSegment -match '(?i)^(?:CON|PRN|AUX|NUL|CLOCK\$|CONIN\$|CONOUT\$|COM(?:[1-9]|[¹²³])|LPT(?:[1-9]|[¹²³]))(?:\..*)?$') {
            return $false
        }
    }
    return $true
}

function Get-FeishuLocalDriveType {
    param([string]$DriveRoot)

    $driveInfo = New-Object System.IO.DriveInfo -ArgumentList $DriveRoot
    return $driveInfo.DriveType
}

function Test-FeishuAllowedLocalDrive {
    param([AllowNull()][string]$Path)

    if (-not (Test-FeishuLocalDriveAbsolutePathShape $Path)) {
        return $false
    }

    try {
        $driveRoot = [System.IO.Path]::GetPathRoot($Path)
        $driveTypeValues = @(Get-FeishuLocalDriveType $driveRoot)
    } catch {
        return $false
    }
    if ($driveTypeValues.Count -ne 1 -or
        -not ($driveTypeValues[0] -is [System.IO.DriveType])) {
        return $false
    }

    $driveType = [System.IO.DriveType]$driveTypeValues[0]
    return [bool](
        $driveType -eq [System.IO.DriveType]::Fixed -or
        $driveType -eq [System.IO.DriveType]::Removable -or
        $driveType -eq [System.IO.DriveType]::Ram
    )
}

function Resolve-FeishuLocalConfigPath {
    param([AllowNull()][string]$PathValue)

    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return [pscustomobject]@{ valid = $false; reason = "empty"; path = "" }
    }

    $expanded = [System.Environment]::ExpandEnvironmentVariables($PathValue)
    try {
        # GetFullPath is lexical here. It preserves normal relative ConfigPath
        # support without asking a provider or filesystem to resolve the input.
        $fullPath = [System.IO.Path]::GetFullPath($expanded)
        $pathRoot = [System.IO.Path]::GetPathRoot($fullPath)
        if ($fullPath.Length -gt $pathRoot.Length) {
            $fullPath = $fullPath.TrimEnd('\', '/')
        }
    } catch {
        return [pscustomobject]@{ valid = $false; reason = "invalid"; path = "" }
    }

    if (-not (Test-FeishuLocalDriveAbsolutePathShape $fullPath)) {
        return [pscustomobject]@{ valid = $false; reason = "invalid_shape"; path = "" }
    }
    if (-not (Test-FeishuAllowedLocalDrive $fullPath)) {
        return [pscustomobject]@{ valid = $false; reason = "drive_type"; path = "" }
    }

    try {
        # Config files are allowed inside an ordinary Git worktree. Reparse and
        # HardLink identity are checked from the drive root to the file.
        $safety = Test-FeishuExistingPathSafety `
            -Path $fullPath `
            -RejectGitAncestor $false `
            -RejectHardLink $true
    } catch {
        return [pscustomobject]@{ valid = $false; reason = "path_access"; path = "" }
    }
    if (-not $safety.valid) {
        return [pscustomobject]@{ valid = $false; reason = $safety.reason; path = "" }
    }
    if (-not $safety.exists -or $safety.isContainer) {
        return [pscustomobject]@{ valid = $false; reason = "not_file"; path = "" }
    }

    return [pscustomobject]@{ valid = $true; reason = ""; path = $fullPath }
}

function Open-FeishuLocalConfigReadStream {
    param([string]$ConfigPath)

    return [System.IO.File]::Open(
        $ConfigPath,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::Read
    )
}

function Read-FeishuLocalConfig {
    param([AllowNull()][string]$PathValue)

    $resolved = Resolve-FeishuLocalConfigPath $PathValue
    if (-not $resolved.valid) {
        return [pscustomobject]@{ valid = $false; value = $null }
    }

    $stream = $null
    try {
        $stream = Open-FeishuLocalConfigReadStream $resolved.path
        $postOpenSafety = Test-FeishuExistingPathSafety `
            -Path $resolved.path `
            -RejectGitAncestor $false `
            -RejectHardLink $true
        if (-not $postOpenSafety.valid -or -not $postOpenSafety.exists -or $postOpenSafety.isContainer) {
            return [pscustomobject]@{ valid = $false; value = $null }
        }

        $configRead = Read-FeishuStrictJsonFromStream $stream
        if (-not $configRead.valid) {
            return [pscustomobject]@{ valid = $false; value = $null }
        }
        return [pscustomobject]@{ valid = $true; value = $configRead.value }
    } catch {
        return [pscustomobject]@{ valid = $false; value = $null }
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function Resolve-FeishuRecordsDirectory {
    param(
        [string]$PathValue,
        [object]$Config,
        [string]$RepositoryRoot
    )

    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return [pscustomobject]@{ valid = $false; reason = "empty"; path = "" }
    }

    $expanded = [System.Environment]::ExpandEnvironmentVariables($PathValue)
    if (-not (Test-FeishuLocalDriveAbsolutePathShape $expanded)) {
        return [pscustomobject]@{ valid = $false; reason = "invalid_shape"; path = "" }
    }

    try {
        $fullPath = ConvertTo-FeishuCanonicalPath $expanded
    } catch {
        return [pscustomobject]@{ valid = $false; reason = "invalid"; path = "" }
    }

    if (-not (Test-FeishuAllowedLocalDrive $fullPath)) {
        return [pscustomobject]@{ valid = $false; reason = "drive_type"; path = "" }
    }

    $blockedRoots = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($RepositoryRoot)) {
        [void]$blockedRoots.Add($RepositoryRoot)
    }

    $codexHomes = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($env:CODEX_HOME)) {
        [void]$codexHomes.Add($env:CODEX_HOME)
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        [void]$codexHomes.Add((Join-Path $env:USERPROFILE ".codex"))
    }
    foreach ($codexHome in $codexHomes) {
        [void]$blockedRoots.Add((Join-Path $codexHome "skills\intern-skill"))
    }

    if ($null -ne $Config) {
        $repositoriesProperty = $Config.PSObject.Properties["gitRepositories"]
        if ($null -ne $repositoriesProperty -and $null -ne $repositoriesProperty.Value) {
            foreach ($repository in @($repositoriesProperty.Value)) {
                $repositoryPath = Get-FeishuConfiguredRepositoryPath $repository
                if ([string]::IsNullOrWhiteSpace($repositoryPath)) {
                    continue
                }
                $repositoryExpanded = [System.Environment]::ExpandEnvironmentVariables($repositoryPath)
                try {
                    [void]$blockedRoots.Add((ConvertTo-FeishuCanonicalPath $repositoryExpanded))
                } catch {
                }
            }
        }
    }

    foreach ($root in $blockedRoots) {
        if (Test-FeishuPathWithin $fullPath $root) {
            return [pscustomobject]@{ valid = $false; reason = "blocked_root"; path = "" }
        }
    }

    try {
        $safety = Test-FeishuExistingPathSafety $fullPath
    } catch {
        return [pscustomobject]@{ valid = $false; reason = "path_access"; path = "" }
    }
    if (-not $safety.valid -and $safety.reason -ne "missing_ancestor") {
        return [pscustomobject]@{ valid = $false; reason = $safety.reason; path = "" }
    }

    if ($safety.valid -and $safety.exists) {
        try {
            if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
                return [pscustomobject]@{ valid = $false; reason = "not_directory"; path = "" }
            }
        } catch {
            return [pscustomobject]@{ valid = $false; reason = "path_access"; path = "" }
        }
        if (-not $safety.isContainer) {
            return [pscustomobject]@{ valid = $false; reason = "not_directory"; path = "" }
        }
    }

    return [pscustomobject]@{
        valid = $true
        reason = ""
        path = $fullPath
        exists = [bool]($safety.valid -and $safety.exists -and $safety.isContainer)
    }
}

function Resolve-FeishuTimeZone {
    param([AllowNull()][object]$TimeZoneValue)

    $timeZoneId = "Asia/Shanghai"
    if ($null -ne $TimeZoneValue) {
        if (-not ($TimeZoneValue -is [string]) -or [string]::IsNullOrWhiteSpace([string]$TimeZoneValue)) {
            return [pscustomobject]@{ valid = $false; timeZone = $null; id = "" }
        }
        $timeZoneId = ([string]$TimeZoneValue).Trim()
    }

    $candidateIds = @($timeZoneId)
    if ($timeZoneId -eq "Asia/Shanghai") {
        $candidateIds = @("China Standard Time", "Asia/Shanghai")
    }

    foreach ($candidateId in $candidateIds) {
        try {
            $zone = [System.TimeZoneInfo]::FindSystemTimeZoneById($candidateId)
            return [pscustomobject]@{ valid = $true; timeZone = $zone; id = $timeZoneId }
        } catch {
        }
    }
    return [pscustomobject]@{ valid = $false; timeZone = $null; id = "" }
}

function Get-FeishuCommunicationSettings {
    param(
        [object]$Config,
        [string]$RepositoryRoot
    )

    if ($null -eq $Config) {
        return [pscustomobject]@{ status = "misconfigured"; enabled = $false; recordsDirectory = ""; timeZone = $null }
    }

    $nodeProperty = $Config.PSObject.Properties["feishuCommunication"]
    if ($null -eq $nodeProperty -or $null -eq $nodeProperty.Value) {
        return [pscustomobject]@{ status = "disabled"; enabled = $false; recordsDirectory = ""; timeZone = $null }
    }
    $node = $nodeProperty.Value
    $enabledProperty = $node.PSObject.Properties["enabled"]
    if ($null -eq $enabledProperty) {
        return [pscustomobject]@{ status = "disabled"; enabled = $false; recordsDirectory = ""; timeZone = $null }
    }
    if ($null -eq $enabledProperty.Value) {
        return [pscustomobject]@{ status = "misconfigured"; enabled = $false; recordsDirectory = ""; timeZone = $null }
    }
    if (-not ($enabledProperty.Value -is [bool])) {
        return [pscustomobject]@{ status = "misconfigured"; enabled = $false; recordsDirectory = ""; timeZone = $null }
    }
    if (-not [bool]$enabledProperty.Value) {
        return [pscustomobject]@{ status = "disabled"; enabled = $false; recordsDirectory = ""; timeZone = $null }
    }

    $recordsProperty = $node.PSObject.Properties["recordsDirectory"]
    if ($null -eq $recordsProperty -or -not ($recordsProperty.Value -is [string]) -or
        [string]::IsNullOrWhiteSpace([string]$recordsProperty.Value)) {
        return [pscustomobject]@{ status = "misconfigured"; enabled = $true; recordsDirectory = ""; timeZone = $null }
    }

    $timeZoneValue = $null
    $timeZoneProperty = $Config.PSObject.Properties["timezone"]
    if ($null -ne $timeZoneProperty) {
        if ($null -eq $timeZoneProperty.Value) {
            return [pscustomobject]@{ status = "misconfigured"; enabled = $true; recordsDirectory = ""; timeZone = $null }
        }
        $timeZoneValue = $timeZoneProperty.Value
    }
    $timeZoneResult = Resolve-FeishuTimeZone $timeZoneValue
    if (-not $timeZoneResult.valid) {
        return [pscustomobject]@{ status = "misconfigured"; enabled = $true; recordsDirectory = ""; timeZone = $null }
    }

    $directoryResult = Resolve-FeishuRecordsDirectory ([string]$recordsProperty.Value) $Config $RepositoryRoot
    if (-not $directoryResult.valid) {
        return [pscustomobject]@{ status = "misconfigured"; enabled = $true; recordsDirectory = ""; timeZone = $null }
    }
    if (-not $directoryResult.exists) {
        return [pscustomobject]@{ status = "missing_input"; enabled = $true; recordsDirectory = ""; timeZone = $null }
    }

    return [pscustomobject]@{
        status = "configured"
        enabled = $true
        recordsDirectory = $directoryResult.path
        timeZone = $timeZoneResult.timeZone
        timeZoneId = $timeZoneResult.id
    }
}

function Get-FeishuRecordPath {
    param(
        [string]$RecordsDirectory,
        [string]$LocalDate
    )

    if ($LocalDate -notmatch '^\d{4}-\d{2}-\d{2}$') {
        throw "Invalid communication record date."
    }
    return Join-Path $RecordsDirectory ("feishu-communication-{0}.private.jsonl" -f $LocalDate)
}

function Open-FeishuCommunicationReadStream {
    param([string]$RecordPath)

    return [System.IO.File]::Open(
        $RecordPath,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::Read
    )
}

function Read-FeishuCommunicationBytesFromStream {
    param([AllowNull()][System.IO.Stream]$Stream)

    $limits = Get-FeishuCommunicationLimits
    try {
        if ($null -eq $Stream -or -not $Stream.CanRead) {
            return [pscustomobject]@{ valid = $false; code = "read"; bytes = $null }
        }
        if ($Stream.Length -gt $limits.maxFileBytes) {
            return [pscustomobject]@{ valid = $false; code = "file_boundary"; bytes = $null }
        }

        $length = [int]$Stream.Length
        $bytes = New-Object byte[] $length
        [void]$Stream.Seek(0, [System.IO.SeekOrigin]::Begin)
        $offset = 0
        while ($offset -lt $length) {
            $read = $Stream.Read($bytes, $offset, $length - $offset)
            if ($read -le 0) {
                return [pscustomobject]@{ valid = $false; code = "read"; bytes = $null }
            }
            $offset += $read
        }
        return [pscustomobject]@{ valid = $true; code = ""; bytes = $bytes }
    } catch {
        return [pscustomobject]@{ valid = $false; code = "read"; bytes = $null }
    }
}

function Test-FeishuRecordTargetSafety {
    param(
        [string]$RecordPath,
        [string]$RecordsDirectory,
        [bool]$RequireExistingFile = $false
    )

    if (-not (Test-FeishuPathWithin $RecordPath $RecordsDirectory)) {
        return $false
    }
    try {
        $safety = Test-FeishuExistingPathSafety `
            -Path $RecordPath `
            -RejectGitAncestor $true `
            -RejectHardLink $true
        if (-not $safety.valid) {
            return $false
        }
        if ($RequireExistingFile -and (-not $safety.exists -or $safety.isContainer)) {
            return $false
        }
        return $true
    } catch {
        return $false
    }
}

function Test-FeishuCommunicationRecord {
    param([AllowNull()][object]$Record)

    if ($null -eq $Record) {
        return [pscustomobject]@{ valid = $false; reason = "null"; normalizedSummary = ""; occurredAt = $null }
    }

    $schemaFields = @(Get-FeishuCommunicationSchemaFields)
    $actualFields = @($Record.PSObject.Properties.Name)
    if ($actualFields.Count -ne $schemaFields.Count) {
        return [pscustomobject]@{ valid = $false; reason = "fields"; normalizedSummary = ""; occurredAt = $null }
    }
    for ($index = 0; $index -lt $schemaFields.Count; $index++) {
        if ($actualFields[$index] -cne $schemaFields[$index]) {
            return [pscustomobject]@{ valid = $false; reason = "fields"; normalizedSummary = ""; occurredAt = $null }
        }
    }

    if (-not ($Record.schemaVersion -is [int]) -or [int]$Record.schemaVersion -ne 1) {
        return [pscustomobject]@{ valid = $false; reason = "schema"; normalizedSummary = ""; occurredAt = $null }
    }
    foreach ($field in $schemaFields[1..7]) {
        if (-not ($Record.$field -is [string])) {
            return [pscustomobject]@{ valid = $false; reason = "type"; normalizedSummary = ""; occurredAt = $null }
        }
    }
    if ([string]$Record.recordId -cnotmatch '^fc-[0-9a-f]{32}$') {
        return [pscustomobject]@{ valid = $false; reason = "record_id"; normalizedSummary = ""; occurredAt = $null }
    }
    if (@(Get-FeishuCommunicationRoles) -cnotcontains [string]$Record.counterpartyRole -or
        @(Get-FeishuCommunicationTypes) -cnotcontains [string]$Record.communicationType -or
        @(Get-FeishuCommunicationOutcomes) -cnotcontains [string]$Record.outcome -or
        @(Get-FeishuCommunicationScopes) -cnotcontains [string]$Record.scope) {
        return [pscustomobject]@{ valid = $false; reason = "enum"; normalizedSummary = ""; occurredAt = $null }
    }

    $occurredAtText = [string]$Record.occurredAt
    if ($occurredAtText -cne $occurredAtText.Trim()) {
        return [pscustomobject]@{ valid = $false; reason = "time"; normalizedSummary = ""; occurredAt = $null }
    }
    if ($occurredAtText -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,7})?(?:Z|[+-]\d{2}:\d{2})$' -or
        (Test-FeishuForbiddenControlCharacter $occurredAtText)) {
        return [pscustomobject]@{ valid = $false; reason = "time"; normalizedSummary = ""; occurredAt = $null }
    }
    $occurredAt = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse(
        $occurredAtText,
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None,
        [ref]$occurredAt
    )) {
        return [pscustomobject]@{ valid = $false; reason = "time"; normalizedSummary = ""; occurredAt = $null }
    }

    try {
        $normalizedSummary = ConvertTo-FeishuNfcText (([string]$Record.safeSummary).Trim())
        $summaryValidation = Test-FeishuSafeSummary ([string]$Record.safeSummary)
    } catch {
        return [pscustomobject]@{ valid = $false; reason = "summary"; normalizedSummary = ""; occurredAt = $null }
    }
    if ($summaryValidation.status -eq "invalid") {
        return [pscustomobject]@{ valid = $false; reason = "summary"; normalizedSummary = ""; occurredAt = $null }
    }
    if (-not [string]::Equals(
        [string]$Record.safeSummary,
        $normalizedSummary,
        [System.StringComparison]::Ordinal
    )) {
        return [pscustomobject]@{ valid = $false; reason = "summary_canonical"; normalizedSummary = ""; occurredAt = $null }
    }

    return [pscustomobject]@{
        valid = $true
        reason = ""
        normalizedSummary = $normalizedSummary
        sensitiveCategory = $summaryValidation.category
        occurredAt = $occurredAt
    }
}

function ConvertTo-FeishuCanonicalJson {
    param([object]$Record)

    $validation = Test-FeishuCommunicationRecord $Record
    if (-not $validation.valid) {
        throw "Invalid communication record."
    }

    $canonical = [ordered]@{
        schemaVersion = 1
        recordId = [string]$Record.recordId
        occurredAt = [string]$Record.occurredAt
        counterpartyRole = [string]$Record.counterpartyRole
        communicationType = [string]$Record.communicationType
        safeSummary = [string]$validation.normalizedSummary
        outcome = [string]$Record.outcome
        scope = [string]$Record.scope
    }
    return ($canonical | ConvertTo-Json -Compress)
}

function Get-FeishuCommunicationFingerprint {
    param([object]$Record)

    $json = ConvertTo-FeishuCanonicalJson $Record
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha256.ComputeHash($utf8.GetBytes($json))
        return "v1:sha256:$((($hash | ForEach-Object { $_.ToString('x2') }) -join ''))"
    } finally {
        $sha256.Dispose()
    }
}

function ConvertFrom-FeishuUtf8Bytes {
    param([byte[]]$Bytes)

    $offset = 0
    $count = $Bytes.Length
    if ($count -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        $offset = 3
        $count -= 3
    }
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $utf8.GetString($Bytes, $offset, $count)
    if ($text.IndexOf([char]0xFEFF) -ge 0) {
        throw "Invalid UTF-8 marker placement."
    }
    return $text
}

function ConvertTo-FeishuUtf8Bytes {
    param([string]$Text)

    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    return ,$utf8.GetBytes($Text)
}

function ConvertTo-FeishuRecordObject {
    param(
        [string]$RecordId,
        [DateTimeOffset]$OccurredAt,
        [string]$CounterpartyRole,
        [string]$CommunicationType,
        [string]$SafeSummary,
        [string]$Outcome,
        [string]$Scope
    )

    $normalizedSummary = ConvertTo-FeishuNfcText ($SafeSummary.Trim())
    return [pscustomobject][ordered]@{
        schemaVersion = 1
        recordId = $RecordId
        occurredAt = $OccurredAt.ToString("yyyy-MM-dd'T'HH:mm:ss.fffzzz", [System.Globalization.CultureInfo]::InvariantCulture)
        counterpartyRole = $CounterpartyRole
        communicationType = $CommunicationType
        safeSummary = $normalizedSummary
        outcome = $Outcome
        scope = $Scope
    }
}

function New-FeishuCommunicationRecordId {
    param([scriptblock]$GuidProvider)

    if ($null -eq $GuidProvider) {
        throw "A GUID provider is required."
    }
    $values = @(& $GuidProvider)
    if ($values.Count -ne 1) {
        throw "The GUID provider returned an invalid result."
    }
    $guidValue = [guid]::Empty
    if ($values[0] -is [guid]) {
        $guidValue = [guid]$values[0]
    } elseif (-not [guid]::TryParse([string]$values[0], [ref]$guidValue)) {
        throw "The GUID provider returned an invalid result."
    }
    return "fc-$($guidValue.ToString('N'))"
}

function Get-FeishuJsonlSnapshotFromStream {
    param([System.IO.FileStream]$Stream)

    $limits = Get-FeishuCommunicationLimits
    if ($null -eq $Stream -or -not $Stream.CanRead -or $Stream.Length -gt $limits.maxFileBytes) {
        return [pscustomobject]@{ valid = $false; code = "file_boundary"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
    }

    $length = [int]$Stream.Length
    $bytes = New-Object byte[] $length
    [void]$Stream.Seek(0, [System.IO.SeekOrigin]::Begin)
    $offset = 0
    while ($offset -lt $length) {
        $read = $Stream.Read($bytes, $offset, $length - $offset)
        if ($read -le 0) {
            return [pscustomobject]@{ valid = $false; code = "read"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        $offset += $read
    }

    try {
        $text = ConvertFrom-FeishuUtf8Bytes $bytes
    } catch {
        return [pscustomobject]@{ valid = $false; code = "utf8"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $rawLines = @([regex]::Split($text, "\n"))
    for ($lineIndex = 0; $lineIndex -lt $rawLines.Count; $lineIndex++) {
        $line = $rawLines[$lineIndex]
        if ($lineIndex -lt ($rawLines.Count - 1) -and
            $line.EndsWith("`r", [System.StringComparison]::Ordinal)) {
            $line = $line.Substring(0, $line.Length - 1)
        }
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            [void]$lines.Add($line)
        }
    }
    if ($lines.Count -gt $limits.maxRecords) {
        return [pscustomobject]@{ valid = $false; code = "record_boundary"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
    }

    $recordIds = @{}
    foreach ($line in @($lines.ToArray())) {
        if ($line.IndexOf("`r", [System.StringComparison]::Ordinal) -ge 0) {
            return [pscustomobject]@{ valid = $false; code = "control"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        try {
            $lineBytes = ConvertTo-FeishuUtf8Bytes $line
        } catch {
            return [pscustomobject]@{ valid = $false; code = "utf8"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        if ($lineBytes.Length -gt $limits.maxLineBytes) {
            return [pscustomobject]@{ valid = $false; code = "line_boundary"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        if (-not (Test-FeishuCommunicationJsonShape $line)) {
            return [pscustomobject]@{ valid = $false; code = "record"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        try {
            $record = $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            return [pscustomobject]@{ valid = $false; code = "json"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        try {
            $validation = Test-FeishuCommunicationRecord $record
        } catch {
            return [pscustomobject]@{ valid = $false; code = "record"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        if (-not $validation.valid -or $recordIds.ContainsKey([string]$record.recordId)) {
            return [pscustomobject]@{ valid = $false; code = "record"; bytes = $null; recordCount = 0; recordIds = @{}; payloadEmpty = $true; endsWithLf = $false }
        }
        $recordIds[[string]$record.recordId] = $true
    }

    $payloadEmpty = ($text.Length -eq 0)
    $endsWithLf = ($bytes.Length -gt 0 -and $bytes[$bytes.Length - 1] -eq 0x0A)
    return [pscustomobject]@{
        valid = $true
        code = ""
        bytes = $bytes
        recordCount = $lines.Count
        recordIds = $recordIds
        payloadEmpty = $payloadEmpty
        endsWithLf = $endsWithLf
    }
}

function Write-FeishuCommunicationRecordLocked {
    param(
        [string]$RecordPath,
        [string]$RecordsDirectory,
        [object]$Record
    )

    $result = [pscustomobject]@{ success = $false; code = "write_error" }
    $stream = $null
    $createdNew = $false
    $writeStarted = $false
    $writeCompleted = $false
    $originalLength = 0L

    try {
        if (-not (Test-FeishuRecordTargetSafety $RecordPath $RecordsDirectory) -or
            -not (Test-Path -LiteralPath $RecordsDirectory -PathType Container)) {
            $result.code = "path"
            throw "Communication record target is unavailable."
        }

        $initialValidation = Test-FeishuCommunicationRecord $Record
        if (-not $initialValidation.valid -or
            -not [string]::IsNullOrWhiteSpace([string]$initialValidation.sensitiveCategory) -or
            [string]::Equals([string]$Record.scope, "private", [System.StringComparison]::Ordinal)) {
            $result.code = "record"
            throw "Communication record is invalid."
        }

        if (Test-Path -LiteralPath $RecordPath -PathType Leaf) {
            $stream = [System.IO.File]::Open(
                $RecordPath,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None
            )
        } else {
            try {
                $stream = [System.IO.File]::Open(
                    $RecordPath,
                    [System.IO.FileMode]::CreateNew,
                    [System.IO.FileAccess]::ReadWrite,
                    [System.IO.FileShare]::None
                )
                $createdNew = $true
            } catch [System.IO.IOException] {
                if (-not (Test-FeishuRecordTargetSafety $RecordPath $RecordsDirectory) -or
                    -not (Test-Path -LiteralPath $RecordPath -PathType Leaf)) {
                    throw
                }
                $stream = [System.IO.File]::Open(
                    $RecordPath,
                    [System.IO.FileMode]::Open,
                    [System.IO.FileAccess]::ReadWrite,
                    [System.IO.FileShare]::None
                )
            }
        }

        $originalLength = $stream.Length
        if (-not (Test-FeishuRecordTargetSafety $RecordPath $RecordsDirectory)) {
            $result.code = "path"
            throw "Communication record target changed."
        }

        $snapshot = Get-FeishuJsonlSnapshotFromStream $stream
        if (-not $snapshot.valid) {
            $result.code = "existing_input"
            throw "Existing communication records are invalid."
        }

        if ($snapshot.recordIds.ContainsKey([string]$Record.recordId)) {
            $result.code = "record_id_collision"
            throw "Communication record id already exists."
        }

        $json = ConvertTo-FeishuCanonicalJson $Record
        $jsonBytes = ConvertTo-FeishuUtf8Bytes $json
        $limits = Get-FeishuCommunicationLimits
        if ($jsonBytes.Length -gt $limits.maxLineBytes -or
            ($snapshot.recordCount + 1) -gt $limits.maxRecords) {
            $result.code = "projected_boundary"
            throw "Communication record boundary would be exceeded."
        }

        $prefixBytes = [byte[]]@()
        if (-not $snapshot.payloadEmpty -and -not $snapshot.endsWithLf) {
            $prefixBytes = [byte[]](0x0A)
        }
        $appendBytes = [byte[]](@($prefixBytes) + @($jsonBytes) + @(0x0A))
        if (($originalLength + $appendBytes.Length) -gt $limits.maxFileBytes) {
            $result.code = "projected_boundary"
            throw "Communication record file boundary would be exceeded."
        }

        [void]$stream.Seek(0, [System.IO.SeekOrigin]::End)
        $writeStarted = $true
        $stream.Write($appendBytes, 0, $appendBytes.Length)
        $stream.Flush($true)
        $writeCompleted = $true
        $result.success = $true
        $result.code = "success"
    } catch {
        if ($writeStarted -and -not $writeCompleted -and $null -ne $stream -and $stream.CanWrite) {
            try {
                $stream.SetLength($originalLength)
                $stream.Flush($true)
            } catch {
            }
        }
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
        if ($createdNew -and -not $writeCompleted) {
            try {
                if ((Test-FeishuRecordTargetSafety $RecordPath $RecordsDirectory) -and
                    (Test-Path -LiteralPath $RecordPath -PathType Leaf)) {
                    Remove-Item -LiteralPath $RecordPath -Force
                }
            } catch {
            }
        }
    }

    return $result
}
