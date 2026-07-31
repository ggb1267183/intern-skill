param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath,

    [string]$Date = "",

    [switch]$Preflight,

    [switch]$NoPersist,

    [string]$RunId = ""
)

$ErrorActionPreference = "Stop"

$collectorDirectInvocation =
    -not [string]::Equals($MyInvocation.InvocationName, ".", [System.StringComparison]::Ordinal) -and
    (-not [string]::Equals($MyInvocation.InvocationName, "&", [System.StringComparison]::Ordinal) -or
     [string]::IsNullOrWhiteSpace([string]$MyInvocation.ScriptName))

try {
    foreach ($dependencyName in @(
        "FeishuCommunication.Common.ps1",
        "InternCredential.Common.ps1",
        "DeepSeekCommunicationExtraction.Common.ps1",
        "FeishuReadOnly.Common.ps1"
    )) {
        $dependencyPath = Join-Path $PSScriptRoot $dependencyName
        if (-not (Test-Path -LiteralPath $dependencyPath -PathType Leaf)) {
            throw "Required collection component is unavailable."
        }
        . $dependencyPath
    }

    function Get-FeishuReadOnlyCredentialValue {
        param(
            [scriptblock]$CredentialProvider,
            [string]$Reference,
            [string]$ExpectedKind
        )

        try {
            $values = @(& $CredentialProvider $Reference)
        } catch {
            return [pscustomobject]@{ valid = $false; value = $null }
        }
        if ($values.Count -ne 1 -or $null -eq $values[0] -or
            -not ($values[0] -is [pscustomobject]) -or
            -not ($values[0].kind -is [string]) -or
            [string]$values[0].kind -cne $ExpectedKind) {
            return [pscustomobject]@{ valid = $false; value = $null }
        }
        return [pscustomobject]@{ valid = $true; value = $values[0] }
    }

    function New-FeishuReadOnlyEmptyResult {
        param([string]$Status)

        $result = New-FeishuReadOnlyStatus
        if (@(Get-FeishuReadOnlyStatusNames) -ccontains $Status) {
            $result.feishuReadOnlyCollectionStatus = $Status
        } else {
            $result.feishuReadOnlyCollectionStatus = "fetch_error"
        }
        return $result
    }

    function Test-FeishuReadOnlyRuntimeExceeded {
        param(
            [DateTimeOffset]$StartedAt,
            [int]$MaximumSeconds,
            [scriptblock]$RuntimeProbe
        )

        try {
            $values = @(& $RuntimeProbe $StartedAt)
            if ($values.Count -ne 1) {
                return $true
            }
            return ([double]$values[0] -ge $MaximumSeconds)
        } catch {
            return $true
        }
    }

    function Get-FeishuReadOnlySenderIdentity {
        param([AllowNull()][object]$Message)

        if ($null -eq $Message -or $null -eq $Message.sender) {
            return [pscustomobject]@{ valid = $false; kind = ""; id = ""; aliasPrefix = "" }
        }
        return Get-FeishuReadOnlyMessageSenderIdentity $Message.sender
    }

    function Get-FeishuReadOnlyRawMessageSignature {
        param([AllowNull()][object]$Message)

        if ($null -eq $Message) {
            return ""
        }
        $updated = $(if ($Message.PSObject.Properties["update_time"]) { [string]$Message.update_time } else { "" })
        $type = $(if ($Message.PSObject.Properties["msg_type"]) { [string]$Message.msg_type } else { "" })
        $deleted = $(if ($Message.PSObject.Properties["deleted"]) { [bool]$Message.deleted } else { $false })
        $content = $(if ($null -ne $Message.body -and $Message.body.content -is [string]) { [string]$Message.body.content } else { "" })
        return "$updated`0$type`0$deleted`0$content"
    }

    function Select-FeishuReadOnlyUniqueMessageEntries {
        param([object[]]$Entries)

        $seen = @{}
        $order = New-Object System.Collections.Generic.List[string]
        $conflicts = @{}
        $deduplicated = 0
        foreach ($entry in @($Entries)) {
            if ($null -eq $entry -or $null -eq $entry.message -or
                -not ($entry.message.message_id -is [string])) {
                continue
            }
            $messageId = [string]$entry.message.message_id
            $signature = Get-FeishuReadOnlyRawMessageSignature $entry.message
            if (-not $seen.ContainsKey($messageId)) {
                $seen[$messageId] = [pscustomobject]@{ signature = $signature; entry = $entry }
                [void]$order.Add($messageId)
                continue
            }
            $deduplicated++
            if (-not [string]::Equals(
                [string]$seen[$messageId].signature,
                $signature,
                [System.StringComparison]::Ordinal
            )) {
                $conflicts[$messageId] = $true
            }
        }
        $result = New-Object System.Collections.Generic.List[object]
        foreach ($messageId in @($order.ToArray())) {
            if (-not $conflicts.ContainsKey($messageId)) {
                [void]$result.Add($seen[$messageId].entry)
            }
        }
        return [pscustomobject]@{
            entries = @($result.ToArray())
            deduplicated = $deduplicated
            conflicts = $conflicts.Count
        }
    }

    function ConvertTo-FeishuReadOnlyMessageUnits {
        param(
            [object]$Chat,
            [object[]]$Messages,
            [byte[]]$HmacKey,
            [int]$GroupNumber,
            [object]$Status,
            [string[]]$ExcludeKeywords = @(),
            [string[]]$SensitiveAliases = @()
        )

        $units = New-Object System.Collections.Generic.List[object]
        $states = New-Object System.Collections.Generic.List[object]
        $participantAliases = @{}
        $participantSequence = 0
        $groupAlias = "group_$GroupNumber"
        $contextRef = ""
        if ($Chat.PSObject.Properties["batchContext"] -and
            $Chat.batchContext -is [string]) {
            $contextRef = [string]$Chat.batchContext
        }

        foreach ($message in @($Messages)) {
            $messageId = [string]$message.message_id
            $created = [string]$message.create_time
            $updated = $created
            if ($message.PSObject.Properties["update_time"] -and $message.update_time -is [string] -and
                -not [string]::IsNullOrWhiteSpace([string]$message.update_time)) {
                $updated = [string]$message.update_time
            }
            $messageRef = New-FeishuReadOnlyHmacReference $HmacKey "message" $messageId
            $chatRef = New-FeishuReadOnlyHmacReference $HmacKey "chat" ([string]$Chat.chatId)
            $content = ConvertFrom-FeishuReadOnlyMessageContent $message
            if ($content.withdrawn) {
                $Status.messagesWithdrawn++
                [void]$states.Add([pscustomobject][ordered]@{
                    messageRef = $messageRef
                    chatRef = $chatRef
                    occurredAt = $created
                    observedVersion = (New-FeishuReadOnlyHmacReference $HmacKey "version" "$messageRef|$updated|withdrawn")
                    withdrawn = $true
                })
                continue
            }
            if (-not $content.supported) {
                $Status.unsupportedMessages++
                continue
            }
            $hideLocally = Test-FeishuReadOnlyLocalHiddenContent ([string]$content.text)
            if (-not $hideLocally) {
                foreach ($keyword in @($ExcludeKeywords)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$keyword) -and
                        ([string]$content.text).IndexOf([string]$keyword, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $hideLocally = $true
                        break
                    }
                }
            }
            if ($hideLocally) {
                $Status.candidatesHidden++
                $contentVersion = New-FeishuReadOnlyHmacReference $HmacKey "content" ([string]$content.text)
                [void]$states.Add([pscustomobject][ordered]@{
                    messageRef = $messageRef
                    chatRef = $chatRef
                    occurredAt = $created
                    observedVersion = (New-FeishuReadOnlyHmacReference $HmacKey "version" "$messageRef|$updated|$contentVersion")
                    withdrawn = $false
                })
                continue
            }

            $senderIdentity = Get-FeishuReadOnlySenderIdentity $message
            if (-not $senderIdentity.valid) {
                $Status.unsupportedMessages++
                continue
            }
            $senderId = [string]$senderIdentity.id
            $roleAlias = ""
            $candidateRole = "group"
            if ([string]$Chat.kind -ceq "direct") {
                $candidateRole = [string]$Chat.role
                if ([string]$senderIdentity.kind -ceq "app") {
                    $roleAlias = "application_1"
                } elseif (-not [string]::IsNullOrWhiteSpace([string]$Chat.participantId) -and
                    [string]::Equals($senderId, [string]$Chat.participantId, [System.StringComparison]::Ordinal)) {
                    $roleAlias = "$([string]$Chat.role)_1"
                } else {
                    $roleAlias = "participant_1"
                }
            } else {
                $senderKey = "$([string]$senderIdentity.kind)|$senderId"
                if (-not $participantAliases.ContainsKey($senderKey)) {
                    $participantSequence++
                    $participantAliases[$senderKey] = "$([string]$senderIdentity.aliasPrefix)_$participantSequence"
                }
                $roleAlias = [string]$participantAliases[$senderKey]
            }
            $safe = ConvertTo-FeishuReadOnlySafeText ([string]$content.text) $roleAlias $SensitiveAliases
            if (-not $safe.valid -or
                (Test-DeepSeekCommunicationSensitiveResidual ([string]$safe.value) -AllowRoleAliases)) {
                $Status.candidatesHidden++
                $hiddenContentVersion = New-FeishuReadOnlyHmacReference $HmacKey "content" ([string]$content.text)
                [void]$states.Add([pscustomobject][ordered]@{
                    messageRef = $messageRef
                    chatRef = $chatRef
                    occurredAt = $created
                    observedVersion = (New-FeishuReadOnlyHmacReference $HmacKey "version" "$messageRef|$updated|$hiddenContentVersion")
                    withdrawn = $false
                })
                continue
            }
            $contentVersion = New-FeishuReadOnlyHmacReference $HmacKey "content" ([string]$content.text)
            $versionRef = New-FeishuReadOnlyHmacReference $HmacKey "version" "$messageRef|$updated|$contentVersion"
            $modelRole = $roleAlias
            $modelContent = [string]$safe.value
            if ([string]$Chat.kind -ceq "group") {
                $modelRole = $groupAlias
                $modelContent = "$roleAlias $modelContent"
            }
            [void]$states.Add([pscustomobject][ordered]@{
                messageRef = $messageRef
                chatRef = $chatRef
                occurredAt = $created
                observedVersion = $versionRef
                withdrawn = $false
            })
            [void]$units.Add([pscustomobject]@{
                role = $modelRole
                content = $modelContent
                messageRef = $messageRef
                versionRef = $versionRef
                counterpartyRole = $candidateRole
                groupAlias = $groupAlias
                contextRef = $contextRef
            })
        }
        return [pscustomobject]@{ units = @($units.ToArray()); states = @($states.ToArray()) }
    }

    function Split-FeishuReadOnlyModelBatches {
        param(
            [object[]]$Units,
            [int]$MaxBatchBytes,
            [int]$MaxBatches
        )

        $batches = New-Object System.Collections.Generic.List[object]
        $current = New-Object System.Collections.Generic.List[object]

        foreach ($unit in @($Units)) {
            if ($current.Count -gt 0 -and
                -not [string]::Equals(
                    [string]$current[0].contextRef,
                    [string]$unit.contextRef,
                    [System.StringComparison]::Ordinal
                )) {
                if ($batches.Count -ge $MaxBatches) {
                    return [pscustomobject]@{ valid = $false; partial = $true; batches = @($batches.ToArray()) }
                }
                [void]$batches.Add(@($current.ToArray()))
                $current = New-Object System.Collections.Generic.List[object]
            }
            if ($current.Count -ge 50) {
                if ($batches.Count -ge $MaxBatches) {
                    return [pscustomobject]@{ valid = $false; partial = $true; batches = @($batches.ToArray()) }
                }
                [void]$batches.Add(@($current.ToArray()))
                $current = New-Object System.Collections.Generic.List[object]
            }
            $trial = @($current.ToArray()) + @($unit)
            $trialMessages = New-Object System.Collections.Generic.List[object]
            for ($index = 0; $index -lt $trial.Count; $index++) {
                [void]$trialMessages.Add([pscustomobject][ordered]@{
                    index = "m$($index + 1)"
                    role = [string]$trial[$index].role
                    content = [string]$trial[$index].content
                })
            }
            $trialJson = [pscustomobject]@{ messages = @($trialMessages.ToArray()) } | ConvertTo-Json -Depth 8 -Compress
            $trialBytes = [System.Text.Encoding]::UTF8.GetByteCount($trialJson)
            if ($trialBytes -le $MaxBatchBytes) {
                [void]$current.Add($unit)
                continue
            }
            if ($current.Count -eq 0) {
                return [pscustomobject]@{ valid = $false; partial = $true; batches = @($batches.ToArray()) }
            }
            if ($batches.Count -ge $MaxBatches) {
                return [pscustomobject]@{ valid = $false; partial = $true; batches = @($batches.ToArray()) }
            }
            [void]$batches.Add(@($current.ToArray()))
            $current = New-Object System.Collections.Generic.List[object]
            $singleJson = [pscustomobject]@{
                messages = @([pscustomobject][ordered]@{
                    index = "m1"
                    role = [string]$unit.role
                    content = [string]$unit.content
                })
            } | ConvertTo-Json -Depth 8 -Compress
            if ([System.Text.Encoding]::UTF8.GetByteCount($singleJson) -gt $MaxBatchBytes) {
                return [pscustomobject]@{ valid = $false; partial = $true; batches = @($batches.ToArray()) }
            }
            [void]$current.Add($unit)
        }
        if ($current.Count -gt 0) {
            if ($batches.Count -ge $MaxBatches) {
                return [pscustomobject]@{ valid = $false; partial = $true; batches = @($batches.ToArray()) }
            }
            [void]$batches.Add(@($current.ToArray()))
        }
        return [pscustomobject]@{ valid = $true; partial = $false; batches = @($batches.ToArray()) }
    }

    function Get-FeishuReadOnlyCandidateRouting {
        param(
            [object]$Candidate,
            [object[]]$BatchUnits,
            [AllowNull()][object]$Config
        )

        $summary = [string]$Candidate.safeSummary
        $sourceParts = New-Object System.Collections.Generic.List[string]
        foreach ($indexValue in @($Candidate.messageIndexes)) {
            if (-not ($indexValue -is [string]) -or [string]$indexValue -cnotmatch '^m([1-9][0-9]*)$') {
                return [pscustomobject]@{ hidden = $false; relevanceUnclear = $true }
            }
            $position = [int]$Matches[1] - 1
            if ($position -lt 0 -or $position -ge $BatchUnits.Count) {
                return [pscustomobject]@{ hidden = $false; relevanceUnclear = $true }
            }
            [void]$sourceParts.Add([string]$BatchUnits[$position].content)
        }
        $sourceText = @($sourceParts.ToArray()) -join " "
        if ((Test-FeishuReadOnlyLocalHiddenContent $sourceText) -or
            (Test-FeishuReadOnlyLocalHiddenContent $summary)) {
            return [pscustomobject]@{ hidden = $true; relevanceUnclear = $false }
        }
        $includeKeywords = @()
        $projectKeywords = @()
        $excludeKeywords = @()
        if ($null -ne $Config -and $null -ne $Config.filters) {
            $includeKeywords = @($Config.filters.includeKeywords | Where-Object { $_ -is [string] })
            $projectKeywords = @($Config.filters.projectKeywords | Where-Object { $_ -is [string] })
            $excludeKeywords = @($Config.filters.excludeKeywords | Where-Object { $_ -is [string] })
        }
        foreach ($keyword in $excludeKeywords) {
            if (-not [string]::IsNullOrWhiteSpace([string]$keyword) -and
                ($sourceText.IndexOf([string]$keyword, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                 $summary.IndexOf([string]$keyword, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                return [pscustomobject]@{ hidden = $true; relevanceUnclear = $false }
            }
        }
        foreach ($keyword in @($includeKeywords + $projectKeywords)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$keyword) -and
                $sourceText.IndexOf([string]$keyword, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                return [pscustomobject]@{ hidden = $false; relevanceUnclear = $false }
            }
        }
        return [pscustomobject]@{ hidden = $false; relevanceUnclear = $true }
    }

    function Invoke-FeishuReadOnlyModelWithRetry {
        param(
            [string]$Model,
            [object[]]$Messages,
            [string]$ApiKey,
            [int]$MaxOutputTokens,
            [int]$MaxRetries,
            [DateTimeOffset]$StartedAt,
            [int]$MaxRuntimeSeconds,
            [scriptblock]$RuntimeProbe,
            [scriptblock]$Sleep,
            [scriptblock]$ModelInvoker,
            [scriptblock]$AuthorizationValidator,
            [string[]]$SensitiveAliases = @()
        )

        $lastResult = New-DeepSeekCommunicationExtractionResult "failure" "model_error" "timeout" @()
        for ($attempt = 0; $attempt -le $MaxRetries; $attempt++) {
            try {
                $authorizationValues = @(& $AuthorizationValidator)
                if ($authorizationValues.Count -ne 1 -or -not ($authorizationValues[0] -is [bool]) -or -not [bool]$authorizationValues[0]) {
                    return New-DeepSeekCommunicationExtractionResult "failure" "model_error" "authorization_expired" @()
                }
            } catch { return New-DeepSeekCommunicationExtractionResult "failure" "model_error" "authorization_expired" @() }
            try {
                $elapsedValues = @(& $RuntimeProbe $StartedAt)
                if ($elapsedValues.Count -ne 1) { throw "invalid" }
                $remaining = [double]$MaxRuntimeSeconds - [double]$elapsedValues[0]
            } catch {
                return $lastResult
            }
            if ($remaining -le 0) {
                return $lastResult
            }
            $timeoutSeconds = [int][Math]::Max(1, [Math]::Min(60, [Math]::Floor($remaining)))
            try {
                $lastResult = Invoke-DeepSeekCommunicationExtraction `
                    -Model $Model `
                    -Messages $Messages `
                    -ApiKey $ApiKey `
                    -MaxOutputTokens $MaxOutputTokens `
                    -ModelInvoker $ModelInvoker `
                    -TimeoutSeconds $timeoutSeconds `
                    -SensitiveAliases $SensitiveAliases
            } catch {
                $lastResult = New-DeepSeekCommunicationExtractionResult "failure" "model_error" "transport_error" @()
            }
            try {
                $postCallElapsedValues = @(& $RuntimeProbe $StartedAt)
                if ($postCallElapsedValues.Count -ne 1 -or
                    [double]$postCallElapsedValues[0] -ge $MaxRuntimeSeconds) {
                    return New-DeepSeekCommunicationExtractionResult "failure" "model_error" "runtime_limit" @()
                }
            } catch {
                return New-DeepSeekCommunicationExtractionResult "failure" "model_error" "runtime_limit" @()
            }
            if ([string]$lastResult.result -ceq "success") {
                return $lastResult
            }
            if (@("timeout", "rate_limited", "server_error", "transport_error") -cnotcontains [string]$lastResult.reason -or
                $attempt -ge $MaxRetries) {
                return $lastResult
            }
            $delay = [int][Math]::Min(30, [Math]::Pow(2, $attempt))
            $elapsedValues = @(& $RuntimeProbe $StartedAt)
            if ($elapsedValues.Count -ne 1 -or ([double]$elapsedValues[0] + $delay) -ge $MaxRuntimeSeconds) {
                return $lastResult
            }
            & $Sleep $delay
        }
        return $lastResult
    }

    function ConvertTo-FeishuReadOnlyPersistedCandidate {
        param(
            [object]$Candidate,
            [object[]]$BatchUnits,
            [byte[]]$HmacKey,
            [string]$Date,
            [bool]$RelevanceUnclear = $false
        )

        $messageRefs = New-Object System.Collections.Generic.List[string]
        $versionRefs = New-Object System.Collections.Generic.List[string]
        $roles = New-Object System.Collections.Generic.List[string]
        foreach ($indexValue in @($Candidate.messageIndexes)) {
            if ([string]$indexValue -cnotmatch '^m([1-9][0-9]*)$') {
                throw "Candidate index is invalid."
            }
            $position = [int]$Matches[1] - 1
            if ($position -lt 0 -or $position -ge $BatchUnits.Count) {
                throw "Candidate index is invalid."
            }
            $unit = $BatchUnits[$position]
            if (-not $messageRefs.Contains([string]$unit.messageRef)) {
                [void]$messageRefs.Add([string]$unit.messageRef)
                [void]$versionRefs.Add([string]$unit.versionRef)
                [void]$roles.Add([string]$unit.counterpartyRole)
            }
        }
        if ($messageRefs.Count -eq 0) {
            throw "Candidate support is empty."
        }
        $counterpartyRole = "group"
        if (@($roles.ToArray() | Select-Object -Unique).Count -eq 1 -and
            @("mentor", "peer") -ccontains [string]$roles[0]) {
            $counterpartyRole = [string]$roles[0]
        }
        $completion = [bool]$Candidate.completionClaim -or
            (Test-FeishuCompletionClaim ([string]$Candidate.safeSummary))
        $reviewOnly = $RelevanceUnclear -or $completion -or
            (Test-FeishuAmbiguousClaim ([string]$Candidate.safeSummary))
        $disposition = $(if ($reviewOnly) { "review_only" } else { "communication" })
        $identity = @(
            $Date,
            [string]$Candidate.communicationType,
            [string]$Candidate.outcome,
            [string]$Candidate.safeSummary,
            (@($versionRefs.ToArray() | Sort-Object) -join "|")
        ) -join [char]0x1F
        $candidateId = New-FeishuReadOnlyHmacReference $HmacKey "candidate" $identity
        return [pscustomobject][ordered]@{
            candidateId = $candidateId
            safeSummary = [string]$Candidate.safeSummary
            communicationType = [string]$Candidate.communicationType
            outcome = [string]$Candidate.outcome
            counterpartyRole = $counterpartyRole
            completionClaim = $completion
            needsHumanReview = $true
            reportDisposition = $disposition
            messageRefs = @($messageRefs.ToArray())
        }
    }

    function Invoke-FeishuDailyCollection {
        param(
            [string]$ConfigPath,
            [string]$Date,
            [bool]$Preflight,
            [bool]$NoPersist,
            [scriptblock]$ConfigReader,
            [scriptblock]$CredentialProvider,
            [AllowNull()][scriptblock]$CredentialUpdater = $null,
            [AllowNull()][scriptblock]$CredentialTransaction = $null,
            [scriptblock]$HttpInvoker,
            [scriptblock]$ModelInvoker,
            [scriptblock]$Clock,
            [scriptblock]$RuntimeProbe,
            [scriptblock]$Sleep,
            [scriptblock]$LockProvider,
            [scriptblock]$StateWriter
        )

        $status = New-FeishuReadOnlyStatus
        try {
            $configValues = @(& $ConfigReader $ConfigPath)
        } catch {
            $configValues = @()
        }
        if ($configValues.Count -ne 1 -or $null -eq $configValues[0] -or
            -not $configValues[0].valid -or $null -eq $configValues[0].value) {
            $status.feishuReadOnlyCollectionStatus = "misconfigured"
            return $status
        }
        $config = $configValues[0].value
        try {
            $configHash = Get-FeishuReadOnlyCanonicalHash $config
        } catch {
            $status.feishuReadOnlyCollectionStatus = "misconfigured"
            return $status
        }
        $repositoryRoot = Split-Path -Parent $PSScriptRoot
        $settings = Get-FeishuReadOnlySettings $config $repositoryRoot
        $status.feishuReadOnlyCollectionStatus = $settings.status
        if ($settings.status -ne "configured") {
            return $status
        }
        $status.directChatsConfigured = @($settings.directParticipants).Count

        try {
            $startClockValues = @(& $Clock)
        } catch {
            $startClockValues = @()
        }
        if ($startClockValues.Count -ne 1 -or -not ($startClockValues[0] -is [DateTimeOffset])) {
            $status.feishuReadOnlyCollectionStatus = "misconfigured"
            return $status
        }
        $startedAt = ([DateTimeOffset]$startClockValues[0]).ToUniversalTime()
        $fixedClock = { return $startedAt }.GetNewClosure()
        $window = Get-FeishuReadOnlyCollectionWindow $Date $fixedClock
        if (-not $window.valid) {
            $status.feishuReadOnlyCollectionStatus = "misconfigured"
            return $status
        }

        $directChats = @()
        $runLock = $null
        $previousState = $null
        $statePersistAttempted = $false
        $finalMessageStates = @()
        $finalCandidates = @()
        try {
            if (-not $Preflight -and -not $NoPersist) {
                $lockValues = @(& $LockProvider $settings.stateDirectory $window.date)
                if ($lockValues.Count -ne 1 -or $null -eq $lockValues[0]) { throw "Lock unavailable." }
                $runLock = $lockValues[0]
                $previousRead = Read-FeishuReadOnlyState $settings.stateDirectory $window.date
                if ($previousRead.status -ceq "loaded") { $previousState = $previousRead.value }
                elseif ($previousRead.status -cne "missing") {
                    # An unsafe or corrupt target is evidence we must preserve for
                    # diagnosis; suppress even a terminal-state replacement.
                    $statePersistAttempted = $true
                    throw "State unavailable."
                }
            }
            if (Test-FeishuReadOnlyRuntimeExceeded $startedAt $settings.limits.maxRuntimeSeconds $RuntimeProbe) {
                $status.feishuReadOnlyCollectionStatus = "partial"
                return $status
            }

            $feishuCredential = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.credentialReference "feishu_user_oauth"
            $modelCredential = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.modelCredentialReference "deepseek_api_key"
            $hmacCredential = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.hmacCredentialReference "hmac_key"
            if (-not $feishuCredential.valid -or -not $modelCredential.valid -or -not $hmacCredential.valid) {
                $status.feishuReadOnlyCollectionStatus = "credential_unavailable"; return $status
            }
            if ([string]$feishuCredential.value.clientId -cne [string]$settings.expectedFeishuAppId) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"; return $status
            }
            if ([int]$feishuCredential.value.generation -ge 1) {
                if (-not (Test-FeishuReadOnlyUserScopeContract @($feishuCredential.value.scopes) $settings.groupCoverageMode)) {
                    $status.feishuReadOnlyCollectionStatus = "permission_denied"; return $status
                }
            }
            try { $hmacKey = ConvertTo-FeishuReadOnlyHmacKey $hmacCredential.value.key }
            catch { $status.feishuReadOnlyCollectionStatus = "credential_unavailable"; return $status }

            $tokenResult = Get-FeishuReadOnlyAccessToken $feishuCredential.value $HttpInvoker $Sleep $settings.limits.maxRetries $startedAt $RuntimeProbe $settings.limits.maxRuntimeSeconds $CredentialUpdater $CredentialTransaction $Clock
            if (-not $tokenResult.success) {
                $status.feishuReadOnlyCollectionStatus = $tokenResult.status
                return $status
            }
            $feishuCredential = [pscustomobject]@{ valid = $true; value = $tokenResult.credential }
            $accessToken = [string]$tokenResult.token
            if (-not (Test-FeishuReadOnlyUserScopeContract @($feishuCredential.value.scopes) $settings.groupCoverageMode)) {
                $status.feishuReadOnlyCollectionStatus = "permission_denied"; return $status
            }
            $identity = Get-FeishuReadOnlyUserIdentity $accessToken $HttpInvoker $Sleep $settings.limits.maxRetries $startedAt $RuntimeProbe $settings.limits.maxRuntimeSeconds
            if (-not $identity.success -or [string]$identity.openId -cne [string]$feishuCredential.value.userOpenId -or
                [string]$identity.tenantKey -cne [string]$feishuCredential.value.tenantKey) {
                $status.feishuReadOnlyCollectionStatus = "permission_denied"; return $status
            }

            $historyAssertion = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.messageHistoryAssertionReference "local_policy_assertion"
            $modelDataPolicyAssertion = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.modelDataPolicyAssertionReference "local_policy_assertion"
            try { $authorizationClock = @(& $Clock) } catch { $authorizationClock = @() }
            if ($authorizationClock.Count -ne 1 -or -not ($authorizationClock[0] -is [DateTimeOffset]) -or
                -not $historyAssertion.valid -or -not $modelDataPolicyAssertion.valid) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"; return $status
            }
            $authorizationNow = ([DateTimeOffset]$authorizationClock[0]).ToUniversalTime()
            if ($authorizationNow -lt $startedAt -or
                -not (Test-FeishuReadOnlyLocalPolicyAssertion $historyAssertion.value "message_history" $configHash $settings $feishuCredential.value $modelCredential.value $authorizationNow) -or
                -not (Test-FeishuReadOnlyLocalPolicyAssertion $modelDataPolicyAssertion.value "model_data_policy" $configHash $settings $feishuCredential.value $modelCredential.value $authorizationNow)) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"; return $status
            }
            $assertionHash = Get-FeishuReadOnlyCanonicalHash @($historyAssertion.value, $modelDataPolicyAssertion.value)
            $subjectBindingsHash = Get-FeishuReadOnlyCanonicalHash @(
                [string]$feishuCredential.value.credentialInstanceId, [string]$feishuCredential.value.userOpenId,
                [int]$feishuCredential.value.generation, [string]$feishuCredential.value.tenantKey, @($feishuCredential.value.scopes),
                [string]$modelCredential.value.credentialInstanceId, [string]$hmacCredential.value.credentialInstanceId,
                [string]$settings.modelProvider, [string]$settings.model, [string]$settings.dataPolicyMode
            )
            $proof = New-FeishuReadOnlyPreflightProof $configHash $window $settings $assertionHash $subjectBindingsHash $authorizationNow
            $lastAuthorizationUtc = $authorizationNow
            $authorizationValidator = {
                try {
                    $nowValues = @(& $Clock)
                    if ($nowValues.Count -ne 1 -or -not ($nowValues[0] -is [DateTimeOffset])) { return $false }
                    $currentUtc = ([DateTimeOffset]$nowValues[0]).ToUniversalTime()
                    if ($currentUtc -lt $lastAuthorizationUtc) { return $false }
                    $lastAuthorizationUtc = $currentUtc
                    $latestHistoryAssertion = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.messageHistoryAssertionReference "local_policy_assertion"
                    $latestModelPolicyAssertion = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.modelDataPolicyAssertionReference "local_policy_assertion"
                    $latestFeishu = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.credentialReference "feishu_user_oauth"
                    $latestModel = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.modelCredentialReference "deepseek_api_key"
                    $latestHmac = Get-FeishuReadOnlyCredentialValue $CredentialProvider $settings.hmacCredentialReference "hmac_key"
                    if (-not $latestHistoryAssertion.valid -or -not $latestModelPolicyAssertion.valid -or
                        -not $latestFeishu.valid -or -not $latestModel.valid -or -not $latestHmac.valid -or
                        [string]$latestFeishu.value.credentialInstanceId -cne [string]$feishuCredential.value.credentialInstanceId -or
                        [int]$latestFeishu.value.generation -ne [int]$feishuCredential.value.generation -or
                        [string]$latestModel.value.credentialInstanceId -cne [string]$modelCredential.value.credentialInstanceId -or
                        [string]$latestHmac.value.credentialInstanceId -cne [string]$hmacCredential.value.credentialInstanceId -or
                        -not (Test-FeishuReadOnlyUserScopeContract @($latestFeishu.value.scopes) $settings.groupCoverageMode) -or
                        (Get-FeishuReadOnlyCanonicalHash @($latestHistoryAssertion.value, $latestModelPolicyAssertion.value)) -cne $assertionHash) { return $false }
                    return [bool]((Test-FeishuReadOnlyLocalPolicyAssertion $latestHistoryAssertion.value "message_history" $configHash $settings $latestFeishu.value $latestModel.value $currentUtc) -and
                        (Test-FeishuReadOnlyLocalPolicyAssertion $latestModelPolicyAssertion.value "model_data_policy" $configHash $settings $latestFeishu.value $latestModel.value $currentUtc) -and
                        (Test-FeishuReadOnlyPreflightProof $proof $configHash $window $settings $assertionHash $subjectBindingsHash $currentUtc))
                } catch { return $false }
            }

            $pageBudget = [int]$settings.limits.maxPages
            $groupLimits = [pscustomobject]@{
                maxPages = $pageBudget
                maxRetries = [int]$settings.limits.maxRetries
            }
            $authorizationCheck = @(& $authorizationValidator)
            if ($authorizationCheck.Count -ne 1 -or -not [bool]$authorizationCheck[0]) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
                return $status
            }
            $groups = Get-FeishuReadOnlyGroupChats $accessToken @($settings.excludedChatIds) $groupLimits $HttpInvoker $Sleep $startedAt $RuntimeProbe $settings.limits.maxRuntimeSeconds -AuthorizationValidator $authorizationValidator
            $pageBudget -= [int]$groups.pages
            if ($groups.discovered -is [int]) {
                $status.groupChatsDiscovered = [int]$groups.discovered
            } else {
                $status.groupChatsDiscovered = @($groups.chats).Count
            }
            $metadataPartial = (-not $groups.success)
            if (-not $groups.success) { $status.fetchFailures++ }
            $enrichedGroups = New-Object System.Collections.Generic.List[object]
            foreach ($listedGroup in @($groups.chats)) {
                if ($pageBudget -le 0) { $metadataPartial = $true; break }
                $info = Get-FeishuReadOnlyChatInformation $accessToken ([string]$listedGroup.chatId) $HttpInvoker $Sleep $settings.limits.maxRetries $startedAt $RuntimeProbe $settings.limits.maxRuntimeSeconds -AuthorizationValidator $authorizationValidator
                $pageBudget--
                if (-not $info.success -or @("group", "topic") -cnotcontains [string]$info.chat.chatMode) {
                    $metadataPartial = $true
                    $status.fetchFailures++
                    continue
                }
                [void]$enrichedGroups.Add([pscustomobject]@{
                    chatId = [string]$listedGroup.chatId
                    kind = "group"
                    role = "group"
                    chatMode = [string]$info.chat.chatMode
                    groupMessageType = [string]$info.chat.groupMessageType
                })
            }
            foreach ($participant in @($settings.directParticipants)) {
                if ($pageBudget -le 0) { $metadataPartial = $true; break }
                $info = Get-FeishuReadOnlyChatInformation $accessToken ([string]$participant.chatId) $HttpInvoker $Sleep $settings.limits.maxRetries $startedAt $RuntimeProbe $settings.limits.maxRuntimeSeconds -AuthorizationValidator $authorizationValidator
                $pageBudget--
                if (-not $info.success -or [string]$info.chat.chatMode -cne "p2p" -or
                    [string]$info.chat.p2pTargetId -cne [string]$participant.id) {
                    $metadataPartial = $true
                    $status.fetchFailures++
                    continue
                }
                $directChats += [pscustomobject]@{
                    chatId = [string]$participant.chatId
                    kind = "direct"
                    role = [string]$participant.role
                    participantId = [string]$participant.id
                    chatMode = "p2p"
                    groupMessageType = ""
                }
            }
            $groups = [pscustomobject]@{
                success = (-not $metadataPartial)
                status = $(if ($metadataPartial) { "partial" } else { "loaded" })
                chats = @($enrichedGroups.ToArray())
                pages = [int]$groups.pages
                discovered = [int]$groups.discovered
                nextPageToken = [string]$groups.nextPageToken
            }
            $topicGap = [int]$groups.discovered -gt 0
            if ($topicGap) {
                $status.topicWindowStatus = "unverifiable"
            }
            $authorizationCheck = @(& $authorizationValidator)
            if ($authorizationCheck.Count -ne 1 -or -not [bool]$authorizationCheck[0]) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
                return $status
            }
            if ($Preflight) {
                if (-not $groups.success -or $topicGap) {
                    $status.feishuReadOnlyCollectionStatus = "partial"
                } else {
                    $status.feishuReadOnlyCollectionStatus = "loaded"
                }
                return $status
            }

            $allChats = New-Object System.Collections.Generic.List[object]
            $chatScope = @($directChats) + @($groups.chats)
            foreach ($chat in $chatScope) {
                if ($null -eq $chat -or -not ($chat.chatId -is [string]) -or
                    [string]$chat.chatId -cnotmatch '^oc_[A-Za-z0-9_-]{4,128}$') {
                    $status.fetchFailures++
                    continue
                }
                [void]$allChats.Add($chat)
            }
            if ($allChats.Count -eq 0) {
                $status.feishuReadOnlyCollectionStatus = $(if ($topicGap -or -not $groups.success) { "partial" } else { "no_messages" })
                return $status
            }
            $authorizationCheck = @(& $authorizationValidator)
            if ($authorizationCheck.Count -ne 1 -or -not [bool]$authorizationCheck[0]) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"; return $status
            }
            if (-not (Test-DeepSeekCommunicationModelCapability -Model $settings.model -ApiKey ([string]$modelCredential.value.apiKey) `
                -ModelInvoker $ModelInvoker -TimeoutSeconds 30)) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"; return $status
            }

            $units = New-Object System.Collections.Generic.List[object]
            $messageStates = New-Object System.Collections.Generic.List[object]
            $messageFailureStatuses = New-Object System.Collections.Generic.List[string]
            $messageBudget = [int]$settings.limits.maxMessages
            $groupNumber = 0
            $partial = (-not $groups.success) -or $topicGap
            $rawExcludeKeywords = @()
            if ($null -ne $config.filters) {
                $rawExcludeKeywords = @($config.filters.excludeKeywords | Where-Object { $_ -is [string] })
            }
            foreach ($chat in @($allChats.ToArray())) {
                if (Test-FeishuReadOnlyRuntimeExceeded $startedAt $settings.limits.maxRuntimeSeconds $RuntimeProbe) {
                    $partial = $true
                    break
                }
                if ($pageBudget -le 0 -or $messageBudget -le 0) {
                    $partial = $true
                    break
                }
                if ([string]$chat.kind -ceq "group") {
                    $groupNumber++
                }
                $authorizationCheck = @(& $authorizationValidator)
                if ($authorizationCheck.Count -ne 1 -or -not [bool]$authorizationCheck[0]) {
                    $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
                    return $status
                }
                if ([string]$chat.chatMode -ceq "topic" -or [string]$chat.groupMessageType -ceq "thread") {
                    $partial = $true
                    $status.topicWindowStatus = "unverifiable"
                }
                $chatEntries = New-Object System.Collections.Generic.List[object]
                $chatHasUnverifiableTopics = $false
                $messageResult = Get-FeishuReadOnlyChatMessages $chat $window $accessToken $pageBudget $messageBudget $settings.limits $HttpInvoker $Sleep $startedAt $RuntimeProbe $settings.limits.maxRuntimeSeconds -AuthorizationValidator $authorizationValidator
                $pageBudget -= [int]$messageResult.pages
                $messageBudget -= [int]$messageResult.consumedMessages
                $status.messagesDeduplicated += [int]$messageResult.deduplicated
                if (-not $messageResult.success) {
                    if ([string]$messageResult.status -ceq "policy_unconfirmed") {
                        $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
                        return $status
                    }
                    $partial = $true
                    $status.fetchFailures++
                    [void]$messageFailureStatuses.Add([string]$messageResult.status)
                    continue
                }
                foreach ($message in @($messageResult.messages)) {
                    $contextRef = New-FeishuReadOnlyHmacReference $hmacKey "batch-context" ([string]$chat.chatId)
                    if ($message.PSObject.Properties["thread_id"] -and
                        $message.thread_id -is [string] -and
                        [string]$message.thread_id -cmatch '^omt_[A-Za-z0-9_-]{4,128}$') {
                        $chatHasUnverifiableTopics = $true
                    }
                    [void]$chatEntries.Add([pscustomobject]@{ message = $message; contextRef = $contextRef })
                }
                if ($chatHasUnverifiableTopics) {
                    $partial = $true
                    $status.topicWindowStatus = "unverifiable"
                }

                $uniqueSelection = Select-FeishuReadOnlyUniqueMessageEntries @($chatEntries.ToArray())
                $status.messagesDeduplicated += [int]$uniqueSelection.deduplicated
                if ([int]$uniqueSelection.conflicts -gt 0) {
                    $partial = $true
                    $status.fetchFailures += [int]$uniqueSelection.conflicts
                    continue
                }
                $uniqueEntries = @($uniqueSelection.entries)
                $status.messagesFetched += $uniqueEntries.Count
                if ($uniqueEntries.Count -gt 0) {
                    $status.chatsProcessed++
                    $contextOrder = New-Object System.Collections.Generic.List[string]
                    $contextBuckets = @{}
                    foreach ($entry in $uniqueEntries) {
                        $contextKey = [string]$entry.contextRef
                        if (-not $contextBuckets.ContainsKey($contextKey)) {
                            $contextBuckets[$contextKey] = New-Object System.Collections.Generic.List[object]
                            [void]$contextOrder.Add($contextKey)
                        }
                        [void]$contextBuckets[$contextKey].Add($entry.message)
                    }
                    foreach ($contextKey in @($contextOrder.ToArray())) {
                        $contextChat = [pscustomobject]@{
                            chatId = [string]$chat.chatId
                            kind = [string]$chat.kind
                            role = [string]$chat.role
                            participantId = $(if ($chat.PSObject.Properties["participantId"]) { [string]$chat.participantId } else { "" })
                            batchContext = $contextKey
                        }
                        $converted = ConvertTo-FeishuReadOnlyMessageUnits $contextChat @($contextBuckets[$contextKey].ToArray()) $hmacKey ([Math]::Max(1, $groupNumber)) $status $rawExcludeKeywords @($settings.sensitiveAliases)
                        foreach ($unit in @($converted.units)) { [void]$units.Add($unit) }
                        foreach ($stateItem in @($converted.states)) { [void]$messageStates.Add($stateItem) }
                    }
                }
            }

            $candidates = New-Object System.Collections.Generic.List[object]
            $seenCandidates = @{}
            $invalidModelBatchFailures = 0
            $operationalModelBatchFailures = 0
            $runtimeLimitReached = $false
            $authorizationExpired = $false
            if ($units.Count -gt 0) {
                $batchResult = Split-FeishuReadOnlyModelBatches @($units.ToArray()) $settings.limits.maxBatchBytes $settings.limits.maxModelBatches
                if (-not $batchResult.valid) {
                    $partial = $true
                }
                foreach ($batch in @($batchResult.batches)) {
                    if (Test-FeishuReadOnlyRuntimeExceeded $startedAt $settings.limits.maxRuntimeSeconds $RuntimeProbe) {
                        $partial = $true
                        break
                    }
                    $modelMessages = New-Object System.Collections.Generic.List[object]
                    for ($index = 0; $index -lt $batch.Count; $index++) {
                        [void]$modelMessages.Add([pscustomobject][ordered]@{
                            index = "m$($index + 1)"
                            role = [string]$batch[$index].role
                            content = [string]$batch[$index].content
                        })
                    }
                    $status.messagesSubmittedToModel += $batch.Count
                    $modelResult = Invoke-FeishuReadOnlyModelWithRetry `
                        -Model $settings.model `
                        -Messages @($modelMessages.ToArray()) `
                        -ApiKey ([string]$modelCredential.value.apiKey) `
                        -MaxOutputTokens $settings.limits.maxModelTokens `
                        -MaxRetries $settings.limits.maxRetries `
                        -StartedAt $startedAt `
                        -MaxRuntimeSeconds $settings.limits.maxRuntimeSeconds `
                        -RuntimeProbe $RuntimeProbe `
                        -Sleep $Sleep `
                        -ModelInvoker $ModelInvoker `
                        -AuthorizationValidator $authorizationValidator `
                        -SensitiveAliases @($settings.sensitiveAliases)
                    if ($null -eq $modelResult -or
                        -not ($modelResult.result -is [string]) -or
                        [string]$modelResult.result -cne "success") {
                        $partial = $true
                        $status.modelBatchFailures++
                        if ([string]$modelResult.status -ceq "invalid_model_output") {
                            $invalidModelBatchFailures++
                            $status.candidatesRejected++
                        } else {
                            $operationalModelBatchFailures++
                            if ([string]$modelResult.reason -ceq "authorization_expired") {
                                $authorizationExpired = $true
                                break
                            }
                            if ([string]$modelResult.reason -ceq "runtime_limit") {
                                $runtimeLimitReached = $true
                            }
                        }
                        continue
                    }
                    foreach ($candidate in @($modelResult.candidates)) {
                        $status.candidatesReturned++
                        try {
                            $routing = Get-FeishuReadOnlyCandidateRouting $candidate @($batch) $config
                            if ($routing.hidden) {
                                $status.candidatesHidden++
                                continue
                            }
                            $persisted = ConvertTo-FeishuReadOnlyPersistedCandidate $candidate @($batch) $hmacKey $window.date ([bool]$routing.relevanceUnclear)
                            if (-not (Test-FeishuReadOnlyPersistedCandidate $persisted @($settings.sensitiveAliases))) {
                                throw "Candidate is invalid."
                            }
                            if ($seenCandidates.ContainsKey([string]$persisted.candidateId)) {
                                continue
                            }
                            $seenCandidates[[string]$persisted.candidateId] = $true
                            [void]$candidates.Add($persisted)
                            if ([string]$persisted.reportDisposition -ceq "communication") {
                                $status.candidatesCommunication++
                            } else {
                                $status.candidatesReviewOnly++
                            }
                        } catch {
                            $partial = $true
                            $status.candidatesRejected++
                        }
                    }
                }
            }

            if ($authorizationExpired) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
            } elseif ($partial) {
                if ($runtimeLimitReached) {
                    $status.feishuReadOnlyCollectionStatus = "partial"
                } elseif ($candidates.Count -eq 0 -and $status.modelBatchFailures -gt 0) {
                    if ($invalidModelBatchFailures -gt 0 -and $operationalModelBatchFailures -eq 0) {
                        $status.feishuReadOnlyCollectionStatus = "invalid_model_output"
                    } else {
                        $status.feishuReadOnlyCollectionStatus = "model_error"
                    }
                } elseif ($status.messagesFetched -eq 0 -and $messageFailureStatuses.Count -gt 0) {
                    $failureStatuses = @($messageFailureStatuses.ToArray())
                    if (@($failureStatuses | Where-Object { $_ -cne "permission_denied" }).Count -eq 0) {
                        $status.feishuReadOnlyCollectionStatus = "permission_denied"
                    } elseif (@($failureStatuses | Where-Object { $_ -cne "rate_limited" }).Count -eq 0) {
                        $status.feishuReadOnlyCollectionStatus = "rate_limited"
                    } elseif (@($failureStatuses | Where-Object { $_ -cne "partial" }).Count -eq 0) {
                        $status.feishuReadOnlyCollectionStatus = "partial"
                    } else {
                        $status.feishuReadOnlyCollectionStatus = "fetch_error"
                    }
                } else {
                    $status.feishuReadOnlyCollectionStatus = "partial"
                }
            } elseif ($status.messagesFetched -eq 0) {
                $status.feishuReadOnlyCollectionStatus = "no_messages"
            } else {
                $status.feishuReadOnlyCollectionStatus = "loaded"
            }
            if (Test-FeishuReadOnlyRuntimeExceeded $startedAt $settings.limits.maxRuntimeSeconds $RuntimeProbe) {
                $status.feishuReadOnlyCollectionStatus = "partial"
            }
            $finalAuthorization = @(& $authorizationValidator)
            if ($finalAuthorization.Count -ne 1 -or -not [bool]$finalAuthorization[0]) {
                $status.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
                $finalMessageStates = @()
                $finalCandidates = @()
            } else {
                $finalMessageStates = @($messageStates.ToArray())
                $finalCandidates = @($candidates.ToArray())
            }
            if (-not $NoPersist) {
                $statePersistAttempted = $true
                $state = New-FeishuReadOnlyStateObject $window.date $window $status $finalMessageStates $finalCandidates $previousState
                try {
                    $writeValues = @(& $StateWriter $settings.stateDirectory $window.date $state)
                    $writeSucceeded = ($writeValues.Count -eq 1 -and $writeValues[0] -is [bool] -and [bool]$writeValues[0])
                } catch {
                    $writeSucceeded = $false
                }
                if (-not $writeSucceeded) {
                    $status.feishuReadOnlyCollectionStatus = "partial"
                }
            }
            return $status
        } catch {
            # A run-lock refusal is an expected concurrency boundary.  It must
            # fail closed without being confused with a remote fetch failure.
            if (-not $Preflight -and -not $NoPersist -and ($null -eq $runLock -or $statePersistAttempted)) {
                $status.feishuReadOnlyCollectionStatus = "partial"
            } else {
                $status.feishuReadOnlyCollectionStatus = "fetch_error"
            }
            return $status
        } finally {
            if (-not $Preflight -and -not $NoPersist -and $null -ne $runLock -and -not $statePersistAttempted) {
                try {
                    $terminalState = New-FeishuReadOnlyStateObject $window.date $window $status @() @() $previousState
                    $terminalWrite = @(& $StateWriter $settings.stateDirectory $window.date $terminalState)
                    if ($terminalWrite.Count -ne 1 -or -not ($terminalWrite[0] -is [bool]) -or -not [bool]$terminalWrite[0]) {
                        $status.feishuReadOnlyCollectionStatus = "partial"
                    }
                } catch { $status.feishuReadOnlyCollectionStatus = "partial" }
            }
            if ($null -ne $runLock -and $runLock -is [System.IDisposable]) {
                $runLock.Dispose()
            }
        }
    }

    function Invoke-CollectFeishuDailyCommunicationCli {
        param(
            [string]$ConfigPath,
            [string]$Date,
            [bool]$Preflight,
            [bool]$NoPersist
        )

        $configReader = { param($PathValue); return Read-FeishuLocalConfig $PathValue }
        $credentialProvider = { param($Reference); return Get-InternCredential -Reference $Reference }
        $httpInvoker = { param($Request); return Invoke-FeishuReadOnlyDefaultHttp $Request }
        $modelInvoker = {
            param($Request)
            return Invoke-DeepSeekCommunicationDefaultTransport $Request
        }
        $clock = { return [DateTimeOffset]::UtcNow }
        $cliStartedAt = [DateTimeOffset]::UtcNow
        $runtimeProbe = {
            param($StartedAt)
            return ([DateTimeOffset]::UtcNow - $cliStartedAt).TotalSeconds
        }.GetNewClosure()
        $sleep = { param($Seconds); if ([int]$Seconds -gt 0) { Start-Sleep -Seconds ([int]$Seconds) } }
        $lockProvider = { param($StateDirectory, $TargetDate); return Open-FeishuReadOnlyRunLock $StateDirectory $TargetDate }
        $stateWriter = { param($StateDirectory, $TargetDate, $State); return Write-FeishuReadOnlyStateAtomic $StateDirectory $TargetDate $State }

        $settingsCredentialReference = ""
        $credentialLockTimeoutMilliseconds = 90000000
        try {
            $cliConfig = Read-FeishuLocalConfig $ConfigPath
            if ($cliConfig.valid) {
                $cliSettings = Get-FeishuReadOnlySettings $cliConfig.value (Split-Path -Parent $PSScriptRoot)
                $settingsCredentialReference = [string]$cliSettings.credentialReference
                if ($cliSettings.status -ceq "configured") {
                    $credentialLockTimeoutMilliseconds = [int][Math]::Min(
                        90000000,
                        ([int64]$cliSettings.limits.maxRuntimeSeconds * 1000L) + 60000L
                    )
                }
            }
        } catch {
        }
        $credentialUpdater = {
            param($Credential)
            return Update-InternCredentialUserOAuth -Reference $settingsCredentialReference -Credential $Credential
        }.GetNewClosure()
        $credentialTransaction = {
            param($Action)
            return Invoke-InternCredentialUserOAuthTransaction -Reference $settingsCredentialReference -Action $Action -LockTimeoutMilliseconds $credentialLockTimeoutMilliseconds
        }.GetNewClosure()
        return Invoke-FeishuDailyCollection -ConfigPath $ConfigPath -Date $Date -Preflight $Preflight -NoPersist $NoPersist -ConfigReader $configReader -CredentialProvider $credentialProvider -CredentialUpdater $credentialUpdater -CredentialTransaction $credentialTransaction -HttpInvoker $httpInvoker -ModelInvoker $modelInvoker -Clock $clock -RuntimeProbe $runtimeProbe -Sleep $sleep -LockProvider $lockProvider -StateWriter $stateWriter
    }

    function Publish-FeishuReadOnlyCliHandoff {
        param(
            [string]$ConfigPath,
            [string]$Date,
            [string]$RunId,
            [object]$Status
        )

        try {
            if ($RunId -cnotmatch '^[0-9a-f]{64}$') { return $false }
            $configRead = Read-FeishuLocalConfig $ConfigPath
            if (-not $configRead.valid) { return $false }
            $config = $configRead.value
            $configHash = Get-FeishuReadOnlyCanonicalHash $config
            $settings = Get-FeishuReadOnlySettings $config (Split-Path -Parent $PSScriptRoot)
            if ($settings.status -cne "configured") { return $false }
            $stateRead = Read-FeishuReadOnlyState $settings.stateDirectory $Date
            if ($stateRead.status -cne "loaded") { return $false }
            $state = $stateRead.value
            $summary = ConvertTo-FeishuReadOnlyStatusSummary $Status
            if ([string]$state.status -cne [string]$summary.feishuReadOnlyCollectionStatus -or
                ([string]$state.status -ceq "partial" -and @($state.candidates).Count -lt 1)) { return $false }
            foreach ($name in @($state.counts.PSObject.Properties.Name)) {
                if ([int]$state.counts.$name -ne [int]$summary.$name) { return $false }
            }
            $feishu = Get-InternCredential -Reference $settings.credentialReference
            $modelCredential = Get-InternCredential -Reference $settings.modelCredentialReference
            $hmac = Get-InternCredential -Reference $settings.hmacCredentialReference
            $history = Get-InternCredential -Reference $settings.messageHistoryAssertionReference
            $modelPolicy = Get-InternCredential -Reference $settings.modelDataPolicyAssertionReference
            $now = [DateTimeOffset]::UtcNow
            if (-not (Test-FeishuReadOnlyUserScopeContract @($feishu.scopes) $settings.groupCoverageMode) -or
                -not (Test-FeishuReadOnlyLocalPolicyAssertion $history "message_history" $configHash $settings $feishu $modelCredential $now) -or
                -not (Test-FeishuReadOnlyLocalPolicyAssertion $modelPolicy "model_data_policy" $configHash $settings $feishu $modelCredential $now)) { return $false }
            $windowHash = Get-FeishuReadOnlyCanonicalHash ([pscustomobject][ordered]@{
                date = [string]$state.date
                windowStart = [string]$state.windowStart
                windowEnd = [string]$state.windowEnd
            })
            $handoff = New-FeishuReadOnlyRunHandoff `
                -RunId $RunId -Date $Date -ConfigHash $configHash -WindowHash $windowHash `
                -Status $summary -StateHash (Get-FeishuReadOnlyCanonicalHash $state) `
                -FeishuCredential $feishu -ModelCredential $modelCredential -ModelProvider $settings.modelProvider -Model $settings.model -HmacCredential $hmac `
                -AssertionHash (Get-FeishuReadOnlyCanonicalHash @($history, $modelPolicy)) -Now $now
            return Write-FeishuReadOnlyRunHandoff -RunId $RunId -Handoff $handoff
        } catch { return $false }
    }

    if ($collectorDirectInvocation) {
        try {
            $result = Invoke-CollectFeishuDailyCommunicationCli -ConfigPath $ConfigPath -Date $Date -Preflight ([bool]$Preflight) -NoPersist ([bool]$NoPersist)
            $handoffPublished = $false
            if (-not [string]::IsNullOrWhiteSpace($RunId)) {
                if (@("loaded", "no_messages", "partial") -ccontains [string]$result.feishuReadOnlyCollectionStatus -and
                    ([string]$result.feishuReadOnlyCollectionStatus -cne "partial" -or [int]$result.candidatesCommunication + [int]$result.candidatesReviewOnly -gt 0)) {
                    if ([bool]$Preflight -or [bool]$NoPersist -or
                        -not (Publish-FeishuReadOnlyCliHandoff -ConfigPath $ConfigPath -Date $Date -RunId $RunId -Status $result)) {
                        $result.feishuReadOnlyCollectionStatus = "partial"
                    } else {
                        $handoffPublished = $true
                    }
                }
            }
            [Console]::Out.WriteLine(($result | ConvertTo-Json -Compress))
            if (@("disabled", "no_messages", "loaded") -ccontains [string]$result.feishuReadOnlyCollectionStatus -or $handoffPublished) {
                exit 0
            }
            exit 2
        } catch {
            $result = New-FeishuReadOnlyEmptyResult "fetch_error"
            [Console]::Out.WriteLine(($result | ConvertTo-Json -Compress))
            exit 1
        }
    }
} catch {
    if ($collectorDirectInvocation) {
        $fallback = [pscustomobject][ordered]@{
            feishuReadOnlyCollectionStatus = "fetch_error"
            topicWindowStatus = "not_applicable"
            directChatsConfigured = 0
            groupChatsDiscovered = 0
            chatsProcessed = 0
            messagesFetched = 0
            messagesDeduplicated = 0
            messagesWithdrawn = 0
            messagesSubmittedToModel = 0
            candidatesReturned = 0
            candidatesCommunication = 0
            candidatesReviewOnly = 0
            candidatesHidden = 0
            candidatesRejected = 0
            fetchFailures = 0
            modelBatchFailures = 0
            unsupportedMessages = 0
        }
        [Console]::Out.WriteLine(($fallback | ConvertTo-Json -Compress))
        exit 1
    }
    throw
}
