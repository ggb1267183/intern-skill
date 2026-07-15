$ErrorActionPreference = 'Stop'
$script:Passed = 0
$script:Failed = 0

function Assert-True { param([bool]$Value, [string]$Message); if (-not $Value) { throw $Message } }
function Assert-False { param([bool]$Value, [string]$Message); if ($Value) { throw $Message } }
function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)
    if (-not [object]::Equals($Expected, $Actual)) { throw "$Message Expected=[$Expected] Actual=[$Actual]" }
}
function Invoke-Case {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body; $script:Passed++; Write-Host "[PASS] $Name" }
    catch { $script:Failed++; Write-Host "[FAIL] $Name"; Write-Host "       $($_.Exception.Message)" }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
foreach ($name in @('FeishuCommunication.Common.ps1','InternCredential.Common.ps1','DeepSeekCommunicationExtraction.Common.ps1','FeishuReadOnly.Common.ps1','FeishuOAuth.Common.ps1')) {
    . (Join-Path (Join-Path $repositoryRoot 'scripts') $name)
}
$oauthCommonPath = Join-Path $repositoryRoot 'scripts\FeishuOAuth.Common.ps1'
$scriptRoot = Join-Path $repositoryRoot 'scripts'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('intern-skill-oauth-tests-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($testRoot)

try {
    Invoke-Case 'exact scopes and deterministic PKCE authorization request' {
        $counter = [pscustomobject]@{ value = 0 }
        $random = {
            param($Length)
            $counter.value++
            [byte[]]$bytes = 1..$Length | ForEach-Object { [byte](($_ + $counter.value) % 251) }
            return ,$bytes
        }.GetNewClosure()
        $session = New-FeishuOAuthSession -ClientId 'cli_fixture_app' -RedirectPort 17891 -RandomBytesProvider $random
        Assert-Equal 43 ([string]$session.state).Length 'OAuth state entropy length changed.'
        Assert-True ([string]$session.codeVerifier -cmatch '^[A-Za-z0-9_-]{80,100}$') 'PKCE verifier is malformed.'
        Assert-True ([string]$session.authorizationUri -like 'https://accounts.feishu.cn/open-apis/authen/v1/authorize?*') 'Wrong authorization endpoint.'
        $uri = [Uri]$session.authorizationUri
        Add-Type -AssemblyName System.Web
        $query = [Web.HttpUtility]::ParseQueryString($uri.Query)
        Assert-Equal ([string]$session.state) ([string]$query['state']) 'Authorization state mismatch.'
        Assert-Equal ([string]$session.codeChallenge) ([string]$query['code_challenge']) 'PKCE challenge mismatch.'
        Assert-Equal 'S256' ([string]$query['code_challenge_method']) 'PKCE method is not S256.'
        Assert-Equal ([string]$session.redirectUri) ([string]$query['redirect_uri']) 'Loopback redirect mismatch.'
        Assert-Equal ((Get-FeishuReadOnlyMinimumUserScopes 'event_subscription_topic_index') -join ' ') ([string]$query['scope']) 'Authorization scope set mismatch.'
        Assert-Equal '77edf97c4e7e1b4e47474c80f8627b2f6774d189b0ab453be8cab43fcb2df8f8' (Get-FeishuReadOnlyCanonicalHash @($session.scopes)) 'Scope hash mismatch.'
    }

    Invoke-Case 'authorization-code exchange and refresh scope reduction' {
        $session = New-FeishuOAuthSession -ClientId 'cli_fixture_app' -RedirectPort 17892
        $requests = New-Object System.Collections.Generic.List[object]
        $scopeText = (Get-FeishuReadOnlyMinimumUserScopes 'event_subscription_topic_index') -join ' '
        $http = {
            param($Request)
            [void]$requests.Add($Request)
            return [pscustomobject]@{ statusCode=200; headers=@{}; body=[pscustomobject]@{
                code=0; access_token=('access-' + $requests.Count); refresh_token=('refresh-' + $requests.Count)
                expires_in=3600; refresh_token_expires_in=2592000; token_type='Bearer'; scope=$scopeText
            } }
        }.GetNewClosure()
        $token = Invoke-FeishuOAuthTokenExchange 'cli_fixture_app' 'fixture-secret' ('c' * 32) $session $http ([DateTimeOffset]::Parse('2026-07-14T02:00:00Z'))
        Assert-True ([bool]$token.valid) 'Authorization-code exchange failed.'
        Assert-Equal 'exchange_authorization_code' ([string]$requests[0].operation) 'Wrong exchange operation.'
        Assert-Equal ([string]$session.codeVerifier) ([string]$requests[0].body.code_verifier) 'PKCE verifier was not sent to token exchange.'
        Assert-True ([bool](Test-FeishuReadOnlyAllowedHttpRequest $requests[0])) 'The production HTTP allowlist blocked the canonical authorization-code exchange.'
        $reduced = Invoke-FeishuOAuthScopeReduction 'cli_fixture_app' 'fixture-secret' $token $http ([DateTimeOffset]::Parse('2026-07-14T02:01:00Z'))
        Assert-True ([bool]$reduced.valid) 'Refresh scope reduction failed.'
        Assert-Equal 'refresh_user_token' ([string]$requests[1].operation) 'Wrong refresh operation.'
        Assert-Equal $scopeText ([string]$requests[1].body.scope) 'Refresh omitted the explicit reduced scope.'

        $badHttp = { param($Request); return [pscustomobject]@{ statusCode=200; headers=@{}; body=[pscustomobject]@{
            code=0; access_token='access-bad'; refresh_token='refresh-bad'; expires_in=3600; refresh_token_expires_in=2592000
            token_type='Bearer'; scope='offline_access im:chat:read im:message:readonly im:message.p2p_msg:get_as_user'
        } } }
        Assert-False ([bool](Invoke-FeishuOAuthScopeReduction 'cli_fixture_app' 'fixture-secret' $token $badHttp ([DateTimeOffset]::UtcNow)).valid) 'Refresh accepted a missing group scope.'
    }

    Invoke-Case 'loopback callback validates state without printing callback data' {
        $port = 18000 + (Get-Random -Minimum 0 -Maximum 1000)
        $session = New-FeishuOAuthSession -ClientId 'cli_fixture_app' -RedirectPort $port
        $ready = New-Object Threading.ManualResetEventSlim($false)
        $worker = [PowerShell]::Create()
        [void]$worker.AddScript({
            param($Root,$Session,$Port,$Ready)
            foreach($name in @('FeishuCommunication.Common.ps1','InternCredential.Common.ps1','DeepSeekCommunicationExtraction.Common.ps1','FeishuReadOnly.Common.ps1','FeishuOAuth.Common.ps1')) { . (Join-Path $Root $name) }
            Read-FeishuOAuthLoopbackCallback $Session $Port 10 $Ready
        }).AddArgument($scriptRoot).AddArgument($session).AddArgument($port).AddArgument($ready)
        $async = $worker.BeginInvoke()
        Assert-True ($ready.Wait(5000)) 'Loopback listener did not bind.'
        $client = New-Object Net.Sockets.TcpClient('127.0.0.1',$port)
        try {
            $stream = $client.GetStream()
            $request = "GET /callback?code=$('a' * 32)&state=$([Uri]::EscapeDataString([string]$session.state)) HTTP/1.1`r`nHost: 127.0.0.1`r`nConnection: close`r`n`r`n"
            $bytes = [Text.Encoding]::ASCII.GetBytes($request)
            $stream.Write($bytes,0,$bytes.Length); $stream.Flush()
            $reader = New-Object IO.StreamReader($stream)
            [void]$reader.ReadToEnd(); $reader.Dispose()
        } finally { $client.Dispose() }
        $result = @($worker.EndInvoke($async))
        Assert-Equal 1 $result.Count 'Loopback callback returned an unexpected result count.'
        Assert-Equal ('a' * 32) ([string]$result[0]) 'Loopback callback returned the wrong code.'
        $worker.Dispose(); $ready.Dispose()
    }

    Invoke-Case 'direct mappings validate p2p_target_id independently' {
        $requests = New-Object System.Collections.Generic.List[object]
        $http = {
            param($Request)
            [void]$requests.Add($Request)
            $target = $(if ([string]$Request.uri -match '/oc_fixture_chat_one\?') { 'ou_fixture_person_one' } else { 'ou_fixture_wrong' })
            return [pscustomobject]@{ statusCode=200; headers=@{}; body=[pscustomobject]@{ code=0; data=[pscustomobject]@{ chat_mode='p2p'; p2p_target_id=$target } } }
        }.GetNewClosure()
        $mapping = [pscustomobject][ordered]@{ participantIdType='open_id'; participantOpenId='ou_fixture_person_one'; role='mentor'; chatId='oc_fixture_chat_one' }
        $metadata = Get-FeishuReadOnlyChatInformation 'access-fixture' 'oc_fixture_chat_one' $http { param($Seconds) } 0
        Assert-True ([bool]$metadata.success) 'The official chat metadata fixture was rejected.'
        Assert-Equal 'ou_fixture_person_one' ([string]$metadata.chat.p2pTargetId) 'The metadata target changed.'
        $valid = Test-FeishuDirectChatMappings -Mappings @($mapping) -AccessToken 'access-fixture' -HttpInvoker $http
        Assert-True ([bool]$valid.valid) 'A matching p2p mapping was rejected.'
        Assert-Equal 1 ([int]$valid.count) 'Validated mapping count mismatch.'
        Assert-Equal 'get_chat' ([string]$requests[0].operation) 'Mapping validation did not use chat metadata.'
        $mismatch = [pscustomobject][ordered]@{ participantIdType='open_id'; participantOpenId='ou_fixture_person_two'; role='peer'; chatId='oc_fixture_chat_two' }
        Assert-False ([bool](Test-FeishuDirectChatMappings -Mappings @($mismatch) -AccessToken 'access-fixture' -HttpInvoker $http).valid) 'A p2p_target_id mismatch was accepted.'
    }

    Invoke-Case 'PowerShell 5.1 atomically commits local config without residue' {
        $configDirectory = Join-Path $testRoot ('config-write-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($configDirectory)
        $configPath = Join-Path $configDirectory 'config.local.json'
        $fixture = [pscustomobject][ordered]@{
            feishuReadOnlyCollection = [pscustomobject][ordered]@{
                identityBinding = [pscustomobject][ordered]@{ expectedAppId = ''; requiredScopes = @() }
                directChats = @()
            }
        }
        [IO.File]::WriteAllText($configPath, ($fixture | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false, $true)))
        $read = Read-FeishuLocalConfig $configPath
        Assert-True ([bool]$read.valid) 'The local config fixture was not readable.'
        $read.value.feishuReadOnlyCollection.identityBinding.expectedAppId = 'cli_fixture_app'
        $read.value.feishuReadOnlyCollection.identityBinding.requiredScopes = [string[]](Get-FeishuReadOnlyMinimumUserScopes 'event_subscription_topic_index')
        Assert-True ([bool](Write-FeishuDirectChatConfigAtomic $configPath $read.value @())) 'The real .NET Framework atomic replacement failed.'
        $confirmed = Read-FeishuLocalConfig $configPath
        Assert-True ([bool]$confirmed.valid) 'The committed local config could not be re-read.'
        Assert-Equal 'cli_fixture_app' ([string]$confirmed.value.feishuReadOnlyCollection.identityBinding.expectedAppId) 'The identity binding was not committed.'
        Assert-Equal 0 @((Get-ChildItem -LiteralPath $configDirectory -Force -File | Where-Object { $_.Name -ne 'config.local.json' })).Count 'Atomic replacement left a private backup or temporary file.'
    }
} finally {
    if ([IO.Directory]::Exists($testRoot)) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}

Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) { exit 1 }
