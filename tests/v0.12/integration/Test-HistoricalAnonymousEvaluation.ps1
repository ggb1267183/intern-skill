$ErrorActionPreference = "Stop"

function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    if ($Expected -cne $Actual) {
        throw "$Message Expected: $Expected; Actual: $Actual"
    }
}

$repositoryRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$moduleRoot = Join-Path $repositoryRoot "scripts\InternDailyDraft"
foreach ($name in @(
    "Core.ps1",
    "Evaluation.ps1",
    "EventWorkstream.ps1",
    "Invoke.ps1"
)) {
    . (Join-Path $moduleRoot $name)
}

$strictUtf8 = New-Object Text.UTF8Encoding($false, $true)
$fixturePath = Join-Path $PSScriptRoot "fixtures\historical-anonymous-v010.json"
$fixture = [IO.File]::ReadAllText($fixturePath, $strictUtf8) | ConvertFrom-Json
Assert-Equal "synthetic-anonymized-contract-corpus" $fixture.provenance "Corpus provenance changed."

$legacyEvents = New-Object System.Collections.Generic.List[object]
foreach ($case in @($fixture.cases)) {
    [void]$legacyEvents.Add((New-InternEvent `
        -Date ([string]$fixture.date) `
        -Source ([string]$case.source) `
        -Category ([string]$case.category) `
        -Actor ([string]$case.actor) `
        -Title ([string]$case.title) `
        -Details "anonymous historical-style detail" `
        -Evidence "anonymous historical-style evidence" `
        -Confidence ([string]$case.confidence) `
        -Relevance ([string]$case.relevance) `
        -ArtifactType ([string]$case.artifactType) `
        -EventKey ([string]$case.eventKey) `
        -ReportDisposition ([string]$case.reportDisposition) `
        -NeedsHumanReview $([bool](
            $case.PSObject.Properties.Name -contains "expectedNeedsHumanReview" -and
            [bool]$case.expectedNeedsHumanReview
        )) `
        -SummaryOrigin ([string]$case.summaryOrigin)))
}

$occurrences = @(ConvertTo-InternV012LegacyOccurrences `
    -Events @($legacyEvents.ToArray()) `
    -Date ([string]$fixture.date))
$ledger = @(ConvertTo-InternEventLedger `
    -Occurrences $occurrences `
    -Date ([string]$fixture.date))
$eventByKey = @{}
foreach ($event in @($ledger)) {
    $eventByKey[[string]$event.eventKey] = $event
}

$factsByEventId = New-InternV012EvidenceFactsByEventId `
    -Occurrences $occurrences `
    -Ledger $ledger
foreach ($case in @($fixture.cases)) {
    if (-not ($case.PSObject.Properties.Name -contains "fact")) {
        continue
    }
    $event = $eventByKey[[string]$case.eventKey]
    $existingFacts = @()
    if ($factsByEventId.Contains([string]$event.eventId)) {
        $existingFacts = @($factsByEventId[[string]$event.eventId])
    }
    $factsByEventId[[string]$event.eventId] = @($existingFacts) + @([pscustomobject][ordered]@{
        kind = [string]$case.fact.kind
        status = [string]$case.fact.status
        verification = [string]$case.fact.verification
        origin = [string]$case.fact.origin
        evidenceId = [string]$event.evidenceRefs[0].evidenceId
    })
}

$filters = [pscustomobject]@{
    includeKeywords = @("INCLUDE")
    excludeKeywords = @("EXCLUDE")
}
$results = @(Resolve-InternEventEvaluations `
    -Events $ledger `
    -EvidenceFactsByEventId $factsByEventId `
    -Filters $filters)
$resultByEventId = @{}
foreach ($result in @($results)) {
    $resultByEventId[[string]$result.eventId] = $result
}

$exact = 0
$outcomeCounts = @{}
foreach ($case in @($fixture.cases)) {
    $event = $eventByKey[[string]$case.eventKey]
    $result = $resultByEventId[[string]$event.eventId]
    Assert-Equal ([string]$case.expectedClaimKind) ([string]$result.claimKind) "Claim mismatch for $($case.caseId)."
    Assert-Equal ([string]$case.expectedVisibility) ([string]$result.visibility) "Visibility mismatch for $($case.caseId)."
    if ($case.PSObject.Properties.Name -contains "expectedNeedsHumanReview") {
        Assert-Equal ([bool]$case.expectedNeedsHumanReview) ([bool]$result.needsHumanReview) "Review mismatch for $($case.caseId)."
    }
    $exact++
    $claimKind = [string]$result.claimKind
    if (-not $outcomeCounts.ContainsKey($claimKind)) {
        $outcomeCounts[$claimKind] = 0
    }
    $outcomeCounts[$claimKind]++
}

foreach ($requiredOutcome in @(
    "completed",
    "progress",
    "problem_discovered",
    "blocked",
    "evidence_only"
)) {
    if (-not $outcomeCounts.ContainsKey($requiredOutcome)) {
        throw "Historical anonymous corpus omitted outcome: $requiredOutcome"
    }
}

$total = @($fixture.cases).Count
$accuracy = [Math]::Round((100.0 * $exact / $total), 1)
Write-Host "Historical anonymous evaluation: cases=$total exact=$exact accuracy=$accuracy%"
Write-Host "Outcome coverage: completed=$($outcomeCounts.completed) progress=$($outcomeCounts.progress) problem_discovered=$($outcomeCounts.problem_discovered) blocked=$($outcomeCounts.blocked) evidence_only=$($outcomeCounts.evidence_only)"
