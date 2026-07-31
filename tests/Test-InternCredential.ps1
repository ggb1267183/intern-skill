$ErrorActionPreference = "Stop"

$script:TestsPassed = 0
$script:TestsFailed = 0

function Assert-TestTrue {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Assert-TestFalse {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { throw $Message }
}

function Assert-TestEqual {
    param([object]$Expected, [object]$Actual, [string]$Message)
    if ([object]::ReferenceEquals($Expected, $null) -or [object]::ReferenceEquals($Actual, $null)) {
        if (-not [object]::ReferenceEquals($Expected, $Actual)) { throw "$Message Nullability differs." }
        return
    }
    if (-not [object]::ReferenceEquals($Expected.GetType(), $Actual.GetType())) {
        throw "$Message Types differ."
    }
    if ($Expected -is [string]) {
        if (-not [string]::Equals([string]$Expected, [string]$Actual, [System.StringComparison]::Ordinal)) {
            throw "$Message String values differ."
        }
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) { throw "$Message Values differ." }
}

function Assert-TestNotContains {
    param([string]$Text, [string]$Unexpected, [string]$Message)
    if ($Text.IndexOf($Unexpected, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { throw $Message }
}

function Assert-TestBytesEqual {
    param([byte[]]$Expected, [byte[]]$Actual, [string]$Message)
    if ($Expected.Length -ne $Actual.Length) { throw "$Message Byte lengths differ." }
    for ($index = 0; $index -lt $Expected.Length; $index++) {
        if ($Expected[$index] -ne $Actual[$index]) { throw "$Message Bytes differ." }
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

function New-TestSecureString {
    param([string]$Value)
    return ConvertTo-SecureString $Value -AsPlainText -Force
}

function Write-TestUtf8File {
    param([string]$Path, [string]$Content)
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false, $true)))
}

function Get-TestTreeText {
    param([string]$Root)
    $builder = New-Object System.Text.StringBuilder
    foreach ($item in @(Get-ChildItem -LiteralPath $Root -Force -Recurse -ErrorAction Stop)) {
        [void]$builder.AppendLine($item.Name)
        if ($item.PSIsContainer) { continue }
        [byte[]]$bytes = [System.IO.File]::ReadAllBytes($item.FullName)
        [void]$builder.AppendLine([System.Text.Encoding]::UTF8.GetString($bytes))
        [void]$builder.AppendLine([System.Text.Encoding]::ASCII.GetString($bytes))
        [void]$builder.AppendLine([System.Text.Encoding]::Unicode.GetString($bytes))
        [void]$builder.AppendLine([System.Text.Encoding]::BigEndianUnicode.GetString($bytes))
        [void]$builder.AppendLine([Convert]::ToBase64String($bytes))
    }
    return $builder.ToString()
}

function Assert-TestTreeDoesNotContainMarker {
    param([string]$Root, [string]$Marker, [string]$Message)
    $treeText = Get-TestTreeText $Root
    $representations = @(
        $Marker,
        [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Marker)),
        [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($Marker)),
        [Convert]::ToBase64String([System.Text.Encoding]::BigEndianUnicode.GetBytes($Marker))
    )
    foreach ($representation in $representations) {
        Assert-TestNotContains $treeText $representation $Message
    }
}

function Quote-TestProcessArgument {
    param([string]$Value)
    return '"' + ([string]$Value).Replace('\', '\').Replace('"', '\"') + '"'
}

function Invoke-TestPowerShellFile {
    param([string]$ScriptPath, [string[]]$Arguments)
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($value in @('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($Arguments)) {
        [void]$parts.Add((Quote-TestProcessArgument $value))
    }
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = (Get-Command powershell.exe -ErrorAction Stop).Source
    $startInfo.Arguments = $parts -join ' '
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) { throw 'PowerShell test process did not start.' }
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        return [pscustomobject]@{ exitCode = [int]$process.ExitCode; standardOutput = $stdout; standardError = $stderr }
    } finally { $process.Dispose() }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$commonPath = Join-Path $repositoryRoot "scripts\InternCredential.Common.ps1"
$initializerPath = Join-Path $repositoryRoot "scripts\Initialize-InternCredential.ps1"
$deepSeekInitializerPath = Join-Path $repositoryRoot "scripts\Initialize-InternDeepSeek.ps1"
$oauthInitializerPath = Join-Path $repositoryRoot "scripts\Initialize-FeishuOAuth.ps1"
$directInitializerPath = Join-Path $repositoryRoot "scripts\Initialize-FeishuDirectChats.ps1"
$assertionCreatorPath = Join-Path $repositoryRoot "scripts\New-InternLocalPolicyAssertion.ps1"
$testPath = $MyInvocation.MyCommand.Path
$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$testRootPrefix = "intern-skill-v011-credential-tests-"
$testRunId = [guid]::NewGuid().ToString("N")
$testRoot = Join-Path $tempBase ($testRootPrefix + $testRunId)
$fatalFailure = $false

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
    . $commonPath
    Invoke-TestCase "Generated HMAC payload is random, canonical, and never operator-supplied" {
        $firstPayload = New-InternCredentialHmacPayload
        $secondPayload = New-InternCredentialHmacPayload
        [byte[]]$firstBytes = [Convert]::FromBase64String([string]$firstPayload.keyBase64)
        [byte[]]$secondBytes = [Convert]::FromBase64String([string]$secondPayload.keyBase64)
        try {
            Assert-TestEqual "hmac_key" ([string]$firstPayload.kind) "Generated HMAC kind changed."
            Assert-TestEqual 32 $firstBytes.Length "Generated HMAC byte length changed."
            Assert-TestEqual ([Convert]::ToBase64String($firstBytes)) ([string]$firstPayload.keyBase64) "Generated HMAC is not canonical Base64."
            Assert-TestFalse ([string]$firstPayload.credentialInstanceId -ceq [string]$secondPayload.credentialInstanceId) "Generated HMAC instance IDs were reused."
            Assert-TestFalse ([string]$firstPayload.keyBase64 -ceq [string]$secondPayload.keyBase64) "Generated HMAC key material was reused."
        } finally {
            [Array]::Clear($firstBytes, 0, $firstBytes.Length)
            [Array]::Clear($secondBytes, 0, $secondBytes.Length)
            $firstPayload.keyBase64 = $null
            $secondPayload.keyBase64 = $null
        }
    }
    Invoke-TestCase "Windows PowerShell AST 与初始化器无秘密参数" {
        foreach ($path in @($commonPath, $initializerPath, $deepSeekInitializerPath, $oauthInitializerPath, $directInitializerPath, $assertionCreatorPath, $testPath)) {
            $tokens = $null
            $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
            Assert-TestEqual 0 ([int]$errors.Count) "A credential script has AST errors."
        }
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($initializerPath, [ref]$tokens, [ref]$errors)
        $parameters = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        Assert-TestEqual "Force,Kind,Reference" ((@($parameters | Sort-Object) -join ',')) "Initializer public parameters changed."
        foreach ($forbidden in @('Secret', 'Token', 'ApiKey', 'AppSecret', 'HmacKey')) {
            Assert-TestFalse ($parameters -ccontains $forbidden) "Initializer accepts secret material on the command line."
        }
        $tokens = $null
        $errors = $null
        $deepSeekAst = [System.Management.Automation.Language.Parser]::ParseFile($deepSeekInitializerPath, [ref]$tokens, [ref]$errors)
        $deepSeekParameters = @($deepSeekAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath } | Sort-Object)
        Assert-TestEqual 'ConfigPath' ($deepSeekParameters -join ',') 'DeepSeek initializer exposes an unsafe in-place rotation or secret parameter.'
        $tokens = $null
        $errors = $null
        $assertionAst = [System.Management.Automation.Language.Parser]::ParseFile($assertionCreatorPath, [ref]$tokens, [ref]$errors)
        $assertionParameters = @($assertionAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath } | Sort-Object)
        Assert-TestEqual 'AssertionType,ConfigPath,Force,Reference,ValidHours' ($assertionParameters -join ',') 'Local assertion creator public parameters changed.'
        foreach ($forbidden in @('Issuer', 'OrganizationId', 'ProjectId', 'UserOpenId', 'Credential', 'Secret', 'Token')) {
            Assert-TestFalse ($assertionParameters -ccontains $forbidden) "Local assertion creator exposes '$forbidden' on the command line."
        }
        $cli = Invoke-TestPowerShellFile $assertionCreatorPath @('-ConfigPath', 'C:\fixture\private-config.json', '-AssertionType', 'message_history', '-Reference', 'fixture-local-assertion')
        Assert-TestEqual 1 ([int]$cli.exitCode) 'The public assertion creator did not reject redirected input.'
        Assert-TestTrue ([string]::IsNullOrWhiteSpace([string]$cli.standardOutput)) 'The rejected assertion CLI emitted stdout.'
        Assert-TestNotContains ([string]$cli.standardError) 'C:\fixture\private-config.json' 'The rejected assertion CLI leaked its private config path.'
        Assert-TestNotContains ([string]$cli.standardError) 'fixture-local-assertion' 'The rejected assertion CLI leaked its reference.'
        foreach ($entry in @(
            [pscustomobject]@{ path = $deepSeekInitializerPath; label = 'DeepSeek' },
            [pscustomobject]@{ path = $oauthInitializerPath; label = 'OAuth' },
            [pscustomobject]@{ path = $directInitializerPath; label = 'direct-chat' }
        )) {
            $rejected = Invoke-TestPowerShellFile ([string]$entry.path) @('-ConfigPath', 'C:\fixture\private-config.json')
            Assert-TestEqual 1 ([int]$rejected.exitCode) "$([string]$entry.label) initializer did not reject an invalid private config basename."
            Assert-TestTrue ([string]::IsNullOrWhiteSpace([string]$rejected.standardOutput)) "$([string]$entry.label) initializer emitted stdout on rejection."
            Assert-TestNotContains ([string]$rejected.standardError) 'C:\fixture\private-config.json' "$([string]$entry.label) initializer leaked its private config path."
            Assert-TestNotContains ([string]$rejected.standardError) ([string]$repositoryRoot) "$([string]$entry.label) initializer leaked its script path."
            Assert-TestNotContains ([string]$rejected.standardError) '.ps1:' "$([string]$entry.label) initializer leaked PowerShell error metadata."
        }
    }

    Invoke-TestCase "本地策略声明创建器准确标注签发者来源完整性和期限" {
        . $assertionCreatorPath -ConfigPath 'C:\fixture\config.json' -AssertionType message_history -Reference fixture-local-assertion
        $config = [pscustomobject][ordered]@{ synthetic = $true; revision = 11 }
        $settings = [pscustomobject]@{
            status = 'configured'; credentialReference = 'fixture-feishu'; modelCredentialReference = 'fixture-deepseek'
            expectedFeishuUserOpenId = 'ou_fixture_assertion_user'; expectedFeishuTenantKey = 'tenant_fixture'; expectedFeishuAppId = 'cli_fixture_assertion'
            modelProvider = 'deepseek_chat_completions'; model = 'deepseek-v4-flash'; dataPolicyMode = 'deepseek_public_data_policy_accepted'
            messageHistoryAssertionReference = 'fixture-message_history'; modelDataPolicyAssertionReference = 'fixture-model_data_policy'
        }
        $feishu = [pscustomobject]@{
            credentialInstanceId = ('5' * 32); generation = 1; userOpenId = 'ou_fixture_assertion_user'; tenantKey = 'tenant_fixture'; clientId = 'cli_fixture_assertion'; scopes = @('im:message:readonly', 'offline_access')
        }
        $modelCredential = [pscustomobject]@{ kind = 'deepseek_api_key'; credentialInstanceId = ('6' * 32); apiKey = 'fixture-deepseek-key' }
        $now = [DateTimeOffset]::Parse('2026-07-14T02:00:00Z')
        $issuer = 'windows_sid_sha256:' + ('c' * 64)
        foreach ($type in @('message_history', 'model_data_policy')) {
            $assertion = New-InternLocalPolicyAssertionObject $config $settings $feishu $modelCredential $type $issuer $now 8
            Assert-TestEqual 'local_policy_assertion' ([string]$assertion.kind) 'Local assertion kind is misleading.'
            Assert-TestEqual 'local_operator_attestation' ([string]$assertion.authority) 'Local assertion claims an external authority.'
            Assert-TestEqual 'interactive_local_operator' ([string]$assertion.source) 'Local assertion source is incorrect.'
            Assert-TestEqual 'windows_dpapi_current_user' ([string]$assertion.integrity) 'Local assertion integrity mechanism is incorrect.'
            Assert-TestEqual $issuer ([string]$assertion.issuer) 'Local assertion issuer is incorrect.'
            Assert-TestEqual '2026-07-14T10:00:00.0000000+00:00' ([string]$assertion.validUntil) 'Local assertion validity was not bounded to the requested hours.'
            Assert-TestTrue (Test-FeishuReadOnlyLocalPolicyAssertion $assertion $type (Get-FeishuReadOnlyCanonicalHash $config) $settings $feishu $modelCredential $now) 'A freshly created bound local assertion did not validate.'
            Assert-TestFalse (Test-FeishuReadOnlyLocalPolicyAssertion $assertion $type (Get-FeishuReadOnlyCanonicalHash $config) $settings $feishu $modelCredential $now.AddHours(8)) 'An assertion was accepted exactly at its expiry boundary.'
        }
        $written = New-Object System.Collections.Generic.List[object]
        $configReader = { param($Path); return [pscustomobject]@{ valid = $true; value = $config } }.GetNewClosure()
        $settingsProvider = { param($Value); return $settings }.GetNewClosure()
        $credentialReader = {
            param($Reference)
            if ([string]$Reference -ceq 'fixture-feishu') { return $feishu }
            if ([string]$Reference -ceq 'fixture-deepseek') { return $modelCredential }
            throw 'unknown fixture reference'
        }.GetNewClosure()
        $writer = { param($Reference, $Payload, $Force); [void]$written.Add($Payload); return $true }.GetNewClosure()
        foreach ($type in @('message_history', 'model_data_policy')) {
            Assert-TestTrue (Invoke-NewInternLocalPolicyAssertion -LocalConfigPath 'C:\fixture\config.json' -Type $type -LocalReference ('fixture-' + $type) -Hours 8 -Replace $false -Clock { return [DateTimeOffset]::Parse('2026-07-14T02:00:00Z') } -ConfirmationReader { return 'YES' } -ConfigReader $configReader -SettingsProvider $settingsProvider -CredentialReader $credentialReader -IssuerProvider { return ('windows_sid_sha256:' + ('c' * 64)) } -AssertionWriter $writer) 'The public local assertion creator path failed.'
        }
        Assert-TestTrue (Invoke-NewInternLocalPolicyAssertion -LocalConfigPath 'C:\fixture\config.json' -Type message_history -LocalReference '' -Hours 8 -Replace $false -Clock { return [DateTimeOffset]::Parse('2026-07-14T02:00:00Z') } -ConfirmationReader { return 'YES' } -ConfigReader $configReader -SettingsProvider $settingsProvider -CredentialReader $credentialReader -IssuerProvider { return ('windows_sid_sha256:' + ('c' * 64)) } -AssertionWriter $writer) 'The creator did not infer the config-bound assertion reference.'
        Assert-TestEqual 3 $written.Count 'The creator did not persist both local assertion types plus the inferred-reference case.'
        Assert-TestEqual 'message_history,message_history,model_data_policy' ((@($written.ToArray().assertionType) | Sort-Object) -join ',') 'The creator persisted the wrong assertion types.'
        $mismatchRejected = $false
        try {
            [void](Invoke-NewInternLocalPolicyAssertion -LocalConfigPath 'C:\fixture\config.json' -Type message_history -LocalReference 'fixture-wrong-reference' -Hours 8 -Replace $false -Clock { return [DateTimeOffset]::Parse('2026-07-14T02:00:00Z') } -ConfirmationReader { return 'YES' } -ConfigReader $configReader -SettingsProvider $settingsProvider -CredentialReader $credentialReader -IssuerProvider { return ('windows_sid_sha256:' + ('c' * 64)) } -AssertionWriter $writer)
        } catch { $mismatchRejected = $true }
        Assert-TestTrue $mismatchRejected 'The assertion creator accepted a reference that was not bound by the private config.'
    }

    Invoke-TestCase "三类当前用户 DPAPI 凭据往返且 envelope 无明文" {
        $store = Join-Path $testRoot "roundtrip-store"
        $hmacBytes = [byte[]](1..32)
        $hmacText = [Convert]::ToBase64String($hmacBytes)
        $cases = @(
            [pscustomobject]@{ reference = 'fixture-feishu'; kind = 'feishu_app'; primary = 'cli_fixture_dpapi_app'; secondary = 'DPAPI-FEISHU-SENTINEL-ZXQJ-7319' },
            [pscustomobject]@{ reference = 'fixture-deepseek'; kind = 'deepseek_api_key'; primary = 'DPAPI-DEEPSEEK-SENTINEL-ZXQJ-7319'; secondary = $null },
            [pscustomobject]@{ reference = 'fixture-hmac'; kind = 'hmac_key'; primary = $hmacText; secondary = $null }
        )
        foreach ($case in $cases) {
            $primary = New-TestSecureString $case.primary
            $secondary = $null
            if ($null -ne $case.secondary) { $secondary = New-TestSecureString $case.secondary }
            try {
                Assert-TestTrue (Write-InternCredentialFromSecureStrings -Reference $case.reference -Kind $case.kind -PrimarySecret $primary -SecondarySecret $secondary -StoreDirectory $store) "Credential write failed."
            } finally {
                $primary.Dispose()
                if ($null -ne $secondary) { $secondary.Dispose() }
            }
            Assert-TestTrue (Test-InternCredentialAvailable -Reference $case.reference -StoreDirectory $store) "Stored credential is unavailable."
            $value = Get-InternCredential -Reference $case.reference -StoreDirectory $store
            Assert-TestEqual $case.kind ([string]$value.kind) "Credential kind changed."
            switch ($case.kind) {
                'feishu_app' {
                    Assert-TestEqual $case.primary ([string]$value.appId) "App ID roundtrip failed."
                    Assert-TestEqual $case.secondary ([string]$value.appSecret) "App secret roundtrip failed."
                }
                'deepseek_api_key' { Assert-TestEqual $case.primary ([string]$value.apiKey) "API key roundtrip failed." }
                'hmac_key' { Assert-TestBytesEqual $hmacBytes ([byte[]]$value.key) "HMAC key roundtrip failed." }
            }
            $path = Get-InternCredentialFilePath -Reference $case.reference -StoreDirectory $store
            $bytes = [System.IO.File]::ReadAllBytes($path)
            Assert-TestFalse ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) "Credential envelope contains a BOM."
            $envelopeText = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding($false, $true)))
            Assert-TestNotContains $envelopeText $case.primary "Credential envelope contains the primary secret."
            if ($null -ne $case.secondary) {
                Assert-TestNotContains $envelopeText $case.secondary "Credential envelope contains the secondary secret."
            }
        }
        $treeText = Get-TestTreeText $store
        foreach ($secret in @('cli_fixture_dpapi_app', 'DPAPI-FEISHU-SENTINEL-ZXQJ-7319', 'DPAPI-DEEPSEEK-SENTINEL-ZXQJ-7319', $hmacText)) {
            Assert-TestNotContains $treeText $secret "Credential store tree contains plaintext secret material."
        }
    }

    Invoke-TestCase "用户 OAuth 与两类本地策略声明严格往返" {
        $store = Join-Path $testRoot "v011-payload-store"
        $oauth = [pscustomobject][ordered]@{
            kind = "feishu_user_oauth"
            credentialInstanceId = ("1" * 32)
            generation = 1
            clientId = "cli_fixture_user"
            clientSecret = "USER-OAUTH-CLIENT-SECRET-ZXQJ-7319"
            userOpenId = "ou_fixture_current_user"
            tenantKey = "tenant_fixture"
            scopes = @("im:message:readonly", "offline_access")
            accessToken = "u-fixture-access-token"
            refreshToken = "fixture-refresh-token"
            accessTokenExpiresAt = "2026-07-14T10:00:00.0000000+00:00"
            refreshTokenExpiresAt = "2027-07-13T10:00:00.0000000+00:00"
        }
        Assert-TestTrue (Write-InternCredentialPayloadObject -Reference "fixture-user-oauth" -Kind feishu_user_oauth -Payload $oauth -StoreDirectory $store) "User OAuth write failed."
        $oauthRead = Get-InternCredential -Reference "fixture-user-oauth" -StoreDirectory $store
        Assert-TestEqual "u-fixture-access-token" ([string]$oauthRead.accessToken) "User access token did not round-trip."
        Assert-TestEqual "fixture-refresh-token" ([string]$oauthRead.refreshToken) "Refresh token did not round-trip."

        $clientId = New-TestSecureString 'cli_fixture_imported'
        $clientSecret = New-TestSecureString 'IMPORTED-CLIENT-SECRET-ZXQJ-7319'
        $accessToken = New-TestSecureString 'u-imported-access'
        $refreshToken = New-TestSecureString 'imported-refresh'
        $userOpenId = New-TestSecureString 'ou_fixture_imported_user'
        $tenantKey = New-TestSecureString 'tenant_fixture'
        $scopes = New-TestSecureString 'offline_access im:message:readonly'
        try {
            Assert-TestTrue (Write-InternCredentialFromSecureStrings -Reference 'fixture-imported-oauth' -Kind feishu_user_oauth -PrimarySecret $clientId -SecondarySecret $clientSecret -TertiarySecret $accessToken -QuaternarySecret $refreshToken -SubjectSecret $userOpenId -TenantSecret $tenantKey -ScopesSecret $scopes -AccessTokenExpiresAt '2026-07-14T10:00:00.0000000+00:00' -RefreshTokenExpiresAt '2027-07-13T10:00:00.0000000+00:00' -StoreDirectory $store) 'Imported OAuth credential write failed.'
        } finally {
            foreach ($secret in @($clientId, $clientSecret, $accessToken, $refreshToken, $userOpenId, $tenantKey, $scopes)) { $secret.Dispose() }
        }
        $imported = Get-InternCredential -Reference 'fixture-imported-oauth' -StoreDirectory $store
        Assert-TestEqual 0 ([int]$imported.generation) 'A manually imported OAuth scope was incorrectly marked as verified.'

        foreach ($approval in @(
            [pscustomobject][ordered]@{
                kind = "local_policy_assertion"; schemaVersion = 2; assertionType = "message_history"
                authority = "local_operator_attestation"; issuer = ("windows_sid_sha256:" + ("a" * 64)); source = "interactive_local_operator"; integrity = "windows_dpapi_current_user"
                assertionId = ("a" * 32); configHash = ("a" * 64); issuedAt = "2026-07-14T01:00:00.0000000+00:00"; validFrom = "2026-07-14T01:00:00.0000000+00:00"; validUntil = "2026-07-14T09:00:00.0000000+00:00"
                feishuCredentialInstanceId = ("1" * 32); feishuUserOpenId = "ou_fixture_current_user"; feishuTenantKey = "tenant_fixture"; feishuAppId = "cli_fixture_user"
                scopeHash = ("c" * 64); permissionScope = "user_visible_and_app_readable_chat_history"
            },
            [pscustomobject][ordered]@{
                kind = "local_policy_assertion"; schemaVersion = 2; assertionType = "model_data_policy"
                authority = "local_operator_attestation"; issuer = ("windows_sid_sha256:" + ("b" * 64)); source = "interactive_local_operator"; integrity = "windows_dpapi_current_user"
                assertionId = ("b" * 32); configHash = ("b" * 64); issuedAt = "2026-07-14T01:00:00.0000000+00:00"; validFrom = "2026-07-14T01:00:00.0000000+00:00"; validUntil = "2026-07-14T09:00:00.0000000+00:00"
                modelCredentialInstanceId = ("2" * 32); provider = "deepseek_chat_completions"; model = "deepseek-v4-flash"; dataPolicyMode = "deepseek_public_data_policy_accepted"
                jsonOutputSupported = $true; strictSchemaValidatedLocally = $true; toolsDisabled = $true; thinkingDisabled = $true; streamDisabled = $true
                contextCachingAccepted = $true; exactRetentionUnknownAccepted = $true; noStoreUnavailableAccepted = $true; capabilityEvidence = "operator_reviewed_deepseek_public_contract"
            }
        )) {
            $reference = "fixture-approval-" + [string]$approval.assertionType
            Assert-TestTrue (Write-InternCredentialPayloadObject -Reference $reference -Kind local_policy_assertion -Payload $approval -StoreDirectory $store) "Local assertion write failed."
            $approvalRead = Get-InternCredential -Reference $reference -StoreDirectory $store
            Assert-TestEqual ([string]$approval.assertionType) ([string]$approvalRead.assertionType) "Local assertion type did not round-trip."
        }
        $tree = Get-TestTreeText $store
        foreach ($secret in @($oauth.clientSecret, $oauth.accessToken, $oauth.refreshToken)) {
            Assert-TestNotContains $tree ([string]$secret) "A v0.11 credential secret reached the envelope tree."
        }
    }

    Invoke-TestCase "DPAPI 密文绑定引用、类型与 schema 版本" {
        $store = Join-Path $testRoot "entropy-binding-store"
        $sourceSecret = New-TestSecureString "ENTROPY-BINDING-SENTINEL-ZXQJ-7319"
        try {
            Assert-TestTrue (Write-InternCredentialFromSecureStrings -Reference "fixture-binding-source" -Kind deepseek_api_key -PrimarySecret $sourceSecret -StoreDirectory $store) "Binding source write failed."
        } finally { $sourceSecret.Dispose() }
        $sourcePath = Get-InternCredentialFilePath -Reference "fixture-binding-source" -StoreDirectory $store
        $targetPath = Get-InternCredentialFilePath -Reference "fixture-binding-target" -StoreDirectory $store
        Copy-Item -LiteralPath $sourcePath -Destination $targetPath
        $referenceFailure = ""
        try { [void](Get-InternCredential -Reference "fixture-binding-target" -StoreDirectory $store) } catch { $referenceFailure = [string]$_.Exception.Message }
        Assert-TestEqual "凭据不可用。" $referenceFailure "Cross-reference ciphertext copy was accepted."

        $kindEnvelope = Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $kindEnvelope.kind = "hmac_key"
        Write-TestUtf8File $sourcePath ($kindEnvelope | ConvertTo-Json -Compress)
        $kindFailure = ""
        try { [void](Get-InternCredential -Reference "fixture-binding-source" -StoreDirectory $store) } catch { $kindFailure = [string]$_.Exception.Message }
        Assert-TestEqual "凭据不可用。" $kindFailure "Cross-kind ciphertext reuse was accepted."
    }

    Invoke-TestCase "重复引用无 Force 保持字节且 Force 原子替换" {
        $store = Join-Path $testRoot "replace-store"
        $reference = 'fixture-replace'
        $firstSecret = 'DPAPI-FIRST-SENTINEL-ZXQJ-7319'
        $secondSecret = 'DPAPI-SECOND-SENTINEL-ZXQJ-7319'
        $first = New-TestSecureString $firstSecret
        try {
            [void](Write-InternCredentialFromSecureStrings -Reference $reference -Kind deepseek_api_key -PrimarySecret $first -StoreDirectory $store)
        } finally { $first.Dispose() }
        $path = Get-InternCredentialFilePath -Reference $reference -StoreDirectory $store
        $before = [System.IO.File]::ReadAllBytes($path)
        $firstInstanceId = [string](Get-InternCredential -Reference $reference -StoreDirectory $store).credentialInstanceId
        $second = New-TestSecureString $secondSecret
        $failureText = ""
        try {
            try {
                [void](Write-InternCredentialFromSecureStrings -Reference $reference -Kind deepseek_api_key -PrimarySecret $second -StoreDirectory $store)
            } catch { $failureText = [string]$_.Exception.Message }
        } finally { $second.Dispose() }
        Assert-TestEqual "凭据写入失败。" $failureText "Duplicate reference did not fail generically."
        Assert-TestNotContains $failureText $secondSecret "Duplicate reference error leaked the replacement secret."
        Assert-TestBytesEqual $before ([System.IO.File]::ReadAllBytes($path)) "Duplicate reference changed existing bytes."

        $forced = New-TestSecureString $secondSecret
        try {
            [void](Write-InternCredentialFromSecureStrings -Reference $reference -Kind deepseek_api_key -PrimarySecret $forced -StoreDirectory $store -Force)
        } finally { $forced.Dispose() }
        $forcedInstanceId = [string](Get-InternCredential -Reference $reference -StoreDirectory $store).credentialInstanceId
        Assert-TestFalse ([string]::Equals($firstInstanceId, $forcedInstanceId, [System.StringComparison]::Ordinal)) 'Force replacement retained the old credential instance identity.'
        $value = Get-InternCredential -Reference $reference -StoreDirectory $store
        Assert-TestEqual $secondSecret ([string]$value.apiKey) "Forced replacement did not update the protected payload."
    }

    Invoke-TestCase "篡改和错误 envelope 仅返回固定错误" {
        $store = Join-Path $testRoot "tamper-store"
        $secretText = 'DPAPI-TAMPER-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        try {
            [void](Write-InternCredentialFromSecureStrings -Reference 'fixture-tamper' -Kind deepseek_api_key -PrimarySecret $secret -StoreDirectory $store)
        } finally { $secret.Dispose() }
        $path = Get-InternCredentialFilePath -Reference 'fixture-tamper' -StoreDirectory $store
        $envelope = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding($false, $true))) | ConvertFrom-Json
        $envelope.protectedPayload = [Convert]::ToBase64String((New-Object byte[] 64))
        Write-TestUtf8File $path ($envelope | ConvertTo-Json -Compress)
        $failure = ""
        try { [void](Get-InternCredential -Reference 'fixture-tamper' -StoreDirectory $store) } catch { $failure = [string]$_.Exception.Message }
        Assert-TestEqual "凭据不可用。" $failure "Tampered DPAPI payload did not fail generically."
        Assert-TestNotContains $failure $secretText "Tampered payload error leaked a secret."

        Write-TestUtf8File $path '{"schemaVersion":1,"provider":"windows_dpapi_current_user","kind":"deepseek_api_key","kind":"hmac_key","protectedPayload":"AA=="}'
        $duplicateFailure = ""
        try { [void](Read-InternCredentialEnvelope -Reference 'fixture-tamper' -StoreDirectory $store) } catch { $duplicateFailure = [string]$_.Exception.Message }
        Assert-TestEqual "凭据不可用。" $duplicateFailure "Duplicate envelope keys were accepted."
    }

    Invoke-TestCase "HardLink 和 junction 存储失败关闭且外部字节不变" {
        $store = Join-Path $testRoot "hardlink-store"
        $secret = New-TestSecureString 'DPAPI-HARDLINK-SENTINEL-ZXQJ-7319'
        try {
            [void](Write-InternCredentialFromSecureStrings -Reference 'fixture-hardlink' -Kind deepseek_api_key -PrimarySecret $secret -StoreDirectory $store)
        } finally { $secret.Dispose() }
        $path = Get-InternCredentialFilePath -Reference 'fixture-hardlink' -StoreDirectory $store
        $outside = Join-Path $testRoot 'outside-envelope.json'
        Copy-Item -LiteralPath $path -Destination $outside
        Remove-Item -LiteralPath $path -Force
        New-Item -ItemType HardLink -Path $path -Target $outside | Out-Null
        $outsideBefore = [System.IO.File]::ReadAllBytes($outside)
        $hardFailure = ""
        try { [void](Read-InternCredentialEnvelope -Reference 'fixture-hardlink' -StoreDirectory $store) } catch { $hardFailure = [string]$_.Exception.Message }
        Assert-TestEqual "凭据不可用。" $hardFailure "A hard-linked credential envelope was read."
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outside)) "HardLink rejection changed outside bytes."

        $junctionTarget = Join-Path $testRoot 'junction-target'
        $junctionStore = Join-Path $testRoot 'junction-store'
        New-Item -ItemType Directory -Path $junctionTarget -Force | Out-Null
        New-Item -ItemType Junction -Path $junctionStore -Target $junctionTarget | Out-Null
        Assert-TestFalse (Test-InternCredentialStoreDirectorySafety $junctionStore) "A junction credential store was accepted."
        $junctionSecret = New-TestSecureString 'DPAPI-JUNCTION-SENTINEL-ZXQJ-7319'
        $junctionFailure = ""
        try {
            try {
                [void](Write-InternCredentialFromSecureStrings -Reference 'fixture-junction' -Kind deepseek_api_key -PrimarySecret $junctionSecret -StoreDirectory $junctionStore)
            } catch { $junctionFailure = [string]$_.Exception.Message }
        } finally { $junctionSecret.Dispose() }
        Assert-TestEqual "凭据写入失败。" $junctionFailure "A junction credential store did not fail generically."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $junctionTarget -Force).Count "Junction rejection wrote into its target."
    }

    Invoke-TestCase "原子移动失败清理临时文件且异常不含秘密" {
        $store = Join-Path $testRoot "move-failure-store"
        $secretText = 'DPAPI-MOVE-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        $moveState = [pscustomobject]@{ failure = "" }
        try {
            & {
                function Move-InternCredentialFileAtomic {
                    param([string]$SourcePath, [string]$DestinationPath, [switch]$ReplaceExisting)
                    throw "fixture atomic move failure"
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings -Reference 'fixture-move-failure' -Kind deepseek_api_key -PrimarySecret $secret -StoreDirectory $store)
                } catch { $moveState.failure = [string]$_.Exception.Message }
            }
        } finally { $secret.Dispose() }
        Assert-TestEqual "凭据写入失败。" ([string]$moveState.failure) "Atomic move failure did not use the fixed error."
        Assert-TestNotContains ([string]$moveState.failure) $secretText "Atomic move failure leaked the secret."
        $target = Get-InternCredentialFilePath -Reference 'fixture-move-failure' -StoreDirectory $store
        Assert-TestFalse (Test-Path -LiteralPath $target) "Atomic move failure created a target envelope."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count "Atomic move failure left a temporary file."
        Assert-TestTreeDoesNotContainMarker $testRoot $secretText "Atomic move sentinel reached the temporary tree in a text or binary encoding."
    }

    Invoke-TestCase "同句柄移动拒绝不匹配的源路径" {
        $store = Join-Path $testRoot 'handle-source-binding-store'
        New-Item -ItemType Directory -Path $store -Force | Out-Null
        $temporary = Join-Path $store ('.intern-credential-' + [guid]::NewGuid().ToString('N') + '.tmp')
        $wrongSource = Join-Path $store ('.intern-credential-' + [guid]::NewGuid().ToString('N') + '.tmp')
        $destination = Join-Path $store 'fixture-handle-source-binding.dpapi.json'
        $handle = Open-InternCredentialAtomicWriteHandle $temporary
        Assert-TestTrue ($null -ne $handle) 'The handle-source binding fixture could not open its native handle.'
        $failed = $false
        try {
            $script:InternCredentialAtomicWriteHandle = $handle
            try {
                [void](Move-InternCredentialFileAtomic -SourcePath $wrongSource -DestinationPath $destination)
            } catch {
                $failed = ([string]$_.Exception.Message -ceq '凭据原子写入失败。')
            }
            Assert-TestTrue $failed 'A live credential handle accepted a different source path.'
            Assert-TestTrue (Test-Path -LiteralPath $temporary -PathType Leaf) 'A mismatched source path moved the live temporary file.'
            Assert-TestFalse (Test-Path -LiteralPath $destination) 'A mismatched source path created a destination.'
        } finally {
            $script:InternCredentialAtomicWriteHandle = $null
            if ($null -ne $handle) {
                [void]$handle.MarkDelete()
                $handle.Dispose()
            }
        }
        Assert-TestFalse (Test-Path -LiteralPath $temporary) 'The handle-source binding fixture did not clean its own temporary file.'
    }

    Invoke-TestCase "活句柄阻止同字节临时路径替换且无目标" {
        $store = Join-Path $testRoot "same-bytes-replacement-store"
        $secretText = 'DPAPI-SAME-BYTES-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        $state = [pscustomobject]@{ failure = ""; deleteBlocked = $false; replacementWritten = $false }
        try {
            & {
                function Move-InternCredentialFileAtomic {
                    param([string]$SourcePath, [string]$DestinationPath, [switch]$ReplaceExisting)
                    try {
                        try {
                            [System.IO.File]::Delete($SourcePath)
                        } catch {
                            $state.deleteBlocked = $true
                            throw
                        }
                        [System.IO.File]::WriteAllBytes($SourcePath, [byte[]](1, 2, 3, 4))
                        $state.replacementWritten = $true
                    } finally { }
                    $flags = 8
                    if ($ReplaceExisting) { $flags = $flags -bor 1 }
                    if (-not [InternSkillCredentialAtomicFileV011]::MoveFileEx($SourcePath, $DestinationPath, $flags)) {
                        throw "fixture native move failure"
                    }
                    return $true
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings `
                        -Reference 'fixture-same-bytes-replacement' `
                        -Kind deepseek_api_key `
                        -PrimarySecret $secret `
                        -StoreDirectory $store)
                } catch { $state.failure = [string]$_.Exception.Message }
            }
        } finally { $secret.Dispose() }
        Assert-TestEqual "凭据写入失败。" ([string]$state.failure) "A same-byte temporary replacement was accepted."
        Assert-TestTrue ([bool]$state.deleteBlocked) "The live native handle did not block temporary-path deletion."
        Assert-TestFalse ([bool]$state.replacementWritten) "A same-byte replacement was written over the live temporary path."
        $target = Get-InternCredentialFilePath -Reference 'fixture-same-bytes-replacement' -StoreDirectory $store
        Assert-TestFalse (Test-Path -LiteralPath $target) "Identity mismatch left a target envelope."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count "Identity mismatch left a temporary file."
        Assert-TestTreeDoesNotContainMarker $testRoot $secretText "Identity mismatch leaked the secret in a text or binary encoding."
    }

    Invoke-TestCase "活句柄阻止临时路径替换为外部 HardLink" {
        $store = Join-Path $testRoot 'hardlink-replacement-race-store'
        New-Item -ItemType Directory -Path $store -Force | Out-Null
        $outside = Join-Path $testRoot 'hardlink-replacement-outside.bin'
        Write-TestUtf8File $outside 'synthetic-outside-credential-bytes'
        $outsideBefore = [System.IO.File]::ReadAllBytes($outside)
        $secretText = 'DPAPI-HARDLINK-RACE-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        $state = [pscustomobject]@{ failure = ''; deleteBlocked = $false; hardLinkCreated = $false }
        try {
            & {
                function Move-InternCredentialFileAtomic {
                    param([string]$SourcePath, [string]$DestinationPath, [switch]$ReplaceExisting)
                    try {
                        [System.IO.File]::Delete($SourcePath)
                    } catch {
                        $state.deleteBlocked = $true
                    }
                    try {
                        New-Item -ItemType HardLink -Path $SourcePath -Target $outside -ErrorAction Stop | Out-Null
                        $state.hardLinkCreated = $true
                    } catch {
                    }
                    throw 'fixture hardlink replacement race blocked'
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings `
                        -Reference 'fixture-hardlink-replacement-race' `
                        -Kind deepseek_api_key `
                        -PrimarySecret $secret `
                        -StoreDirectory $store)
                } catch { $state.failure = [string]$_.Exception.Message }
            }
        } finally { $secret.Dispose() }
        Assert-TestEqual '凭据写入失败。' ([string]$state.failure) 'A HardLink replacement race did not fail generically.'
        Assert-TestTrue ([bool]$state.deleteBlocked) 'The live native handle did not block deletion before a HardLink replacement.'
        Assert-TestFalse ([bool]$state.hardLinkCreated) 'An outside HardLink replaced the live credential temporary path.'
        Assert-TestBytesEqual $outsideBefore ([System.IO.File]::ReadAllBytes($outside)) 'The blocked HardLink race changed outside bytes.'
        $target = Get-InternCredentialFilePath -Reference 'fixture-hardlink-replacement-race' -StoreDirectory $store
        Assert-TestFalse (Test-Path -LiteralPath $target) 'A blocked HardLink replacement race left a target envelope.'
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count 'A blocked HardLink replacement race left a temporary file.'
        Assert-TestTreeDoesNotContainMarker $testRoot $secretText 'A blocked HardLink replacement race leaked the secret in a text or binary encoding.'
    }

    Invoke-TestCase "活句柄阻止绕过句柄的路径移动和篡改" {
        $store = Join-Path $testRoot "post-move-hash-store"
        $secretText = 'DPAPI-POST-MOVE-HASH-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        $state = [pscustomobject]@{ failure = ""; deleteBlocked = $false; replacementWritten = $false }
        try {
            & {
                function Move-InternCredentialFileAtomic {
                    param([string]$SourcePath, [string]$DestinationPath, [switch]$ReplaceExisting)
                    $flags = 8
                    if ($ReplaceExisting) { $flags = $flags -bor 1 }
                    if (-not [InternSkillCredentialAtomicFileV011]::MoveFileEx($SourcePath, $DestinationPath, $flags)) {
                        throw "fixture native move failure"
                    }
                    Write-TestUtf8File $DestinationPath '{"fixture":"post-move mutation"}'
                    return $true
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings `
                        -Reference 'fixture-post-move-hash' `
                        -Kind deepseek_api_key `
                        -PrimarySecret $secret `
                        -StoreDirectory $store)
                } catch { $state.failure = [string]$_.Exception.Message }
            }
        } finally { $secret.Dispose() }
        Assert-TestEqual "凭据写入失败。" ([string]$state.failure) "A post-move hash mismatch was accepted."
        $target = Get-InternCredentialFilePath -Reference 'fixture-post-move-hash' -StoreDirectory $store
        Assert-TestFalse (Test-Path -LiteralPath $target) "Hash mismatch left a target envelope."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count "Hash mismatch left a temporary file."
        Assert-TestTreeDoesNotContainMarker $testRoot $secretText "Hash mismatch leaked the secret in a text or binary encoding."
    }

    Invoke-TestCase "活句柄阻止绕过句柄的移动后异常且安全清理" {
        $store = Join-Path $testRoot "move-then-throw-store"
        $secretText = 'DPAPI-MOVE-THEN-THROW-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        $state = [pscustomobject]@{ failure = ""; deleteBlocked = $false; replacementWritten = $false }
        try {
            & {
                function Move-InternCredentialFileAtomic {
                    param([string]$SourcePath, [string]$DestinationPath, [switch]$ReplaceExisting)
                    $flags = 8
                    if ($ReplaceExisting) { $flags = $flags -bor 1 }
                    if (-not [InternSkillCredentialAtomicFileV011]::MoveFileEx($SourcePath, $DestinationPath, $flags)) {
                        throw "fixture native move failure"
                    }
                    throw "fixture failure after native move"
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings `
                        -Reference 'fixture-move-then-throw' `
                        -Kind deepseek_api_key `
                        -PrimarySecret $secret `
                        -StoreDirectory $store)
                } catch { $state.failure = [string]$_.Exception.Message }
            }
        } finally { $secret.Dispose() }
        Assert-TestEqual "凭据写入失败。" ([string]$state.failure) "A post-move exception did not fail generically."
        $target = Get-InternCredentialFilePath -Reference 'fixture-move-then-throw' -StoreDirectory $store
        Assert-TestFalse (Test-Path -LiteralPath $target) "A post-move exception left a target envelope."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count "A post-move exception left a temporary file."
        Assert-TestTreeDoesNotContainMarker $testRoot $secretText "A post-move exception leaked the secret in a text or binary encoding."
    }

    Invoke-TestCase "临时句柄打开后根到叶复核失败则同句柄清理" {
        $store = Join-Path $testRoot "post-open-safety-failure-store"
        $reference = 'fixture-post-open-safety-failure'
        $secretText = 'DPAPI-POST-OPEN-SAFETY-SENTINEL-ZXQJ-7319'
        $secret = New-TestSecureString $secretText
        $state = [pscustomobject]@{ failure = ""; opened = $false; rejected = $false }
        $originalOpenHandle = ${function:Open-InternCredentialAtomicWriteHandle}
        $originalStoreSafety = ${function:Test-InternCredentialStoreDirectorySafety}
        try {
            & {
                param([scriptblock]$OpenHandle, [scriptblock]$StoreSafety)
                function Open-InternCredentialAtomicWriteHandle {
                    param([string]$Path)
                    $value = & $OpenHandle -Path $Path
                    if ($null -ne $value) { $state.opened = $true }
                    return $value
                }
                function Test-InternCredentialStoreDirectorySafety {
                    param([string]$StoreDirectory)
                    if ($state.opened) {
                        $state.rejected = $true
                        return $false
                    }
                    return & $StoreSafety -StoreDirectory $StoreDirectory
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings `
                        -Reference $reference `
                        -Kind deepseek_api_key `
                        -PrimarySecret $secret `
                        -StoreDirectory $store)
                } catch { $state.failure = [string]$_.Exception.Message }
            } $originalOpenHandle $originalStoreSafety
        } finally { $secret.Dispose() }
        Assert-TestTrue ([bool]$state.opened) "The native temporary handle seam did not run."
        Assert-TestTrue ([bool]$state.rejected) "The post-open root-to-leaf safety seam did not run."
        Assert-TestEqual "凭据写入失败。" ([string]$state.failure) "A post-open safety failure did not fail generically."
        $target = Get-InternCredentialFilePath -Reference $reference -StoreDirectory $store
        Assert-TestFalse (Test-Path -LiteralPath $target) "A post-open safety failure left a target envelope."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count "A post-open safety failure left a temporary file."
        Assert-TestTreeDoesNotContainMarker $testRoot $secretText "A post-open safety failure leaked the secret in a text or binary encoding."
    }

    Invoke-TestCase "Force 移动在触碰旧目标前失败时保留原字节" {
        $store = Join-Path $testRoot "force-failure-preserve-store"
        $reference = 'fixture-force-failure-preserve'
        $first = New-TestSecureString 'DPAPI-FORCE-OLD-SENTINEL-ZXQJ-7319'
        try {
            [void](Write-InternCredentialFromSecureStrings -Reference $reference -Kind deepseek_api_key -PrimarySecret $first -StoreDirectory $store)
        } finally { $first.Dispose() }
        $target = Get-InternCredentialFilePath -Reference $reference -StoreDirectory $store
        $before = [System.IO.File]::ReadAllBytes($target)
        $secondText = 'DPAPI-FORCE-NEW-SENTINEL-ZXQJ-7319'
        $second = New-TestSecureString $secondText
        $state = [pscustomobject]@{ failure = ""; deleteBlocked = $false; replacementWritten = $false }
        try {
            & {
                function Move-InternCredentialFileAtomic {
                    param([string]$SourcePath, [string]$DestinationPath, [switch]$ReplaceExisting)
                    try {
                        try {
                            [System.IO.File]::Delete($SourcePath)
                        } catch {
                            $state.deleteBlocked = $true
                            throw
                        }
                        [System.IO.File]::WriteAllBytes($SourcePath, [byte[]](5, 6, 7, 8))
                        $state.replacementWritten = $true
                        $flags = 9
                        if (-not [InternSkillCredentialAtomicFileV011]::MoveFileEx($SourcePath, $DestinationPath, $flags)) {
                            throw "fixture native move failure"
                        }
                    } finally { }
                }
                try {
                    [void](Write-InternCredentialFromSecureStrings `
                        -Reference $reference `
                        -Kind deepseek_api_key `
                        -PrimarySecret $second `
                        -StoreDirectory $store `
                        -Force)
                } catch { $state.failure = [string]$_.Exception.Message }
            }
        } finally { $second.Dispose() }
        Assert-TestEqual "凭据写入失败。" ([string]$state.failure) "A failed forced move did not fail generically."
        Assert-TestTrue ([bool]$state.deleteBlocked) "The live native handle did not block the forced replacement race."
        Assert-TestFalse ([bool]$state.replacementWritten) "The forced replacement race wrote a substitute temporary file."
        Assert-TestBytesEqual $before ([System.IO.File]::ReadAllBytes($target)) "A failed forced move changed or removed the prior target."
        Assert-TestEqual 0 @(Get-ChildItem -LiteralPath $store -Force -File | Where-Object { $_.Name -like '.intern-credential-*.tmp' }).Count "A failed forced move left a temporary file."
        Assert-TestTreeDoesNotContainMarker $testRoot $secondText "A failed forced move leaked the replacement secret in a text or binary encoding."
    }

    Invoke-TestCase "真实并发刷新仅一次提交且陈旧 CAS 不能覆盖新令牌" {
        $store = Join-Path $testRoot 'concurrent-refresh-store'
        $reference = 'fixture-concurrent-oauth'
        $initial = [pscustomobject][ordered]@{
            kind = 'feishu_user_oauth'; credentialInstanceId = ('3' * 32); generation = 1
            clientId = 'cli_fixture_concurrent'; clientSecret = 'CONCURRENT-CLIENT-SECRET-ZXQJ-7319'
            userOpenId = 'ou_fixture_concurrent_user'; tenantKey = 'tenant_fixture'; scopes = @('im:message:readonly', 'offline_access')
            accessToken = 'expired-access'; refreshToken = 'single-use-refresh'
            accessTokenExpiresAt = '2026-07-14T00:00:00.0000000+00:00'; refreshTokenExpiresAt = '2027-07-14T00:00:00.0000000+00:00'
        }
        Assert-TestTrue (Write-InternCredentialPayloadObject -Reference $reference -Kind feishu_user_oauth -Payload $initial -StoreDirectory $store) 'Concurrent refresh fixture write failed.'
        $wideWindowLock = Open-InternCredentialRefreshLock -Reference $reference -StoreDirectory $store -TimeoutMilliseconds 86460000
        Assert-TestTrue ($null -ne $wideWindowLock) 'Credential lock rejected a wait window that covers the configured refresh runtime.'
        $wideWindowLock.Dispose()
        $worker = {
            param($CommonPath, $StorePath, $ReferenceValue, $WorkerName)
            . $CommonPath
            $action = {
                param($Current)
                if ([string]$Current.accessToken -ceq 'fresh-access') {
                    return [pscustomobject]@{ commit = $false; credential = $null; result = ($WorkerName + ':reused') }
                }
                if ($WorkerName -ceq 'second' -and [string]$Current.accessToken -cne 'expired-access') {
                    throw 'a losing refresh request must not be issued'
                }
                Start-Sleep -Milliseconds 300
                $updated = [pscustomobject][ordered]@{
                    kind = 'feishu_user_oauth'; credentialInstanceId = [string]$Current.credentialInstanceId; generation = ([int]$Current.generation + 1)
                    clientId = [string]$Current.clientId; clientSecret = [string]$Current.clientSecret
                    userOpenId = [string]$Current.userOpenId; tenantKey = [string]$Current.tenantKey; scopes = [string[]]@($Current.scopes)
                    accessToken = 'fresh-access'; refreshToken = 'rotated-refresh'
                    accessTokenExpiresAt = '2026-07-14T12:00:00.0000000+00:00'; refreshTokenExpiresAt = '2027-07-14T00:00:00.0000000+00:00'
                }
                return [pscustomobject]@{ commit = $true; credential = $updated; result = ($WorkerName + ':refreshed') }
            }.GetNewClosure()
            return Invoke-InternCredentialUserOAuthTransaction -Reference $ReferenceValue -StoreDirectory $StorePath -Action $action
        }
        $jobs = @(
            Start-Job -ScriptBlock $worker -ArgumentList $commonPath, $store, $reference, 'first'
            Start-Job -ScriptBlock $worker -ArgumentList $commonPath, $store, $reference, 'second'
        )
        try {
            [void](Wait-Job -Job $jobs -Timeout 20)
            foreach ($job in $jobs) { Assert-TestEqual 'Completed' ([string]$job.State) 'A concurrent refresh worker did not complete.' }
            $outputs = @($jobs | Receive-Job)
            Assert-TestEqual 2 $outputs.Count 'Concurrent refresh workers did not both return.'
            Assert-TestEqual 1 @($outputs | Where-Object { [string]$_ -like '*:refreshed' }).Count 'More than one concurrent refresher committed.'
            Assert-TestEqual 1 @($outputs | Where-Object { [string]$_ -like '*:reused' }).Count 'The losing refresher did not re-read the committed credential.'
        } finally {
            $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
        }
        $current = Get-InternCredential -Reference $reference -StoreDirectory $store
        Assert-TestEqual 2 ([int]$current.generation) 'Concurrent refresh advanced the generation more than once.'
        Assert-TestEqual 'fresh-access' ([string]$current.accessToken) 'Concurrent refresh did not retain the committed access token.'
        Assert-TestEqual 'rotated-refresh' ([string]$current.refreshToken) 'Concurrent refresh did not retain the single rotated refresh token.'
        $beforeStale = [System.IO.File]::ReadAllBytes((Get-InternCredentialFilePath -Reference $reference -StoreDirectory $store))
        $stale = [pscustomobject][ordered]@{
            kind = 'feishu_user_oauth'; credentialInstanceId = [string]$initial.credentialInstanceId; generation = 2
            clientId = [string]$initial.clientId; clientSecret = [string]$initial.clientSecret
            userOpenId = [string]$initial.userOpenId; tenantKey = [string]$initial.tenantKey; scopes = [string[]]@($initial.scopes)
            accessToken = 'stale-overwrite'; refreshToken = 'stale-refresh'
            accessTokenExpiresAt = '2026-07-14T11:00:00.0000000+00:00'; refreshTokenExpiresAt = '2027-07-14T00:00:00.0000000+00:00'
        }
        Assert-TestFalse (Update-InternCredentialUserOAuth -Reference $reference -Credential $stale -StoreDirectory $store) 'A stale CAS update overwrote the newer refresh generation.'
        Assert-TestBytesEqual $beforeStale ([System.IO.File]::ReadAllBytes((Get-InternCredentialFilePath -Reference $reference -StoreDirectory $store))) 'A rejected stale CAS changed credential bytes.'
    }

    Invoke-TestCase "Force 与 refresh 使用同一引用锁且陈旧刷新不能覆盖强制实例" {
        $store = Join-Path $testRoot 'force-refresh-store'
        $reference = 'fixture-force-refresh'
        $initial = [pscustomobject][ordered]@{
            kind='feishu_user_oauth'; credentialInstanceId=('6' * 32); generation=1; clientId='cli_fixture_force'; clientSecret='old-secret'
            userOpenId='ou_fixture_force_user'; tenantKey='tenant_fixture'; scopes=@('im:message:readonly','offline_access')
            accessToken='old-access'; refreshToken='old-refresh'; accessTokenExpiresAt='2026-07-14T00:00:00.0000000+00:00'; refreshTokenExpiresAt='2027-07-14T00:00:00.0000000+00:00'
        }
        Assert-TestTrue (Write-InternCredentialPayloadObject -Reference $reference -Kind feishu_user_oauth -Payload $initial -StoreDirectory $store) 'Force-refresh fixture write failed.'
        $marker = Join-Path $store 'refresh-holds-lock.marker'
        $refreshWorker = {
            param($CommonPath,$StorePath,$ReferenceValue,$MarkerPath)
            . $CommonPath
            $action = {
                param($Current)
                [IO.File]::WriteAllText($MarkerPath,'held',(New-Object Text.UTF8Encoding($false,$true)))
                Start-Sleep -Milliseconds 700
                $updated = [pscustomobject][ordered]@{
                    kind='feishu_user_oauth'; credentialInstanceId=[string]$Current.credentialInstanceId; generation=([int]$Current.generation+1); clientId=[string]$Current.clientId; clientSecret=[string]$Current.clientSecret
                    userOpenId=[string]$Current.userOpenId; tenantKey=[string]$Current.tenantKey; scopes=[string[]]@($Current.scopes); accessToken='refreshed-access'; refreshToken='refreshed-refresh'
                    accessTokenExpiresAt='2026-07-14T12:00:00.0000000+00:00'; refreshTokenExpiresAt='2027-07-14T00:00:00.0000000+00:00'
                }
                return [pscustomobject]@{commit=$true;credential=$updated;result='refreshed'}
            }.GetNewClosure()
            return Invoke-InternCredentialUserOAuthTransaction -Reference $ReferenceValue -StoreDirectory $StorePath -Action $action
        }
        $forceWorker = {
            param($CommonPath,$StorePath,$ReferenceValue)
            . $CommonPath
            $values = @('cli_fixture_force','new-secret','new-access','new-refresh','ou_fixture_force_user','tenant_fixture','offline_access im:message:readonly') | ForEach-Object { ConvertTo-SecureString $_ -AsPlainText -Force }
            try {
                return Write-InternCredentialFromSecureStrings -Reference $ReferenceValue -Kind feishu_user_oauth -PrimarySecret $values[0] -SecondarySecret $values[1] -TertiarySecret $values[2] -QuaternarySecret $values[3] -SubjectSecret $values[4] -TenantSecret $values[5] -ScopesSecret $values[6] -AccessTokenExpiresAt '2026-07-14T13:00:00.0000000+00:00' -RefreshTokenExpiresAt '2027-07-14T00:00:00.0000000+00:00' -StoreDirectory $StorePath -Force
            } finally { foreach($value in $values){$value.Dispose()} }
        }
        $refreshJob = Start-Job -ScriptBlock $refreshWorker -ArgumentList $commonPath,$store,$reference,$marker
        $forceJob = $null
        try {
            $watch=[Diagnostics.Stopwatch]::StartNew(); while(-not (Test-Path -LiteralPath $marker) -and $watch.ElapsedMilliseconds -lt 5000){Start-Sleep -Milliseconds 25};$watch.Stop()
            Assert-TestTrue (Test-Path -LiteralPath $marker) 'Refresh worker did not acquire the shared reference lock.'
            $forceJob = Start-Job -ScriptBlock $forceWorker -ArgumentList $commonPath,$store,$reference
            [void](Wait-Job -Job @($refreshJob,$forceJob) -Timeout 20)
            Assert-TestEqual 'refreshed' ([string](@(Receive-Job $refreshJob)[0])) 'Refresh transaction did not complete.'
            Assert-TestTrue ([bool](@(Receive-Job $forceJob)[0])) 'Force replacement did not complete after waiting for refresh.'
        } finally { @($refreshJob,$forceJob)|Where-Object{$null-ne$_}|Remove-Job -Force -ErrorAction SilentlyContinue }
        $current = Get-InternCredential -Reference $reference -StoreDirectory $store
        Assert-TestEqual 0 ([int]$current.generation) 'Force replacement did not establish a new generation-zero instance.'
        Assert-TestFalse ([string]$current.credentialInstanceId -ceq [string]$initial.credentialInstanceId) 'Force replacement reused the refreshed credential instance.'
        Assert-TestEqual 'new-access' ([string]$current.accessToken) 'A stale refresh overwrote the forced credential.'
    }

    Invoke-TestCase "并发首个刷新失败后等待者可恢复并唯一提交" {
        $store = Join-Path $testRoot 'refresh-recovery-store'
        $reference = 'fixture-refresh-recovery'
        $initial = [pscustomobject][ordered]@{
            kind = 'feishu_user_oauth'; credentialInstanceId = ('4' * 32); generation = 1
            clientId = 'cli_fixture_recovery'; clientSecret = 'RECOVERY-CLIENT-SECRET-ZXQJ-7319'
            userOpenId = 'ou_fixture_recovery_user'; tenantKey = 'tenant_fixture'; scopes = @('im:message:readonly', 'offline_access')
            accessToken = 'expired-recovery-access'; refreshToken = 'recovery-refresh'
            accessTokenExpiresAt = '2026-07-14T00:00:00.0000000+00:00'; refreshTokenExpiresAt = '2027-07-14T00:00:00.0000000+00:00'
        }
        Assert-TestTrue (Write-InternCredentialPayloadObject -Reference $reference -Kind feishu_user_oauth -Payload $initial -StoreDirectory $store) 'Refresh recovery fixture write failed.'
        $marker = Join-Path $store 'first-refresh-entered.marker'
        $failingWorker = {
            param($CommonPath, $StorePath, $ReferenceValue, $MarkerPath)
            . $CommonPath
            try {
                $action = {
                    param($Current)
                    [System.IO.File]::WriteAllText($MarkerPath, 'entered', (New-Object System.Text.UTF8Encoding($false, $true)))
                    Start-Sleep -Milliseconds 600
                    throw 'synthetic second-request failure'
                }.GetNewClosure()
                [void](Invoke-InternCredentialUserOAuthTransaction -Reference $ReferenceValue -StoreDirectory $StorePath -Action $action)
                return 'unexpected-success'
            } catch { return 'failed-closed' }
        }
        $recoveryWorker = {
            param($CommonPath, $StorePath, $ReferenceValue)
            . $CommonPath
            $action = {
                param($Current)
                $updated = [pscustomobject][ordered]@{
                    kind = 'feishu_user_oauth'; credentialInstanceId = [string]$Current.credentialInstanceId; generation = ([int]$Current.generation + 1)
                    clientId = [string]$Current.clientId; clientSecret = [string]$Current.clientSecret
                    userOpenId = [string]$Current.userOpenId; tenantKey = [string]$Current.tenantKey; scopes = [string[]]@($Current.scopes)
                    accessToken = 'recovered-access'; refreshToken = 'recovered-refresh'
                    accessTokenExpiresAt = '2026-07-14T12:00:00.0000000+00:00'; refreshTokenExpiresAt = '2027-07-14T00:00:00.0000000+00:00'
                }
                return [pscustomobject]@{ commit = $true; credential = $updated; result = 'recovered' }
            }
            return Invoke-InternCredentialUserOAuthTransaction -Reference $ReferenceValue -StoreDirectory $StorePath -Action $action
        }
        $firstJob = Start-Job -ScriptBlock $failingWorker -ArgumentList $commonPath, $store, $reference, $marker
        $secondJob = $null
        try {
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-Path -LiteralPath $marker -PathType Leaf) -and $watch.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 25 }
            $watch.Stop()
            Assert-TestTrue (Test-Path -LiteralPath $marker -PathType Leaf) 'The failing refresher did not acquire the credential lock.'
            $secondJob = Start-Job -ScriptBlock $recoveryWorker -ArgumentList $commonPath, $store, $reference
            [void](Wait-Job -Job @($firstJob, $secondJob) -Timeout 20)
            Assert-TestEqual 'failed-closed' ([string](@(Receive-Job $firstJob)[0])) 'The failed refresh did not fail closed.'
            Assert-TestEqual 'recovered' ([string](@(Receive-Job $secondJob)[0])) 'The waiting refresher did not recover after lock release.'
        } finally {
            @($firstJob, $secondJob) | Where-Object { $null -ne $_ } | Remove-Job -Force -ErrorAction SilentlyContinue
        }
        $current = Get-InternCredential -Reference $reference -StoreDirectory $store
        Assert-TestEqual 2 ([int]$current.generation) 'Refresh recovery committed more than once.'
        Assert-TestEqual 'recovered-access' ([string]$current.accessToken) 'Refresh recovery did not persist the recovered token.'
        Assert-TestEqual 'recovered-refresh' ([string]$current.refreshToken) 'Refresh recovery did not persist the recovered refresh token.'
    }

    Invoke-TestCase "引用与路径字符串拒绝上标 DOS、UNC、变量和 Git 段" {
        foreach ($reference in @('CON', 'com¹', 'LPT³.log', '..', 'fixture..name')) {
            Assert-TestFalse (Test-InternCredentialReference $reference) "An unsafe credential reference was accepted."
        }
        foreach ($path in @(
            'C:\COM¹\credentials',
            'C:\fixture\lpt².log\credentials',
            '\\fixture.invalid\share\credentials',
            '//fixture.invalid/share/credentials',
            'C:\%UNEXPANDED%\credentials',
            'C:\fixture\.git\credentials'
        )) {
            Assert-TestFalse (Test-InternCredentialStorePathString $path) "An unsafe credential store path was accepted."
        }

        $worktreeRoot = Join-Path $testRoot 'git-file-marker-root'
        $worktreeStore = Join-Path $worktreeRoot 'private-credentials'
        New-Item -ItemType Directory -Path $worktreeStore -Force | Out-Null
        Write-TestUtf8File (Join-Path $worktreeRoot '.git') 'gitdir: fixture-only'
        Assert-TestFalse (Test-InternCredentialStoreDirectorySafety $worktreeStore) "A Git worktree file marker ancestor was accepted."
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
        $resolved = [System.IO.Path]::GetFullPath($testRoot)
        $parent = [System.IO.Path]::GetFullPath((Split-Path -Parent $resolved)).TrimEnd('\', '/')
        $expectedParent = $tempBase.TrimEnd('\', '/')
        $leaf = Split-Path -Leaf $resolved
        if (-not [string]::Equals($parent, $expectedParent, [System.StringComparison]::OrdinalIgnoreCase) -or
            -not $leaf.StartsWith($testRootPrefix, [System.StringComparison]::Ordinal) -or
            -not $leaf.EndsWith($testRunId, [System.StringComparison]::Ordinal)) {
            throw "Refusing to remove an unexpected credential fixture directory."
        }
        if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
        if (Test-Path -LiteralPath $resolved) { throw "Credential fixture cleanup did not complete." }
    } catch {
        $script:TestsFailed++
        Write-Host "[FAIL] Temporary fixture cleanup"
        Write-Host "       $($_.Exception.Message)"
    }
}

Write-Host ""
Write-Host "Passed: $($script:TestsPassed)"
Write-Host "Failed: $($script:TestsFailed)"
if ($fatalFailure -or $script:TestsFailed -gt 0) { exit 1 }
Write-Host "All credential offline tests passed."
