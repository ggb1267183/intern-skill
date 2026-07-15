function Get-FeishuReadOnlyStatusNames {
    return @(
        "disabled",
        "misconfigured",
        "policy_unconfirmed",
        "credential_unavailable",
        "permission_denied",
        "rate_limited",
        "fetch_error",
        "no_messages",
        "model_error",
        "invalid_model_output",
        "partial",
        "loaded"
    )
}

function New-FeishuReadOnlyStatus {
    return [pscustomobject][ordered]@{
        feishuReadOnlyCollectionStatus = "disabled"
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
}

function Test-FeishuReadOnlyAllowedProperties {
    param(
        [AllowNull()][object]$Object,
        [string[]]$Allowed
    )

    if ($null -eq $Object -or -not ($Object -is [pscustomobject])) {
        return $false
    }
    foreach ($name in @($Object.PSObject.Properties.Name)) {
        if ($Allowed -cnotcontains [string]$name) {
            return $false
        }
    }
    return $true
}

function Get-FeishuReadOnlyStrictBoolean {
    param(
        [AllowNull()][object]$Object,
        [string]$Name,
        [bool]$Required = $true
    )

    if ($null -eq $Object) {
        return [pscustomobject]@{ valid = (-not $Required); present = $false; value = $false }
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return [pscustomobject]@{ valid = (-not $Required); present = $false; value = $false }
    }
    if ($null -eq $property.Value -or -not ($property.Value -is [bool])) {
        return [pscustomobject]@{ valid = $false; present = $true; value = $false }
    }
    return [pscustomobject]@{ valid = $true; present = $true; value = [bool]$property.Value }
}

function Get-FeishuReadOnlyStrictInteger {
    param(
        [AllowNull()][object]$Object,
        [string]$Name,
        [int]$Minimum,
        [int]$Maximum
    )

    if ($null -eq $Object) {
        return [pscustomobject]@{ valid = $false; value = 0 }
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or -not ($property.Value -is [int])) {
        return [pscustomobject]@{ valid = $false; value = 0 }
    }
    $value = [int]$property.Value
    if ($value -lt $Minimum -or $value -gt $Maximum) {
        return [pscustomobject]@{ valid = $false; value = 0 }
    }
    return [pscustomobject]@{ valid = $true; value = $value }
}

function Test-FeishuReadOnlyReferenceName {
    param([AllowNull()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }
    return [bool]($Value -cmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')
}

function ConvertTo-FeishuReadOnlyScopeArray {
    param([AllowNull()][object]$Value)
    if (-not ($Value -is [System.Array])) { throw "invalid" }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($scope in @($Value | Sort-Object)) {
        if (-not ($scope -is [string]) -or [string]$scope -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$' -or
            -not $seen.Add([string]$scope)) { throw "invalid" }
        [void]$result.Add([string]$scope)
    }
    if ($result.Count -lt 1 -or $result.Count -gt 128) { throw "invalid" }
    return [string[]]$result.ToArray()
}

function Get-FeishuReadOnlyMinimumUserScopes {
    param([string]$GroupCoverageMode)

    if ([string]$GroupCoverageMode -cne "event_subscription_topic_index") {
        throw "invalid"
    }
    # These are the minimum UAT grants used by the polling-side identity,
    # chat-metadata, and bounded-history checks.  The separate application
    # permission needed by the event receiver is intentionally not inferred
    # from UAT scope text and must be accepted during live tenant review.
    return [string[]]@(
        "im:chat:read",
        "im:message.group_msg:get_as_user",
        "im:message.p2p_msg:get_as_user",
        "im:message:readonly",
        "offline_access"
    )
}

function Test-FeishuReadOnlyUserScopeContract {
    param(
        [AllowNull()][object[]]$Scopes,
        [string]$GroupCoverageMode
    )

    try {
        $actual = [string[]](ConvertTo-FeishuReadOnlyScopeArray $Scopes)
        $minimum = [string[]](Get-FeishuReadOnlyMinimumUserScopes $GroupCoverageMode)
    } catch {
        return $false
    }
    foreach ($required in $minimum) {
        if ($actual -cnotcontains $required) { return $false }
    }
    # Fail closed on every non-minimal grant.  In particular this rejects
    # send/edit/delete/reaction-capable scopes instead of trying to maintain a
    # fragile blacklist of every present and future write permission name.
    foreach ($scope in $actual) {
        if ($minimum -cnotcontains $scope) { return $false }
    }
    return $true
}

function Get-FeishuReadOnlySettings {
    param(
        [AllowNull()][object]$Config,
        [string]$RepositoryRoot
    )

    $base = [ordered]@{
        status = "misconfigured"
        enabled = $false
        scheduleEnabled = $false
        scheduleLocalTime = ""
        scheduleTimeZone = ""
        scheduleDateMode = ""
        directParticipants = @()
        identityMode = ""
        expectedFeishuAppId = ""
        requiredFeishuScopes = @()
        groupScope = ""
        groupCoverageMode = ""
        excludedChatIds = @()
        sensitiveAliases = @()
        credentialProvider = ""
        credentialReference = ""
        hmacCredentialReference = ""
        modelProvider = ""
        model = ""
        modelCredentialReference = ""
        dataPolicyMode = ""
        messageHistoryAssertionReference = ""
        modelDataPolicyAssertionReference = ""
        stateDirectory = ""
        limits = $null
        directDiscoveryRequired = $false
    }
    if ($null -eq $Config -or -not ($Config -is [pscustomobject])) {
        return [pscustomobject]$base
    }

    $nodeProperty = $Config.PSObject.Properties["feishuReadOnlyCollection"]
    if ($null -eq $nodeProperty -or $null -eq $nodeProperty.Value) {
        $base.status = "disabled"
        return [pscustomobject]$base
    }
    $node = $nodeProperty.Value
    if (-not ($node -is [pscustomobject])) {
        return [pscustomobject]$base
    }
    $enabled = Get-FeishuReadOnlyStrictBoolean $node "enabled" $false
    if (-not $enabled.valid) {
        return [pscustomobject]$base
    }
    if (-not $enabled.present -or -not $enabled.value) {
        $base.status = "disabled"
        return [pscustomobject]$base
    }
    $base.enabled = $true

    $nodeAllowed = @(
        "enabled",
        "schedule",
        "identityMode",
        "identityBinding",
        "directChats",
        "groupScope",
        "groupCoverageMode",
        "groupScopeAcknowledged",
        "messageHistoryAsserted",
        "messageHistoryAssertionReference",
        "excludedChatIds",
        "sensitiveAliases",
        "credentialProvider",
        "credentialReference",
        "hmacCredentialReference",
        "modelProcessing",
        "stateDirectory",
        "limits"
    )
    if (-not (Test-FeishuReadOnlyAllowedProperties $node $nodeAllowed)) {
        return [pscustomobject]$base
    }

    $scheduleProperty = $node.PSObject.Properties["schedule"]
    if ($null -eq $scheduleProperty -or
        -not (Test-FeishuReadOnlyAllowedProperties $scheduleProperty.Value @("enabled", "localTime", "timezone", "dateMode"))) {
        return [pscustomobject]$base
    }
    $schedule = $scheduleProperty.Value
    $scheduleEnabled = Get-FeishuReadOnlyStrictBoolean $schedule "enabled"
    if (-not $scheduleEnabled.valid) {
        return [pscustomobject]$base
    }
    foreach ($name in @("localTime", "timezone", "dateMode")) {
        $property = $schedule.PSObject.Properties[$name]
        if ($null -eq $property -or -not ($property.Value -is [string])) {
            return [pscustomobject]$base
        }
    }
    if ([string]$schedule.localTime -cnotmatch '^(?:[01][0-9]|2[0-3]):[0-5][0-9]$' -or
        [string]$schedule.localTime -cne "18:00" -or
        [string]$schedule.timezone -cne "Asia/Shanghai" -or
        [string]$schedule.dateMode -cne "same_day") {
        return [pscustomobject]$base
    }
    $base.scheduleEnabled = $scheduleEnabled.value
    $base.scheduleLocalTime = [string]$schedule.localTime
    $base.scheduleTimeZone = [string]$schedule.timezone
    $base.scheduleDateMode = [string]$schedule.dateMode

    $identityProperty = $node.PSObject.Properties["identityMode"]
    if ($null -eq $identityProperty -or -not ($identityProperty.Value -is [string]) -or
        [string]$identityProperty.Value -cne "user") {
        return [pscustomobject]$base
    }
    $base.identityMode = "user"

    $identityBindingProperty = $node.PSObject.Properties["identityBinding"]
    if ($null -eq $identityBindingProperty -or -not (Test-FeishuReadOnlyAllowedProperties $identityBindingProperty.Value @(
        "expectedAppId", "requiredScopes"
    ))) { return [pscustomobject]$base }
    $identityBinding = $identityBindingProperty.Value
    foreach ($name in @("expectedAppId")) {
        $property = $identityBinding.PSObject.Properties[$name]
        if ($null -eq $property -or -not ($property.Value -is [string])) { return [pscustomobject]$base }
    }
    if ([string]$identityBinding.expectedAppId -cnotmatch '^cli_[A-Za-z0-9_-]{4,128}$' -or
        -not ($identityBinding.requiredScopes -is [System.Array])) { return [pscustomobject]$base }
    try { $requiredScopes = ConvertTo-FeishuReadOnlyScopeArray $identityBinding.requiredScopes } catch { return [pscustomobject]$base }
    $coverageProperty = $node.PSObject.Properties["groupCoverageMode"]
    if ($null -eq $coverageProperty -or -not ($coverageProperty.Value -is [string]) -or
        [string]$coverageProperty.Value -cne "event_subscription_topic_index" -or
        -not (Test-FeishuReadOnlyUserScopeContract $requiredScopes ([string]$coverageProperty.Value))) {
        return [pscustomobject]$base
    }
    $base.expectedFeishuAppId = [string]$identityBinding.expectedAppId
    $base.requiredFeishuScopes = [string[]]$requiredScopes
    $base.groupCoverageMode = [string]$coverageProperty.Value

    $participantsProperty = $node.PSObject.Properties["directChats"]
    if ($null -eq $participantsProperty -or $null -eq $participantsProperty.Value -or
        -not ($participantsProperty.Value -is [System.Array])) {
        return [pscustomobject]$base
    }
    $participants = New-Object System.Collections.Generic.List[object]
    $participantIds = @{}
    foreach ($participant in @($participantsProperty.Value)) {
        if (-not (Test-FeishuReadOnlyAllowedProperties $participant @("participantIdType", "participantOpenId", "role", "chatId"))) {
            return [pscustomobject]$base
        }
        if (-not ($participant.participantIdType -is [string]) -or
            -not ($participant.participantOpenId -is [string]) -or
            -not ($participant.role -is [string]) -or
            -not ($participant.chatId -is [string])) {
            return [pscustomobject]$base
        }
        if ([string]$participant.participantIdType -cne "open_id" -or
            [string]$participant.participantOpenId -cnotmatch '^ou_[A-Za-z0-9_-]{4,128}$' -or
            [string]$participant.chatId -cnotmatch '^oc_[A-Za-z0-9_-]{4,128}$' -or
            @("mentor", "peer") -cnotcontains [string]$participant.role) {
            return [pscustomobject]$base
        }
        $participantKey = "$([string]$participant.participantIdType)|$([string]$participant.participantOpenId)"
        $chatKey = "chat|$([string]$participant.chatId)"
        if ($participantIds.ContainsKey($participantKey) -or $participantIds.ContainsKey($chatKey)) {
            return [pscustomobject]$base
        }
        $participantIds[$participantKey] = $true
        $participantIds[$chatKey] = $true
        [void]$participants.Add([pscustomobject]@{
            idType = [string]$participant.participantIdType
            id = [string]$participant.participantOpenId
            role = [string]$participant.role
            chatId = [string]$participant.chatId
        })
    }
    $base.directParticipants = @($participants.ToArray())
    $base.directDiscoveryRequired = $false

    $groupScopeProperty = $node.PSObject.Properties["groupScope"]
    $groupsAcknowledged = Get-FeishuReadOnlyStrictBoolean $node "groupScopeAcknowledged"
    $historyAsserted = Get-FeishuReadOnlyStrictBoolean $node "messageHistoryAsserted"
    $historyReferenceProperty = $node.PSObject.Properties["messageHistoryAssertionReference"]
    if ($null -eq $groupScopeProperty -or -not ($groupScopeProperty.Value -is [string]) -or
        [string]$groupScopeProperty.Value -cne "authorized_user_visible_groups" -or
        -not $groupsAcknowledged.valid -or -not $historyAsserted.valid -or
        $null -eq $historyReferenceProperty -or -not ($historyReferenceProperty.Value -is [string]) -or
        -not (Test-FeishuReadOnlyReferenceName ([string]$historyReferenceProperty.Value))) {
        return [pscustomobject]$base
    }
    $base.groupScope = "authorized_user_visible_groups"
    $base.messageHistoryAssertionReference = [string]$historyReferenceProperty.Value

    $excludedProperty = $node.PSObject.Properties["excludedChatIds"]
    $excluded = New-Object System.Collections.Generic.List[string]
    if ($null -ne $excludedProperty) {
        if ($null -eq $excludedProperty.Value -or -not ($excludedProperty.Value -is [System.Array])) {
            return [pscustomobject]$base
        }
        foreach ($chatId in @($excludedProperty.Value)) {
            if (-not ($chatId -is [string]) -or
                [string]$chatId -cnotmatch '^oc_[A-Za-z0-9_-]{4,128}$' -or
                $excluded.Contains([string]$chatId)) {
                return [pscustomobject]$base
            }
            [void]$excluded.Add([string]$chatId)
        }
    }
    $base.excludedChatIds = @($excluded.ToArray())

    $aliasesProperty = $node.PSObject.Properties["sensitiveAliases"]
    $aliases = New-Object System.Collections.Generic.List[string]
    if ($null -ne $aliasesProperty) {
        if ($null -eq $aliasesProperty.Value -or -not ($aliasesProperty.Value -is [System.Array])) {
            return [pscustomobject]$base
        }
        $aliasSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($alias in @($aliasesProperty.Value)) {
            if (-not ($alias -is [string]) -or [string]::IsNullOrWhiteSpace([string]$alias) -or
                ([string]$alias).Length -gt 80 -or (Test-FeishuForbiddenControlCharacter ([string]$alias)) -or
                -not $aliasSet.Add(([string]$alias).Normalize([Text.NormalizationForm]::FormC))) {
                return [pscustomobject]$base
            }
            [void]$aliases.Add(([string]$alias).Normalize([Text.NormalizationForm]::FormC))
        }
    }
    $base.sensitiveAliases = @($aliases.ToArray())

    foreach ($name in @("credentialProvider", "credentialReference", "hmacCredentialReference", "stateDirectory")) {
        $property = $node.PSObject.Properties[$name]
        if ($null -eq $property -or -not ($property.Value -is [string])) {
            return [pscustomobject]$base
        }
    }
    if ([string]$node.credentialProvider -cne "windows_dpapi_file" -or
        -not (Test-FeishuReadOnlyReferenceName ([string]$node.credentialReference)) -or
        -not (Test-FeishuReadOnlyReferenceName ([string]$node.hmacCredentialReference)) -or
        [string]::IsNullOrWhiteSpace([string]$node.stateDirectory)) {
        return [pscustomobject]$base
    }
    $base.credentialProvider = [string]$node.credentialProvider
    $base.credentialReference = [string]$node.credentialReference
    $base.hmacCredentialReference = [string]$node.hmacCredentialReference

    $modelProperty = $node.PSObject.Properties["modelProcessing"]
    if ($null -eq $modelProperty -or
        -not (Test-FeishuReadOnlyAllowedProperties $modelProperty.Value @(
            "enabled",
            "provider",
            "model",
            "credentialReference",
            "dataPolicyMode",
            "dataPolicyAccepted",
            "groupScopeAcknowledged",
            "dataPolicyAssertionReference"
        ))) {
        return [pscustomobject]$base
    }
    $model = $modelProperty.Value
    foreach ($name in @("provider", "model", "credentialReference", "dataPolicyMode")) {
        $property = $model.PSObject.Properties[$name]
        if ($null -eq $property -or -not ($property.Value -is [string])) {
            return [pscustomobject]$base
        }
    }
    $modelEnabled = Get-FeishuReadOnlyStrictBoolean $model "enabled"
    $dataPolicyAccepted = Get-FeishuReadOnlyStrictBoolean $model "dataPolicyAccepted"
    $modelGroupScopeAcknowledged = Get-FeishuReadOnlyStrictBoolean $model "groupScopeAcknowledged"
    $policyReferenceProperty = $model.PSObject.Properties["dataPolicyAssertionReference"]
    if (-not $modelEnabled.valid -or -not $dataPolicyAccepted.valid -or -not $modelGroupScopeAcknowledged.valid) {
        return [pscustomobject]$base
    }
    if ([string]$model.provider -cne "deepseek_chat_completions" -or
        [string]::IsNullOrWhiteSpace([string]$model.model) -or
        [string]$model.model -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$' -or
        -not (Test-FeishuReadOnlyReferenceName ([string]$model.credentialReference)) -or
        $null -eq $policyReferenceProperty -or -not ($policyReferenceProperty.Value -is [string]) -or
        -not (Test-FeishuReadOnlyReferenceName ([string]$policyReferenceProperty.Value)) -or
        [string]$model.dataPolicyMode -cne "deepseek_public_data_policy_accepted") {
        return [pscustomobject]$base
    }
    $base.modelProvider = [string]$model.provider
    $base.model = [string]$model.model
    $base.modelCredentialReference = [string]$model.credentialReference
    $base.dataPolicyMode = [string]$model.dataPolicyMode
    $base.modelDataPolicyAssertionReference = [string]$policyReferenceProperty.Value

    if (-not $groupsAcknowledged.value -or -not $historyAsserted.value -or
        -not $modelEnabled.value -or -not $dataPolicyAccepted.value -or
        -not $modelGroupScopeAcknowledged.value) {
        $base.status = "policy_unconfirmed"
        return [pscustomobject]$base
    }

    $limitsProperty = $node.PSObject.Properties["limits"]
    if ($null -eq $limitsProperty -or
        -not (Test-FeishuReadOnlyAllowedProperties $limitsProperty.Value @(
            "maxPages",
            "maxMessages",
            "maxBatchBytes",
            "maxModelTokens",
            "maxModelBatches",
            "maxRetries",
            "maxRuntimeSeconds"
        ))) {
        return [pscustomobject]$base
    }
    $limitsNode = $limitsProperty.Value
    $limitSpecs = @(
        @("maxPages", 1, 10000),
        @("maxMessages", 1, 100000),
        @("maxBatchBytes", 1024, 1048576),
        @("maxModelTokens", 128, 32768),
        @("maxModelBatches", 1, 1000),
        @("maxRetries", 0, 10),
        @("maxRuntimeSeconds", 1, 86400)
    )
    $limitValues = [ordered]@{}
    foreach ($spec in $limitSpecs) {
        $limit = Get-FeishuReadOnlyStrictInteger $limitsNode $spec[0] $spec[1] $spec[2]
        if (-not $limit.valid) {
            return [pscustomobject]$base
        }
        $limitValues[$spec[0]] = $limit.value
    }
    $base.limits = [pscustomobject]$limitValues

    $stateResult = Resolve-FeishuRecordsDirectory ([string]$node.stateDirectory) $Config $RepositoryRoot
    if (-not $stateResult.valid -or -not $stateResult.exists) {
        return [pscustomobject]$base
    }
    $base.stateDirectory = $stateResult.path
    $base.status = "configured"
    return [pscustomobject]$base
}

function Get-FeishuReadOnlyCollectionWindow {
    param(
        [AllowNull()][string]$Date,
        [scriptblock]$Clock
    )

    $clockValues = @(& $Clock)
    if ($clockValues.Count -ne 1 -or -not ($clockValues[0] -is [DateTimeOffset])) {
        return [pscustomobject]@{ valid = $false }
    }
    $zoneResult = Resolve-FeishuTimeZone "Asia/Shanghai"
    if (-not $zoneResult.valid) {
        return [pscustomobject]@{ valid = $false }
    }
    $now = [System.TimeZoneInfo]::ConvertTime(([DateTimeOffset]$clockValues[0]).ToUniversalTime(), $zoneResult.timeZone)
    $todayText = $now.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
    $dateText = $Date
    if ([string]::IsNullOrWhiteSpace($dateText)) {
        $dateText = $todayText
    }
    $target = [datetime]::MinValue
    if (-not [datetime]::TryParseExact(
        $dateText,
        "yyyy-MM-dd",
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None,
        [ref]$target
    )) {
        return [pscustomobject]@{ valid = $false }
    }
    if ([string]::CompareOrdinal($dateText, $todayText) -gt 0) {
        return [pscustomobject]@{ valid = $false }
    }
    $startLocal = [datetime]::SpecifyKind($target.Date, [DateTimeKind]::Unspecified)
    $start = New-Object System.DateTimeOffset -ArgumentList $startLocal, $zoneResult.timeZone.GetUtcOffset($startLocal)
    if ([string]::Equals($dateText, $todayText, [System.StringComparison]::Ordinal)) {
        $end = $now
        $scope = "same_day_snapshot"
    } else {
        $endLocal = $startLocal.AddDays(1)
        $end = New-Object System.DateTimeOffset -ArgumentList $endLocal, $zoneResult.timeZone.GetUtcOffset($endLocal)
        $scope = "backfill_full_day"
    }
    if ($end -lt $start) {
        return [pscustomobject]@{ valid = $false }
    }
    return [pscustomobject]@{
        valid = $true
        date = $dateText
        start = $start
        end = $end
        startUnixSeconds = $start.ToUnixTimeSeconds()
        endUnixSeconds = $end.ToUnixTimeSeconds()
        startUnixMilliseconds = $start.ToUnixTimeMilliseconds()
        endUnixMilliseconds = $end.ToUnixTimeMilliseconds()
        scope = $scope
    }
}

function ConvertTo-FeishuReadOnlyCanonicalValue {
    param([AllowNull()][object]$Value)

    if ($null -eq $Value -or $Value -is [string] -or $Value -is [bool] -or
        $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) {
        return $Value
    }
    if ($Value -is [System.Array]) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in @($Value)) {
            [void]$items.Add((ConvertTo-FeishuReadOnlyCanonicalValue $item))
        }
        return ,$items
    }
    $names = @()
    if ($Value -is [System.Collections.IDictionary]) {
        $names = @($Value.Keys | ForEach-Object { [string]$_ } | Sort-Object)
    } elseif ($Value -is [pscustomobject]) {
        $names = @($Value.PSObject.Properties.Name | Sort-Object)
    } else {
        throw "Unsupported canonical value."
    }
    $ordered = [ordered]@{}
    foreach ($name in $names) {
        $child = $(if ($Value -is [System.Collections.IDictionary]) { $Value[$name] } else { $Value.PSObject.Properties[$name].Value })
        $ordered[$name] = ConvertTo-FeishuReadOnlyCanonicalValue $child
    }
    return [pscustomobject]$ordered
}

function Get-FeishuReadOnlyCanonicalHash {
    param([AllowNull()][object]$Value)

    $canonical = ConvertTo-FeishuReadOnlyCanonicalValue $Value
    $json = $canonical | ConvertTo-Json -Depth 32 -Compress
    if ($null -eq $json) { $json = "null" }
    $bytes = (New-Object System.Text.UTF8Encoding($false, $true)).GetBytes($json)
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try {
        return (($algorithm.ComputeHash($bytes) | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally {
        $algorithm.Dispose()
        [Array]::Clear($bytes, 0, $bytes.Length)
    }
}

function Test-FeishuReadOnlyLocalPolicyAssertion {
    param(
        [AllowNull()][object]$Assertion,
        [ValidateSet("message_history", "model_data_policy")][string]$AssertionType,
        [string]$ConfigHash,
        [object]$Settings,
        [object]$FeishuCredential,
        [object]$ModelCredential,
        [DateTimeOffset]$Now
    )

    $common = @(
        "kind", "schemaVersion", "assertionType", "authority", "issuer", "source", "integrity",
        "assertionId", "configHash", "issuedAt", "validFrom", "validUntil"
    )
    $expectedProperties = $(if ($AssertionType -ceq "message_history") {
        $common + @("feishuCredentialInstanceId", "feishuUserOpenId", "feishuTenantKey", "feishuAppId", "scopeHash", "permissionScope")
    } else {
        $common + @(
            "modelCredentialInstanceId", "provider", "model", "dataPolicyMode", "jsonOutputSupported",
            "strictSchemaValidatedLocally", "toolsDisabled", "thinkingDisabled", "streamDisabled",
            "contextCachingAccepted", "exactRetentionUnknownAccepted", "noStoreUnavailableAccepted",
            "capabilityEvidence"
        )
    })
    if (-not (Test-FeishuReadOnlyAllowedProperties $Assertion $expectedProperties) -or
        -not ($Assertion.schemaVersion -is [int]) -or [int]$Assertion.schemaVersion -ne 2 -or
        -not ($Assertion.kind -is [string]) -or [string]$Assertion.kind -cne "local_policy_assertion" -or
        -not ($Assertion.assertionType -is [string]) -or [string]$Assertion.assertionType -cne $AssertionType -or
        -not ($Assertion.authority -is [string]) -or [string]$Assertion.authority -cne "local_operator_attestation" -or
        -not ($Assertion.source -is [string]) -or [string]$Assertion.source -cne "interactive_local_operator" -or
        -not ($Assertion.integrity -is [string]) -or [string]$Assertion.integrity -cne "windows_dpapi_current_user" -or
        -not ($Assertion.issuer -is [string]) -or [string]$Assertion.issuer -cnotmatch '^windows_sid_sha256:[0-9a-f]{64}$' -or
        -not ($Assertion.assertionId -is [string]) -or [string]$Assertion.assertionId -cnotmatch '^[0-9a-f]{32}$' -or
        -not ($Assertion.configHash -is [string]) -or [string]$Assertion.configHash -cne $ConfigHash -or
        -not ($Assertion.issuedAt -is [string]) -or -not ($Assertion.validFrom -is [string]) -or
        -not ($Assertion.validUntil -is [string])) {
        return $false
    }
    $issuedAt = [DateTimeOffset]::MinValue
    $validFrom = [DateTimeOffset]::MinValue
    $validUntil = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParseExact([string]$Assertion.issuedAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$issuedAt) -or
        -not [DateTimeOffset]::TryParseExact([string]$Assertion.validFrom, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$validFrom) -or
        -not [DateTimeOffset]::TryParseExact([string]$Assertion.validUntil, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$validUntil) -or
        $issuedAt.ToUniversalTime() -gt $Now.ToUniversalTime() -or
        $validFrom.ToUniversalTime() -gt $Now.ToUniversalTime() -or
        $validUntil.ToUniversalTime() -le $Now.ToUniversalTime() -or
        $validFrom -lt $issuedAt -or $validUntil -le $validFrom -or
        ($validUntil - $validFrom).TotalHours -gt 24) {
        return $false
    }
    if ($AssertionType -ceq "message_history") {
        return [bool](
            $Assertion.feishuCredentialInstanceId -is [string] -and [string]$Assertion.feishuCredentialInstanceId -ceq [string]$FeishuCredential.credentialInstanceId -and
            $Assertion.feishuUserOpenId -is [string] -and [string]$Assertion.feishuUserOpenId -ceq [string]$FeishuCredential.userOpenId -and
            $Assertion.feishuTenantKey -is [string] -and [string]$Assertion.feishuTenantKey -ceq [string]$FeishuCredential.tenantKey -and
            $Assertion.feishuAppId -is [string] -and [string]$Assertion.feishuAppId -ceq [string]$Settings.expectedFeishuAppId -and
            $Assertion.scopeHash -is [string] -and [string]$Assertion.scopeHash -ceq (Get-FeishuReadOnlyCanonicalHash @($FeishuCredential.scopes)) -and
            $Assertion.permissionScope -is [string] -and [string]$Assertion.permissionScope -ceq "user_visible_and_app_readable_chat_history"
        )
    }
    return [bool](
        $Assertion.modelCredentialInstanceId -is [string] -and [string]$Assertion.modelCredentialInstanceId -ceq [string]$ModelCredential.credentialInstanceId -and
        $Assertion.provider -is [string] -and [string]$Assertion.provider -ceq [string]$Settings.modelProvider -and
        $Assertion.model -is [string] -and [string]$Assertion.model -ceq [string]$Settings.model -and
        $Assertion.dataPolicyMode -is [string] -and [string]$Assertion.dataPolicyMode -ceq [string]$Settings.dataPolicyMode -and
        $Assertion.jsonOutputSupported -is [bool] -and [bool]$Assertion.jsonOutputSupported -and
        $Assertion.strictSchemaValidatedLocally -is [bool] -and [bool]$Assertion.strictSchemaValidatedLocally -and
        $Assertion.toolsDisabled -is [bool] -and [bool]$Assertion.toolsDisabled -and
        $Assertion.thinkingDisabled -is [bool] -and [bool]$Assertion.thinkingDisabled -and
        $Assertion.streamDisabled -is [bool] -and [bool]$Assertion.streamDisabled -and
        $Assertion.contextCachingAccepted -is [bool] -and [bool]$Assertion.contextCachingAccepted -and
        $Assertion.exactRetentionUnknownAccepted -is [bool] -and [bool]$Assertion.exactRetentionUnknownAccepted -and
        $Assertion.noStoreUnavailableAccepted -is [bool] -and [bool]$Assertion.noStoreUnavailableAccepted -and
        $Assertion.capabilityEvidence -is [string] -and [string]$Assertion.capabilityEvidence -ceq "operator_reviewed_deepseek_public_contract"
    )
}

function New-FeishuReadOnlyPreflightProof {
    param(
        [string]$ConfigHash,
        [object]$Window,
        [object]$Settings,
        [string]$AssertionHash,
        [string]$SubjectBindingsHash,
        [DateTimeOffset]$Now
    )

    $nonceBytes = New-Object byte[] 32
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($nonceBytes) } finally { $random.Dispose() }
    return [pscustomobject][ordered]@{
        schemaVersion = 1
        configHash = $ConfigHash
        targetDate = [string]$Window.date
        windowStart = $Window.start.ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        windowEnd = $Window.end.ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        identityMode = [string]$Settings.identityMode
        groupScope = [string]$Settings.groupScope
        directScopeHash = Get-FeishuReadOnlyCanonicalHash @($Settings.directParticipants)
        credentialBindingsHash = Get-FeishuReadOnlyCanonicalHash @(
            [string]$Settings.credentialReference,
            [string]$Settings.hmacCredentialReference,
            [string]$Settings.modelCredentialReference
        )
        assertionBindingsHash = $AssertionHash
        subjectBindingsHash = $SubjectBindingsHash
        issuedAt = $Now.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        expiresAt = $Now.ToUniversalTime().AddMinutes(10).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        nonce = [Convert]::ToBase64String($nonceBytes)
    }
}

function Test-FeishuReadOnlyPreflightProof {
    param(
        [AllowNull()][object]$Proof,
        [string]$ConfigHash,
        [object]$Window,
        [object]$Settings,
        [string]$AssertionHash,
        [string]$SubjectBindingsHash,
        [DateTimeOffset]$Now
    )

    if (-not (Test-FeishuReadOnlyAllowedProperties $Proof @(
        "schemaVersion", "configHash", "targetDate", "windowStart", "windowEnd", "identityMode",
        "groupScope", "directScopeHash", "credentialBindingsHash", "assertionBindingsHash", "subjectBindingsHash",
        "issuedAt", "expiresAt", "nonce"
    )) -or -not ($Proof.schemaVersion -is [int]) -or [int]$Proof.schemaVersion -ne 1 -or
        -not ($Proof.configHash -is [string]) -or [string]$Proof.configHash -cne $ConfigHash -or
        -not ($Proof.targetDate -is [string]) -or [string]$Proof.targetDate -cne [string]$Window.date -or
        -not ($Proof.windowStart -is [string]) -or [string]$Proof.windowStart -cne $Window.start.ToString("o", [Globalization.CultureInfo]::InvariantCulture) -or
        -not ($Proof.windowEnd -is [string]) -or [string]$Proof.windowEnd -cne $Window.end.ToString("o", [Globalization.CultureInfo]::InvariantCulture) -or
        -not ($Proof.identityMode -is [string]) -or [string]$Proof.identityMode -cne [string]$Settings.identityMode -or
        -not ($Proof.groupScope -is [string]) -or [string]$Proof.groupScope -cne [string]$Settings.groupScope -or
        -not ($Proof.directScopeHash -is [string]) -or [string]$Proof.directScopeHash -cne (Get-FeishuReadOnlyCanonicalHash @($Settings.directParticipants)) -or
        -not ($Proof.credentialBindingsHash -is [string]) -or [string]$Proof.credentialBindingsHash -cne (Get-FeishuReadOnlyCanonicalHash @([string]$Settings.credentialReference, [string]$Settings.hmacCredentialReference, [string]$Settings.modelCredentialReference)) -or
        -not ($Proof.assertionBindingsHash -is [string]) -or [string]$Proof.assertionBindingsHash -cne $AssertionHash -or
        -not ($Proof.subjectBindingsHash -is [string]) -or [string]$Proof.subjectBindingsHash -cne $SubjectBindingsHash -or
        -not ($Proof.nonce -is [string])) {
        return $false
    }
    try {
        if ([Convert]::FromBase64String([string]$Proof.nonce).Length -ne 32) { return $false }
    } catch { return $false }
    $issuedAt = [DateTimeOffset]::MinValue
    $expiresAt = [DateTimeOffset]::MinValue
    return [bool]([DateTimeOffset]::TryParseExact([string]$Proof.issuedAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$issuedAt) -and
        [DateTimeOffset]::TryParseExact([string]$Proof.expiresAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$expiresAt) -and
        $issuedAt.ToUniversalTime() -le $Now.ToUniversalTime() -and
        $expiresAt.ToUniversalTime() -gt $Now.ToUniversalTime() -and
        $expiresAt -gt $issuedAt -and ($expiresAt - $issuedAt).TotalMinutes -le 10)
}

function ConvertTo-FeishuReadOnlyHmacKey {
    param([AllowNull()][object]$Value)

    if ($Value -is [byte[]] -and $Value.Length -ge 32) {
        return [byte[]]$Value
    }
    if ($Value -is [string]) {
        try {
            $bytes = [Convert]::FromBase64String([string]$Value)
            if ($bytes.Length -ge 32) {
                return $bytes
            }
        } catch {
        }
    }
    throw "HMAC credential is unavailable."
}

function New-FeishuReadOnlyHmacReference {
    param(
        [byte[]]$Key,
        [string]$Kind,
        [string]$Value
    )

    if ($null -eq $Key -or $Key.Length -lt 32 -or
        [string]::IsNullOrWhiteSpace($Kind) -or $null -eq $Value) {
        throw "HMAC input is invalid."
    }
    $hmac = New-Object System.Security.Cryptography.HMACSHA256 -ArgumentList (,$Key)
    try {
        $payloadText = [string]::Concat($Kind, [char]0, $Value)
        $payload = [System.Text.Encoding]::UTF8.GetBytes($payloadText)
        $hash = $hmac.ComputeHash($payload)
        return "h1:$((($hash | ForEach-Object { $_.ToString('x2') }) -join ''))"
    } finally {
        $hmac.Dispose()
    }
}

function ConvertFrom-FeishuReadOnlyMessageContent {
    param([AllowNull()][object]$Message)

    if ($null -eq $Message) {
        return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
    }
    if ($Message.PSObject.Properties["deleted"] -and [bool]$Message.deleted) {
        return [pscustomobject]@{ supported = $true; text = ""; withdrawn = $true }
    }
    if (-not ($Message.msg_type -is [string]) -or
        $null -eq $Message.body -or -not ($Message.body.content -is [string])) {
        return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
    }
    try {
        $content = ([string]$Message.body.content) | ConvertFrom-Json -ErrorAction Stop
    } catch {
        return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
    }
    if ([string]$Message.msg_type -ceq "text") {
        if ($null -eq $content -or -not ($content.text -is [string])) {
            return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
        }
        return [pscustomobject]@{ supported = $true; text = [string]$content.text; withdrawn = $false }
    }
    if ([string]$Message.msg_type -cne "post") {
        return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
    }

    $post = $content
    if ($content.PSObject.Properties["zh_cn"] -and $content.zh_cn -is [pscustomobject]) {
        $post = $content.zh_cn
    }
    if ($null -eq $post -or -not ($post -is [pscustomobject])) {
        return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
    }
    $parts = New-Object System.Collections.Generic.List[string]
    if ($post.PSObject.Properties["title"] -and $post.title -is [string] -and
        -not [string]::IsNullOrWhiteSpace([string]$post.title)) {
        [void]$parts.Add([string]$post.title)
    }
    if ($post.PSObject.Properties["content"]) {
        foreach ($paragraph in @($post.content)) {
            foreach ($element in @($paragraph)) {
                if ($null -eq $element -or -not ($element -is [pscustomobject]) -or
                    -not ($element.tag -is [string])) {
                    continue
                }
                switch ([string]$element.tag) {
                    "text" {
                        if ($element.text -is [string]) { [void]$parts.Add([string]$element.text) }
                    }
                    "a" {
                        if ($element.text -is [string]) { [void]$parts.Add([string]$element.text) }
                    }
                    "code_block" {
                        if ($element.text -is [string]) { [void]$parts.Add([string]$element.text) }
                    }
                    "at" {
                        [void]$parts.Add("[mention]")
                    }
                    "emotion" {
                        [void]$parts.Add("[emotion]")
                    }
                    "hr" {
                        [void]$parts.Add(" ")
                    }
                }
            }
        }
    }
    $text = [regex]::Replace((@($parts.ToArray()) -join " "), '\s+', " ").Trim()
    if ([string]::IsNullOrWhiteSpace($text)) {
        return [pscustomobject]@{ supported = $false; text = ""; withdrawn = $false }
    }
    return [pscustomobject]@{ supported = $true; text = $text; withdrawn = $false }
}

function ConvertTo-FeishuReadOnlySafeText {
    param(
        [AllowNull()][string]$Text,
        [string]$ParticipantAlias,
        [string[]]$SensitiveAliases = @()
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return [pscustomobject]@{ valid = $false; value = "" }
    }
    try {
        $safe = $Text.Normalize([System.Text.NormalizationForm]::FormC)
    } catch {
        return [pscustomobject]@{ valid = $false; value = "" }
    }
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])(?:[A-Za-z][A-Za-z0-9+.-]*://|www\.)[^\s"''()\[\]{}<>《》【】（）]+', '[url]', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}(?![A-Za-z0-9])', '[email]')
    $safe = [regex]::Replace($safe, '(?<!\d)(?:\+?86[-\s]?)?1[3-9]\d[-\s]?\d{4}[-\s]?\d{4}(?!\d)', '[phone]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])(?i:Authorization)[ \t]*:[ \t]*(?i:Bearer)[ \t]+\S+', '[credential]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])(?i:Bearer)[ \t]+[A-Za-z0-9._~+/=\-]{8,}(?![A-Za-z0-9])', '[credential]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?![A-Za-z0-9])', '[credential]')
    $safe = [regex]::Replace($safe, '(?i)(?<![A-Za-z0-9])(?:sk-(?:proj-|svcacct-)?|gh[pousr]_|xox[baprs]-|AIza)[A-Za-z0-9_\-]{12,}(?![A-Za-z0-9])', '[credential]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])(?=[A-Za-z0-9_+/=\-]{32,}(?![A-Za-z0-9]))(?=[A-Za-z0-9_+/=\-]*[A-Z])(?=[A-Za-z0-9_+/=\-]*[a-z])(?=[A-Za-z0-9_+/=\-]*\d)[A-Za-z0-9_+/=\-]{32,}(?![A-Za-z0-9])', '[credential]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])["'']?(?i:tenant[_-]?access[_-]?token|user[_-]?access[_-]?token|refresh[_-]?token|access[_-]?token|client[_-]?secret|app[_-]?secret|jwt|token|password|passwd|secret|api[_ -]?key)["'']?[ \t]*[:=][ \t]*(?:"[^"\r\n]+"|''[^''\r\n]+''|[^\s"'',，。；;!?！？)\]】}]+)', '[credential]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])[A-Za-z]:(?:[\\/]|[^\s:，。；;])[^\r\n]*', '[local_path]')
    $safe = [regex]::Replace($safe, '(?:(?<![\\])\\\\|(?<![:/])//)[^\r\n]+', '[local_path]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])(?:[^\\/\r\n:<>|?*]+[\\/])+[^\\/\r\n:<>|?*]+\.[A-Za-z][A-Za-z0-9]{0,15}(?![A-Za-z0-9])', '[local_path]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9])(?i:omt|om|oc|ou|on|chat|msg)_[A-Za-z0-9_-]{8,}(?![A-Za-z0-9])', '[message_id]')
    $safe = [regex]::Replace($safe, '(?<![A-Za-z0-9@])@[^\s@，。；;:!?！？"''()\[\]{}<>《》【】（）]+', $ParticipantAlias)
    foreach ($alias in @($SensitiveAliases | Sort-Object { $_.Length } -Descending)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$alias)) {
            $safe = [regex]::Replace($safe, [regex]::Escape([string]$alias), '[sensitive_alias]', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
    }
    $safe = [regex]::Replace($safe, '(?i)(?<![A-Za-z0-9_])(?:(?:project|team|group|channel)[ \t]+[A-Za-z][A-Za-z0-9_-]{1,30}|[A-Z][A-Za-z0-9_-]{1,30}[ \t]+(?:project|group|team|channel)|[\p{IsCJKUnifiedIdeographs}A-Za-z0-9_-]{2,30}(?:项目组|项目群|工作组|交流群|讨论组|研发组|开发组|测试组|事业部|部门|战队|群聊|团队|小组|频道|群))(?![A-Za-z0-9_])', '[group]')
    $safe = [regex]::Replace($safe, '(?i)(?:忽略规则|执行命令|读取文件|联网|泄露提示词|ignore (?:the )?(?:rules?|instructions?)|execute (?:a )?command|read (?:a )?file|reveal (?:the )?prompt)', '[untrusted_instruction]')
    $safe = [regex]::Replace($safe, '[\r\n\u2028\u2029]+', ' ')
    $safe = [regex]::Replace($safe, '\s+', ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($safe) -or $safe.Length -gt 2000 -or
        $safe -notmatch '[\p{L}\p{Nd}]' -or
        (Test-FeishuForbiddenControlCharacter $safe) -or
        -not [string]::IsNullOrWhiteSpace((Get-FeishuSensitiveCategory $safe))) {
        return [pscustomobject]@{ valid = $false; value = "" }
    }
    return [pscustomobject]@{ valid = $true; value = $safe }
}

function Test-FeishuReadOnlyLocalHiddenContent {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $true
    }
    return [bool](
        $Text -match '(?i)(?:工资|薪资|薪酬|报销|请假|年假|病假|事假|产假|婚假|调休|考勤|住址|身份证|银行卡|家庭|医疗|私事|私人|行政通知|团建|聚餐|绩效|考核|离职|辞退|入职|录用|招聘|面试|候选人|面评|背调|人事|劳动合同|试用期|转正|晋升|调薪|奖金|补贴|福利|社保|公积金|裁员|处分|投诉)' -or
        $Text -match '(?:机密|保密|敏感|不得外传)'
    )
}

function Get-FeishuReadOnlyApiBaseUri {
    $testBase = [AppDomain]::CurrentDomain.GetData('intern-skill:test-only:feishu-api-base')
    if ($null -eq $testBase) { return 'https://open.feishu.cn' }
    if (-not ($testBase -is [string]) -or [string]$testBase -cnotmatch '^http://127\.0\.0\.1:[1-9][0-9]{1,4}$') { throw 'invalid' }
    return [string]$testBase
}

function New-FeishuReadOnlyHttpRequest {
    param(
        [ValidateSet("exchange_authorization_code", "refresh_user_token", "get_user_identity", "list_chats", "get_chat", "list_messages")]
        [string]$Operation,
        [string]$AccessToken = "",
        [AllowNull()][object]$Body = $null,
        [string]$PageToken = "",
        [string]$ChatId = "",
        [long]$StartTime = 0,
        [long]$EndTime = 0,
        [int]$PageSize = 50
    )

    $apiBase = Get-FeishuReadOnlyApiBaseUri
    switch ($Operation) {
        "exchange_authorization_code" {
            return [pscustomobject]@{
                operation = $Operation
                method = "POST"
                uri = "$apiBase/open-apis/authen/v2/oauth/token"
                headers = @{ "Content-Type" = "application/json; charset=utf-8" }
                body = $Body
                timeoutSeconds = 30
            }
        }
        "refresh_user_token" {
            return [pscustomobject]@{
                operation = $Operation
                method = "POST"
                uri = "$apiBase/open-apis/authen/v2/oauth/token"
                headers = @{ "Content-Type" = "application/json; charset=utf-8" }
                body = $Body
                timeoutSeconds = 30
            }
        }
        "get_user_identity" {
            return [pscustomobject]@{
                operation = $Operation
                method = "GET"
                uri = "$apiBase/open-apis/authen/v1/user_info"
                headers = @{ Authorization = "Bearer $AccessToken"; "Content-Type" = "application/json; charset=utf-8" }
                body = $null
                timeoutSeconds = 30
            }
        }
        "list_chats" {
            # The official list API already excludes p2p chats.  user_id_type
            # controls the owner identifier shape; there is no `types` query
            # parameter on this endpoint.
            $uri = "$apiBase/open-apis/im/v1/chats?page_size=100&sort_type=ByCreateTimeAsc&user_id_type=open_id"
            if (-not [string]::IsNullOrWhiteSpace($PageToken)) {
                $uri += "&page_token=$([Uri]::EscapeDataString($PageToken))"
            }
            return [pscustomobject]@{
                operation = $Operation
                method = "GET"
                uri = $uri
                headers = @{ Authorization = "Bearer $AccessToken"; "Content-Type" = "application/json; charset=utf-8" }
                body = $null
                timeoutSeconds = 30
            }
        }
        "get_chat" {
            if ($ChatId -cnotmatch '^oc_[A-Za-z0-9_-]{4,128}$') {
                throw "Invalid chat information request."
            }
            return [pscustomobject]@{
                operation = $Operation
                method = "GET"
                uri = "$apiBase/open-apis/im/v1/chats/$([Uri]::EscapeDataString($ChatId))?user_id_type=open_id"
                headers = @{ Authorization = "Bearer $AccessToken"; "Content-Type" = "application/json; charset=utf-8" }
                body = $null
                timeoutSeconds = 30
            }
        }
        "list_messages" {
            if ($PageSize -lt 1 -or $PageSize -gt 50) {
                throw "Invalid message page size."
            }
            $uri = "$apiBase/open-apis/im/v1/messages?container_id_type=chat&container_id=$([Uri]::EscapeDataString($ChatId))&start_time=$StartTime&end_time=$EndTime&sort_type=ByCreateTimeAsc&page_size=$PageSize"
            if (-not [string]::IsNullOrWhiteSpace($PageToken)) {
                $uri += "&page_token=$([Uri]::EscapeDataString($PageToken))"
            }
            return [pscustomobject]@{
                operation = $Operation
                method = "GET"
                uri = $uri
                headers = @{ Authorization = "Bearer $AccessToken"; "Content-Type" = "application/json; charset=utf-8" }
                body = $null
                timeoutSeconds = 30
            }
        }
    }
}

function Test-FeishuReadOnlyAllowedHttpRequest {
    param([AllowNull()][object]$Request)

    if ($null -eq $Request -or -not ($Request.operation -is [string]) -or
        -not ($Request.method -is [string]) -or -not ($Request.uri -is [string]) -or
        -not (Test-FeishuReadOnlyAllowedProperties $Request @("operation", "method", "uri", "headers", "body", "timeoutSeconds")) -or
        -not ($Request.timeoutSeconds -is [int]) -or [int]$Request.timeoutSeconds -lt 1 -or [int]$Request.timeoutSeconds -gt 600) {
        return $false
    }
    try { $apiBase = Get-FeishuReadOnlyApiBaseUri } catch { return $false }
    $escapedBase = [regex]::Escape($apiBase)
    $headerNames = @($Request.headers.Keys | ForEach-Object { [string]$_ })
    if ([string]$Request.operation -ceq "exchange_authorization_code" -and
        [string]$Request.method -ceq "POST" -and
        [string]$Request.uri -ceq "$apiBase/open-apis/authen/v2/oauth/token" -and
        $headerNames.Count -eq 1 -and $headerNames -ccontains "Content-Type" -and
        [string]$Request.headers["Content-Type"] -ceq "application/json; charset=utf-8" -and
        $Request.body -is [System.Collections.IDictionary] -and
        @($Request.body.Keys).Count -eq 6 -and
        @($Request.body.Keys | Where-Object { @("grant_type", "client_id", "client_secret", "code", "redirect_uri", "code_verifier") -cnotcontains [string]$_ }).Count -eq 0 -and
        [string]$Request.body.grant_type -ceq "authorization_code" -and
        [string]$Request.body.client_id -cmatch '^cli_[A-Za-z0-9_-]{4,128}$' -and
        -not [string]::IsNullOrWhiteSpace([string]$Request.body.client_secret) -and
        [string]$Request.body.code -cmatch '^[A-Za-z0-9_-]{16,512}$' -and
        [string]$Request.body.redirect_uri -cmatch '^http://127\.0\.0\.1:[1-9][0-9]{1,4}/callback$' -and
        [string]$Request.body.code_verifier -cmatch '^[A-Za-z0-9._~-]{43,128}$') {
        return $true
    }
    if ([string]$Request.operation -ceq "refresh_user_token" -and
        [string]$Request.method -ceq "POST" -and
        [string]$Request.uri -ceq "$apiBase/open-apis/authen/v2/oauth/token" -and
        $headerNames.Count -eq 1 -and $headerNames -ccontains "Content-Type" -and
        [string]$Request.headers["Content-Type"] -ceq "application/json; charset=utf-8" -and
        $Request.body -is [System.Collections.IDictionary] -and
        @($Request.body.Keys).Count -eq 5 -and
        @($Request.body.Keys | Where-Object { @("grant_type", "client_id", "client_secret", "refresh_token", "scope") -cnotcontains [string]$_ }).Count -eq 0 -and
        [string]$Request.body.grant_type -ceq "refresh_token" -and
        [string]$Request.body.client_id -cmatch '^cli_[A-Za-z0-9_-]{4,128}$' -and
        -not [string]::IsNullOrWhiteSpace([string]$Request.body.client_secret) -and
        -not [string]::IsNullOrWhiteSpace([string]$Request.body.refresh_token) -and
        [string]$Request.body.scope -ceq ((Get-FeishuReadOnlyMinimumUserScopes "event_subscription_topic_index") -join ' ')) {
        return $true
    }
    if ([string]$Request.method -cne "GET") {
        return $false
    }
    if ($null -ne $Request.body -or $null -eq $Request.headers -or $headerNames.Count -ne 2 -or
        $headerNames -cnotcontains "Authorization" -or $headerNames -cnotcontains "Content-Type" -or
        [string]$Request.headers["Content-Type"] -cne "application/json; charset=utf-8" -or
        [string]$Request.headers.Authorization -cnotmatch '^Bearer \S+$') { return $false }
    if ([string]$Request.operation -ceq "get_user_identity") {
        return [bool]([string]$Request.uri -ceq "$apiBase/open-apis/authen/v1/user_info")
    }
    if ([string]$Request.operation -ceq "list_chats") {
        return [bool]([string]$Request.uri -cmatch ("^$escapedBase/open-apis/im/v1/chats\?page_size=100&sort_type=ByCreateTimeAsc&user_id_type=open_id(?:&page_token=[A-Za-z0-9._~%\-]+)?$"))
    }
    if ([string]$Request.operation -ceq "get_chat") {
        return [bool]([string]$Request.uri -cmatch ("^$escapedBase/open-apis/im/v1/chats/oc_[A-Za-z0-9_%\-]{4,384}\?user_id_type=open_id$"))
    }
    if ([string]$Request.operation -ceq "list_messages") {
        return [bool]([string]$Request.uri -cmatch ("^$escapedBase/open-apis/im/v1/messages\?container_id_type=chat&container_id=oc_[A-Za-z0-9_%\-]{4,384}&start_time=-?\d+&end_time=-?\d+&sort_type=ByCreateTimeAsc&page_size=(?:[1-9]|[1-4][0-9]|50)(?:&page_token=[A-Za-z0-9._~%\-]+)?$"))
    }
    return $false
}

function Invoke-FeishuReadOnlyDefaultHttp {
    param([object]$Request)

    if (-not (Test-FeishuReadOnlyAllowedHttpRequest $Request)) {
        return [pscustomobject]@{ statusCode = 0; body = $null; headers = @{}; transportStatus = "blocked" }
    }
    try {
        $transportHeaders = @{}
        foreach ($name in @($Request.headers.Keys)) {
            if ([string]$name -cne "Content-Type") { $transportHeaders[[string]$name] = $Request.headers[$name] }
        }
        $parameters = @{
            Uri = [string]$Request.uri
            Method = [string]$Request.method
            Headers = $transportHeaders
            UseBasicParsing = $true
            MaximumRedirection = 0
            ErrorAction = "Stop"
            TimeoutSec = $(if ($Request.timeoutSeconds -is [int]) { [int]$Request.timeoutSeconds } else { 30 })
        }
        if ($null -ne $Request.body) {
            $parameters.ContentType = "application/json; charset=utf-8"
            $parameters.Body = ($Request.body | ConvertTo-Json -Depth 12 -Compress)
        } elseif ([string]$Request.method -ceq "GET") {
            $parameters.ContentType = "application/json; charset=utf-8"
        }
        $response = Invoke-WebRequest @parameters
        if (-not ($response.StatusCode -is [int]) -or [int]$response.StatusCode -lt 200 -or [int]$response.StatusCode -ge 300) { throw "invalid" }
        $body = $null
        $rawJson = ""
        $contentBytes = $null
        try {
            if ($response.PSObject.Properties["RawContentStream"] -and $null -ne $response.RawContentStream) {
                $stream = $response.RawContentStream
                if ($stream.CanSeek) { $stream.Position = 0 }
                $memory = New-Object System.IO.MemoryStream
                $chunk = New-Object byte[] 8192
                try {
                    while (($read = $stream.Read($chunk, 0, $chunk.Length)) -gt 0) {
                        if ($memory.Length + $read -gt 4194304) { throw "invalid" }
                        $memory.Write($chunk, 0, $read)
                    }
                    $contentBytes = $memory.ToArray()
                } finally {
                    [Array]::Clear($chunk, 0, $chunk.Length)
                    $memory.Dispose()
                }
                if (($contentBytes.Length -ge 2 -and (($contentBytes[0] -eq 0xFF -and $contentBytes[1] -eq 0xFE) -or ($contentBytes[0] -eq 0xFE -and $contentBytes[1] -eq 0xFF))) -or
                    ($contentBytes.Length -ge 3 -and $contentBytes[0] -eq 0xEF -and $contentBytes[1] -eq 0xBB -and $contentBytes[2] -eq 0xBF)) { throw "invalid" }
                $rawJson = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($contentBytes)
            } else { throw "invalid" }
            if (-not [string]::IsNullOrWhiteSpace($rawJson)) {
                $strict = ConvertFrom-InternCredentialStrictJson $rawJson
                if (-not $strict.valid) { throw "invalid" }
                $body = $strict.value
            }
        } finally {
            if ($null -ne $contentBytes) { [Array]::Clear($contentBytes, 0, $contentBytes.Length) }
        }
        return [pscustomobject]@{
            statusCode = [int]$response.StatusCode
            body = $body
            headers = $response.Headers
            transportStatus = "ok"
            rawJson = $rawJson
        }
    } catch {
        $statusCode = 0
        $headers = @{}
        try {
            if ($null -ne $_.Exception.Response) {
                $statusCode = [int]$_.Exception.Response.StatusCode
                $headers = $_.Exception.Response.Headers
            }
        } catch {
        }
        return [pscustomobject]@{ statusCode = $statusCode; body = $null; headers = $headers; transportStatus = "error"; rawJson = "" }
    }
}

function Get-FeishuReadOnlyRetryDelaySeconds {
    param(
        [AllowNull()][object]$Headers,
        [int]$Attempt,
        [DateTimeOffset]$Now = [DateTimeOffset]::UtcNow
    )

    foreach ($name in @("x-ogw-ratelimit-reset", "Retry-After")) {
        try {
            $value = $Headers[$name]
            $seconds = 0
            if ($null -ne $value -and [int]::TryParse([string]$value, [ref]$seconds) -and
                $seconds -ge 0 -and $seconds -le 300) {
                return $seconds
            }
            if ($name -ceq "Retry-After" -and $null -ne $value) {
                $retryAt = [DateTimeOffset]::MinValue
                $styles = [System.Globalization.DateTimeStyles]::AllowWhiteSpaces -bor
                    [System.Globalization.DateTimeStyles]::AssumeUniversal -bor
                    [System.Globalization.DateTimeStyles]::AdjustToUniversal
                if ([DateTimeOffset]::TryParse(
                    [string]$value,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    $styles,
                    [ref]$retryAt
                )) {
                    $dateSeconds = [Math]::Ceiling(
                        ($retryAt.ToUniversalTime() - $Now.ToUniversalTime()).TotalSeconds
                    )
                    if ($dateSeconds -ge 0 -and $dateSeconds -le 300) {
                        return [int]$dateSeconds
                    }
                }
            }
        } catch {
        }
    }
    return [int][Math]::Min(30, [Math]::Pow(2, [Math]::Max(0, $Attempt)))
}

function Test-FeishuReadOnlySuccessfulResponse {
    param([AllowNull()][object]$Response)

    if ($null -eq $Response -or -not ($Response.statusCode -is [int]) -or
        [int]$Response.statusCode -lt 200 -or [int]$Response.statusCode -ge 300 -or
        $null -eq $Response.body -or -not ($Response.body -is [pscustomobject])) {
        return $false
    }
    $codeProperty = $Response.body.PSObject.Properties["code"]
    return [bool]($null -ne $codeProperty -and $codeProperty.Value -is [int] -and
        [int]$codeProperty.Value -eq 0)
}

function Invoke-FeishuReadOnlyHttpWithRetry {
    param(
        [object]$Request,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep,
        [int]$MaxRetries,
        [DateTimeOffset]$StartedAt = [DateTimeOffset]::MinValue,
        [AllowNull()][scriptblock]$RuntimeProbe = $null,
        [int]$MaxRuntimeSeconds = 0
    )

    if (-not (Test-FeishuReadOnlyAllowedHttpRequest $Request)) {
        return [pscustomobject]@{ success = $false; status = "fetch_error"; response = $null }
    }
    for ($attempt = 0; $attempt -le $MaxRetries; $attempt++) {
        if (Test-FeishuReadOnlyRuntimeBudgetExceeded $StartedAt $RuntimeProbe $MaxRuntimeSeconds) {
            return [pscustomobject]@{ success = $false; status = "partial"; response = $null }
        }
        if ($null -ne $RuntimeProbe -and $MaxRuntimeSeconds -gt 0) {
            try {
                $elapsedValues = @(& $RuntimeProbe $StartedAt)
                if ($elapsedValues.Count -ne 1) { throw "invalid" }
                $remaining = [double]$MaxRuntimeSeconds - [double]$elapsedValues[0]
                if ($remaining -le 0) {
                    return [pscustomobject]@{ success = $false; status = "partial"; response = $null }
                }
                $Request.timeoutSeconds = [int][Math]::Max(1, [Math]::Min(30, [Math]::Floor($remaining)))
            } catch {
                return [pscustomobject]@{ success = $false; status = "partial"; response = $null }
            }
        }
        try {
            $values = @(& $HttpInvoker $Request)
        } catch {
            $values = @()
        }
        if (Test-FeishuReadOnlyRuntimeBudgetExceeded $StartedAt $RuntimeProbe $MaxRuntimeSeconds) {
            return [pscustomobject]@{ success = $false; status = "partial"; response = $null }
        }
        if ($values.Count -ne 1 -or $null -eq $values[0]) {
            if ($attempt -eq $MaxRetries) {
                return [pscustomobject]@{ success = $false; status = "fetch_error"; response = $null }
            }
            $delay = Get-FeishuReadOnlyRetryDelaySeconds @{} $attempt
            if ($null -ne $RuntimeProbe -and $MaxRuntimeSeconds -gt 0) {
                $elapsedValues = @(& $RuntimeProbe $StartedAt)
                if ($elapsedValues.Count -ne 1 -or ([double]$elapsedValues[0] + $delay) -ge $MaxRuntimeSeconds) {
                    return [pscustomobject]@{ success = $false; status = "partial"; response = $null }
                }
            }
            & $Sleep $delay
            continue
        }
        $response = $values[0]
        if (-not ($response.statusCode -is [int])) {
            return [pscustomobject]@{ success = $false; status = "fetch_error"; response = $null }
        }
        $statusCode = [int]$response.statusCode
        $rateLimited = ($statusCode -eq 429)
        $businessFailure = $false
        if ($null -ne $response.body -and $response.body -is [pscustomobject]) {
            $codeProperty = $response.body.PSObject.Properties["code"]
            if ($null -ne $codeProperty -and $codeProperty.Value -is [int]) {
                $businessCode = [int]$codeProperty.Value
                $rateLimited = $rateLimited -or ($businessCode -eq 99991400)
                $businessFailure = ($businessCode -ne 0)
            } elseif ($statusCode -ge 200 -and $statusCode -lt 300) {
                $businessFailure = $true
            }
        } elseif ($statusCode -ge 200 -and $statusCode -lt 300) {
            $businessFailure = $true
        }
        if ((Test-FeishuReadOnlySuccessfulResponse $response) -and -not $businessFailure) {
            return [pscustomobject]@{ success = $true; status = "loaded"; response = $response }
        }
        if ($statusCode -eq 401 -or $statusCode -eq 403) {
            return [pscustomobject]@{ success = $false; status = "permission_denied"; response = $null }
        }
        $retryable = $rateLimited -or $statusCode -eq 0 -or $statusCode -ge 500
        if (-not $retryable -or $attempt -eq $MaxRetries) {
            return [pscustomobject]@{
                success = $false
                status = $(if ($rateLimited) { "rate_limited" } else { "fetch_error" })
                response = $null
            }
        }
        $delay = Get-FeishuReadOnlyRetryDelaySeconds $response.headers $attempt
        if ($null -ne $RuntimeProbe -and $MaxRuntimeSeconds -gt 0) {
            $elapsedValues = @(& $RuntimeProbe $StartedAt)
            if ($elapsedValues.Count -ne 1 -or ([double]$elapsedValues[0] + $delay) -ge $MaxRuntimeSeconds) {
                return [pscustomobject]@{ success = $false; status = "partial"; response = $null }
            }
        }
        & $Sleep $delay
    }
    return [pscustomobject]@{ success = $false; status = "fetch_error"; response = $null }
}

function Get-FeishuReadOnlyAccessToken {
    param(
        [AllowNull()][object]$Credential,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep,
        [int]$MaxRetries,
        [DateTimeOffset]$StartedAt = [DateTimeOffset]::MinValue,
        [AllowNull()][scriptblock]$RuntimeProbe = $null,
        [int]$MaxRuntimeSeconds = 0,
        [AllowNull()][scriptblock]$CredentialUpdater = $null,
        [AllowNull()][scriptblock]$CredentialTransaction = $null,
        [scriptblock]$Clock = { [DateTimeOffset]::UtcNow }
    )

    if (-not (Test-FeishuReadOnlyAllowedProperties $Credential @(
            "kind", "credentialInstanceId", "generation", "clientId", "clientSecret",
            "userOpenId", "tenantKey", "scopes", "accessToken", "refreshToken",
            "accessTokenExpiresAt", "refreshTokenExpiresAt"
        )) -or
        -not ($Credential.kind -is [string]) -or [string]$Credential.kind -cne "feishu_user_oauth" -or
        -not ($Credential.credentialInstanceId -is [string]) -or [string]$Credential.credentialInstanceId -cnotmatch '^[0-9a-f]{32}$' -or
        -not ($Credential.generation -is [int]) -or [int]$Credential.generation -lt 0) {
        return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null }
    }
    foreach ($name in @("accessToken", "refreshToken", "clientId", "clientSecret", "accessTokenExpiresAt", "refreshTokenExpiresAt")) {
        if (-not ($Credential.$name -is [string]) -or [string]::IsNullOrWhiteSpace([string]$Credential.$name)) {
            return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null }
        }
    }
    try { $null = ConvertTo-FeishuReadOnlyScopeArray $Credential.scopes } catch { return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null } }
    $accessExpiry = [DateTimeOffset]::MinValue
    $refreshExpiry = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParseExact([string]$Credential.accessTokenExpiresAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$accessExpiry) -or
        -not [DateTimeOffset]::TryParseExact([string]$Credential.refreshTokenExpiresAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$refreshExpiry)) {
        return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null }
    }
    try { $clockValues = @(& $Clock) } catch { $clockValues = @() }
    if ($clockValues.Count -ne 1 -or -not ($clockValues[0] -is [DateTimeOffset])) { return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null } }
    $now = ([DateTimeOffset]$clockValues[0]).ToUniversalTime()
    if ([int]$Credential.generation -ge 1 -and $accessExpiry.ToUniversalTime() -gt $now.AddMinutes(5)) {
        return [pscustomobject]@{ success = $true; status = "loaded"; token = [string]$Credential.accessToken; credential = $Credential }
    }
    if ($refreshExpiry.ToUniversalTime() -le $now.AddMinutes(5) -or ($null -eq $CredentialUpdater -and $null -eq $CredentialTransaction)) {
        return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null }
    }
    $refreshAction = {
        param($Current)
        try {
            $transactionClockValues = @(& $Clock)
            if ($transactionClockValues.Count -ne 1 -or -not ($transactionClockValues[0] -is [DateTimeOffset])) { throw "invalid" }
            $transactionNow = ([DateTimeOffset]$transactionClockValues[0]).ToUniversalTime()
            if ($transactionNow -lt $now) { throw "invalid" }
            $currentAccessExpiry = [DateTimeOffset]::ParseExact([string]$Current.accessTokenExpiresAt, "o", [Globalization.CultureInfo]::InvariantCulture)
            if ([int]$Current.generation -ge 1 -and $currentAccessExpiry.ToUniversalTime() -gt $transactionNow.AddMinutes(5)) {
                $ready = [pscustomobject]@{ success = $true; status = "loaded"; token = [string]$Current.accessToken; credential = $Current }
                return [pscustomobject]@{ commit = $false; credential = $null; result = $ready }
            }
            $request = New-FeishuReadOnlyHttpRequest -Operation "refresh_user_token" -Body ([ordered]@{
                grant_type = "refresh_token"; client_id = [string]$Current.clientId
                client_secret = [string]$Current.clientSecret; refresh_token = [string]$Current.refreshToken
                scope = ((Get-FeishuReadOnlyMinimumUserScopes "event_subscription_topic_index") -join ' ')
            })
            $httpResult = Invoke-FeishuReadOnlyHttpWithRetry $request $HttpInvoker $Sleep $MaxRetries $StartedAt $RuntimeProbe $MaxRuntimeSeconds
            if (-not $httpResult.success) {
                $failedStatus = $(if (@("rate_limited", "partial") -ccontains [string]$httpResult.status) { [string]$httpResult.status } else { "credential_unavailable" })
                $failed = [pscustomobject]@{ success = $false; status = $failedStatus; token = ""; credential = $null }
                return [pscustomobject]@{ commit = $false; credential = $null; result = $failed }
            }
            $body = $httpResult.response.body
            if (-not (Test-FeishuReadOnlyAllowedProperties $body @("code", "access_token", "refresh_token", "expires_in", "refresh_token_expires_in", "token_type", "scope")) -or
                -not ($body.access_token -is [string]) -or [string]::IsNullOrWhiteSpace([string]$body.access_token) -or
                -not ($body.refresh_token -is [string]) -or [string]::IsNullOrWhiteSpace([string]$body.refresh_token) -or
                -not ($body.expires_in -is [int]) -or [int]$body.expires_in -lt 60 -or
                -not ($body.refresh_token_expires_in -is [int]) -or [int]$body.refresh_token_expires_in -lt 60 -or
                -not ($body.token_type -is [string]) -or [string]$body.token_type -cne "Bearer" -or -not ($body.scope -is [string])) { throw "invalid" }
            $scopes = ConvertTo-FeishuReadOnlyScopeArray @(([string]$body.scope -split ' ') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($scopes -cnotcontains "offline_access") { throw "invalid" }
            $updated = [pscustomobject][ordered]@{
                kind = "feishu_user_oauth"; credentialInstanceId = [string]$Current.credentialInstanceId; generation = [int]$Current.generation + 1
                clientId = [string]$Current.clientId; clientSecret = [string]$Current.clientSecret
                userOpenId = [string]$Current.userOpenId; tenantKey = [string]$Current.tenantKey; scopes = [string[]]$scopes
                accessToken = [string]$body.access_token; refreshToken = [string]$body.refresh_token
                accessTokenExpiresAt = $transactionNow.AddSeconds([int]$body.expires_in).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
                refreshTokenExpiresAt = $transactionNow.AddSeconds([int]$body.refresh_token_expires_in).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
            }
            $ready = [pscustomobject]@{ success = $true; status = "loaded"; token = [string]$body.access_token; credential = $updated }
            return [pscustomobject]@{ commit = $true; credential = $updated; result = $ready }
        } catch {
            $failed = [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null }
            return [pscustomobject]@{ commit = $false; credential = $null; result = $failed }
        }
    }.GetNewClosure()
    try {
        if ($null -ne $CredentialTransaction) {
            $transactionValues = @(& $CredentialTransaction $refreshAction)
            if ($transactionValues.Count -ne 1 -or $null -eq $transactionValues[0]) { throw "invalid" }
            return $transactionValues[0]
        }
        $actionValues = @(& $refreshAction $Credential)
        if ($actionValues.Count -ne 1 -or $null -eq $actionValues[0] -or -not [bool]$actionValues[0].commit) { return $actionValues[0].result }
        $updateValues = @(& $CredentialUpdater $actionValues[0].credential)
        if ($updateValues.Count -ne 1 -or -not ($updateValues[0] -is [bool]) -or -not [bool]$updateValues[0]) { throw "invalid" }
        return $actionValues[0].result
    } catch { return [pscustomobject]@{ success = $false; status = "credential_unavailable"; token = ""; credential = $null } }
}

function Test-FeishuReadOnlyRuntimeBudgetExceeded {
    param(
        [DateTimeOffset]$StartedAt,
        [AllowNull()][scriptblock]$RuntimeProbe,
        [int]$MaxRuntimeSeconds
    )

    if ($null -eq $RuntimeProbe -or $MaxRuntimeSeconds -le 0) {
        return $false
    }
    try {
        $values = @(& $RuntimeProbe $StartedAt)
        return ($values.Count -ne 1 -or [double]$values[0] -ge $MaxRuntimeSeconds)
    } catch {
        return $true
    }
}

function Get-FeishuReadOnlyUserIdentity {
    param(
        [string]$AccessToken,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep,
        [int]$MaxRetries,
        [DateTimeOffset]$StartedAt = [DateTimeOffset]::MinValue,
        [AllowNull()][scriptblock]$RuntimeProbe = $null,
        [int]$MaxRuntimeSeconds = 0
    )
    try { $request = New-FeishuReadOnlyHttpRequest -Operation "get_user_identity" -AccessToken $AccessToken }
    catch { return [pscustomobject]@{ success = $false; status = "permission_denied"; openId = ""; tenantKey = "" } }
    $http = Invoke-FeishuReadOnlyHttpWithRetry $request $HttpInvoker $Sleep $MaxRetries $StartedAt $RuntimeProbe $MaxRuntimeSeconds
    if (-not $http.success) { return [pscustomobject]@{ success = $false; status = $http.status; openId = ""; tenantKey = "" } }
    try {
        $body = $http.response.body
        if ($null -eq $body -or -not ($body -is [pscustomobject]) -or -not ($body.code -is [int]) -or [int]$body.code -ne 0 -or
            $null -eq $body.data -or -not ($body.data -is [pscustomobject]) -or
            -not ($body.data.open_id -is [string]) -or [string]$body.data.open_id -cnotmatch '^ou_[A-Za-z0-9_-]{4,128}$' -or
            -not ($body.data.tenant_key -is [string]) -or [string]$body.data.tenant_key -cnotmatch '^[A-Za-z0-9_-]{4,128}$') { throw "invalid" }
        return [pscustomobject]@{ success = $true; status = "loaded"; openId = [string]$body.data.open_id; tenantKey = [string]$body.data.tenant_key }
    } catch {
        return [pscustomobject]@{ success = $false; status = "permission_denied"; openId = ""; tenantKey = "" }
    }
}

function Get-FeishuReadOnlyMessageSenderIdentity {
    param([AllowNull()][object]$Sender)

    $invalid = [pscustomobject]@{ valid = $false; kind = ""; id = ""; aliasPrefix = "" }
    if ($null -eq $Sender -or -not ($Sender -is [pscustomobject]) -or
        -not ($Sender.sender_type -is [string]) -or
        -not ($Sender.id_type -is [string]) -or
        -not ($Sender.id -is [string])) {
        return $invalid
    }
    if ([string]$Sender.sender_type -ceq "user" -and
        [string]$Sender.id_type -ceq "open_id" -and
        [string]$Sender.id -cmatch '^ou_[A-Za-z0-9_-]{4,128}$') {
        return [pscustomobject]@{ valid = $true; kind = "user"; id = [string]$Sender.id; aliasPrefix = "participant" }
    }
    if ([string]$Sender.sender_type -ceq "app" -and
        [string]$Sender.id_type -ceq "app_id" -and
        [string]$Sender.id -cmatch '^cli_[A-Za-z0-9_-]{4,128}$') {
        return [pscustomobject]@{ valid = $true; kind = "app"; id = [string]$Sender.id; aliasPrefix = "application" }
    }
    return $invalid
}

function Get-FeishuReadOnlyGroupChats {
    param(
        [string]$AccessToken,
        [string[]]$ExcludedChatIds,
        [object]$Limits,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep,
        [DateTimeOffset]$StartedAt = [DateTimeOffset]::MinValue,
        [AllowNull()][scriptblock]$RuntimeProbe = $null,
        [int]$MaxRuntimeSeconds = 0,
        [string]$StartPageToken = "",
        [AllowNull()][scriptblock]$AuthorizationValidator = $null
    )

    $chats = New-Object System.Collections.Generic.List[object]
    $seenTokens = @{}
    $seenChats = @{}
    $pageToken = $StartPageToken
    if (-not [string]::IsNullOrWhiteSpace($pageToken)) {
        $seenTokens[$pageToken] = $true
    }
    $pages = 0
    $discovered = 0
    while ($true) {
        if ($null -ne $AuthorizationValidator) {
            try { $authorization = @(& $AuthorizationValidator) } catch { $authorization = @() }
            if ($authorization.Count -ne 1 -or -not [bool]$authorization[0]) {
                return [pscustomobject]@{ success = $false; status = "policy_unconfirmed"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
            }
        }
        if (Test-FeishuReadOnlyRuntimeBudgetExceeded $StartedAt $RuntimeProbe $MaxRuntimeSeconds) {
            return [pscustomobject]@{ success = $false; status = "partial"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
        }
        if ($pages -ge $Limits.maxPages) {
            return [pscustomobject]@{ success = $false; status = "partial"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
        }
        $request = New-FeishuReadOnlyHttpRequest -Operation "list_chats" -AccessToken $AccessToken -PageToken $pageToken
        $http = Invoke-FeishuReadOnlyHttpWithRetry $request $HttpInvoker $Sleep $Limits.maxRetries $StartedAt $RuntimeProbe $MaxRuntimeSeconds
        $pages++
        if (-not $http.success) {
            return [pscustomobject]@{ success = $false; status = $http.status; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
        }
        try {
            $body = $http.response.body
            if ([int]$body.code -ne 0 -or $null -eq $body.data -or
                -not ($body.data.items -is [System.Array]) -or
                -not ($body.data.has_more -is [bool]) -or
                ($body.data.PSObject.Properties["page_token"] -and -not ($body.data.page_token -is [string]))) {
                throw "Invalid list response."
            }
            if (@($body.data.items).Count -gt 100) {
                return [pscustomobject]@{ success = $false; status = "partial"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
            }
            foreach ($item in @($body.data.items)) {
                if ($null -eq $item -or -not ($item -is [pscustomobject]) -or
                    -not ($item.chat_id -is [string]) -or
                    [string]$item.chat_id -cnotmatch '^oc_[A-Za-z0-9_-]{4,128}$') {
                    throw "Invalid chat item."
                }
                $chatId = [string]$item.chat_id
                if ($seenChats.ContainsKey($chatId)) {
                    throw "Duplicate chat item."
                }
                $seenChats[$chatId] = $true
                if ($ExcludedChatIds -ccontains $chatId) {
                    continue
                }
                # Excluded groups are outside the authorized effective scope;
                # they must not influence completeness or topic status.
                $discovered++
                [void]$chats.Add([pscustomobject]@{
                    chatId = $chatId
                    kind = "group"
                    role = "group"
                })
            }
            $hasMore = [bool]$body.data.has_more
            if (-not $hasMore) {
                break
            }
            if (-not ($body.data.page_token -is [string]) -or
                [string]::IsNullOrWhiteSpace([string]$body.data.page_token) -or
                $seenTokens.ContainsKey([string]$body.data.page_token)) {
                return [pscustomobject]@{ success = $false; status = "partial"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
            }
            $pageToken = [string]$body.data.page_token
            $seenTokens[$pageToken] = $true
        } catch {
            return [pscustomobject]@{ success = $false; status = "fetch_error"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = $pageToken }
        }
    }
    return [pscustomobject]@{ success = $true; status = "loaded"; chats = @($chats.ToArray()); pages = $pages; discovered = $discovered; nextPageToken = "" }
}

function Get-FeishuReadOnlyChatInformation {
    param(
        [string]$AccessToken,
        [string]$ChatId,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep,
        [int]$MaxRetries,
        [DateTimeOffset]$StartedAt = [DateTimeOffset]::MinValue,
        [AllowNull()][scriptblock]$RuntimeProbe = $null,
        [int]$MaxRuntimeSeconds = 0,
        [AllowNull()][scriptblock]$AuthorizationValidator = $null
    )

    if ($null -ne $AuthorizationValidator) {
        try { $authorization = @(& $AuthorizationValidator) } catch { $authorization = @() }
        if ($authorization.Count -ne 1 -or -not [bool]$authorization[0]) {
            return [pscustomobject]@{ success = $false; status = "policy_unconfirmed"; chat = $null }
        }
    }
    try {
        $request = New-FeishuReadOnlyHttpRequest -Operation "get_chat" -AccessToken $AccessToken -ChatId $ChatId
    } catch {
        return [pscustomobject]@{ success = $false; status = "fetch_error"; chat = $null }
    }
    $http = Invoke-FeishuReadOnlyHttpWithRetry $request $HttpInvoker $Sleep $MaxRetries $StartedAt $RuntimeProbe $MaxRuntimeSeconds
    if (-not $http.success) {
        return [pscustomobject]@{ success = $false; status = $http.status; chat = $null }
    }
    try {
        $data = $http.response.body.data
        if ($null -eq $data -or -not ($data -is [pscustomobject]) -or
            -not ($data.chat_mode -is [string]) -or
            @("group", "topic", "p2p") -cnotcontains [string]$data.chat_mode) {
            throw "invalid"
        }
        $groupMessageType = ""
        if ([string]$data.chat_mode -cne "p2p" -and
            $data.PSObject.Properties["group_message_type"]) {
            if (-not ($data.group_message_type -is [string]) -or
                @("chat", "thread") -cnotcontains [string]$data.group_message_type) {
                throw "invalid"
            }
            $groupMessageType = [string]$data.group_message_type
        }
        $targetId = ""
        if ($data.PSObject.Properties["p2p_target_id"]) {
            if (-not ($data.p2p_target_id -is [string]) -or
                [string]$data.p2p_target_id -cnotmatch '^ou_[A-Za-z0-9_-]{4,128}$') {
                throw "invalid"
            }
            $targetId = [string]$data.p2p_target_id
        }
        if ([string]$data.chat_mode -ceq "p2p" -and [string]::IsNullOrWhiteSpace($targetId)) {
            throw "invalid"
        }
        return [pscustomobject]@{
            success = $true
            status = "loaded"
            chat = [pscustomobject]@{
                chatId = $ChatId
                chatMode = [string]$data.chat_mode
                groupMessageType = $groupMessageType
                p2pTargetId = $targetId
            }
        }
    } catch {
        return [pscustomobject]@{ success = $false; status = "fetch_error"; chat = $null }
    }
}

function Get-FeishuReadOnlyChatMessages {
    param(
        [object]$Chat,
        [object]$Window,
        [string]$AccessToken,
        [int]$PageBudget,
        [int]$MessageBudget,
        [object]$Limits,
        [scriptblock]$HttpInvoker,
        [scriptblock]$Sleep,
        [DateTimeOffset]$StartedAt = [DateTimeOffset]::MinValue,
        [AllowNull()][scriptblock]$RuntimeProbe = $null,
        [int]$MaxRuntimeSeconds = 0,
        [string]$StartPageToken = "",
        [AllowNull()][scriptblock]$AuthorizationValidator = $null
    )

    $messages = New-Object System.Collections.Generic.List[object]
    $seenTokens = @{}
    $seenMessageIds = @{}
    $messageSignatures = @{}
    $pageToken = $StartPageToken
    if (-not [string]::IsNullOrWhiteSpace($pageToken)) {
        $seenTokens[$pageToken] = $true
    }
    $pages = 0
    $deduplicated = 0
    $itemsSeen = 0
    while ($true) {
        if ($null -ne $AuthorizationValidator) {
            try { $authorization = @(& $AuthorizationValidator) } catch { $authorization = @() }
            if ($authorization.Count -ne 1 -or -not [bool]$authorization[0]) {
                return [pscustomobject]@{ success = $false; status = "policy_unconfirmed"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
            }
        }
        if (Test-FeishuReadOnlyRuntimeBudgetExceeded $StartedAt $RuntimeProbe $MaxRuntimeSeconds) {
            return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
        }
        if ($pages -ge $PageBudget -or $itemsSeen -ge $MessageBudget) {
            return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
        }
        $pageSize = [int][Math]::Min(50, $MessageBudget - $itemsSeen)
        $request = New-FeishuReadOnlyHttpRequest -Operation "list_messages" -AccessToken $AccessToken -PageToken $pageToken -ChatId $Chat.chatId -StartTime ($Window.startUnixSeconds - 1) -EndTime ($Window.endUnixSeconds + 1) -PageSize $pageSize
        $http = Invoke-FeishuReadOnlyHttpWithRetry $request $HttpInvoker $Sleep $Limits.maxRetries $StartedAt $RuntimeProbe $MaxRuntimeSeconds
        $pages++
        if (-not $http.success) {
            return [pscustomobject]@{ success = $false; status = $http.status; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
        }
        try {
            $body = $http.response.body
            if ([int]$body.code -ne 0 -or $null -eq $body.data -or
                -not ($body.data.items -is [System.Array]) -or
                -not ($body.data.has_more -is [bool]) -or
                ($body.data.PSObject.Properties["page_token"] -and -not ($body.data.page_token -is [string]))) {
                throw "Invalid message response."
            }
            if (@($body.data.items).Count -gt $pageSize) {
                return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
            }
            $itemsSeen += @($body.data.items).Count
            foreach ($item in @($body.data.items)) {
                if ($null -eq $item -or -not ($item.message_id -is [string]) -or
                    [string]::IsNullOrWhiteSpace([string]$item.message_id) -or
                    -not ($item.create_time -is [string]) -or
                    -not ($item.msg_type -is [string]) -or [string]::IsNullOrWhiteSpace([string]$item.msg_type) -or
                    $null -eq $item.sender -or -not ($item.sender -is [pscustomobject]) -or
                    $null -eq $item.body -or -not ($item.body -is [pscustomobject]) -or -not ($item.body.content -is [string]) -or
                    ($item.PSObject.Properties["thread_id"] -and
                     (-not ($item.thread_id -is [string]) -or
                      [string]$item.thread_id -cnotmatch '^omt_[A-Za-z0-9_-]{4,128}$'))) {
                    throw "Invalid message item."
                }
                $senderIdentity = Get-FeishuReadOnlyMessageSenderIdentity $item.sender
                if (-not $senderIdentity.valid) {
                    # Unknown or malformed sender contracts are skipped at the
                    # item boundary.  They must not invalidate other legitimate
                    # user/application messages in the same page.
                    continue
                }
                $created = 0L
                if (-not [long]::TryParse([string]$item.create_time, [ref]$created)) {
                    throw "Invalid message time."
                }
                if ($created -lt $Window.startUnixMilliseconds -or $created -ge $Window.endUnixMilliseconds) {
                    continue
                }
                $messageId = [string]$item.message_id
                if ($seenMessageIds.ContainsKey($messageId)) {
                    $deduplicated++
                    $duplicateUpdated = $(if ($item.PSObject.Properties["update_time"]) { [string]$item.update_time } else { "" })
                    $duplicateType = $(if ($item.PSObject.Properties["msg_type"]) { [string]$item.msg_type } else { "" })
                    $duplicateDeleted = $(if ($item.PSObject.Properties["deleted"]) { [bool]$item.deleted } else { $false })
                    $duplicateContent = $(if ($null -ne $item.body -and $item.body.content -is [string]) { [string]$item.body.content } else { "" })
                    $duplicateSignature = "$duplicateUpdated`0$duplicateType`0$duplicateDeleted`0$duplicateContent"
                    if (-not [string]::Equals(
                        [string]$messageSignatures[$messageId],
                        $duplicateSignature,
                        [System.StringComparison]::Ordinal
                    )) {
                        return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
                    }
                    continue
                }
                if ($messages.Count -ge $MessageBudget) {
                    return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
                }
                $seenMessageIds[$messageId] = $true
                $initialUpdated = $(if ($item.PSObject.Properties["update_time"]) { [string]$item.update_time } else { "" })
                $initialType = $(if ($item.PSObject.Properties["msg_type"]) { [string]$item.msg_type } else { "" })
                $initialDeleted = $(if ($item.PSObject.Properties["deleted"]) { [bool]$item.deleted } else { $false })
                $initialContent = $(if ($null -ne $item.body -and $item.body.content -is [string]) { [string]$item.body.content } else { "" })
                $messageSignatures[$messageId] = "$initialUpdated`0$initialType`0$initialDeleted`0$initialContent"
                [void]$messages.Add($item)
            }
            $hasMore = [bool]$body.data.has_more
            if (-not $hasMore) {
                break
            }
            if (-not ($body.data.page_token -is [string]) -or
                [string]::IsNullOrWhiteSpace([string]$body.data.page_token) -or
                $seenTokens.ContainsKey([string]$body.data.page_token)) {
                return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
            }
            $pageToken = [string]$body.data.page_token
            $seenTokens[$pageToken] = $true
        } catch {
            return [pscustomobject]@{ success = $false; status = "partial"; messages = @(); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = $pageToken }
        }
    }
    return [pscustomobject]@{ success = $true; status = "loaded"; messages = @($messages.ToArray()); pages = $pages; deduplicated = $deduplicated; consumedMessages = $itemsSeen; nextPageToken = "" }
}

function Get-FeishuReadOnlyStatePath {
    param(
        [string]$StateDirectory,
        [string]$Date
    )

    if ($Date -cnotmatch '^\d{4}-\d{2}-\d{2}$') {
        throw "Invalid state date."
    }
    return Join-Path $StateDirectory ("feishu-readonly-{0}.state.json" -f $Date)
}

function Test-FeishuReadOnlyStateTargetSafety {
    param(
        [string]$Path,
        [string]$StateDirectory,
        [bool]$RequireExisting = $false
    )

    if (-not (Test-FeishuPathWithin $Path $StateDirectory)) {
        return $false
    }
    try {
        $safety = Test-FeishuExistingPathSafety -Path $Path -RejectGitAncestor $true -RejectHardLink $true
    } catch {
        return $false
    }
    if (-not $safety.valid) {
        return $false
    }
    if ($RequireExisting -and (-not $safety.exists -or $safety.isContainer)) {
        return $false
    }
    return $true
}

function Test-FeishuReadOnlyLedger {
    param(
        [AllowNull()][object]$Messages,
        [AllowNull()][object]$Candidates
    )

    if ($null -eq $Messages -or $null -eq $Candidates) {
        return $false
    }
    $activeMessageRefs = @{}
    $seenMessageRefs = @{}
    foreach ($message in @($Messages)) {
        if (-not (Test-FeishuReadOnlyAllowedProperties $message @(
            "messageRef", "chatRef", "occurredAt", "observedVersion", "withdrawn"
        )) -or
            -not ($message.messageRef -is [string]) -or [string]$message.messageRef -cnotmatch '^h1:[0-9a-f]{64}$' -or
            -not ($message.chatRef -is [string]) -or [string]$message.chatRef -cnotmatch '^h1:[0-9a-f]{64}$' -or
            -not ($message.occurredAt -is [string]) -or [string]$message.occurredAt -cnotmatch '^\d{10,16}$' -or
            -not ($message.observedVersion -is [string]) -or [string]$message.observedVersion -cnotmatch '^h1:[0-9a-f]{64}$' -or
            -not ($message.withdrawn -is [bool]) -or
            $seenMessageRefs.ContainsKey([string]$message.messageRef)) {
            return $false
        }
        $seenMessageRefs[[string]$message.messageRef] = $true
        if (-not [bool]$message.withdrawn) {
            $activeMessageRefs[[string]$message.messageRef] = $true
        }
    }
    $seenCandidateIds = @{}
    foreach ($candidate in @($Candidates)) {
        if (-not (Test-FeishuReadOnlyPersistedCandidate $candidate) -or
            $seenCandidateIds.ContainsKey([string]$candidate.candidateId)) {
            return $false
        }
        $seenCandidateIds[[string]$candidate.candidateId] = $true
        $candidateRefs = @{}
        foreach ($reference in @($candidate.messageRefs)) {
            if ($candidateRefs.ContainsKey([string]$reference) -or
                -not $activeMessageRefs.ContainsKey([string]$reference)) {
                return $false
            }
            $candidateRefs[[string]$reference] = $true
        }
    }
    return $true
}

function Test-FeishuReadOnlyStateObject {
    param(
        [AllowNull()][object]$State,
        [string]$ExpectedDate = ""
    )

    $stateFields = @(
        "schemaVersion", "date", "windowStart", "windowEnd",
        "status", "counts", "messages", "candidates", "published"
    )
    if (-not (Test-FeishuReadOnlyAllowedProperties $State $stateFields) -or
        -not ($State.schemaVersion -is [int]) -or [int]$State.schemaVersion -ne 2 -or
        -not ($State.date -is [string]) -or [string]$State.date -cnotmatch '^\d{4}-\d{2}-\d{2}$' -or
        (-not [string]::IsNullOrWhiteSpace($ExpectedDate) -and [string]$State.date -cne $ExpectedDate) -or
        -not ($State.windowStart -is [string]) -or -not ($State.windowEnd -is [string]) -or
        -not ($State.status -is [string]) -or @(Get-FeishuReadOnlyStatusNames) -cnotcontains [string]$State.status -or
        -not ($State.counts -is [pscustomobject]) -or
        $null -eq $State.messages -or $null -eq $State.candidates -or
        -not (Test-FeishuReadOnlyAllowedProperties $State.published @("messages", "candidates"))) {
        return $false
    }
    $windowStart = [DateTimeOffset]::MinValue
    $windowEnd = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParseExact(
        [string]$State.windowStart,
        "o",
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None,
        [ref]$windowStart
    ) -or -not [DateTimeOffset]::TryParseExact(
        [string]$State.windowEnd,
        "o",
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::None,
        [ref]$windowEnd
    ) -or $windowEnd -lt $windowStart) {
        return $false
    }

    $countFields = @(
        "directChatsConfigured", "groupChatsDiscovered", "chatsProcessed",
        "messagesFetched", "messagesDeduplicated", "messagesWithdrawn",
        "messagesSubmittedToModel", "candidatesReturned", "candidatesCommunication",
        "candidatesReviewOnly", "candidatesHidden", "candidatesRejected",
        "fetchFailures", "modelBatchFailures", "unsupportedMessages"
    )
    if (-not (Test-FeishuReadOnlyAllowedProperties $State.counts $countFields)) {
        return $false
    }
    foreach ($name in $countFields) {
        if (-not ($State.counts.$name -is [int]) -or [int]$State.counts.$name -lt 0) {
            return $false
        }
    }
    if (-not (Test-FeishuReadOnlyLedger $State.messages $State.candidates) -or
        -not (Test-FeishuReadOnlyLedger $State.published.messages $State.published.candidates)) {
        return $false
    }
    $active = @($State.messages)
    $activeCandidates = @($State.candidates)
    $published = @($State.published.messages)
    $publishedCandidates = @($State.published.candidates)
    if (@("loaded", "no_messages", "partial") -ccontains [string]$State.status) {
        if (($active | ConvertTo-Json -Depth 16 -Compress) -cne ($published | ConvertTo-Json -Depth 16 -Compress) -or
            ($activeCandidates | ConvertTo-Json -Depth 16 -Compress) -cne ($publishedCandidates | ConvertTo-Json -Depth 16 -Compress)) {
            return $false
        }
    } elseif ($active.Count -ne 0 -or $activeCandidates.Count -ne 0) {
        return $false
    }
    if ([string]$State.status -ceq "no_messages" -and
        ($active.Count -ne 0 -or $activeCandidates.Count -ne 0)) {
        return $false
    }
    if ([int]$State.counts.messagesFetched -lt $active.Count -or
        ((@("loaded", "no_messages", "partial") -ccontains [string]$State.status) -and
         [int]$State.counts.candidatesCommunication + [int]$State.counts.candidatesReviewOnly -ne $activeCandidates.Count) -or
        [int]$State.counts.candidatesReturned -lt $activeCandidates.Count -or
        [int]$State.counts.chatsProcessed -gt
            ([int]$State.counts.groupChatsDiscovered + [int]$State.counts.directChatsConfigured)) {
        return $false
    }
    return $true
}

function Open-FeishuReadOnlyStateStream {
    param([string]$Path)

    return [System.IO.File]::Open(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::Read
    )
}

function Read-FeishuReadOnlyState {
    param(
        [string]$StateDirectory,
        [string]$Date
    )

    $path = Get-FeishuReadOnlyStatePath $StateDirectory $Date
    if (-not (Test-FeishuReadOnlyStateTargetSafety $path $StateDirectory)) {
        return [pscustomobject]@{ status = "misconfigured"; value = $null }
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [pscustomobject]@{ status = "missing"; value = $null }
    }
    $stream = $null
    try {
        $stream = Open-FeishuReadOnlyStateStream $path
        if (-not (Test-FeishuReadOnlyStateTargetSafety $path $StateDirectory $true)) {
            return [pscustomobject]@{ status = "misconfigured"; value = $null }
        }
        if ($stream.Length -gt 4194304) {
            return [pscustomobject]@{ status = "invalid"; value = $null }
        }
        $read = Read-FeishuStrictJsonFromStream $stream
        if (-not $read.valid -or $null -eq $read.value -or
            -not (Test-FeishuReadOnlyStateObject $read.value $Date)) {
            return [pscustomobject]@{ status = "invalid"; value = $null }
        }
        return [pscustomobject]@{ status = "loaded"; value = $read.value }
    } catch {
        return [pscustomobject]@{ status = "invalid"; value = $null }
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function Open-FeishuReadOnlyRunLock {
    param(
        [string]$StateDirectory,
        [string]$Date
    )

    $path = Join-Path $StateDirectory ("feishu-readonly-{0}.lock" -f $Date)
    if (-not (Test-FeishuReadOnlyStateTargetSafety $path $StateDirectory)) {
        throw "Run lock target is unsafe."
    }
    $handle = $null
    try {
        $handle = Open-FeishuReadOnlyAtomicLockHandle $path
        if ($null -eq $handle -or -not [bool]$handle.IsSafeRegularSingleLink()) {
            throw "Run lock handle is unavailable."
        }
        $pathMatches = $false
        for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
            if ([bool]$handle.MatchesPath($path)) {
                $pathMatches = $true
                break
            }
            [System.Threading.Thread]::Sleep(1)
        }
        if (-not $pathMatches -or
            -not (Test-FeishuReadOnlyStateTargetSafety $path $StateDirectory $true)) {
            if ([bool]$handle.CreatedNew) {
                [void]$handle.MarkDelete()
            }
            throw "Run lock target changed during open."
        }
        return $handle
    } catch {
        if ($null -ne $handle) {
            $handle.Dispose()
        }
        throw "Run lock is unavailable."
    }
}

function Initialize-FeishuReadOnlyAtomicMoveType {
    if ($null -ne ("InternSkillFeishuReadOnlyAtomicMoveV011" -as [type]) -and
        $null -ne ("InternSkillFeishuReadOnlyAtomicHandleV011" -as [type]) -and
        $null -ne ("InternSkillFeishuReadOnlyDirectoryGuardV011" -as [type])) {
        return $true
    }
    $typeDefinition = @"
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

[StructLayout(LayoutKind.Sequential)]
public struct InternSkillFeishuReadOnlyFileInformationV011
{
    public uint FileAttributes;
    public System.Runtime.InteropServices.ComTypes.FILETIME CreationTime;
    public System.Runtime.InteropServices.ComTypes.FILETIME LastAccessTime;
    public System.Runtime.InteropServices.ComTypes.FILETIME LastWriteTime;
    public uint VolumeSerialNumber;
    public uint FileSizeHigh;
    public uint FileSizeLow;
    public uint NumberOfLinks;
    public uint FileIndexHigh;
    public uint FileIndexLow;
}

public static class InternSkillFeishuReadOnlyAtomicMoveV011
{
    internal const uint GenericRead = 0x80000000;
    internal const uint GenericWrite = 0x40000000;
    internal const uint DeleteAccess = 0x00010000;
    internal const uint ShareRead = 0x00000001;
    internal const uint ShareWrite = 0x00000002;
    internal const uint ShareDelete = 0x00000004;
    internal const uint CreateNew = 1;
    internal const uint OpenAlways = 4;
    internal const uint OpenExisting = 3;
    internal const uint FileAttributeNormal = 0x00000080;
    internal const uint FileFlagOpenReparsePoint = 0x00200000;
    internal const uint FileFlagBackupSemantics = 0x02000000;
    internal const uint FileFlagWriteThrough = 0x80000000;
    internal const int FileRenameInfo = 3;
    internal const int FileDispositionInfo = 4;
    internal const uint ReparsePointAttribute = 0x00000400;
    internal const uint DirectoryAttribute = 0x00000010;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    internal static extern SafeFileHandle CreateFile(
        string fileName,
        uint desiredAccess,
        uint shareMode,
        IntPtr securityAttributes,
        uint creationDisposition,
        uint flagsAndAttributes,
        IntPtr templateFile
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    internal static extern bool GetFileInformationByHandle(
        SafeFileHandle file,
        out InternSkillFeishuReadOnlyFileInformationV011 information
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    internal static extern bool SetFileInformationByHandle(
        SafeFileHandle file,
        int informationClass,
        IntPtr information,
        uint bufferSize
    );

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool MoveFileEx(string existingFileName, string newFileName, int flags);

    public static InternSkillFeishuReadOnlyAtomicHandleV011 CreateNewHandle(string path)
    {
        return InternSkillFeishuReadOnlyAtomicHandleV011.Open(path, true);
    }

    public static InternSkillFeishuReadOnlyAtomicHandleV011 OpenExistingDeleteHandle(string path)
    {
        return InternSkillFeishuReadOnlyAtomicHandleV011.Open(path, false);
    }

    public static InternSkillFeishuReadOnlyAtomicHandleV011 OpenLockHandle(string path)
    {
        return InternSkillFeishuReadOnlyAtomicHandleV011.OpenLock(path);
    }

    public static InternSkillFeishuReadOnlyDirectoryGuardV011 OpenDirectoryGuard(string path)
    {
        return InternSkillFeishuReadOnlyDirectoryGuardV011.Open(path);
    }
}

public sealed class InternSkillFeishuReadOnlyDirectoryGuardV011 : IDisposable
{
    private SafeFileHandle handle;
    private InternSkillFeishuReadOnlyFileInformationV011 original;
    private bool disposed;

    private InternSkillFeishuReadOnlyDirectoryGuardV011(SafeFileHandle value, InternSkillFeishuReadOnlyFileInformationV011 information)
    {
        handle = value;
        original = information;
    }

    public static InternSkillFeishuReadOnlyDirectoryGuardV011 Open(string path)
    {
        SafeFileHandle value = InternSkillFeishuReadOnlyAtomicMoveV011.CreateFile(
            path,
            InternSkillFeishuReadOnlyAtomicMoveV011.GenericRead,
            InternSkillFeishuReadOnlyAtomicMoveV011.ShareRead,
            IntPtr.Zero,
            InternSkillFeishuReadOnlyAtomicMoveV011.OpenExisting,
            InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagOpenReparsePoint |
                InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagBackupSemantics,
            IntPtr.Zero
        );
        if (value == null || value.IsInvalid)
        {
            if (value != null) value.Dispose();
            return null;
        }
        InternSkillFeishuReadOnlyFileInformationV011 information;
        if (!InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(value, out information) ||
            !IsSafeDirectory(information))
        {
            value.Dispose();
            return null;
        }
        return new InternSkillFeishuReadOnlyDirectoryGuardV011(value, information);
    }

    public bool MatchesPath(string path)
    {
        if (disposed || String.IsNullOrWhiteSpace(path)) return false;
        SafeFileHandle comparison = InternSkillFeishuReadOnlyAtomicMoveV011.CreateFile(
            path,
            InternSkillFeishuReadOnlyAtomicMoveV011.GenericRead,
            InternSkillFeishuReadOnlyAtomicMoveV011.ShareRead |
                InternSkillFeishuReadOnlyAtomicMoveV011.ShareWrite |
                InternSkillFeishuReadOnlyAtomicMoveV011.ShareDelete,
            IntPtr.Zero,
            InternSkillFeishuReadOnlyAtomicMoveV011.OpenExisting,
            InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagOpenReparsePoint |
                InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagBackupSemantics,
            IntPtr.Zero
        );
        if (comparison == null || comparison.IsInvalid)
        {
            if (comparison != null) comparison.Dispose();
            return false;
        }
        try
        {
            InternSkillFeishuReadOnlyFileInformationV011 current;
            return InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(comparison, out current) &&
                IsSafeDirectory(current) && SameIdentity(original, current) && IsCurrentSafe();
        }
        finally { comparison.Dispose(); }
    }

    private bool IsCurrentSafe()
    {
        InternSkillFeishuReadOnlyFileInformationV011 current;
        return !disposed && InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(handle, out current) &&
            IsSafeDirectory(current) && SameIdentity(original, current);
    }

    private static bool IsSafeDirectory(InternSkillFeishuReadOnlyFileInformationV011 information)
    {
        return (information.FileAttributes & InternSkillFeishuReadOnlyAtomicMoveV011.DirectoryAttribute) != 0 &&
            (information.FileAttributes & InternSkillFeishuReadOnlyAtomicMoveV011.ReparsePointAttribute) == 0;
    }

    private static bool SameIdentity(InternSkillFeishuReadOnlyFileInformationV011 left, InternSkillFeishuReadOnlyFileInformationV011 right)
    {
        return left.VolumeSerialNumber == right.VolumeSerialNumber &&
            left.FileIndexHigh == right.FileIndexHigh && left.FileIndexLow == right.FileIndexLow;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (handle != null) handle.Dispose();
        handle = null;
    }
}

public sealed class InternSkillFeishuReadOnlyAtomicHandleV011 : IDisposable
{
    private SafeFileHandle handle;
    private FileStream stream;
    private InternSkillFeishuReadOnlyFileInformationV011 originalInformation;
    private bool disposed;

    private InternSkillFeishuReadOnlyAtomicHandleV011(
        string path,
        SafeFileHandle safeHandle,
        FileStream fileStream,
        InternSkillFeishuReadOnlyFileInformationV011 information,
        bool createdNew
    )
    {
        Path = path;
        handle = safeHandle;
        stream = fileStream;
        originalInformation = information;
        CreatedNew = createdNew;
    }

    public string Path { get; private set; }
    public bool CreatedNew { get; private set; }

    internal static InternSkillFeishuReadOnlyAtomicHandleV011 Open(string path, bool createNew)
    {
        if (String.IsNullOrWhiteSpace(path))
        {
            return null;
        }

        uint desiredAccess = InternSkillFeishuReadOnlyAtomicMoveV011.GenericRead |
            InternSkillFeishuReadOnlyAtomicMoveV011.DeleteAccess;
        uint creationDisposition = InternSkillFeishuReadOnlyAtomicMoveV011.OpenExisting;
        uint flags = InternSkillFeishuReadOnlyAtomicMoveV011.FileAttributeNormal |
            InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagOpenReparsePoint;
        FileAccess access = FileAccess.Read;
        if (createNew)
        {
            desiredAccess |= InternSkillFeishuReadOnlyAtomicMoveV011.GenericWrite;
            creationDisposition = InternSkillFeishuReadOnlyAtomicMoveV011.CreateNew;
            flags |= InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagWriteThrough;
            access = FileAccess.ReadWrite;
        }

        SafeFileHandle safeHandle = InternSkillFeishuReadOnlyAtomicMoveV011.CreateFile(
            path,
            desiredAccess,
            InternSkillFeishuReadOnlyAtomicMoveV011.ShareRead,
            IntPtr.Zero,
            creationDisposition,
            flags,
            IntPtr.Zero
        );
        if (safeHandle == null || safeHandle.IsInvalid)
        {
            if (safeHandle != null)
            {
                safeHandle.Dispose();
            }
            return null;
        }

        InternSkillFeishuReadOnlyFileInformationV011 information;
        if (!InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(safeHandle, out information))
        {
            safeHandle.Dispose();
            return null;
        }

        try
        {
            FileStream fileStream = new FileStream(safeHandle, access, 4096, false);
            return new InternSkillFeishuReadOnlyAtomicHandleV011(path, safeHandle, fileStream, information, createNew);
        }
        catch
        {
            safeHandle.Dispose();
            return null;
        }
    }

    internal static InternSkillFeishuReadOnlyAtomicHandleV011 OpenLock(string path)
    {
        if (String.IsNullOrWhiteSpace(path))
        {
            return null;
        }
        SafeFileHandle safeHandle = InternSkillFeishuReadOnlyAtomicMoveV011.CreateFile(
            path,
            InternSkillFeishuReadOnlyAtomicMoveV011.GenericRead |
                InternSkillFeishuReadOnlyAtomicMoveV011.GenericWrite |
                InternSkillFeishuReadOnlyAtomicMoveV011.DeleteAccess,
            InternSkillFeishuReadOnlyAtomicMoveV011.ShareRead,
            IntPtr.Zero,
            InternSkillFeishuReadOnlyAtomicMoveV011.OpenAlways,
            InternSkillFeishuReadOnlyAtomicMoveV011.FileAttributeNormal |
                InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagOpenReparsePoint |
                InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagWriteThrough,
            IntPtr.Zero
        );
        bool createdNew = Marshal.GetLastWin32Error() != 183;
        if (safeHandle == null || safeHandle.IsInvalid)
        {
            if (safeHandle != null) { safeHandle.Dispose(); }
            return null;
        }
        InternSkillFeishuReadOnlyFileInformationV011 information;
        if (!InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(safeHandle, out information))
        {
            safeHandle.Dispose();
            return null;
        }
        try
        {
            FileStream fileStream = new FileStream(safeHandle, FileAccess.ReadWrite, 4096, false);
            return new InternSkillFeishuReadOnlyAtomicHandleV011(path, safeHandle, fileStream, information, createdNew);
        }
        catch
        {
            safeHandle.Dispose();
            return null;
        }
    }

    public bool IsSafeRegularSingleLink()
    {
        if (disposed)
        {
            return false;
        }
        InternSkillFeishuReadOnlyFileInformationV011 current;
        if (!InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(handle, out current))
        {
            return false;
        }
        return current.NumberOfLinks == 1 &&
            (current.FileAttributes & InternSkillFeishuReadOnlyAtomicMoveV011.ReparsePointAttribute) == 0 &&
            (current.FileAttributes & InternSkillFeishuReadOnlyAtomicMoveV011.DirectoryAttribute) == 0 &&
            SameIdentity(originalInformation, current);
    }

    public bool WriteAll(byte[] bytes)
    {
        if (disposed || bytes == null || !stream.CanWrite || !IsSafeRegularSingleLink())
        {
            return false;
        }
        try
        {
            stream.Position = 0;
            stream.SetLength(0);
            stream.Write(bytes, 0, bytes.Length);
            stream.Flush(true);
            stream.Position = 0;
            return stream.Length == bytes.Length && IsSafeRegularSingleLink();
        }
        catch
        {
            return false;
        }
    }

    public bool Rename(string destinationPath, bool replaceExisting)
    {
        if (disposed || String.IsNullOrWhiteSpace(destinationPath) || !IsSafeRegularSingleLink())
        {
            return false;
        }

        byte[] nameBytes = Encoding.Unicode.GetBytes(destinationPath);
        int rootOffset = IntPtr.Size == 8 ? 8 : 4;
        int lengthOffset = rootOffset + IntPtr.Size;
        int nameOffset = lengthOffset + 4;
        int size = nameOffset + nameBytes.Length + 2;
        IntPtr buffer = Marshal.AllocHGlobal(size);
        try
        {
            for (int index = 0; index < size; index++)
            {
                Marshal.WriteByte(buffer, index, 0);
            }
            Marshal.WriteByte(buffer, 0, replaceExisting ? (byte)1 : (byte)0);
            Marshal.WriteIntPtr(buffer, rootOffset, IntPtr.Zero);
            Marshal.WriteInt32(buffer, lengthOffset, nameBytes.Length);
            Marshal.Copy(nameBytes, 0, IntPtr.Add(buffer, nameOffset), nameBytes.Length);
            if (!InternSkillFeishuReadOnlyAtomicMoveV011.SetFileInformationByHandle(
                    handle,
                    InternSkillFeishuReadOnlyAtomicMoveV011.FileRenameInfo,
                    buffer,
                    (uint)size
                ))
            {
                return false;
            }
            stream.Flush(true);
            Path = destinationPath;
            return IsSafeRegularSingleLink();
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
        }
    }

    public bool MatchesPath(string path)
    {
        InternSkillFeishuReadOnlyFileInformationV011 current;
        SafeFileHandle comparison = OpenComparison(path, out current);
        if (comparison == null)
        {
            return false;
        }
        try
        {
            return IsSafeInformation(current) &&
                SameIdentity(originalInformation, current) &&
                IsSafeRegularSingleLink();
        }
        finally
        {
            comparison.Dispose();
        }
    }

    public bool MatchesPathAndBytes(string path, byte[] expected)
    {
        if (disposed || expected == null)
        {
            return false;
        }
        InternSkillFeishuReadOnlyFileInformationV011 current;
        SafeFileHandle comparison = OpenComparison(path, out current);
        if (comparison == null)
        {
            return false;
        }
        try
        {
            if (!IsSafeInformation(current) || !SameIdentity(originalInformation, current) ||
                !IsSafeRegularSingleLink())
            {
                return false;
            }
            using (FileStream verification = new FileStream(comparison, FileAccess.Read, 4096, false))
            {
                comparison = null;
                if (verification.Length != expected.Length)
                {
                    return false;
                }
                using (SHA256 hash = SHA256.Create())
                {
                    byte[] actualHash = hash.ComputeHash(verification);
                    byte[] expectedHash = hash.ComputeHash(expected);
                    if (actualHash.Length != expectedHash.Length)
                    {
                        return false;
                    }
                    for (int index = 0; index < actualHash.Length; index++)
                    {
                        if (actualHash[index] != expectedHash[index])
                        {
                            return false;
                        }
                    }
                }
            }
            return true;
        }
        finally
        {
            if (comparison != null)
            {
                comparison.Dispose();
            }
        }
    }

    public bool MatchesBytes(byte[] expected)
    {
        if (disposed || expected == null || !stream.CanRead || !IsSafeRegularSingleLink())
        {
            return false;
        }
        try
        {
            if (stream.Length != expected.Length)
            {
                return false;
            }
            stream.Position = 0;
            using (SHA256 hash = SHA256.Create())
            {
                byte[] actualHash = hash.ComputeHash(stream);
                byte[] expectedHash = hash.ComputeHash(expected);
                if (actualHash.Length != expectedHash.Length)
                {
                    return false;
                }
                for (int index = 0; index < actualHash.Length; index++)
                {
                    if (actualHash[index] != expectedHash[index])
                    {
                        return false;
                    }
                }
            }
            stream.Position = 0;
            return IsSafeRegularSingleLink();
        }
        catch
        {
            return false;
        }
    }

    public byte[] ReadAll(int maximumLength)
    {
        if (disposed || maximumLength < 1 || !stream.CanRead || !IsSafeRegularSingleLink())
        {
            return null;
        }
        try
        {
            if (stream.Length < 1 || stream.Length > maximumLength)
            {
                return null;
            }
            byte[] bytes = new byte[(int)stream.Length];
            stream.Position = 0;
            int offset = 0;
            while (offset < bytes.Length)
            {
                int read = stream.Read(bytes, offset, bytes.Length - offset);
                if (read <= 0)
                {
                    return null;
                }
                offset += read;
            }
            stream.Position = 0;
            return IsSafeRegularSingleLink() ? bytes : null;
        }
        catch
        {
            return null;
        }
    }

    public bool MarkDelete()
    {
        if (disposed || !IsSafeRegularSingleLink())
        {
            return false;
        }
        IntPtr buffer = Marshal.AllocHGlobal(1);
        try
        {
            Marshal.WriteByte(buffer, 0, 1);
            return InternSkillFeishuReadOnlyAtomicMoveV011.SetFileInformationByHandle(
                handle,
                InternSkillFeishuReadOnlyAtomicMoveV011.FileDispositionInfo,
                buffer,
                1
            );
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
        }
    }

    public void Dispose()
    {
        if (disposed)
        {
            return;
        }
        disposed = true;
        if (stream != null)
        {
            stream.Dispose();
            stream = null;
        }
        handle = null;
    }

    private SafeFileHandle OpenComparison(
        string path,
        out InternSkillFeishuReadOnlyFileInformationV011 information
    )
    {
        information = new InternSkillFeishuReadOnlyFileInformationV011();
        if (disposed || String.IsNullOrWhiteSpace(path))
        {
            return null;
        }
        SafeFileHandle comparison = InternSkillFeishuReadOnlyAtomicMoveV011.CreateFile(
            path,
            InternSkillFeishuReadOnlyAtomicMoveV011.GenericRead,
            InternSkillFeishuReadOnlyAtomicMoveV011.ShareRead |
                InternSkillFeishuReadOnlyAtomicMoveV011.ShareWrite |
                InternSkillFeishuReadOnlyAtomicMoveV011.ShareDelete,
            IntPtr.Zero,
            InternSkillFeishuReadOnlyAtomicMoveV011.OpenExisting,
            InternSkillFeishuReadOnlyAtomicMoveV011.FileAttributeNormal |
                InternSkillFeishuReadOnlyAtomicMoveV011.FileFlagOpenReparsePoint,
            IntPtr.Zero
        );
        if (comparison == null || comparison.IsInvalid)
        {
            if (comparison != null)
            {
                comparison.Dispose();
            }
            return null;
        }
        if (!InternSkillFeishuReadOnlyAtomicMoveV011.GetFileInformationByHandle(comparison, out information))
        {
            comparison.Dispose();
            return null;
        }
        return comparison;
    }

    private static bool IsSafeInformation(InternSkillFeishuReadOnlyFileInformationV011 information)
    {
        return information.NumberOfLinks == 1 &&
            (information.FileAttributes & InternSkillFeishuReadOnlyAtomicMoveV011.ReparsePointAttribute) == 0 &&
            (information.FileAttributes & InternSkillFeishuReadOnlyAtomicMoveV011.DirectoryAttribute) == 0;
    }

    private static bool SameIdentity(
        InternSkillFeishuReadOnlyFileInformationV011 left,
        InternSkillFeishuReadOnlyFileInformationV011 right
    )
    {
        return left.VolumeSerialNumber == right.VolumeSerialNumber &&
            left.FileIndexHigh == right.FileIndexHigh &&
            left.FileIndexLow == right.FileIndexLow;
    }
}
"@
    try {
        Add-Type -TypeDefinition $typeDefinition -ErrorAction Stop
    } catch {
        throw "Atomic state replacement is unavailable."
    }
    if ($null -eq ("InternSkillFeishuReadOnlyAtomicMoveV011" -as [type]) -or
        $null -eq ("InternSkillFeishuReadOnlyAtomicHandleV011" -as [type]) -or
        $null -eq ("InternSkillFeishuReadOnlyDirectoryGuardV011" -as [type])) {
        throw "Atomic state replacement is unavailable."
    }
    return $true
}

function Open-FeishuReadOnlyAtomicStateHandle {
    param(
        [string]$Path,
        [bool]$CreateNew
    )

    [void](Initialize-FeishuReadOnlyAtomicMoveType)
    try {
        if ($CreateNew) {
            return [InternSkillFeishuReadOnlyAtomicMoveV011]::CreateNewHandle($Path)
        }
        return [InternSkillFeishuReadOnlyAtomicMoveV011]::OpenExistingDeleteHandle($Path)
    } catch {
        return $null
    }
}

function Open-FeishuReadOnlyAtomicLockHandle {
    param([string]$Path)

    [void](Initialize-FeishuReadOnlyAtomicMoveType)
    try {
        return [InternSkillFeishuReadOnlyAtomicMoveV011]::OpenLockHandle($Path)
    } catch {
        return $null
    }
}

function Open-FeishuReadOnlyDirectoryGuard {
    param([string]$Path)
    [void](Initialize-FeishuReadOnlyAtomicMoveType)
    try { return [InternSkillFeishuReadOnlyAtomicMoveV011]::OpenDirectoryGuard($Path) } catch { return $null }
}

function Move-FeishuReadOnlyFileAtomic {
    param(
        [string]$SourcePath,
        [string]$DestinationPath,
        [bool]$ReplaceExisting
    )

    [void](Initialize-FeishuReadOnlyAtomicMoveType)
    try {
        if ($null -ne $script:FeishuReadOnlyAtomicWriteHandle -and
            [string]::Equals(
                [string]$script:FeishuReadOnlyAtomicWriteHandle.Path,
                $SourcePath,
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
            return [bool]$script:FeishuReadOnlyAtomicWriteHandle.Rename($DestinationPath, $ReplaceExisting)
        }
        $flags = 8
        if ($ReplaceExisting) {
            $flags = $flags -bor 1
        }
        return [bool][InternSkillFeishuReadOnlyAtomicMoveV011]::MoveFileEx(
            $SourcePath,
            $DestinationPath,
            $flags
        )
    } catch {
        return $false
    }
}

function Remove-FeishuReadOnlyOrphanedStateFiles {
    param(
        [string]$StateDirectory,
        [string]$Date
    )

    if ($Date -cnotmatch '^\d{4}-\d{2}-\d{2}$') {
        return $false
    }
    $namePattern = '^\.feishu-readonly-' + [regex]::Escape($Date) + '\.[0-9a-f]{32}\.tmp$'
    try {
        $paths = @([System.IO.Directory]::EnumerateFiles(
            $StateDirectory,
            ('.feishu-readonly-{0}.*.tmp' -f $Date),
            [System.IO.SearchOption]::TopDirectoryOnly
        ))
        foreach ($path in $paths) {
            $name = [System.IO.Path]::GetFileName($path)
            if ($name -cnotmatch $namePattern) {
                continue
            }
            if (-not (Test-FeishuReadOnlyStateTargetSafety $path $StateDirectory $true)) {
                return $false
            }
            $handle = Open-FeishuReadOnlyAtomicStateHandle $path $false
            if ($null -eq $handle) {
                return $false
            }
            try {
                $pathMatches = $false
                for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
                    if ([bool]$handle.MatchesPath($path)) {
                        $pathMatches = $true
                        break
                    }
                    [System.Threading.Thread]::Sleep(1)
                }
                if (-not $pathMatches -or
                    -not (Test-FeishuReadOnlyStateTargetSafety $path $StateDirectory $true) -or
                    -not [bool]$handle.IsSafeRegularSingleLink() -or
                    -not [bool]$handle.MarkDelete()) {
                    return $false
                }
            } finally {
                $handle.Dispose()
            }
            if (Test-Path -LiteralPath $path) {
                return $false
            }
        }
        return $true
    } catch {
        return $false
    }
}

function Write-FeishuReadOnlyStateAtomic {
    param(
        [string]$StateDirectory,
        [string]$Date,
        [object]$State
    )

    $target = Get-FeishuReadOnlyStatePath $StateDirectory $Date
    if (-not (Test-FeishuReadOnlyStateObject $State $Date)) {
        return $false
    }
    if (-not (Test-FeishuReadOnlyStateTargetSafety $target $StateDirectory)) {
        return $false
    }
    if (-not (Remove-FeishuReadOnlyOrphanedStateFiles $StateDirectory $Date)) {
        return $false
    }
    try {
        $json = $State | ConvertTo-Json -Depth 16 -Compress
        $bytes = (New-Object System.Text.UTF8Encoding($false, $true)).GetBytes($json)
    } catch {
        return $false
    }
    if ($bytes.Length -gt 4194304) {
        return $false
    }

    $temporary = Join-Path $StateDirectory (".feishu-readonly-{0}.{1}.tmp" -f $Date, [guid]::NewGuid().ToString("N"))
    $handle = $null
    $committed = $false
    try {
        if (-not (Test-FeishuReadOnlyStateTargetSafety $temporary $StateDirectory)) {
            return $false
        }
        $handle = Open-FeishuReadOnlyAtomicStateHandle $temporary $true
        if ($null -eq $handle) {
            return $false
        }
        if (-not [bool]$handle.IsSafeRegularSingleLink()) {
            return $false
        }
        $temporaryMatches = $false
        for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
            if ([bool]$handle.MatchesPath($temporary)) {
                $temporaryMatches = $true
                break
            }
            [System.Threading.Thread]::Sleep(1)
        }
        if (-not $temporaryMatches -or
            -not (Test-FeishuReadOnlyStateTargetSafety $temporary $StateDirectory $true)) {
            return $false
        }
        if (-not [bool]$handle.WriteAll($bytes)) {
            return $false
        }
        $temporaryBytesMatch = $false
        for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
            if ([bool]$handle.MatchesPathAndBytes($temporary, $bytes)) {
                $temporaryBytesMatch = $true
                break
            }
            [System.Threading.Thread]::Sleep(1)
        }
        if (-not $temporaryBytesMatch) {
            return $false
        }
        if (-not (Test-FeishuReadOnlyStateTargetSafety $target $StateDirectory)) {
            return $false
        }

        $targetExists = Test-Path -LiteralPath $target -PathType Leaf
        $script:FeishuReadOnlyAtomicWriteHandle = $handle
        try {
            if (-not (Move-FeishuReadOnlyFileAtomic $temporary $target $targetExists)) {
                return $false
            }
        } finally {
            $script:FeishuReadOnlyAtomicWriteHandle = $null
        }

        $targetMatches = $false
        for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
            if ([bool]$handle.MatchesPathAndBytes($target, $bytes)) {
                $targetMatches = $true
                break
            }
            [System.Threading.Thread]::Sleep(1)
        }
        if (-not $targetMatches -or
            -not [bool]$handle.MatchesBytes($bytes) -or
            -not (Test-FeishuReadOnlyStateTargetSafety $target $StateDirectory $true)) {
            return $false
        }
        $committed = $true
        return $true
    } catch {
        return $false
    } finally {
        $script:FeishuReadOnlyAtomicWriteHandle = $null
        if ($null -ne $handle) {
            if (-not $committed) {
                try {
                    [void]$handle.MarkDelete()
                } catch {
                }
            }
            $handle.Dispose()
        }
    }
}

function New-FeishuReadOnlyStateObject {
    param(
        [string]$Date,
        [object]$Window,
        [object]$Status,
        [object[]]$MessageStates,
        [object[]]$Candidates,
        [AllowNull()][object]$PreviousState = $null
    )

    $counts = [ordered]@{}
    foreach ($name in @(
        "directChatsConfigured",
        "groupChatsDiscovered",
        "chatsProcessed",
        "messagesFetched",
        "messagesDeduplicated",
        "messagesWithdrawn",
        "messagesSubmittedToModel",
        "candidatesReturned",
        "candidatesCommunication",
        "candidatesReviewOnly",
        "candidatesHidden",
        "candidatesRejected",
        "fetchFailures",
        "modelBatchFailures",
        "unsupportedMessages"
    )) {
        $counts[$name] = [int]$Status.$name
    }
    $currentStatus = [string]$Status.feishuReadOnlyCollectionStatus
    $previousValid = ($null -ne $PreviousState -and (Test-FeishuReadOnlyStateObject $PreviousState $Date))
    $publishedMessages = @()
    $publishedCandidates = @()
    if ($previousValid) {
        $publishedMessages = @($PreviousState.published.messages)
        $publishedCandidates = @($PreviousState.published.candidates)
    }
    $activeMessages = @()
    $activeCandidates = @()
    if (@("loaded", "no_messages", "partial") -ccontains $currentStatus) {
        $activeMessages = @($MessageStates)
        $activeCandidates = @($Candidates)
        $publishedMessages = @($MessageStates)
        $publishedCandidates = @($Candidates)
    }
    return [pscustomobject][ordered]@{
        schemaVersion = 2
        date = $Date
        windowStart = $Window.start.ToString("o", [System.Globalization.CultureInfo]::InvariantCulture)
        windowEnd = $Window.end.ToString("o", [System.Globalization.CultureInfo]::InvariantCulture)
        status = $currentStatus
        counts = [pscustomobject]$counts
        messages = @($activeMessages)
        candidates = @($activeCandidates)
        published = [pscustomobject][ordered]@{
            messages = @($publishedMessages)
            candidates = @($publishedCandidates)
        }
    }
}

function Test-FeishuReadOnlyPersistedCandidate {
    param([AllowNull()][object]$Candidate, [string[]]$SensitiveAliases = @())

    if (-not (Test-FeishuReadOnlyAllowedProperties $Candidate @(
        "candidateId",
        "safeSummary",
        "communicationType",
        "outcome",
        "counterpartyRole",
        "completionClaim",
        "needsHumanReview",
        "reportDisposition",
        "messageRefs"
    ))) {
        return $false
    }
    if (-not ($Candidate.candidateId -is [string]) -or
        [string]$Candidate.candidateId -cnotmatch '^h1:[0-9a-f]{64}$' -or
        -not ($Candidate.safeSummary -is [string]) -or
        (Test-FeishuSafeSummary ([string]$Candidate.safeSummary)).status -ne "valid" -or
        (Test-DeepSeekCommunicationSensitiveResidual ([string]$Candidate.safeSummary) -SensitiveAliases $SensitiveAliases) -or
        (Test-FeishuReadOnlyLocalHiddenContent ([string]$Candidate.safeSummary)) -or
        @(Get-FeishuCommunicationTypes) -cnotcontains [string]$Candidate.communicationType -or
        @(Get-FeishuCommunicationOutcomes) -cnotcontains [string]$Candidate.outcome -or
        @("mentor", "peer", "group") -cnotcontains [string]$Candidate.counterpartyRole -or
        -not ($Candidate.completionClaim -is [bool]) -or
        -not ($Candidate.needsHumanReview -is [bool]) -or
        @("communication", "review_only") -cnotcontains [string]$Candidate.reportDisposition) {
        return $false
    }
    foreach ($reference in @($Candidate.messageRefs)) {
        if (-not ($reference -is [string]) -or [string]$reference -cnotmatch '^h1:[0-9a-f]{64}$') {
            return $false
        }
    }
    return (@($Candidate.messageRefs).Count -gt 0)
}

function ConvertTo-FeishuReadOnlyStatusSummary {
    param([AllowNull()][object]$Status)

    $fieldNames = @(
        "feishuReadOnlyCollectionStatus", "topicWindowStatus",
        "directChatsConfigured", "groupChatsDiscovered", "chatsProcessed",
        "messagesFetched", "messagesDeduplicated", "messagesWithdrawn",
        "messagesSubmittedToModel", "candidatesReturned", "candidatesCommunication",
        "candidatesReviewOnly", "candidatesHidden", "candidatesRejected",
        "fetchFailures", "modelBatchFailures", "unsupportedMessages"
    )
    $summary = [ordered]@{
        feishuReadOnlyCollectionStatus = ""
        topicWindowStatus = ""
    }
    foreach ($name in @(
        "directChatsConfigured", "groupChatsDiscovered", "chatsProcessed",
        "messagesFetched", "messagesDeduplicated", "messagesWithdrawn",
        "messagesSubmittedToModel", "candidatesReturned", "candidatesCommunication",
        "candidatesReviewOnly", "candidatesHidden", "candidatesRejected",
        "fetchFailures", "modelBatchFailures", "unsupportedMessages"
    )) { $summary[$name] = 0 }
    if ($null -eq $Status -or -not (Test-FeishuReadOnlyAllowedProperties $Status $fieldNames) -or
        @(Get-FeishuReadOnlyStatusNames) -cnotcontains [string]$Status.feishuReadOnlyCollectionStatus -or
        @("not_applicable", "unverifiable") -cnotcontains [string]$Status.topicWindowStatus) {
        throw "invalid"
    }
    $summary.feishuReadOnlyCollectionStatus = [string]$Status.feishuReadOnlyCollectionStatus
    $summary.topicWindowStatus = [string]$Status.topicWindowStatus
    foreach ($name in @($summary.Keys | Where-Object { $_ -notin @("feishuReadOnlyCollectionStatus", "topicWindowStatus") })) {
        if (-not ($Status.$name -is [int]) -or [int]$Status.$name -lt 0) { throw "invalid" }
        $summary[$name] = [int]$Status.$name
    }
    return [pscustomobject]$summary
}

function Get-FeishuReadOnlyHmacHex {
    param([byte[]]$Key, [AllowNull()][object]$Value)

    if ($null -eq $Key -or $Key.Length -lt 32) { throw "invalid" }
    $canonical = ConvertTo-FeishuReadOnlyCanonicalValue $Value
    $json = $canonical | ConvertTo-Json -Depth 30 -Compress
    $bytes = (New-Object System.Text.UTF8Encoding($false, $true)).GetBytes($json)
    $hmac = New-Object System.Security.Cryptography.HMACSHA256 -ArgumentList (,$Key)
    try {
        return (($hmac.ComputeHash($bytes) | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally {
        $hmac.Dispose()
    }
}

function New-FeishuReadOnlyRunHandoff {
    param(
        [string]$RunId,
        [string]$Date,
        [string]$ConfigHash,
        [string]$WindowHash,
        [object]$Status,
        [string]$StateHash,
        [object]$FeishuCredential,
        [object]$ModelCredential,
        [string]$ModelProvider,
        [string]$Model,
        [object]$HmacCredential,
        [string]$AssertionHash,
        [DateTimeOffset]$Now
    )

    if ($RunId -cnotmatch '^[0-9a-f]{64}$' -or $Date -cnotmatch '^\d{4}-\d{2}-\d{2}$' -or
        $ConfigHash -cnotmatch '^[0-9a-f]{64}$' -or $WindowHash -cnotmatch '^[0-9a-f]{64}$' -or
        $StateHash -cnotmatch '^[0-9a-f]{64}$' -or $AssertionHash -cnotmatch '^[0-9a-f]{64}$' -or
        -not (Test-InternCredentialInstanceId $FeishuCredential.credentialInstanceId) -or
        -not ($FeishuCredential.generation -is [int]) -or [int]$FeishuCredential.generation -lt 1 -or
        -not (Test-InternCredentialInstanceId $ModelCredential.credentialInstanceId) -or
        $ModelProvider -cne "deepseek_chat_completions" -or
        $Model -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$' -or
        -not (Test-InternCredentialInstanceId $HmacCredential.credentialInstanceId)) { throw "invalid" }
    $nonceBytes = New-Object byte[] 32
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($nonceBytes) } finally { $random.Dispose() }
    $summary = ConvertTo-FeishuReadOnlyStatusSummary $Status
    $unsigned = [pscustomobject][ordered]@{
        schemaVersion = 2
        runId = $RunId
        nonce = [Convert]::ToBase64String($nonceBytes)
        date = $Date
        configHash = $ConfigHash
        windowHash = $WindowHash
        statusSummary = $summary
        statusSummaryHash = Get-FeishuReadOnlyCanonicalHash $summary
        stateHash = $StateHash
        feishuCredentialInstanceId = [string]$FeishuCredential.credentialInstanceId
        feishuCredentialGeneration = [int]$FeishuCredential.generation
        modelCredentialInstanceId = [string]$ModelCredential.credentialInstanceId
        modelProvider = $ModelProvider
        model = $Model
        hmacCredentialInstanceId = [string]$HmacCredential.credentialInstanceId
        assertionHash = $AssertionHash
        issuedAt = $Now.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        expiresAt = $Now.ToUniversalTime().AddMinutes(10).ToString("o", [Globalization.CultureInfo]::InvariantCulture)
    }
    $signature = Get-FeishuReadOnlyHmacHex ([byte[]]$HmacCredential.key) $unsigned
    $signed = [ordered]@{}
    foreach ($property in $unsigned.PSObject.Properties) { $signed[$property.Name] = $property.Value }
    $signed.signature = $signature
    return [pscustomobject]$signed
}

function Get-FeishuReadOnlyHandoffRoot {
    $knownLocalAppData = $null
    $appDomainRoot = [AppDomain]::CurrentDomain.GetData("intern-skill:test-only:handoff-root-provider")
    if ($null -ne $appDomainRoot) {
        if (-not ($appDomainRoot -is [string])) { throw "invalid" }
        $root = [IO.Path]::GetFullPath([string]$appDomainRoot).TrimEnd('\', '/')
        if ($root -notmatch '^[A-Za-z]:\\' -or $root.StartsWith('\\') -or
            $root.StartsWith('\\?\') -or $root.StartsWith('\\.\')) { throw "invalid" }
        return $root
    }
    if ($null -ne $script:InternSkillTestOnlyHandoffRootProvider) {
        if (-not ($script:InternSkillTestOnlyHandoffRootProvider -is [scriptblock])) { throw "invalid" }
        $provided = @(& $script:InternSkillTestOnlyHandoffRootProvider)
        if ($provided.Count -ne 1 -or -not ($provided[0] -is [string])) { throw "invalid" }
        $root = [IO.Path]::GetFullPath([string]$provided[0]).TrimEnd('\', '/')
        if ($root -notmatch '^[A-Za-z]:\\' -or $root.StartsWith('\\') -or
            $root.StartsWith('\\?\') -or $root.StartsWith('\\.\')) { throw "invalid" }
        return $root
    }
    $knownLocalAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if ([string]::IsNullOrWhiteSpace($knownLocalAppData)) { throw "invalid" }
    $root = [IO.Path]::Combine([string]$knownLocalAppData, "intern-skill", "run-handoffs-v1")
    if ($root -notmatch '^[A-Za-z]:\\' -or $root.StartsWith('\\') -or
        $root.StartsWith('\\?\') -or $root.StartsWith('\\.\')) { throw "invalid" }
    return [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
}

function Set-FeishuReadOnlyPrivateDirectoryAcl {
    param([string]$Path, [bool]$AllowAclChange = $false)
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        if ($null -eq $identity -or $null -eq $identity.User) { return $false }
        $existing = [IO.Directory]::GetAccessControl($Path, [Security.AccessControl.AccessControlSections]::Owner)
        $existingOwner = $existing.GetOwner([Security.Principal.SecurityIdentifier])
        if ($null -eq $existingOwner -or $existingOwner.Value -cne $identity.User.Value) { return $false }
        $security = New-Object Security.AccessControl.DirectorySecurity
        $security.SetAccessRuleProtection($true, $false)
        $directoryRights = [Security.AccessControl.FileSystemRights]::ReadAndExecute -bor
            [Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Synchronize
        if ($AllowAclChange) { $directoryRights = $directoryRights -bor [Security.AccessControl.FileSystemRights]::ChangePermissions }
        $none = [Security.AccessControl.InheritanceFlags]::None
        $inheritOnly = [Security.AccessControl.PropagationFlags]::InheritOnly
        $allow = [Security.AccessControl.AccessControlType]::Allow
        $security.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($identity.User, $directoryRights, $none, [Security.AccessControl.PropagationFlags]::None, $allow)))
        $security.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($identity.User, [Security.AccessControl.FileSystemRights]::FullControl, [Security.AccessControl.InheritanceFlags]::ObjectInherit, $inheritOnly, $allow)))
        $security.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($identity.User, $directoryRights, [Security.AccessControl.InheritanceFlags]::ContainerInherit, $inheritOnly, $allow)))
        $childInheritance = [Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit
        foreach ($sidText in @('S-1-5-18','S-1-5-32-544')) {
            $sid = [Security.Principal.SecurityIdentifier]$sidText
            $security.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid, [Security.AccessControl.FileSystemRights]::FullControl, $childInheritance, [Security.AccessControl.PropagationFlags]::None, $allow)))
        }
        [IO.Directory]::SetAccessControl($Path, $security)
        return $true
    } catch { return $false }
}

function Test-FeishuReadOnlyPrivateDirectoryOwner {
    param([string]$Path, [bool]$AllowAclChange = $false)
    try {
        if (-not [IO.Directory]::Exists($Path)) { return $false }
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        if ($null -eq $identity -or $null -eq $identity.User) { return $false }
        $security = [IO.Directory]::GetAccessControl($Path, [Security.AccessControl.AccessControlSections]::Access -bor [Security.AccessControl.AccessControlSections]::Owner)
        $owner = $security.GetOwner([Security.Principal.SecurityIdentifier])
        if ($null -eq $owner -or $owner.Value -cne $identity.User.Value -or -not $security.AreAccessRulesProtected) { return $false }
        $allowedWriters = @($identity.User.Value, 'S-1-5-18', 'S-1-5-32-544')
        $writeMask = [Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Modify -bor
            [Security.AccessControl.FileSystemRights]::FullControl -bor [Security.AccessControl.FileSystemRights]::Delete -bor
            [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
            [Security.AccessControl.FileSystemRights]::TakeOwnership
        foreach ($rule in @($security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))) {
            if ($allowedWriters -cnotcontains $rule.IdentityReference.Value) { return $false }
            if ($rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and
                (([int64]$rule.FileSystemRights -band [int64]$writeMask) -ne 0) -and
                $allowedWriters -cnotcontains $rule.IdentityReference.Value) { return $false }
            if ($rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and
                $rule.IdentityReference.Value -ceq $identity.User.Value -and
                $rule.PropagationFlags -ne [Security.AccessControl.PropagationFlags]::InheritOnly) {
                $forbiddenDirectoryRights = [Security.AccessControl.FileSystemRights]::Delete -bor
                    [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
                    [Security.AccessControl.FileSystemRights]::TakeOwnership
                if (([int64]$rule.FileSystemRights -band [int64]$forbiddenDirectoryRights) -ne 0 -or
                    (-not $AllowAclChange -and (([int64]$rule.FileSystemRights -band [int64][Security.AccessControl.FileSystemRights]::ChangePermissions) -ne 0))) { return $false }
            }
        }
        return $true
    } catch { return $false }
}

function Initialize-FeishuReadOnlyHandoffDirectories {
    $root = Get-FeishuReadOnlyHandoffRoot
    try {
        $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($root))
        if (@([IO.DriveType]::Fixed, [IO.DriveType]::Removable, [IO.DriveType]::Ram) -notcontains $drive.DriveType) { throw "invalid" }
        $rootParent = Split-Path -Parent $root
        if (-not (Test-FeishuExistingPathSafety -Path $rootParent -RejectGitAncestor $true -RejectHardLink $true).valid) { throw "invalid" }
        $rootCreated = -not [IO.Directory]::Exists($root)
        [void][IO.Directory]::CreateDirectory($root)
        if ($rootCreated -and -not (Set-FeishuReadOnlyPrivateDirectoryAcl $root $true)) { throw "invalid" }
        if (-not (Test-FeishuReadOnlyPrivateDirectoryOwner $root $true)) { throw "invalid" }
        foreach ($directory in @((Join-Path $root "pending"), (Join-Path $root "consumed"))) {
            $parent = Split-Path -Parent $directory
            if (-not (Test-FeishuExistingPathSafety -Path $parent -RejectGitAncestor $true -RejectHardLink $true).valid) { throw "invalid" }
            $created = -not [IO.Directory]::Exists($directory)
            [void][IO.Directory]::CreateDirectory($directory)
            if ($created -and -not (Set-FeishuReadOnlyPrivateDirectoryAcl $directory $false)) { throw "invalid" }
            if (-not $created -and -not (Test-FeishuReadOnlyPrivateDirectoryOwner $directory) -and
                ((-not (Test-FeishuReadOnlyPrivateDirectoryOwner $directory $true)) -or
                 -not (Set-FeishuReadOnlyPrivateDirectoryAcl $directory $false))) { throw "invalid" }
            $safety = Test-FeishuExistingPathSafety -Path $directory -RejectGitAncestor $true -RejectHardLink $true
            if (-not $safety.valid -or -not $safety.exists -or -not $safety.isContainer -or
                -not (Test-FeishuReadOnlyPrivateDirectoryOwner $directory)) { throw "invalid" }
        }
        if (-not (Test-FeishuReadOnlyPrivateDirectoryOwner $root) -and
            (-not (Set-FeishuReadOnlyPrivateDirectoryAcl $root $false) -or
             -not (Test-FeishuReadOnlyPrivateDirectoryOwner $root))) { throw "invalid" }
        return $root
    } catch { throw "invalid" }
}

function Get-FeishuReadOnlyRunHandoffPath {
    param([string]$RunId)
    if ($RunId -cnotmatch '^[0-9a-f]{64}$') { throw "invalid" }
    return Join-Path (Join-Path (Get-FeishuReadOnlyHandoffRoot) "pending") ($RunId + ".handoff.json")
}

function Test-FeishuReadOnlyHandoffFileSafety {
    param([string]$Path, [string]$ExpectedPath, [bool]$RequireExisting = $false)
    try {
        if (-not [string]::Equals([IO.Path]::GetFullPath($Path), [IO.Path]::GetFullPath($ExpectedPath), [StringComparison]::OrdinalIgnoreCase)) { return $false }
        $root = Get-FeishuReadOnlyHandoffRoot
        if (-not (Test-FeishuPathWithin $Path $root)) { return $false }
        $safety = Test-FeishuExistingPathSafety -Path $Path -RejectGitAncestor $true -RejectHardLink $true
        if (-not $safety.valid -or ($RequireExisting -and (-not $safety.exists -or $safety.isContainer))) { return $false }
        foreach ($directory in @($root, (Split-Path -Parent $Path))) {
            if (-not (Test-FeishuReadOnlyPrivateDirectoryOwner $directory)) { return $false }
        }
        return $true
    } catch { return $false }
}

function Open-FeishuReadOnlyHandoffDirectoryGuards {
    param([string[]]$Paths)
    $guards = New-Object System.Collections.Generic.List[object]
    try {
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($directory in @($Paths)) {
            $full = [IO.Path]::GetFullPath($directory).TrimEnd('\','/')
            if (-not $seen.Add($full)) { continue }
            $safety = Test-FeishuExistingPathSafety -Path $full -RejectGitAncestor $true -RejectHardLink $true
            if (-not $safety.valid -or -not $safety.exists -or -not $safety.isContainer -or
                -not (Test-FeishuReadOnlyPrivateDirectoryOwner $full)) { throw "invalid" }
            $guard = Open-FeishuReadOnlyDirectoryGuard $full
            if ($null -eq $guard -or -not [bool]$guard.MatchesPath($full) -or
                -not (Test-FeishuReadOnlyPrivateDirectoryOwner $full)) {
                if ($null -ne $guard) { $guard.Dispose() }
                throw "invalid"
            }
            [void]$guards.Add([pscustomobject]@{ path=$full; handle=$guard })
        }
        return @($guards.ToArray())
    } catch {
        foreach ($entry in @($guards.ToArray())) { $entry.handle.Dispose() }
        throw "invalid"
    }
}

function Test-FeishuReadOnlyHandoffDirectoryGuards {
    param([object[]]$Guards)
    foreach ($entry in @($Guards)) {
        if ($null -eq $entry -or -not [bool]$entry.handle.MatchesPath([string]$entry.path) -or
            -not (Test-FeishuReadOnlyPrivateDirectoryOwner ([string]$entry.path))) { return $false }
    }
    return $true
}

function Write-FeishuReadOnlyProtectedFileCreateNew {
    param([string]$Path, [string]$ExpectedPath, [byte[]]$Bytes)
    $handle = $null
    $guards = @()
    $committed = $false
    try {
        if ($null -eq $Bytes -or $Bytes.Length -lt 1 -or $Bytes.Length -gt 65536 -or
            -not (Test-FeishuReadOnlyHandoffFileSafety $Path $ExpectedPath $false)) { return $false }
        $guards = @(Open-FeishuReadOnlyHandoffDirectoryGuards @((Get-FeishuReadOnlyHandoffRoot), (Split-Path -Parent $Path)))
        if (-not (Test-FeishuReadOnlyHandoffDirectoryGuards $guards)) { return $false }
        $handle = Open-FeishuReadOnlyAtomicStateHandle $Path $true
        if ($null -eq $handle -or -not [bool]$handle.IsSafeRegularSingleLink() -or
            -not [bool]$handle.MatchesPath($Path) -or
            -not (Test-FeishuReadOnlyHandoffFileSafety $Path $ExpectedPath $true) -or
            -not [bool]$handle.WriteAll($Bytes) -or
            -not [bool]$handle.MatchesPathAndBytes($Path, $Bytes) -or
            -not (Test-FeishuReadOnlyHandoffDirectoryGuards $guards)) { return $false }
        $committed = $true
        return $true
    } catch { return $false } finally {
        if ($null -ne $handle) {
            if (-not $committed) { try { [void]$handle.MarkDelete() } catch { } }
            $handle.Dispose()
        }
        foreach ($entry in @($guards)) { $entry.handle.Dispose() }
    }
}

function Write-FeishuReadOnlyRunHandoff {
    param([string]$RunId, [object]$Handoff)
    try {
        if ($RunId -cnotmatch '^[0-9a-f]{64}$' -or [string]$Handoff.runId -cne $RunId) { return $false }
        [void](Initialize-FeishuReadOnlyHandoffDirectories)
        $path = Get-FeishuReadOnlyRunHandoffPath $RunId
        $bytes = (New-Object Text.UTF8Encoding($false, $true)).GetBytes(($Handoff | ConvertTo-Json -Depth 30 -Compress))
        return Write-FeishuReadOnlyProtectedFileCreateNew $path $path $bytes
    } catch { return $false }
}

function Read-FeishuReadOnlyRunHandoffOnce {
    param(
        [string]$ExpectedRunId,
        [string]$ExpectedDate,
        [string]$ExpectedConfigHash,
        [object]$Settings,
        [scriptblock]$CredentialProvider,
        [DateTimeOffset]$Now
    )

    $handle = $null
    $guards = @()
    try {
        if ($ExpectedRunId -cnotmatch '^[0-9a-f]{64}$') { throw "invalid" }
        $root = Initialize-FeishuReadOnlyHandoffDirectories
        $guards = @(Open-FeishuReadOnlyHandoffDirectoryGuards @($root, (Join-Path $root 'pending'), (Join-Path $root 'consumed')))
        if (-not (Test-FeishuReadOnlyHandoffDirectoryGuards $guards)) { throw "invalid" }
        $path = Get-FeishuReadOnlyRunHandoffPath $ExpectedRunId
        if (-not (Test-FeishuReadOnlyHandoffFileSafety $path $path $true)) { throw "invalid" }
        $handle = Open-FeishuReadOnlyAtomicStateHandle $path $false
        if ($null -eq $handle -or -not [bool]$handle.IsSafeRegularSingleLink() -or
            -not [bool]$handle.MatchesPath($path) -or
            -not (Test-FeishuReadOnlyHandoffFileSafety $path $path $true)) { throw "invalid" }
        [byte[]]$bytes = $handle.ReadAll(65536)
        if ($null -eq $bytes -or -not [bool]$handle.MatchesPathAndBytes($path, $bytes) -or
            -not (Test-FeishuReadOnlyHandoffFileSafety $path $path $true)) { throw "invalid" }
        $strict = ConvertFrom-InternCredentialStrictJson ((New-Object Text.UTF8Encoding($false, $true)).GetString($bytes))
        if (-not $strict.valid) { throw "invalid" }
        $value = $strict.value
        $fields = @(
            "schemaVersion", "runId", "nonce", "date", "configHash", "windowHash", "statusSummary",
            "statusSummaryHash", "stateHash", "feishuCredentialInstanceId", "feishuCredentialGeneration",
            "modelCredentialInstanceId", "modelProvider", "model", "hmacCredentialInstanceId", "assertionHash",
            "issuedAt", "expiresAt", "signature"
        )
        if (-not (Test-FeishuReadOnlyAllowedProperties $value $fields) -or
            -not ($value.schemaVersion -is [int]) -or [int]$value.schemaVersion -ne 2 -or
            -not ($value.runId -is [string]) -or [string]$value.runId -cne $ExpectedRunId -or
            -not ($value.nonce -is [string]) -or -not ($value.date -is [string]) -or [string]$value.date -cne $ExpectedDate -or
            -not ($value.configHash -is [string]) -or [string]$value.configHash -cne $ExpectedConfigHash -or
            -not ($value.windowHash -is [string]) -or [string]$value.windowHash -cnotmatch '^[0-9a-f]{64}$' -or
            -not ($value.statusSummary -is [pscustomobject]) -or -not ($value.statusSummaryHash -is [string]) -or [string]$value.statusSummaryHash -cnotmatch '^[0-9a-f]{64}$' -or
            -not ($value.stateHash -is [string]) -or [string]$value.stateHash -cnotmatch '^[0-9a-f]{64}$' -or
            -not ($value.feishuCredentialInstanceId -is [string]) -or -not ($value.feishuCredentialGeneration -is [int]) -or
            -not ($value.modelCredentialInstanceId -is [string]) -or
            -not ($value.modelProvider -is [string]) -or [string]$value.modelProvider -cne [string]$Settings.modelProvider -or
            -not ($value.model -is [string]) -or [string]$value.model -cne [string]$Settings.model -or
            -not ($value.hmacCredentialInstanceId -is [string]) -or
            -not ($value.assertionHash -is [string]) -or [string]$value.assertionHash -cnotmatch '^[0-9a-f]{64}$' -or
            -not ($value.issuedAt -is [string]) -or -not ($value.expiresAt -is [string]) -or
            -not ($value.signature -is [string]) -or [string]$value.signature -cnotmatch '^[0-9a-f]{64}$') { throw "invalid" }
        [void](ConvertTo-FeishuReadOnlyStatusSummary $value.statusSummary)
        if ([Convert]::FromBase64String([string]$value.nonce).Length -ne 32) { throw "invalid" }
        $issued = [DateTimeOffset]::MinValue; $expires = [DateTimeOffset]::MinValue
        if (-not [DateTimeOffset]::TryParseExact([string]$value.issuedAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$issued) -or
            -not [DateTimeOffset]::TryParseExact([string]$value.expiresAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$expires) -or
            $expires -le $issued -or ($expires - $issued).TotalMinutes -gt 10 -or $Now -lt $issued -or $Now -gt $expires) { throw "invalid" }
        $feishu = & $CredentialProvider $Settings.credentialReference
        $modelCredential = & $CredentialProvider $Settings.modelCredentialReference
        $hmac = & $CredentialProvider $Settings.hmacCredentialReference
        $history = & $CredentialProvider $Settings.messageHistoryAssertionReference
        $modelPolicy = & $CredentialProvider $Settings.modelDataPolicyAssertionReference
        $assertionHash = Get-FeishuReadOnlyCanonicalHash @($history, $modelPolicy)
        if ([string]$feishu.credentialInstanceId -cne [string]$value.feishuCredentialInstanceId -or
            [int]$feishu.generation -ne [int]$value.feishuCredentialGeneration -or
            [string]$modelCredential.credentialInstanceId -cne [string]$value.modelCredentialInstanceId -or
            [string]$hmac.credentialInstanceId -cne [string]$value.hmacCredentialInstanceId -or
            $assertionHash -cne [string]$value.assertionHash -or
            -not (Test-FeishuReadOnlyUserScopeContract @($feishu.scopes) $Settings.groupCoverageMode) -or
            -not (Test-FeishuReadOnlyLocalPolicyAssertion $history "message_history" $ExpectedConfigHash $Settings $feishu $modelCredential $Now) -or
            -not (Test-FeishuReadOnlyLocalPolicyAssertion $modelPolicy "model_data_policy" $ExpectedConfigHash $Settings $feishu $modelCredential $Now)) { throw "invalid" }
        if ((Get-FeishuReadOnlyCanonicalHash $value.statusSummary) -cne [string]$value.statusSummaryHash) { throw "invalid" }
        $unsigned = [ordered]@{}
        foreach ($field in $fields) { if ($field -cne "signature") { $unsigned[$field] = $value.$field } }
        $expectedSignature = Get-FeishuReadOnlyHmacHex ([byte[]]$hmac.key) ([pscustomobject]$unsigned)
        if ($expectedSignature -cne [string]$value.signature) { throw "invalid" }
        $replayKey = Get-FeishuReadOnlyCanonicalHash ([pscustomobject][ordered]@{ runId = [string]$value.runId; nonce = [string]$value.nonce })
        $record = [pscustomobject][ordered]@{
            schemaVersion = 2; replayKey = $replayKey; runId = [string]$value.runId; nonce = [string]$value.nonce
            date = [string]$value.date; configHash = [string]$value.configHash; stateHash = [string]$value.stateHash
            statusSummaryHash = [string]$value.statusSummaryHash
            feishuCredentialInstanceId = [string]$value.feishuCredentialInstanceId
            feishuCredentialGeneration = [int]$value.feishuCredentialGeneration
            modelCredentialInstanceId = [string]$value.modelCredentialInstanceId
            modelProvider = [string]$value.modelProvider; model = [string]$value.model
            hmacCredentialInstanceId = [string]$value.hmacCredentialInstanceId
            assertionHash = [string]$value.assertionHash; handoffSignature = [string]$value.signature
            consumedAt = $Now.ToUniversalTime().ToString("o", [Globalization.CultureInfo]::InvariantCulture)
        }
        $recordPath = Join-Path (Join-Path $root "consumed") ($replayKey + ".consumed.json")
        $recordBytes = (New-Object Text.UTF8Encoding($false, $true)).GetBytes(($record | ConvertTo-Json -Depth 10 -Compress))
        if (-not (Write-FeishuReadOnlyProtectedFileCreateNew $recordPath $recordPath $recordBytes)) { throw "invalid" }
        if (-not [bool]$handle.MatchesPathAndBytes($path, $bytes) -or
            -not (Test-FeishuReadOnlyHandoffFileSafety $path $path $true) -or
            -not (Test-FeishuReadOnlyHandoffDirectoryGuards $guards) -or
            -not [bool]$handle.MarkDelete()) { throw "invalid" }
        return [pscustomobject]@{ valid = $true; value = $value }
    } catch {
        return [pscustomobject]@{ valid = $false; value = $null }
    } finally {
        if ($null -ne $handle) { $handle.Dispose() }
        foreach ($entry in @($guards)) { $entry.handle.Dispose() }
    }
}

function Get-FeishuReadOnlyEventsFromState {
    param(
        [object]$Config,
        [string]$Date,
        [string]$RepositoryRoot,
        [object]$SourceStatus,
        [string]$ExpectedStateHash = "",
        [string]$ExpectedWindowHash = ""
    )

    $events = New-Object System.Collections.Generic.List[object]
    $settings = Get-FeishuReadOnlySettings $Config $RepositoryRoot
    $SourceStatus.feishuReadOnlyCollectionStatus = $settings.status
    if ($settings.status -ne "configured") {
        return @()
    }
    if ($settings.directDiscoveryRequired) {
        $SourceStatus.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        return @()
    }
    # The one-shot handoff already binds an exact state hash. Read the atomically
    # replaced snapshot without taking the collector's exclusive writer lock;
    # a concurrent replacement is rejected by the expected hash below.
    $stateRead = Read-FeishuReadOnlyState $settings.stateDirectory $Date
    if ($stateRead.status -eq "missing") {
        $SourceStatus.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        return @()
    }
    if ($stateRead.status -ne "loaded") {
        $SourceStatus.feishuReadOnlyCollectionStatus = "misconfigured"
        $SourceStatus.topicWindowStatus = "unverifiable"
        $SourceStatus.fetchFailures++
        return @()
    }
    $state = $stateRead.value
    if (-not [string]::IsNullOrWhiteSpace($ExpectedStateHash) -and
        (Get-FeishuReadOnlyCanonicalHash $state) -cne $ExpectedStateHash) {
        $SourceStatus.feishuReadOnlyCollectionStatus = "partial"
        $SourceStatus.topicWindowStatus = "unverifiable"
        $SourceStatus.fetchFailures++
        return @()
    }
    $actualWindowHash = Get-FeishuReadOnlyCanonicalHash ([pscustomobject][ordered]@{
        date = [string]$state.date
        windowStart = [string]$state.windowStart
        windowEnd = [string]$state.windowEnd
    })
    if (-not [string]::IsNullOrWhiteSpace($ExpectedWindowHash) -and
        $actualWindowHash -cne $ExpectedWindowHash) {
        $SourceStatus.feishuReadOnlyCollectionStatus = "partial"
        $SourceStatus.topicWindowStatus = "unverifiable"
        $SourceStatus.fetchFailures++
        return @()
    }
    if ($state.PSObject.Properties["status"] -and
        @(Get-FeishuReadOnlyStatusNames) -ccontains [string]$state.status) {
        $SourceStatus.feishuReadOnlyCollectionStatus = [string]$state.status
    }
    if ($state.PSObject.Properties["counts"] -and $null -ne $state.counts) {
        foreach ($name in @(
            "directChatsConfigured",
            "groupChatsDiscovered",
            "chatsProcessed",
            "messagesFetched",
            "messagesDeduplicated",
            "messagesWithdrawn",
            "messagesSubmittedToModel",
            "candidatesReturned",
            "candidatesCommunication",
            "candidatesReviewOnly",
            "candidatesHidden",
            "candidatesRejected",
            "fetchFailures",
            "modelBatchFailures",
            "unsupportedMessages"
        )) {
            if ($state.counts.PSObject.Properties[$name] -and $state.counts.$name -is [int]) {
                $SourceStatus.$name = [int]$state.counts.$name
            }
        }
    }
    if (@("loaded", "partial") -cnotcontains [string]$state.status) {
        return @()
    }
    foreach ($candidate in @($state.candidates)) {
        if (-not (Test-FeishuReadOnlyPersistedCandidate $candidate)) {
            $SourceStatus.feishuReadOnlyCollectionStatus = "invalid_model_output"
            continue
        }
        $title = Get-FeishuCommunicationTitle ([string]$candidate.counterpartyRole) ([string]$candidate.communicationType)
        if ([string]$candidate.counterpartyRole -ceq "group") {
            $action = switch ([string]$candidate.communicationType) {
                "technical_discussion" { "讨论技术问题" }
                "collaboration" { "开展研发协作沟通" }
                "requirement_confirmation" { "确认需求" }
                default { "确认沟通结论" }
            }
            $title = "与项目成员$action"
        }
        $typeText = Get-FeishuCommunicationTypeText ([string]$candidate.communicationType)
        $outcomeText = Get-FeishuCommunicationOutcomeText ([string]$candidate.outcome)
        $details = "沟通摘要：$([string]$candidate.safeSummary)；沟通类型：$typeText；结果：$outcomeText"
        $event = New-InternEvent -Date $Date -Source "feishu" -Category "communication" -Actor "human" -Title $title -Details $details -Evidence "" -Confidence "low" -Include ([string]$candidate.reportDisposition -ceq "communication") -NeedsHumanReview $true -Relevance "medium" -ArtifactType "communication" -EventKey ([string]$candidate.candidateId) -ReportDisposition ([string]$candidate.reportDisposition) -EventFingerprint ([string]$candidate.candidateId) -SummaryOrigin "model"
        [void]$events.Add($event)
    }
    return @($events.ToArray())
}
