function ConvertTo-FeishuOAuthBase64Url {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -lt 16) { throw "invalid" }
    return [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function New-FeishuOAuthRandomBytes {
    param([int]$Length)
    if ($Length -lt 16 -or $Length -gt 128) { throw "invalid" }
    $bytes = New-Object byte[] $Length
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($bytes); return ,$bytes } finally { $random.Dispose() }
}

function Test-FeishuOAuthFixedTimeEquals {
    param([string]$Left, [string]$Right)
    if ($null -eq $Left -or $null -eq $Right) { return $false }
    $encoding = New-Object Text.UTF8Encoding($false, $true)
    [byte[]]$leftBytes = $encoding.GetBytes($Left)
    [byte[]]$rightBytes = $encoding.GetBytes($Right)
    try {
        $difference = $leftBytes.Length -bxor $rightBytes.Length
        $count = [Math]::Max($leftBytes.Length, $rightBytes.Length)
        for ($index = 0; $index -lt $count; $index++) {
            $leftValue = $(if ($index -lt $leftBytes.Length) { $leftBytes[$index] } else { 0 })
            $rightValue = $(if ($index -lt $rightBytes.Length) { $rightBytes[$index] } else { 0 })
            $difference = $difference -bor ($leftValue -bxor $rightValue)
        }
        return ($difference -eq 0)
    } finally {
        [Array]::Clear($leftBytes, 0, $leftBytes.Length)
        [Array]::Clear($rightBytes, 0, $rightBytes.Length)
    }
}

function Read-FeishuOAuthLoopbackCallback {
    param(
        [object]$Session,
        [int]$Port,
        [int]$TimeoutSeconds = 300,
        [AllowNull()][Threading.ManualResetEventSlim]$ReadyEvent = $null
    )
    $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $Port)
    $deadline = [DateTimeOffset]::UtcNow.AddSeconds($TimeoutSeconds)
    try {
        $listener.Start(1)
        if ($null -ne $ReadyEvent) { $ReadyEvent.Set() }
        while ([DateTimeOffset]::UtcNow -lt $deadline) {
            $remaining = [int][Math]::Max(1, ($deadline - [DateTimeOffset]::UtcNow).TotalMilliseconds)
            $accept = $listener.AcceptTcpClientAsync()
            if (-not $accept.Wait($remaining)) { break }
            $client = $accept.Result
            try {
                if (-not ([Net.IPAddress]::IsLoopback($client.Client.RemoteEndPoint.Address))) { continue }
                $stream = $client.GetStream()
                $stream.ReadTimeout = 5000
                $reader = New-Object IO.StreamReader($stream, (New-Object Text.UTF8Encoding($false, $true)), $false, 1024, $true)
                try {
                    $requestLine = $reader.ReadLine()
                    $total = $(if ($null -eq $requestLine) { 0 } else { $requestLine.Length })
                    while ($true) {
                        $line = $reader.ReadLine()
                        if ($null -eq $line -or $line.Length -eq 0) { break }
                        $total += $line.Length
                        if ($total -gt 16384) { throw "invalid" }
                    }
                    $ok = $false
                    $code = ""
                    if ($requestLine -cmatch '^GET (/callback\?[^ ]*) HTTP/1\.[01]$') {
                        $uri = [Uri]("http://127.0.0.1:$Port" + [string]$Matches[1])
                        Add-Type -AssemblyName System.Web
                        $query = [Web.HttpUtility]::ParseQueryString($uri.Query)
                        if ((Test-FeishuOAuthFixedTimeEquals ([string]$query['state']) ([string]$Session.state)) -and
                            [string]::IsNullOrWhiteSpace([string]$query['error']) -and
                            [string]$query['code'] -cmatch '^[A-Za-z0-9_-]{16,512}$') {
                            $ok = $true
                            $code = [string]$query['code']
                        }
                    }
                    $body = $(if ($ok) { '<!doctype html><meta charset="utf-8"><title>回调已接收</title><p>授权回调已接收。请返回本地终端，等待令牌交换、权限缩减和安全保存全部完成；终端显示成功前请勿视为初始化完成。</p>' } else { '<!doctype html><meta charset="utf-8"><title>失败</title><p>授权回调无效。请返回本地终端查看固定失败阶段。</p>' })
                    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
                    $status = $(if ($ok) { '200 OK' } else { '400 Bad Request' })
                    $header = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $status`r`nContent-Type: text/html; charset=utf-8`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
                    $stream.Write($header, 0, $header.Length)
                    $stream.Write($bytes, 0, $bytes.Length)
                    $stream.Flush()
                    if ($ok) { return $code }
                } finally { $reader.Dispose() }
            } finally { $client.Dispose() }
        }
        throw "invalid"
    } finally {
        if ($null -ne $ReadyEvent -and -not $ReadyEvent.IsSet) { $ReadyEvent.Set() }
        $listener.Stop()
    }
}

function New-FeishuOAuthSession {
    param(
        [string]$ClientId,
        [int]$RedirectPort,
        [scriptblock]$RandomBytesProvider = { param($Length); return ,(New-FeishuOAuthRandomBytes $Length) }
    )
    if ($ClientId -cnotmatch '^cli_[A-Za-z0-9_-]{4,128}$' -or $RedirectPort -lt 1024 -or $RedirectPort -gt 65535) {
        throw "invalid"
    }
    $stateValues = @(& $RandomBytesProvider 32)
    $verifierValues = @(& $RandomBytesProvider 64)
    [byte[]]$stateBytes = $(if ($stateValues.Count -eq 1 -and $stateValues[0] -is [byte[]]) { $stateValues[0] } else { [byte[]]$stateValues })
    [byte[]]$verifierBytes = $(if ($verifierValues.Count -eq 1 -and $verifierValues[0] -is [byte[]]) { $verifierValues[0] } else { [byte[]]$verifierValues })
    if ($stateBytes.Length -ne 32 -or $verifierBytes.Length -ne 64) { throw "invalid" }
    try {
        $state = ConvertTo-FeishuOAuthBase64Url $stateBytes
        $verifier = ConvertTo-FeishuOAuthBase64Url $verifierBytes
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $challengeBytes = $sha.ComputeHash((New-Object Text.UTF8Encoding($false, $true)).GetBytes($verifier)) }
        finally { $sha.Dispose() }
        try { $challenge = ConvertTo-FeishuOAuthBase64Url $challengeBytes }
        finally { [Array]::Clear($challengeBytes, 0, $challengeBytes.Length) }
        $redirectUri = "http://127.0.0.1:$RedirectPort/callback"
        $scope = (Get-FeishuReadOnlyMinimumUserScopes "event_subscription_topic_index") -join ' '
        [string[]]$queryParts = @(
            ('client_id=' + [Uri]::EscapeDataString($ClientId))
            'response_type=code'
            ('redirect_uri=' + [Uri]::EscapeDataString($redirectUri))
            ('scope=' + [Uri]::EscapeDataString($scope))
            ('state=' + [Uri]::EscapeDataString($state))
            ('code_challenge=' + [Uri]::EscapeDataString($challenge))
            'code_challenge_method=S256'
            'prompt=consent'
        )
        $query = $queryParts -join '&'
        return [pscustomobject][ordered]@{
            state = $state
            codeVerifier = $verifier
            codeChallenge = $challenge
            redirectUri = $redirectUri
            authorizationUri = "https://accounts.feishu.cn/open-apis/authen/v1/authorize?$query"
            scopes = [string[]](Get-FeishuReadOnlyMinimumUserScopes "event_subscription_topic_index")
        }
    } finally {
        [Array]::Clear($stateBytes, 0, $stateBytes.Length)
        [Array]::Clear($verifierBytes, 0, $verifierBytes.Length)
        $stateValues = $null
        $verifierValues = $null
    }
}

function ConvertFrom-FeishuOAuthTokenBody {
    param([AllowNull()][object]$Body, [DateTimeOffset]$Now)
    try {
        if (-not (Test-FeishuReadOnlyAllowedProperties $Body @(
            "code", "access_token", "refresh_token", "expires_in", "refresh_token_expires_in", "token_type", "scope"
        )) -or -not ($Body.code -is [int]) -or [int]$Body.code -ne 0 -or
            -not ($Body.access_token -is [string]) -or [string]::IsNullOrWhiteSpace([string]$Body.access_token) -or
            -not ($Body.refresh_token -is [string]) -or [string]::IsNullOrWhiteSpace([string]$Body.refresh_token) -or
            -not ($Body.expires_in -is [int]) -or [int]$Body.expires_in -lt 60 -or
            -not ($Body.refresh_token_expires_in -is [int]) -or [int]$Body.refresh_token_expires_in -lt 60 -or
            -not ($Body.token_type -is [string]) -or [string]$Body.token_type -cne "Bearer" -or
            -not ($Body.scope -is [string])) { throw "invalid" }
        $scopes = ConvertTo-FeishuReadOnlyScopeArray @(([string]$Body.scope -split ' ') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        return [pscustomobject]@{
            valid = $true
            accessToken = [string]$Body.access_token
            refreshToken = [string]$Body.refresh_token
            scopes = [string[]]$scopes
            accessTokenExpiresAt = $Now.ToUniversalTime().AddSeconds([int]$Body.expires_in).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
            refreshTokenExpiresAt = $Now.ToUniversalTime().AddSeconds([int]$Body.refresh_token_expires_in).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        }
    } catch {
        return [pscustomobject]@{ valid = $false }
    }
}

function Invoke-FeishuOAuthTokenExchange {
    param(
        [string]$ClientId,
        [string]$ClientSecret,
        [string]$Code,
        [object]$Session,
        [scriptblock]$HttpInvoker,
        [DateTimeOffset]$Now
    )
    try {
        $request = New-FeishuReadOnlyHttpRequest -Operation "exchange_authorization_code" -Body ([ordered]@{
            grant_type = "authorization_code"
            client_id = $ClientId
            client_secret = $ClientSecret
            code = $Code
            redirect_uri = [string]$Session.redirectUri
            code_verifier = [string]$Session.codeVerifier
        })
        $response = @(& $HttpInvoker $request)
        if ($response.Count -ne 1 -or -not (Test-FeishuReadOnlySuccessfulResponse $response[0])) { throw "invalid" }
        return ConvertFrom-FeishuOAuthTokenBody $response[0].body $Now
    } catch { return [pscustomobject]@{ valid = $false } }
}

function Invoke-FeishuOAuthScopeReduction {
    param(
        [string]$ClientId,
        [string]$ClientSecret,
        [object]$Token,
        [scriptblock]$HttpInvoker,
        [DateTimeOffset]$Now
    )
    try {
        $scope = (Get-FeishuReadOnlyMinimumUserScopes "event_subscription_topic_index") -join ' '
        $request = New-FeishuReadOnlyHttpRequest -Operation "refresh_user_token" -Body ([ordered]@{
            grant_type = "refresh_token"
            client_id = $ClientId
            client_secret = $ClientSecret
            refresh_token = [string]$Token.refreshToken
            scope = $scope
        })
        $response = @(& $HttpInvoker $request)
        if ($response.Count -ne 1 -or -not (Test-FeishuReadOnlySuccessfulResponse $response[0])) { throw "invalid" }
        $reduced = ConvertFrom-FeishuOAuthTokenBody $response[0].body $Now
        if (-not $reduced.valid -or -not (Test-FeishuReadOnlyUserScopeContract @($reduced.scopes) "event_subscription_topic_index")) { throw "invalid" }
        return $reduced
    } catch { return [pscustomobject]@{ valid = $false } }
}

function New-FeishuOAuthCredentialPayload {
    param(
        [string]$ClientId,
        [string]$ClientSecret,
        [object]$Token,
        [object]$Identity
    )
    if (-not (Test-InternCredentialVisibleAsciiSecret $ClientSecret) -or
        -not $Token.valid -or -not (Test-FeishuReadOnlyUserScopeContract @($Token.scopes) "event_subscription_topic_index") -or
        -not $Identity.success -or [string]$Identity.openId -cnotmatch '^ou_[A-Za-z0-9_-]{4,128}$' -or
        [string]$Identity.tenantKey -cnotmatch '^[A-Za-z0-9_-]{4,128}$') { throw "invalid" }
    return [pscustomobject][ordered]@{
        kind = "feishu_user_oauth"
        credentialInstanceId = [guid]::NewGuid().ToString("N")
        generation = 1
        clientId = $ClientId
        clientSecret = $ClientSecret
        userOpenId = [string]$Identity.openId
        tenantKey = [string]$Identity.tenantKey
        scopes = [string[]]$Token.scopes
        accessToken = [string]$Token.accessToken
        refreshToken = [string]$Token.refreshToken
        accessTokenExpiresAt = [string]$Token.accessTokenExpiresAt
        refreshTokenExpiresAt = [string]$Token.refreshTokenExpiresAt
    }
}

function Test-FeishuDirectChatMappings {
    param(
        [object[]]$Mappings,
        [string]$AccessToken,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep = { param($Seconds) },
        [int]$MaxRetries = 3
    )
    $seenParticipants = @{}
    $seenChats = @{}
    $validated = New-Object System.Collections.Generic.List[object]
    foreach ($mapping in @($Mappings)) {
        try {
            if (-not (Test-FeishuReadOnlyAllowedProperties $mapping @("participantIdType", "participantOpenId", "role", "chatId")) -or
                [string]$mapping.participantIdType -cne "open_id" -or
                [string]$mapping.participantOpenId -cnotmatch '^ou_[A-Za-z0-9_-]{4,128}$' -or
                @("mentor", "peer") -cnotcontains [string]$mapping.role -or
                [string]$mapping.chatId -cnotmatch '^oc_[A-Za-z0-9_-]{4,128}$' -or
                $seenParticipants.ContainsKey([string]$mapping.participantOpenId) -or
                $seenChats.ContainsKey([string]$mapping.chatId)) { throw "invalid" }
            $info = Get-FeishuReadOnlyChatInformation $AccessToken ([string]$mapping.chatId) $HttpInvoker $Sleep $MaxRetries
            if (-not $info.success -or [string]$info.chat.chatMode -cne "p2p" -or
                [string]$info.chat.p2pTargetId -cne [string]$mapping.participantOpenId) { throw "invalid" }
            $seenParticipants[[string]$mapping.participantOpenId] = $true
            $seenChats[[string]$mapping.chatId] = $true
            [void]$validated.Add([pscustomobject][ordered]@{
                participantIdType = "open_id"
                participantOpenId = [string]$mapping.participantOpenId
                role = [string]$mapping.role
                chatId = [string]$mapping.chatId
            })
        } catch {
            return [pscustomobject]@{ valid = $false; count = [int]$validated.Count; mappings = @() }
        }
    }
    if ($validated.Count -lt 1 -or $validated.Count -gt 40) {
        return [pscustomobject]@{ valid = $false; count = [int]$validated.Count; mappings = @() }
    }
    return [pscustomobject]@{ valid = $true; count = [int]$validated.Count; mappings = @($validated.ToArray()) }
}

function Write-FeishuDirectChatConfigAtomic {
    param([string]$ConfigPath, [object]$Config, [object[]]$Mappings)
    $temporaryPath = $null
    $backupPath = $null
    $rollbackDiscardPath = $null
    $replaced = $false
    try {
        $resolved = Resolve-FeishuLocalConfigPath $ConfigPath
        if (-not $resolved.valid -or [IO.Path]::GetFileName([string]$resolved.path) -cne "config.local.json" -or
            $null -eq $Config -or -not ($Config -is [pscustomobject]) -or
            $null -eq $Config.PSObject.Properties["feishuReadOnlyCollection"] -or
            $null -eq $Config.feishuReadOnlyCollection.PSObject.Properties["directChats"]) { throw "invalid" }
        $Config.feishuReadOnlyCollection.directChats = @($Mappings)
        $json = $Config | ConvertTo-Json -Depth 32
        $encoding = New-Object Text.UTF8Encoding($false, $true)
        $bytes = $encoding.GetBytes($json + "`n")
        $directory = [IO.Path]::GetDirectoryName([string]$resolved.path)
        $operationId = [guid]::NewGuid().ToString("N")
        $temporaryPath = Join-Path $directory (".config.local.{0}.tmp" -f $operationId)
        $backupPath = Join-Path $directory (".config.local.{0}.bak" -f $operationId)
        $rollbackDiscardPath = Join-Path $directory (".config.local.{0}.rollback.tmp" -f $operationId)
        $stream = [IO.File]::Open($temporaryPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        $postWrite = Read-FeishuStrictJsonFile $temporaryPath
        if (-not $postWrite.valid -or @($postWrite.value.feishuReadOnlyCollection.directChats).Count -ne @($Mappings).Count) { throw "invalid" }
        # Windows PowerShell 5.1/.NET Framework rejects a null backup path for
        # File.Replace. A same-directory backup keeps the replacement atomic;
        # it is removed immediately after the replacement is re-read safely.
        [IO.File]::Replace($temporaryPath, [string]$resolved.path, $backupPath, $true)
        $temporaryPath = $null
        $replaced = $true
        $confirmed = Read-FeishuLocalConfig ([string]$resolved.path)
        if (-not $confirmed.valid -or @($confirmed.value.feishuReadOnlyCollection.directChats).Count -ne @($Mappings).Count) { throw "invalid" }
        [IO.File]::Delete($backupPath)
        $backupPath = $null
        return $true
    } catch {
        if ($replaced -and $null -ne $backupPath -and [IO.File]::Exists($backupPath)) {
            try {
                if ([IO.File]::Exists([string]$resolved.path)) {
                    [IO.File]::Replace($backupPath, [string]$resolved.path, $rollbackDiscardPath, $true)
                    $backupPath = $null
                    if ([IO.File]::Exists($rollbackDiscardPath)) { [IO.File]::Delete($rollbackDiscardPath) }
                } else {
                    [IO.File]::Move($backupPath, [string]$resolved.path)
                    $backupPath = $null
                }
            } catch { }
        }
        return $false
    } finally {
        if ($null -ne $temporaryPath -and [IO.File]::Exists($temporaryPath)) {
            try { [IO.File]::Delete($temporaryPath) } catch { }
        }
        if ($null -ne $backupPath -and [IO.File]::Exists($backupPath)) {
            try { [IO.File]::Delete($backupPath) } catch { }
        }
        if ($null -ne $rollbackDiscardPath -and [IO.File]::Exists($rollbackDiscardPath)) {
            try { [IO.File]::Delete($rollbackDiscardPath) } catch { }
        }
    }
}

function Write-FeishuLocalConfigAtomic {
    param([string]$ConfigPath, [object]$Config)
    try {
        if ($null -eq $Config -or -not ($Config -is [pscustomobject]) -or
            $null -eq $Config.PSObject.Properties["feishuReadOnlyCollection"] -or
            $null -eq $Config.feishuReadOnlyCollection.PSObject.Properties["directChats"]) {
            return $false
        }
        return [bool](Write-FeishuDirectChatConfigAtomic $ConfigPath $Config @($Config.feishuReadOnlyCollection.directChats))
    } catch {
        return $false
    }
}
