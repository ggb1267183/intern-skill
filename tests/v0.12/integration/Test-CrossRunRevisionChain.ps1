$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

. (Join-Path $PSScriptRoot "ReleaseHardening.TestSupport.ps1")
foreach ($module in @(
    "Core.ps1",
    "Reliability.ps1",
    "Evaluation.ps1",
    "EventWorkstream.ps1",
    "Rendering.ps1",
    "Invoke.ps1"
)) {
    . (Join-Path $script:RHRepositoryRoot ("scripts\InternDailyDraft\" + $module))
}

$date = "2026-07-31"
$filters = [pscustomobject]@{
    includeKeywords = @("INCLUDE")
    excludeKeywords = @()
    projectKeywords = @()
}

function New-RevisionLegacyEvent {
    param([string]$Details)

    return New-InternEvent `
        -Date $date -Source "feishu" -Category "communication" `
        -Actor "human" -Title "INCLUDE revision" -Details $Details `
        -Confidence "low" -Relevance "medium" -ArtifactType "communication" `
        -EventKey "candidate-revision" -ReportDisposition "communication"
}

function New-RevisionArtifacts {
    param(
        [string]$Details,
        [string]$GenerationId,
        [object]$PriorAuditModel = $null
    )

    $status = New-SourceStatus
    Set-ReliabilityDateWindow `
        $status `
        ([datetime]$date) `
        ([datetime]$date).AddDays(1)
    return New-InternV012IntegratedArtifacts `
        -LegacyEvents @((New-RevisionLegacyEvent $Details)) `
        -Date $date `
        -Filters $filters `
        -SourceStatus $status `
        -PriorAuditModel $PriorAuditModel `
        -GenerationId $GenerationId
}

function Get-RevisionByDetails {
    param(
        [object]$AuditModel,
        [string]$Details
    )

    $matches = @($AuditModel.internEvents | Where-Object {
        [string]$_.details -ceq $Details
    })
    Assert-RHEqual 1 $matches.Count "A revision version is not unique."
    return $matches[0]
}

$first = New-RevisionArtifacts `
    "first safe version" `
    "gen:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
$second = New-RevisionArtifacts `
    "second safe version" `
    "gen:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" `
    $first.auditModel
$third = New-RevisionArtifacts `
    "third safe version" `
    "gen:cccccccccccccccccccccccccccccccc" `
    $second.auditModel

Assert-RHEqual 3 @($third.auditModel.internEvents).Count "A distinct revision was erased."
$v1 = Get-RevisionByDetails $third.auditModel "first safe version"
$v2 = Get-RevisionByDetails $third.auditModel "second safe version"
$v3 = Get-RevisionByDetails $third.auditModel "third safe version"
Assert-RHEqual "superseded" $v1.validityState "v1 became current again."
Assert-RHEqual "superseded" $v2.validityState "v2 was not superseded."
Assert-RHEqual "current" $v3.validityState "v3 is not current."
Assert-RHEqual 1 @($third.auditModel.internEvents | Where-Object {
    [string]$_.validityState -ceq "current"
}).Count "Three distinct versions did not leave exactly one current leaf."
Assert-RHEqual $v2.eventId $v1.lineage.supersededByEventId "v1 -> v2 is missing."
Assert-RHEqual $v1.eventId $v2.lineage.supersedesEventId "v2 -> v1 is missing."
Assert-RHEqual $v3.eventId $v2.lineage.supersededByEventId "v2 -> v3 is missing."
Assert-RHEqual $v2.eventId $v3.lineage.supersedesEventId "v3 -> v2 is missing."

$fourth = New-RevisionArtifacts `
    "third safe version" `
    "gen:dddddddddddddddddddddddddddddddd" `
    $third.auditModel
Assert-RHEqual 3 @($fourth.auditModel.internEvents).Count "Repeating v3 created another version."
$reusedLeaf = Get-RevisionByDetails $fourth.auditModel "third safe version"
Assert-RHEqual $v3.eventId $reusedLeaf.eventId "Repeating v3 changed the leaf identity."
Assert-RHEqual 1 @($fourth.auditModel.internEvents | Where-Object {
    [string]$_.validityState -ceq "current"
}).Count "Repeating v3 did not preserve one current leaf."
$reusedV2 = Get-RevisionByDetails $fourth.auditModel "second safe version"
Assert-RHEqual $reusedLeaf.eventId $reusedV2.lineage.supersededByEventId "Repeated v3 lost v2 -> v3."
Assert-RHEqual $reusedV2.eventId $reusedLeaf.lineage.supersedesEventId "Repeated v3 lost v3 -> v2."

$ambiguousAudit = (
    $third.auditModel |
        ConvertTo-Json -Depth 100 -Compress |
        ConvertFrom-Json -ErrorAction Stop
)
$ambiguousV1 = Get-RevisionByDetails $ambiguousAudit "first safe version"
$ambiguousV1.validityState = "current"
$failedClosed = $false
try {
    [void](New-RevisionArtifacts `
        "third safe version" `
        "gen:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" `
        $ambiguousAudit)
} catch {
    $failedClosed = $true
}
Assert-RHTrue $failedClosed "Multiple current leaves did not fail closed."

Write-Host "[PASS] three distinct revisions, repeated leaf, and ambiguous-current guard"
