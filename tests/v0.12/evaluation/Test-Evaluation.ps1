$ErrorActionPreference = "Stop"

$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-False {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)

    if ($Expected -is [array] -or $Actual -is [array]) {
        $expectedJson = $Expected | ConvertTo-Json -Depth 20 -Compress
        $actualJson = $Actual | ConvertTo-Json -Depth 20 -Compress
        if (-not [string]::Equals($expectedJson, $actualJson, [StringComparison]::Ordinal)) {
            throw "$Message Expected=$expectedJson Actual=$actualJson"
        }
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) {
        throw "$Message Expected=$Expected Actual=$Actual"
    }
}

function Assert-Contains {
    param([object[]]$Values, [object]$Expected, [string]$Message)
    if (@($Values) -notcontains $Expected) {
        throw $Message
    }
}

function Assert-NotContains {
    param([string]$Text, [string]$Unexpected, [string]$Message)
    if ($Text.IndexOf($Unexpected, [StringComparison]::Ordinal) -ge 0) {
        throw $Message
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

function New-TestEvidenceReference {
    param(
        [string]$EvidenceId,
        [string]$Kind
    )

    return [pscustomobject]@{
        evidenceId = $EvidenceId
        kind = $Kind
        safeLocator = "synthetic:$EvidenceId"
        observedAt = "2026-07-10T09:00:00+08:00"
    }
}

function New-TestEvidenceFact {
    param(
        [string]$Kind,
        [string]$Status,
        [string]$Verification = "verified",
        [string]$Origin = "source",
        [string]$EvidenceId = ""
    )

    return [pscustomobject]@{
        kind = $Kind
        status = $Status
        verification = $Verification
        origin = $Origin
        evidenceId = $EvidenceId
    }
}

function New-TestEvaluationEvent {
    param(
        [string]$EventId,
        [string]$Title = "INCLUDE synthetic engineering event",
        [string]$SourceType = "manual_notes",
        [string]$Actor = "human",
        [string]$Category = "general",
        [string]$ArtifactType = "document",
        [string]$Confidence = "high",
        [string]$Relevance = "high",
        [string]$ReportDisposition = "standard",
        [string]$ValidityState = "current",
        [string]$DedupState = "unique",
        [object[]]$EvidenceRefs = @(),
        [string]$SummaryOrigin = "source",
        [bool]$Sanitized = $true,
        [bool]$ContainsRawPrivateContent = $false,
        [bool]$NeedsHumanReview = $false
    )

    return [pscustomobject][ordered]@{
        schemaVersion = "0.12"
        eventId = $EventId
        eventKey = "synthetic|$EventId"
        date = "2026-07-10"
        occurredAt = "2026-07-10T09:00:00+08:00"
        sourceType = $SourceType
        sourceInstanceId = "synthetic-source"
        sourceRecordId = "record-$EventId"
        actor = $Actor
        category = $Category
        artifactType = $ArtifactType
        title = $Title
        details = "synthetic detail"
        confidence = $Confidence
        relevance = $Relevance
        reportDisposition = $ReportDisposition
        validityState = $ValidityState
        dedupState = $DedupState
        evidenceRefs = @($EvidenceRefs)
        contentSafety = [pscustomobject]@{
            sanitized = $Sanitized
            containsRawPrivateContent = $ContainsRawPrivateContent
        }
        summaryOrigin = $SummaryOrigin
        needsHumanReview = $NeedsHumanReview
    }
}

$repositoryRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$evaluationPath = Join-Path $repositoryRoot "scripts\InternDailyDraft\Evaluation.ps1"
$policySchemaPath = Join-Path $repositoryRoot "references\evaluation-policy.schema.json"

. $evaluationPath

$filters = [pscustomobject]@{
    includeKeywords = @("INCLUDE")
    excludeKeywords = @("EXCLUDE")
}

Invoke-Case "completed positive requires a linked verified test result" {
    $reference = New-TestEvidenceReference "test-pass" "test_result"
    $event = New-TestEvaluationEvent "completed-positive" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "test_result" "passed" "verified" "git" "test-pass"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "completed" $result.claimKind "Verified test result did not prove completion."
    Assert-Equal "verified_completion_evidence" $result.claimReasonCode "Completion basis changed."
    Assert-True $result.includeInDraft "Verified completion was withheld from the draft."
}

Invoke-Case "completed negative rejects an unlinked asserted result" {
    $event = New-TestEvaluationEvent "completed-negative"
    $fact = New-TestEvidenceFact "test_result" "passed" "asserted" "agent" ""
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Agent assertion proved completion."
    Assert-Contains $result.reviewReasonCodes "agent_test_pass_claim_unverified" "Agent assertion skipped review."
    Assert-False $result.includeInDraft "Unverified completion entered the draft."
}

Invoke-Case "completed boundary allows progress evidence alongside verified completion" {
    $testReference = New-TestEvidenceReference "acceptance-pass" "source_record"
    $commitReference = New-TestEvidenceReference "commit-progress" "commit"
    $event = New-TestEvaluationEvent "completed-boundary" -EvidenceRefs @($testReference, $commitReference)
    $fact = New-TestEvidenceFact "acceptance_result" "accepted" "verified" "source" "acceptance-pass"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "completed" $result.claimKind "Subordinate progress displaced verified completion."
}

Invoke-Case "progress positive treats a Git commit as progress only" {
    $reference = New-TestEvidenceReference "commit-only" "commit"
    $event = New-TestEvaluationEvent "progress-positive" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "commit" "recorded" "verified" "git" "commit-only"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "progress" $result.claimKind "Commit-only evidence was not progress."
    Assert-False ($result.claimKind -eq "completed") "Commit-only evidence proved completion."
}

Invoke-Case "progress negative keeps context-only evidence as evidence_only" {
    $reference = New-TestEvidenceReference "context-record" "source_record"
    $event = New-TestEvaluationEvent "progress-negative" -EvidenceRefs @($reference)
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "evidence_only" $result.claimKind "Context-only evidence became progress."
}

Invoke-Case "workspace snapshot remains evidence_only and reviews an unsupported completion claim" {
    $reference = New-TestEvidenceReference "workspace-change" "workspace_change"
    $event = New-TestEvaluationEvent "progress-boundary" -Title "INCLUDE task completed" -EvidenceRefs @($reference)
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "evidence_only" $result.claimKind "Workspace snapshot was promoted to progress."
    Assert-Equal "workspace_snapshot_unverified" $result.claimReasonCode "Workspace snapshot reason was not explicit."
    Assert-True $result.needsHumanReview "Unsupported completion claim skipped review."
    Assert-False $result.includeInDraft "Unsupported completion claim entered the draft."
}

Invoke-Case "problem_discovered positive requires linked verified problem evidence" {
    $reference = New-TestEvidenceReference "problem-observed" "source_record"
    $event = New-TestEvaluationEvent "problem-positive" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "problem" "observed" "verified" "source" "problem-observed"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "problem_discovered" $result.claimKind "Verified problem was not classified."
}

Invoke-Case "problem_discovered negative rejects an asserted observation" {
    $event = New-TestEvaluationEvent "problem-negative"
    $fact = New-TestEvidenceFact "problem" "observed" "asserted" "agent" ""
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Unverified problem assertion was promoted."
}

Invoke-Case "problem_discovered boundary maps a verified failing test to a discovered problem" {
    $reference = New-TestEvidenceReference "test-failed" "test_result"
    $event = New-TestEvaluationEvent "problem-boundary" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "test_result" "failed" "verified" "git" "test-failed"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "problem_discovered" $result.claimKind "Verified failing test was not a problem."
}

Invoke-Case "blocked positive requires a linked active blocker" {
    $reference = New-TestEvidenceReference "blocker-active" "source_record"
    $event = New-TestEvaluationEvent "blocked-positive" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "blocker" "active" "verified" "source" "blocker-active"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "blocked" $result.claimKind "Active blocker was not classified."
}

Invoke-Case "blocked negative rejects an inactive blocker" {
    $reference = New-TestEvidenceReference "blocker-inactive" "source_record"
    $event = New-TestEvaluationEvent "blocked-negative" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "blocker" "inactive" "verified" "source" "blocker-inactive"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Inactive blocker became blocked."
}

Invoke-Case "blocked boundary keeps an active blocker ahead of subordinate progress" {
    $blockerReference = New-TestEvidenceReference "blocker-still-active" "source_record"
    $commitReference = New-TestEvidenceReference "commit-before-blocker" "commit"
    $event = New-TestEvaluationEvent "blocked-boundary" -EvidenceRefs @($blockerReference, $commitReference)
    $fact = New-TestEvidenceFact "blocker" "active" "verified" "source" "blocker-still-active"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "blocked" $result.claimKind "Progress displaced an active blocker."
}

Invoke-Case "evidence_only positive retains safe context without inventing a claim" {
    $event = New-TestEvaluationEvent "evidence-positive"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "evidence_only" $result.claimKind "Context-only event gained a stronger claim."
}

Invoke-Case "evidence_only negative yields to verified task completion evidence" {
    $reference = New-TestEvidenceReference "task-result" "source_record"
    $event = New-TestEvaluationEvent "evidence-negative" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "task_result" "succeeded" "verified" "source" "task-result"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "completed" $result.claimKind "Verified task result remained evidence_only."
}

Invoke-Case "evidence_only boundary caps model candidates even with linked verification" {
    $reference = New-TestEvidenceReference "model-linked-test" "test_result"
    $event = New-TestEvaluationEvent "evidence-boundary" -SummaryOrigin "model" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "test_result" "passed" "verified" "model" "model-linked-test"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Model candidate proved completion."
    Assert-Equal "low" $result.confidence "Model candidate confidence was not capped."
    Assert-Contains $result.reviewReasonCodes "model_candidate" "Model candidate skipped review."
}

Invoke-Case "Codex task_complete without external result is evidence_only and reviewable" {
    $event = New-TestEvaluationEvent `
        "codex-task-complete" `
        -SourceType "codex" `
        -Category "task_complete" `
        -ArtifactType "session"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "evidence_only" $result.claimKind "Codex task_complete proved completion."
    Assert-Contains $result.reviewReasonCodes "codex_task_complete_unverified" "Codex task_complete skipped review."
}

Invoke-Case "verified Git test result can prove completion" {
    $reference = New-TestEvidenceReference "git-test-result" "test_result"
    $event = New-TestEvaluationEvent "git-test-completed" -SourceType "git" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "test_result" "passed" "verified" "git" "git-test-result"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "completed" $result.claimKind "Linked Git test result did not pass the completion gate."
}

Invoke-Case "completion fact cannot link to an incompatible evidence kind" {
    $reference = New-TestEvidenceReference "commit-mismatch" "commit"
    $event = New-TestEvaluationEvent "mismatched-completion-link" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "test_result" "passed" "verified" "git" "commit-mismatch"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Test result incorrectly used a commit as its verification record."
    Assert-Contains $result.reviewReasonCodes "evidence_fact_unlinked" "Incompatible evidence link skipped review."
    Assert-False $result.includeInDraft "Mismatched completion evidence entered the draft."
}

Invoke-Case "Feishu outcome confirmed remains a communication conclusion" {
    $reference = New-TestEvidenceReference "communication-outcome" "message_candidate"
    $event = New-TestEvaluationEvent `
        "feishu-confirmed" `
        -SourceType "feishu_communication" `
        -ArtifactType "communication" `
        -ReportDisposition "communication" `
        -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "communication_outcome" "confirmed" "verified" "feishu" "communication-outcome"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Feishu confirmation proved task completion."
    Assert-Equal "eligible" $result.visibility "Communication contract was not preserved."
}

Invoke-Case "model completion claim is capped and routed to review" {
    $reference = New-TestEvidenceReference "model-candidate" "message_candidate"
    $event = New-TestEvaluationEvent "model-completion" -SummaryOrigin "model" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "completion_claim" "asserted" "asserted" "model" "model-candidate"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Model completion claim was promoted."
    Assert-Contains $result.reviewReasonCodes "model_completion_claim" "Model completion assertion skipped review."
    Assert-False $result.includeInDraft "Model completion assertion entered the draft."
}

Invoke-Case "agent test-pass claim without linked result is not completion" {
    $event = New-TestEvaluationEvent `
        "agent-test-claim" `
        -Actor "agent" `
        -Category "agent_test_pass_claim" `
        -ArtifactType "test_claim"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "evidence_only" $result.claimKind "Agent test claim proved completion."
    Assert-Contains $result.reviewReasonCodes "agent_test_pass_claim_unverified" "Agent test claim skipped review."
}

Invoke-Case "include and exclude match resolves to excluded" {
    $event = New-TestEvaluationEvent "include-exclude" -Title "INCLUDE EXCLUDE synthetic event"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "excluded" $result.visibility "Include displaced exclude."
    Assert-Equal "exclude_keyword" $result.visibilityReasonCode "Exclude reason changed."
}

Invoke-Case "high relevance and exclude match resolves to excluded" {
    $event = New-TestEvaluationEvent "high-exclude" -Title "EXCLUDE synthetic event" -Relevance "high"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "excluded" $result.visibility "High relevance displaced exclude."
}

Invoke-Case "low relevance is review_only and not excluded" {
    $event = New-TestEvaluationEvent "low-relevance" -Title "ordinary synthetic event" -Relevance "low"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "review_only" $result.visibility "Low relevance was not review_only."
    Assert-True $result.needsHumanReview "Low relevance skipped review."
    Assert-True $result.includeInAudit "Low relevance disappeared from audit."
}

Invoke-Case "communication source contract precedes exclude" {
    $event = New-TestEvaluationEvent `
        "communication-exclude" `
        -Title "EXCLUDE synthetic communication" `
        -ArtifactType "communication" `
        -ReportDisposition "communication"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "eligible" $result.visibility "Exclude displaced communication contract."
    Assert-Equal "report_disposition_communication" $result.visibilityReasonCode "Communication reason changed."
}

Invoke-Case "review_only source contract precedes exclude" {
    $event = New-TestEvaluationEvent `
        "review-exclude" `
        -Title "EXCLUDE synthetic review candidate" `
        -ReportDisposition "review_only"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "review_only" $result.visibility "Exclude displaced review_only contract."
    Assert-True $result.includeInReviewQueue "Review-only contract skipped review."
}

Invoke-Case "excluded event skips review but remains in audit" {
    $event = New-TestEvaluationEvent `
        "excluded-audit" `
        -Title "INCLUDE EXCLUDE task completed" `
        -SummaryOrigin "model"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "excluded" $result.visibility "Event was not excluded."
    Assert-False $result.needsHumanReview "Excluded event entered human review."
    Assert-False $result.includeInReviewQueue "Excluded event entered review queue."
    Assert-True $result.includeInAudit "Excluded event was deleted from audit."
}

Invoke-Case "safety and lifecycle invalidity precede source and exclude rules" {
    $unsafe = New-TestEvaluationEvent `
        "unsafe-priority" `
        -Title "INCLUDE EXCLUDE unsafe communication" `
        -ReportDisposition "communication" `
        -Sanitized $false
    $unsafeResult = Resolve-InternEventEvaluation $unsafe @() $filters
    Assert-Equal "unsafe_event" $unsafeResult.visibilityReasonCode "Source contract displaced safety."

    $withdrawn = New-TestEvaluationEvent `
        "lifecycle-priority" `
        -Title "INCLUDE EXCLUDE withdrawn communication" `
        -ReportDisposition "communication" `
        -ValidityState "withdrawn"
    $withdrawnResult = Resolve-InternEventEvaluation $withdrawn @() $filters
    Assert-Equal "lifecycle_not_current" $withdrawnResult.visibilityReasonCode "Source contract displaced lifecycle."
}

Invoke-Case "confidence relevance visibility and claim remain independent" {
    $reference = New-TestEvidenceReference "low-relevance-commit" "commit"
    $event = New-TestEvaluationEvent `
        "independent-dimensions" `
        -Title "ordinary synthetic event" `
        -Confidence "high" `
        -Relevance "low" `
        -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "commit" "recorded" "verified" "git" "low-relevance-commit"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "progress" $result.claimKind "Low relevance changed the claim."
    Assert-Equal "high" $result.confidence "Relevance changed confidence."
    Assert-Equal "low" $result.relevance "Confidence changed relevance."
    Assert-Equal "review_only" $result.visibility "Low relevance did not affect visibility independently."
}

Invoke-Case "same input produces byte-identical JSON repeatedly" {
    $reference = New-TestEvidenceReference "deterministic-test" "test_result"
    $event = New-TestEvaluationEvent "deterministic-repeat" -EvidenceRefs @($reference)
    $fact = New-TestEvidenceFact "test_result" "passed" "verified" "git" "deterministic-test"
    $first = Resolve-InternEventEvaluation $event @($fact) $filters
    $second = Resolve-InternEventEvaluation $event @($fact) $filters
    $firstJson = $first | ConvertTo-Json -Depth 20 -Compress
    $secondJson = $second | ConvertTo-Json -Depth 20 -Compress
    Assert-Equal $firstJson $secondJson "Repeated evaluation changed."
}

Invoke-Case "input order does not change batch evaluation" {
    $first = New-TestEvaluationEvent "order-a"
    $secondReference = New-TestEvidenceReference "order-commit" "commit"
    $second = New-TestEvaluationEvent "order-b" -EvidenceRefs @($secondReference)
    $forward = @(Resolve-InternEventEvaluations @($first, $second) $null $filters)
    $reverse = @(Resolve-InternEventEvaluations @($second, $first) $null $filters)
    $forwardJson = $forward | ConvertTo-Json -Depth 20 -Compress
    $reverseJson = $reverse | ConvertTo-Json -Depth 20 -Compress
    Assert-Equal $forwardJson $reverseJson "Batch result depended on input enumeration order."
    Assert-Equal @("order-a", "order-b") @($forward.eventId) "Batch order is not ordinal by eventId."
}

Invoke-Case "deterministic summary copies only the gated safe title" {
    $title = "INCLUDE synthetic safe title"
    $event = New-TestEvaluationEvent "summary-title" -Title $title
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal $title $result.summaryTitle "Summary did not reuse the exact safe title."
    $json = $result | ConvertTo-Json -Depth 20 -Compress
    Assert-NotContains $json "new inferred fact" "Summary generated a fact absent from input."
}

Invoke-Case "invalid policy cannot weaken the completion gate" {
    $policy = Get-InternEvaluationDefaultPolicy
    $policy.completionEvidenceKinds = @($policy.completionEvidenceKinds + "commit")
    Assert-False (Test-InternEvaluationPolicy $policy) "Policy accepted commit as completion evidence."
    $event = New-TestEvaluationEvent "invalid-policy"
    $threw = $false
    try {
        [void](Resolve-InternEventEvaluation $event @() $filters $policy)
    } catch {
        $threw = $true
    }
    Assert-True $threw "Evaluation accepted a weakened policy."
}

Invoke-Case "policy and content-safety booleans require actual JSON booleans" {
    $policy = Get-InternEvaluationDefaultPolicy
    $policy.requiresLinkedEvidenceForCompleted = "true"
    Assert-False (Test-InternEvaluationPolicy $policy) "String policy boolean passed validation."

    $event = New-TestEvaluationEvent "string-content-safety"
    $event.contentSafety.sanitized = "true"
    $event.contentSafety.containsRawPrivateContent = "false"
    $result = Resolve-InternEventEvaluation $event @() $filters
    Assert-Equal "excluded" $result.visibility "String content-safety booleans passed the safety gate."
    Assert-Equal "unsafe_event" $result.visibilityReasonCode "Unsafe event reason changed."
}

Invoke-Case "ledger evidenceOrigin model enforces the model ceiling" {
    $reference = New-TestEvidenceReference "model-ledger-result" "test_result"
    $event = New-TestEvaluationEvent "model-ledger-origin" -EvidenceRefs @($reference)
    [void]$event.PSObject.Properties.Remove("summaryOrigin")
    $event | Add-Member -NotePropertyName evidenceOrigin -NotePropertyValue "model"
    $fact = New-TestEvidenceFact "test_result" "passed" "verified" "source" "model-ledger-result"
    $result = Resolve-InternEventEvaluation $event @($fact) $filters
    Assert-Equal "evidence_only" $result.claimKind "Ledger model origin bypassed the model ceiling."
    Assert-Contains $result.reviewReasonCodes "model_candidate" "Ledger model origin skipped review."
    Assert-False $result.includeInDraft "Ledger model origin entered the automatic draft."
}

Invoke-Case "policy schema freezes deterministic evaluation contracts" {
    $strictUtf8 = New-Object Text.UTF8Encoding($false, $true)
    $schemaText = [IO.File]::ReadAllText($policySchemaPath, $strictUtf8)
    $schema = $schemaText | ConvertFrom-Json
    Assert-Equal "https://json-schema.org/draft/2020-12/schema" $schema.'$schema' "Schema draft changed."
    Assert-False ([bool]$schema.additionalProperties) "Policy schema is not strict."
    foreach ($requiredName in @(
        "evaluationPrecedence",
        "completionEvidenceKinds",
        "insufficientCompletionSignals",
        "requiresLinkedEvidenceForCompleted",
        "preserveAuditEvents",
        "excludedEntersHumanReview"
    )) {
        Assert-Contains $schema.required $requiredName "Schema omitted required policy field: $requiredName"
    }
    Assert-Equal 6 @($schema.properties.evaluationPrecedence.prefixItems).Count "Evaluation precedence length changed."
    Assert-Equal "safety_or_lifecycle_invalid" $schema.properties.evaluationPrecedence.prefixItems[0].const "Safety priority changed."
    Assert-Equal "review_decision" $schema.properties.evaluationPrecedence.prefixItems[5].const "Review priority changed."
    Assert-True (Test-InternEvaluationPolicy (Get-InternEvaluationDefaultPolicy)) "Default policy violates the fixed contract."
}

Invoke-Case "evaluation result contains no Workstream SourceStatus section or time decisions" {
    $event = New-TestEvaluationEvent "scope-boundary"
    $result = Resolve-InternEventEvaluation $event @() $filters
    foreach ($forbidden in @(
        "workstreamId",
        "workstream",
        "primarySection",
        "sourceStatus",
        "attributedAt",
        "evaluatedAt"
    )) {
        Assert-False ($result.PSObject.Properties.Name -contains $forbidden) "Evaluation crossed ownership boundary: $forbidden"
    }
}

Write-Host ""
Write-Host "Passed: $script:Passed"
Write-Host "Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
Write-Host "All v0.12 Evaluation tests passed."
