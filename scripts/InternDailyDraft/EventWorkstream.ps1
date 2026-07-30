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
