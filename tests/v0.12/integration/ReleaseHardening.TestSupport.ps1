$script:RHRepositoryRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$script:RHGeneratorPath = Join-Path $script:RHRepositoryRoot "scripts\New-InternDailyDraft.ps1"
$script:RHWindowsPowerShell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$script:RHUtf8NoBom = New-Object System.Text.UTF8Encoding($false, $true)

function Write-RHText {
    param(
        [string]$Path,
        [AllowEmptyString()]
        [string]$Text
    )

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Text, $script:RHUtf8NoBom)
}

function Write-RHJson {
    param(
        [string]$Path,
        [object]$Value
    )

    Write-RHText $Path ($Value | ConvertTo-Json -Depth 64)
}

function New-RHConfig {
    param(
        [string]$OutputDirectory,
        [string]$SessionsDirectory = "",
        [bool]$CodexEnabled = $false,
        [object[]]$GitRepositories = @()
    )

    return [ordered]@{
        outputDirectory = $OutputDirectory
        gitRepositories = @($GitRepositories)
        codex = [ordered]@{
            enabled = $CodexEnabled
            sessionsDirectory = $SessionsDirectory
            includeRecentDays = 1
            parseSessionContent = $true
            maxSessions = 0
            maxSessionLines = 1200
            maxTitleChars = 80
            maxDetailsChars = 300
        }
        feishu = [ordered]@{
            enabled = $false
        }
        feishuCommunication = [ordered]@{
            enabled = $false
        }
        feishuReadOnlyCollection = [ordered]@{
            enabled = $false
        }
        feishuEventReceiver = [ordered]@{
            enabled = $false
        }
        github = [ordered]@{
            enabled = $false
            useGhCli = $false
        }
        summary = [ordered]@{
            enabled = $true
            maxItems = 3
        }
        deduplication = [ordered]@{
            enabled = $true
        }
        filters = [ordered]@{
            includeKeywords = @("INCLUDE", "intern-skill", "test")
            projectKeywords = @("intern-skill")
            excludeKeywords = @("EXCLUDE")
        }
    }
}

function ConvertTo-RHQuotedArgument {
    param([string]$Value)

    return '"' + $Value.Replace('"', '\"') + '"'
}

function Start-RHGeneratorProcess {
    param(
        [string]$ConfigPath,
        [string]$Date
    )

    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $script:RHWindowsPowerShell
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.Arguments = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", (ConvertTo-RHQuotedArgument $script:RHGeneratorPath),
        "-ConfigPath", (ConvertTo-RHQuotedArgument $ConfigPath),
        "-Date", $Date
    ) -join " "
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    if (-not $process.Start()) {
        throw "Generator process did not start."
    }
    return $process
}

function Complete-RHGeneratorProcess {
    param([Diagnostics.Process]$Process)

    $stdout = $Process.StandardOutput.ReadToEnd()
    $stderr = $Process.StandardError.ReadToEnd()
    $Process.WaitForExit()
    return [pscustomobject][ordered]@{
        exitCode = [int]$Process.ExitCode
        stdout = $stdout
        stderr = $stderr
    }
}

function Invoke-RHGenerator {
    param(
        [string]$ConfigPath,
        [string]$Date
    )

    return Complete-RHGeneratorProcess (
        Start-RHGeneratorProcess -ConfigPath $ConfigPath -Date $Date
    )
}

function Read-RHAudit {
    param(
        [string]$OutputDirectory,
        [string]$Date
    )

    $path = Join-Path $OutputDirectory ("intern-log-{0}.audit.json" -f $Date)
    $bytes = [IO.File]::ReadAllBytes($path)
    $offset = 0
    if ($bytes.Length -ge 3 -and
        $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $offset = 3
    }
    $text = $script:RHUtf8NoBom.GetString($bytes, $offset, $bytes.Length - $offset)
    return ($text | ConvertFrom-Json -ErrorAction Stop)
}

function New-RHSessionRecord {
    param(
        [string]$Timestamp,
        [string]$Type,
        [string]$Role = "",
        [string]$Text = "",
        [object]$ExitCode = $null,
        [string]$ResultKind = "",
        [string]$RecordType = "",
        [string]$CallId = "",
        [string]$Name = "",
        [string]$Arguments = ""
    )

    $payload = [ordered]@{
        type = $Type
    }
    if (-not [string]::IsNullOrWhiteSpace($Role)) {
        $payload.role = $Role
    }
    if (-not [string]::IsNullOrWhiteSpace($Text)) {
        $payload.content = @([ordered]@{ text = $Text })
    }
    if ($null -ne $ExitCode) {
        $payload.exitCode = $ExitCode
    }
    if (-not [string]::IsNullOrWhiteSpace($ResultKind)) {
        $payload.resultKind = $ResultKind
    }
    if (-not [string]::IsNullOrWhiteSpace($CallId)) {
        $payload.call_id = $CallId
    }
    if (-not [string]::IsNullOrWhiteSpace($Name)) {
        $payload.name = $Name
    }
    if (-not [string]::IsNullOrWhiteSpace($Arguments)) {
        $payload.arguments = $Arguments
    }
    $record = [ordered]@{
        timestamp = $Timestamp
        payload = $payload
    }
    if (-not [string]::IsNullOrWhiteSpace($RecordType)) {
        $record.type = $RecordType
    }
    return ($record | ConvertTo-Json -Depth 16 -Compress)
}

function Assert-RHTrue {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Assert-RHEqual {
    param(
        [object]$Expected,
        [object]$Actual,
        [string]$Message
    )

    if ([string]$Expected -cne [string]$Actual) {
        throw "$Message Expected=$Expected Actual=$Actual"
    }
}
