function Invoke-InternDailyDraft {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,

        [Parameter(Mandatory = $true)]
        [string]$Date,

        [string]$FeishuRunId = "",

        [Parameter(Mandatory = $true)]
        [string]$GeneratorScriptRoot
    )

    try {
        $configRead = Read-FeishuLocalConfig $ConfigPath
    } catch {
        throw "Config file is unavailable."
    }

    if (-not $configRead.valid) {
        throw "Config file is not valid strict UTF-8 JSON."
    }
    $config = $configRead.value
    $feishuPresentationPolicy = Get-InternFeishuPresentationPolicy $config
    $repositoryRoot = Split-Path -Parent $GeneratorScriptRoot
    $configuredGit = ""
    if ($config.PSObject.Properties.Name -contains "gitExecutable") {
        $configuredGit = $config.gitExecutable
    }
    $script:GitExecutable = Resolve-InternGitExecutable $configuredGit
    $targetDate = [datetime]::ParseExact($Date, "yyyy-MM-dd", $null)
    $startTime = $targetDate.Date
    $endTime = $startTime.AddDays(1)
    $filters = Get-DefaultFilters $config
    $script:InternIncludeKeywords = @($filters.includeKeywords)
    $script:InternProjectKeywords = @($filters.projectKeywords)

    $deduplicationConfig = $null
    if ($config.PSObject.Properties.Name -contains "deduplication") {
        $deduplicationConfig = $config.deduplication
    }
    $deduplicationEnabled = Get-ConfigBool $deduplicationConfig "enabled" $true

    $summaryConfig = $null
    if ($config.PSObject.Properties.Name -contains "summary") {
        $summaryConfig = $config.summary
    }
    $summaryEnabled = Get-ConfigBool $summaryConfig "enabled" $true
    $summaryMaxItems = Get-ConfigInt $summaryConfig "maxItems" 3
    if ($summaryMaxItems -lt 1) {
        $summaryMaxItems = 3
    }

    $outputDirectory = ConvertTo-AbsolutePath $config.outputDirectory
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
        [void][IO.Directory]::CreateDirectory($outputDirectory)
    }
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
        throw "Output directory is unavailable."
    }

    $draftPath = Join-Path $outputDirectory ("intern-log-{0}.md" -f $Date)
    $auditPath = Join-Path $outputDirectory ("intern-log-{0}.audit.json" -f $Date)
    $generationMutex = Enter-InternV012GenerationLock $outputDirectory $Date
    try {
    $priorAuditModel = Read-InternV012PriorAuditPair `
        -AuditPath $auditPath `
        -MarkdownPath $draftPath `
        -Date $Date
    $lines = New-Object System.Collections.Generic.List[string]
    $events = New-Object System.Collections.Generic.List[object]
    $sourceStatus = New-SourceStatus
    Set-ReliabilityDateWindow -SourceStatus $sourceStatus -WindowStart $startTime -WindowEnd $endTime

    foreach ($event in (Get-ManualFeishuEvents $config.feishu $Date $sourceStatus)) {
        [void]$events.Add($event)
    }

    foreach ($event in (Get-FeishuCommunicationEvents $config $Date $repositoryRoot $sourceStatus)) {
        [void]$events.Add($event)
    }

    if (-not [string]::IsNullOrWhiteSpace($FeishuRunId)) {
        $handoffSettings = Get-FeishuReadOnlySettings $config $repositoryRoot
        $handoff = [pscustomobject]@{ valid = $false; value = $null }
        if ([string]$handoffSettings.status -ceq "configured") {
            try {
                $handoff = Read-FeishuReadOnlyRunHandoffOnce `
                    -ExpectedRunId $FeishuRunId -ExpectedDate $Date `
                    -ExpectedConfigHash (Get-FeishuReadOnlyCanonicalHash $config) `
                    -Settings $handoffSettings -CredentialProvider { param($Reference); Get-InternCredential -Reference $Reference } `
                    -Now ([DateTimeOffset]::UtcNow)
            } catch { $handoff = [pscustomobject]@{ valid = $false; value = $null } }
        }
        if (-not $handoff.valid) {
            $sourceStatus.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        } else {
            $summary = $handoff.value.statusSummary
            $sourceStatus.feishuReadOnlyCollectionStatus = [string]$summary.feishuReadOnlyCollectionStatus
            $sourceStatus.topicWindowStatus = [string]$summary.topicWindowStatus
            if (@("loaded", "no_messages", "partial") -ccontains [string]$summary.feishuReadOnlyCollectionStatus) {
                $readOnlyEvents = @(Get-FeishuReadOnlyEventsFromState $config $Date $repositoryRoot $sourceStatus `
                    -ExpectedStateHash ([string]$handoff.value.stateHash) -ExpectedWindowHash ([string]$handoff.value.windowHash))
                $summaryMatches = ([string]$sourceStatus.feishuReadOnlyCollectionStatus -ceq [string]$summary.feishuReadOnlyCollectionStatus)
                foreach ($name in @(
                    "directChatsConfigured", "groupChatsDiscovered", "chatsProcessed", "messagesFetched",
                    "messagesDeduplicated", "messagesWithdrawn", "messagesSubmittedToModel", "candidatesReturned",
                    "candidatesCommunication", "candidatesReviewOnly", "candidatesHidden", "candidatesRejected",
                    "fetchFailures", "modelBatchFailures", "unsupportedMessages"
                )) {
                    if ([int]$sourceStatus.$name -ne [int]$summary.$name) { $summaryMatches = $false }
                }
                if (-not $summaryMatches) {
                    $sourceStatus.feishuReadOnlyCollectionStatus = "partial"
                } else {
                    foreach ($event in $readOnlyEvents) { [void]$events.Add($event) }
                }
            }
        }
    } else {
        # A standalone generator has no trustworthy evidence that an on-disk
        # read-only snapshot belongs to the current collection attempt.  The
        # v0.11 state is therefore consumed only through the one-shot handoff.
        # Missing/disabled v0.11 configuration retains the v0.10 public output.
        $standaloneSettings = Get-FeishuReadOnlySettings $config $repositoryRoot
        if ([string]$standaloneSettings.status -ceq "configured") {
            $sourceStatus.feishuReadOnlyCollectionStatus = "policy_unconfirmed"
        } else {
            $sourceStatus.feishuReadOnlyCollectionStatus = [string]$standaloneSettings.status
        }
    }

    foreach ($event in (Get-FeishuEventEventsFromState $config $Date $repositoryRoot $sourceStatus)) {
        [void]$events.Add($event)
    }

    foreach ($event in (Get-CodexSessionEvents $config.codex $startTime $endTime $Date $filters $sourceStatus)) {
        [void]$events.Add($event)
    }

    $gitRepositories = @()
    if ($config.PSObject.Properties.Name -contains "gitRepositories" -and $config.gitRepositories) {
        $gitRepositories = @($config.gitRepositories)
    }
    $sourceStatus.gitRepositoriesConfigured = $gitRepositories.Count

    if ($gitRepositories.Count -eq 0) {
        $sourceStatus.gitStatus = "no repositories configured"
    } else {
        foreach ($repo in $gitRepositories) {
            foreach ($event in (Get-GitEvents $repo $startTime $endTime $Date $sourceStatus)) {
                [void]$events.Add($event)
            }
        }
    }

    if ($config.PSObject.Properties.Name -contains "github") {
        foreach ($event in (Get-GitHubEvents $config.github $Date $sourceStatus)) {
            [void]$events.Add($event)
        }
    } else {
        $sourceStatus.githubStatus = "disabled"
    }

    $artifacts = New-InternV012IntegratedArtifacts `
        -LegacyEvents @($events.ToArray()) `
        -Date $Date `
        -Filters $filters `
        -SourceStatus $sourceStatus `
        -PriorAuditModel $priorAuditModel `
        -SummaryEnabled $summaryEnabled `
        -SummaryMaxItems $summaryMaxItems `
        -IncludeFeishuSummary ([bool]$feishuPresentationPolicy.includeHumanSummary) `
        -IncludeFeishuSourceStatus ([bool]$feishuPresentationPolicy.includeHumanSourceStatus)
    Write-InternV012ArtifactPair `
        -AuditPath $auditPath `
        -MarkdownPath $draftPath `
        -AuditJson ([string]$artifacts.auditJson) `
        -Markdown ([string]$artifacts.markdown) `
        -AuditModel $artifacts.auditModel
    Write-Output $draftPath
    } finally {
        Exit-InternV012GenerationLock $generationMutex
    }
}

function Get-InternV012LegacySourceType {
    param([object]$Event)

    $source = ([string](Get-InternV012PropertyValue $Event "source" "")).Trim().ToLowerInvariant()
    if ($source -ceq "feishu_event_group") {
        return "feishu_event"
    }
    if ($source -ceq "feishu") {
        $summaryOrigin = ([string](Get-InternV012PropertyValue $Event "summaryOrigin" "source")).Trim().ToLowerInvariant()
        $eventKey = [string](Get-InternV012PropertyValue $Event "eventKey" "")
        if ($summaryOrigin -ceq "model") {
            return "feishu_polling"
        }
        if ($eventKey.StartsWith("feishu|communication|", [StringComparison]::Ordinal)) {
            return "feishu_communication"
        }
        return "feishu_manual"
    }
    if (@("git", "codex", "github") -ccontains $source) {
        return $source
    }
    return "unknown"
}

function Get-InternV012LegacyEvidenceKind {
    param(
        [object]$Event,
        [string]$SourceType
    )

    if ($SourceType -ceq "git") {
        $eventKey = [string](Get-InternV012PropertyValue $Event "eventKey" "")
        if ($eventKey.IndexOf("|workspace|", [StringComparison]::Ordinal) -ge 0) {
            return "workspace_change"
        }
        return "commit"
    }
    switch ($SourceType) {
        "codex" { return "session" }
        "feishu_manual" { return "manual_note" }
        "feishu_communication" { return "manual_note" }
        "feishu_polling" { return "message_candidate" }
        "feishu_event" { return "message_candidate" }
        default { return "source_record" }
    }
}

function ConvertTo-InternV012LegacyOccurrences {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Events,

        [Parameter(Mandatory = $true)]
        [string]$Date
    )

    $result = New-Object System.Collections.Generic.List[object]
    $occurrenceCounts = @{}
    foreach ($event in @($Events)) {
        $sourceType = Get-InternV012LegacySourceType $event
        $eventKey = [string](Get-InternV012PropertyValue $event "eventKey" "")
        if ([string]::IsNullOrWhiteSpace($eventKey)) {
            $eventKey = Get-InternV012StableId "legacy-key" @(
                $sourceType,
                [string](Get-InternV012PropertyValue $event "title" ""),
                [string](Get-InternV012PropertyValue $event "details" "")
            )
        }
        $occurrenceIdentity = "$sourceType|$eventKey"
        $occurrenceOrdinal = 0
        if ($occurrenceCounts.ContainsKey($occurrenceIdentity)) {
            $occurrenceOrdinal = [int]$occurrenceCounts[$occurrenceIdentity]
        }
        $occurrenceCounts[$occurrenceIdentity] = $occurrenceOrdinal + 1

        $reportDisposition = ([string](Get-InternV012PropertyValue $event "reportDisposition" "standard")).Trim().ToLowerInvariant()
        if (-not (@("standard", "communication", "review_only") -ccontains $reportDisposition)) {
            $reportDisposition = "review_only"
        }
        if ([bool](Get-InternV012PropertyValue $event "needsHumanReview" $false) -and
            $reportDisposition -ceq "standard") {
            $reportDisposition = "review_only"
        }

        $summaryOrigin = ([string](Get-InternV012PropertyValue $event "summaryOrigin" "source")).Trim().ToLowerInvariant()
        $evidenceOrigin = if ($summaryOrigin -ceq "model") { "model" } else { "source" }
        $manualWorkflow = "not_applicable"
        $inputVersion = "v0.11"
        if ($sourceType -ceq "feishu_manual") {
            $manualWorkflow = "manual_note"
            $inputVersion = "v0.10"
        } elseif ($sourceType -ceq "feishu_communication") {
            $manualWorkflow = "manual_communication"
            $inputVersion = "v0.10"
        }
        $evidenceKind = Get-InternV012LegacyEvidenceKind $event $sourceType

        $evaluationFacts = New-Object System.Collections.Generic.List[object]
        $evidenceReferences = New-Object System.Collections.Generic.List[object]
        [void]$evidenceReferences.Add([pscustomobject]@{
            kind = $evidenceKind
            locatorIdentity = "$eventKey|$occurrenceOrdinal"
        })
        if ($sourceType -ceq "git" -and $evidenceKind -ceq "commit") {
            [void]$evaluationFacts.Add([pscustomobject][ordered]@{
                kind = "commit"
                status = "recorded"
                verification = "verified"
                origin = "git"
                referenceKind = "commit"
            })
        }
        foreach ($structuredFact in @(
            Get-InternV012PropertyValue $event "structuredEvidenceFacts" @()
        )) {
            $factKind = ([string](Get-InternV012PropertyValue $structuredFact "kind" "")).Trim().ToLowerInvariant()
            $factStatus = ([string](Get-InternV012PropertyValue $structuredFact "status" "")).Trim().ToLowerInvariant()
            $factVerification = ([string](Get-InternV012PropertyValue $structuredFact "verification" "")).Trim().ToLowerInvariant()
            $factOrigin = ([string](Get-InternV012PropertyValue $structuredFact "origin" "")).Trim().ToLowerInvariant()
            if ($factKind -cne "test_result" -or
                -not (@("passed", "failed") -ccontains $factStatus) -or
                $factVerification -cne "verified" -or
                $factOrigin -cne "codex_tool") {
                continue
            }
            [void]$evaluationFacts.Add([pscustomobject][ordered]@{
                kind = $factKind
                status = $factStatus
                verification = $factVerification
                origin = $factOrigin
                referenceKind = "test_result"
            })
            [void]$evidenceReferences.Add([pscustomobject]@{
                kind = "test_result"
                locatorIdentity = "$eventKey|$occurrenceOrdinal|test-result|$($evaluationFacts.Count)"
            })
        }

        [void]$result.Add([pscustomobject][ordered]@{
            sourceType = $sourceType
            sourceInstanceKey = "legacy:$sourceType"
            sourceRecordKey = $eventKey
            occurrenceKey = "$eventKey|$occurrenceOrdinal"
            contentSafetySanitized = $true
            title = [string](Get-InternV012PropertyValue $event "title" "")
            details = [string](Get-InternV012PropertyValue $event "details" "")
            category = [string](Get-InternV012PropertyValue $event "category" "general")
            artifactType = [string](Get-InternV012PropertyValue $event "artifactType" "unknown")
            actor = [string](Get-InternV012PropertyValue $event "actor" "unknown")
            confidence = [string](Get-InternV012PropertyValue $event "confidence" "unknown")
            relevance = [string](Get-InternV012PropertyValue $event "relevance" "unknown")
            reportDisposition = $reportDisposition
            evidenceOrigin = $evidenceOrigin
            eventKey = $eventKey
            validityState = "current"
            visibility = $(if ($reportDisposition -ceq "review_only") { "review_only" } else { "eligible" })
            reasonCodes = @("legacy_compatibility")
            evidenceRefs = @($evidenceReferences.ToArray())
            evaluationFacts = @($evaluationFacts.ToArray())
            inputVersion = $inputVersion
            manualWorkflow = $manualWorkflow
        })
    }
    return @($result.ToArray())
}

function New-InternV012EvidenceFactsByEventId {
    param(
        [object[]]$Occurrences,
        [object[]]$LedgerEvents
    )

    $eventByOccurrenceId = @{}
    foreach ($event in @($LedgerEvents)) {
        $eventByOccurrenceId[[string]$event.sourceOccurrenceId] = $event
    }
    $result = [ordered]@{}
    foreach ($occurrence in @($Occurrences)) {
        $occurrenceFacts = @(
            Get-InternV012PropertyValue $occurrence "evaluationFacts" @()
        )
        if ($occurrenceFacts.Count -eq 0) {
            continue
        }
        $occurrenceId = Get-InternV012StableId "occ" @(
            [string](Get-InternV012PropertyValue $occurrence "sourceType" ""),
            [string](Get-InternV012PropertyValue $occurrence "sourceInstanceKey" ""),
            [string](Get-InternV012PropertyValue $occurrence "sourceRecordKey" ""),
            [string](Get-InternV012PropertyValue $occurrence "occurrenceKey" "")
        )
        if (-not $eventByOccurrenceId.ContainsKey($occurrenceId)) {
            throw "Evaluation fact event link is invalid."
        }
        $event = $eventByOccurrenceId[$occurrenceId]
        $facts = New-Object System.Collections.Generic.List[object]
        $referenceIndexes = @{}
        foreach ($reference in @($event.evidenceRefs)) {
            $kind = [string]$reference.kind
            if (-not $referenceIndexes.ContainsKey($kind)) {
                $referenceIndexes[$kind] = 0
            }
        }
        foreach ($fact in $occurrenceFacts) {
            $referenceKind = [string]$fact.referenceKind
            $references = @($event.evidenceRefs | Where-Object {
                [string]$_.kind -ceq $referenceKind
            })
            $referenceIndex = if ($referenceIndexes.ContainsKey($referenceKind)) {
                [int]$referenceIndexes[$referenceKind]
            } else {
                0
            }
            if ($references.Count -le $referenceIndex) {
                throw "Evaluation fact evidence link is invalid."
            }
            $referenceIndexes[$referenceKind] = $referenceIndex + 1
            [void]$facts.Add([pscustomobject][ordered]@{
                kind = [string]$fact.kind
                status = [string]$fact.status
                verification = [string]$fact.verification
                origin = [string]$fact.origin
                evidenceId = [string]$references[$referenceIndex].evidenceId
            })
        }
        $result[[string]$event.eventId] = @($facts.ToArray())
    }
    return $result
}

function ConvertTo-InternV012EvidenceFactRecords {
    param([object]$EvidenceFactsByEventId)

    $records = New-Object System.Collections.Generic.List[object]
    if ($null -eq $EvidenceFactsByEventId) {
        return @()
    }
    $eventIds = if ($EvidenceFactsByEventId -is [System.Collections.IDictionary]) {
        @($EvidenceFactsByEventId.Keys | ForEach-Object { [string]$_ })
    } else {
        @($EvidenceFactsByEventId.PSObject.Properties.Name)
    }
    foreach ($eventId in @($eventIds | Sort-Object -Unique)) {
        $facts = @(Get-InternEvaluationFactsForEvent $EvidenceFactsByEventId $eventId)
        foreach ($fact in $facts) {
            $kind = ([string](Get-InternV012PropertyValue $fact "kind" "")).Trim().ToLowerInvariant()
            $status = ([string](Get-InternV012PropertyValue $fact "status" "")).Trim().ToLowerInvariant()
            $verification = ([string](Get-InternV012PropertyValue $fact "verification" "")).Trim().ToLowerInvariant()
            $origin = ([string](Get-InternV012PropertyValue $fact "origin" "")).Trim().ToLowerInvariant()
            $evidenceId = [string](Get-InternV012PropertyValue $fact "evidenceId" "")
            $factId = Get-InternV012StableId "fact" @(
                $eventId,
                $kind,
                $status,
                $verification,
                $origin,
                $evidenceId
            )
            [void]$records.Add([pscustomobject][ordered]@{
                schemaVersion = "0.12"
                factId = $factId
                eventId = $eventId
                kind = $kind
                status = $status
                verification = $verification
                origin = $origin
                evidenceId = $evidenceId
            })
        }
    }
    return @($records.ToArray() | Sort-Object eventId, factId)
}

function ConvertTo-InternV012EvidenceFactsByEventId {
    param([object[]]$EvidenceFacts)

    $result = [ordered]@{}
    foreach ($factGroup in @($EvidenceFacts | Group-Object eventId | Sort-Object Name)) {
        $result[[string]$factGroup.Name] = @(
            $factGroup.Group |
                Sort-Object factId |
                ForEach-Object {
                    [pscustomobject][ordered]@{
                        kind = [string]$_.kind
                        status = [string]$_.status
                        verification = [string]$_.verification
                        origin = [string]$_.origin
                        evidenceId = [string]$_.evidenceId
                    }
                }
        )
    }
    return $result
}

function Test-InternV012SameRevisionSourceIdentity {
    param(
        [object]$Left,
        [object]$Right
    )

    foreach ($propertyName in @(
        "date", "sourceType", "sourceInstanceId", "sourceRecordId", "eventKey"
    )) {
        if ([string]$Left.$propertyName -cne [string]$Right.$propertyName) {
            return $false
        }
    }
    return $true
}

function Get-InternV012RevisionRoot {
    param(
        [object]$Event,
        [hashtable]$PriorById
    )

    $cursor = $Event
    $visited = @{}
    while ($true) {
        $cursorId = [string]$cursor.eventId
        if ($visited.ContainsKey($cursorId)) {
            throw "Prior revision lineage is inconsistent."
        }
        $visited[$cursorId] = $true

        $parentId = [string]$cursor.lineage.supersedesEventId
        if ([string]::IsNullOrWhiteSpace($parentId)) {
            break
        }
        if (-not $PriorById.ContainsKey($parentId)) {
            throw "Prior revision lineage is inconsistent."
        }
        $parent = $PriorById[$parentId]

        # Explicit semantic replacement may connect different source records.
        # Only same-source links form a content-revision root.
        if (-not (Test-InternV012SameRevisionSourceIdentity $cursor $parent)) {
            break
        }
        if ([string]$parent.lineage.supersededByEventId -cne $cursorId) {
            throw "Prior revision lineage is inconsistent."
        }
        $cursor = $parent
    }
    return $cursor
}

function Get-InternV012RevisionRootKey {
    param([object]$RootEvent)

    return Get-InternV012StableId "revroot" @(
        [string]$RootEvent.date,
        [string]$RootEvent.sourceType,
        [string]$RootEvent.sourceInstanceId,
        [string]$RootEvent.sourceRecordId,
        [string]$RootEvent.eventKey,
        [string]$RootEvent.eventId
    )
}

function Resolve-InternV012CrossRunRevisions {
    param(
        [object[]]$CurrentEvents,
        [object[]]$PriorEvents,
        [object]$EvidenceFactsByEventId
    )

    $priorById = @{}
    foreach ($priorEvent in @($PriorEvents)) {
        $priorEventId = [string]$priorEvent.eventId
        if ($priorById.ContainsKey($priorEventId)) {
            throw "Prior revision lineage is inconsistent."
        }
        $priorById[$priorEventId] = $priorEvent
    }

    $currentLeafByRootKey = @{}
    foreach ($priorEvent in @($PriorEvents | Sort-Object eventId)) {
        $revisionRoot = Get-InternV012RevisionRoot $priorEvent $priorById
        $rootKey = Get-InternV012RevisionRootKey $revisionRoot
        if ([string]$priorEvent.validityState -cne "current") {
            continue
        }
        if ($currentLeafByRootKey.ContainsKey($rootKey)) {
            throw "Prior revision lineage has multiple current leaves."
        }
        $currentLeafByRootKey[$rootKey] = $priorEvent
    }

    $remappedFacts = [ordered]@{}
    foreach ($event in @($CurrentEvents | Sort-Object eventId)) {
        $originalEventId = [string]$event.eventId
        $originalOccurrenceId = [string]$event.sourceOccurrenceId
        $evidenceIdMap = @{}
        $incomingRoot = Get-InternV012RevisionRoot $event $priorById
        $incomingRootKey = Get-InternV012RevisionRootKey $incomingRoot
        $currentLeaf = $null
        if ($currentLeafByRootKey.ContainsKey($incomingRootKey)) {
            $currentLeaf = $currentLeafByRootKey[$incomingRootKey]
        }

        if ($null -ne $currentLeaf) {
            if ([string]$currentLeaf.contentFingerprint -ceq
                [string]$event.contentFingerprint) {
                $event.eventId = [string]$currentLeaf.eventId
                $event.sourceOccurrenceId = [string]$currentLeaf.sourceOccurrenceId
                $event.lineage.supersedesEventId = (
                    Get-InternV012PropertyValue `
                        $currentLeaf.lineage `
                        "supersedesEventId" `
                        $null
                )
            } else {
                $event.eventId = Get-InternV012StableId "evt" @(
                    [string]$incomingRoot.eventId,
                    [string]$event.contentFingerprint
                )
                $event.sourceOccurrenceId = Get-InternV012StableId "occ" @(
                    [string]$incomingRoot.sourceOccurrenceId,
                    [string]$event.contentFingerprint
                )
                $event.lineage.supersedesEventId = [string]$currentLeaf.eventId
            }
        } elseif ($priorById.ContainsKey($originalEventId)) {
            $priorEvent = $priorById[$originalEventId]
            if ([string]$priorEvent.validityState -cne "current" -or
                [string]$priorEvent.contentFingerprint -cne
                    [string]$event.contentFingerprint) {
                $event.eventId = Get-InternV012StableId "evt" @(
                    [string]$incomingRoot.eventId,
                    [string]$event.contentFingerprint
                )
                $event.sourceOccurrenceId = Get-InternV012StableId "occ" @(
                    [string]$incomingRoot.sourceOccurrenceId,
                    [string]$event.contentFingerprint
                )
            }
        }

        if ([string]$event.eventId -cne $originalEventId -or
            [string]$event.sourceOccurrenceId -cne $originalOccurrenceId) {
            foreach ($reference in @($event.evidenceRefs)) {
                $oldEvidenceId = [string]$reference.evidenceId
                $newEvidenceId = Get-InternV012StableId "evd" @(
                    [string]$event.eventId,
                    $oldEvidenceId
                )
                $reference.evidenceId = $newEvidenceId
                $evidenceIdMap[$oldEvidenceId] = $newEvidenceId
            }
        }

        $facts = @(
            Get-InternEvaluationFactsForEvent `
                -EvidenceFactsByEventId $EvidenceFactsByEventId `
                -EventId $originalEventId
        )
        if ($facts.Count -gt 0) {
            $factCopies = New-Object System.Collections.Generic.List[object]
            foreach ($fact in $facts) {
                $evidenceId = [string](
                    Get-InternV012PropertyValue $fact "evidenceId" ""
                )
                if ($evidenceIdMap.ContainsKey($evidenceId)) {
                    $evidenceId = [string]$evidenceIdMap[$evidenceId]
                }
                [void]$factCopies.Add([pscustomobject][ordered]@{
                    kind = [string](Get-InternV012PropertyValue $fact "kind" "")
                    status = [string](Get-InternV012PropertyValue $fact "status" "")
                    verification = [string](
                        Get-InternV012PropertyValue $fact "verification" ""
                    )
                    origin = [string](Get-InternV012PropertyValue $fact "origin" "")
                    evidenceId = $evidenceId
                })
            }
            $remappedFacts[[string]$event.eventId] = @($factCopies.ToArray())
        }
    }
    return [pscustomobject][ordered]@{
        events = @($CurrentEvents | Sort-Object eventId)
        evidenceFactsByEventId = $remappedFacts
    }
}

function Merge-InternV012LedgerEvents {
    param(
        [object[]]$CurrentEvents,
        [object[]]$PriorEvents = @()
    )

    $byId = @{}
    $currentIds = @{}
    $supersededBy = @{}
    foreach ($currentEvent in @($CurrentEvents)) {
        $currentIds[[string]$currentEvent.eventId] = $true
        $supersedesEventId = [string]$currentEvent.lineage.supersedesEventId
        if (-not [string]::IsNullOrWhiteSpace($supersedesEventId)) {
            $supersededBy[$supersedesEventId] = [string]$currentEvent.eventId
        }
    }
    foreach ($priorEvent in @($PriorEvents)) {
        $priorCopy = (
            $priorEvent |
                ConvertTo-Json -Depth 50 -Compress |
                ConvertFrom-Json -ErrorAction Stop
        )
        if ([string]$priorCopy.validityState -ceq "current" -and
            $supersededBy.ContainsKey([string]$priorCopy.eventId)) {
            $priorCopy.validityState = "superseded"
            $priorCopy.visibility = "excluded"
            $priorCopy.lineage.supersededByEventId = [string](
                $supersededBy[[string]$priorCopy.eventId]
            )
            Add-InternV012ReasonCode $priorCopy "source_superseded"
        } elseif ([string]$priorCopy.validityState -ceq "current" -and
            -not $currentIds.ContainsKey([string]$priorCopy.eventId)) {
            $priorCopy.visibility = "excluded"
            Add-InternV012ReasonCode $priorCopy "not_observed_current_generation"
        }
        $byId[[string]$priorCopy.eventId] = $priorCopy
    }
    foreach ($currentEvent in @($CurrentEvents)) {
        $eventId = [string]$currentEvent.eventId
        if ($byId.ContainsKey($eventId)) {
            $priorEvent = $byId[$eventId]
            if ([string]$priorEvent.contentFingerprint -cne [string]$currentEvent.contentFingerprint -or
                [string]$priorEvent.sourceOccurrenceId -cne [string]$currentEvent.sourceOccurrenceId) {
                throw "Prior ledger event is inconsistent."
            }
            if ([string]$priorEvent.validityState -cne "current") {
                continue
            }
        }
        $byId[$eventId] = $currentEvent
    }
    return @(
        Resolve-InternV012LedgerDedup -Events @(
            $byId.Values | Sort-Object eventId
        )
    )
}

function Merge-InternV012EvidenceFactRecords {
    param(
        [object[]]$CurrentFacts,
        [object[]]$PriorFacts = @()
    )

    $byId = @{}
    foreach ($fact in @($PriorFacts + $CurrentFacts)) {
        $factId = [string]$fact.factId
        if ($byId.ContainsKey($factId)) {
            foreach ($name in @(
                "schemaVersion", "factId", "eventId", "kind", "status",
                "verification", "origin", "evidenceId"
            )) {
                if ([string]$byId[$factId].$name -cne [string]$fact.$name) {
                    throw "Prior evaluation fact is inconsistent."
                }
            }
            continue
        }
        $byId[$factId] = $fact
    }
    return @($byId.Values | Sort-Object eventId, factId)
}

function New-InternV012GenerationHistory {
    param([object]$PriorAuditModel)

    if ($null -eq $PriorAuditModel) {
        return @()
    }
    $history = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @($PriorAuditModel.generationHistory)) {
        [void]$history.Add($entry)
    }
    [void]$history.Add([pscustomobject][ordered]@{
        generationId = [string]$PriorAuditModel.generationId
        generatedForDate = [string]$PriorAuditModel.generatedForDate
        previousGenerationId = $PriorAuditModel.previousGenerationId
        markdownSha256 = [string]$PriorAuditModel.markdownSha256
        workstreams = @($PriorAuditModel.workstreams)
        attributions = @($PriorAuditModel.attributions)
        sourceStatuses = @($PriorAuditModel.sourceStatuses)
        cutoffMetadata = @($PriorAuditModel.cutoffMetadata)
    })
    return @($history.ToArray())
}

function New-InternV012GenerationId {
    return "gen:$([guid]::NewGuid().ToString('N'))"
}

function Set-InternV012EvaluationStates {
    param(
        [object[]]$Events,
        [object[]]$Evaluations
    )

    $evaluationByEventId = @{}
    foreach ($evaluation in @($Evaluations)) {
        $evaluationByEventId[[string]$evaluation.eventId] = $evaluation
    }
    foreach ($event in @($Events)) {
        $eventId = [string]$event.eventId
        if (-not $evaluationByEventId.ContainsKey($eventId)) {
            throw "Evaluation result is unavailable."
        }
        $evaluation = $evaluationByEventId[$eventId]
        if ([string]$event.dedupState -ceq "collision" -and
            [string]$evaluation.visibility -cne "excluded") {
            $event.visibility = "review_only"
            $evaluation.visibility = "review_only"
            $evaluation.needsHumanReview = $true
        } else {
            $event.visibility = [string]$evaluation.visibility
        }
        Add-InternV012ReasonCode $event ([string]$evaluation.visibilityReasonCode)
    }
    return @($Events | Sort-Object eventId)
}

function New-InternV012AttributionSet {
    param(
        [object[]]$Events,
        [object[]]$Evaluations,
        [object]$WorkstreamResult,
        [string]$AttributedAt
    )

    $evaluationByEventId = @{}
    foreach ($evaluation in @($Evaluations)) {
        $evaluationByEventId[[string]$evaluation.eventId] = $evaluation
    }
    $linkByEventId = @{}
    foreach ($decision in @($WorkstreamResult.linkDecisions)) {
        $linkByEventId[[string]$decision.eventId] = $decision
    }

    $attributions = New-Object System.Collections.Generic.List[object]
    foreach ($event in @($Events | Sort-Object eventId)) {
        if ([string]$event.validityState -cne "current") {
            continue
        }
        $eventId = [string]$event.eventId
        if (-not $evaluationByEventId.ContainsKey($eventId)) {
            throw "Evaluation result is unavailable."
        }
        $evaluation = $evaluationByEventId[$eventId]
        $outcomeClass = [string]$evaluation.claimKind
        $primarySection = switch ($outcomeClass) {
            "completed" { "completed_work"; break }
            "progress" { "progress"; break }
            "problem_discovered" { "problem"; break }
            "blocked" { "blocked"; break }
            default { "evidence_only"; break }
        }

        $withheld = (
            [string]$evaluation.visibility -ceq "excluded" -or
            [string]$event.dedupState -ceq "duplicate" -or
            [string]$evaluation.claimReasonCode -ceq "workspace_snapshot_unverified"
        )
        $needsHumanReview = [bool]$evaluation.needsHumanReview
        if ($withheld) {
            $primarySection = "audit_only"
            $needsHumanReview = $false
        } elseif ([string]$event.dedupState -ceq "collision" -or $needsHumanReview) {
            $primarySection = "human_review"
        } elseif ([string]$event.reportDisposition -ceq "communication") {
            $primarySection = "collaboration"
        }

        $state = "unassigned"
        $workstreamId = ""
        if ($withheld) {
            $state = "withheld"
        } elseif ($linkByEventId.ContainsKey($eventId) -and
            $null -ne $linkByEventId[$eventId].workstreamId) {
            $state = "assigned"
            $workstreamId = [string]$linkByEventId[$eventId].workstreamId
        }

        $actorKind = [string]$event.actor
        if (-not (@("human", "agent", "system", "unknown") -ccontains $actorKind)) {
            $actorKind = "unknown"
        }
        $role = switch ($actorKind) {
            "human" { "owner"; break }
            "agent" { "contributor"; break }
            "system" { "system"; break }
            default { "unknown"; break }
        }

        [void]$attributions.Add((New-InternAttributionRecord `
            -Event $event `
            -State $state `
            -WorkstreamId $workstreamId `
            -OutcomeClass $outcomeClass `
            -PrimarySection $primarySection `
            -DecisionBasis "deterministic_rule" `
            -Confidence ([string]$evaluation.confidence) `
            -NeedsHumanReview $needsHumanReview `
            -ReasonCode ([string]$evaluation.claimReasonCode) `
            -AttributedAt $AttributedAt `
            -ActorKind $actorKind `
            -Role $role `
            -SecondaryTags @([string]$event.sourceType, [string]$evaluation.visibilityReasonCode)))
    }
    return @($attributions.ToArray() | Sort-Object eventId, attributionId)
}

function New-InternV012IntegratedArtifacts {
    param(
        [object[]]$LegacyEvents,
        [string]$Date,
        [object]$Filters,
        [object]$SourceStatus,
        [object]$EvidenceFactsByEventId = $null,
        [object[]]$WorkstreamDefinitions = @(),
        [object[]]$ExplicitLinks = @(),
        [object[]]$HumanConfirmations = @(),
        [object]$PriorAuditModel = $null,
        [string]$GenerationId = "",
        [bool]$SummaryEnabled = $true,
        [int]$SummaryMaxItems = 3,
        [bool]$IncludeFeishuSummary = $false,
        [bool]$IncludeFeishuSourceStatus = $false
    )

    $occurrences = @(ConvertTo-InternV012LegacyOccurrences -Events @($LegacyEvents) -Date $Date)
    $currentLedgerEvents = @(ConvertTo-InternEventLedger -Occurrences $occurrences -Date $Date)
    if ($null -eq $EvidenceFactsByEventId) {
        $EvidenceFactsByEventId = New-InternV012EvidenceFactsByEventId `
            -Occurrences $occurrences `
            -LedgerEvents $currentLedgerEvents
    }
    $priorEvents = @()
    $priorEvidenceFacts = @()
    if ($null -ne $PriorAuditModel) {
        if ([string]$PriorAuditModel.generatedForDate -cne $Date) {
            throw "Prior audit date is invalid."
        }
        $priorEvents = @($PriorAuditModel.internEvents)
        $priorEvidenceFacts = @($PriorAuditModel.evidenceFacts)
    }
    $revisionResult = Resolve-InternV012CrossRunRevisions `
        -CurrentEvents $currentLedgerEvents `
        -PriorEvents $priorEvents `
        -EvidenceFactsByEventId $EvidenceFactsByEventId
    $currentLedgerEvents = @($revisionResult.events)
    $EvidenceFactsByEventId = $revisionResult.evidenceFactsByEventId
    $currentEvidenceFacts = @(
        ConvertTo-InternV012EvidenceFactRecords $EvidenceFactsByEventId
    )
    $ledgerEvents = @(
        Merge-InternV012LedgerEvents `
            -CurrentEvents $currentLedgerEvents `
            -PriorEvents $priorEvents
    )
    $evidenceFactRecords = @(
        Merge-InternV012EvidenceFactRecords `
            -CurrentFacts $currentEvidenceFacts `
            -PriorFacts $priorEvidenceFacts
    )
    $EvidenceFactsByEventId = ConvertTo-InternV012EvidenceFactsByEventId `
        -EvidenceFacts $evidenceFactRecords
    $evaluations = @()
    if ($ledgerEvents.Count -gt 0) {
        $evaluations = @(Resolve-InternEventEvaluations `
            -Events $ledgerEvents `
            -EvidenceFactsByEventId $EvidenceFactsByEventId `
            -Filters $Filters)
    }
    $ledgerEvents = @(Set-InternV012EvaluationStates -Events $ledgerEvents -Evaluations $evaluations)

    $workstreamResult = New-InternWorkstreamViews `
        -Events $ledgerEvents `
        -Definitions @($WorkstreamDefinitions) `
        -ExplicitLinks @($ExplicitLinks) `
        -HumanConfirmations @($HumanConfirmations)
    $attributedAt = "${Date}T23:59:59+08:00"
    $attributions = @(New-InternV012AttributionSet `
        -Events $ledgerEvents `
        -Evaluations $evaluations `
        -WorkstreamResult $workstreamResult `
        -AttributedAt $attributedAt)
    $workstreams = @(
        foreach ($workstream in @($workstreamResult.workstreams)) {
            Resolve-InternWorkstreamState `
                -Workstream $workstream `
                -Events $ledgerEvents `
                -Attributions $attributions `
                -UpdatedAt $attributedAt
        }
    )

    $SourceStatus.eventsCollected = $ledgerEvents.Count
    $SourceStatus.eventsAfterDedup = @(
        $ledgerEvents |
            Where-Object { [string]$_.dedupState -cne "duplicate" }
    ).Count
    $SourceStatus.duplicatesCollapsed = @(
        $ledgerEvents |
            Where-Object { [string]$_.dedupState -ceq "duplicate" }
    ).Count
    $collisionCount = @(
        $ledgerEvents |
            Where-Object { $null -ne $_.lineage.collisionGroupId } |
            ForEach-Object { [string]$_.lineage.collisionGroupId } |
            Sort-Object -Unique
    ).Count
    $SourceStatus.dedupKeyCollisions = [Math]::Max(
        [int]$SourceStatus.dedupKeyCollisions,
        [int]$collisionCount
    )
    $feishuCommunicationCollisionCount = @(
        $ledgerEvents |
            Where-Object {
                [string]$_.sourceType -ceq "feishu_communication" -and
                $null -ne $_.lineage.collisionGroupId
            } |
            ForEach-Object { [string]$_.lineage.collisionGroupId } |
            Sort-Object -Unique
    ).Count
    if ($feishuCommunicationCollisionCount -gt 0) {
        $SourceStatus.feishuCommunicationConflicts = [Math]::Max(
            [int]$SourceStatus.feishuCommunicationConflicts,
            [int]$feishuCommunicationCollisionCount
        )
        if ([string]$SourceStatus.feishuCommunicationStatus -ceq "loaded") {
            $SourceStatus.feishuCommunicationStatus = "partial"
        }
    }

    if ([string]::IsNullOrWhiteSpace($GenerationId)) {
        $GenerationId = New-InternV012GenerationId
    }
    $previousGenerationId = $null
    if ($null -ne $PriorAuditModel) {
        $previousGenerationId = [string]$PriorAuditModel.generationId
    }
    $generationHistory = @(
        New-InternV012GenerationHistory -PriorAuditModel $PriorAuditModel
    )
    $auditModel = New-InternAuditModel `
        -InternEvents $ledgerEvents `
        -EvidenceFacts $evidenceFactRecords `
        -Workstreams $workstreams `
        -Attributions $attributions `
        -SourceStatuses @(Get-SourceStatusRecords -SourceStatus $SourceStatus) `
        -CutoffMetadata @(Get-CutoffMetadataRecords -SourceStatus $SourceStatus) `
        -GenerationId $GenerationId `
        -GeneratedForDate $Date `
        -PreviousGenerationId $previousGenerationId `
        -GenerationHistory $generationHistory
    $legacySummary = $null
    if ($SummaryEnabled) {
        $legacyFilteredEvents = @(Set-EventFilterState -Events @($LegacyEvents) -Filters $Filters)
        $legacySummary = Get-LightweightDailySummary `
            -Events $legacyFilteredEvents `
            -MaxItems $SummaryMaxItems `
            -SourceStatus $SourceStatus
    }
    $markdown = ConvertTo-InternDailyMarkdown `
            -AuditModel $auditModel `
            -LegacySummary $legacySummary `
            -LegacySourceStatus $SourceStatus `
            -IncludeFeishuSummary $IncludeFeishuSummary `
            -IncludeFeishuSourceStatus $IncludeFeishuSourceStatus
    $auditModel.markdownSha256 = Get-InternV012Utf8Sha256 $markdown
    return [pscustomobject][ordered]@{
        auditModel = $auditModel
        auditJson = ConvertTo-InternAuditJson -AuditModel $auditModel
        markdown = $markdown
    }
}

function Get-InternV012FileSha256 {
    param([byte[]]$Bytes)

    $sha256 = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha256.ComputeHash($Bytes)
        return (($hash | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally {
        $sha256.Dispose()
    }
}

function Read-InternV012StrictUtf8File {
    param([string]$Path)

    $bytes = [IO.File]::ReadAllBytes($Path)
    $offset = 0
    if ($bytes.Length -ge 3 -and
        $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $offset = 3
    }
    $encoding = New-Object Text.UTF8Encoding($false, $true)
    try {
        $text = $encoding.GetString($bytes, $offset, $bytes.Length - $offset)
    } catch {
        throw "UTF-8 artifact is invalid."
    }
    return [pscustomobject][ordered]@{
        text = $text
        sha256 = Get-InternV012FileSha256 $bytes
    }
}

function ConvertTo-InternV012ArtifactBytes {
    param(
        [AllowEmptyString()][string]$Text,
        [bool]$IncludeBom = $true
    )

    $encoding = New-Object Text.UTF8Encoding($IncludeBom, $true)
    $payload = $encoding.GetBytes($Text + [Environment]::NewLine)
    $preamble = $encoding.GetPreamble()
    $bytes = New-Object byte[] ($preamble.Length + $payload.Length)
    [Array]::Copy($preamble, 0, $bytes, 0, $preamble.Length)
    [Array]::Copy($payload, 0, $bytes, $preamble.Length, $payload.Length)
    return ,$bytes
}

function Read-InternV012PriorAuditPair {
    param(
        [string]$AuditPath,
        [string]$MarkdownPath,
        [string]$Date
    )

    $auditExists = Test-Path -LiteralPath $AuditPath -PathType Leaf
    $markdownExists = Test-Path -LiteralPath $MarkdownPath -PathType Leaf
    if (-not $auditExists -and -not $markdownExists) {
        return $null
    }
    if (-not $auditExists -or -not $markdownExists) {
        throw "Prior artifact pair is incomplete."
    }
    $auditFile = Read-InternV012StrictUtf8File $AuditPath
    $markdownFile = Read-InternV012StrictUtf8File $MarkdownPath
    try {
        $parsedAudit = $auditFile.text | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Prior audit artifact is invalid."
    }
    $auditModel = ConvertTo-InternV012ValidatedAuditArtifact $parsedAudit
    if ([string]$auditModel.generatedForDate -cne $Date -or
        [string]$auditModel.markdownSha256 -cne [string]$markdownFile.sha256) {
        throw "Prior artifact pair is inconsistent."
    }
    $generationMarker = "<!-- intern-ledger-generation:$($auditModel.generationId) -->"
    if (-not $markdownFile.text.StartsWith(
            $generationMarker,
            [StringComparison]::Ordinal
        )) {
        throw "Prior artifact pair is inconsistent."
    }
    return $auditModel
}

function Invoke-InternV012WriteFault {
    param(
        [scriptblock]$FaultInjector,
        [string]$Stage
    )

    if ($null -ne $FaultInjector) {
        & $FaultInjector $Stage
    }
}

function Write-InternV012DurableTempFile {
    param(
        [string]$DestinationPath,
        [string]$Text,
        [string]$GenerationId,
        [bool]$IncludeBom = $true,
        [scriptblock]$Validator,
        [scriptblock]$FaultInjector,
        [string]$FaultStage
    )

    Invoke-InternV012WriteFault $FaultInjector $FaultStage
    $directory = Split-Path -Parent $DestinationPath
    $tempPath = Join-Path $directory (
        ".i12-$([guid]::NewGuid().ToString('N')).tmp"
    )
    $stream = $null
    try {
        $bytes = ConvertTo-InternV012ArtifactBytes -Text $Text -IncludeBom $IncludeBom
        $stream = New-Object IO.FileStream(
            $tempPath,
            [IO.FileMode]::CreateNew,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None
        )
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
        $stream.Dispose()
        $stream = $null
        & $Validator $tempPath
        return $tempPath
    } catch {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
        if (Test-Path -LiteralPath $tempPath -PathType Leaf) {
            Remove-Item -LiteralPath $tempPath -Force
        }
        throw
    }
}

function Move-InternV012AtomicReplacement {
    param(
        [string]$TempPath,
        [string]$DestinationPath
    )

    if (Test-Path -LiteralPath $DestinationPath -PathType Leaf) {
        $backupPath = Join-Path (Split-Path -Parent $DestinationPath) (
            ".i12-$([guid]::NewGuid().ToString('N')).bak"
        )
        try {
            [IO.File]::Replace($TempPath, $DestinationPath, $backupPath)
        } finally {
            if (Test-Path -LiteralPath $backupPath -PathType Leaf) {
                Remove-Item -LiteralPath $backupPath -Force
            }
        }
    } else {
        [IO.File]::Move($TempPath, $DestinationPath)
    }
}

function Write-InternV012ArtifactPair {
    param(
        [string]$AuditPath,
        [string]$MarkdownPath,
        [string]$AuditJson,
        [string]$Markdown,
        [object]$AuditModel,
        [scriptblock]$FaultInjector = $null
    )

    $auditTemp = $null
    $markdownTemp = $null
    try {
        $auditTemp = Write-InternV012DurableTempFile `
            -DestinationPath $AuditPath `
            -Text $AuditJson `
            -GenerationId ([string]$AuditModel.generationId) `
            -IncludeBom $false `
            -FaultInjector $FaultInjector `
            -FaultStage "audit_temp_write" `
            -Validator {
                param($path)
                $candidate = Read-InternV012StrictUtf8File $path
                $value = $candidate.text | ConvertFrom-Json -ErrorAction Stop
                $validated = ConvertTo-InternV012ValidatedAuditArtifact $value
                if ([string]$validated.generationId -cne [string]$AuditModel.generationId -or
                    [string]$validated.generatedForDate -cne [string]$AuditModel.generatedForDate -or
                    [string]$validated.markdownSha256 -cne [string]$AuditModel.markdownSha256) {
                    throw "Audit temp validation failed."
                }
            }
        $markdownTemp = Write-InternV012DurableTempFile `
            -DestinationPath $MarkdownPath `
            -Text $Markdown `
            -GenerationId ([string]$AuditModel.generationId) `
            -IncludeBom $true `
            -FaultInjector $FaultInjector `
            -FaultStage "markdown_temp_write" `
            -Validator {
                param($path)
                $candidate = Read-InternV012StrictUtf8File $path
                if ([string]$candidate.sha256 -cne [string]$AuditModel.markdownSha256 -or
                    -not $candidate.text.StartsWith(
                        "<!-- intern-ledger-generation:$($AuditModel.generationId) -->",
                        [StringComparison]::Ordinal
                    )) {
                    throw "Markdown temp validation failed."
                }
            }
        Invoke-InternV012WriteFault $FaultInjector "first_replace"
        Move-InternV012AtomicReplacement $auditTemp $AuditPath
        $auditTemp = $null
        Invoke-InternV012WriteFault $FaultInjector "between_replaces"
        Move-InternV012AtomicReplacement $markdownTemp $MarkdownPath
        $markdownTemp = $null
    } finally {
        foreach ($tempPath in @($auditTemp, $markdownTemp)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$tempPath) -and
                (Test-Path -LiteralPath $tempPath -PathType Leaf)) {
                Remove-Item -LiteralPath $tempPath -Force
            }
        }
    }
}

function Enter-InternV012GenerationLock {
    param(
        [string]$OutputDirectory,
        [string]$Date
    )

    $lockIdentity = Get-StableEventHash "$OutputDirectory|$Date"
    $mutex = New-Object Threading.Mutex($false, "Local\InternSkillV012-$lockIdentity")
    $acquired = $false
    try {
        try {
            $acquired = $mutex.WaitOne(30000)
        } catch [Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if (-not $acquired) {
            throw "Draft generation is already active."
        }
        return $mutex
    } catch {
        $mutex.Dispose()
        throw
    }
}

function Exit-InternV012GenerationLock {
    param([Threading.Mutex]$Mutex)

    if ($null -eq $Mutex) {
        return
    }
    try {
        $Mutex.ReleaseMutex()
    } finally {
        $Mutex.Dispose()
    }
}
