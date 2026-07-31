$ErrorActionPreference = "Stop"

$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    if ($Expected -cne $Actual) {
        throw "$Message Expected: $Expected; Actual: $Actual"
    }
}

function Invoke-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:Passed++
        Write-Host "[PASS] $Name"
    } catch {
        $script:Failed++
        Write-Host "[FAIL] $Name"
        Write-Host "       $($_.Exception.Message)"
    }
}

function New-TestSourceStatus {
    $status = New-SourceStatus
    Set-ReliabilityDateWindow `
        -SourceStatus $status `
        -WindowStart ([datetime]"2026-07-10") `
        -WindowEnd ([datetime]"2026-07-11")
    Set-LegacyReliabilitySourceResult `
        -SourceStatus $status `
        -SourceType "feishu_manual" `
        -SourceInstanceId "feishu_manual:configured" `
        -LegacyStatus "disabled"
    return $status
}

function New-TestLegacyEvents {
    $git = New-InternEvent `
        -Date "2026-07-10" `
        -Source "git" `
        -Category "code" `
        -Actor "human" `
        -Title "INCLUDE anonymous commit" `
        -Details "anonymous implementation detail" `
        -Evidence "Commit: anonymous" `
        -Confidence "high" `
        -Relevance "high" `
        -ArtifactType "code" `
        -EventKey "git|commit|anonymous"
    $excluded = New-InternEvent `
        -Date "2026-07-10" `
        -Source "feishu" `
        -Category "general" `
        -Actor "human" `
        -Title "INCLUDE EXCLUDE anonymous note" `
        -Details "anonymous note" `
        -Confidence "medium" `
        -Relevance "high" `
        -ArtifactType "document" `
        -EventKey "feishu|note|excluded"
    $model = New-InternEvent `
        -Date "2026-07-10" `
        -Source "feishu" `
        -Category "communication" `
        -Actor "human" `
        -Title "INCLUDE anonymous model candidate" `
        -Details "anonymous candidate" `
        -Confidence "low" `
        -Relevance "medium" `
        -ArtifactType "communication" `
        -EventKey "candidate-anonymous" `
        -NeedsHumanReview $true `
        -ReportDisposition "review_only" `
        -SummaryOrigin "model"
    $communication = New-InternEvent `
        -Date "2026-07-10" `
        -Source "feishu" `
        -Category "communication" `
        -Actor "human" `
        -Title "INCLUDE anonymous communication" `
        -Details "anonymous communication detail" `
        -Confidence "medium" `
        -Relevance "high" `
        -ArtifactType "communication" `
        -EventKey "feishu|communication|anonymous" `
        -ReportDisposition "communication"
    return @($git, $git.PSObject.Copy(), $excluded, $model, $communication)
}

$repositoryRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$moduleRoot = Join-Path $repositoryRoot "scripts\InternDailyDraft"
foreach ($name in @(
    "Core.ps1",
    "Reliability.ps1",
    "Evaluation.ps1",
    "EventWorkstream.ps1",
    "Rendering.ps1",
    "Invoke.ps1"
)) {
    . (Join-Path $moduleRoot $name)
}
$filters = [pscustomobject]@{
    includeKeywords = @("INCLUDE")
    excludeKeywords = @("EXCLUDE")
    projectKeywords = @()
}

Invoke-Case "integrated ledger preserves every legacy occurrence" {
    $artifacts = New-InternV012IntegratedArtifacts `
        -LegacyEvents (New-TestLegacyEvents) `
        -Date "2026-07-10" `
        -Filters $filters `
        -GenerationId "gen:11111111111111111111111111111111" `
        -SourceStatus (New-TestSourceStatus)
    Assert-Equal 5 @($artifacts.auditModel.internEvents).Count "Legacy occurrence count changed."
    Assert-Equal 5 @($artifacts.auditModel.attributions).Count "Current attribution count changed."
    Assert-Equal 1 @($artifacts.auditModel.internEvents | Where-Object {
        [string]$_.dedupState -ceq "duplicate"
    }).Count "Exact duplicate lineage was not retained."
}

Invoke-Case "exclude priority keeps collision occurrences out of human review" {
    $first = New-InternEvent `
        -Date "2026-07-10" `
        -Source "feishu" `
        -Category "general" `
        -Actor "human" `
        -Title "INCLUDE EXCLUDE anonymous collision" `
        -Details "anonymous first detail" `
        -Confidence "high" `
        -Relevance "high" `
        -ArtifactType "document" `
        -EventKey "feishu|note|excluded-collision"
    $second = New-InternEvent `
        -Date "2026-07-10" `
        -Source "feishu" `
        -Category "general" `
        -Actor "human" `
        -Title "INCLUDE EXCLUDE anonymous collision" `
        -Details "anonymous second detail" `
        -Confidence "high" `
        -Relevance "high" `
        -ArtifactType "document" `
        -EventKey "feishu|note|excluded-collision"
    $artifacts = New-InternV012IntegratedArtifacts `
        -LegacyEvents @($first, $second) `
        -Date "2026-07-10" `
        -Filters $filters `
        -GenerationId "gen:22222222222222222222222222222222" `
        -SourceStatus (New-TestSourceStatus)
    $collisionEvents = @($artifacts.auditModel.internEvents | Where-Object {
        [string]$_.dedupState -ceq "collision"
    })
    Assert-Equal 2 $collisionEvents.Count "Collision occurrences were lost."
    Assert-Equal 2 @($collisionEvents | Where-Object {
        [string]$_.visibility -ceq "excluded" -and
        @($_.reasonCodes) -ccontains "exclude_keyword"
    }).Count "Exclude priority was overwritten by collision review."
    $collisionIds = @($collisionEvents | ForEach-Object { [string]$_.eventId })
    $collisionAttributions = @($artifacts.auditModel.attributions | Where-Object {
        $collisionIds -ccontains [string]$_.eventId
    })
    Assert-Equal 2 @($collisionAttributions | Where-Object {
        [string]$_.state -ceq "withheld" -and
        [string]$_.primarySection -ceq "audit_only" -and
        -not [bool]$_.needsHumanReview
    }).Count "Excluded collision entered human review."
}

Invoke-Case "evaluation and attribution keep five outcomes and visibility separate" {
    $artifacts = New-InternV012IntegratedArtifacts `
        -LegacyEvents (New-TestLegacyEvents) `
        -Date "2026-07-10" `
        -Filters $filters `
        -GenerationId "gen:11111111111111111111111111111111" `
        -SourceStatus (New-TestSourceStatus)
    $eventById = @{}
    foreach ($event in @($artifacts.auditModel.internEvents)) {
        $eventById[[string]$event.eventId] = $event
    }
    $gitAttribution = @($artifacts.auditModel.attributions | Where-Object {
        [string]$eventById[[string]$_.eventId].sourceType -ceq "git" -and
        [string]$eventById[[string]$_.eventId].dedupState -cne "duplicate"
    })
    Assert-Equal "progress" $gitAttribution[0].outcomeClass "Commit was promoted beyond progress."
    Assert-Equal "progress" $gitAttribution[0].primarySection "Commit section changed."

    $excludedAttribution = @($artifacts.auditModel.attributions | Where-Object {
        [string]$eventById[[string]$_.eventId].title -ceq "INCLUDE EXCLUDE anonymous note"
    })
    Assert-Equal 1 $excludedAttribution.Count "Excluded event decision is not unique."
    Assert-Equal "audit_only" $excludedAttribution[0].primarySection "Excluded event entered a human section."
    Assert-True (-not [bool]$excludedAttribution[0].needsHumanReview) "Excluded event entered review."

    $modelAttribution = @($artifacts.auditModel.attributions | Where-Object {
        [string]$eventById[[string]$_.eventId].evidenceOrigin -ceq "model"
    })
    Assert-Equal "evidence_only" $modelAttribution[0].outcomeClass "Model candidate exceeded its outcome ceiling."
    Assert-Equal "human_review" $modelAttribution[0].primarySection "Model candidate skipped review."

    $communicationAttribution = @($artifacts.auditModel.attributions | Where-Object {
        [string]$eventById[[string]$_.eventId].sourceType -ceq "feishu_communication"
    })
    Assert-Equal "collaboration" $communicationAttribution[0].primarySection "Manual communication left its explicit section."
}

Invoke-Case "all disabled Feishu sources stay in audit and leave Markdown quiet" {
    $artifacts = New-InternV012IntegratedArtifacts `
        -LegacyEvents @() `
        -Date "2026-07-10" `
        -Filters $filters `
        -SourceStatus (New-TestSourceStatus)
    $feishuTypes = @(
        "feishu_manual",
        "feishu_communication",
        "feishu_polling",
        "feishu_event"
    )
    $feishuStatuses = @($artifacts.auditModel.sourceStatuses | Where-Object {
        $feishuTypes -ccontains [string]$_.sourceType
    })
    Assert-Equal 4 $feishuStatuses.Count "Audit omitted a disabled Feishu source."
    Assert-Equal 4 @($feishuStatuses | Where-Object {
        [string]$_.status -ceq "disabled"
    }).Count "A disabled Feishu source changed status."
    Assert-True (-not $artifacts.markdown.Contains("飞书安全摘要")) "Disabled Feishu summary entered Markdown."
    Assert-True (-not $artifacts.markdown.Contains("- feishu_")) "Disabled Feishu SourceStatus entered Markdown."
}

Invoke-Case "integrated artifacts are deterministic and keep ten top-level sections" {
    $first = New-InternV012IntegratedArtifacts `
        -LegacyEvents (New-TestLegacyEvents) `
        -Date "2026-07-10" `
        -Filters $filters `
        -GenerationId "gen:11111111111111111111111111111111" `
        -SourceStatus (New-TestSourceStatus)
    $second = New-InternV012IntegratedArtifacts `
        -LegacyEvents (New-TestLegacyEvents) `
        -Date "2026-07-10" `
        -Filters $filters `
        -GenerationId "gen:11111111111111111111111111111111" `
        -SourceStatus (New-TestSourceStatus)
    Assert-Equal $first.auditJson $second.auditJson "Audit JSON changed for identical input."
    Assert-Equal $first.markdown $second.markdown "Markdown changed for identical input."
    Assert-Equal 10 @([regex]::Matches($first.markdown, "(?m)^# ")).Count "Top-level section count changed."
}

Write-Host ""
Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
Write-Host "All v0.12 Integration tests passed."
