[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [ValidateRange(1024, 65535)][int]$RedirectPort = 17321,
    [switch]$Force
)

$ErrorActionPreference = "Stop"
foreach ($name in @("FeishuCommunication.Common.ps1", "InternCredential.Common.ps1", "FeishuReadOnly.Common.ps1", "FeishuOAuth.Common.ps1")) {
    . (Join-Path $PSScriptRoot $name)
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    [IO.Path]::GetFileName($ConfigPath) -cne "config.local.json") {
    [Console]::Error.WriteLine("OAuth initialization parameters or runtime are invalid.")
    exit 1
}
try {
    if ([Console]::IsInputRedirected) { throw "invalid" }
} catch {
    [Console]::Error.WriteLine("OAuth must run in a local interactive terminal.")
    exit 1
}

$clientIdSecure = $null
$clientSecretSecure = $null
$clientId = $null
$clientSecret = $null
$code = $null
$failureStage = "config"
try {
    $configRead = Read-FeishuLocalConfig $ConfigPath
    if (-not $configRead.valid -or $null -eq $configRead.value.feishuReadOnlyCollection -or
        -not ($configRead.value.feishuReadOnlyCollection.credentialReference -is [string])) { throw "invalid" }
    $Reference = [string]$configRead.value.feishuReadOnlyCollection.credentialReference
    if (-not (Test-InternCredentialReference $Reference)) { throw "invalid" }
    $redirectUri = "http://127.0.0.1:$RedirectPort/callback"
    Write-Warning "Register the displayed loopback redirect URI in Feishu first. Never paste secrets, tokens, or callback parameters into Codex."
    Write-Output ("Register this redirect URI in Feishu: {0}" -f $redirectUri)
    [void](Read-Host "Press Enter only after the redirect URI and required user permissions are published")
    $failureStage = "local_input"
    $clientIdSecure = Read-Host "Feishu App ID (hidden)" -AsSecureString
    $clientSecretSecure = Read-Host "Feishu App Secret (hidden)" -AsSecureString
    $clientId = ConvertFrom-InternCredentialSecureString $clientIdSecure
    $clientSecret = ConvertFrom-InternCredentialSecureString $clientSecretSecure
    if ($clientId -cnotmatch '^cli_[A-Za-z0-9_-]{4,128}$' -or -not (Test-InternCredentialVisibleAsciiSecret $clientSecret)) { throw "invalid" }
    $failureStage = "oauth_session"
    $session = New-FeishuOAuthSession -ClientId $clientId -RedirectPort $RedirectPort
    if ([string]$session.redirectUri -cne $redirectUri) { throw "invalid" }
    $failureStage = "loopback_listener"
    $listenerReady = New-Object Threading.ManualResetEventSlim($false)
    $callbackWorker = [PowerShell]::Create()
    [void]$callbackWorker.AddScript({
        param($ScriptPath, $Session, $Port, $Ready)
        foreach ($name in @("FeishuCommunication.Common.ps1", "InternCredential.Common.ps1", "FeishuReadOnly.Common.ps1", "FeishuOAuth.Common.ps1")) {
            . (Join-Path $ScriptPath $name)
        }
        Read-FeishuOAuthLoopbackCallback $Session $Port 300 $Ready
    }).AddArgument($PSScriptRoot).AddArgument($session).AddArgument($RedirectPort).AddArgument($listenerReady)
    $async = $callbackWorker.BeginInvoke()
    if (-not $listenerReady.Wait(5000)) { throw "invalid" }
    $failureStage = "authorization_callback"
    Start-Process -FilePath ([string]$session.authorizationUri)
    $callbackResult = @($callbackWorker.EndInvoke($async))
    if ($callbackResult.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$callbackResult[0])) { throw "invalid" }
    $code = [string]$callbackResult[0]
    $http = { param($Request); Invoke-FeishuReadOnlyDefaultHttp $Request }
    $now = [DateTimeOffset]::UtcNow
    $failureStage = "token_exchange"
    $token = Invoke-FeishuOAuthTokenExchange $clientId $clientSecret $code $session $http $now
    if (-not $token.valid) { throw "invalid" }
    $failureStage = "scope_reduction"
    $reduced = Invoke-FeishuOAuthScopeReduction $clientId $clientSecret $token $http ([DateTimeOffset]::UtcNow)
    if (-not $reduced.valid) { throw "invalid" }
    $failureStage = "identity_check"
    $identity = Get-FeishuReadOnlyUserIdentity ([string]$reduced.accessToken) $http { param($Seconds) } 0
    $payload = New-FeishuOAuthCredentialPayload $clientId $clientSecret $reduced $identity
    $failureStage = "config_commit"
    $configRead.value.feishuReadOnlyCollection.identityBinding.expectedAppId = $clientId
    $configRead.value.feishuReadOnlyCollection.identityBinding.requiredScopes = [string[]](Get-FeishuReadOnlyMinimumUserScopes "event_subscription_topic_index")
    if (-not (Write-FeishuDirectChatConfigAtomic $ConfigPath $configRead.value @($configRead.value.feishuReadOnlyCollection.directChats))) { throw "invalid" }
    $failureStage = "credential_commit"
    if (-not (Write-InternCredentialPayloadObject -Reference $Reference -Kind "feishu_user_oauth" -Payload $payload -Force:$Force)) { throw "invalid" }
    $failureStage = "post_commit_verification"
    $confirmed = Get-InternCredential -Reference $Reference
    if ([string]$confirmed.kind -cne "feishu_user_oauth" -or
        [string]$confirmed.clientId -cne $clientId -or
        -not (Test-FeishuReadOnlyUserScopeContract @($confirmed.scopes) "event_subscription_topic_index") -or
        [int]$confirmed.generation -ne [int]$payload.generation) { throw "invalid" }
    Write-Output "Feishu OAuth credential passed PKCE, state, and scope-reduction checks and was stored securely."
} catch {
    [Console]::Error.WriteLine(("Feishu OAuth initialization failed at fixed stage '{0}'; no secret or identifier was printed." -f $failureStage))
    exit 1
} finally {
    if ($null -ne $callbackWorker) { $callbackWorker.Dispose() }
    if ($null -ne $listenerReady) { $listenerReady.Dispose() }
    if ($null -ne $clientIdSecure) { $clientIdSecure.Dispose() }
    if ($null -ne $clientSecretSecure) { $clientSecretSecure.Dispose() }
    $clientId = $null; $clientSecret = $null; $code = $null
}
