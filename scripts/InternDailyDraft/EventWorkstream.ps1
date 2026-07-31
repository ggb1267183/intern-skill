function ConvertTo-DedupIdentity {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $normalized = $Text.Trim().Replace("\", "/")
    $normalized = [regex]::Replace($normalized, '^\s*(?:[-*+]\s+|\d+[.)]\s+)', "")
    $normalized = [regex]::Replace($normalized, '^\s*\[[ xX]\]\s*', "")
    $normalized = [regex]::Replace($normalized, '\s+', " ")
    return $normalized.Trim().ToLowerInvariant()
}

function Get-StableEventHash {
    param([string]$Text)

    $identity = ConvertTo-DedupIdentity $Text
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($identity)
        $hash = $sha256.ComputeHash($bytes)
        return (($hash | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally {
        $sha256.Dispose()
    }
}

function New-StableEventKey {
    param(
        [string]$Source,
        [string]$RecordType,
        [object[]]$IdentityParts
    )

    $sourceIdentity = ConvertTo-DedupIdentity $Source
    $typeIdentity = ConvertTo-DedupIdentity $RecordType
    if ([string]::IsNullOrWhiteSpace($sourceIdentity) -or
        [string]::IsNullOrWhiteSpace($typeIdentity) -or
        -not $IdentityParts) {
        return ""
    }

    $partHashes = New-Object System.Collections.Generic.List[string]
    foreach ($part in @($IdentityParts)) {
        $partIdentity = ConvertTo-DedupIdentity ([string]$part)
        if ([string]::IsNullOrWhiteSpace($partIdentity)) {
            return ""
        }
        [void]$partHashes.Add((Get-StableEventHash $partIdentity))
    }
    return "$sourceIdentity|$typeIdentity|$($partHashes -join '|')"
}

function Get-ProjectTokens {
    param(
        [string]$Text,
        [string[]]$Candidates = @(),
        [int]$Limit = 6
    )

    $tokens = New-Object System.Collections.Generic.List[string]
    $ordered = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in @($Candidates + $script:InternProjectKeywords + $script:InternIncludeKeywords)) {
        $token = [string]$candidate
        if ($token.Length -ge 3 -and -not $ordered.Contains($token)) {
            [void]$ordered.Add($token)
        }
    }
    foreach ($match in [regex]::Matches([string]$Text, '\b[A-Za-z][A-Za-z0-9]+(?:[_-][A-Za-z0-9]+)+\b')) {
        $token = [string]$match.Value
        if ($token.Length -ge 3 -and -not $ordered.Contains($token)) {
            [void]$ordered.Add($token)
        }
    }

    foreach ($token in $ordered) {
        if (-not [string]::IsNullOrWhiteSpace($Text) -and
            $Text.IndexOf($token, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and
            -not $tokens.Contains($token)) {
            [void]$tokens.Add($token)
        }
        if ($tokens.Count -ge $Limit) {
            break
        }
    }
    return @($tokens.ToArray())
}

function New-InternEvent {
    param(
        [string]$Date,
        [string]$Source,
        [string]$Category,
        [string]$Actor,
        [string]$Title,
        [string]$Details = "",
        [string]$Evidence = "",
        [string]$Confidence = "",
        [bool]$Include = $true,
        [bool]$NeedsHumanReview = $false,
        [string]$Relevance = "",
        [string]$ArtifactType = "",
        [bool]$Related = $false,
        [string]$EventKey = "",
        [int]$DuplicateCount = 1,
        [ValidateSet("standard", "communication", "review_only")]
        [string]$ReportDisposition = "standard",
        [string]$EventFingerprint = "",
        [ValidateSet("source", "model")]
        [string]$SummaryOrigin = "source"
    )

    if ([string]::IsNullOrWhiteSpace($Category)) {
        $Category = Get-EventCategory "$Title`n$Details`n$Evidence"
    }
    if ([string]::IsNullOrWhiteSpace($Confidence)) {
        $Confidence = Get-DefaultConfidence $Source $Evidence
    }
    if ([string]::IsNullOrWhiteSpace($ArtifactType)) {
        $ArtifactType = Get-ArtifactType "$Title`n$Details`n$Evidence"
    }
    if ([string]::IsNullOrWhiteSpace($Relevance)) {
        $Relevance = Get-EventRelevance "$Title`n$Details`n$Evidence" $ArtifactType
    }
    if ($DuplicateCount -lt 1) {
        $DuplicateCount = 1
    }
    if ($ReportDisposition -eq "review_only") {
        $Include = $false
        $NeedsHumanReview = $true
    }

    [pscustomobject]@{
        date = $Date
        source = $Source
        confidence = $Confidence
        relevance = $Relevance
        category = $Category
        artifactType = $ArtifactType
        actor = $Actor
        title = $Title
        details = $Details
        evidence = $Evidence
        include = $Include
        needsHumanReview = $NeedsHumanReview
        related = $Related
        eventKey = $EventKey
        eventFingerprint = $EventFingerprint
        reportDisposition = $ReportDisposition
        summaryOrigin = $SummaryOrigin
        duplicateCount = $DuplicateCount
    }
}

function Remove-DuplicateInternEvents {
    param(
        [object[]]$Events,
        [object]$SourceStatus = $null,
        [bool]$Enabled = $true
    )

    $eventArray = @($Events)
    if ($null -ne $SourceStatus) {
        $SourceStatus.eventsCollected = $eventArray.Count
        $SourceStatus.eventsAfterDedup = $eventArray.Count
        $SourceStatus.duplicatesCollapsed = 0
        $SourceStatus.dedupKeyCollisions = 0
        if ($SourceStatus.PSObject.Properties.Name -contains "feishuCommunicationConflicts") {
            $SourceStatus.feishuCommunicationConflicts = 0
        }
    }
    if ($eventArray.Count -eq 0) {
        return $eventArray
    }

    # Pre-scan communication keys so a missing fingerprint is still compared when
    # another event with the same key has a fingerprint. This phase is mandatory
    # even when ordinary deduplication is disabled.
    $fingerprintedCommunicationKeys = @{}
    foreach ($event in $eventArray) {
        $isCommunication =
            (ConvertTo-DedupIdentity ([string]$event.source)) -eq "feishu" -and
            (ConvertTo-DedupIdentity ([string]$event.artifactType)) -eq "communication"
        if (-not $isCommunication) {
            continue
        }
        $eventKey = ""
        if ($event.PSObject.Properties.Name -contains "eventKey") {
            $eventKey = ConvertTo-DedupIdentity ([string]$event.eventKey)
        }
        $fingerprint = ""
        if ($event.PSObject.Properties.Name -contains "eventFingerprint") {
            $fingerprint = ([string]$event.eventFingerprint).Trim().ToLowerInvariant()
        }
        if (-not [string]::IsNullOrWhiteSpace($eventKey) -and
            -not [string]::IsNullOrWhiteSpace($fingerprint)) {
            $fingerprintedCommunicationKeys[$eventKey] = $true
        }
    }

    $result = New-Object System.Collections.Generic.List[object]
    $groups = @{}
    $communicationGroups = @{}

    foreach ($event in $eventArray) {
        $eventKey = ""
        if ($event.PSObject.Properties.Name -contains "eventKey") {
            $eventKey = ConvertTo-DedupIdentity ([string]$event.eventKey)
        }
        if ([string]::IsNullOrWhiteSpace($eventKey)) {
            [void]$result.Add($event)
            continue
        }

        $isCommunication =
            (ConvertTo-DedupIdentity ([string]$event.source)) -eq "feishu" -and
            (ConvertTo-DedupIdentity ([string]$event.artifactType)) -eq "communication"

        if ($isCommunication -and $fingerprintedCommunicationKeys.ContainsKey($eventKey)) {
            if (-not $communicationGroups.ContainsKey($eventKey)) {
                $communicationGroups[$eventKey] = [pscustomobject]@{
                    variants = @{}
                    retained = New-Object System.Collections.Generic.List[object]
                }
            }
            $group = $communicationGroups[$eventKey]
            $fingerprint = ""
            if ($event.PSObject.Properties.Name -contains "eventFingerprint") {
                $fingerprint = ([string]$event.eventFingerprint).Trim().ToLowerInvariant()
            }
            $variantKey = "missing"
            if (-not [string]::IsNullOrWhiteSpace($fingerprint)) {
                $variantKey = "fingerprint:$fingerprint"
            }

            if ($group.variants.ContainsKey($variantKey)) {
                if ($Enabled) {
                    $matchingEvent = $group.variants[$variantKey]
                    $incomingCount = 1
                    if ($event.PSObject.Properties.Name -contains "duplicateCount") {
                        $incomingCount = [Math]::Max(1, [int]$event.duplicateCount)
                    }
                    $matchingEvent.duplicateCount = [Math]::Max(1, [int]$matchingEvent.duplicateCount) + $incomingCount
                    $forceReviewOnly =
                        ($matchingEvent.PSObject.Properties.Name -contains "reportDisposition" -and $matchingEvent.reportDisposition -eq "review_only") -or
                        ($event.PSObject.Properties.Name -contains "reportDisposition" -and $event.reportDisposition -eq "review_only") -or
                        $group.variants.Count -gt 1
                    if ($forceReviewOnly) {
                        $matchingEvent.include = $false
                        $matchingEvent.needsHumanReview = $true
                        if ($matchingEvent.PSObject.Properties.Name -contains "reportDisposition") {
                            $matchingEvent.reportDisposition = "review_only"
                        } else {
                            $matchingEvent | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                        }
                    } else {
                        $matchingEvent.include = [bool]($matchingEvent.include -or $event.include)
                        $matchingEvent.needsHumanReview = [bool]($matchingEvent.needsHumanReview -or $event.needsHumanReview)
                    }
                    $matchingEvent.related = [bool]($matchingEvent.related -or $event.related)
                    if ($null -ne $SourceStatus) {
                        $SourceStatus.duplicatesCollapsed += $incomingCount
                    }
                    continue
                }
                if ($group.variants.Count -gt 1) {
                    $event.include = $false
                    $event.needsHumanReview = $true
                    if ($event.PSObject.Properties.Name -contains "reportDisposition") {
                        $event.reportDisposition = "review_only"
                    } else {
                        $event | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                    }
                }
                [void]$group.retained.Add($event)
                [void]$result.Add($event)
                continue
            }

            if ($group.variants.Count -gt 0) {
                foreach ($candidate in $group.retained) {
                    $candidate.include = $false
                    $candidate.needsHumanReview = $true
                    if ($candidate.PSObject.Properties.Name -contains "reportDisposition") {
                        $candidate.reportDisposition = "review_only"
                    } else {
                        $candidate | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                    }
                }
                $event.include = $false
                $event.needsHumanReview = $true
                if ($event.PSObject.Properties.Name -contains "reportDisposition") {
                    $event.reportDisposition = "review_only"
                } else {
                    $event | Add-Member -NotePropertyName reportDisposition -NotePropertyValue "review_only" -Force
                }
                if ($null -ne $SourceStatus) {
                    $SourceStatus.dedupKeyCollisions++
                    if ($SourceStatus.PSObject.Properties.Name -contains "feishuCommunicationConflicts") {
                        $SourceStatus.feishuCommunicationConflicts++
                    }
                }
            }

            $group.variants[$variantKey] = $event
            [void]$group.retained.Add($event)
            [void]$result.Add($event)
            continue
        }

        if (-not $Enabled) {
            [void]$result.Add($event)
            continue
        }

        if (-not $groups.ContainsKey($eventKey)) {
            $groups[$eventKey] = New-Object System.Collections.Generic.List[object]
        }

        $matchingEvent = $null
        foreach ($candidate in $groups[$eventKey]) {
            $sameIdentity =
                (ConvertTo-DedupIdentity ([string]$candidate.source)) -eq (ConvertTo-DedupIdentity ([string]$event.source)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.actor)) -eq (ConvertTo-DedupIdentity ([string]$event.actor)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.category)) -eq (ConvertTo-DedupIdentity ([string]$event.category)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.artifactType)) -eq (ConvertTo-DedupIdentity ([string]$event.artifactType)) -and
                (ConvertTo-DedupIdentity ([string]$candidate.title)) -eq (ConvertTo-DedupIdentity ([string]$event.title))
            if ($sameIdentity) {
                $matchingEvent = $candidate
                break
            }
        }

        if ($null -ne $matchingEvent) {
            $incomingCount = 1
            if ($event.PSObject.Properties.Name -contains "duplicateCount") {
                $incomingCount = [Math]::Max(1, [int]$event.duplicateCount)
            }
            $matchingEvent.duplicateCount = [Math]::Max(1, [int]$matchingEvent.duplicateCount) + $incomingCount
            $matchingEvent.include = [bool]($matchingEvent.include -or $event.include)
            $matchingEvent.needsHumanReview = [bool]($matchingEvent.needsHumanReview -or $event.needsHumanReview)
            $matchingEvent.related = [bool]($matchingEvent.related -or $event.related)
            if ($null -ne $SourceStatus) {
                $SourceStatus.duplicatesCollapsed += $incomingCount
            }
            continue
        }

        if ($groups[$eventKey].Count -gt 0) {
            foreach ($candidate in $groups[$eventKey]) {
                $candidate.needsHumanReview = $true
            }
            $event.needsHumanReview = $true
            if ($null -ne $SourceStatus) {
                $SourceStatus.dedupKeyCollisions++
            }
        }

        [void]$groups[$eventKey].Add($event)
        [void]$result.Add($event)
    }

    if ($null -ne $SourceStatus) {
        $SourceStatus.eventsAfterDedup = $result.Count
        if ($SourceStatus.PSObject.Properties.Name -contains "feishuCommunicationConflicts" -and
            $SourceStatus.feishuCommunicationConflicts -gt 0 -and
            $SourceStatus.feishuCommunicationStatus -eq "loaded") {
            $SourceStatus.feishuCommunicationStatus = "partial"
        }
    }
    return @($result.ToArray())
}

function Set-RelatedEvents {
    param([object[]]$Events)

    $referenceCorpora = [ordered]@{
        git = New-Object System.Collections.Generic.List[string]
        codex = New-Object System.Collections.Generic.List[string]
    }
    foreach ($event in @($Events)) {
        $sourceIdentity = ConvertTo-DedupIdentity ([string]$event.source)
        if ($referenceCorpora.Contains($sourceIdentity)) {
            [void]$referenceCorpora[$sourceIdentity].Add((Get-EventFilterText $event))
        }
    }

    $tokensBySource = @{}
    foreach ($sourceIdentity in @($referenceCorpora.Keys)) {
        $corpusText = $referenceCorpora[$sourceIdentity] -join "`n"
        $tokensBySource[$sourceIdentity] = @(Get-ProjectTokens $corpusText @() 12)
    }

    foreach ($event in @($Events)) {
        $eventSourceIdentity = ConvertTo-DedupIdentity ([string]$event.source)
        $text = Get-EventFilterText $event
        foreach ($referenceSourceIdentity in @($referenceCorpora.Keys)) {
            if ($eventSourceIdentity -eq $referenceSourceIdentity) {
                continue
            }
            foreach ($token in @($tokensBySource[$referenceSourceIdentity])) {
                if ($text.IndexOf($token, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $event.related = $true
                    break
                }
            }
            if ($event.related) {
                break
            }
        }
    }

    return @($Events)
}

# v0.12 non-lossy event ledger and derived workstream view.
#
# The v0.11 functions above intentionally remain unchanged for seam
# characterization.  Integration must opt in to the v0.12 functions below.

function Get-InternV012PropertyValue {
    param(
        [object]$InputObject,
        [string]$Name,
        [object]$Default = $null
    )

    if ($null -eq $InputObject) {
        return $Default
    }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $Default
    }
    return $property.Value
}

function Get-InternV012StableId {
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern("^[a-z][a-z0-9]{1,11}$")]
        [string]$Namespace,

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Parts
    )

    if (-not $Parts -or @($Parts).Count -eq 0) {
        throw "Stable identity input is unavailable."
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append("intern-skill/v0.12|")
    [void]$builder.Append($Namespace)
    [void]$builder.Append("|")
    foreach ($part in @($Parts)) {
        $value = ""
        if ($null -ne $part) {
            $value = ([string]$part).Normalize([Text.NormalizationForm]::FormC)
        }
        [void]$builder.Append($value.Length)
        [void]$builder.Append(":")
        [void]$builder.Append($value)
        [void]$builder.Append("|")
    }

    $sha256 = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($builder.ToString())
        $hash = $sha256.ComputeHash($bytes)
        $hex = (($hash | ForEach-Object { $_.ToString("x2") }) -join "")
        return "${Namespace}:$hex"
    } finally {
        $sha256.Dispose()
    }
}

function Test-InternV012SafeIdentifier {
    param([object]$Value)

    if ($null -eq $Value) {
        return $false
    }
    return ([string]$Value -cmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$')
}

function Test-InternV012UnsafeText {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $false
    }

    return (
        $Text -match '[A-Za-z]:[\\/]' -or
        $Text -match '\\\\[^\\\s]+\\' -or
        $Text -match '(?i)/(?:home|users)/[^/\s]+/' -or
        $Text -match '(?i)https?://' -or
        $Text -match '(?i)\b(?:ou|oc|om|on|cli|app|chat|msg|user|tenant)_[A-Za-z0-9_-]{6,}\b' -or
        $Text -match '\b[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}\b' -or
        $Text -match '(?i)(?<![A-Za-z0-9])Bearer[ \t]+[A-Za-z0-9._~+/=-]{8,}(?![A-Za-z0-9])' -or
        $Text -match '(?<![A-Za-z0-9])[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?![A-Za-z0-9])' -or
        $Text -match '(?i)(?<![A-Za-z0-9])(?:sk-(?:proj-|svcacct-)?|gh[pousr]_|xox[baprs]-|AIza)[A-Za-z0-9_-]{12,}(?![A-Za-z0-9])' -or
        $Text -match '(?<![A-Z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Z0-9])' -or
        $Text -match '(?i)(?<![A-Za-z0-9])(?:(?:[sr]k|pk)_(?:live|test)_|npm_|hf_|glpat-|pypi-)[A-Za-z0-9_-]{12,}(?![A-Za-z0-9])' -or
        $Text -match '(?i)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----' -or
        $Text -match '(?i)(?<![A-Za-z0-9_])(?:aws[_-]?(?:access[_-]?key(?:[_-]?id)?|secret[_-]?access[_-]?key|session[_-]?token)|access[_-]?key(?:[_-]?id)?|client[_-]?secret|refresh[_-]?token|access[_-]?token|private[_-]?key|account[_-]?key|connection[_-]?string|token|password|passwd|secret|api[_-]?key|authorization)(?![A-Za-z0-9_])\s*[:=]\s*\S+' -or
        $Text -match '(?im)^\s*(?:at\s+\S+.*(?:line\s+\d+)?|CategoryInfo\s*:|FullyQualifiedErrorId\s*:|ScriptStackTrace\s*:)' -or
        $Text -match '(?im)^\s*在\s+.+位置\s+行:\d+'
    )
}

function ConvertTo-InternV012SafeText {
    param(
        [string]$Text,
        [int]$MaxLength,
        [bool]$SingleLine = $false,
        [string]$Fallback = ""
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $Fallback
    }

    $clean = $Text.Normalize([Text.NormalizationForm]::FormC)
    $clean = [regex]::Replace($clean, '(?im)^\s*(?:at\s+\S+.*(?:line\s+\d+)?|CategoryInfo\s*:.*|FullyQualifiedErrorId\s*:.*|ScriptStackTrace\s*:.*)$', '[diagnostic omitted]')
    $clean = [regex]::Replace($clean, '(?im)^\s*在\s+.+位置\s+行:\d+.*$', '[diagnostic omitted]')
    $clean = [regex]::Replace($clean, '(?is)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)', '[credential]')
    $clean = [regex]::Replace($clean, '(?i)(?<![A-Za-z0-9_])(?:aws[_-]?(?:access[_-]?key(?:[_-]?id)?|secret[_-]?access[_-]?key|session[_-]?token)|access[_-]?key(?:[_-]?id)?|client[_-]?secret|refresh[_-]?token|access[_-]?token|private[_-]?key|account[_-]?key|connection[_-]?string|token|password|passwd|secret|api[_-]?key|authorization)(?![A-Za-z0-9_])\s*[:=]\s*[^\s，。；;]+', '[credential]')
    $clean = [regex]::Replace($clean, '(?i)(?<![A-Za-z0-9])Bearer[ \t]+[A-Za-z0-9._~+/=-]{8,}(?![A-Za-z0-9])', '[credential]')
    $clean = [regex]::Replace($clean, '(?<![A-Za-z0-9])[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?![A-Za-z0-9])', '[credential]')
    $clean = [regex]::Replace($clean, '(?i)(?<![A-Za-z0-9])(?:sk-(?:proj-|svcacct-)?|gh[pousr]_|xox[baprs]-|AIza)[A-Za-z0-9_-]{12,}(?![A-Za-z0-9])', '[credential]')
    $clean = [regex]::Replace($clean, '(?<![A-Z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Z0-9])', '[credential]')
    $clean = [regex]::Replace($clean, '(?i)(?<![A-Za-z0-9])(?:(?:[sr]k|pk)_(?:live|test)_|npm_|hf_|glpat-|pypi-)[A-Za-z0-9_-]{12,}(?![A-Za-z0-9])', '[credential]')
    $clean = [regex]::Replace($clean, 'https?://[^\s，。；;]+', '[url]', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $clean = [regex]::Replace($clean, '[A-Za-z]:[\\/][^\s，。；;]+', '[local path]')
    $clean = [regex]::Replace($clean, '\\\\[^\\\s]+\\[^\s，。；;]+', '[local path]')
    $clean = [regex]::Replace($clean, '(?i)/(?:home|users)/[^/\s]+/[^\s，。；;]+', '[local path]')
    $clean = [regex]::Replace($clean, '(?i)\b(?:ou|oc|om|on|cli|app|chat|msg|user|tenant)_[A-Za-z0-9_-]{6,}\b', '[external id]')
    $clean = [regex]::Replace($clean, '\b[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}\b', '[external id]')
    $clean = [regex]::Replace($clean, '\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b', '[email]', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $clean = [regex]::Replace($clean, '(?<!\d)(?:\+?86[- ]?)?1[3-9]\d{9}(?!\d)', '[phone]')
    $clean = [regex]::Replace($clean, '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]', ' ')
    $clean = $clean -replace "`r`n?", "`n"

    if ($SingleLine) {
        $clean = [regex]::Replace($clean, '\s+', ' ').Trim()
    } else {
        $safeLines = New-Object System.Collections.Generic.List[string]
        foreach ($line in ($clean -split "`n")) {
            $safeLine = [regex]::Replace($line, '[\t ]+', ' ').Trim()
            if (-not [string]::IsNullOrWhiteSpace($safeLine)) {
                [void]$safeLines.Add($safeLine)
            }
        }
        $clean = $safeLines -join "`n"
    }

    if ([string]::IsNullOrWhiteSpace($clean)) {
        return $Fallback
    }
    if ($MaxLength -gt 0 -and $clean.Length -gt $MaxLength) {
        if ($MaxLength -le 3) {
            return $clean.Substring(0, $MaxLength)
        }
        return $clean.Substring(0, $MaxLength - 3) + "..."
    }
    return $clean
}

function ConvertTo-InternV012Timestamp {
    param(
        [object]$Value,
        [bool]$AllowNull = $true
    )

    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) {
        if ($AllowNull) {
            return $null
        }
        throw "Timestamp is unavailable."
    }

    $timestampText = ([string]$Value).Trim()
    if ($timestampText -cnotmatch '(?:Z|[+-]\d{2}:\d{2})$') {
        throw "Timestamp is invalid."
    }
    $parsed = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse(
        $timestampText,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AllowWhiteSpaces,
        [ref]$parsed
    )) {
        throw "Timestamp is invalid."
    }
    return $parsed.ToUniversalTime().ToString(
        "yyyy-MM-ddTHH:mm:ss.fffffffZ",
        [Globalization.CultureInfo]::InvariantCulture
    )
}

function Test-InternV012Date {
    param([string]$Value)

    $parsed = [datetime]::MinValue
    return [datetime]::TryParseExact(
        $Value,
        "yyyy-MM-dd",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None,
        [ref]$parsed
    )
}

function ConvertTo-InternV012SourceType {
    param([object]$Value)

    $sourceType = ([string]$Value).Trim().ToLowerInvariant()
    if (@(
        "git", "codex", "manual_notes", "feishu_manual",
        "feishu_communication", "feishu_polling", "feishu_event", "github"
    ) -ccontains $sourceType) {
        return $sourceType
    }
    return "unknown"
}

function ConvertTo-InternV012SafeEventKey {
    param(
        [object]$Value,
        [string]$SourceType,
        [string]$SourceOccurrenceId,
        [string]$FallbackIdentity
    )

    $candidate = ""
    if ($null -ne $Value) {
        $candidate = ([string]$Value).Normalize([Text.NormalizationForm]::FormC).Trim()
    }
    if (-not [string]::IsNullOrWhiteSpace($candidate) -and
        $candidate -cmatch '^[A-Za-z0-9][A-Za-z0-9._:|+-]{0,511}$' -and
        -not (Test-InternV012UnsafeText $candidate)) {
        return $candidate
    }
    return Get-InternV012StableId "key" @($SourceType, $SourceOccurrenceId, $FallbackIdentity)
}

function Get-InternV012ReasonCodes {
    param([object[]]$Values)

    $allowed = @(
        "report_disposition_communication",
        "report_disposition_review_only",
        "exclude_keyword",
        "low_relevance",
        "include_keyword",
        "high_relevance",
        "no_include_match",
        "exact_duplicate",
        "dedup_key_collision",
        "source_withdrawn",
        "source_superseded",
        "source_invalid",
        "policy_blocked",
        "not_observed_current_generation",
        "legacy_compatibility",
        "explicit_resolution",
        "completion_verification"
    )
    return @(
        @($Values) |
            ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } |
            Where-Object { $allowed -ccontains $_ } |
            Sort-Object -Unique
    )
}

function Add-InternV012ReasonCode {
    param(
        [object]$Event,
        [string]$ReasonCode
    )

    $Event.reasonCodes = @(Get-InternV012ReasonCodes (@($Event.reasonCodes) + @($ReasonCode)))
}

function ConvertTo-InternV012EvidenceRefs {
    param(
        [object[]]$EvidenceRefs,
        [string]$SourceOccurrenceId,
        [string]$DefaultObservedAt
    )

    $allowedKinds = @(
        "source_record", "commit", "workspace_change", "session",
        "message_candidate", "manual_note", "test_result"
    )
    $result = New-Object System.Collections.Generic.List[object]
    $ordinal = 0
    foreach ($item in @($EvidenceRefs)) {
        $kind = ([string](Get-InternV012PropertyValue $item "kind" "source_record")).Trim().ToLowerInvariant()
        if (-not ($allowedKinds -ccontains $kind)) {
            $kind = "source_record"
        }
        $locatorIdentity = [string](Get-InternV012PropertyValue $item "locatorIdentity" "")
        if ([string]::IsNullOrWhiteSpace($locatorIdentity)) {
            $locatorIdentity = [string](Get-InternV012PropertyValue $item "safeLocator" "evidence-$ordinal")
        }
        $safeLocator = Get-InternV012StableId "loc" @($SourceOccurrenceId, $kind, $locatorIdentity, $ordinal)
        $evidenceId = Get-InternV012StableId "evd" @($SourceOccurrenceId, $kind, $safeLocator)
        $observedAt = $DefaultObservedAt
        $candidateObservedAt = Get-InternV012PropertyValue $item "observedAt" $null
        if ($null -ne $candidateObservedAt -and -not [string]::IsNullOrWhiteSpace([string]$candidateObservedAt)) {
            $observedAt = ConvertTo-InternV012Timestamp $candidateObservedAt $false
        }
        [void]$result.Add([pscustomobject][ordered]@{
            evidenceId = $evidenceId
            kind = $kind
            safeLocator = $safeLocator
            observedAt = $observedAt
        })
        $ordinal++
    }
    return @($result.ToArray() | Sort-Object evidenceId)
}

function New-InternV012LedgerEvent {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Occurrence,

        [Parameter(Mandatory = $true)]
        [string]$Date
    )

    if (-not (Test-InternV012Date $Date)) {
        throw "Ledger date is invalid."
    }

    $sourceInstanceKey = [string](Get-InternV012PropertyValue $Occurrence "sourceInstanceKey" "")
    $sourceRecordKey = [string](Get-InternV012PropertyValue $Occurrence "sourceRecordKey" "")
    $occurrenceKey = [string](Get-InternV012PropertyValue $Occurrence "occurrenceKey" "")
    if ([string]::IsNullOrWhiteSpace($sourceInstanceKey) -or
        [string]::IsNullOrWhiteSpace($sourceRecordKey) -or
        [string]::IsNullOrWhiteSpace($occurrenceKey)) {
        throw "Stable source occurrence identity is unavailable."
    }

    $sourceType = ConvertTo-InternV012SourceType (Get-InternV012PropertyValue $Occurrence "sourceType" "")
    $sourceInstanceId = Get-InternV012StableId "src" @($sourceType, $sourceInstanceKey)
    $sourceRecordId = Get-InternV012StableId "rec" @($sourceType, $sourceInstanceKey, $sourceRecordKey)
    $sourceOccurrenceId = Get-InternV012StableId "occ" @(
        $sourceType,
        $sourceInstanceKey,
        $sourceRecordKey,
        $occurrenceKey
    )

    $safetyProperty = $Occurrence.PSObject.Properties["contentSafetySanitized"]
    $trustedContent = (
        $null -ne $safetyProperty -and
        $safetyProperty.Value -is [bool] -and
        [bool]$safetyProperty.Value
    )

    $rawTitle = [string](Get-InternV012PropertyValue $Occurrence "title" "")
    $rawDetails = [string](Get-InternV012PropertyValue $Occurrence "details" "")
    $rawCategory = [string](Get-InternV012PropertyValue $Occurrence "category" "general")
    $rawArtifactType = [string](Get-InternV012PropertyValue $Occurrence "artifactType" "unknown")

    if ($trustedContent) {
        $title = ConvertTo-InternV012SafeText $rawTitle 200 $true "[untitled safe event]"
        $details = ConvertTo-InternV012SafeText $rawDetails 2000 $false ""
        $category = ConvertTo-InternV012SafeText $rawCategory 64 $true "general"
        $artifactType = ConvertTo-InternV012SafeText $rawArtifactType 64 $true "unknown"
    } else {
        $title = "[invalid source occurrence]"
        $details = ""
        $category = "invalid"
        $artifactType = "unknown"
    }

    $eventKey = ConvertTo-InternV012SafeEventKey `
        (Get-InternV012PropertyValue $Occurrence "eventKey" "") `
        $sourceType `
        $sourceOccurrenceId `
        "$category|$artifactType|$title"
    $eventId = Get-InternV012StableId "evt" @($sourceOccurrenceId, $eventKey)

    $actor = ([string](Get-InternV012PropertyValue $Occurrence "actor" "unknown")).Trim().ToLowerInvariant()
    if (-not (@("human", "agent", "system", "unknown") -ccontains $actor)) {
        $actor = "unknown"
    }
    $confidence = ([string](Get-InternV012PropertyValue $Occurrence "confidence" "unknown")).Trim().ToLowerInvariant()
    if (-not (@("high", "medium", "low", "unknown") -ccontains $confidence)) {
        $confidence = "unknown"
    }
    $relevance = ([string](Get-InternV012PropertyValue $Occurrence "relevance" "unknown")).Trim().ToLowerInvariant()
    if (-not (@("high", "medium", "low", "unknown") -ccontains $relevance)) {
        $relevance = "unknown"
    }
    $reportDisposition = ([string](Get-InternV012PropertyValue $Occurrence "reportDisposition" "standard")).Trim().ToLowerInvariant()
    if (-not (@("standard", "communication", "review_only") -ccontains $reportDisposition)) {
        $reportDisposition = "standard"
    }
    $evidenceOrigin = ([string](Get-InternV012PropertyValue $Occurrence "evidenceOrigin" "source")).Trim().ToLowerInvariant()
    if (-not (@("source", "model", "human_confirmation") -ccontains $evidenceOrigin)) {
        $evidenceOrigin = "source"
    }

    $validityState = ([string](Get-InternV012PropertyValue $Occurrence "validityState" "current")).Trim().ToLowerInvariant()
    if (-not (@("current", "withdrawn", "superseded", "excluded", "invalid") -ccontains $validityState)) {
        $validityState = "invalid"
    }
    if (-not $trustedContent -or $sourceType -eq "unknown") {
        $validityState = "invalid"
    }

    $visibility = ([string](Get-InternV012PropertyValue $Occurrence "visibility" "eligible")).Trim().ToLowerInvariant()
    if (-not (@("eligible", "review_only", "excluded") -ccontains $visibility)) {
        $visibility = "review_only"
    }
    if ($validityState -eq "excluded") {
        $visibility = "excluded"
    } elseif ($validityState -eq "invalid") {
        $visibility = "review_only"
    } elseif ($reportDisposition -eq "review_only") {
        $visibility = "review_only"
    }

    $reasonCodes = @(Get-InternV012ReasonCodes (Get-InternV012PropertyValue $Occurrence "reasonCodes" @()))
    if ($validityState -eq "invalid") {
        $reasonCodes = @(Get-InternV012ReasonCodes (@($reasonCodes) + @("source_invalid")))
    } elseif ($validityState -eq "withdrawn") {
        $reasonCodes = @(Get-InternV012ReasonCodes (@($reasonCodes) + @("source_withdrawn")))
    } elseif ($validityState -eq "superseded") {
        $reasonCodes = @(Get-InternV012ReasonCodes (@($reasonCodes) + @("source_superseded")))
    } elseif ($validityState -eq "excluded" -and -not ($reasonCodes -ccontains "exclude_keyword")) {
        $reasonCodes = @(Get-InternV012ReasonCodes (@($reasonCodes) + @("exclude_keyword")))
    }
    if ($reportDisposition -eq "communication") {
        $reasonCodes = @(Get-InternV012ReasonCodes (@($reasonCodes) + @("report_disposition_communication")))
    } elseif ($reportDisposition -eq "review_only") {
        $reasonCodes = @(Get-InternV012ReasonCodes (@($reasonCodes) + @("report_disposition_review_only")))
    }

    $occurredAt = $null
    $rawOccurredAt = Get-InternV012PropertyValue $Occurrence "occurredAt" $null
    if ($null -ne $rawOccurredAt -and -not [string]::IsNullOrWhiteSpace([string]$rawOccurredAt)) {
        $occurredAt = ConvertTo-InternV012Timestamp $rawOccurredAt $false
    }
    $defaultObservedAt = $occurredAt
    if ($null -eq $defaultObservedAt) {
        $defaultObservedAt = ConvertTo-InternV012Timestamp "${Date}T00:00:00Z" $false
    }
    $evidenceRefs = @(ConvertTo-InternV012EvidenceRefs `
        (Get-InternV012PropertyValue $Occurrence "evidenceRefs" @()) `
        $sourceOccurrenceId `
        $defaultObservedAt)

    $stableProjectKeyId = $null
    $stableProjectKey = [string](Get-InternV012PropertyValue $Occurrence "stableProjectKey" "")
    if (-not [string]::IsNullOrWhiteSpace($stableProjectKey)) {
        $stableProjectKeyId = Get-InternV012StableId "prj" @($stableProjectKey)
    }

    $supersedesEventId = Get-InternV012PropertyValue $Occurrence "supersedesEventId" $null
    if ($null -ne $supersedesEventId -and -not (Test-InternV012SafeIdentifier $supersedesEventId)) {
        throw "Event lineage is invalid."
    }
    $withdrawsEventId = Get-InternV012PropertyValue $Occurrence "withdrawsEventId" $null
    if ($null -ne $withdrawsEventId -and -not (Test-InternV012SafeIdentifier $withdrawsEventId)) {
        throw "Event lineage is invalid."
    }
    $resolvesEventIds = @(
        @(Get-InternV012PropertyValue $Occurrence "resolvesEventIds" @()) |
            Where-Object { Test-InternV012SafeIdentifier $_ } |
            ForEach-Object { [string]$_ } |
            Sort-Object -Unique
    )

    $inputVersion = ([string](Get-InternV012PropertyValue $Occurrence "inputVersion" "v0.12")).Trim()
    if (-not (@("v0.10", "v0.11", "v0.12") -ccontains $inputVersion)) {
        $inputVersion = "v0.12"
    }
    $manualWorkflow = ([string](Get-InternV012PropertyValue $Occurrence "manualWorkflow" "not_applicable")).Trim()
    if (-not (@("not_applicable", "manual_note", "manual_communication") -ccontains $manualWorkflow)) {
        $manualWorkflow = "not_applicable"
    }

    $contentFingerprint = Get-InternV012StableId "fp" @(
        $Date,
        $occurredAt,
        $actor,
        $category,
        $artifactType,
        $title,
        $details,
        $confidence,
        $relevance,
        $reportDisposition,
        $evidenceOrigin,
        $stableProjectKeyId
    )

    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        eventId = $eventId
        sourceOccurrenceId = $sourceOccurrenceId
        eventKey = $eventKey
        contentFingerprint = $contentFingerprint
        date = $Date
        occurredAt = $occurredAt
        sourceType = $sourceType
        sourceInstanceId = $sourceInstanceId
        sourceRecordId = $sourceRecordId
        stableProjectKeyId = $stableProjectKeyId
        actor = $actor
        category = $category
        artifactType = $artifactType
        title = $title
        details = $details
        confidence = $confidence
        relevance = $relevance
        reportDisposition = $reportDisposition
        evidenceOrigin = $evidenceOrigin
        validityState = $validityState
        dedupState = "unique"
        visibility = $visibility
        reasonCodes = @($reasonCodes)
        evidenceRefs = @($evidenceRefs)
        lineage = [pscustomobject][ordered]@{
            duplicateOfEventId = $null
            duplicateEventIds = @()
            collisionGroupId = $null
            supersedesEventId = $supersedesEventId
            supersededByEventId = $null
            withdrawsEventId = $withdrawsEventId
            withdrawnByEventId = $null
            withdrawalSourceOccurrenceId = $null
            resolvesEventIds = @($resolvesEventIds)
        }
        contentSafety = [pscustomobject][ordered]@{
            sanitized = $true
            containsRawPrivateContent = $false
            sourcePayloadRetained = $false
            safetyVersion = "0.12"
        }
        legacyCompatibility = [pscustomobject][ordered]@{
            inputVersion = $inputVersion
            eventKeyPreserved = [bool](
                -not [string]::IsNullOrWhiteSpace([string](Get-InternV012PropertyValue $Occurrence "eventKey" "")) -and
                [string]::Equals(
                    $eventKey,
                    [string](Get-InternV012PropertyValue $Occurrence "eventKey" ""),
                    [StringComparison]::Ordinal
                )
            )
            manualWorkflow = $manualWorkflow
        }
    }
}

function ConvertTo-InternEventLedger {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Occurrences,

        [Parameter(Mandatory = $true)]
        [string]$Date
    )

    $events = New-Object System.Collections.Generic.List[object]
    $occurrenceIds = @{}
    foreach ($occurrence in @($Occurrences)) {
        $event = New-InternV012LedgerEvent $occurrence $Date
        if ($occurrenceIds.ContainsKey([string]$event.sourceOccurrenceId)) {
            throw "Source occurrence identity is not unique."
        }
        $occurrenceIds[[string]$event.sourceOccurrenceId] = $true
        [void]$events.Add($event)
    }

    return @(Resolve-InternV012LedgerDedup -Events @($events.ToArray()))
}

function Resolve-InternV012LedgerDedup {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Events
    )

    $eventIds = @{}
    foreach ($event in @($Events)) {
        if ($eventIds.ContainsKey([string]$event.eventId)) {
            throw "Ledger event identity is not unique."
        }
        $eventIds[[string]$event.eventId] = $true
        if ([string]$event.validityState -cne "current") {
            continue
        }
        $event.dedupState = "unique"
        $event.lineage.duplicateOfEventId = $null
        $event.lineage.duplicateEventIds = @()
        $event.lineage.collisionGroupId = $null
        $event.reasonCodes = @(
            @($event.reasonCodes) |
                Where-Object { $_ -cnotin @("exact_duplicate", "dedup_key_collision") } |
                Sort-Object -Unique
        )
    }

    $groups = @{}
    foreach ($event in @($Events)) {
        if ($event.validityState -cne "current") {
            continue
        }
        $groupKey = "$($event.sourceType)|$($event.sourceInstanceId)|$($event.eventKey)"
        if (-not $groups.ContainsKey($groupKey)) {
            $groups[$groupKey] = New-Object System.Collections.Generic.List[object]
        }
        [void]$groups[$groupKey].Add($event)
    }

    foreach ($groupKey in @($groups.Keys | Sort-Object)) {
        $members = @($groups[$groupKey].ToArray() | Sort-Object eventId)
        if ($members.Count -le 1) {
            continue
        }
        $fingerprints = @($members | ForEach-Object { [string]$_.contentFingerprint } | Sort-Object -Unique)
        if ($fingerprints.Count -eq 1) {
            $canonical = $members[0]
            $duplicates = @($members | Select-Object -Skip 1)
            $canonical.dedupState = "canonical"
            $canonical.lineage.duplicateEventIds = @($duplicates | ForEach-Object { [string]$_.eventId } | Sort-Object)
            Add-InternV012ReasonCode $canonical "exact_duplicate"
            foreach ($duplicate in $duplicates) {
                $duplicate.dedupState = "duplicate"
                $duplicate.lineage.duplicateOfEventId = [string]$canonical.eventId
                Add-InternV012ReasonCode $duplicate "exact_duplicate"
            }
            continue
        }

        $collisionGroupId = Get-InternV012StableId "col" @($groupKey)
        foreach ($member in $members) {
            $member.dedupState = "collision"
            $member.visibility = "review_only"
            $member.lineage.collisionGroupId = $collisionGroupId
            Add-InternV012ReasonCode $member "dedup_key_collision"
        }
    }

    return @($Events | Sort-Object eventId)
}

function Set-InternEventSupersession {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [string]$SupersededEventId,

        [Parameter(Mandatory = $true)]
        [string]$ReplacementEventId
    )

    $oldEvent = @($Events | Where-Object { [string]$_.eventId -ceq $SupersededEventId })
    $newEvent = @($Events | Where-Object { [string]$_.eventId -ceq $ReplacementEventId })
    if ($oldEvent.Count -ne 1 -or $newEvent.Count -ne 1 -or
        [string]::Equals($SupersededEventId, $ReplacementEventId, [StringComparison]::Ordinal)) {
        throw "Supersession lineage is invalid."
    }
    if ($newEvent[0].validityState -cne "current") {
        throw "Supersession replacement is invalid."
    }

    $oldEvent[0].validityState = "superseded"
    $oldEvent[0].lineage.supersededByEventId = $ReplacementEventId
    $newEvent[0].lineage.supersedesEventId = $SupersededEventId
    Add-InternV012ReasonCode $oldEvent[0] "source_superseded"
    return @($Events | Sort-Object eventId)
}

function Set-InternEventWithdrawal {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [string]$WithdrawnEventId,

        [Parameter(Mandatory = $true)]
        [string]$WithdrawalEventId
    )

    $target = @($Events | Where-Object { [string]$_.eventId -ceq $WithdrawnEventId })
    $withdrawal = @($Events | Where-Object { [string]$_.eventId -ceq $WithdrawalEventId })
    if ($target.Count -ne 1 -or $withdrawal.Count -ne 1 -or
        [string]::Equals($WithdrawnEventId, $WithdrawalEventId, [StringComparison]::Ordinal)) {
        throw "Withdrawal lineage is invalid."
    }

    $target[0].validityState = "withdrawn"
    $target[0].lineage.withdrawnByEventId = $WithdrawalEventId
    $target[0].lineage.withdrawalSourceOccurrenceId = [string]$withdrawal[0].sourceOccurrenceId
    $withdrawal[0].validityState = "withdrawn"
    $withdrawal[0].lineage.withdrawsEventId = $WithdrawnEventId
    Add-InternV012ReasonCode $target[0] "source_withdrawn"
    Add-InternV012ReasonCode $withdrawal[0] "source_withdrawn"
    return @($Events | Sort-Object eventId)
}

function Set-InternEventResolutionLineage {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [string]$ResolutionEventId,

        [Parameter(Mandatory = $true)]
        [string[]]$ResolvedEventIds
    )

    $resolution = @($Events | Where-Object { [string]$_.eventId -ceq $ResolutionEventId })
    if ($resolution.Count -ne 1 -or $resolution[0].validityState -cne "current") {
        throw "Resolution lineage is invalid."
    }
    $knownIds = @{}
    foreach ($event in @($Events)) {
        $knownIds[[string]$event.eventId] = $true
    }
    $resolved = @(
        @($ResolvedEventIds) |
            Where-Object { $knownIds.ContainsKey([string]$_) -and [string]$_ -cne $ResolutionEventId } |
            ForEach-Object { [string]$_ } |
            Sort-Object -Unique
    )
    if ($resolved.Count -eq 0) {
        throw "Resolution lineage is invalid."
    }
    $resolution[0].lineage.resolvesEventIds = @($resolved)
    Add-InternV012ReasonCode $resolution[0] "explicit_resolution"
    return @($Events | Sort-Object eventId)
}

function Get-InternV012WorkstreamId {
    param([object]$Definition)

    $candidate = Get-InternV012PropertyValue $Definition "workstreamId" $null
    if ($null -ne $candidate -and (Test-InternV012SafeIdentifier $candidate)) {
        return [string]$candidate
    }
    $stableKey = [string](Get-InternV012PropertyValue $Definition "stableKey" "")
    if ([string]::IsNullOrWhiteSpace($stableKey)) {
        throw "Workstream identity is unavailable."
    }
    return Get-InternV012StableId "wst" @($stableKey)
}

function New-InternWorkstreamViews {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Definitions,

        [object[]]$ExplicitLinks = @(),

        [object[]]$HumanConfirmations = @()
    )

    $eventIds = @{}
    foreach ($event in @($Events)) {
        if ($eventIds.ContainsKey([string]$event.eventId)) {
            throw "Event identity is not unique."
        }
        $eventIds[[string]$event.eventId] = $event
    }

    $definitionRecords = New-Object System.Collections.Generic.List[object]
    $workstreamIds = @{}
    foreach ($definition in @($Definitions)) {
        $workstreamId = Get-InternV012WorkstreamId $definition
        if ($workstreamIds.ContainsKey($workstreamId)) {
            throw "Workstream identity is not unique."
        }
        $state = ([string](Get-InternV012PropertyValue $definition "state" "evidence_only")).Trim().ToLowerInvariant()
        if (-not (@("evidence_only", "active", "at_risk", "blocked", "completed") -ccontains $state)) {
            throw "Workstream state is invalid."
        }
        $createdAt = ConvertTo-InternV012Timestamp (Get-InternV012PropertyValue $definition "createdAt" $null) $false
        $updatedAt = ConvertTo-InternV012Timestamp (Get-InternV012PropertyValue $definition "updatedAt" $null) $false
        $title = ConvertTo-InternV012SafeText ([string](Get-InternV012PropertyValue $definition "title" "")) 200 $true "[untitled workstream]"
        $legacyManualLabel = Get-InternV012PropertyValue $definition "legacyManualLabel" $null
        if ($null -ne $legacyManualLabel) {
            $legacyManualLabel = ConvertTo-InternV012SafeText ([string]$legacyManualLabel) 200 $true ""
        }

        $projectKeyIds = New-Object System.Collections.Generic.List[string]
        foreach ($projectKey in @(Get-InternV012PropertyValue $definition "stableProjectKeys" @())) {
            if (-not [string]::IsNullOrWhiteSpace([string]$projectKey)) {
                [void]$projectKeyIds.Add((Get-InternV012StableId "prj" @([string]$projectKey)))
            }
        }
        foreach ($projectKeyId in @(Get-InternV012PropertyValue $definition "stableProjectKeyIds" @())) {
            if (Test-InternV012SafeIdentifier $projectKeyId -and -not $projectKeyIds.Contains([string]$projectKeyId)) {
                [void]$projectKeyIds.Add([string]$projectKeyId)
            }
        }

        $view = [pscustomobject][ordered]@{
            schemaVersion = "0.12"
            workstreamId = $workstreamId
            title = $title
            state = $state
            eventIds = @()
            completionBasisEventIds = @(
                @(Get-InternV012PropertyValue $definition "completionBasisEventIds" @()) |
                    Where-Object { Test-InternV012SafeIdentifier $_ } |
                    ForEach-Object { [string]$_ } |
                    Sort-Object -Unique
            )
            resolutionBasisEventIds = @(
                @(Get-InternV012PropertyValue $definition "resolutionBasisEventIds" @()) |
                    Where-Object { Test-InternV012SafeIdentifier $_ } |
                    ForEach-Object { [string]$_ } |
                    Sort-Object -Unique
            )
            createdAt = $createdAt
            updatedAt = $updatedAt
            legacyManualLabel = $legacyManualLabel
        }
        $record = [pscustomobject]@{
            view = $view
            projectKeyIds = @($projectKeyIds.ToArray() | Sort-Object -Unique)
        }
        $workstreamIds[$workstreamId] = $record
        [void]$definitionRecords.Add($record)
    }

    $explicitByEvent = @{}
    foreach ($link in @($ExplicitLinks)) {
        $eventId = [string](Get-InternV012PropertyValue $link "eventId" "")
        $workstreamId = [string](Get-InternV012PropertyValue $link "workstreamId" "")
        if ($eventIds.ContainsKey($eventId) -and $workstreamIds.ContainsKey($workstreamId)) {
            if (-not $explicitByEvent.ContainsKey($eventId)) {
                $explicitByEvent[$eventId] = New-Object System.Collections.Generic.List[string]
            }
            if (-not $explicitByEvent[$eventId].Contains($workstreamId)) {
                [void]$explicitByEvent[$eventId].Add($workstreamId)
            }
        }
    }

    $humanByEvent = @{}
    foreach ($confirmation in @($HumanConfirmations)) {
        $eventId = [string](Get-InternV012PropertyValue $confirmation "eventId" "")
        $workstreamId = [string](Get-InternV012PropertyValue $confirmation "workstreamId" "")
        if ($eventIds.ContainsKey($eventId) -and $workstreamIds.ContainsKey($workstreamId)) {
            if (-not $humanByEvent.ContainsKey($eventId)) {
                $humanByEvent[$eventId] = New-Object System.Collections.Generic.List[string]
            }
            if (-not $humanByEvent[$eventId].Contains($workstreamId)) {
                [void]$humanByEvent[$eventId].Add($workstreamId)
            }
        }
    }

    $unassigned = New-Object System.Collections.Generic.List[string]
    $humanReview = New-Object System.Collections.Generic.List[string]
    $decisions = New-Object System.Collections.Generic.List[object]
    foreach ($event in @($Events | Sort-Object eventId)) {
        if ([string]$event.validityState -cne "current") {
            continue
        }
        $eventId = [string]$event.eventId
        $candidates = @()
        $basis = ""
        if ($humanByEvent.ContainsKey($eventId)) {
            $candidates = @($humanByEvent[$eventId].ToArray() | Sort-Object -Unique)
            $basis = "human_confirmation"
        } elseif ($explicitByEvent.ContainsKey($eventId)) {
            $candidates = @($explicitByEvent[$eventId].ToArray() | Sort-Object -Unique)
            $basis = "explicit_configuration"
        } elseif ($null -ne $event.stableProjectKeyId) {
            $candidates = @(
                $definitionRecords.ToArray() |
                    Where-Object { @($_.projectKeyIds) -ccontains [string]$event.stableProjectKeyId } |
                    ForEach-Object { [string]$_.view.workstreamId } |
                    Sort-Object -Unique
            )
            if ($candidates.Count -gt 0) {
                $basis = "stable_project_key"
            }
        }

        if ($candidates.Count -eq 1) {
            $record = $workstreamIds[$candidates[0]]
            $record.view.eventIds = @(@($record.view.eventIds) + @($eventId) | Sort-Object -Unique)
            [void]$decisions.Add([pscustomobject][ordered]@{
                eventId = $eventId
                workstreamId = $candidates[0]
                basis = $basis
            })
        } elseif ($candidates.Count -gt 1) {
            [void]$humanReview.Add($eventId)
            [void]$decisions.Add([pscustomobject][ordered]@{
                eventId = $eventId
                workstreamId = $null
                basis = "ambiguous_requires_human_review"
            })
        } else {
            [void]$unassigned.Add($eventId)
            [void]$decisions.Add([pscustomobject][ordered]@{
                eventId = $eventId
                workstreamId = $null
                basis = "unassigned"
            })
        }
    }

    return [pscustomobject][ordered]@{
        workstreams = @($definitionRecords.ToArray() | ForEach-Object { $_.view } | Sort-Object workstreamId)
        unassignedEventIds = @($unassigned.ToArray() | Sort-Object -Unique)
        humanReviewEventIds = @($humanReview.ToArray() | Sort-Object -Unique)
        linkDecisions = @($decisions.ToArray() | Sort-Object eventId)
    }
}

function Remove-InternWorkstreamView {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Workstreams,

        [Parameter(Mandatory = $true)]
        [string]$WorkstreamId
    )

    return @($Workstreams | Where-Object {
        -not [string]::Equals([string]$_.workstreamId, $WorkstreamId, [StringComparison]::Ordinal)
    } | Sort-Object workstreamId)
}

function New-InternAttributionRecord {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Event,

        [ValidateSet("assigned", "unassigned", "withheld")]
        [string]$State = "unassigned",

        [string]$WorkstreamId = "",

        [Parameter(Mandatory = $true)]
        [ValidateSet("completed", "progress", "problem_discovered", "blocked", "evidence_only")]
        [string]$OutcomeClass,

        [Parameter(Mandatory = $true)]
        [ValidateSet("completed_work", "progress", "collaboration", "problem", "blocked", "evidence_only", "human_review", "audit_only")]
        [string]$PrimarySection,

        [ValidateSet("deterministic_rule", "explicit_relation", "human_confirmation", "legacy_mapping")]
        [string]$DecisionBasis = "deterministic_rule",

        [ValidateSet("high", "medium", "low")]
        [string]$Confidence = "medium",

        [bool]$NeedsHumanReview = $false,

        [string]$ReasonCode = "deterministic_assignment",

        [Parameter(Mandatory = $true)]
        [string]$AttributedAt,

        [ValidateSet("human", "agent", "system", "unknown")]
        [string]$ActorKind = "unknown",

        [ValidateSet("owner", "contributor", "reviewer", "mentor", "peer", "observer", "system", "unknown")]
        [string]$Role = "unknown",

        [string[]]$SecondaryTags = @()
    )

    if ([string]$Event.validityState -cne "current") {
        throw "Attribution target is not current."
    }
    $normalizedWorkstreamId = $null
    if ($State -ceq "assigned") {
        if (-not (Test-InternV012SafeIdentifier $WorkstreamId)) {
            throw "Attribution workstream is invalid."
        }
        $normalizedWorkstreamId = [string]$WorkstreamId
    }
    if ([string]$Event.evidenceOrigin -ceq "model" -and $OutcomeClass -cne "evidence_only") {
        throw "Model evidence cannot establish an outcome."
    }
    if ([string]$Event.dedupState -ceq "duplicate" -and $PrimarySection -cne "audit_only") {
        throw "Duplicate attribution must remain audit-only."
    }
    $isWithheldAudit = (
        $State -ceq "withheld" -and
        $PrimarySection -ceq "audit_only"
    )
    $isWithheldCollision = (
        [string]$Event.dedupState -ceq "collision" -and
        $isWithheldAudit
    )
    if ([string]$Event.dedupState -ceq "collision" -and
        $PrimarySection -cne "human_review" -and
        -not $isWithheldCollision) {
        throw "Collision attribution requires human review."
    }
    if ([string]$Event.visibility -ceq "review_only" -and
        [string]$Event.dedupState -cne "duplicate" -and
        $PrimarySection -cne "human_review" -and
        -not $isWithheldAudit) {
        throw "Review-only attribution requires human review."
    }

    $allowedByOutcome = [ordered]@{
        completed = @("completed_work", "human_review", "audit_only")
        progress = @("progress", "collaboration", "human_review", "audit_only")
        problem_discovered = @("problem", "human_review", "audit_only")
        blocked = @("blocked", "human_review", "audit_only")
        evidence_only = @("evidence_only", "collaboration", "human_review", "audit_only")
    }
    if (-not (@($allowedByOutcome[$OutcomeClass]) -ccontains $PrimarySection)) {
        throw "Attribution section is inconsistent."
    }

    $safeReasonCode = $ReasonCode.Trim().ToLowerInvariant()
    if ($safeReasonCode -cnotmatch '^[a-z][a-z0-9_]{0,63}$') {
        $safeReasonCode = "unspecified"
    }
    $safeTags = @(
        @($SecondaryTags) |
            ForEach-Object {
                ([regex]::Replace(([string]$_).Trim().ToLowerInvariant(), '[^a-z0-9_]+', '_')).Trim("_")
            } |
            Where-Object { $_ -cmatch '^[a-z][a-z0-9_]{0,63}$' } |
            Sort-Object -Unique |
            Select-Object -First 16
    )
    if ($PrimarySection -ceq "human_review") {
        $NeedsHumanReview = $true
    }
    $canonicalAttributedAt = ConvertTo-InternV012Timestamp $AttributedAt $false
    $attributionId = Get-InternV012StableId "att" @(
        [string]$Event.eventId,
        $State,
        [string]$normalizedWorkstreamId,
        $OutcomeClass,
        $PrimarySection,
        $DecisionBasis,
        $safeReasonCode,
        $canonicalAttributedAt
    )

    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        attributionId = $attributionId
        eventId = [string]$Event.eventId
        state = $State
        workstreamId = $normalizedWorkstreamId
        isPrimary = $true
        outcomeClass = $OutcomeClass
        primarySection = $PrimarySection
        decisionBasis = $DecisionBasis
        confidence = $Confidence
        needsHumanReview = [bool]$NeedsHumanReview
        reasonCode = $safeReasonCode
        actorKind = $ActorKind
        role = $Role
        secondaryTags = @($safeTags)
        attributedAt = $canonicalAttributedAt
    }
}

function Resolve-InternWorkstreamState {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Workstream,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Attributions,

        [string]$UpdatedAt = ""
    )

    $eventById = @{}
    foreach ($event in @($Events)) {
        $eventById[[string]$event.eventId] = $event
    }
    $attributionByEvent = @{}
    foreach ($attribution in @($Attributions)) {
        $eventId = [string]$attribution.eventId
        if ($attributionByEvent.ContainsKey($eventId)) {
            throw "Attribution is not unique."
        }
        $attributionByEvent[$eventId] = $attribution
    }

    $workstreamEventIds = @(
        @($Workstream.eventIds) |
            Where-Object { $eventById.ContainsKey([string]$_) } |
            ForEach-Object { [string]$_ } |
            Sort-Object -Unique
    )
    $issueIds = New-Object System.Collections.Generic.List[string]
    $blockerIds = New-Object System.Collections.Generic.List[string]
    $problemIds = New-Object System.Collections.Generic.List[string]
    $hasProgress = $false
    foreach ($eventId in $workstreamEventIds) {
        $event = $eventById[$eventId]
        if ([string]$event.validityState -cne "current" -or
            [string]$event.dedupState -ceq "duplicate" -or
            -not $attributionByEvent.ContainsKey($eventId)) {
            continue
        }
        $outcome = [string]$attributionByEvent[$eventId].outcomeClass
        if ($outcome -ceq "blocked") {
            [void]$blockerIds.Add($eventId)
            [void]$issueIds.Add($eventId)
        } elseif ($outcome -ceq "problem_discovered") {
            [void]$problemIds.Add($eventId)
            [void]$issueIds.Add($eventId)
        } elseif ($outcome -ceq "progress" -or $outcome -ceq "completed") {
            $hasProgress = $true
        }
    }

    $resolvedIssueIds = @{}
    $resolutionBasisEventIds = New-Object System.Collections.Generic.List[string]
    foreach ($eventId in $workstreamEventIds) {
        $event = $eventById[$eventId]
        if ([string]$event.validityState -cne "current" -or
            [string]$event.evidenceOrigin -ceq "model" -or
            [string]$event.dedupState -ceq "duplicate") {
            continue
        }
        $resolvedByEvent = @($event.lineage.resolvesEventIds)
        $matched = $false
        foreach ($resolvedId in $resolvedByEvent) {
            if ($workstreamEventIds -ccontains [string]$resolvedId) {
                $matched = $true
                if (@($issueIds.ToArray()) -ccontains [string]$resolvedId) {
                    $resolvedIssueIds[[string]$resolvedId] = $true
                }
            }
        }
        if ($matched) {
            [void]$resolutionBasisEventIds.Add($eventId)
        }
    }

    $validCompletionIds = New-Object System.Collections.Generic.List[string]
    foreach ($eventId in @($Workstream.completionBasisEventIds | Sort-Object -Unique)) {
        $id = [string]$eventId
        if (-not ($workstreamEventIds -ccontains $id) -or
            -not $eventById.ContainsKey($id) -or
            -not $attributionByEvent.ContainsKey($id)) {
            continue
        }
        $event = $eventById[$id]
        $attribution = $attributionByEvent[$id]
        if ([string]$event.validityState -ceq "current" -and
            [string]$event.evidenceOrigin -cne "model" -and
            [string]$event.dedupState -notin @("duplicate", "collision") -and
            [string]$attribution.outcomeClass -ceq "completed") {
            [void]$validCompletionIds.Add($id)
        }
    }

    $unresolvedBlockerCount = @(
        $blockerIds.ToArray() |
            Where-Object { -not $resolvedIssueIds.ContainsKey([string]$_) }
    ).Count
    $unresolvedProblemCount = @(
        $problemIds.ToArray() |
            Where-Object { -not $resolvedIssueIds.ContainsKey([string]$_) }
    ).Count
    $allIssuesResolved = (
        $issueIds.Count -eq 0 -or
        $resolvedIssueIds.Count -eq $issueIds.Count
    )
    $previousState = [string]$Workstream.state

    $state = "evidence_only"
    if ($unresolvedBlockerCount -gt 0) {
        $state = "blocked"
    } elseif ($previousState -ceq "blocked" -and $resolutionBasisEventIds.Count -eq 0) {
        # Blocked is sticky: ordinary progress is not resolving evidence.
        $state = "blocked"
    } elseif ($validCompletionIds.Count -gt 0 -and $allIssuesResolved) {
        $state = "completed"
    } elseif ($unresolvedProblemCount -gt 0) {
        $state = "at_risk"
    } elseif ($hasProgress -or $resolutionBasisEventIds.Count -gt 0) {
        $state = "active"
    }

    $canonicalUpdatedAt = [string]$Workstream.updatedAt
    if (-not [string]::IsNullOrWhiteSpace($UpdatedAt)) {
        $canonicalUpdatedAt = ConvertTo-InternV012Timestamp $UpdatedAt $false
    }
    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        workstreamId = [string]$Workstream.workstreamId
        title = [string]$Workstream.title
        state = $state
        eventIds = @($workstreamEventIds)
        completionBasisEventIds = @($validCompletionIds.ToArray() | Sort-Object -Unique)
        resolutionBasisEventIds = @($resolutionBasisEventIds.ToArray() | Sort-Object -Unique)
        createdAt = [string]$Workstream.createdAt
        updatedAt = $canonicalUpdatedAt
        legacyManualLabel = $Workstream.legacyManualLabel
    }
}

function Test-InternV012AuditValueSafe {
    param(
        [object]$Value,
        [string]$PropertyName = ""
    )

    $allowedSensitiveMetadataNames = @(
        "containsRawPrivateContent",
        "sourcePayloadRetained"
    )
    if (-not [string]::IsNullOrWhiteSpace($PropertyName) -and
        -not ($allowedSensitiveMetadataNames -ccontains $PropertyName) -and
        $PropertyName -match '(?i)(^raw|^model(?:raw|response)|payload|stack|exception|secret|token|password|credential|privatepath|configpath)') {
        return $false
    }
    if ($null -eq $Value) {
        return $true
    }
    if ($Value -is [string]) {
        return -not (Test-InternV012UnsafeText ([string]$Value))
    }
    if ($Value -is [Collections.IDictionary]) {
        foreach ($key in $Value.Keys) {
            if (-not (Test-InternV012AuditValueSafe $Value[$key] ([string]$key))) {
                return $false
            }
        }
        return $true
    }
    if ($Value -is [Collections.IEnumerable] -and -not ($Value -is [string])) {
        foreach ($item in $Value) {
            if (-not (Test-InternV012AuditValueSafe $item $PropertyName)) {
                return $false
            }
        }
        return $true
    }
    if ($Value -is [ValueType]) {
        return $true
    }
    foreach ($property in $Value.PSObject.Properties) {
        if ($property.MemberType -in @("NoteProperty", "Property", "AliasProperty", "ScriptProperty")) {
            if (-not (Test-InternV012AuditValueSafe $property.Value $property.Name)) {
                return $false
            }
        }
    }
    return $true
}

function Test-InternV012ExactPropertySet {
    param(
        [object]$Value,
        [string[]]$Allowed,
        [string[]]$Required = @()
    )

    if ($null -eq $Value) {
        return $false
    }
    $names = @(
        $Value.PSObject.Properties |
            Where-Object { $_.MemberType -in @("NoteProperty", "Property", "AliasProperty", "ScriptProperty") } |
            ForEach-Object { [string]$_.Name }
    )
    foreach ($name in $names) {
        if (-not ($Allowed -ccontains $name)) {
            return $false
        }
    }
    foreach ($name in @($Required)) {
        if (-not ($names -ccontains $name)) {
            return $false
        }
    }
    return $true
}

function Assert-InternEventWorkstreamModel {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Workstreams,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Attributions
    )

    $invalidMessage = "Intern event/workstream model is invalid."
    $eventProperties = @(
        "schemaVersion", "eventId", "sourceOccurrenceId", "eventKey", "contentFingerprint",
        "date", "occurredAt", "sourceType", "sourceInstanceId", "sourceRecordId",
        "stableProjectKeyId", "actor", "category", "artifactType", "title", "details",
        "confidence", "relevance", "reportDisposition", "evidenceOrigin", "validityState",
        "dedupState", "visibility", "reasonCodes", "evidenceRefs", "lineage",
        "contentSafety", "legacyCompatibility"
    )
    $lineageProperties = @(
        "duplicateOfEventId", "duplicateEventIds", "collisionGroupId",
        "supersedesEventId", "supersededByEventId", "withdrawsEventId",
        "withdrawnByEventId", "withdrawalSourceOccurrenceId", "resolvesEventIds"
    )
    $contentSafetyProperties = @(
        "sanitized", "containsRawPrivateContent", "sourcePayloadRetained", "safetyVersion"
    )
    $legacyProperties = @("inputVersion", "eventKeyPreserved", "manualWorkflow")
    $evidenceProperties = @("evidenceId", "kind", "safeLocator", "observedAt")
    $eventById = @{}
    $occurrenceIds = @{}
    foreach ($event in @($Events)) {
        if (-not (Test-InternV012ExactPropertySet $event $eventProperties $eventProperties) -or
            -not (Test-InternV012ExactPropertySet $event.lineage $lineageProperties $lineageProperties) -or
            -not (Test-InternV012ExactPropertySet $event.contentSafety $contentSafetyProperties $contentSafetyProperties) -or
            -not (Test-InternV012ExactPropertySet $event.legacyCompatibility $legacyProperties $legacyProperties) -or
            -not (Test-InternV012SafeIdentifier $event.eventId) -or
            -not (Test-InternV012SafeIdentifier $event.sourceOccurrenceId) -or
            $eventById.ContainsKey([string]$event.eventId) -or
            $occurrenceIds.ContainsKey([string]$event.sourceOccurrenceId) -or
            -not (@(
                "git", "codex", "manual_notes", "feishu_manual", "feishu_communication",
                "feishu_polling", "feishu_event", "github", "unknown"
            ) -ccontains [string]$event.sourceType) -or
            -not (@("current", "withdrawn", "superseded", "excluded", "invalid") -ccontains [string]$event.validityState) -or
            -not (@("unique", "canonical", "duplicate", "collision") -ccontains [string]$event.dedupState) -or
            -not (@("eligible", "review_only", "excluded") -ccontains [string]$event.visibility) -or
            -not (@("source", "model", "human_confirmation") -ccontains [string]$event.evidenceOrigin) -or
            [bool]$event.contentSafety.sanitized -ne $true -or
            [bool]$event.contentSafety.containsRawPrivateContent -ne $false -or
            [bool]$event.contentSafety.sourcePayloadRetained -ne $false -or
            -not (Test-InternV012AuditValueSafe $event)) {
            throw $invalidMessage
        }
        foreach ($evidenceRef in @($event.evidenceRefs)) {
            if (-not (Test-InternV012ExactPropertySet $evidenceRef $evidenceProperties $evidenceProperties)) {
                throw $invalidMessage
            }
        }
        $eventById[[string]$event.eventId] = $event
        $occurrenceIds[[string]$event.sourceOccurrenceId] = $true
    }

    foreach ($event in @($Events)) {
        foreach ($propertyName in @(
            "duplicateOfEventId", "supersedesEventId", "supersededByEventId",
            "withdrawsEventId", "withdrawnByEventId"
        )) {
            $reference = Get-InternV012PropertyValue $event.lineage $propertyName $null
            if ($null -ne $reference -and -not $eventById.ContainsKey([string]$reference)) {
                throw $invalidMessage
            }
        }
        foreach ($reference in @($event.lineage.duplicateEventIds) + @($event.lineage.resolvesEventIds)) {
            if (-not $eventById.ContainsKey([string]$reference)) {
                throw $invalidMessage
            }
        }
        if ([string]$event.dedupState -ceq "duplicate") {
            $canonicalId = [string]$event.lineage.duplicateOfEventId
            if (-not $eventById.ContainsKey($canonicalId) -or
                [string]$eventById[$canonicalId].dedupState -cne "canonical" -or
                -not (@($eventById[$canonicalId].lineage.duplicateEventIds) -ccontains [string]$event.eventId)) {
                throw $invalidMessage
            }
        }
        if ([string]$event.dedupState -ceq "canonical" -and @($event.lineage.duplicateEventIds).Count -eq 0) {
            throw $invalidMessage
        }
        $isPolicyExcludedCollision = (
            [string]$event.visibility -ceq "excluded" -and
            @($event.reasonCodes) -ccontains "exclude_keyword"
        )
        if ([string]$event.dedupState -ceq "collision" -and
            (-not (Test-InternV012SafeIdentifier $event.lineage.collisionGroupId) -or
             ([string]$event.visibility -cne "review_only" -and
              -not $isPolicyExcludedCollision))) {
            throw $invalidMessage
        }
    }
    foreach ($collisionGroup in @(
        $Events |
            Where-Object { [string]$_.dedupState -ceq "collision" } |
            Group-Object { [string]$_.lineage.collisionGroupId }
    )) {
        if ($collisionGroup.Count -lt 2) {
            throw $invalidMessage
        }
    }

    $workstreamById = @{}
    $workstreamProperties = @(
        "schemaVersion", "workstreamId", "title", "state", "eventIds",
        "completionBasisEventIds", "resolutionBasisEventIds",
        "createdAt", "updatedAt", "legacyManualLabel"
    )
    foreach ($workstream in @($Workstreams)) {
        if (-not (Test-InternV012ExactPropertySet $workstream $workstreamProperties $workstreamProperties) -or
            -not (Test-InternV012SafeIdentifier $workstream.workstreamId) -or
            $workstreamById.ContainsKey([string]$workstream.workstreamId) -or
            -not (@("evidence_only", "active", "at_risk", "blocked", "completed") -ccontains [string]$workstream.state) -or
            -not (Test-InternV012AuditValueSafe $workstream)) {
            throw $invalidMessage
        }
        $workstreamById[[string]$workstream.workstreamId] = $workstream
        $memberIds = @($workstream.eventIds)
        if (@($memberIds | Sort-Object -Unique).Count -ne $memberIds.Count) {
            throw $invalidMessage
        }
        foreach ($eventId in $memberIds) {
            if (-not $eventById.ContainsKey([string]$eventId)) {
                throw $invalidMessage
            }
        }
        foreach ($basisId in @($workstream.completionBasisEventIds) + @($workstream.resolutionBasisEventIds)) {
            if (-not ($memberIds -ccontains [string]$basisId)) {
                throw $invalidMessage
            }
        }
        if ([string]$workstream.state -ceq "completed" -and @($workstream.completionBasisEventIds).Count -eq 0) {
            throw $invalidMessage
        }
    }

    $attributionIds = @{}
    $attributionByEvent = @{}
    $attributionProperties = @(
        "schemaVersion", "attributionId", "eventId", "state", "workstreamId",
        "isPrimary", "outcomeClass", "primarySection", "decisionBasis", "confidence",
        "needsHumanReview", "reasonCode", "actorKind", "role", "secondaryTags", "attributedAt"
    )
    foreach ($attribution in @($Attributions)) {
        $eventId = [string]$attribution.eventId
        if (-not (Test-InternV012ExactPropertySet $attribution $attributionProperties $attributionProperties) -or
            -not (Test-InternV012SafeIdentifier $attribution.attributionId) -or
            $attributionIds.ContainsKey([string]$attribution.attributionId) -or
            $attributionByEvent.ContainsKey($eventId) -or
            -not $eventById.ContainsKey($eventId) -or
            [string]$eventById[$eventId].validityState -cne "current" -or
            -not (@("assigned", "unassigned", "withheld") -ccontains [string]$attribution.state) -or
            -not (@("completed", "progress", "problem_discovered", "blocked", "evidence_only") -ccontains [string]$attribution.outcomeClass) -or
            -not (@(
                "completed_work", "progress", "collaboration", "problem",
                "blocked", "evidence_only", "human_review", "audit_only"
            ) -ccontains [string]$attribution.primarySection) -or
            -not (@("human", "agent", "system", "unknown") -ccontains [string]$attribution.actorKind) -or
            -not (@("owner", "contributor", "reviewer", "mentor", "peer", "observer", "system", "unknown") -ccontains [string]$attribution.role) -or
            -not (Test-InternV012AuditValueSafe $attribution)) {
            throw $invalidMessage
        }
        $attributionIds[[string]$attribution.attributionId] = $true
        $attributionByEvent[$eventId] = $attribution

        if (-not [bool]$attribution.isPrimary) {
            throw $invalidMessage
        }
        if ([string]$attribution.state -ceq "assigned") {
            $workstreamId = [string]$attribution.workstreamId
            if (-not $workstreamById.ContainsKey($workstreamId) -or
                -not (@($workstreamById[$workstreamId].eventIds) -ccontains $eventId)) {
                throw $invalidMessage
            }
        } elseif ($null -ne $attribution.workstreamId) {
            throw $invalidMessage
        }
        if ([string]$eventById[$eventId].evidenceOrigin -ceq "model" -and
            [string]$attribution.outcomeClass -cne "evidence_only") {
            throw $invalidMessage
        }
        if ([string]$eventById[$eventId].dedupState -ceq "duplicate" -and
            [string]$attribution.primarySection -cne "audit_only") {
            throw $invalidMessage
        }
        $isWithheldCollisionAttribution = (
            [string]$eventById[$eventId].dedupState -ceq "collision" -and
            [string]$attribution.state -ceq "withheld" -and
            [string]$attribution.primarySection -ceq "audit_only"
        )
        if ([string]$eventById[$eventId].dedupState -ceq "collision" -and
            [string]$attribution.primarySection -cne "human_review" -and
            -not $isWithheldCollisionAttribution) {
            throw $invalidMessage
        }
        if ([string]$eventById[$eventId].visibility -ceq "review_only" -and
            [string]$eventById[$eventId].dedupState -cne "duplicate" -and
            [string]$attribution.primarySection -cne "human_review" -and
            -not (
                [string]$attribution.state -ceq "withheld" -and
                [string]$attribution.primarySection -ceq "audit_only"
            )) {
            throw $invalidMessage
        }
    }

    foreach ($event in @($Events | Where-Object { [string]$_.validityState -ceq "current" })) {
        if (-not $attributionByEvent.ContainsKey([string]$event.eventId)) {
            throw $invalidMessage
        }
    }

    foreach ($workstream in @($Workstreams | Where-Object { [string]$_.state -ceq "completed" })) {
        $issueIds = @(
            @($workstream.eventIds) |
                Where-Object {
                    $attributionByEvent.ContainsKey([string]$_) -and
                    [string]$attributionByEvent[[string]$_].outcomeClass -in @("blocked", "problem_discovered")
                } |
                ForEach-Object { [string]$_ }
        )
        foreach ($basisId in @($workstream.completionBasisEventIds)) {
            $id = [string]$basisId
            if (-not $eventById.ContainsKey($id) -or
                -not $attributionByEvent.ContainsKey($id) -or
                [string]$eventById[$id].validityState -cne "current" -or
                [string]$eventById[$id].evidenceOrigin -ceq "model" -or
                [string]$attributionByEvent[$id].outcomeClass -cne "completed") {
                throw $invalidMessage
            }
        }
        foreach ($issueId in $issueIds) {
            $isResolved = $false
            foreach ($resolutionId in @($workstream.resolutionBasisEventIds)) {
                if ($eventById.ContainsKey([string]$resolutionId) -and
                    @($eventById[[string]$resolutionId].lineage.resolvesEventIds) -ccontains $issueId) {
                    $isResolved = $true
                    break
                }
            }
            if (-not $isResolved) {
                throw $invalidMessage
            }
        }
    }
}
