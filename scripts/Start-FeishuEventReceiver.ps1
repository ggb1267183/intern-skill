[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [switch]$ConnectionProbe,
    [ValidateRange(0, 86400)][int]$DurationSeconds = 0
)

$ErrorActionPreference = "Stop"
$script:FeishuEventReceiverRoot = $PSScriptRoot
$script:FeishuEventReceiverRepositoryRoot = Split-Path -Parent $PSScriptRoot

foreach ($name in @(
    "FeishuCommunication.Common.ps1",
    "InternCredential.Common.ps1",
    "DeepSeekCommunicationExtraction.Common.ps1",
    "FeishuReadOnly.Common.ps1",
    "FeishuEventSettings.Common.ps1",
    "FeishuEventState.Common.ps1"
)) {
    . (Join-Path $PSScriptRoot $name)
}
. (Join-Path $PSScriptRoot "Collect-FeishuDailyCommunication.ps1") -ConfigPath $ConfigPath
. (Join-Path $PSScriptRoot "FeishuEventWorker.Common.ps1")

function New-FeishuEventReceiverRandomToken {
    $bytes = New-Object byte[] 32
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $random.GetBytes($bytes)
        return ([Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_'))
    } finally {
        $random.Dispose()
        [Array]::Clear($bytes, 0, $bytes.Length)
    }
}

function ConvertTo-FeishuEventReceiverProcessArgument {
    param([string]$Value)

    if ($null -eq $Value) { $Value = "" }
    $builder = New-Object Text.StringBuilder
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]92) { $slashes++; continue }
        if ($character -eq [char]34) {
            if ($slashes -gt 0) { [void]$builder.Append(('\' * ($slashes * 2))) }
            [void]$builder.Append('\"')
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) { [void]$builder.Append(('\' * $slashes)); $slashes = 0 }
        [void]$builder.Append($character)
    }
    if ($slashes -gt 0) { [void]$builder.Append(('\' * ($slashes * 2))) }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Get-FeishuEventReceiverNodeRuntime {
    param([string]$RepositoryRoot)

    try {
        $node = Get-Command node -CommandType Application -ErrorAction Stop
        $bridge = Join-Path $RepositoryRoot "scripts\FeishuEventBridge.cjs"
        $sdkManifest = Join-Path $RepositoryRoot "node_modules\@larksuiteoapi\node-sdk\package.json"
        if (-not (Test-Path -LiteralPath $bridge -PathType Leaf) -or
            -not (Test-Path -LiteralPath $sdkManifest -PathType Leaf)) { throw "invalid" }
        $manifestText = [IO.File]::ReadAllText($sdkManifest, (New-Object Text.UTF8Encoding($false, $true)))
        $manifest = ConvertFrom-InternCredentialStrictJson $manifestText
        if (-not $manifest.valid -or -not ($manifest.value.name -is [string]) -or
            [string]$manifest.value.name -cne "@larksuiteoapi/node-sdk" -or
            -not ($manifest.value.version -is [string]) -or [string]$manifest.value.version -cne "1.70.0") {
            throw "invalid"
        }
        return [pscustomobject]@{ valid = $true; executable = [string]$node.Source; bridge = $bridge }
    } catch {
        return [pscustomobject]@{ valid = $false; executable = ""; bridge = "" }
    }
}

function Open-FeishuEventReceiverLock {
    param([string]$StateDirectory)

    $handle = $null
    try {
        $path = Join-Path $StateDirectory ".feishu-event-receiver.lock"
        if (-not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $path)) {
            throw "invalid"
        }
        $handle = Open-FeishuReadOnlyAtomicLockHandle $path
        if ($null -eq $handle -or -not [bool]$handle.IsSafeRegularSingleLink()) { throw "invalid" }
        $matches = $false
        for ($attempt = 0; $attempt -lt 50; $attempt++) {
            if ([bool]$handle.MatchesPath($path)) {
                $matches = $true
                break
            }
            [Threading.Thread]::Sleep(1)
        }
        if (-not $matches -or
            -not (Test-FeishuEventStateStorage -StateDirectory $StateDirectory -Path $path -RequireExisting $true)) {
            if ([bool]$handle.CreatedNew) { [void]$handle.MarkDelete() }
            throw "invalid"
        }
        return $handle
    } catch {
        if ($null -ne $handle) { $handle.Dispose() }
        return $null
    }
}

function New-FeishuEventReceiverPipeSecurity {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        if ($null -eq $identity -or $null -eq $identity.User) { throw "invalid" }
        $sid = $identity.User
        $security = New-Object IO.Pipes.PipeSecurity
        $security.SetOwner($sid)
        $security.SetAccessRuleProtection($true, $false)
        $rule = New-Object IO.Pipes.PipeAccessRule(
            $sid,
            [IO.Pipes.PipeAccessRights]::FullControl,
            [Security.AccessControl.AccessControlType]::Allow
        )
        $security.AddAccessRule($rule)
        $owner = $security.GetOwner([Security.Principal.SecurityIdentifier])
        $rules = @($security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
        if ($null -eq $owner -or $owner.Value -cne $sid.Value -or
            -not $security.AreAccessRulesProtected -or $rules.Count -ne 1 -or
            $rules[0].IdentityReference.Value -cne $sid.Value -or
            $rules[0].AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow -or
            (([int64]$rules[0].PipeAccessRights -band [int64][IO.Pipes.PipeAccessRights]::FullControl) -ne
             [int64][IO.Pipes.PipeAccessRights]::FullControl)) {
            throw "invalid"
        }
        return $security
    } catch {
        throw "invalid"
    }
}

function New-FeishuEventReceiverPipe {
    param([string]$PipeName)

    if ($PipeName -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$') { throw "invalid" }
    $security = New-FeishuEventReceiverPipeSecurity
    return New-Object IO.Pipes.NamedPipeServerStream -ArgumentList @(
        $PipeName,
        [IO.Pipes.PipeDirection]::InOut,
        1,
        [IO.Pipes.PipeTransmissionMode]::Byte,
        [IO.Pipes.PipeOptions]::Asynchronous,
        4096,
        262144,
        $security
    )
}

function Wait-FeishuEventReceiverPipeConnection {
    param([IO.Pipes.NamedPipeServerStream]$Pipe, [int]$TimeoutMilliseconds)

    $async = $null
    try {
        $async = $Pipe.BeginWaitForConnection($null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMilliseconds)) { return $false }
        $Pipe.EndWaitForConnection($async)
        return $Pipe.IsConnected
    } catch {
        return $false
    } finally {
        if ($null -ne $async -and $null -ne $async.AsyncWaitHandle) { $async.AsyncWaitHandle.Close() }
    }
}

function Wait-FeishuEventReceiverLine {
    param(
        [IO.StreamReader]$Reader,
        [AllowNull()][object]$PendingTask,
        [int]$TimeoutMilliseconds
    )

    $task = $PendingTask
    if ($null -eq $task) { $task = $Reader.ReadLineAsync() }
    try {
        if (-not $task.Wait($TimeoutMilliseconds)) {
            return [pscustomobject]@{ completed = $false; line = $null; task = $task }
        }
        return [pscustomobject]@{ completed = $true; line = [string]$task.Result; task = $null }
    } catch {
        return [pscustomobject]@{ completed = $true; line = $null; task = $null }
    }
}

function Stop-FeishuEventReceiverBridgeProcess {
    param([AllowNull()][object]$BridgeProcess)

    if ($null -eq $BridgeProcess) { return }
    $process = $BridgeProcess.process
    $discardedOutput = $null
    if ($null -ne $process) {
        try {
            if (-not $process.HasExited) { $process.Kill() }
        } catch { }
        try { [void]$process.WaitForExit(5000) } catch { }
    }
    foreach ($task in @($BridgeProcess.stdoutTask, $BridgeProcess.stderrTask)) {
        if ($null -eq $task) { continue }
        try {
            if ($task.Wait(1000)) { $discardedOutput = [string]$task.GetAwaiter().GetResult() }
        } catch { }
        $discardedOutput = $null
    }
    if ($null -ne $process) { try { $process.Dispose() } catch { } }
    $process = $null
}

function Start-FeishuEventReceiverBridgeProcess {
    param(
        [string]$NodeExecutable,
        [string]$BridgePath,
        [string]$RepositoryRoot,
        [string]$AppId,
        [string]$AppSecret,
        [string]$PipeName,
        [string]$HandshakeToken,
        [int]$QueueCapacity
    )

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $NodeExecutable
    $startInfo.Arguments = ConvertTo-FeishuEventReceiverProcessArgument $BridgePath
    $startInfo.WorkingDirectory = $RepositoryRoot
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [Text.Encoding]::ASCII
    $startInfo.StandardErrorEncoding = [Text.Encoding]::ASCII

    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    $bootstrap = $null
    $stdinWriter = $null
    $stdoutTask = $null
    $stderrTask = $null
    $processStarted = $false
    try {
        if (-not $process.Start()) { throw "invalid" }
        $processStarted = $true
        $stdinWriter = $process.StandardInput
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $bootstrap = [pscustomobject][ordered]@{
            appId = $AppId
            appSecret = $AppSecret
            pipeName = $PipeName
            handshakeToken = $HandshakeToken
            queueCapacity = $QueueCapacity
        } | ConvertTo-Json -Compress
        $stdinWriter.Write($bootstrap)
        $stdinWriter.Close()
        $stdinWriter = $null
        return [pscustomobject]@{ process = $process; stdoutTask = $stdoutTask; stderrTask = $stderrTask }
    } catch {
        if ($null -ne $stdinWriter) { try { $stdinWriter.Dispose() } catch { } }
        if ($processStarted) {
            Stop-FeishuEventReceiverBridgeProcess ([pscustomobject]@{
                process = $process
                stdoutTask = $stdoutTask
                stderrTask = $stderrTask
            })
        } else {
            try { $process.Dispose() } catch { }
        }
        throw "invalid"
    } finally {
        $bootstrap = $null
        $stdinWriter = $null
        $stdoutTask = $null
        $stderrTask = $null
        $AppId = $null
        $AppSecret = $null
    }
}

function Get-FeishuEventReceiverBridgeFailureStage {
    param([AllowNull()][object]$BridgeProcess)

    $stderrText = $null
    try {
        if ($null -eq $BridgeProcess -or $null -eq $BridgeProcess.process -or
            -not $BridgeProcess.process.HasExited -or $null -eq $BridgeProcess.stderrTask -or
            -not $BridgeProcess.stderrTask.Wait(1000)) { return "" }
        $stderrText = [string]$BridgeProcess.stderrTask.GetAwaiter().GetResult()
        $match = [regex]::Match(
            $stderrText,
            '\AFEISHU_EVENT_BRIDGE_FAILED;STAGE=(ARGS|SDK_LOAD|STDIN_READ|STARTUP_PARSE|STARTUP_INPUT|STARTUP_LINES|STARTUP_JSON|STARTUP_DUPLICATE_KEY|STARTUP_SHAPE|STARTUP_APP_ID|STARTUP_APP_SECRET|STARTUP_PIPE_NAME|STARTUP_HANDSHAKE_TOKEN|STARTUP_QUEUE_CAPACITY|PIPE_CREATE|PIPE_CONNECT|BRIDGE_CREATE|BRIDGE_START|PIPE_RUNTIME|SHUTDOWN|INTERNAL)\r?\n\z',
            [Text.RegularExpressions.RegexOptions]::CultureInvariant
        )
        if (-not $match.Success) { return "" }
        return $match.Groups[1].Value.ToLowerInvariant()
    } catch {
        return ""
    } finally {
        $stderrText = $null
    }
}

function Get-FeishuEventReceiverTimeZone {
    foreach ($id in @("China Standard Time", "Asia/Shanghai")) {
        try { return [TimeZoneInfo]::FindSystemTimeZoneById($id) } catch { }
    }
    throw "invalid"
}

function Get-FeishuEventReceiverDate {
    param([string]$Timestamp, [TimeZoneInfo]$TimeZone)

    $instant = [DateTimeOffset]::ParseExact(
        $Timestamp,
        "o",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None
    )
    return [TimeZoneInfo]::ConvertTime($instant, $TimeZone).ToString(
        "yyyy-MM-dd",
        [Globalization.CultureInfo]::InvariantCulture
    )
}

function Get-FeishuEventReceiverDateStartUtc {
    param([string]$Date, [TimeZoneInfo]$TimeZone)

    $local = [DateTime]::ParseExact($Date, "yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture)
    $unspecified = [DateTime]::SpecifyKind($local, [DateTimeKind]::Unspecified)
    return [TimeZoneInfo]::ConvertTimeToUtc($unspecified, $TimeZone).ToString(
        "o",
        [Globalization.CultureInfo]::InvariantCulture
    )
}

function Test-FeishuEventReceiverAuthorization {
    param(
        [string]$ConfigPath,
        [string]$ConfigHash,
        [object]$Settings,
        [object]$EventSettings,
        [object]$FeishuCredential,
        [object]$ModelCredential,
        [object]$HmacCredential
    )

    try {
        $configRead = Read-FeishuLocalConfig $ConfigPath
        if (-not $configRead.valid -or (Get-FeishuReadOnlyCanonicalHash $configRead.value) -cne $ConfigHash) { return $false }
        $current = Get-FeishuReadOnlySettings $configRead.value $script:FeishuEventReceiverRepositoryRoot
        $currentEvent = Get-FeishuEventReceiverSettings $configRead.value $script:FeishuEventReceiverRepositoryRoot
        if ([string]$current.status -cne "configured" -or [string]$currentEvent.status -cne "configured" -or
            [string]$current.model -cne [string]$Settings.model -or
            [string]$currentEvent.sdkVersion -cne [string]$EventSettings.sdkVersion) { return $false }
        $latestFeishu = Get-InternCredential -Reference $current.credentialReference
        $latestModel = Get-InternCredential -Reference $current.modelCredentialReference
        $latestHmac = Get-InternCredential -Reference $current.hmacCredentialReference
        $history = Get-InternCredential -Reference $current.messageHistoryAssertionReference
        $modelPolicy = Get-InternCredential -Reference $current.modelDataPolicyAssertionReference
        if ([string]$latestFeishu.credentialInstanceId -cne [string]$FeishuCredential.credentialInstanceId -or
            [int]$latestFeishu.generation -ne [int]$FeishuCredential.generation -or
            [string]$latestModel.credentialInstanceId -cne [string]$ModelCredential.credentialInstanceId -or
            [string]$latestHmac.credentialInstanceId -cne [string]$HmacCredential.credentialInstanceId -or
            -not (Test-FeishuReadOnlyUserScopeContract @($latestFeishu.scopes) $current.groupCoverageMode)) { return $false }
        $now = [DateTimeOffset]::UtcNow
        return [bool]((Test-FeishuReadOnlyLocalPolicyAssertion $history "message_history" $ConfigHash $current $latestFeishu $latestModel $now) -and
            (Test-FeishuReadOnlyLocalPolicyAssertion $modelPolicy "model_data_policy" $ConfigHash $current $latestFeishu $latestModel $now))
    } catch {
        return $false
    }
}

function Get-FeishuEventReceiverAllowedGroups {
    param(
        [object]$Credential,
        [object]$Settings,
        [string]$CredentialReference
    )

    $started = [DateTimeOffset]::UtcNow
    $runtimeProbe = { param($Value); return ([DateTimeOffset]::UtcNow - $started).TotalSeconds }.GetNewClosure()
    $sleep = { param($Seconds); if ([int]$Seconds -gt 0) { Start-Sleep -Seconds ([int]$Seconds) } }
    $http = { param($Request); return Invoke-FeishuReadOnlyDefaultHttp $Request }
    $clock = { return [DateTimeOffset]::UtcNow }
    $updater = { param($Value); return Update-InternCredentialUserOAuth -Reference $CredentialReference -Credential $Value }.GetNewClosure()
    $transaction = {
        param($Action)
        return Invoke-InternCredentialUserOAuthTransaction -Reference $CredentialReference -Action $Action -LockTimeoutMilliseconds 120000
    }.GetNewClosure()
    $token = Get-FeishuReadOnlyAccessToken `
        $Credential $http $sleep ([int]$Settings.limits.maxRetries) $started $runtimeProbe 120 `
        $updater $transaction $clock
    if (-not $token.success) {
        return [pscustomobject]@{ success = $false; partial = $true; credential = $Credential; ids = $null }
    }
    $identity = Get-FeishuReadOnlyUserIdentity `
        ([string]$token.token) $http $sleep ([int]$Settings.limits.maxRetries) $started $runtimeProbe 120
    if (-not $identity.success -or [string]$identity.openId -cne [string]$token.credential.userOpenId -or
        [string]$identity.tenantKey -cne [string]$token.credential.tenantKey) {
        return [pscustomobject]@{ success = $false; partial = $true; credential = $token.credential; ids = $null }
    }
    $limits = [pscustomobject]@{ maxPages = [int]$Settings.limits.maxPages; maxRetries = [int]$Settings.limits.maxRetries }
    $groups = Get-FeishuReadOnlyGroupChats `
        ([string]$token.token) @($Settings.excludedChatIds) $limits $http $sleep $started $runtimeProbe 120 `
        -AuthorizationValidator { return $true }
    $set = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($chat in @($groups.chats)) {
        if ($chat.chatId -is [string] -and [string]$chat.chatId -cmatch '^oc_[A-Za-z0-9_-]{4,256}$') {
            [void]$set.Add([string]$chat.chatId)
        }
    }
    return [pscustomobject]@{
        success = ($set.Count -gt 0)
        partial = (-not [bool]$groups.success)
        credential = $token.credential
        ids = $set
    }
}

function Write-FeishuEventReceiverState {
    param(
        [object]$State,
        [object]$Settings,
        [string]$ConfigHash,
        [byte[]]$HmacKey
    )

    $write = Write-FeishuEventStateAtomic `
        -StateDirectory ([string]$Settings.stateDirectory) -Date ([string]$State.date) `
        -ConfigHash $ConfigHash -State $State -HmacKey $HmacKey
    return [bool]$write.valid
}

function Get-FeishuEventReceiverState {
    param(
        [hashtable]$Cache,
        [string]$Date,
        [string]$ConfigHash,
        [object]$Settings,
        [byte[]]$HmacKey,
        [DateTimeOffset]$Now
    )

    if ($Cache.ContainsKey($Date)) { return $Cache[$Date] }
    $read = Read-FeishuEventState `
        -StateDirectory ([string]$Settings.stateDirectory) -Date $Date `
        -ConfigHash $ConfigHash -HmacKey $HmacKey
    if ($read.valid) {
        $state = Apply-FeishuEventStateControl `
            -State $read.value -Control "restart" -OccurredAt $Now -HmacKey $HmacKey
    } elseif ([string]$read.status -ceq "missing") {
        $state = New-FeishuEventStateObject -Date $Date -ConfigHash $ConfigHash -HmacKey $HmacKey -Now $Now
    } else {
        throw "invalid"
    }
    if (-not (Write-FeishuEventReceiverState $state $Settings $ConfigHash $HmacKey)) { throw "invalid" }
    $Cache[$Date] = $state
    return $state
}

function Set-FeishuEventReceiverState {
    param(
        [hashtable]$Cache,
        [object]$State,
        [object]$Settings,
        [string]$ConfigHash,
        [byte[]]$HmacKey
    )

    if (Write-FeishuEventReceiverState $State $Settings $ConfigHash $HmacKey) {
        $Cache[[string]$State.date] = $State
        return $true
    }
    try {
        $failed = Apply-FeishuEventStateControl `
            -State $State -Control "state_write_failure" -OccurredAt ([DateTimeOffset]::UtcNow) -HmacKey $HmacKey
        if (Write-FeishuEventReceiverState $failed $Settings $ConfigHash $HmacKey) {
            $Cache[[string]$failed.date] = $failed
        }
    } catch { }
    return $false
}

function Get-FeishuEventReceiverPriorStates {
    param(
        [hashtable]$Cache,
        [string]$CurrentDate,
        [string]$ConfigHash,
        [object]$Settings,
        [byte[]]$HmacKey
    )

    $states = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $valid = $true
    try {
        if (-not (Test-FeishuEventDate $CurrentDate) -or
            -not (Test-FeishuReadOnlyPrivateDirectoryOwner ([string]$Settings.stateDirectory))) {
            throw "invalid"
        }
        $current = [DateTime]::ParseExact(
            $CurrentDate, "yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture
        )
        $minimum = $current.AddDays(-30).ToString("yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture)
        foreach ($date in @($Cache.Keys | Sort-Object)) {
            if ([string]$date -cge $CurrentDate) { continue }
            if ([string]$date -clt $minimum) { $valid = $false; continue }
            [void]$states.Add($Cache[$date])
            $seen[[string]$date] = $true
        }
        $files = New-Object System.Collections.Generic.List[object]
        foreach ($path in @([IO.Directory]::EnumerateFiles(
            [string]$Settings.stateDirectory,
            "feishu-event-*.state.json",
            [IO.SearchOption]::TopDirectoryOnly
        ))) {
            $name = [IO.Path]::GetFileName($path)
            if ($name -cnotmatch '^feishu-event-(\d{4}-\d{2}-\d{2})\.state\.json$') { continue }
            $date = [string]$Matches[1]
            if (-not (Test-FeishuEventDate $date)) { $valid = $false; continue }
            [void]$files.Add([pscustomobject]@{ date = $date; path = $path })
            if ($files.Count -gt 64) {
                return [pscustomobject]@{ valid = $false; states = @($states.ToArray()) }
            }
        }
        foreach ($entry in @($files.ToArray() | Sort-Object -Property date)) {
            $date = [string]$entry.date
            if ($date -cge $CurrentDate -or $seen.ContainsKey($date)) { continue }
            if ($date -clt $minimum) { $valid = $false; continue }
            $read = Read-FeishuEventState `
                -StateDirectory ([string]$Settings.stateDirectory) -Date $date `
                -ConfigHash $ConfigHash -HmacKey $HmacKey
            if (-not $read.valid) {
                $valid = $false
                continue
            }
            $Cache[$date] = $read.value
            [void]$states.Add($read.value)
            $seen[$date] = $true
        }
        if ($states.Count -gt 30) { $valid = $false }
        return [pscustomobject]@{ valid = $valid; states = @($states.ToArray()) }
    } catch {
        return [pscustomobject]@{ valid = $false; states = @() }
    }
}

$bridgeProcess = $null
$pipe = $null
$reader = $null
$receiverLock = $null
$hmacKey = $null
$handshakeToken = ""
$pipeName = ""
$exitCode = 1
$failureStage = "bootstrap"
try {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
        [IO.Path]::GetFileName($ConfigPath) -cne "config.local.json") { throw "invalid" }
    $runtime = Get-FeishuEventReceiverNodeRuntime $script:FeishuEventReceiverRepositoryRoot
    if (-not $runtime.valid) {
        [Console]::Error.WriteLine("Feishu event receiver dependency is unavailable.")
        exit 3
    }
    $failureStage = "config"
    $configRead = Read-FeishuLocalConfig $ConfigPath
    if (-not $configRead.valid) { throw "invalid" }
    $config = $configRead.value
    $configHash = Get-FeishuReadOnlyCanonicalHash $config
    $settings = Get-FeishuReadOnlySettings $config $script:FeishuEventReceiverRepositoryRoot
    if ([string]$settings.status -cne "configured") { throw "invalid" }
    $eventSettings = Get-FeishuEventReceiverSettings $config $script:FeishuEventReceiverRepositoryRoot
    if (-not $ConnectionProbe -and [string]$eventSettings.status -cne "configured") { throw "invalid" }

    $feishuCredential = Get-InternCredential -Reference $settings.credentialReference
    if ([string]$feishuCredential.kind -cne "feishu_user_oauth" -or
        [string]$feishuCredential.clientId -cne [string]$settings.expectedFeishuAppId) { throw "invalid" }
    $queueCapacity = $(if ($ConnectionProbe) { 256 } else { [int]$eventSettings.queueCapacity })

    $failureStage = "receiver_lock"
    $receiverLock = Open-FeishuEventReceiverLock $settings.stateDirectory
    if ($null -eq $receiverLock) { throw "invalid" }

    if (-not $ConnectionProbe) {
        $failureStage = "config"
        $modelCredential = Get-InternCredential -Reference $settings.modelCredentialReference
        $hmacCredential = Get-InternCredential -Reference $settings.hmacCredentialReference
        if ([string]$modelCredential.kind -cne "deepseek_api_key" -or [string]$hmacCredential.kind -cne "hmac_key") { throw "invalid" }
        $hmacKey = ConvertTo-FeishuReadOnlyHmacKey $hmacCredential.key
        $groups = Get-FeishuEventReceiverAllowedGroups `
            -Credential $feishuCredential -Settings $settings `
            -CredentialReference ([string]$settings.credentialReference)
        if (-not $groups.success) { throw "invalid" }
        $feishuCredential = $groups.credential
        $allowedChatIds = $(if ($groups.partial) { $null } else { $groups.ids })
        $allowedGroupsValidUntil = [DateTimeOffset]::UtcNow.AddSeconds(60)
        if (-not (Test-FeishuEventReceiverAuthorization `
            -ConfigPath $ConfigPath -ConfigHash $ConfigHash -Settings $settings `
            -EventSettings $eventSettings -FeishuCredential $feishuCredential `
            -ModelCredential $modelCredential -HmacCredential $hmacCredential)) { throw "invalid" }
    }

    $failureStage = "pipe_create"
    $pipeName = "intern-skill-feishu-event-" + [guid]::NewGuid().ToString("N")
    $handshakeToken = New-FeishuEventReceiverRandomToken
    $pipe = New-FeishuEventReceiverPipe $pipeName
    $failureStage = "bridge_start"
    $bridgeProcess = Start-FeishuEventReceiverBridgeProcess `
        -NodeExecutable $runtime.executable -BridgePath $runtime.bridge `
        -RepositoryRoot $script:FeishuEventReceiverRepositoryRoot `
        -AppId ([string]$feishuCredential.clientId) -AppSecret ([string]$feishuCredential.clientSecret) `
        -PipeName $pipeName -HandshakeToken $handshakeToken -QueueCapacity $queueCapacity
    $failureStage = "pipe_connect"
    if (-not (Wait-FeishuEventReceiverPipeConnection $pipe 15000)) {
        $bridgeFailureStage = Get-FeishuEventReceiverBridgeFailureStage $bridgeProcess
        if (-not [string]::IsNullOrWhiteSpace($bridgeFailureStage)) {
            $failureStage = "bridge_" + $bridgeFailureStage
        }
        throw "invalid"
    }
    $failureStage = "handshake"
    $reader = New-Object IO.StreamReader($pipe, (New-Object Text.UTF8Encoding($false, $true)), $false, 4096, $true)
    $handshakeRead = Wait-FeishuEventReceiverLine $reader $null 5000
    if (-not $handshakeRead.completed -or -not (ConvertFrom-FeishuEventProtocolHandshake $handshakeRead.line $handshakeToken)) {
        $bridgeFailureStage = Get-FeishuEventReceiverBridgeFailureStage $bridgeProcess
        if (-not [string]::IsNullOrWhiteSpace($bridgeFailureStage)) {
            $failureStage = "bridge_" + $bridgeFailureStage
        }
        throw "invalid"
    }
    $handshakeToken = ""
    $failureStage = "sdk_ready"

    if ($ConnectionProbe -and $DurationSeconds -eq 0) { $DurationSeconds = 300 }
    $startedAt = [DateTimeOffset]::UtcNow
    $deadline = $(if ($DurationSeconds -gt 0) { $startedAt.AddSeconds($DurationSeconds) } else { [DateTimeOffset]::MaxValue })
    $pendingRead = $null
    $readySeen = $false
    $connectionReadyAt = [DateTimeOffset]::MinValue
    $timeZone = Get-FeishuEventReceiverTimeZone
    $states = @{}
    $eventsCommitted = 0
    $candidatesCommitted = 0
    $lastAuthorizationCheck = [DateTimeOffset]::UtcNow
    while ([DateTimeOffset]::UtcNow -lt $deadline) {
        if ($bridgeProcess.process.HasExited -and $null -eq $pendingRead) { break }
        $lineRead = Wait-FeishuEventReceiverLine $reader $pendingRead 500
        $pendingRead = $lineRead.task
        if (-not $lineRead.completed) {
            if (-not $ConnectionProbe -and ([DateTimeOffset]::UtcNow - $lastAuthorizationCheck).TotalSeconds -ge 60) {
                if (-not (Test-FeishuEventReceiverAuthorization `
                    -ConfigPath $ConfigPath -ConfigHash $ConfigHash -Settings $settings `
                    -EventSettings $eventSettings -FeishuCredential $feishuCredential `
                    -ModelCredential $modelCredential -HmacCredential $hmacCredential)) { throw "invalid" }
                $lastAuthorizationCheck = [DateTimeOffset]::UtcNow
            }
            continue
        }
        if ($null -eq $lineRead.line) { break }
        $record = ConvertFrom-FeishuEventProtocolRecord $lineRead.line
        $lineRead.line = $null
        if (-not $record.valid) { throw "invalid" }
        if ($ConnectionProbe) {
            if ([string]$record.kind -ceq "ready") {
                $readySeen = $true
                $failureStage = "running"
                [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=ready")
            } elseif (@("gap", "fatal", "reconnecting") -ccontains [string]$record.kind) {
                [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=gap")
            }
            $record.payload = $null
            continue
        }

        if (-not (Test-FeishuEventReceiverAuthorization `
            -ConfigPath $ConfigPath -ConfigHash $ConfigHash -Settings $settings `
            -EventSettings $eventSettings -FeishuCredential $feishuCredential `
            -ModelCredential $modelCredential -HmacCredential $hmacCredential)) { throw "invalid" }
        $lastAuthorizationCheck = [DateTimeOffset]::UtcNow
        $date = Get-FeishuEventReceiverDate $record.receivedAt $timeZone
        $state = Get-FeishuEventReceiverState $states $date $configHash $settings $hmacKey ([DateTimeOffset]::UtcNow)
        $dayStartText = Get-FeishuEventReceiverDateStartUtc $date $timeZone
        if ($readySeen -and [string]::IsNullOrWhiteSpace([string]$state.coverageStart)) {
            $initialized = Initialize-FeishuEventConnectedDateState `
                -State $state -DayStart $dayStartText `
                -ConnectionReadyAt $connectionReadyAt.ToString("o", [Globalization.CultureInfo]::InvariantCulture) `
                -RecordReceivedAt ([string]$record.receivedAt) -RecordKind ([string]$record.kind) `
                -HmacKey $hmacKey
            if (-not [object]::ReferenceEquals($initialized, $state)) {
                $state = $initialized
                if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            }
        }
        if ([string]$record.kind -ceq "ready" -or [string]$record.kind -ceq "reconnected") {
            $readyAt = [DateTimeOffset]::ParseExact($record.receivedAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None)
            $dayStart = [DateTimeOffset]::ParseExact($dayStartText, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None)
            if ($readyAt -lt $dayStart) { $readyAt = $dayStart }
            $state = Apply-FeishuEventStateControl -State $state -Control "ready" -Sequence $record.sequence -OccurredAt $readyAt -HmacKey $hmacKey
            if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            $readySeen = $true
            $failureStage = "running"
            $connectionReadyAt = $readyAt
            [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=ready")
            if ($null -eq $allowedChatIds) {
                $state = Apply-FeishuEventStateControl -State $state -Control "worker_failure" -OccurredAt ([DateTimeOffset]::UtcNow) -HmacKey $hmacKey
                if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            }
        } elseif ([string]$record.kind -ceq "reconnecting") {
            $state = Apply-FeishuEventStateControl -State $state -Control "reconnect" -Sequence $record.sequence -OccurredAt $record.receivedAt -HmacKey $hmacKey
            if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=gap")
        } elseif ([string]$record.kind -ceq "gap" -or [string]$record.kind -ceq "fatal") {
            $reason = $(if ([string]$record.kind -ceq "gap") { "queue_overflow" } else { "worker_failure" })
            $state = Apply-FeishuEventStateControl -State $state -Control $reason -Sequence $record.sequence -OccurredAt $record.receivedAt -HmacKey $hmacKey
            if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=gap")
        } elseif ([string]$record.kind -ceq "receive") {
            if (-not $readySeen) { throw "invalid" }
            if ([DateTimeOffset]::UtcNow -ge $allowedGroupsValidUntil) {
                $refreshedGroups = Get-FeishuEventReceiverAllowedGroups `
                    -Credential $feishuCredential -Settings $settings `
                    -CredentialReference ([string]$settings.credentialReference)
                $allowedGroupsValidUntil = [DateTimeOffset]::UtcNow.AddSeconds(60)
                if ($null -ne $refreshedGroups.credential) { $feishuCredential = $refreshedGroups.credential }
                $allowedChatIds = $(if ($refreshedGroups.success -and -not $refreshedGroups.partial) { $refreshedGroups.ids } else { $null })
                if (-not (Test-FeishuEventReceiverAuthorization `
                    -ConfigPath $ConfigPath -ConfigHash $ConfigHash -Settings $settings `
                    -EventSettings $eventSettings -FeishuCredential $feishuCredential `
                    -ModelCredential $modelCredential -HmacCredential $hmacCredential)) { throw "invalid" }
            }
            if ($null -eq $allowedChatIds) {
                $state = Apply-FeishuEventStateControl -State $state -Control "worker_failure" -OccurredAt $record.receivedAt -HmacKey $hmacKey
                if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
                [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=gap")
                $record.payload = $null
                continue
            }
            $processed = Invoke-FeishuEventReceiveRecord `
                -Record $record -State $state -Config $config -Settings $settings `
                -ModelCredential $modelCredential -HmacKey $hmacKey -AllowedChatIds $allowedChatIds
            if (-not $processed.success) {
                $failureBase = $(if ($null -ne $processed.state) { $processed.state } else { $state })
                $state = Apply-FeishuEventStateControl -State $failureBase -Control "worker_failure" -OccurredAt $record.receivedAt -HmacKey $hmacKey
                if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            } elseif ($processed.skipped) {
                if (-not (Set-FeishuEventReceiverState $states $processed.state $settings $configHash $hmacKey)) { throw "invalid" }
            } elseif (-not $processed.skipped) {
                if (-not (Set-FeishuEventReceiverState $states $processed.state $settings $configHash $hmacKey)) { throw "invalid" }
                $eventsCommitted++
                $candidatesCommitted += [int]$processed.candidates
                [Console]::Out.WriteLine(("FEISHU_EVENT_RECEIVER_EVENT=committed;CANDIDATES={0}" -f [int]$processed.candidates))
            }
        } elseif ([string]$record.kind -ceq "recalled") {
            if (-not $readySeen) { throw "invalid" }
            if ([DateTimeOffset]::UtcNow -ge $allowedGroupsValidUntil) {
                $refreshedGroups = Get-FeishuEventReceiverAllowedGroups `
                    -Credential $feishuCredential -Settings $settings `
                    -CredentialReference ([string]$settings.credentialReference)
                $allowedGroupsValidUntil = [DateTimeOffset]::UtcNow.AddSeconds(60)
                if ($null -ne $refreshedGroups.credential) { $feishuCredential = $refreshedGroups.credential }
                $allowedChatIds = $(if ($refreshedGroups.success -and -not $refreshedGroups.partial) { $refreshedGroups.ids } else { $null })
                if (-not (Test-FeishuEventReceiverAuthorization `
                    -ConfigPath $ConfigPath -ConfigHash $ConfigHash -Settings $settings `
                    -EventSettings $eventSettings -FeishuCredential $feishuCredential `
                    -ModelCredential $modelCredential -HmacCredential $hmacCredential)) { throw "invalid" }
            }
            if ($null -eq $allowedChatIds) {
                $state = Apply-FeishuEventStateControl -State $state -Control "worker_failure" -OccurredAt $record.receivedAt -HmacKey $hmacKey
                if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
                [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_STATUS=gap")
                $record.payload = $null
                continue
            }
            $prior = Get-FeishuEventReceiverPriorStates `
                -Cache $states -CurrentDate $date -ConfigHash $configHash `
                -Settings $settings -HmacKey $hmacKey
            $processed = Invoke-FeishuEventRecallRecord `
                -Record $record -State $state -HmacKey $hmacKey `
                -AllowedChatIds $allowedChatIds `
                -PriorStates @($prior.states)
            if (-not $processed.success) {
                $state = Apply-FeishuEventStateControl -State $state -Control "worker_failure" -OccurredAt $record.receivedAt -HmacKey $hmacKey
                if (-not (Set-FeishuEventReceiverState $states $state $settings $configHash $hmacKey)) { throw "invalid" }
            } elseif ($processed.skipped) {
                if (-not (Set-FeishuEventReceiverState $states $processed.state $settings $configHash $hmacKey)) { throw "invalid" }
            } elseif (-not $processed.skipped) {
                $priorWriteFailed = (-not $prior.valid)
                foreach ($priorState in @($processed.priorStates)) {
                    if (-not (Set-FeishuEventReceiverState $states $priorState $settings $configHash $hmacKey)) {
                        $priorWriteFailed = $true
                    }
                }
                $currentState = $processed.state
                if ($priorWriteFailed) {
                    $currentState = Apply-FeishuEventStateControl `
                        -State $currentState -Control "state_write_failure" `
                        -OccurredAt $record.receivedAt -HmacKey $hmacKey
                }
                if (-not (Set-FeishuEventReceiverState $states $currentState $settings $configHash $hmacKey)) { throw "invalid" }
                $eventsCommitted++
                [Console]::Out.WriteLine("FEISHU_EVENT_RECEIVER_EVENT=recalled")
            }
        }
        $record.payload = $null
        $record = $null
    }
    if (-not $readySeen) {
        $bridgeFailureStage = Get-FeishuEventReceiverBridgeFailureStage $bridgeProcess
        if (-not [string]::IsNullOrWhiteSpace($bridgeFailureStage)) {
            $failureStage = "bridge_" + $bridgeFailureStage
        }
        throw "invalid"
    }
    [Console]::Out.WriteLine(("FEISHU_EVENT_RECEIVER_STOPPED;EVENTS={0};CANDIDATES={1}" -f $eventsCommitted, $candidatesCommitted))
    $exitCode = 0
} catch {
    [Console]::Error.WriteLine(("Feishu event receiver stopped at fixed stage '{0}'; no message, identifier, secret, or path was printed." -f $failureStage))
    $exitCode = 1
} finally {
    Stop-FeishuEventReceiverBridgeProcess $bridgeProcess
    if ($null -ne $reader) { try { $reader.Dispose() } catch { } }
    if ($null -ne $pipe) { try { $pipe.Dispose() } catch { } }
    if ($null -ne $receiverLock) { try { $receiverLock.Dispose() } catch { } }
    if ($null -ne $hmacKey) { try { [Array]::Clear($hmacKey, 0, $hmacKey.Length) } catch { } }
    $bridgeProcess = $null
    $reader = $null
    $pipe = $null
    $receiverLock = $null
    $hmacKey = $null
    $handshakeToken = ""
    $pipeName = ""
    $feishuCredential = $null
    $modelCredential = $null
    $hmacCredential = $null
    $allowedChatIds = $null
}
exit $exitCode
