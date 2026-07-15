$ErrorActionPreference = "Stop"

$script:TestsPassed = 0
$script:TestsFailed = 0

function Write-TestUtf8File {
    param([string]$Path, [string]$Content)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false, $true)))
}

function Write-TestJsonFile {
    param([string]$Path, [object]$Value)
    Write-TestUtf8File $Path ($Value | ConvertTo-Json -Depth 12)
}

function Assert-TestEqual {
    param([object]$Expected, [object]$Actual, [string]$Message)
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

function Assert-TestTrue {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-TestFalse {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        throw $Message
    }
}

function Assert-TestNotContains {
    param([string]$Text, [string]$Unexpected, [string]$Message)
    if ($Text.IndexOf($Unexpected, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        throw $Message
    }
}

function Assert-TestContains {
    param([string]$Text, [string]$Expected, [string]$Message)
    if ($Text.IndexOf($Expected, [System.StringComparison]::Ordinal) -lt 0) {
        throw $Message
    }
}

function Assert-TestBytesEqual {
    param([byte[]]$Expected, [byte[]]$Actual, [string]$Message)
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

function Invoke-TestCase {
    param([string]$Name, [scriptblock]$Body)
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

function New-TestEnvironment {
    param(
        [string]$Root,
        [bool]$CreateRecordsDirectory = $true,
        [string]$DirectoryLeaf = "records"
    )

    $caseRoot = Join-Path $Root ("case-" + [guid]::NewGuid().ToString("N"))
    $recordsDirectory = Join-Path $caseRoot $DirectoryLeaf
    if ($CreateRecordsDirectory) {
        New-Item -ItemType Directory -Path $recordsDirectory -Force | Out-Null
    } else {
        New-Item -ItemType Directory -Path $caseRoot -Force | Out-Null
    }
    $config = [ordered]@{
        timezone = "Asia/Shanghai"
        outputDirectory = (Join-Path $caseRoot "output")
        gitRepositories = @()
        feishuCommunication = [ordered]@{
            enabled = $true
            recordsDirectory = $recordsDirectory
        }
    }
    $configPath = Join-Path $caseRoot "config.json"
    Write-TestJsonFile $configPath $config
    return [pscustomobject]@{
        root = $caseRoot
        recordsDirectory = $recordsDirectory
        configPath = $configPath
    }
}

function Invoke-TestAssistant {
    param(
        [string]$ConfigPath,
        [object[]]$Inputs,
        [bool]$ConfirmValue,
        [DateTimeOffset]$ClockValue,
        [guid[]]$GuidValues
    )

    $inputQueue = New-Object System.Collections.Queue
    foreach ($inputValue in @($Inputs)) {
        $inputQueue.Enqueue($inputValue)
    }
    $guidQueue = New-Object System.Collections.Queue
    foreach ($guidValue in @($GuidValues)) {
        $guidQueue.Enqueue($guidValue)
    }
    $state = [pscustomobject]@{
        fields = New-Object System.Collections.Generic.List[string]
        prompts = New-Object System.Collections.Generic.List[string]
        clockCount = 0
        guidCount = 0
    }
    $readValue = {
        param($Field, $Prompt)
        [void]$state.fields.Add([string]$Field)
        [void]$state.prompts.Add([string]$Prompt)
        if ($inputQueue.Count -eq 0) {
            return $null
        }
        return $inputQueue.Dequeue()
    }.GetNewClosure()
    $confirm = {
        param($Field, $Prompt)
        [void]$state.fields.Add([string]$Field)
        [void]$state.prompts.Add([string]$Prompt)
        return [bool]$ConfirmValue
    }.GetNewClosure()
    $clock = {
        $state.clockCount++
        return $ClockValue
    }.GetNewClosure()
    $guidProvider = {
        $state.guidCount++
        if ($guidQueue.Count -eq 0) {
            return [guid]::Empty
        }
        return $guidQueue.Dequeue()
    }.GetNewClosure()

    $result = Invoke-AddFeishuCommunication `
        -ConfigPath $ConfigPath `
        -ReadValue $readValue `
        -Confirm $confirm `
        -Clock $clock `
        -Guid $guidProvider
    return [pscustomobject]@{ result = $result; state = $state }
}

function Get-TestRecords {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $text = ConvertFrom-FeishuUtf8Bytes $bytes
    $records = New-Object System.Collections.Generic.List[object]
    foreach ($line in ($text -split "`n")) {
        $clean = $line.TrimEnd("`r")
        if (-not [string]::IsNullOrWhiteSpace($clean)) {
            [void]$records.Add(($clean | ConvertFrom-Json))
        }
    }
    return @($records.ToArray())
}

function Invoke-TestCliProcess {
    param(
        [string]$ScriptPath,
        [string]$ConfigPath,
        [string[]]$InputLines,
        [string]$WorkingDirectory = ""
    )

    $powershellPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $powershellPath
    $startInfo.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $ScriptPath + '" -ConfigPath "' + $ConfigPath + '"'
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::Default
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::Default
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $startInfo.WorkingDirectory = $WorkingDirectory
    }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            throw "Failed to start the CLI fixture process."
        }
        foreach ($line in @($InputLines)) {
            $process.StandardInput.WriteLine([string]$line)
        }
        $process.StandardInput.Close()
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(30000)) {
            try { $process.Kill() } catch { }
            throw "CLI fixture process timed out."
        }
        $stdout = [string]$stdoutTask.Result
        $stderr = [string]$stderrTask.Result
        return [pscustomobject]@{
            exitCode = [int]$process.ExitCode
            stdout = $stdout
            stderr = $stderr
            combined = $stdout + $stderr
        }
    } finally {
        $process.Dispose()
    }
}

function New-TestRecord {
    param(
        [string]$RecordId,
        [string]$SafeSummary = "讨论虚构解析器边界",
        [string]$Scope = "engineering"
    )
    return [pscustomobject][ordered]@{
        schemaVersion = 1
        recordId = $RecordId
        occurredAt = "2026-07-11T00:30:00.000+08:00"
        counterpartyRole = "mentor"
        communicationType = "technical_discussion"
        safeSummary = $SafeSummary
        outcome = "discussed"
        scope = $Scope
    }
}

function Write-TestRecordFile {
    param(
        [string]$Path,
        [object[]]$Records,
        [bool]$WithBom = $false,
        [bool]$FinalLf = $true
    )
    $lines = @($Records | ForEach-Object { ConvertTo-FeishuCanonicalJson $_ })
    $text = $lines -join "`n"
    if ($FinalLf) {
        $text += "`n"
    }
    $bytes = ConvertTo-FeishuUtf8Bytes $text
    if ($WithBom) {
        $bytes = [byte[]](@(0xEF, 0xBB, 0xBF) + @($bytes))
    }
    [System.IO.File]::WriteAllBytes($Path, $bytes)
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$assistantPath = Join-Path $repositoryRoot "scripts\Add-FeishuCommunication.ps1"
$commonPath = Join-Path $repositoryRoot "scripts\FeishuCommunication.Common.ps1"
$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testRootPrefix = "intern-skill-v010-assistant-"
$testRunId = [guid]::NewGuid().ToString("N")
$testRoot = Join-Path $tempBase ($testRootPrefix + $testRunId)
$fatalFailure = $false

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
    $bootstrap = New-TestEnvironment $testRoot
    . $assistantPath -ConfigPath $bootstrap.configPath

    Invoke-TestCase "测试断言使用序数且类型严格比较" {
        $caseMismatchRejected = $false
        try { Assert-TestEqual "AA==" "aA==" "Case mismatch must fail." } catch { $caseMismatchRejected = $true }
        Assert-TestTrue $caseMismatchRejected "String comparison was not ordinal and case-sensitive."

        $typeMismatchRejected = $false
        try { Assert-TestEqual 1 "1" "Type mismatch must fail." } catch { $typeMismatchRejected = $true }
        Assert-TestTrue $typeMismatchRejected "Numeric and string values were treated as equal."
        Assert-TestEqual $null $null "Null equality failed."
        Assert-TestEqual $true $true "Boolean equality failed."
    }

    Invoke-TestCase "Common dot-source 仅定义函数且公开参数仅 ConfigPath" {
        $tokens = $null
        $errors = $null
        $commonAst = [System.Management.Automation.Language.Parser]::ParseFile($commonPath, [ref]$tokens, [ref]$errors)
        Assert-TestEqual 0 $errors.Count "Common script has parser errors."
        $executable = @($commonAst.EndBlock.Statements | Where-Object { $_ -isnot [System.Management.Automation.Language.FunctionDefinitionAst] })
        Assert-TestEqual 0 $executable.Count "Common dot-source must only define functions."

        $assistantAst = [System.Management.Automation.Language.Parser]::ParseFile($assistantPath, [ref]$tokens, [ref]$errors)
        Assert-TestEqual 0 $errors.Count "Assistant script has parser errors."
        $parameterNames = @($assistantAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        Assert-TestEqual 1 $parameterNames.Count "Assistant public parameter count is incorrect."
        Assert-TestEqual "ConfigPath" $parameterNames[0] "Assistant must expose only ConfigPath."
        Assert-TestFalse ($parameterNames -contains "SafeSummary") "SafeSummary must not be a public parameter."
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

    Invoke-TestCase "locked writer 仅接收既有候选记录" {
        $writerParameters = (Get-Command Write-FeishuCommunicationRecordLocked).Parameters
        Assert-TestTrue ($writerParameters.ContainsKey("RecordPath")) "Locked writer lost RecordPath."
        Assert-TestTrue ($writerParameters.ContainsKey("RecordsDirectory")) "Locked writer lost RecordsDirectory."
        Assert-TestTrue ($writerParameters.ContainsKey("Record")) "Locked writer lost the candidate Record."
        Assert-TestFalse ($writerParameters.ContainsKey("GuidProvider")) "Locked writer must not accept an unused GuidProvider."
    }

    Invoke-TestCase "ConfigPath 本地绝对相对 Git 祖先与重解析门禁" {
        $caseRoot = Join-Path $testRoot ("config-path-" + [guid]::NewGuid().ToString("N"))
        $configRepository = Join-Path $caseRoot "fixture-repository"
        $recordsDirectory = Join-Path $caseRoot "records"
        New-Item -ItemType Directory -Path (Join-Path $configRepository ".git"), $recordsDirectory -Force | Out-Null
        $configPath = Join-Path $configRepository "config.json"
        Write-TestJsonFile $configPath ([ordered]@{
            timezone = "Asia/Shanghai"
            outputDirectory = (Join-Path $caseRoot "output")
            gitRepositories = @()
            feishuCommunication = [ordered]@{
                enabled = $true
                recordsDirectory = $recordsDirectory
            }
        })

        $absoluteRead = Read-FeishuLocalConfig $configPath
        Assert-TestTrue $absoluteRead.valid "A local absolute ConfigPath inside a Git worktree was rejected."
        $absoluteExecution = Invoke-TestAssistant `
            -ConfigPath $configPath `
            -Inputs @("mentor", "technical_discussion", "讨论配置路径身份门禁", "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000041")
        Assert-TestEqual "Success" $absoluteExecution.result.status "A local absolute ConfigPath did not complete a helper write."

        $relativeProcess = Invoke-TestCliProcess `
            -ScriptPath $assistantPath `
            -ConfigPath ".\config.json" `
            -InputLines @("peer", "collaboration", "讨论相对配置路径", "pending", "engineering", "y") `
            -WorkingDirectory $configRepository
        Assert-TestEqual 0 $relativeProcess.exitCode "A normal local relative ConfigPath failed in the real helper CLI."

        $recordFilesBeforeJunction = @(Get-ChildItem -LiteralPath $recordsDirectory -File)
        Assert-TestTrue ($recordFilesBeforeJunction.Count -ge 1) "Local ConfigPath success did not create a communication record."
        $recordBytesBeforeJunction = @{}
        foreach ($recordFile in $recordFilesBeforeJunction) {
            $recordBytesBeforeJunction[$recordFile.FullName] = [System.IO.File]::ReadAllBytes($recordFile.FullName)
        }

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
        Assert-TestEqual 0 $readProbe.read "A junction ConfigPath reached strict JSON reading."

        $junctionExecution = Invoke-TestAssistant `
            -ConfigPath $junctionConfigPath `
            -Inputs @("mentor", "technical_discussion", "不应读取", "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::UtcNow) `
            -GuidValues @([guid]::NewGuid())
        Assert-TestEqual "Error" $junctionExecution.result.status "A junction ConfigPath did not fail closed."
        Assert-TestEqual "configuration" $junctionExecution.result.code "A junction ConfigPath returned the wrong generic error code."
        Assert-TestEqual 0 $junctionExecution.state.fields.Count "A junction ConfigPath reached interactive input."
        Assert-TestEqual 0 $junctionExecution.state.clockCount "A junction ConfigPath reached the clock."
        Assert-TestEqual 0 $junctionExecution.state.guidCount "A junction ConfigPath reached GUID generation."

        $junctionProcess = Invoke-TestCliProcess `
            -ScriptPath $assistantPath `
            -ConfigPath ".\config-link\config.json" `
            -InputLines @() `
            -WorkingDirectory $caseRoot
        Assert-TestEqual 1 $junctionProcess.exitCode "A relative junction ConfigPath did not fail in the real helper CLI."
        Assert-TestNotContains $junctionProcess.combined $junctionConfigPath "A junction ConfigPath leaked into real helper output."

        $recordFilesAfterJunction = @(Get-ChildItem -LiteralPath $recordsDirectory -File)
        Assert-TestEqual $recordFilesBeforeJunction.Count $recordFilesAfterJunction.Count "A rejected junction ConfigPath created a record file."
        foreach ($recordFile in $recordFilesAfterJunction) {
            Assert-TestBytesEqual $recordBytesBeforeJunction[$recordFile.FullName] ([System.IO.File]::ReadAllBytes($recordFile.FullName)) "A rejected junction ConfigPath changed communication bytes."
        }
    }

    Invoke-TestCase "根到叶 junction 纯桩在父级停止且零叶探测" {
        $syntheticConfigPath = 'C:\fixture\junction\config.json'
        $syntheticRecordsPath = 'C:\fixture\junction\records'
        $syntheticDailyPath = 'C:\fixture\junction\records\feishu-communication-2026-07-10.private.jsonl'
        $probe = [pscustomobject]@{
            testCalls = New-Object System.Collections.Generic.List[string]
            itemCalls = New-Object System.Collections.Generic.List[string]
            operations = New-Object System.Collections.Generic.List[string]
            leafTest = 0
            leafItem = 0
            descendant = 0
            resolve = 0
            configOpen = 0
            configRead = 0
            writer = 0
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
                [void]$probe.testCalls.Add($canonical)
                [void]$probe.operations.Add(('T:' + $canonical))
                if ($canonical -in @('C:\', 'C:\fixture', 'C:\fixture\junction')) {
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
                throw "A synthetic junction path reached Resolve-Path."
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

            function Read-FeishuLocalConfig {
                param([string]$PathValue)
                return [pscustomobject]@{ valid = $true; value = $syntheticConfig }
            }
            function Write-FeishuCommunicationRecordLocked {
                param($RecordPath, $RecordsDirectory, $Record)
                $probe.writer++
                throw "A rejected synthetic records path reached the writer."
            }
            $helper = Invoke-TestAssistant `
                -ConfigPath 'C:\fixture\safe-config.json' `
                -Inputs @('q') `
                -ConfirmValue $true `
                -ClockValue ([DateTimeOffset]::UtcNow) `
                -GuidValues @([guid]::NewGuid())
            return [pscustomobject]@{ configRead = $configRead; settings = $settings; helper = $helper }
        }

        Assert-TestFalse $outcome.configRead.valid "A config below a synthetic junction was accepted."
        Assert-TestEqual "misconfigured" $outcome.settings.status "A records directory below a synthetic junction was accepted."
        Assert-TestEqual "Error" $outcome.helper.result.status "The helper did not reject a synthetic junction records directory."
        Assert-TestEqual 0 $outcome.helper.state.fields.Count "A synthetic junction records directory reached helper input."
        Assert-TestEqual 0 $outcome.helper.state.clockCount "A synthetic junction records directory reached the clock."
        Assert-TestEqual 0 $outcome.helper.state.guidCount "A synthetic junction records directory reached GUID generation."
        Assert-TestEqual 0 $probe.writer "A synthetic junction records directory reached the writer."
        Assert-TestEqual 0 $probe.leafTest "A leaf below a synthetic junction reached Test-Path."
        Assert-TestEqual 0 $probe.leafItem "A leaf below a synthetic junction reached Get-Item."
        Assert-TestEqual 0 $probe.descendant "A descendant below a synthetic junction reached the filesystem."
        Assert-TestEqual 0 $probe.resolve "A synthetic junction reached Resolve-Path."
        Assert-TestEqual 0 $probe.configOpen "A synthetic junction config reached the File.Open seam."
        Assert-TestEqual 0 $probe.configRead "A synthetic junction config reached the stream reader."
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

        $commonSource = Get-Content -LiteralPath $commonPath -Raw -Encoding UTF8
        Assert-TestNotContains $commonSource '[System.IO.File]::ReadAllBytes' "Production common code restored a path-named ReadAllBytes call."
    }

    Invoke-TestCase "ConfigPath 同流二次复核阻断替换且 HardLink 零内容读取" {
        $streamEnvironment = New-TestEnvironment $testRoot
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
                        if ($null -ne $competingWrite) {
                            $competingWrite.Dispose()
                        }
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
                    throw "A failed post-open config check reached strict JSON reading."
                }
                Read-FeishuLocalConfig $streamEnvironment.configPath
            }

            Assert-TestFalse $readResult.valid "A simulated post-open $replacementKind replacement was accepted."
            Assert-TestEqual 2 $state.safety "ConfigPath safety was not checked exactly before and after open."
            Assert-TestEqual 1 $state.open "ConfigPath was not opened exactly once."
            Assert-TestEqual 0 $state.read "A failed post-open ConfigPath check reached content reading."
            Assert-TestEqual ($streamEnvironment.configPath + '|' + $streamEnvironment.configPath) (@($state.paths.ToArray()) -join '|') "ConfigPath pre/post checks did not use the same path."
            Assert-TestEqual 'True|True' ((@($state.hardLinkFlags.ToArray()) | ForEach-Object { $_.ToString() }) -join '|') "ConfigPath pre/post checks did not both reject HardLinks."
            Assert-TestTrue $state.writeBlocked "The held ConfigPath read stream allowed a competing write handle."
            Assert-TestTrue $state.deleteBlocked "The held ConfigPath read stream allowed deletion."
            $disposeProof = [System.IO.File]::Open(
                $streamEnvironment.configPath,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None
            )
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
            Read-FeishuLocalConfig $streamEnvironment.configPath
        }
        Assert-TestTrue $successRead.valid "A valid ConfigPath failed the same-stream success path."
        Assert-TestEqual 2 $successState.safety "A successful ConfigPath read did not perform two safety checks."
        Assert-TestEqual 1 $successState.open "A successful ConfigPath read opened more than one stream."
        Assert-TestEqual 1 $successState.read "A successful ConfigPath read did not invoke the stream reader exactly once."
        Assert-TestTrue $successState.sameStream "Config parsing did not receive the exact stream returned by File.Open."
        $successDisposeProof = [System.IO.File]::Open($streamEnvironment.configPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $successDisposeProof.Dispose()

        $commonSource = Get-Content -LiteralPath $commonPath -Raw -Encoding UTF8
        $configOpenMarker = '$stream = Open-FeishuLocalConfigReadStream $resolved.path'
        $configRecheckMarker = '$postOpenSafety = Test-FeishuExistingPathSafety'
        $configReadMarker = '$configRead = Read-FeishuStrictJsonFromStream $stream'
        $openIndex = $commonSource.IndexOf($configOpenMarker, [System.StringComparison]::Ordinal)
        $recheckIndex = $commonSource.IndexOf($configRecheckMarker, [System.StringComparison]::Ordinal)
        $readIndex = $commonSource.IndexOf($configReadMarker, [System.StringComparison]::Ordinal)
        Assert-TestTrue ($openIndex -ge 0 -and $recheckIndex -gt $openIndex -and $readIndex -gt $recheckIndex) "ConfigPath source order is not check-open-recheck-read."
        Assert-TestEqual 1 ([regex]::Matches($commonSource, [regex]::Escape($configRecheckMarker)).Count) "The ConfigPath post-open mutation anchor is not unique."

        $hardLinkEnvironment = New-TestEnvironment $testRoot
        $hardLinkConfig = Get-Content -LiteralPath $hardLinkEnvironment.configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $hardLinkConfig | Add-Member -NotePropertyName fixtureMarker -NotePropertyValue 'CONFIG-HARDLINK-PRIVATE-MARKER'
        Write-TestJsonFile $hardLinkEnvironment.configPath $hardLinkConfig
        $outsideConfigPath = Join-Path $hardLinkEnvironment.root 'outside-config.json'
        Copy-Item -LiteralPath $hardLinkEnvironment.configPath -Destination $outsideConfigPath
        Remove-Item -LiteralPath $hardLinkEnvironment.configPath -Force
        New-Item -ItemType HardLink -Path $hardLinkEnvironment.configPath -Target $outsideConfigPath | Out-Null
        $hardLinkItem = Get-Item -LiteralPath $hardLinkEnvironment.configPath -Force
        Assert-TestEqual 'HardLink' ([string]$hardLinkItem.LinkType) "The ConfigPath fixture is not a real HardLink."
        $outsideBefore = [System.IO.File]::ReadAllBytes($outsideConfigPath)
        $linkBefore = [System.IO.File]::ReadAllBytes($hardLinkEnvironment.configPath)
        $hardProbe = [pscustomobject]@{ open = 0; read = 0; writer = 0 }
        $hardOutcome = & {
            function Open-FeishuLocalConfigReadStream {
                param([string]$ConfigPath)
                $hardProbe.open++
                throw "A hard-linked ConfigPath reached File.Open."
            }
            function Read-FeishuStrictJsonFromStream {
                param([System.IO.Stream]$Stream)
                $hardProbe.read++
                throw "A hard-linked ConfigPath reached content reading."
            }
            function Write-FeishuCommunicationRecordLocked {
                param($RecordPath, $RecordsDirectory, $Record)
                $hardProbe.writer++
                throw "A hard-linked ConfigPath reached the writer."
            }
            $read = Read-FeishuLocalConfig $hardLinkEnvironment.configPath
            $helper = Invoke-TestAssistant `
                -ConfigPath $hardLinkEnvironment.configPath `
                -Inputs @('q') `
                -ConfirmValue $true `
                -ClockValue ([DateTimeOffset]::UtcNow) `
                -GuidValues @([guid]::NewGuid())
            return [pscustomobject]@{ read = $read; helper = $helper }
        }
        Assert-TestFalse $hardOutcome.read.valid "A hard-linked ConfigPath passed the shared reader."
        Assert-TestEqual 'Error' $hardOutcome.helper.result.status "A hard-linked ConfigPath did not fail in the helper."
        Assert-TestEqual 'configuration' $hardOutcome.helper.result.code "A hard-linked ConfigPath returned a non-generic helper error."
        Assert-TestEqual 0 $hardOutcome.helper.state.fields.Count "A hard-linked ConfigPath reached helper input."
        Assert-TestEqual 0 $hardOutcome.helper.state.clockCount "A hard-linked ConfigPath reached the clock."
        Assert-TestEqual 0 $hardOutcome.helper.state.guidCount "A hard-linked ConfigPath reached GUID generation."
        Assert-TestEqual 0 $hardProbe.open "A hard-linked ConfigPath reached File.Open."
        Assert-TestEqual 0 $hardProbe.read "A hard-linked ConfigPath reached config content reading."
        Assert-TestEqual 0 $hardProbe.writer "A hard-linked ConfigPath reached the writer."
        $hardText = $hardOutcome | Out-String
        Assert-TestNotContains $hardText $outsideConfigPath "A hard-linked ConfigPath failure leaked the outside path."
        Assert-TestNotContains $hardText $hardLinkEnvironment.configPath "A hard-linked ConfigPath failure leaked the config path."
        Assert-TestNotContains $hardText 'CONFIG-HARDLINK-PRIVATE-MARKER' "A hard-linked ConfigPath failure leaked config content."
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outsideConfigPath)) "HardLink rejection changed outside config bytes."
        Assert-TestBytesEqual $linkBefore ([System.IO.File]::ReadAllBytes($hardLinkEnvironment.configPath)) "HardLink rejection changed linked config bytes."
    }

    Invoke-TestCase "ConfigPath 与 recordsDirectory 驱动器类型及零目标探测" {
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
                function Get-FeishuLocalDriveType {
                    param([string]$DriveRoot)
                    return $driveCase.type
                }
                Test-FeishuAllowedLocalDrive 'Z:\fixture\config.json'
            }
            Assert-TestEqual $driveCase.allowed $decision "The local drive-type allowlist classified a drive incorrectly."
        }

        $invalidConfigCases = @(
            '\\fixture.invalid\share\config.json',
            '//fixture.invalid/share',
            '//fixture.invalid/share/records',
            '//?/C:/fixture',
            '//./C:/fixture',
            '\\?\C:\fixture\config.json',
            '\\.\C:\fixture\config.json',
            'C:\%INTERN_SKILL_CONFIG_UNRESOLVED%\config.json',
            '$env:INTERN_SKILL_CONFIG_UNRESOLVED\config.json'
        )
        $originalUnresolvedVariable = [System.Environment]::GetEnvironmentVariable("INTERN_SKILL_CONFIG_UNRESOLVED", [System.EnvironmentVariableTarget]::Process)
        [System.Environment]::SetEnvironmentVariable("INTERN_SKILL_CONFIG_UNRESOLVED", $null, [System.EnvironmentVariableTarget]::Process)
        try {
            foreach ($invalidConfigPath in $invalidConfigCases) {
                $probe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0; writer = 0 }
                $filesBefore = @(Get-ChildItem -LiteralPath $testRoot -Recurse -File | ForEach-Object { $_.FullName } | Sort-Object)
                $outcome = & {
                    function Get-FeishuLocalDriveType { param([string]$DriveRoot); $probe.drive++; throw "Drive probing was not expected." }
                    function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $probe.test++; throw "Filesystem probing was not expected." }
                    function Get-Item { param($LiteralPath, $Force, $ErrorAction); $probe.item++; throw "Filesystem probing was not expected." }
                    function Resolve-Path { param($LiteralPath, $ErrorAction); $probe.resolve++; throw "Provider resolution was not expected." }
                    function Open-FeishuLocalConfigReadStream { param([string]$ConfigPath); $probe.open++; throw "File.Open was not expected." }
                    function Read-FeishuStrictJsonFromStream { param([System.IO.Stream]$Stream); $probe.read++; throw "Strict JSON reading was not expected." }
                    function Write-FeishuCommunicationRecordLocked { param($RecordPath, $RecordsDirectory, $Record); $probe.writer++; throw "Writer invocation was not expected." }

                    $readResult = Read-FeishuLocalConfig $invalidConfigPath
                    $assistantResult = Invoke-TestAssistant `
                        -ConfigPath $invalidConfigPath `
                        -Inputs @("q") `
                        -ConfirmValue $true `
                        -ClockValue ([DateTimeOffset]::UtcNow) `
                        -GuidValues @([guid]::NewGuid())
                    return [pscustomobject]@{ read = $readResult; assistant = $assistantResult }
                }
                Assert-TestFalse $outcome.read.valid "A non-local ConfigPath passed the shared reader."
                Assert-TestEqual "Error" $outcome.assistant.result.status "A non-local ConfigPath did not fail in the helper."
                Assert-TestEqual "configuration" $outcome.assistant.result.code "A non-local ConfigPath returned the wrong helper error code."
                Assert-TestEqual 0 $outcome.assistant.state.fields.Count "A non-local ConfigPath reached helper input."
                Assert-TestEqual 0 $outcome.assistant.state.clockCount "A non-local ConfigPath reached the clock."
                Assert-TestEqual 0 $outcome.assistant.state.guidCount "A non-local ConfigPath reached GUID generation."
                Assert-TestEqual 0 $probe.drive "A non-local ConfigPath reached drive metadata."
                Assert-TestEqual 0 $probe.test "A non-local ConfigPath reached Test-Path."
                Assert-TestEqual 0 $probe.item "A non-local ConfigPath reached Get-Item."
                Assert-TestEqual 0 $probe.resolve "A non-local ConfigPath reached Resolve-Path."
                Assert-TestEqual 0 $probe.open "A non-local ConfigPath reached File.Open."
                Assert-TestEqual 0 $probe.read "A non-local ConfigPath reached strict JSON stream reading."
                Assert-TestEqual 0 $probe.writer "A non-local ConfigPath reached the writer."
                $filesAfter = @(Get-ChildItem -LiteralPath $testRoot -Recurse -File | ForEach-Object { $_.FullName } | Sort-Object)
                Assert-TestEqual ($filesBefore -join '|') ($filesAfter -join '|') "A non-local ConfigPath created a file anywhere in the helper fixture."
            }
        } finally {
            [System.Environment]::SetEnvironmentVariable("INTERN_SKILL_CONFIG_UNRESOLVED", $originalUnresolvedVariable, [System.EnvironmentVariableTarget]::Process)
        }

        $mappedProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0 }
        $mappedOutcome = & {
            function Get-FeishuLocalDriveType { param([string]$DriveRoot); $mappedProbe.drive++; return [System.IO.DriveType]::Network }
            function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $mappedProbe.test++; throw "Mapped target reached Test-Path." }
            function Get-Item { param($LiteralPath, $Force, $ErrorAction); $mappedProbe.item++; throw "Mapped target reached Get-Item." }
            function Resolve-Path { param($LiteralPath, $ErrorAction); $mappedProbe.resolve++; throw "Mapped target reached Resolve-Path." }
            function Open-FeishuLocalConfigReadStream { param([string]$ConfigPath); $mappedProbe.open++; throw "Mapped target reached File.Open." }
            function Read-FeishuStrictJsonFromStream { param([System.IO.Stream]$Stream); $mappedProbe.read++; throw "Mapped target reached strict JSON reading." }

            $readResult = Read-FeishuLocalConfig 'Z:\fixture-mapped\config.json'
            $assistantResult = Invoke-TestAssistant `
                -ConfigPath 'Z:\fixture-mapped\config.json' `
                -Inputs @("q") `
                -ConfirmValue $true `
                -ClockValue ([DateTimeOffset]::UtcNow) `
                -GuidValues @([guid]::NewGuid())
            return [pscustomobject]@{ read = $readResult; assistant = $assistantResult }
        }
        Assert-TestFalse $mappedOutcome.read.valid "A simulated mapped-network ConfigPath passed the shared reader."
        Assert-TestEqual "Error" $mappedOutcome.assistant.result.status "A simulated mapped-network ConfigPath did not fail in the helper."
        Assert-TestEqual 2 $mappedProbe.drive "The mapped ConfigPath did not stop immediately after one drive classification per entry point."
        Assert-TestEqual 0 $mappedProbe.test "A mapped ConfigPath reached Test-Path."
        Assert-TestEqual 0 $mappedProbe.item "A mapped ConfigPath reached Get-Item."
        Assert-TestEqual 0 $mappedProbe.resolve "A mapped ConfigPath reached Resolve-Path."
        Assert-TestEqual 0 $mappedProbe.open "A mapped ConfigPath reached File.Open."
        Assert-TestEqual 0 $mappedProbe.read "A mapped ConfigPath reached strict JSON stream reading."

        $mappedRecordsEnvironment = New-TestEnvironment $testRoot $false
        $mappedRecordsConfig = Get-Content -LiteralPath $mappedRecordsEnvironment.configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $mappedRecordsConfig.feishuCommunication.recordsDirectory = 'Z:\fixture-mapped\records'
        Write-TestJsonFile $mappedRecordsEnvironment.configPath $mappedRecordsConfig
        $originalStrictReader = (Get-Command Read-FeishuStrictJsonFile).ScriptBlock
        $recordsProbe = [pscustomobject]@{ test = 0; item = 0; resolve = 0; read = 0 }
        $mappedRecordsExecution = & {
            function Get-FeishuLocalDriveType {
                param([string]$DriveRoot)
                if ($DriveRoot.StartsWith('Z:', [System.StringComparison]::OrdinalIgnoreCase)) {
                    return [System.IO.DriveType]::Network
                }
                $driveInfo = New-Object System.IO.DriveInfo -ArgumentList $DriveRoot
                return $driveInfo.DriveType
            }
            function Test-Path {
                [CmdletBinding(DefaultParameterSetName = "Path")]
                param(
                    [Parameter(Position = 0, ParameterSetName = "Path")][string[]]$Path,
                    [Parameter(ParameterSetName = "LiteralPath")][string[]]$LiteralPath,
                    [Microsoft.PowerShell.Commands.TestPathType]$PathType,
                    [switch]$IsValid
                )
                $values = if ($PSCmdlet.ParameterSetName -eq "LiteralPath") { @($LiteralPath) } else { @($Path) }
                if (@($values | Where-Object { ([string]$_).IndexOf('fixture-mapped', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count -gt 0) {
                    $recordsProbe.test++
                    throw "Mapped recordsDirectory reached Test-Path."
                }
                return Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
            }
            function Get-Item {
                [CmdletBinding()]
                param([string]$LiteralPath, [switch]$Force)
                if ($LiteralPath.IndexOf('fixture-mapped', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $recordsProbe.item++
                    throw "Mapped recordsDirectory reached Get-Item."
                }
                return Microsoft.PowerShell.Management\Get-Item @PSBoundParameters
            }
            function Resolve-Path {
                [CmdletBinding()]
                param([string]$LiteralPath)
                if ($LiteralPath.IndexOf('fixture-mapped', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $recordsProbe.resolve++
                    throw "Mapped recordsDirectory reached Resolve-Path."
                }
                return Microsoft.PowerShell.Management\Resolve-Path @PSBoundParameters
            }
            function Read-FeishuStrictJsonFile {
                param([string]$Path)
                if ($Path.IndexOf('fixture-mapped', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $recordsProbe.read++
                    throw "Mapped recordsDirectory reached strict JSON reading."
                }
                return & $originalStrictReader $Path
            }
            Invoke-TestAssistant `
                -ConfigPath $mappedRecordsEnvironment.configPath `
                -Inputs @("q") `
                -ConfirmValue $true `
                -ClockValue ([DateTimeOffset]::UtcNow) `
                -GuidValues @([guid]::NewGuid())
        }
        Assert-TestEqual "Error" $mappedRecordsExecution.result.status "A mapped-network recordsDirectory did not fail in the helper."
        Assert-TestEqual "setup" $mappedRecordsExecution.result.code "A mapped-network recordsDirectory returned the wrong generic error code."
        Assert-TestEqual 0 $mappedRecordsExecution.state.fields.Count "A mapped-network recordsDirectory reached helper input."
        Assert-TestEqual 0 $mappedRecordsExecution.state.clockCount "A mapped-network recordsDirectory reached the clock."
        Assert-TestEqual 0 $mappedRecordsExecution.state.guidCount "A mapped-network recordsDirectory reached GUID generation."
        Assert-TestEqual 0 $recordsProbe.test "A mapped recordsDirectory reached target Test-Path."
        Assert-TestEqual 0 $recordsProbe.item "A mapped recordsDirectory reached target Get-Item."
        Assert-TestEqual 0 $recordsProbe.resolve "A mapped recordsDirectory reached target Resolve-Path."
        Assert-TestEqual 0 $recordsProbe.read "A mapped recordsDirectory reached target strict reading."
    }

    Invoke-TestCase "交互顺序 scope 默认 mixed 且 Clock 只调用一次" {
        $environment = New-TestEnvironment $testRoot
        $execution = Invoke-TestAssistant `
            -ConfigPath $environment.configPath `
            -Inputs @("mentor", "technical_discussion", "讨论 token 解析策略", "discussed", "") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T16:30:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000001")
        Assert-TestEqual "Success" $execution.result.status "Valid interaction did not succeed."
        Assert-TestEqual 0 $execution.result.exitCode "Success exit code is incorrect."
        Assert-TestEqual 1 $execution.state.clockCount "Clock must be captured exactly once."
        Assert-TestEqual "counterpartyRole,communicationType,safeSummary,outcome,scope,confirm" ($execution.state.fields -join ",") "Interactive field order changed."
        $recordPath = Join-Path $environment.recordsDirectory "feishu-communication-2026-07-11.private.jsonl"
        Assert-TestTrue (Test-Path -LiteralPath $recordPath -PathType Leaf) "Clock timezone conversion selected the wrong daily file."
        $record = @(Get-TestRecords $recordPath)[0]
        Assert-TestEqual "mixed" $record.scope "Empty scope must default to mixed."
        Assert-TestEqual "2026-07-11T00:30:00.000+08:00" $record.occurredAt "OccurredAt and file date must derive from the same instant."
    }

    Invoke-TestCase "取消 private EOF 与确认 No 均保持零写入" {
        $scenarios = @(
            [pscustomobject]@{ inputs = @("q"); confirm = $true },
            [pscustomobject]@{ inputs = @(""); confirm = $true },
            [pscustomobject]@{ inputs = @("mentor", "technical_discussion"); confirm = $true },
            [pscustomobject]@{ inputs = @("mentor", "technical_discussion", 'C:\Fixture Secret\private.md', "q"); confirm = $true },
            [pscustomobject]@{ inputs = @("mentor", "technical_discussion", "讨论虚构模块", "discussed", "private"); confirm = $true },
            [pscustomobject]@{ inputs = @("mentor", "technical_discussion", "讨论虚构模块", "discussed", "engineering"); confirm = $false }
        )
        foreach ($scenario in $scenarios) {
            $environment = New-TestEnvironment $testRoot
            $execution = Invoke-TestAssistant $environment.configPath $scenario.inputs $scenario.confirm ([DateTimeOffset]::Parse("2026-07-10T16:30:00Z")) @([guid]::NewGuid())
            Assert-TestEqual "Cancelled" $execution.result.status "Cancellation scenario did not cancel."
            Assert-TestEqual 2 $execution.result.exitCode "Cancelled exit code is incorrect."
            Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $environment.recordsDirectory -File).Count "Cancellation changed the records directory."
        }
        $interruptEnvironment = New-TestEnvironment $testRoot
        $interruptResult = Invoke-AddFeishuCommunication `
            -ConfigPath $interruptEnvironment.configPath `
            -ReadValue { throw "fixture input interruption" } `
            -Confirm { return $true } `
            -Clock { return [DateTimeOffset]::UtcNow } `
            -Guid { return [guid]::NewGuid() }
        Assert-TestEqual "Cancelled" $interruptResult.status "Catchable input interruption must cancel."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $interruptEnvironment.recordsDirectory -File).Count "Input interruption changed the records directory."
    }

    Invoke-TestCase "敏感类别逐项覆盖且普通角色表达允许" {
        $jwtCredentialFixture = 'eyJhbGciOiJub25lIn0.eyJzdWIiOiJmaXh0dXJlIn0.Zml4dHVyZS1zaWduYXR1cmU'
        $sensitiveFixtures = @(
            [pscustomobject]@{ category = "url"; text = "https://private.example/path" },
            [pscustomobject]@{ category = "url"; text = "www.private.example/path" },
            [pscustomobject]@{ category = "url"; text = "访问https://example.invalid/api后讨论" },
            [pscustomobject]@{ category = "url"; text = "讨论（https://example.invalid/api）边界" },
            [pscustomobject]@{ category = "url"; text = "讨论-https://private.example/path后续" },
            [pscustomobject]@{ category = "email"; text = "fixture.user@example.invalid" },
            [pscustomobject]@{ category = "email"; text = "联系alice@example.invalid确认" },
            [pscustomobject]@{ category = "email"; text = "联系【alice@example.invalid】确认" },
            [pscustomobject]@{ category = "email"; text = "联系alice@example.invalid.后续" },
            [pscustomobject]@{ category = "phone"; text = "+8613812345678" },
            [pscustomobject]@{ category = "credential"; text = "token=fixture-value" },
            [pscustomobject]@{ category = "credential"; text = "password=fixture-value" },
            [pscustomobject]@{ category = "credential"; text = "secret=fixture-value" },
            [pscustomobject]@{ category = "credential"; text = "api_key=fixture-value" },
            [pscustomobject]@{ category = "credential"; text = "tenant_access_token=abc12345" },
            [pscustomobject]@{ category = "credential"; text = "user_access_token=abc12345" },
            [pscustomobject]@{ category = "credential"; text = "refresh_token=abc12345" },
            [pscustomobject]@{ category = "credential"; text = "client_secret=abc12345" },
            [pscustomobject]@{ category = "credential"; text = "app_secret=abc12345" },
            [pscustomobject]@{ category = "credential"; text = '"token": "AUDITVALUE1234"' },
            [pscustomobject]@{ category = "credential"; text = "'token'='AUDITVALUE1234'" },
            [pscustomobject]@{ category = "credential"; text = '"tenant_access_token":"AUDITVALUE1234"' },
            [pscustomobject]@{ category = "credential"; text = "更新token=AUDITVALUE1234后重试" },
            [pscustomobject]@{ category = "credential"; text = "Authorization: Bearer abc" },
            [pscustomobject]@{ category = "credential"; text = "Authorization: Bearer ABCDEFGH" },
            [pscustomobject]@{ category = "credential"; text = "使用Bearer ABCDEFGH调试" },
            [pscustomobject]@{ category = "credential"; text = "说明-token=fixture-secret后续" },
            [pscustomobject]@{ category = "credential"; text = $jwtCredentialFixture },
            [pscustomobject]@{ category = "credential"; text = "jwt=fixture-secret" },
            [pscustomobject]@{ category = "message_id"; text = "om_12345678" },
            [pscustomobject]@{ category = "message_id"; text = "提到om_12345678需要确认" },
            [pscustomobject]@{ category = "message_id"; text = "消息【om_12345678】待确认" },
            [pscustomobject]@{ category = "message_id"; text = "说明_message_id=abcdefghi后续" },
            [pscustomobject]@{ category = "mention"; text = "@fixture_user" },
            [pscustomobject]@{ category = "mention"; text = "与@fixture讨论接口" },
            [pscustomobject]@{ category = "mention"; text = "讨论（@fixture）接口" },
            [pscustomobject]@{ category = "mention"; text = "联系_@fixture后续" },
            [pscustomobject]@{ category = "local_path"; text = 'C:\Private Group\Alice.md' },
            [pscustomobject]@{ category = "local_path"; text = 'C:/Private Group/Alice.md' },
            [pscustomobject]@{ category = "local_path"; text = '\\server\share\Alice.md' },
            [pscustomobject]@{ category = "local_path"; text = 'Private Group\Alice Secret.md' },
            [pscustomobject]@{ category = "local_path"; text = 'Private Group/Alice Secret.md' },
            [pscustomobject]@{ category = "local_path"; text = '修改C:\Fixture\secret.txt后验证' },
            [pscustomobject]@{ category = "local_path"; text = '讨论_C:\Private\Alice.md后续' },
            [pscustomobject]@{ category = "local_path"; text = '-./secret' },
            [pscustomobject]@{ category = "local_path"; text = "调整src/main.cs中的接口" },
            [pscustomobject]@{ category = "local_path"; text = "文件:src/main.cs" },
            [pscustomobject]@{ category = "local_path"; text = '讨论 `src/main.cs` 边界' },
            [pscustomobject]@{ category = "local_path"; text = "查看（src/main.cs）" },
            [pscustomobject]@{ category = "local_path"; text = '【src\main.cs】' },
            [pscustomobject]@{ category = "personal_name"; text = "王老师建议调整接口" },
            [pscustomobject]@{ category = "personal_name"; text = "李同学建议复核测试" }
        )
        foreach ($fixture in $sensitiveFixtures) {
            Assert-TestEqual $fixture.category (Get-FeishuSensitiveCategory $fixture.text) "A sensitive category fixture was not detected."
            $validation = Test-FeishuSafeSummary $fixture.text
            Assert-TestEqual "sensitive" $validation.status "A sensitive fixture was accepted as a safe summary."
            Assert-TestEqual $fixture.category $validation.category "A sensitive fixture reported the wrong category."

            $environment = New-TestEnvironment $testRoot
            $execution = Invoke-TestAssistant `
                -ConfigPath $environment.configPath `
                -Inputs @("mentor", "technical_discussion", $fixture.text, "q") `
                -ConfirmValue $true `
                -ClockValue ([DateTimeOffset]::Parse("2026-07-10T01:00:00Z")) `
                -GuidValues @([guid]::NewGuid())
            Assert-TestEqual "Cancelled" $execution.result.status "A sensitive helper input followed by cancel did not cancel."
            Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $environment.recordsDirectory -File).Count "A sensitive helper input created a record file."
            $promptText = $execution.state.prompts -join "`n"
            Assert-TestTrue ($promptText.Contains($fixture.category)) "The helper did not report the generic sensitive category."
            Assert-TestNotContains $promptText $fixture.text "A sensitive fragment leaked into helper prompts."
        }

        foreach ($allowed in @(
            "指导老师建议调整接口边界",
            "与同学讨论测试策略",
            "和同学确认需求",
            "老师建议补充测试",
            "同学提出需要复核",
            "Git/Codex 协作方式",
            "HTTP/2 行为",
            "通过/失败统计",
            "C++/CLI 互操作",
            "讨论 HTTPS 协议行为",
            "讨论电子邮箱字段命名",
            "使用 @ 符号描述注解",
            "讨论 message ID 字段命名",
            "讨论 om_ 前缀格式",
            "讨论 JWT 解析策略",
            "分析 Bearer 认证头处理",
            "讨论 token 字段命名"
        )) {
            Assert-TestEqual "" (Get-FeishuSensitiveCategory $allowed) "A generic role phrase was treated as a personal name."
            Assert-TestEqual "valid" (Test-FeishuSafeSummary $allowed).status "A generic role phrase was rejected."
        }

        $environment = New-TestEnvironment $testRoot
        $blockedValue = "www.private.example/path"
        $execution = Invoke-TestAssistant `
            -ConfigPath $environment.configPath `
            -Inputs @("mentor", "technical_discussion", $blockedValue, "q") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T01:00:00Z")) `
            -GuidValues @([guid]::NewGuid())
        Assert-TestEqual "Cancelled" $execution.result.status "Sensitive input followed by cancel did not cancel."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $environment.recordsDirectory -File).Count "Sensitive input created a record file."
        Assert-TestNotContains ($execution.state.prompts -join "`n") $blockedValue "A sensitive fragment leaked into helper prompts."
    }

    Invoke-TestCase "敏感摘要只暴露类别且普通 token 不误杀" {
        Assert-TestEqual "phone" (Get-FeishuSensitiveCategory "+8613812345678") "Country-code phone format was not detected."
        Assert-TestEqual "phone" (Get-FeishuSensitiveCategory "138-1234-5678") "Hyphenated phone format was not detected."
        Assert-TestEqual "phone" (Get-FeishuSensitiveCategory "138 1234 5678") "Spaced phone format was not detected."
        Assert-TestEqual "url" (Get-FeishuSensitiveCategory "ftp://private.fixture/path") "Non-HTTP scheme URL was not detected."
        Assert-TestEqual "personal_name" (Get-FeishuSensitiveCategory "王老师建议调整接口") "Single-character surname plus teacher was not detected."
        Assert-TestEqual "local_path" (Get-FeishuSensitiveCategory 'Private Group\Alice.md') "Relative spaced Windows path was not detected."
        $environment = New-TestEnvironment $testRoot
        $secret = 'C:\Fixture Secret Team\private-plan.md'
        $execution = Invoke-TestAssistant `
            -ConfigPath $environment.configPath `
            -Inputs @("mentor", "technical_discussion", $secret, "讨论 token 解析策略", "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T01:00:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000002")
        Assert-TestEqual "Success" $execution.result.status "Safe rewrite after sensitive input should succeed."
        $promptText = $execution.state.prompts -join "`n"
        Assert-TestTrue ($promptText.Contains("local_path")) "Sensitive category was not shown generically."
        Assert-TestNotContains $promptText $secret "Sensitive match fragment leaked into a prompt."
        $recordPath = Join-Path $environment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $record = @(Get-TestRecords $recordPath)[0]
        Assert-TestEqual "讨论 token 解析策略" $record.safeSummary "A normal technical token sentence was rejected or altered."
    }

    Invoke-TestCase "相对路径形状与斜杠技术表达 helper 边界" {
        foreach ($pathFixture in @(
            'src/main.cs',
            'src\main.cs',
            '.\secret.txt',
            './secret.txt',
            '..\secret.txt',
            '../secret.txt',
            '.\secret',
            './secret',
            '..\secret',
            '../secret',
            'folder\file.txt',
            'folder/file.txt'
        )) {
            Assert-TestTrue (Test-FeishuPathLikeText $pathFixture) "A relative path shape was not detected."
            Assert-TestEqual "local_path" (Get-FeishuSensitiveCategory $pathFixture) "A relative path did not map to local_path."
            Assert-TestEqual "sensitive" (Test-FeishuSafeSummary $pathFixture).status "A relative path was accepted as a safe summary."
        }

        foreach ($allowedFixture in @(
            "Git/Codex 协作方式",
            "HTTP/2 行为",
            "通过/失败统计",
            "C++/CLI 互操作"
        )) {
            Assert-TestFalse (Test-FeishuPathLikeText $allowedFixture) "A slash-bearing technical phrase was treated as a path."
            Assert-TestEqual "" (Get-FeishuSensitiveCategory $allowedFixture) "A slash-bearing technical phrase was marked sensitive."
            Assert-TestEqual "valid" (Test-FeishuSafeSummary $allowedFixture).status "A slash-bearing technical phrase was rejected."
        }

        foreach ($slashUncFixture in @(
            '//fixture.invalid/share',
            '//fixture.invalid/share/records',
            '//?/C:/fixture',
            '//./C:/fixture'
        )) {
            Assert-TestTrue (Test-FeishuPathLikeText $slashUncFixture) "A slash-form UNC or device path was not detected as path-like text."
            Assert-TestEqual "local_path" (Get-FeishuSensitiveCategory $slashUncFixture) "A slash-form UNC or device path did not map to local_path."
        }

        $expandedTempShape = [System.Environment]::ExpandEnvironmentVariables('%TEMP%\intern-skill-shape-fixture')
        $recordsDirectoryShapeCases = @(
            [pscustomobject]@{ value = 'C:\Fixture Records\records'; expected = $true },
            [pscustomobject]@{ value = 'd:/fixture/records'; expected = $true },
            [pscustomobject]@{ value = 'Z:\'; expected = $true },
            [pscustomobject]@{ value = $expandedTempShape; expected = $true },
            [pscustomobject]@{ value = '\\fixture-server.invalid\share\records'; expected = $false },
            [pscustomobject]@{ value = '//fixture.invalid/share'; expected = $false },
            [pscustomobject]@{ value = '//fixture.invalid/share/records'; expected = $false },
            [pscustomobject]@{ value = '//?/C:/fixture'; expected = $false },
            [pscustomobject]@{ value = '//./C:/fixture'; expected = $false },
            [pscustomobject]@{ value = '\\?\C:\fixture-device-marker\records'; expected = $false },
            [pscustomobject]@{ value = '\\.\C:\fixture-device-marker\records'; expected = $false },
            [pscustomobject]@{ value = '\??\C:\fixture-device-marker\records'; expected = $false },
            [pscustomobject]@{ value = '.\fixture-relative-marker'; expected = $false },
            [pscustomobject]@{ value = 'fixture-relative-marker\records'; expected = $false },
            [pscustomobject]@{ value = '\fixture-rooted-marker\records'; expected = $false },
            [pscustomobject]@{ value = 'C:fixture-relative-marker'; expected = $false },
            [pscustomobject]@{ value = '%INTERN_SKILL_UNRESOLVED%\records'; expected = $false },
            [pscustomobject]@{ value = 'C:\%INTERN_SKILL_UNRESOLVED%\records'; expected = $false },
            [pscustomobject]@{ value = '$env:INTERN_SKILL_UNRESOLVED\records'; expected = $false },
            [pscustomobject]@{ value = '${env:INTERN_SKILL_UNRESOLVED}\records'; expected = $false },
            [pscustomobject]@{ value = 'C:\CON'; expected = $false },
            [pscustomobject]@{ value = 'C:\NUL.txt'; expected = $false },
            [pscustomobject]@{ value = 'C:\fixture-reserved\AUX'; expected = $false },
            [pscustomobject]@{ value = 'C:\fixture-reserved\COM1'; expected = $false },
            [pscustomobject]@{ value = 'C:\fixture-reserved\LPT9.log'; expected = $false }
        )
        foreach ($shapeCase in $recordsDirectoryShapeCases) {
            Assert-TestEqual $shapeCase.expected (Test-FeishuLocalDriveAbsolutePathShape $shapeCase.value) "A recordsDirectory string shape was classified incorrectly."
        }
    }

    Invoke-TestCase "上标 DOS 设备名在 ConfigPath 与 helper 路径中零文件系统探测" {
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
            Assert-TestFalse $configRead.valid "A superscript DOS device ConfigPath was accepted."
            Assert-TestEqual 0 ($configProbe.drive + $configProbe.test + $configProbe.item + $configProbe.resolve + $configProbe.open + $configProbe.read) "A superscript DOS device ConfigPath reached filesystem probing."

            $config = [pscustomobject]@{
                timezone = 'Asia/Shanghai'
                gitRepositories = @()
                feishuCommunication = [pscustomobject]@{
                    enabled = $true
                    recordsDirectory = $pathCase.recordsDirectory
                }
            }
            $helperProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; writer = 0; input = 0; clock = 0; guid = 0 }
            $helperOutcome = & {
                function Read-FeishuLocalConfig { param([string]$PathValue); return [pscustomobject]@{ valid = $true; value = $config } }
                function Get-FeishuLocalDriveType { param([string]$DriveRoot); $helperProbe.drive++; throw "DriveType must not be queried." }
                function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $helperProbe.test++; throw "Test-Path must not be called." }
                function Get-Item { param($LiteralPath, $Force, $ErrorAction); $helperProbe.item++; throw "Get-Item must not be called." }
                function Resolve-Path { param($LiteralPath, $ErrorAction); $helperProbe.resolve++; throw "Resolve-Path must not be called." }
                function Write-FeishuCommunicationRecordLocked { param($RecordPath, $RecordsDirectory, $Record); $helperProbe.writer++; throw "Writer must not be called." }
                Invoke-AddFeishuCommunication `
                    -ConfigPath 'C:\fixture\safe-config.json' `
                    -ReadValue { param($Field, $Prompt); $helperProbe.input++; return 'q' } `
                    -Confirm { return $true } `
                    -Clock { $helperProbe.clock++; return [DateTimeOffset]::UtcNow } `
                    -Guid { $helperProbe.guid++; return [guid]::NewGuid() }
            }
            Assert-TestEqual 'Error' $helperOutcome.status "The helper did not reject a superscript DOS device recordsDirectory."
            Assert-TestEqual 'setup' $helperOutcome.code "The helper returned the wrong generic setup code."
            Assert-TestEqual 0 ($helperProbe.drive + $helperProbe.test + $helperProbe.item + $helperProbe.resolve + $helperProbe.writer + $helperProbe.input + $helperProbe.clock + $helperProbe.guid) "A superscript DOS device recordsDirectory reached helper or filesystem work."
        }
    }

    Invoke-TestCase "bare JWT Bearer 允许与真实凭据阻断" {
        foreach ($allowedFixture in @(
            "JWT",
            "Bearer",
            "token",
            "password",
            "API key",
            "讨论 JWT 解析策略",
            "分析 Bearer 认证头处理",
            "讨论 token 字段命名",
            "研究 password 字段命名",
            "研究 API key 校验逻辑",
            "讨论 Authorization 认证头结构"
        )) {
            Assert-TestEqual "" (Get-FeishuSensitiveCategory $allowedFixture) "Credential terminology without a value was marked sensitive."
            Assert-TestEqual "valid" (Test-FeishuSafeSummary $allowedFixture).status "A credential-related technical discussion was rejected."
        }

        $jwtFixture = 'eyJhbGciOiJub25lIn0.eyJzdWIiOiJmaXh0dXJlIn0.Zml4dHVyZS1zaWduYXR1cmU'
        foreach ($credentialFixture in @(
            '"token": "AUDITVALUE1234"',
            "'token'='AUDITVALUE1234'",
            '"tenant_access_token":"AUDITVALUE1234"',
            "token='AUDITVALUE1234'",
            'password="x"',
            "'api_key' : 'k'",
            "更新token=AUDITVALUE1234后重试",
            "Bearer abcdef123456",
            "Authorization: Bearer a",
            "Authorization: Bearer abc",
            "Authorization: Bearer abcdef123456",
            "Authorization: Bearer ABCDEFGH",
            "使用Bearer ABCDEFGH调试",
            $jwtFixture,
            "jwt=fixture-secret",
            "token=fixture-secret",
            "client_secret=fixture-secret"
        )) {
            Assert-TestEqual "credential" (Get-FeishuSensitiveCategory $credentialFixture) "A credential value shape was not detected."
            $validation = Test-FeishuSafeSummary $credentialFixture
            Assert-TestEqual "sensitive" $validation.status "A credential value shape was accepted."
            Assert-TestEqual "credential" $validation.category "A credential value shape reported the wrong category."
        }
    }

    Invoke-TestCase "completion/ambiguity 正反例" {
        $completionFixtures = @(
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
            "Tests complete",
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
            "The feature is complete"
        )
        foreach ($fixture in $completionFixtures) {
            Assert-TestTrue (Test-FeishuCompletionClaim $fixture) "A completion statement was not detected."
            Assert-TestFalse (Test-FeishuAmbiguousClaim $fixture) "A completion statement was also marked ambiguous."
            Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" $fixture) "A completion statement was not routed to review_only."
        }

        $ambiguityFixtures = @(
            "可能调整接口边界",
            "需要确认接口边界",
            "需确认接口边界",
            "未确认接口行为",
            "还没确认接口",
            "结果不明",
            "无法确认结论",
            "建议进一步确认",
            "需要测试验证",
            "测试是否通过",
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
        foreach ($fixture in $ambiguityFixtures) {
            Assert-TestFalse (Test-FeishuCompletionClaim $fixture) "An ambiguity statement was marked complete."
            Assert-TestTrue (Test-FeishuAmbiguousClaim $fixture) "An ambiguity statement was not detected."
            Assert-TestEqual "review_only" (Get-FeishuCommunicationDisposition "engineering" $fixture) "An ambiguity statement was not routed to review_only."
        }

        foreach ($fixture in @(
            "讨论测试完成率统计口径",
            "评审接口完成条件",
            "分析部署完成时长",
            "讨论功能完成状态字段",
            "讨论故障复现可能性",
            "分析调整可能性指标",
            "讨论确认机制",
            "定义测试通过条件",
            "讨论测试通过率统计口径",
            "分析构建成功率变化",
            "评审完成条件定义",
            "讨论成功状态字段"
        )) {
            Assert-TestFalse (Test-FeishuCompletionClaim $fixture) "A metric or concept phrase was marked complete."
            Assert-TestFalse (Test-FeishuAmbiguousClaim $fixture) "A metric or concept phrase was marked ambiguous."
            Assert-TestEqual "communication" (Get-FeishuCommunicationDisposition "engineering" $fixture) "A metric or concept phrase was not retained as engineering communication."
        }
    }

    Invoke-TestCase "safeSummary NFC UTF-16 长度单行和控制字符" {
        $decomposed = "Cafe$([char]0x0301)"
        $normalized = Test-FeishuSafeSummary $decomposed
        Assert-TestEqual "valid" $normalized.status "Valid decomposed Unicode was rejected."
        Assert-TestEqual "Café" $normalized.value "Summary was not normalized to NFC."
        Assert-TestEqual "valid" (Test-FeishuSafeSummary (([string][char]0xD83D + [char]0xDE00) * 100)).status "Exactly 200 UTF-16 code units should be valid."
        Assert-TestEqual "invalid" (Test-FeishuSafeSummary (([string][char]0xD83D + [char]0xDE00) * 101)).status "More than 200 UTF-16 code units must be invalid."
        Assert-TestEqual "invalid" (Test-FeishuSafeSummary "line1`nline2").status "Multiline summary must be invalid."
        Assert-TestEqual "invalid" (Test-FeishuSafeSummary ("safe" + [char]0x202E)).status "Bidi control must be invalid."
        Assert-TestEqual "invalid" (Test-FeishuSafeSummary ("safe" + [char]0xFEFF)).status "U+FEFF must be invalid before write."
        Assert-TestEqual "invalid" (Test-FeishuSafeSummary ("x" * 201)).status "Exactly 201 UTF-16 code units must be invalid."
    }

    Invoke-TestCase "helper 写入 NFC 且 U+FEFF 保持已有字节不变" {
        $nfcEnvironment = New-TestEnvironment $testRoot
        $decomposedSummary = "讨论 Cafe$([char]0x0301) 规范化"
        $nfcResult = Invoke-TestAssistant `
            -ConfigPath $nfcEnvironment.configPath `
            -Inputs @("mentor", "technical_discussion", $decomposedSummary, "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000021")
        Assert-TestEqual "Success" $nfcResult.result.status "Helper did not accept a normalizable summary."
        $nfcPath = Join-Path $nfcEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $nfcRecord = @(Get-TestRecords $nfcPath)[0]
        Assert-TestEqual "讨论 Café 规范化" $nfcRecord.safeSummary "Helper did not persist NFC."

        $bomEnvironment = New-TestEnvironment $testRoot
        $bomPath = Join-Path $bomEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        Write-TestRecordFile $bomPath @((New-TestRecord "fc-00000000000000000000000000000022"))
        $before = [System.IO.File]::ReadAllBytes($bomPath)
        $poisonedSummary = "讨论" + [char]0xFEFF + "边界"
        $bomResult = Invoke-TestAssistant `
            -ConfigPath $bomEnvironment.configPath `
            -Inputs @("mentor", "technical_discussion", $poisonedSummary, "q") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000023")
        Assert-TestEqual "Cancelled" $bomResult.result.status "U+FEFF summary did not remain blocked."
        Assert-TestBytesEqual $before ([System.IO.File]::ReadAllBytes($bomPath)) "U+FEFF input changed an existing file."
    }

    Invoke-TestCase "固定 Clock Guid 结果字节确定" {
        $firstEnvironment = New-TestEnvironment $testRoot
        $secondEnvironment = New-TestEnvironment $testRoot
        $inputs = @("peer", "collaboration", "讨论虚构协作接口", "confirmed", "engineering")
        $clock = [DateTimeOffset]::Parse("2026-07-10T08:00:00Z")
        $guid = [guid]"00000000-0000-0000-0000-000000000003"
        $first = Invoke-TestAssistant $firstEnvironment.configPath $inputs $true $clock @($guid)
        $second = Invoke-TestAssistant $secondEnvironment.configPath $inputs $true $clock @($guid)
        Assert-TestEqual "Success" $first.result.status "First deterministic write failed."
        Assert-TestEqual "Success" $second.result.status "Second deterministic write failed."
        $name = "feishu-communication-2026-07-10.private.jsonl"
        Assert-TestBytesEqual ([System.IO.File]::ReadAllBytes((Join-Path $firstEnvironment.recordsDirectory $name))) ([System.IO.File]::ReadAllBytes((Join-Path $secondEnvironment.recordsDirectory $name))) "Fixed Clock and Guid did not produce deterministic bytes."
    }

    Invoke-TestCase "独立黄金字节固定完整 JSONL 契约" {
        $environment = New-TestEnvironment $testRoot
        $safeSummary = "Discuss fictional collaboration boundary"
        $execution = Invoke-TestAssistant `
            -ConfigPath $environment.configPath `
            -Inputs @("peer", "collaboration", $safeSummary, "confirmed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000030")
        Assert-TestEqual "Success" $execution.result.status "Golden-byte fixture write failed."

        $path = Join-Path $environment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $actualBytes = [System.IO.File]::ReadAllBytes($path)
        $expectedText = '{"schemaVersion":1,"recordId":"fc-00000000000000000000000000000030","occurredAt":"2026-07-10T16:00:00.000+08:00","counterpartyRole":"peer","communicationType":"collaboration","safeSummary":"Discuss fictional collaboration boundary","outcome":"confirmed","scope":"engineering"}' + [char]0x0A
        # Deliberately independent of the production JSON serializer and UTF-8 helpers.
        $expectedBytes = [System.Text.Encoding]::ASCII.GetBytes($expectedText)
        Assert-TestBytesEqual $expectedBytes $actualBytes "Persisted JSONL bytes differ from the independent golden contract."
        Assert-TestFalse ($actualBytes.Length -ge 3 -and $actualBytes[0] -eq 0xEF -and $actualBytes[1] -eq 0xBB -and $actualBytes[2] -eq 0xBF) "Golden JSONL must not contain a BOM."
        Assert-TestEqual ([byte]0x0A) $actualBytes[$actualBytes.Length - 1] "Golden JSONL must end with LF."
    }

    Invoke-TestCase "首次与连续追加无 BOM" {
        $environment = New-TestEnvironment $testRoot
        $clock = [DateTimeOffset]::Parse("2026-07-10T08:00:00Z")
        $inputs = @("mentor", "technical_discussion", "讨论虚构边界", "discussed", "engineering")
        $firstResult = Invoke-TestAssistant $environment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000004")
        Assert-TestEqual "Success" $firstResult.result.status "First write failed."
        $path = Join-Path $environment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $firstBytes = [System.IO.File]::ReadAllBytes($path)
        Assert-TestEqual ([byte]0x0A) $firstBytes[$firstBytes.Length - 1] "First write must end with LF."

        $secondResult = Invoke-TestAssistant $environment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000005")
        Assert-TestEqual "Success" $secondResult.result.status "Consecutive append failed."
        $bytes = [System.IO.File]::ReadAllBytes($path)
        Assert-TestFalse ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) "New JSONL file must not contain a BOM."
        Assert-TestEqual ([byte]0x0A) $bytes[$bytes.Length - 1] "Consecutive append must end with LF."
        Assert-TestEqual 2 @(Get-TestRecords $path).Count "Continuous append did not retain two records."
    }

    Invoke-TestCase "已有单 BOM 与无末行 LF 均安全追加" {
        $clock = [DateTimeOffset]::Parse("2026-07-10T08:00:00Z")
        $inputs = @("mentor", "technical_discussion", "讨论追加行为", "discussed", "engineering")

        $bomEnvironment = New-TestEnvironment $testRoot
        $bomPath = Join-Path $bomEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        Write-TestRecordFile $bomPath @((New-TestRecord "fc-00000000000000000000000000000006")) $true $true
        $bomBefore = [System.IO.File]::ReadAllBytes($bomPath)
        $bomResult = Invoke-TestAssistant $bomEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000007")
        Assert-TestEqual "Success" $bomResult.result.status "Append to BOM file failed."
        $bomAfter = [System.IO.File]::ReadAllBytes($bomPath)
        Assert-TestTrue ($bomAfter[0] -eq 0xEF -and $bomAfter[1] -eq 0xBB -and $bomAfter[2] -eq 0xBF) "Existing BOM was not preserved."
        Assert-TestFalse ($bomAfter[3] -eq 0xEF -and $bomAfter[4] -eq 0xBB -and $bomAfter[5] -eq 0xBF) "Append inserted a second BOM."
        Assert-TestTrue ($bomAfter.Length -gt $bomBefore.Length) "BOM file was not appended."

        $noLfEnvironment = New-TestEnvironment $testRoot
        $noLfPath = Join-Path $noLfEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        Write-TestRecordFile $noLfPath @((New-TestRecord "fc-00000000000000000000000000000008")) $false $false
        $noLfResult = Invoke-TestAssistant $noLfEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000009")
        Assert-TestEqual "Success" $noLfResult.result.status "Append to file without final LF failed."
        Assert-TestEqual 2 @(Get-TestRecords $noLfPath).Count "Missing LF separator was not repaired safely."
    }

    Invoke-TestCase "recordId 碰撞拒绝追加且保持原字节" {
        $environment = New-TestEnvironment $testRoot
        $path = Join-Path $environment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        Write-TestRecordFile $path @((New-TestRecord "fc-0000000000000000000000000000000a"))
        $before = [System.IO.File]::ReadAllBytes($path)
        $execution = Invoke-TestAssistant `
            -ConfigPath $environment.configPath `
            -Inputs @("mentor", "technical_discussion", "讨论碰撞处理", "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @(
                [guid]"00000000-0000-0000-0000-00000000000a"
            )
        Assert-TestEqual "Error" $execution.result.status "recordId collision must fail closed."
        Assert-TestEqual 1 $execution.state.guidCount "Guid provider must not retry a colliding recordId."
        Assert-TestBytesEqual $before ([System.IO.File]::ReadAllBytes($path)) "recordId collision changed existing bytes."
    }

    Invoke-TestCase "锁冲突和非法已有内容保持原字节" {
        $clock = [DateTimeOffset]::Parse("2026-07-10T08:00:00Z")
        $inputs = @("mentor", "technical_discussion", "讨论零写入", "discussed", "engineering")

        $lockEnvironment = New-TestEnvironment $testRoot
        $lockPath = Join-Path $lockEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        Write-TestRecordFile $lockPath @((New-TestRecord "fc-0000000000000000000000000000000c"))
        $lockBefore = [System.IO.File]::ReadAllBytes($lockPath)
        $lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $lockResult = Invoke-TestAssistant $lockEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-00000000000d")
            Assert-TestEqual "Error" $lockResult.result.status "Lock conflict must return Error."
        } finally {
            $lock.Dispose()
        }
        Assert-TestBytesEqual $lockBefore ([System.IO.File]::ReadAllBytes($lockPath)) "Lock conflict changed existing bytes."

        $invalidEnvironment = New-TestEnvironment $testRoot
        $invalidPath = Join-Path $invalidEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        [System.IO.File]::WriteAllBytes($invalidPath, [byte[]](0xC3, 0x28))
        $invalidBefore = [System.IO.File]::ReadAllBytes($invalidPath)
        $invalidResult = Invoke-TestAssistant $invalidEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-00000000000e")
        Assert-TestEqual "Error" $invalidResult.result.status "Invalid existing UTF-8 must return Error."
        Assert-TestBytesEqual $invalidBefore ([System.IO.File]::ReadAllBytes($invalidPath)) "Invalid existing input changed bytes."

        $duplicateEnvironment = New-TestEnvironment $testRoot
        $duplicatePath = Join-Path $duplicateEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $validJson = ConvertTo-FeishuCanonicalJson (New-TestRecord "fc-00000000000000000000000000000012")
        $duplicateJson = $validJson.Replace('"safeSummary":"讨论虚构解析器边界"', '"safeSummary":"first","safeSummary":"second"')
        Write-TestUtf8File $duplicatePath ($duplicateJson + "`n")
        $duplicateBefore = [System.IO.File]::ReadAllBytes($duplicatePath)
        $duplicateResult = Invoke-TestAssistant $duplicateEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000013")
        Assert-TestEqual "Error" $duplicateResult.result.status "Duplicate existing JSON keys must return Error."
        Assert-TestBytesEqual $duplicateBefore ([System.IO.File]::ReadAllBytes($duplicatePath)) "Duplicate existing JSON keys changed bytes."
    }

    Invoke-TestCase "每日 JSONL HardLink 与独占打开后二次复核均零写入" {
        $hardLinkEnvironment = New-TestEnvironment $testRoot
        $outsideDirectory = Join-Path $hardLinkEnvironment.root "outside"
        New-Item -ItemType Directory -Path $outsideDirectory -Force | Out-Null
        $outsidePath = Join-Path $outsideDirectory "outside-record.private.jsonl"
        Write-TestRecordFile $outsidePath @((New-TestRecord "fc-00000000000000000000000000000040"))
        $recordPath = Join-Path $hardLinkEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        New-Item -ItemType HardLink -Path $recordPath -Target $outsidePath | Out-Null
        $hardLinkItem = Get-Item -LiteralPath $recordPath -Force
        Assert-TestEqual "HardLink" ([string]$hardLinkItem.LinkType) "The TEMP fixture is not a real HardLink."
        Assert-TestFalse (($hardLinkItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) "The HardLink fixture unexpectedly became a reparse point."
        $outsideBefore = [System.IO.File]::ReadAllBytes($outsidePath)
        $linkBefore = [System.IO.File]::ReadAllBytes($recordPath)

        $directResult = Write-FeishuCommunicationRecordLocked `
            -RecordPath $recordPath `
            -RecordsDirectory $hardLinkEnvironment.recordsDirectory `
            -Record (New-TestRecord "fc-00000000000000000000000000000042" "讨论硬链接写入拒绝")
        Assert-TestFalse $directResult.success "The writer appended through an existing HardLink."
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outsidePath)) "Direct writer failure changed outside HardLink bytes."
        Assert-TestBytesEqual $linkBefore ([System.IO.File]::ReadAllBytes($recordPath)) "Direct writer failure changed linked record bytes."

        $helperResult = Invoke-TestAssistant `
            -ConfigPath $hardLinkEnvironment.configPath `
            -Inputs @("mentor", "technical_discussion", "讨论硬链接写入拒绝", "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @([guid]"00000000-0000-0000-0000-000000000043")
        Assert-TestEqual "Error" $helperResult.result.status "The helper appended through an existing HardLink."
        Assert-TestEqual 1 $helperResult.state.guidCount "The HardLink rejection changed GUID capture semantics."
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outsidePath)) "Helper failure changed outside HardLink bytes."
        Assert-TestBytesEqual $linkBefore ([System.IO.File]::ReadAllBytes($recordPath)) "Helper failure changed linked record bytes."
        $hardLinkResultText = @($directResult, $helperResult.result) | Out-String
        Assert-TestNotContains $hardLinkResultText $outsidePath "HardLink failure leaked the outside path."
        Assert-TestNotContains $hardLinkResultText $recordPath "HardLink failure leaked the record path."
        Assert-TestNotContains $hardLinkResultText "fc-00000000000000000000000000000040" "HardLink failure leaked an existing recordId."

        $postOpenEnvironment = New-TestEnvironment $testRoot
        $postOpenPath = Join-Path $postOpenEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        Write-TestRecordFile $postOpenPath @((New-TestRecord "fc-00000000000000000000000000000044"))
        $postOpenBefore = [System.IO.File]::ReadAllBytes($postOpenPath)
        $postOpenProbe = [pscustomobject]@{
            calls = 0
            secondOpenAttempted = $false
            exclusiveStreamObserved = $false
        }
        $postOpenResult = & {
            function Test-FeishuRecordTargetSafety {
                param([string]$RecordPath, [string]$RecordsDirectory)
                $postOpenProbe.calls++
                if ($postOpenProbe.calls -eq 1) {
                    return $true
                }

                $postOpenProbe.secondOpenAttempted = $true
                $competingStream = $null
                try {
                    $competingStream = [System.IO.File]::Open(
                        $RecordPath,
                        [System.IO.FileMode]::Open,
                        [System.IO.FileAccess]::ReadWrite,
                        [System.IO.FileShare]::ReadWrite
                    )
                } catch [System.IO.IOException] {
                    $postOpenProbe.exclusiveStreamObserved = $true
                } finally {
                    if ($null -ne $competingStream) {
                        $competingStream.Dispose()
                    }
                }
                return $false
            }
            Write-FeishuCommunicationRecordLocked `
                -RecordPath $postOpenPath `
                -RecordsDirectory $postOpenEnvironment.recordsDirectory `
                -Record (New-TestRecord "fc-00000000000000000000000000000045" "讨论打开后二次复核")
        }
        Assert-TestEqual 2 $postOpenProbe.calls "The writer did not recheck target safety after exclusive open."
        Assert-TestTrue $postOpenProbe.secondOpenAttempted "The second target-safety oracle did not attempt a competing open."
        Assert-TestTrue $postOpenProbe.exclusiveStreamObserved "The second target-safety check did not run while FileShare.None was held."
        Assert-TestFalse $postOpenResult.success "The writer ignored a failed post-open identity recheck."
        Assert-TestBytesEqual $postOpenBefore ([System.IO.File]::ReadAllBytes($postOpenPath)) "A failed post-open identity recheck changed existing bytes."
    }

    Invoke-TestCase "重复已有 ID 中间 BOM 与截断尾行均保持原字节" {
        $clock = [DateTimeOffset]::Parse("2026-07-10T08:00:00Z")
        $inputs = @("mentor", "technical_discussion", "讨论损坏输入边界", "discussed", "engineering")

        $duplicateEnvironment = New-TestEnvironment $testRoot
        $duplicatePath = Join-Path $duplicateEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $duplicateRecord = New-TestRecord "fc-00000000000000000000000000000024"
        Write-TestRecordFile $duplicatePath @($duplicateRecord, $duplicateRecord)
        $duplicateBefore = [System.IO.File]::ReadAllBytes($duplicatePath)
        $duplicateResult = Invoke-TestAssistant $duplicateEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000025")
        Assert-TestEqual "Error" $duplicateResult.result.status "Existing duplicate recordIds must reject append."
        Assert-TestBytesEqual $duplicateBefore ([System.IO.File]::ReadAllBytes($duplicatePath)) "Existing duplicate recordIds changed bytes."

        $markerEnvironment = New-TestEnvironment $testRoot
        $markerPath = Join-Path $markerEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $firstBytes = ConvertTo-FeishuUtf8Bytes ((ConvertTo-FeishuCanonicalJson (New-TestRecord "fc-00000000000000000000000000000026")) + "`n")
        $secondBytes = ConvertTo-FeishuUtf8Bytes ((ConvertTo-FeishuCanonicalJson (New-TestRecord "fc-00000000000000000000000000000027")) + "`n")
        $markerBytes = [byte[]](@($firstBytes) + @(0xEF, 0xBB, 0xBF) + @($secondBytes))
        [System.IO.File]::WriteAllBytes($markerPath, $markerBytes)
        $markerBefore = [System.IO.File]::ReadAllBytes($markerPath)
        $markerResult = Invoke-TestAssistant $markerEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000028")
        Assert-TestEqual "Error" $markerResult.result.status "A non-leading BOM must reject append."
        Assert-TestBytesEqual $markerBefore ([System.IO.File]::ReadAllBytes($markerPath)) "A non-leading BOM changed bytes."

        $tailEnvironment = New-TestEnvironment $testRoot
        $tailPath = Join-Path $tailEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $validPrefix = ConvertTo-FeishuCanonicalJson (New-TestRecord "fc-00000000000000000000000000000029")
        Write-TestUtf8File $tailPath ($validPrefix + "`n" + '{"schemaVersion":1')
        $tailBefore = [System.IO.File]::ReadAllBytes($tailPath)
        $tailResult = Invoke-TestAssistant $tailEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-00000000002a")
        Assert-TestEqual "Error" $tailResult.result.status "A truncated JSON tail must reject append."
        Assert-TestBytesEqual $tailBefore ([System.IO.File]::ReadAllBytes($tailPath)) "A truncated JSON tail changed bytes."
    }

    Invoke-TestCase "预计记录数和文件大小超限保持原字节" {
        $clock = [DateTimeOffset]::Parse("2026-07-10T08:00:00Z")
        $inputs = @("mentor", "technical_discussion", "讨论边界限制", "discussed", "engineering")

        $countEnvironment = New-TestEnvironment $testRoot
        $countPath = Join-Path $countEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $records = New-Object System.Collections.Generic.List[object]
        for ($index = 0; $index -lt 199; $index++) {
            [void]$records.Add((New-TestRecord ("fc-{0}" -f $index.ToString("x32"))))
        }
        Write-TestRecordFile $countPath @($records.ToArray())
        $twoHundredResult = Invoke-TestAssistant $countEnvironment.configPath $inputs $true $clock @([guid]"ffffffff-ffff-ffff-ffff-fffffffffffe")
        Assert-TestEqual "Success" $twoHundredResult.result.status "Projected 200th record must succeed."
        Assert-TestEqual 200 @(Get-TestRecords $countPath).Count "199 records were not appended to exactly 200."
        $countBefore = [System.IO.File]::ReadAllBytes($countPath)
        $countResult = Invoke-TestAssistant $countEnvironment.configPath $inputs $true $clock @([guid]"ffffffff-ffff-ffff-ffff-fffffffffffd")
        Assert-TestEqual "Error" $countResult.result.status "Projected 201st record must return Error."
        Assert-TestBytesEqual $countBefore ([System.IO.File]::ReadAllBytes($countPath)) "Projected count overflow changed bytes."

        $sizeEnvironment = New-TestEnvironment $testRoot
        $sizePath = Join-Path $sizeEnvironment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl"
        $padding = New-Object byte[] 1048500
        for ($index = 0; $index -lt $padding.Length; $index++) { $padding[$index] = 0x20 }
        [System.IO.File]::WriteAllBytes($sizePath, $padding)
        $sizeBefore = [System.IO.File]::ReadAllBytes($sizePath)
        $sizeResult = Invoke-TestAssistant $sizeEnvironment.configPath $inputs $true $clock @([guid]"00000000-0000-0000-0000-000000000010")
        Assert-TestEqual "Error" $sizeResult.result.status "Projected file overflow must return Error."
        Assert-TestBytesEqual $sizeBefore ([System.IO.File]::ReadAllBytes($sizePath)) "Projected file overflow changed bytes."
    }

    Invoke-TestCase "配置或目录错误不创建目录或文件" {
        $missingEnvironment = New-TestEnvironment $testRoot $false
        $execution = Invoke-TestAssistant `
            -ConfigPath $missingEnvironment.configPath `
            -Inputs @("mentor", "technical_discussion", "讨论设置", "discussed", "engineering") `
            -ConfirmValue $true `
            -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
            -GuidValues @([guid]::NewGuid())
        Assert-TestEqual "Error" $execution.result.status "Missing records directory must return Error."
        Assert-TestFalse (Test-Path -LiteralPath $missingEnvironment.recordsDirectory) "Assistant created a missing records directory."

        $badEnvironment = New-TestEnvironment $testRoot
        $badConfig = Get-Content -LiteralPath $badEnvironment.configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $badConfig.feishuCommunication.enabled = "false"
        Write-TestJsonFile $badEnvironment.configPath $badConfig
        $badResult = Invoke-TestAssistant $badEnvironment.configPath @("q") $true ([DateTimeOffset]::UtcNow) @([guid]::NewGuid())
        Assert-TestEqual "Error" $badResult.result.status "String enabled must be a configuration error."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $badEnvironment.recordsDirectory -File).Count "Misconfiguration wrote a file."

        $invalidShapeCases = @(
            [pscustomobject]@{ value = '\\fixture-server.invalid\share\records'; marker = "fixture-server.invalid" },
            [pscustomobject]@{ value = '//fixture.invalid/share'; marker = "fixture.invalid" },
            [pscustomobject]@{ value = '//fixture.invalid/share/records'; marker = "fixture.invalid" },
            [pscustomobject]@{ value = '//?/C:/fixture'; marker = '//?/C:/fixture' },
            [pscustomobject]@{ value = '//./C:/fixture'; marker = '//./C:/fixture' },
            [pscustomobject]@{ value = '\\?\C:\fixture-device-marker\records'; marker = "fixture-device-marker" },
            [pscustomobject]@{ value = '\\.\C:\fixture-device-marker\records'; marker = "fixture-device-marker" },
            [pscustomobject]@{ value = '\??\C:\fixture-device-marker\records'; marker = "fixture-device-marker" },
            [pscustomobject]@{ value = '.\fixture-relative-marker'; marker = "fixture-relative-marker" },
            [pscustomobject]@{ value = 'fixture-relative-marker\records'; marker = "fixture-relative-marker" },
            [pscustomobject]@{ value = '\fixture-rooted-marker\records'; marker = "fixture-rooted-marker" },
            [pscustomobject]@{ value = 'C:fixture-relative-marker'; marker = "fixture-relative-marker" },
            [pscustomobject]@{ value = '%INTERN_SKILL_UNRESOLVED%\records'; marker = "INTERN_SKILL_UNRESOLVED" },
            [pscustomobject]@{ value = 'C:\%INTERN_SKILL_UNRESOLVED%\records'; marker = "INTERN_SKILL_UNRESOLVED" },
            [pscustomobject]@{ value = '$env:INTERN_SKILL_UNRESOLVED\records'; marker = "INTERN_SKILL_UNRESOLVED" },
            [pscustomobject]@{ value = 'C:\CON'; marker = 'C:\CON' },
            [pscustomobject]@{ value = 'C:\NUL.txt'; marker = 'C:\NUL.txt' },
            [pscustomobject]@{ value = 'C:\fixture-reserved\AUX'; marker = 'C:\fixture-reserved\AUX' },
            [pscustomobject]@{ value = 'C:\fixture-reserved\COM1'; marker = 'C:\fixture-reserved\COM1' },
            [pscustomobject]@{ value = 'C:\fixture-reserved\LPT9.log'; marker = 'C:\fixture-reserved\LPT9.log' }
        )
        $originalUnresolvedVariable = [System.Environment]::GetEnvironmentVariable("INTERN_SKILL_UNRESOLVED", [System.EnvironmentVariableTarget]::Process)
        [System.Environment]::SetEnvironmentVariable("INTERN_SKILL_UNRESOLVED", $null, [System.EnvironmentVariableTarget]::Process)
        $probeState = [pscustomobject]@{
            count = 0
            writer = 0
            markers = @($invalidShapeCases.marker | Select-Object -Unique)
        }
        function Test-Path {
            [CmdletBinding(DefaultParameterSetName = "Path")]
            param(
                [Parameter(Mandatory = $true, Position = 0, ParameterSetName = "Path", ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
                [string[]]$Path,
                [Parameter(Mandatory = $true, ParameterSetName = "LiteralPath", ValueFromPipelineByPropertyName = $true)]
                [Alias("PSPath")]
                [string[]]$LiteralPath,
                [Microsoft.PowerShell.Commands.TestPathType]$PathType,
                [switch]$IsValid
            )

            $candidateValues = if ($PSCmdlet.ParameterSetName -eq "LiteralPath") { @($LiteralPath) } else { @($Path) }
            foreach ($candidateValue in $candidateValues) {
                foreach ($marker in $probeState.markers) {
                    if ([string]$candidateValue -and
                        ([string]$candidateValue).IndexOf([string]$marker, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $probeState.count++
                        throw "Guarded invalid path reached filesystem probing."
                    }
                }
            }
            return Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
        }
        function Write-FeishuCommunicationRecordLocked {
            param($RecordPath, $RecordsDirectory, $Record)
            $probeState.writer++
            throw "An invalid recordsDirectory reached the writer."
        }

        try {
            foreach ($shapeCase in $invalidShapeCases) {
                # Fail before invoking settings if the pure shape gate regresses. This
                # guarantees that a fictional UNC host is never passed to a filesystem API.
                Assert-TestFalse (Test-FeishuLocalDriveAbsolutePathShape $shapeCase.value) "An invalid recordsDirectory shape passed the pure string gate."

                $shapeEnvironment = New-TestEnvironment $testRoot $false
                $shapeConfig = Get-Content -LiteralPath $shapeEnvironment.configPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $shapeConfig.feishuCommunication.recordsDirectory = $shapeCase.value
                Write-TestJsonFile $shapeEnvironment.configPath $shapeConfig
                $filesBefore = @(Get-ChildItem -LiteralPath $shapeEnvironment.root -Recurse -File | ForEach-Object { $_.FullName } | Sort-Object)

                $targetProbe = [pscustomobject]@{ drive = 0; test = 0; item = 0; resolve = 0; open = 0; read = 0 }
                $directSettings = & {
                    function Get-FeishuLocalDriveType { param([string]$DriveRoot); $targetProbe.drive++; throw "Invalid shape reached DriveType." }
                    function Test-Path { param($LiteralPath, $PathType, $ErrorAction); $targetProbe.test++; throw "Invalid shape reached Test-Path." }
                    function Get-Item { param($LiteralPath, $Force, $ErrorAction); $targetProbe.item++; throw "Invalid shape reached Get-Item." }
                    function Resolve-Path { param($LiteralPath, $ErrorAction); $targetProbe.resolve++; throw "Invalid shape reached Resolve-Path." }
                    function Open-FeishuCommunicationReadStream { param([string]$RecordPath); $targetProbe.open++; throw "Invalid shape reached File.Open." }
                    function Read-FeishuCommunicationBytesFromStream { param([System.IO.Stream]$Stream); $targetProbe.read++; throw "Invalid shape reached stream reading." }
                    Get-FeishuCommunicationSettings $shapeConfig $repositoryRoot
                }
                Assert-TestEqual "misconfigured" $directSettings.status "An invalid recordsDirectory shape was not misconfigured by the pure direct gate."
                Assert-TestEqual 0 $targetProbe.drive "An invalid recordsDirectory shape reached DriveType."
                Assert-TestEqual 0 $targetProbe.test "An invalid recordsDirectory shape reached Test-Path."
                Assert-TestEqual 0 $targetProbe.item "An invalid recordsDirectory shape reached Get-Item."
                Assert-TestEqual 0 $targetProbe.resolve "An invalid recordsDirectory shape reached Resolve-Path."
                Assert-TestEqual 0 $targetProbe.open "An invalid recordsDirectory shape reached File.Open."
                Assert-TestEqual 0 $targetProbe.read "An invalid recordsDirectory shape reached content reading."

                $settings = Get-FeishuCommunicationSettings $shapeConfig $repositoryRoot
                Assert-TestEqual "misconfigured" $settings.status "An invalid recordsDirectory shape was not misconfigured."
                $shapeExecution = Invoke-TestAssistant `
                    -ConfigPath $shapeEnvironment.configPath `
                    -Inputs @("q") `
                    -ConfirmValue $true `
                    -ClockValue ([DateTimeOffset]::UtcNow) `
                    -GuidValues @([guid]::NewGuid())
                Assert-TestEqual "Error" $shapeExecution.result.status "An invalid recordsDirectory shape did not fail before input."
                Assert-TestEqual 0 $shapeExecution.state.fields.Count "An invalid recordsDirectory shape reached interactive input."
                Assert-TestEqual 0 $shapeExecution.state.clockCount "An invalid recordsDirectory shape reached the clock."
                Assert-TestEqual 0 $shapeExecution.state.guidCount "An invalid recordsDirectory shape reached GUID generation."
                $filesAfter = @(Get-ChildItem -LiteralPath $shapeEnvironment.root -Recurse -File | ForEach-Object { $_.FullName } | Sort-Object)
                Assert-TestEqual ($filesBefore -join '|') ($filesAfter -join '|') "An invalid recordsDirectory shape created a file anywhere in its fixture."
            }
        } finally {
            Remove-Item -LiteralPath Function:\Test-Path -ErrorAction SilentlyContinue
            [System.Environment]::SetEnvironmentVariable("INTERN_SKILL_UNRESOLVED", $originalUnresolvedVariable, [System.EnvironmentVariableTarget]::Process)
        }
        Assert-TestEqual 0 $probeState.count "Invalid recordsDirectory validation touched a forbidden filesystem shape."
        Assert-TestEqual 0 $probeState.writer "An invalid recordsDirectory reached the writer."
    }

    Invoke-TestCase "特殊字面路径可用且结果不泄露私有值" {
        $environment = New-TestEnvironment $testRoot $true "records [literal] #1"
        $secretSummary = "讨论虚构的 literal path 行为"
        $streamOutput = @(& {
            Invoke-TestAssistant `
                -ConfigPath $environment.configPath `
                -Inputs @("peer", "collaboration", $secretSummary, "pending", "engineering") `
                -ConfirmValue $true `
                -ClockValue ([DateTimeOffset]::Parse("2026-07-10T08:00:00Z")) `
                -GuidValues @([guid]"00000000-0000-0000-0000-000000000011")
        } *>&1)
        $captured = $streamOutput | Out-String
        Assert-TestNotContains $captured $secretSummary "Assistant streams leaked the summary."
        Assert-TestNotContains $captured $environment.recordsDirectory "Assistant streams leaked the records path."
        Assert-TestNotContains $captured "fc-00000000000000000000000000000011" "Assistant streams leaked recordId."
        Assert-TestNotContains $captured "v1:sha256" "Assistant streams leaked a fingerprint."
        Assert-TestTrue (Test-Path -LiteralPath (Join-Path $environment.recordsDirectory "feishu-communication-2026-07-10.private.jsonl") -PathType Leaf) "Literal special-character path was not written."
    }

    Invoke-TestCase "真实 powershell.exe CLI 取消错误成功与输出隐私" {
        $cancelEnvironment = New-TestEnvironment $testRoot
        $cancelProcess = Invoke-TestCliProcess $assistantPath $cancelEnvironment.configPath @("q")
        Assert-TestEqual 2 $cancelProcess.exitCode "Real CLI cancel exit code is incorrect."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $cancelEnvironment.recordsDirectory -File).Count "Real CLI cancel created a record file."

        $invalidRoot = Join-Path $testRoot ("invalid-cli-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $invalidRoot -Force | Out-Null
        $invalidConfigPath = Join-Path $invalidRoot "private invalid config.json"
        Write-TestUtf8File $invalidConfigPath '{"feishuCommunication":'
        $invalidProcess = Invoke-TestCliProcess $assistantPath $invalidConfigPath @()
        Assert-TestEqual 1 $invalidProcess.exitCode "Real CLI invalid-config exit code is incorrect."
        Assert-TestNotContains $invalidProcess.combined $invalidConfigPath "Real CLI error leaked ConfigPath."
        Assert-TestNotContains $invalidProcess.combined $invalidRoot "Real CLI error leaked a private directory."
        Assert-TestNotContains $invalidProcess.combined "recordId" "Real CLI error exposed recordId diagnostics."
        Assert-TestNotContains $invalidProcess.combined "v1:sha256" "Real CLI error exposed a fingerprint."
        Assert-TestNotContains $invalidProcess.combined "recordsDirectory" "Real CLI error exposed recordsDirectory diagnostics."

        $writeFailureEnvironment = New-TestEnvironment $testRoot $true "records locked CLI"
        Assert-TestTrue (Test-FeishuPathWithin $testRoot $tempBase) "The helper test root escaped the system TEMP directory."
        Assert-TestTrue (Test-FeishuPathWithin $writeFailureEnvironment.root $testRoot) "The write-failure fixture escaped the helper test root."
        Assert-TestTrue (Test-FeishuPathWithin $writeFailureEnvironment.configPath $writeFailureEnvironment.root) "The write-failure config escaped its TEMP fixture."
        Assert-TestTrue (Test-FeishuPathWithin $writeFailureEnvironment.recordsDirectory $writeFailureEnvironment.root) "The write-failure records directory escaped its TEMP fixture."
        $writeFailureConfig = Get-Content -LiteralPath $writeFailureEnvironment.configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-TestEqual 0 @($writeFailureConfig.gitRepositories).Count "The write-failure fixture unexpectedly configured an external repository."
        Assert-TestTrue (Test-FeishuPathWithin ([string]$writeFailureConfig.outputDirectory) $writeFailureEnvironment.root) "The write-failure output setting escaped its TEMP fixture."

        $timeZoneResult = Resolve-FeishuTimeZone "Asia/Shanghai"
        Assert-TestTrue $timeZoneResult.valid "The Shanghai timezone is unavailable for the cross-midnight CLI gate."
        $shanghaiNow = [System.TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $timeZoneResult.timeZone)
        $candidateDates = @(
            $shanghaiNow.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture),
            $shanghaiNow.AddDays(1).ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
        ) | Select-Object -Unique
        $lockedPaths = New-Object System.Collections.Generic.List[string]
        $lockedRecordIds = New-Object System.Collections.Generic.List[string]
        $beforeByPath = @{}
        $locks = New-Object System.Collections.Generic.List[System.IO.FileStream]
        for ($dateIndex = 0; $dateIndex -lt $candidateDates.Count; $dateIndex++) {
            $lockedPath = Get-FeishuRecordPath $writeFailureEnvironment.recordsDirectory $candidateDates[$dateIndex]
            $lockedRecordId = "fc-8$($dateIndex.ToString('x31'))"
            Write-TestRecordFile $lockedPath @((New-TestRecord $lockedRecordId))
            [void]$lockedPaths.Add($lockedPath)
            [void]$lockedRecordIds.Add($lockedRecordId)
            $beforeByPath[$lockedPath] = [System.IO.File]::ReadAllBytes($lockedPath)
        }

        $writeFailureSummary = "Discuss fictional parser boundary ZXQJ7284"
        $writeFailureProcess = $null
        try {
            foreach ($lockedPath in @($lockedPaths.ToArray())) {
                [void]$locks.Add([System.IO.File]::Open(
                    $lockedPath,
                    [System.IO.FileMode]::Open,
                    [System.IO.FileAccess]::ReadWrite,
                    [System.IO.FileShare]::None
                ))
            }
            $writeFailureProcess = Invoke-TestCliProcess `
                -ScriptPath $assistantPath `
                -ConfigPath $writeFailureEnvironment.configPath `
                -InputLines @("peer", "collaboration", $writeFailureSummary, "discussed", "engineering", "y")
        } finally {
            foreach ($lock in @($locks.ToArray())) {
                $lock.Dispose()
            }
        }

        Assert-TestTrue ($null -ne $writeFailureProcess) "The real CLI write-failure process did not return a result."
        Assert-TestEqual 1 $writeFailureProcess.exitCode "Real CLI locked-write exit code is incorrect."
        Assert-TestEqual "录入失败；请检查本地设置、目录状态或记录文件。未写入新的沟通记录。" $writeFailureProcess.stderr.Trim() "Real CLI locked-write stderr was not the fixed generic error."
        foreach ($lockedPath in @($lockedPaths.ToArray())) {
            Assert-TestBytesEqual $beforeByPath[$lockedPath] ([System.IO.File]::ReadAllBytes($lockedPath)) "Real CLI locked-write failure changed existing bytes."
        }
        $recordFilesAfterFailure = @(Get-ChildItem -LiteralPath $writeFailureEnvironment.recordsDirectory -File)
        Assert-TestEqual $candidateDates.Count $recordFilesAfterFailure.Count "Real CLI locked-write failure created an unexpected daily file."

        foreach ($privateMarker in @(
            $writeFailureSummary,
            $writeFailureEnvironment.configPath,
            $writeFailureEnvironment.recordsDirectory,
            $writeFailureEnvironment.root,
            $assistantPath,
            $repositoryRoot
        )) {
            Assert-TestNotContains $writeFailureProcess.combined $privateMarker "Real CLI locked-write output leaked a private value or path."
        }
        foreach ($recordId in @($lockedRecordIds.ToArray())) {
            Assert-TestNotContains $writeFailureProcess.combined $recordId "Real CLI locked-write output leaked a recordId."
        }
        foreach ($diagnosticMarker in @(
            "safeSummary",
            "ConfigPath",
            "recordsDirectory",
            "recordId",
            "fingerprint",
            "v1:sha256",
            "CategoryInfo",
            "FullyQualifiedErrorId",
            "ScriptStackTrace",
            "所在位置",
            "At line:",
            "Add-FeishuCommunication.ps1",
            "FeishuCommunication.Common.ps1",
            "System.IO.",
            "IOException",
            "Exception",
            "because it is being used",
            "另一个进程"
        )) {
            Assert-TestNotContains $writeFailureProcess.combined $diagnosticMarker "Real CLI locked-write output exposed private or PowerShell diagnostics."
        }

        $unexpectedOutput = $writeFailureProcess.combined
        foreach ($allowedFragment in @(
            "交互终端中的摘要通过 Read-Host 输入，不进入普通 PSReadLine 命令历史；终端转录或审计仍可能记录输入。",
            "沟通对象角色（mentor / peer，q 取消）",
            "沟通类型（technical_discussion / collaboration / requirement_confirmation / conclusion_confirmation，q 取消）",
            "沟通结果（discussed / confirmed / pending / blocked，q 取消）",
            "范围（engineering / mixed / private；直接回车默认 mixed；q 取消）",
            "确认写入一条本地私有沟通记录？[y/N]",
            "录入失败；请检查本地设置、目录状态或记录文件。未写入新的沟通记录。",
            "peer",
            "collaboration",
            "discussed",
            "engineering",
            "y"
        )) {
            $unexpectedOutput = $unexpectedOutput.Replace($allowedFragment, "")
        }
        $unexpectedOutput = [regex]::Replace($unexpectedOutput, '[\s:：]+', '')
        Assert-TestEqual "" $unexpectedOutput "Real CLI locked-write output contained text outside fixed prompts and the generic error."

        $successEnvironment = New-TestEnvironment $testRoot $true "records CLI private"
        $safeSummary = "Discuss fictional collaboration boundary"
        $successProcess = Invoke-TestCliProcess `
            -ScriptPath $assistantPath `
            -ConfigPath $successEnvironment.configPath `
            -InputLines @("peer", "collaboration", $safeSummary, "confirmed", "engineering", "y")
        Assert-TestEqual 0 $successProcess.exitCode "Real CLI success exit code is incorrect."
        $recordFiles = @(Get-ChildItem -LiteralPath $successEnvironment.recordsDirectory -File)
        Assert-TestEqual 1 $recordFiles.Count "Real CLI success did not create exactly one JSONL file."
        $records = @(Get-TestRecords $recordFiles[0].FullName)
        Assert-TestEqual 1 $records.Count "Real CLI output is not valid one-record JSONL."
        $record = $records[0]
        $expectedFields = @(Get-FeishuCommunicationSchemaFields)
        $actualFields = @($record.PSObject.Properties.Name)
        Assert-TestEqual $expectedFields.Count $actualFields.Count "Real CLI record field count is incorrect."
        for ($fieldIndex = 0; $fieldIndex -lt $expectedFields.Count; $fieldIndex++) {
            Assert-TestEqual $expectedFields[$fieldIndex] $actualFields[$fieldIndex] "Real CLI record field order is incorrect."
        }
        Assert-TestEqual 1 $record.schemaVersion "Real CLI schemaVersion is incorrect."
        Assert-TestTrue ([string]$record.recordId -cmatch '^fc-[0-9a-f]{32}$') "Real CLI recordId shape is incorrect."
        Assert-TestTrue ([string]$record.occurredAt -cmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}\+08:00$') "Real CLI occurredAt value is incorrect."
        Assert-TestEqual "peer" $record.counterpartyRole "Real CLI counterpartyRole is incorrect."
        Assert-TestEqual "collaboration" $record.communicationType "Real CLI communicationType is incorrect."
        Assert-TestEqual $safeSummary $record.safeSummary "Real CLI safeSummary is incorrect."
        Assert-TestEqual "confirmed" $record.outcome "Real CLI outcome is incorrect."
        Assert-TestEqual "engineering" $record.scope "Real CLI scope is incorrect."
        $fingerprint = Get-FeishuCommunicationFingerprint $record
        Assert-TestNotContains $successProcess.combined $safeSummary "Real CLI output leaked safeSummary."
        Assert-TestNotContains $successProcess.combined ([string]$record.recordId) "Real CLI output leaked recordId."
        Assert-TestNotContains $successProcess.combined $successEnvironment.recordsDirectory "Real CLI output leaked recordsDirectory."
        Assert-TestNotContains $successProcess.combined $fingerprint "Real CLI output leaked fingerprint."
    }

    Invoke-TestCase "统一退出码映射" {
        Assert-TestEqual 0 (New-FeishuAssistantResult "Success" "fixture").exitCode "Success exit code changed."
        Assert-TestEqual 1 (New-FeishuAssistantResult "Error" "fixture").exitCode "Error exit code changed."
        Assert-TestEqual 2 (New-FeishuAssistantResult "Cancelled" "fixture").exitCode "Cancelled exit code changed."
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
Write-Host "All Feishu communication assistant tests passed."
