param([string]$RepositoryRoot,[string]$ConfigPath)
$scripts=Join-Path $RepositoryRoot 'scripts'
foreach($name in @('FeishuCommunication.Common.ps1','InternCredential.Common.ps1','DeepSeekCommunicationExtraction.Common.ps1','FeishuReadOnly.Common.ps1')){. (Join-Path $scripts $name)}
$read=Read-FeishuLocalConfig $ConfigPath
$settings=$(if($read.valid){Get-FeishuReadOnlySettings $read.value $RepositoryRoot}else{$null})
$feishu=$(try{Get-InternCredential $settings.credentialReference}catch{$null})
$modelCredential=$(try{Get-InternCredential $settings.modelCredentialReference}catch{$null})
$history=$(try{Get-InternCredential $settings.messageHistoryAssertionReference}catch{$null})
$modelPolicy=$(try{Get-InternCredential $settings.modelDataPolicyAssertionReference}catch{$null})
$hmac=$(try{Get-InternCredential $settings.hmacCredentialReference}catch{$null})
$hash=$(if($read.valid){Get-FeishuReadOnlyCanonicalHash $read.value}else{''})
$now=[DateTimeOffset]::UtcNow
$fixedClock={return $now}.GetNewClosure()
$window=Get-FeishuReadOnlyCollectionWindow '2026-07-10' $fixedClock
$assertionHash=$(if($null-ne$history-and$null-ne$modelPolicy){Get-FeishuReadOnlyCanonicalHash @($history,$modelPolicy)}else{''})
$subjectHash=$(if($null-ne$feishu-and$null-ne$modelCredential-and$null-ne$hmac){Get-FeishuReadOnlyCanonicalHash @([string]$feishu.credentialInstanceId,[string]$feishu.userOpenId,[int]$feishu.generation,[string]$feishu.tenantKey,@($feishu.scopes),[string]$modelCredential.credentialInstanceId,[string]$hmac.credentialInstanceId,[string]$settings.modelProvider,[string]$settings.model,[string]$settings.dataPolicyMode)}else{''})
$proof=$(if($window.valid){New-FeishuReadOnlyPreflightProof $hash $window $settings $assertionHash $subjectHash $now}else{$null})
$latestHistory=$(try{Get-InternCredential $settings.messageHistoryAssertionReference}catch{$null})
$latestModelPolicy=$(try{Get-InternCredential $settings.modelDataPolicyAssertionReference}catch{$null})
$latestFeishu=$(try{Get-InternCredential $settings.credentialReference}catch{$null})
$latestModelCredential=$(try{Get-InternCredential $settings.modelCredentialReference}catch{$null})
$latestHmac=$(try{Get-InternCredential $settings.hmacCredentialReference}catch{$null})
[pscustomobject]@{
    configValid=[bool]$read.valid;settingsStatus=[string]$settings.status
    feishuAvailable=($null-ne$feishu);modelAvailable=($null-ne$modelCredential);historyAvailable=($null-ne$history);modelPolicyAvailable=($null-ne$modelPolicy)
    historyValid=$(if($null-ne$history){Test-FeishuReadOnlyLocalPolicyAssertion $history 'message_history' $hash $settings $feishu $modelCredential $now}else{$false})
    modelPolicyValid=$(if($null-ne$modelPolicy){Test-FeishuReadOnlyLocalPolicyAssertion $modelPolicy 'model_data_policy' $hash $settings $feishu $modelCredential $now}else{$false})
    scopeValid=$(if($null-ne$latestFeishu){Test-FeishuReadOnlyUserScopeContract @($latestFeishu.scopes) $settings.groupCoverageMode}else{$false})
    instanceBindingsStable=($null-ne$latestFeishu-and$null-ne$latestModelCredential-and$null-ne$latestHmac-and[string]$latestFeishu.credentialInstanceId-ceq[string]$feishu.credentialInstanceId-and[int]$latestFeishu.generation-eq[int]$feishu.generation-and[string]$latestModelCredential.credentialInstanceId-ceq[string]$modelCredential.credentialInstanceId-and[string]$latestHmac.credentialInstanceId-ceq[string]$hmac.credentialInstanceId)
    assertionHashStable=($null-ne$latestHistory-and$null-ne$latestModelPolicy-and(Get-FeishuReadOnlyCanonicalHash @($latestHistory,$latestModelPolicy))-ceq$assertionHash)
    proofValid=$(if($null-ne$proof){Test-FeishuReadOnlyPreflightProof $proof $hash $window $settings $assertionHash $subjectHash ([DateTimeOffset]::UtcNow)}else{$false})
}|ConvertTo-Json -Compress
