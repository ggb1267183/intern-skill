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

$testRoot = Join-Path ([IO.Path]::GetTempPath()) (
    "intern-v012-ledger-atomic-" + [guid]::NewGuid().ToString("N")
)
$date = "2026-07-31"
$start = [datetime]::ParseExact($date, "yyyy-MM-dd", $null)
$end = $start.AddDays(1)
$filters = [pscustomobject]@{
    includeKeywords = @("INCLUDE", "intern-skill", "test")
    projectKeywords = @("intern-skill")
    excludeKeywords = @("EXCLUDE")
}
$passed = 0

function Invoke-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:passed++
        Write-Host "[PASS] $Name"
    } catch {
        Write-Host "[FAIL] $Name"
        Write-Host $_.Exception.Message
        throw
    }
}

function Get-RHBytesHash {
    param([string]$Path)
    return Get-InternV012FileSha256 ([IO.File]::ReadAllBytes($Path))
}

function New-EmptyArtifacts {
    param(
        [string]$GenerationId,
        [object]$PriorAuditModel = $null
    )

    $status = New-SourceStatus
    Set-ReliabilityDateWindow $status $start $end
    return New-InternV012IntegratedArtifacts `
        -LegacyEvents @() `
        -Date $date `
        -Filters $filters `
        -SourceStatus $status `
        -PriorAuditModel $PriorAuditModel `
        -GenerationId $GenerationId `
        -SummaryEnabled $false
}

function New-LedgerOccurrence {
    param(
        [string]$Occurrence,
        [string]$EventKey,
        [string]$Title,
        [string]$ValidityState = "current"
    )

    return [pscustomobject][ordered]@{
        sourceType = "codex"
        sourceInstanceKey = "synthetic-session"
        sourceRecordKey = $EventKey
        occurrenceKey = $Occurrence
        contentSafetySanitized = $true
        title = $Title
        details = "safe synthetic detail"
        category = "test"
        artifactType = "test"
        actor = "agent"
        confidence = "medium"
        relevance = "high"
        reportDisposition = "standard"
        evidenceOrigin = "source"
        eventKey = $EventKey
        validityState = $ValidityState
        visibility = "eligible"
        reasonCodes = @("synthetic")
        evidenceRefs = @([pscustomobject]@{
            kind = "session"
            locatorIdentity = $Occurrence
        })
        inputVersion = "v0.12"
        manualWorkflow = "not_applicable"
    }
}

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    Invoke-Case "same-date rerun keeps events facts and generation history" {
        $root = Join-Path $testRoot "rerun"
        $sessions = Join-Path $root "sessions"
        $sessionOne = Join-Path $sessions "2026\07\31\rollout-21111111-1111-1111-1111-111111111111.jsonl"
        Write-RHText $sessionOne (@(
            (New-RHSessionRecord "${date}T08:00:00+08:00" "user_message" "user" "INCLUDE first test"),
            (New-RHSessionRecord "${date}T08:05:00+08:00" "tool_result" "" "" 0 "test")
        ) -join "`n")
        $output = Join-Path $root "output"
        $configPath = Join-Path $root "config.json"
        Write-RHJson $configPath (New-RHConfig $output $sessions $true)
        $firstResult = Invoke-RHGenerator $configPath $date
        Assert-RHEqual 0 $firstResult.exitCode "First generation failed."
        $first = Read-RHAudit $output $date
        $firstAuditPath = Join-Path $output ("intern-log-{0}.audit.json" -f $date)
        $firstAuditBytes = [IO.File]::ReadAllBytes($firstAuditPath)
        Assert-RHTrue (-not (
            $firstAuditBytes.Length -ge 3 -and
            $firstAuditBytes[0] -eq 0xEF -and
            $firstAuditBytes[1] -eq 0xBB -and
            $firstAuditBytes[2] -eq 0xBF
        )) "New audit JSON must be BOM-free for standard JSON consumers."
        $legacyBomAuditBytes = New-Object byte[] ($firstAuditBytes.Length + 3)
        $legacyBomAuditBytes[0] = 0xEF
        $legacyBomAuditBytes[1] = 0xBB
        $legacyBomAuditBytes[2] = 0xBF
        [Array]::Copy(
            $firstAuditBytes,
            0,
            $legacyBomAuditBytes,
            3,
            $firstAuditBytes.Length
        )
        [IO.File]::WriteAllBytes($firstAuditPath, $legacyBomAuditBytes)
        $firstEventIds = @($first.internEvents | ForEach-Object { [string]$_.eventId })

        $sessionTwo = Join-Path $sessions "2026\07\31\rollout-22222222-2222-2222-2222-222222222222.jsonl"
        Write-RHText $sessionTwo (@(
            (New-RHSessionRecord "${date}T09:00:00+08:00" "user_message" "user" "INCLUDE second test"),
            (New-RHSessionRecord "${date}T09:05:00+08:00" "tool_result" "" "" 7 "test")
        ) -join "`n")
        $secondResult = Invoke-RHGenerator $configPath $date
        if ($secondResult.exitCode -ne 0) {
            try {
                . $script:RHGeneratorPath -ConfigPath $configPath -Date $date
            } catch {
                throw "Second generation failed in process: $($_.Exception.Message)"
            }
        }
        Assert-RHEqual 0 $secondResult.exitCode "Second generation failed."
        $second = Read-RHAudit $output $date
        $secondAuditBytes = [IO.File]::ReadAllBytes($firstAuditPath)
        Assert-RHTrue (-not (
            $secondAuditBytes.Length -ge 3 -and
            $secondAuditBytes[0] -eq 0xEF -and
            $secondAuditBytes[1] -eq 0xBB -and
            $secondAuditBytes[2] -eq 0xBF
        )) "A compatible read of a legacy BOM audit did not normalize the new audit output."
        Assert-RHEqual $first.generationId $second.previousGenerationId "Generation chain broke."
        Assert-RHEqual 1 @($second.generationHistory).Count "Prior generation was not retained."
        foreach ($eventId in $firstEventIds) {
            Assert-RHEqual 1 @($second.internEvents | Where-Object {
                [string]$_.eventId -ceq $eventId
            }).Count "A prior event was erased."
        }
        Assert-RHTrue (
            @($second.internEvents).Count -gt @($first.internEvents).Count
        ) "The second session event was not added."
        Assert-RHEqual 0 @($first.evidenceFacts).Count "An unverified payload result created a fact."
        Assert-RHEqual 0 @($second.evidenceFacts).Count "An unverified payload result created a fact."

        Get-ChildItem -LiteralPath $sessions -Recurse -File -Filter "*.jsonl" |
            Remove-Item -Force
        $thirdResult = Invoke-RHGenerator $configPath $date
        Assert-RHEqual 0 $thirdResult.exitCode "Empty-current rerun failed."
        $third = Read-RHAudit $output $date
        Assert-RHEqual 2 @($third.generationHistory).Count "Status revisions were not retained."
        foreach ($eventId in @($second.internEvents | ForEach-Object { [string]$_.eventId })) {
            Assert-RHEqual 1 @($third.internEvents | Where-Object {
                [string]$_.eventId -ceq $eventId
            }).Count "Empty current input erased a prior event."
        }
        Assert-RHEqual @($third.internEvents).Count @($third.attributions | Where-Object {
            [string]$_.state -ceq "withheld" -and
            [string]$_.primarySection -ceq "audit_only"
        }).Count "Prior-only events re-entered the current human view."
        $thirdMarkdownPath = Join-Path $output ("intern-log-{0}.md" -f $date)
        $thirdMarkdown = [IO.File]::ReadAllText($thirdMarkdownPath, $script:RHUtf8NoBom)
        Assert-RHTrue (-not $thirdMarkdown.Contains("INCLUDE first test")) "The first stale event was replayed."
        Assert-RHTrue (-not $thirdMarkdown.Contains("INCLUDE second test")) "The second stale event was replayed."
        Assert-RHTrue $thirdMarkdown.Contains(
            "Event pipeline: 0 current-view events; audit ledger (current and historical): 2 total events"
        ) "The human-readable pipeline status did not distinguish the empty current view from retained audit history."
        Assert-RHTrue (@($third.generationHistory | ForEach-Object {
            @($_.sourceStatuses | Where-Object {
                [string]$_.status -in @("ok", "partial", "truncated")
            }).Count
        } | Where-Object { $_ -gt 0 }).Count -gt 0) "Prior source success or limitation disappeared."
    }

    Invoke-Case "ledger merge preserves duplicate collision and terminal states" {
        $duplicateOccurrences = @(
            (New-LedgerOccurrence "dup-1" "same-key" "INCLUDE same"),
            (New-LedgerOccurrence "dup-2" "same-key" "INCLUDE same")
        )
        $collisionOccurrences = @(
            (New-LedgerOccurrence "col-1" "collision-key" "INCLUDE alpha"),
            (New-LedgerOccurrence "col-2" "collision-key" "INCLUDE beta")
        )
        $terminalOccurrences = @(
            (New-LedgerOccurrence "terminal-1" "terminal-one" "INCLUDE withdrawn"),
            (New-LedgerOccurrence "terminal-2" "terminal-two" "INCLUDE replacement"),
            (New-LedgerOccurrence "terminal-3" "terminal-three" "INCLUDE excluded" "excluded")
        )
        $events = @(ConvertTo-InternEventLedger `
            -Occurrences @($duplicateOccurrences + $collisionOccurrences + $terminalOccurrences) `
            -Date $date)
        $terminalOne = @($events | Where-Object { [string]$_.eventKey -ceq "terminal-one" })[0]
        $terminalTwo = @($events | Where-Object { [string]$_.eventKey -ceq "terminal-two" })[0]
        $events = @(Set-InternEventSupersession `
            -Events $events `
            -SupersededEventId ([string]$terminalOne.eventId) `
            -ReplacementEventId ([string]$terminalTwo.eventId))
        $withdrawalOccurrence = New-LedgerOccurrence "withdrawal" "withdrawal-key" "INCLUDE withdrawal"
        $withdrawalEvent = @(ConvertTo-InternEventLedger @($withdrawalOccurrence) $date)[0]
        $events = @($events + $withdrawalEvent)
        $events = @(Set-InternEventWithdrawal `
            -Events $events `
            -WithdrawnEventId ([string]$terminalTwo.eventId) `
            -WithdrawalEventId ([string]$withdrawalEvent.eventId))
        $merged = @(Merge-InternV012LedgerEvents -CurrentEvents @() -PriorEvents $events)
        Assert-RHEqual @($events).Count @($merged).Count "Ledger merge erased events."
        Assert-RHEqual 1 @($merged | Where-Object { [string]$_.dedupState -ceq "duplicate" }).Count "Duplicate state was lost."
        Assert-RHEqual 2 @($merged | Where-Object { [string]$_.dedupState -ceq "collision" }).Count "Collision state was lost."
        Assert-RHTrue (@($merged | Where-Object {
            [string]$_.validityState -ceq "superseded"
        }).Count -gt 0) "Superseded state was lost."
        Assert-RHTrue (@($merged | Where-Object {
            [string]$_.validityState -ceq "withdrawn"
        }).Count -gt 0) "Withdrawn state was lost."
        Assert-RHTrue (@($merged | Where-Object {
            [string]$_.validityState -ceq "excluded"
        }).Count -gt 0) "Excluded state was lost."
    }

    Invoke-Case "three distinct cross-run revisions form one bidirectional leaf chain" {
        $filters = [pscustomobject]@{
            includeKeywords = @("INCLUDE")
            excludeKeywords = @()
            projectKeywords = @()
        }
        $firstLegacy = New-InternEvent `
            -Date $date -Source "feishu" -Category "communication" `
            -Actor "human" -Title "INCLUDE revision" -Details "first safe version" `
            -Confidence "low" -Relevance "medium" -ArtifactType "communication" `
            -EventKey "candidate-revision" -ReportDisposition "communication"
        $firstStatus = New-SourceStatus
        Set-ReliabilityDateWindow $firstStatus ([datetime]$date) ([datetime]$date).AddDays(1)
        $first = New-InternV012IntegratedArtifacts `
            -LegacyEvents @($firstLegacy) -Date $date -Filters $filters `
            -SourceStatus $firstStatus -GenerationId "gen:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

        $secondLegacy = New-InternEvent `
            -Date $date -Source "feishu" -Category "communication" `
            -Actor "human" -Title "INCLUDE revision" -Details "second safe version" `
            -Confidence "low" -Relevance "medium" -ArtifactType "communication" `
            -EventKey "candidate-revision" -ReportDisposition "review_only"
        $secondStatus = New-SourceStatus
        Set-ReliabilityDateWindow $secondStatus ([datetime]$date) ([datetime]$date).AddDays(1)
        $second = New-InternV012IntegratedArtifacts `
            -LegacyEvents @($secondLegacy) -Date $date -Filters $filters `
            -SourceStatus $secondStatus -PriorAuditModel $first.auditModel `
            -GenerationId "gen:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        Assert-RHEqual 2 @($second.auditModel.internEvents).Count "Revision overwrote the prior event."
        $superseded = @($second.auditModel.internEvents | Where-Object {
            [string]$_.validityState -ceq "superseded"
        })
        $current = @($second.auditModel.internEvents | Where-Object {
            [string]$_.validityState -ceq "current"
        })
        Assert-RHEqual 1 $superseded.Count "Prior revision was not superseded."
        Assert-RHEqual 1 $current.Count "Current revision is not unique."
        Assert-RHEqual ([string]$current[0].eventId) ([string]$superseded[0].lineage.supersededByEventId) "Forward revision lineage broke."
        Assert-RHEqual ([string]$superseded[0].eventId) ([string]$current[0].lineage.supersedesEventId) "Reverse revision lineage broke."

        $thirdLegacy = New-InternEvent `
            -Date $date -Source "feishu" -Category "communication" `
            -Actor "human" -Title "INCLUDE revision" -Details "third safe version" `
            -Confidence "low" -Relevance "medium" -ArtifactType "communication" `
            -EventKey "candidate-revision" -ReportDisposition "communication"
        $thirdStatus = New-SourceStatus
        Set-ReliabilityDateWindow $thirdStatus ([datetime]$date) ([datetime]$date).AddDays(1)
        $third = New-InternV012IntegratedArtifacts `
            -LegacyEvents @($thirdLegacy) -Date $date -Filters $filters `
            -SourceStatus $thirdStatus -PriorAuditModel $second.auditModel `
            -GenerationId "gen:cccccccccccccccccccccccccccccccc"
        Assert-RHEqual 3 @($third.auditModel.internEvents).Count "Third revision overwrote its history."
        $thirdCurrent = @($third.auditModel.internEvents | Where-Object {
            [string]$_.validityState -ceq "current"
        })
        Assert-RHEqual 1 $thirdCurrent.Count "Third revision did not leave exactly one current leaf."
        $firstRevision = @($third.auditModel.internEvents | Where-Object {
            [string]$_.details -ceq "first safe version"
        })[0]
        $secondRevision = @($third.auditModel.internEvents | Where-Object {
            [string]$_.details -ceq "second safe version"
        })[0]
        $thirdRevision = @($third.auditModel.internEvents | Where-Object {
            [string]$_.details -ceq "third safe version"
        })[0]
        Assert-RHEqual "superseded" $firstRevision.validityState "First revision became current again."
        Assert-RHEqual "superseded" $secondRevision.validityState "Second revision was not superseded."
        Assert-RHEqual "current" $thirdRevision.validityState "Third revision is not the current leaf."
        Assert-RHEqual $secondRevision.eventId $firstRevision.lineage.supersededByEventId "v1 -> v2 forward lineage broke."
        Assert-RHEqual $firstRevision.eventId $secondRevision.lineage.supersedesEventId "v2 -> v1 reverse lineage broke."
        Assert-RHEqual $thirdRevision.eventId $secondRevision.lineage.supersededByEventId "v2 -> v3 forward lineage broke."
        Assert-RHEqual $secondRevision.eventId $thirdRevision.lineage.supersedesEventId "v3 -> v2 reverse lineage broke."

        $fourthStatus = New-SourceStatus
        Set-ReliabilityDateWindow $fourthStatus ([datetime]$date) ([datetime]$date).AddDays(1)
        $fourth = New-InternV012IntegratedArtifacts `
            -LegacyEvents @($thirdLegacy) -Date $date -Filters $filters `
            -SourceStatus $fourthStatus -PriorAuditModel $third.auditModel `
            -GenerationId "gen:dddddddddddddddddddddddddddddddd"
        Assert-RHEqual 3 @($fourth.auditModel.internEvents).Count "Repeating v3 created a fourth revision."
        $fourthCurrent = @($fourth.auditModel.internEvents | Where-Object {
            [string]$_.validityState -ceq "current"
        })
        Assert-RHEqual 1 $fourthCurrent.Count "Repeating v3 did not preserve one current leaf."
        Assert-RHEqual $thirdRevision.eventId $fourthCurrent[0].eventId "Repeating v3 changed the leaf identity."
        $fourthSecond = @($fourth.auditModel.internEvents | Where-Object {
            [string]$_.eventId -ceq [string]$secondRevision.eventId
        })[0]
        Assert-RHEqual $fourthCurrent[0].eventId $fourthSecond.lineage.supersededByEventId "Repeated v3 lost the v2 -> v3 link."
        Assert-RHEqual $fourthSecond.eventId $fourthCurrent[0].lineage.supersedesEventId "Repeated v3 lost the v3 -> v2 link."

        $ambiguousPrior = (
            $third.auditModel |
                ConvertTo-Json -Depth 100 -Compress |
                ConvertFrom-Json -ErrorAction Stop
        )
        $ambiguousRoot = @($ambiguousPrior.internEvents | Where-Object {
            [string]$_.details -ceq "first safe version"
        })[0]
        $ambiguousRoot.validityState = "current"
        $failedClosed = $false
        try {
            [void](New-InternV012IntegratedArtifacts `
                -LegacyEvents @($thirdLegacy) -Date $date -Filters $filters `
                -SourceStatus $fourthStatus -PriorAuditModel $ambiguousPrior `
                -GenerationId "gen:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee")
        } catch {
            $failedClosed = $true
        }
        Assert-RHTrue $failedClosed "Multiple current revisions for one stable root did not fail closed."
    }

    Invoke-Case "human-modified Markdown fails closed without overwrite" {
        $root = Join-Path $testRoot "human-markdown"
        $output = Join-Path $root "output"
        $configPath = Join-Path $root "config.json"
        Write-RHJson $configPath (New-RHConfig $output "" $false)
        Assert-RHEqual 0 (Invoke-RHGenerator $configPath $date).exitCode "Initial generation failed."
        $markdownPath = Join-Path $output "intern-log-$date.md"
        $text = [IO.File]::ReadAllText($markdownPath)
        [IO.File]::WriteAllText($markdownPath, $text + "manual edit", $script:RHUtf8NoBom)
        $before = Get-RHBytesHash $markdownPath
        $result = Invoke-RHGenerator $configPath $date
        Assert-RHEqual 1 $result.exitCode "Human-modified Markdown was overwritten."
        Assert-RHEqual $before (Get-RHBytesHash $markdownPath) "Failed run changed human Markdown."
        Assert-RHEqual "Intern daily draft generation failed." $result.stderr.Trim() "Path-safe generic error changed."
    }

    Invoke-Case "corrupt audit fails closed without overwrite" {
        $root = Join-Path $testRoot "corrupt-audit"
        $output = Join-Path $root "output"
        $configPath = Join-Path $root "config.json"
        Write-RHJson $configPath (New-RHConfig $output "" $false)
        Assert-RHEqual 0 (Invoke-RHGenerator $configPath $date).exitCode "Initial generation failed."
        $auditPath = Join-Path $output "intern-log-$date.audit.json"
        Write-RHText $auditPath "{invalid"
        $before = Get-RHBytesHash $auditPath
        $result = Invoke-RHGenerator $configPath $date
        Assert-RHEqual 1 $result.exitCode "Corrupt audit was overwritten."
        Assert-RHEqual $before (Get-RHBytesHash $auditPath) "Failed run changed corrupt audit."
    }

    Invoke-Case "fault injection leaves no temps and exposes between-replace mismatch" {
        foreach ($stage in @(
            "audit_temp_write",
            "markdown_temp_write",
            "first_replace",
            "between_replaces"
        )) {
            $root = Join-Path $testRoot ("fault-" + $stage)
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            $auditPath = Join-Path $root "intern-log-$date.audit.json"
            $markdownPath = Join-Path $root "intern-log-$date.md"
            $baseline = New-EmptyArtifacts "gen:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
            Write-InternV012ArtifactPair `
                -AuditPath $auditPath `
                -MarkdownPath $markdownPath `
                -AuditJson $baseline.auditJson `
                -Markdown $baseline.markdown `
                -AuditModel $baseline.auditModel
            $next = New-EmptyArtifacts `
                "gen:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" `
                $baseline.auditModel
            $targetStage = $stage
            $injector = {
                param($currentStage)
                if ($currentStage -ceq $targetStage) {
                    throw "synthetic write fault"
                }
            }.GetNewClosure()
            $threw = $false
            try {
                Write-InternV012ArtifactPair `
                    -AuditPath $auditPath `
                    -MarkdownPath $markdownPath `
                    -AuditJson $next.auditJson `
                    -Markdown $next.markdown `
                    -AuditModel $next.auditModel `
                    -FaultInjector $injector
            } catch {
                $threw = $true
            }
            Assert-RHTrue $threw "Fault injection did not stop the pair write."
            Assert-RHEqual 0 @(
                Get-ChildItem -LiteralPath $root -File -Filter "*.tmp"
            ).Count "Fault injection left a temp file."
            if ($stage -ceq "between_replaces") {
                $pairRejected = $false
                try {
                    [void](Read-InternV012PriorAuditPair $auditPath $markdownPath $date)
                } catch {
                    $pairRejected = $true
                }
                Assert-RHTrue $pairRejected "Mismatched pair was accepted."
            } else {
                $pair = Read-InternV012PriorAuditPair $auditPath $markdownPath $date
                Assert-RHEqual $baseline.auditModel.generationId $pair.generationId "Pre-replace failure changed the baseline."
            }
        }
    }

    Invoke-Case "concurrent CLI runs serialize into a valid generation chain" {
        $root = Join-Path $testRoot "concurrent"
        $output = Join-Path $root "output"
        $configPath = Join-Path $root "config.json"
        Write-RHJson $configPath (New-RHConfig $output "" $false)
        $firstProcess = Start-RHGeneratorProcess $configPath $date
        $secondProcess = Start-RHGeneratorProcess $configPath $date
        $firstResult = Complete-RHGeneratorProcess $firstProcess
        $secondResult = Complete-RHGeneratorProcess $secondProcess
        Assert-RHEqual 0 $firstResult.exitCode "First concurrent process failed."
        Assert-RHEqual 0 $secondResult.exitCode "Second concurrent process failed."
        $audit = Read-RHAudit $output $date
        Assert-RHEqual 1 @($audit.generationHistory).Count "Concurrent runs did not serialize as two generations."
        $markdownPath = Join-Path $output "intern-log-$date.md"
        $pair = Read-InternV012PriorAuditPair `
            (Join-Path $output "intern-log-$date.audit.json") `
            $markdownPath `
            $date
        Assert-RHEqual $audit.generationId $pair.generationId "Concurrent result is not a valid pair."
        Assert-RHEqual 0 @(
            Get-ChildItem -LiteralPath $output -File -Filter "*.tmp"
        ).Count "Concurrent runs left temp files."
    }

    Write-Host "Ledger and atomic pair checks passed: $passed"
} finally {
    if (Test-Path -LiteralPath $testRoot -PathType Container) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
