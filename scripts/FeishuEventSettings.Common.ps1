function Get-FeishuEventReceiverRequiredEvents {
    return [string[]]@(
        "im.message.recalled_v1",
        "im.message.receive_v1"
    )
}

function Get-FeishuEventReceiverRequiredApplicationScopes {
    return [string[]]@(
        "im:message.group_msg",
        "im:message:readonly"
    )
}

function Test-FeishuEventReceiverAllowedProperties {
    param(
        [AllowNull()][object]$Object,
        [string[]]$Allowed
    )

    if ($null -eq $Object -or -not ($Object -is [pscustomobject])) {
        return $false
    }
    $names = @($Object.PSObject.Properties.Name)
    if ($names.Count -ne $Allowed.Count) {
        return $false
    }
    foreach ($name in $names) {
        if ($Allowed -cnotcontains [string]$name) {
            return $false
        }
    }
    foreach ($name in $Allowed) {
        if ($null -eq $Object.PSObject.Properties[$name]) {
            return $false
        }
    }
    return $true
}

function Test-FeishuEventReceiverExactStringArray {
    param(
        [AllowNull()][object]$Value,
        [string[]]$Expected
    )

    if ($null -eq $Value -or -not ($Value -is [System.Array])) {
        return $false
    }
    $actual = @($Value)
    if ($actual.Count -ne $Expected.Count) {
        return $false
    }
    for ($index = 0; $index -lt $Expected.Count; $index++) {
        if (-not ($actual[$index] -is [string]) -or
            -not [string]::Equals([string]$actual[$index], [string]$Expected[$index], [StringComparison]::Ordinal)) {
            return $false
        }
    }
    return $true
}

function New-FeishuEventReceiverNode {
    param([bool]$Enabled)

    return [pscustomobject][ordered]@{
        enabled = $Enabled
        transport = "official_node_sdk_long_connection"
        sdkPackage = "@larksuiteoapi/node-sdk"
        sdkVersion = "1.70.0"
        events = [string[]](Get-FeishuEventReceiverRequiredEvents)
        requiredApplicationScopes = [string[]](Get-FeishuEventReceiverRequiredApplicationScopes)
        queueCapacity = 256
        coverageMode = "continuous_from_ready_no_backfill"
        editCoverage = "daily_poll_reconciliation"
        botCapabilityAcknowledged = $Enabled
        longConnectionSelected = $Enabled
        eventsPublished = $Enabled
        adminApprovalAcknowledged = $Enabled
    }
}

function Get-FeishuEventReceiverSettings {
    param(
        [AllowNull()][object]$Config,
        [string]$RepositoryRoot
    )

    $result = [ordered]@{
        status = "misconfigured"
        enabled = $false
        transport = ""
        sdkPackage = ""
        sdkVersion = ""
        events = @()
        requiredApplicationScopes = @()
        queueCapacity = 0
        coverageMode = ""
        editCoverage = ""
        botCapabilityAcknowledged = $false
        longConnectionSelected = $false
        eventsPublished = $false
        adminApprovalAcknowledged = $false
    }

    if ($null -eq $Config -or -not ($Config -is [pscustomobject])) {
        return [pscustomobject]$result
    }
    $nodeProperty = $Config.PSObject.Properties["feishuEventReceiver"]
    if ($null -eq $nodeProperty -or $null -eq $nodeProperty.Value) {
        return [pscustomobject]$result
    }
    $node = $nodeProperty.Value
    $allowed = @(
        "enabled",
        "transport",
        "sdkPackage",
        "sdkVersion",
        "events",
        "requiredApplicationScopes",
        "queueCapacity",
        "coverageMode",
        "editCoverage",
        "botCapabilityAcknowledged",
        "longConnectionSelected",
        "eventsPublished",
        "adminApprovalAcknowledged"
    )
    if (-not (Test-FeishuEventReceiverAllowedProperties $node $allowed)) {
        return [pscustomobject]$result
    }

    foreach ($name in @("enabled", "botCapabilityAcknowledged", "longConnectionSelected", "eventsPublished", "adminApprovalAcknowledged")) {
        $property = $node.PSObject.Properties[$name]
        if ($null -eq $property -or $null -eq $property.Value -or -not ($property.Value -is [bool])) {
            return [pscustomobject]$result
        }
    }
    foreach ($name in @("transport", "sdkPackage", "sdkVersion", "coverageMode", "editCoverage")) {
        $property = $node.PSObject.Properties[$name]
        if ($null -eq $property -or $null -eq $property.Value -or -not ($property.Value -is [string])) {
            return [pscustomobject]$result
        }
    }
    if ([string]$node.transport -cne "official_node_sdk_long_connection" -or
        [string]$node.sdkPackage -cne "@larksuiteoapi/node-sdk" -or
        [string]$node.sdkVersion -cne "1.70.0" -or
        [string]$node.coverageMode -cne "continuous_from_ready_no_backfill" -or
        [string]$node.editCoverage -cne "daily_poll_reconciliation" -or
        -not ($node.queueCapacity -is [int]) -or [int]$node.queueCapacity -ne 256 -or
        -not (Test-FeishuEventReceiverExactStringArray $node.events (Get-FeishuEventReceiverRequiredEvents)) -or
        -not (Test-FeishuEventReceiverExactStringArray $node.requiredApplicationScopes (Get-FeishuEventReceiverRequiredApplicationScopes))) {
        return [pscustomobject]$result
    }

    $result.enabled = [bool]$node.enabled
    $result.transport = [string]$node.transport
    $result.sdkPackage = [string]$node.sdkPackage
    $result.sdkVersion = [string]$node.sdkVersion
    $result.events = [string[]]@($node.events)
    $result.requiredApplicationScopes = [string[]]@($node.requiredApplicationScopes)
    $result.queueCapacity = [int]$node.queueCapacity
    $result.coverageMode = [string]$node.coverageMode
    $result.editCoverage = [string]$node.editCoverage
    $result.botCapabilityAcknowledged = [bool]$node.botCapabilityAcknowledged
    $result.longConnectionSelected = [bool]$node.longConnectionSelected
    $result.eventsPublished = [bool]$node.eventsPublished
    $result.adminApprovalAcknowledged = [bool]$node.adminApprovalAcknowledged

    if (-not $result.enabled) {
        $result.status = "disabled"
        return [pscustomobject]$result
    }
    if (-not $result.botCapabilityAcknowledged -or
        -not $result.longConnectionSelected -or
        -not $result.eventsPublished -or
        -not $result.adminApprovalAcknowledged) {
        return [pscustomobject]$result
    }
    try {
        $mainSettings = Get-FeishuReadOnlySettings -Config $Config -RepositoryRoot $RepositoryRoot
        if ($null -eq $mainSettings -or [string]$mainSettings.status -cne "configured") {
            return [pscustomobject]$result
        }
    } catch {
        return [pscustomobject]$result
    }

    $result.status = "configured"
    return [pscustomobject]$result
}

function Enable-FeishuEventReceiverConfigTransactional {
    param(
        [string]$ConfigPath,
        [string]$RepositoryRoot,
        [scriptblock]$ConfigReader = { param($Path); Read-FeishuLocalConfig $Path },
        [scriptblock]$ConfigWriter = { param($Path, $Value); Write-FeishuLocalConfigAtomic $Path $Value }
    )

    $stage = "config"
    $commitAttempted = $false
    $original = $null
    try {
        $readValues = @(& $ConfigReader $ConfigPath)
        if ($readValues.Count -ne 1 -or $null -eq $readValues[0] -or
            -not ($readValues[0].valid -is [bool]) -or -not [bool]$readValues[0].valid -or
            $null -eq $readValues[0].value -or -not ($readValues[0].value -is [pscustomobject])) {
            throw "invalid"
        }
        $config = $readValues[0].value
        $main = Get-FeishuReadOnlySettings -Config $config -RepositoryRoot $RepositoryRoot
        if ($null -eq $main -or [string]$main.status -cne "configured") {
            throw "invalid"
        }

        $nodeProperty = $config.PSObject.Properties["feishuEventReceiver"]
        if ($null -ne $nodeProperty) {
            $current = Get-FeishuEventReceiverSettings -Config $config -RepositoryRoot $RepositoryRoot
            if ([bool]$current.enabled) {
                $stage = "already_enabled"
                throw "invalid"
            }
            if ([string]$current.status -cne "disabled") {
                throw "invalid"
            }
        }

        $originalJson = $config | ConvertTo-Json -Depth 64
        $original = $originalJson | ConvertFrom-Json
        $candidate = $originalJson | ConvertFrom-Json
        $newNode = New-FeishuEventReceiverNode -Enabled $true
        $candidateProperty = $candidate.PSObject.Properties["feishuEventReceiver"]
        if ($null -eq $candidateProperty) {
            $candidate | Add-Member -NotePropertyName "feishuEventReceiver" -NotePropertyValue $newNode
        } else {
            $candidate.feishuEventReceiver = $newNode
        }

        $stage = "config_commit"
        $commitAttempted = $true
        $writeValues = @(& $ConfigWriter $ConfigPath $candidate)
        if ($writeValues.Count -ne 1 -or -not ($writeValues[0] -is [bool]) -or -not [bool]$writeValues[0]) {
            throw "invalid"
        }
        $stage = "post_commit_verification"
        $confirmedValues = @(& $ConfigReader $ConfigPath)
        if ($confirmedValues.Count -ne 1 -or $null -eq $confirmedValues[0] -or
            -not ($confirmedValues[0].valid -is [bool]) -or -not [bool]$confirmedValues[0].valid -or
            $null -eq $confirmedValues[0].value -or
            [string](Get-FeishuEventReceiverSettings -Config $confirmedValues[0].value -RepositoryRoot $RepositoryRoot).status -cne "configured") {
            throw "invalid"
        }
        return [pscustomobject]@{ success = $true; stage = "complete"; rolledBack = $false }
    } catch {
        $rolledBack = $false
        if ($commitAttempted -and $null -ne $original) {
            try {
                $rollbackValues = @(& $ConfigWriter $ConfigPath $original)
                $rolledBack = ($rollbackValues.Count -eq 1 -and $rollbackValues[0] -is [bool] -and [bool]$rollbackValues[0])
            } catch {
                $rolledBack = $false
            }
        }
        return [pscustomobject]@{ success = $false; stage = [string]$stage; rolledBack = [bool]$rolledBack }
    }
}
