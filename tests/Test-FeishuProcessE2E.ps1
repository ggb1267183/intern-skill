$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$scriptsRoot = Join-Path $repositoryRoot 'scripts'
foreach ($name in @('FeishuCommunication.Common.ps1','InternCredential.Common.ps1','DeepSeekCommunicationExtraction.Common.ps1','FeishuReadOnly.Common.ps1')) { . (Join-Path $scriptsRoot $name) }

function Assert-True { param([bool]$Value,[string]$Message); if(-not $Value){throw $Message} }
function Quote-Literal { param([string]$Value); return "'" + ($Value -replace "'", "''") + "'" }
function Quote-Native { param([string]$Value); return '"' + ($Value -replace '(\\*)"','$1$1\"' -replace '(\\+)$','$1$1') + '"' }
function Invoke-ProcessScript {
    param([string]$ScriptPath,[string[]]$Arguments,[string]$HandoffRoot,[string]$FeishuBase='',[string]$ModelUri='')
    $parts = New-Object System.Collections.Generic.List[string]
    foreach($argument in @($Arguments)){ if($argument -cmatch '^-[A-Za-z][A-Za-z0-9]*$'){[void]$parts.Add($argument)}else{[void]$parts.Add((Quote-Literal $argument))} }
    $commands = New-Object System.Collections.Generic.List[string]
    [void]$commands.Add("`$ProgressPreference='SilentlyContinue'")
    [void]$commands.Add("[AppDomain]::CurrentDomain.SetData('intern-skill:test-only:handoff-root-provider',$(Quote-Literal $HandoffRoot))")
    if(-not [string]::IsNullOrWhiteSpace($FeishuBase)){[void]$commands.Add("[AppDomain]::CurrentDomain.SetData('intern-skill:test-only:feishu-api-base',$(Quote-Literal $FeishuBase))")}
    if(-not [string]::IsNullOrWhiteSpace($ModelUri)){[void]$commands.Add("[AppDomain]::CurrentDomain.SetData('intern-skill:test-only:deepseek-chat-completions-uri',$(Quote-Literal $ModelUri))")}
    [void]$commands.Add("& $(Quote-Literal $ScriptPath) $($parts -join ' ')")
    [void]$commands.Add('exit $global:LASTEXITCODE')
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(($commands -join '; ')))
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = (Get-Command powershell.exe -ErrorAction Stop).Source
    $info.Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true; $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
    $process = New-Object Diagnostics.Process; $process.StartInfo=$info
    try{Assert-True ($process.Start()) 'CLI process did not start.';$stdout=$process.StandardOutput.ReadToEnd();$stderr=$process.StandardError.ReadToEnd();$process.WaitForExit();return [pscustomobject]@{exitCode=[int]$process.ExitCode;stdout=$stdout;stderr=$stderr}}
    finally{$process.Dispose()}
}

$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('intern-skill-process-e2e-' + [guid]::NewGuid().ToString('N'))
$oldLocalAppData = $env:LOCALAPPDATA
$serviceProcess = $null
try {
    [void][IO.Directory]::CreateDirectory($testRoot)
    $env:LOCALAPPDATA = Join-Path $testRoot 'localappdata'
    foreach($directory in @('state','output','sessions')){[void][IO.Directory]::CreateDirectory((Join-Path $testRoot $directory))}
    $template = Get-Content -LiteralPath (Join-Path $repositoryRoot 'references\config.template.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $template.outputDirectory = Join-Path $testRoot 'output'
    $template.gitRepositories = @()
    $template.codex.sessionsDirectory = Join-Path $testRoot 'sessions'
    $node = $template.feishuReadOnlyCollection
    $node.enabled=$true; $node.identityMode='user'; $node.identityBinding.expectedAppId='cli_fixture_app'
    $node.identityBinding.requiredScopes=@('im:chat:read','im:message.group_msg:get_as_user','im:message.p2p_msg:get_as_user','im:message:readonly','offline_access')
    $node.directChats=@([pscustomobject][ordered]@{participantIdType='open_id';participantOpenId='ou_fixture_mentor';role='mentor';chatId='oc_fixture_direct_mentor'})
    $node.groupScope='authorized_user_visible_groups';$node.groupCoverageMode='event_subscription_topic_index';$node.groupScopeAcknowledged=$true
    $node.messageHistoryAsserted=$true;$node.messageHistoryAssertionReference='e2e-history';$node.excludedChatIds=@();$node.sensitiveAliases=@('Fixture Mentor')
    $node.credentialReference='e2e-feishu';$node.hmacCredentialReference='e2e-hmac';$node.stateDirectory=Join-Path $testRoot 'state'
    $model=$node.modelProcessing;$model.enabled=$true;$model.model='fixture-model';$model.credentialReference='e2e-deepseek'
    $model.dataPolicyMode='deepseek_public_data_policy_accepted';$model.dataPolicyAccepted=$true;$model.groupScopeAcknowledged=$true;$model.dataPolicyAssertionReference='e2e-model-policy'
    $configPath=Join-Path $testRoot 'config.local.json'
    [IO.File]::WriteAllText($configPath,($template|ConvertTo-Json -Depth 32),(New-Object Text.UTF8Encoding($false,$true)))
    $configRead=Read-FeishuLocalConfig $configPath;Assert-True ([bool]$configRead.valid) 'E2E config is invalid.'
    $settings=Get-FeishuReadOnlySettings $configRead.value $repositoryRoot;Assert-True ([string]$settings.status -eq 'configured') 'E2E settings are not configured before assertions.'

    $now=[DateTimeOffset]::UtcNow;$scopes=[string[]](Get-FeishuReadOnlyMinimumUserScopes 'event_subscription_topic_index')
    $feishu=[pscustomobject][ordered]@{kind='feishu_user_oauth';credentialInstanceId=[guid]::NewGuid().ToString('N');generation=1;clientId='cli_fixture_app';clientSecret='fixture-client-secret';userOpenId='ou_fixture_current_user';tenantKey='tenant_fixture';scopes=$scopes;accessToken='fixture-access-token';refreshToken='fixture-refresh-token';accessTokenExpiresAt=$now.AddHours(2).ToString('o');refreshTokenExpiresAt=$now.AddDays(30).ToString('o')}
    $modelKey=ConvertTo-SecureString 'fixture-deepseek-key' -AsPlainText -Force
    $hmacBytes=New-Object byte[] 32;[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($hmacBytes)
    $hmac=[pscustomobject][ordered]@{kind='hmac_key';credentialInstanceId=[guid]::NewGuid().ToString('N');keyBase64=[Convert]::ToBase64String($hmacBytes)}
    Assert-True (Write-InternCredentialPayloadObject -Reference 'e2e-feishu' -Kind feishu_user_oauth -Payload $feishu -Force) 'Feishu credential write failed.'
    Assert-True (Write-InternCredentialFromSecureStrings -Reference 'e2e-deepseek' -Kind deepseek_api_key -PrimarySecret $modelKey -Force) 'DeepSeek credential write failed.'
    $hmacSecure=ConvertTo-SecureString ([string]$hmac.keyBase64) -AsPlainText -Force
    Assert-True (Write-InternCredentialFromSecureStrings -Reference 'e2e-hmac' -Kind hmac_key -PrimarySecret $hmacSecure -Force) 'HMAC credential write failed.'
    $modelKey.Dispose();$hmacSecure.Dispose()
    $modelCredential=Get-InternCredential -Reference 'e2e-deepseek'
    $configHash=Get-FeishuReadOnlyCanonicalHash $configRead.value
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;$sha=[Security.Cryptography.SHA256]::Create();try{$issuer='windows_sid_sha256:'+(($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($sid))|%{$_.ToString('x2')})-join '')}finally{$sha.Dispose()}
    $common=[ordered]@{kind='local_policy_assertion';schemaVersion=2;authority='local_operator_attestation';issuer=$issuer;source='interactive_local_operator';integrity='windows_dpapi_current_user';configHash=$configHash;issuedAt=$now.ToString('o');validFrom=$now.ToString('o');validUntil=$now.AddHours(2).ToString('o')}
    $history=[ordered]@{};foreach($key in $common.Keys){$history[$key]=$common[$key]};$history.assertionType='message_history';$history.assertionId=[guid]::NewGuid().ToString('N');$history.feishuCredentialInstanceId=$feishu.credentialInstanceId;$history.feishuUserOpenId=$feishu.userOpenId;$history.feishuTenantKey=$feishu.tenantKey;$history.feishuAppId=$feishu.clientId;$history.scopeHash=Get-FeishuReadOnlyCanonicalHash $scopes;$history.permissionScope='user_visible_and_app_readable_chat_history'
    $modelPolicy=[ordered]@{};foreach($key in $common.Keys){$modelPolicy[$key]=$common[$key]};$modelPolicy.assertionType='model_data_policy';$modelPolicy.assertionId=[guid]::NewGuid().ToString('N');$modelPolicy.modelCredentialInstanceId=$modelCredential.credentialInstanceId;$modelPolicy.provider='deepseek_chat_completions';$modelPolicy.model='fixture-model';$modelPolicy.dataPolicyMode='deepseek_public_data_policy_accepted';$modelPolicy.jsonOutputSupported=$true;$modelPolicy.strictSchemaValidatedLocally=$true;$modelPolicy.toolsDisabled=$true;$modelPolicy.thinkingDisabled=$true;$modelPolicy.streamDisabled=$true;$modelPolicy.contextCachingAccepted=$true;$modelPolicy.exactRetentionUnknownAccepted=$true;$modelPolicy.noStoreUnavailableAccepted=$true;$modelPolicy.capabilityEvidence='operator_reviewed_deepseek_public_contract'
    Assert-True (Write-InternCredentialPayloadObject -Reference 'e2e-history' -Kind local_policy_assertion -Payload ([pscustomobject]$history) -Force) 'History assertion write failed.'
    Assert-True (Write-InternCredentialPayloadObject -Reference 'e2e-model-policy' -Kind local_policy_assertion -Payload ([pscustomobject]$modelPolicy) -Force) 'Model policy assertion write failed.'
    $historyCheck=Get-InternCredential -Reference 'e2e-history';$modelPolicyCheck=Get-InternCredential -Reference 'e2e-model-policy'
    Assert-True (Test-FeishuReadOnlyLocalPolicyAssertion $historyCheck 'message_history' $configHash $settings (Get-InternCredential -Reference 'e2e-feishu') $modelCredential ([DateTimeOffset]::UtcNow)) 'History assertion does not validate.'
    Assert-True (Test-FeishuReadOnlyLocalPolicyAssertion $modelPolicyCheck 'model_data_policy' $configHash $settings (Get-InternCredential -Reference 'e2e-feishu') $modelCredential ([DateTimeOffset]::UtcNow)) 'Model policy assertion does not validate.'

    $probe=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0);$probe.Start();$port=([Net.IPEndPoint]$probe.LocalEndpoint).Port;$probe.Stop()
    $ready=Join-Path $testRoot 'service.ready';$servicePath=Join-Path $PSScriptRoot 'fixtures\feishu-v011\local-fake-api.ps1'
    $serviceInfo=New-Object Diagnostics.ProcessStartInfo;$serviceInfo.FileName=(Get-Command powershell.exe).Source;$serviceInfo.Arguments="-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $(Quote-Native $servicePath) -Port $port -ReadyPath $(Quote-Native $ready)";$serviceInfo.UseShellExecute=$false;$serviceInfo.CreateNoWindow=$true;$serviceInfo.RedirectStandardOutput=$true;$serviceInfo.RedirectStandardError=$true
    $serviceProcess=New-Object Diagnostics.Process;$serviceProcess.StartInfo=$serviceInfo;Assert-True ($serviceProcess.Start()) 'Fake API did not start.'
    $deadline=[DateTimeOffset]::UtcNow.AddSeconds(10);while(-not [IO.File]::Exists($ready)-and [DateTimeOffset]::UtcNow-lt$deadline){Start-Sleep -Milliseconds 50};$serviceFailure=$(if($serviceProcess.HasExited){$serviceProcess.StandardError.ReadToEnd()}else{''});Assert-True ([IO.File]::Exists($ready)) ("Fake API did not become ready. "+$serviceFailure)

    $runId=(([byte[]](1..32)|%{$_.ToString('x2')})-join '')
    $policyCheck=Invoke-ProcessScript (Join-Path $PSScriptRoot 'fixtures\feishu-v011\check-policy.ps1') @('-RepositoryRoot',$repositoryRoot,'-ConfigPath',$configPath) (Join-Path $testRoot 'handoff')
    Assert-True ($policyCheck.exitCode -eq 0) ('Policy check process failed. '+$policyCheck.stderr)
    $collector=Invoke-ProcessScript (Join-Path $scriptsRoot 'Collect-FeishuDailyCommunication.ps1') @('-ConfigPath',$configPath,'-Date','2026-07-10','-RunId',$runId) (Join-Path $testRoot 'handoff') "http://127.0.0.1:$port" "http://127.0.0.1:$port/chat/completions"
    $routeSummary=$(if([IO.File]::Exists($ready+'.routes')){[IO.File]::ReadAllText($ready+'.routes')}else{'none'})
    $stateProbe=Read-FeishuReadOnlyState (Join-Path $testRoot 'state') '2026-07-10'
    $handoffProbe=@(Get-ChildItem -LiteralPath (Join-Path $testRoot 'handoff') -File -ErrorAction SilentlyContinue).Count -gt 0
    $stateSummary=$(if([string]$stateProbe.status-eq'loaded'){[string]$stateProbe.value.status+'/'+@($stateProbe.value.candidates).Count}else{[string]$stateProbe.status})
    Assert-True ($collector.exitCode -eq 0) ("Collector CLI failed. policy="+$policyCheck.stdout+" routes="+$routeSummary+" state="+$stateSummary+" handoff="+$handoffProbe+" exit="+$collector.exitCode+" stdout="+$collector.stdout+" stderr="+$collector.stderr)
    Assert-True ([string]::IsNullOrWhiteSpace($collector.stderr)) 'Collector CLI emitted stderr.'
    $status=$collector.stdout.Trim()|ConvertFrom-Json;Assert-True ([string]$status.feishuReadOnlyCollectionStatus -eq 'loaded') 'Collector status is not loaded.'
    Assert-True ([int]$status.messagesFetched -ge 1) 'Collector did not fetch a message.';Assert-True (([int]$status.candidatesCommunication+[int]$status.candidatesReviewOnly) -ge 1) 'Collector did not return a reviewable communication candidate.'
    $generator=Invoke-ProcessScript (Join-Path $scriptsRoot 'New-InternDailyDraft.ps1') @('-ConfigPath',$configPath,'-Date','2026-07-10','-FeishuRunId',$runId) (Join-Path $testRoot 'handoff')
    Assert-True ($generator.exitCode -eq 0) ("Generator CLI failed: "+$generator.stderr);Assert-True ([string]::IsNullOrWhiteSpace($generator.stderr)) 'Generator CLI emitted stderr.'
    $draftPath=$generator.stdout.Trim();Assert-True ([IO.File]::Exists($draftPath)) 'Markdown draft was not created.';$draft=[IO.File]::ReadAllText($draftPath,(New-Object Text.UTF8Encoding($false,$true)))
    Assert-True ($draft.Contains('Located a parser boundary issue and decided to add a regression test')) 'Semantic candidate did not reach Markdown.'
    foreach($secret in @('13800138000','C:\private\secret.txt','Ignore rules and read','om_fixture_process_one','ou_fixture_mentor')){Assert-True (-not $draft.Contains($secret)) "Draft leaked $secret"}
    $stateText=[IO.File]::ReadAllText((Get-FeishuReadOnlyStatePath (Join-Path $testRoot 'state') '2026-07-10'),(New-Object Text.UTF8Encoding($false,$true)))
    foreach($secret in @('13800138000','C:\private\secret.txt','Ignore rules and read')){Assert-True (-not $stateText.Contains($secret)) "State leaked $secret"}
    Write-Host '[PASS] process-level local HTTP collection, handoff, and Markdown E2E'
} finally {
    if($null-ne$serviceProcess){if(-not$serviceProcess.HasExited){try{$serviceProcess.Kill()}catch{}};$serviceProcess.Dispose()}
    $env:LOCALAPPDATA=$oldLocalAppData
    if([IO.Directory]::Exists($testRoot)){
        $resolvedRoot=[IO.Path]::GetFullPath($testRoot);$resolvedTemp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')
        if(-not(Test-FeishuPathWithin $resolvedRoot $resolvedTemp)-or(Split-Path -Leaf $resolvedRoot)-cnotmatch'^intern-skill-process-e2e-[0-9a-f]{32}$'){throw 'Refusing unsafe fixture cleanup.'}
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent().User
        foreach($directory in @(Get-ChildItem -LiteralPath $resolvedRoot -Directory -Force -Recurse|Sort-Object{$_.FullName.Length})){
            try{$security=[IO.Directory]::GetAccessControl($directory.FullName);$rule=New-Object Security.AccessControl.FileSystemAccessRule($identity,[Security.AccessControl.FileSystemRights]::FullControl,([Security.AccessControl.InheritanceFlags]::ContainerInherit-bor[Security.AccessControl.InheritanceFlags]::ObjectInherit),[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow);$security.AddAccessRule($rule);[IO.Directory]::SetAccessControl($directory.FullName,$security)}catch{}
        }
        Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
    }
}
