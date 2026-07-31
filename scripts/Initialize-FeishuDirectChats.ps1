[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$ConfigPath)

$ErrorActionPreference = "Stop"
foreach ($name in @("FeishuCommunication.Common.ps1", "InternCredential.Common.ps1", "FeishuReadOnly.Common.ps1", "FeishuOAuth.Common.ps1")) {
    . (Join-Path $PSScriptRoot $name)
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or [IO.Path]::GetFileName($ConfigPath) -cne "config.local.json") {
    [Console]::Error.WriteLine("Direct-chat setup parameters or runtime are invalid.")
    exit 1
}
try {
    if ([Console]::IsInputRedirected) { throw "invalid" }
    $configRead = Read-FeishuLocalConfig $ConfigPath
    if (-not $configRead.valid) { throw "invalid" }
    $node = $configRead.value.feishuReadOnlyCollection
    if ($null -eq $node -or -not ($node.credentialReference -is [string]) -or
        -not (Test-InternCredentialReference ([string]$node.credentialReference)) -or
        $null -eq $node.identityBinding -or -not ($node.identityBinding.expectedAppId -is [string])) { throw "invalid" }
    $credential = Get-InternCredential -Reference ([string]$node.credentialReference)
    if ([string]$credential.kind -cne "feishu_user_oauth" -or
        [string]$credential.clientId -cne [string]$node.identityBinding.expectedAppId -or
        -not (Test-FeishuReadOnlyUserScopeContract @($credential.scopes) "event_subscription_topic_index")) { throw "invalid" }
    $http = { param($Request); Invoke-FeishuReadOnlyDefaultHttp $Request }
    $reference = [string]$node.credentialReference
    $transaction = {
        param($Action)
        Invoke-InternCredentialUserOAuthTransaction -Reference $reference -Action $Action
    }.GetNewClosure()
    $token = Get-FeishuReadOnlyAccessToken $credential $http { param($Seconds); Start-Sleep -Seconds $Seconds } 3 `
        -CredentialTransaction $transaction
    if (-not $token.success) { throw "invalid" }

    Write-Warning "No stable official read-only direct-chat discovery path is available. Enter known open_id and chat_id mappings locally. This wizard never sends messages."
    $mappings = New-Object System.Collections.Generic.List[object]
    do {
        $openIdSecure = Read-Host "Participant open_id (hidden)" -AsSecureString
        $chatIdSecure = Read-Host "Matching p2p chat_id (hidden)" -AsSecureString
        try {
            $openId = ConvertFrom-InternCredentialSecureString $openIdSecure
            $chatId = ConvertFrom-InternCredentialSecureString $chatIdSecure
            $role = (Read-Host "Role: mentor or peer").Trim().ToLowerInvariant()
            $candidate = [pscustomobject][ordered]@{
                participantIdType = "open_id"; participantOpenId = $openId; role = $role; chatId = $chatId
            }
            $trial = Test-FeishuDirectChatMappings -Mappings (@($mappings.ToArray()) + @($candidate)) `
                -AccessToken ([string]$token.token) -HttpInvoker $http
            if (-not $trial.valid) { throw "invalid" }
            $mappings.Clear()
            foreach ($item in @($trial.mappings)) { [void]$mappings.Add($item) }
            Write-Output "This direct-chat mapping passed the official chat metadata p2p_target_id check."
        } finally {
            if ($null -ne $openIdSecure) { $openIdSecure.Dispose() }
            if ($null -ne $chatIdSecure) { $chatIdSecure.Dispose() }
            $openId = $null; $chatId = $null
        }
        $more = (Read-Host "Add another mapping? Enter y to continue").Trim().ToLowerInvariant()
    } while ($more -ceq "y")
    if (-not (Write-FeishuDirectChatConfigAtomic $ConfigPath $configRead.value @($mappings.ToArray()))) { throw "invalid" }
    Write-Output ("Safely wrote and verified {0} direct-chat mapping(s); no identifier was printed." -f $mappings.Count)
} catch {
    [Console]::Error.WriteLine("Direct-chat setup failed; no identifier was printed.")
    exit 1
}
