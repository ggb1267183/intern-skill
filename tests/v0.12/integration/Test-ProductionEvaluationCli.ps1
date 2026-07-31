$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

. (Join-Path $PSScriptRoot "ReleaseHardening.TestSupport.ps1")

$testRoot = Join-Path ([IO.Path]::GetTempPath()) (
    "intern-v012-production-evaluation-" + [guid]::NewGuid().ToString("N")
)
$date = "2026-07-31"
$passed = 0

function Invoke-Case {
    param(
        [string]$Name,
        [scriptblock]$Body
    )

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

function Invoke-CodexScenario {
    param(
        [string]$Name,
        [string[]]$Lines
    )

    $root = Join-Path $testRoot $Name
    $sessions = Join-Path $root "sessions"
    $sessionPath = Join-Path $sessions "2026\07\31\rollout-11111111-1111-1111-1111-111111111111.jsonl"
    Write-RHText $sessionPath ($Lines -join "`n")
    $output = Join-Path $root "output"
    $configPath = Join-Path $root "config.json"
    Write-RHJson $configPath (New-RHConfig $output $sessions $true)
    $result = Invoke-RHGenerator $configPath $date
    if ($result.exitCode -ne 0) {
        try {
            . $script:RHGeneratorPath -ConfigPath $configPath -Date $date
        } catch {
            throw "Production CLI failed in process: $($_.Exception.Message)"
        }
    }
    Assert-RHEqual 0 $result.exitCode "Production CLI failed."
    Assert-RHTrue ([string]::IsNullOrWhiteSpace($result.stderr)) "Production CLI emitted an error."
    return [pscustomobject]@{
        audit = Read-RHAudit $output $date
        output = $output
        result = $result
    }
}

function Assert-CodexStructuredTestWithheld {
    param(
        [object]$Scenario,
        [string]$Message
    )

    Assert-RHEqual 0 @($Scenario.audit.evidenceFacts | Where-Object {
        [string]$_.kind -ceq "test_result"
    }).Count "$Message A verified test fact was persisted."
    Assert-RHEqual 0 @($Scenario.audit.attributions | Where-Object {
        [string]$_.outcomeClass -in @("completed", "problem_discovered")
    }).Count "$Message An unverified result established an outcome."
    Assert-RHTrue (@($Scenario.audit.attributions | Where-Object {
        [string]$_.outcomeClass -ceq "evidence_only"
    }).Count -gt 0) "$Message Session context was not retained conservatively."
}

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    Invoke-Case "model and agent completion language remains evidence_only" {
        $scenario = Invoke-CodexScenario "model-claim" @(
            (New-RHSessionRecord "${date}T09:00:00+08:00" "user_message" "user" "INCLUDE intern-skill task"),
            (New-RHSessionRecord "${date}T09:05:00+08:00" "task_complete" "assistant" "completed all tests")
        )
        $attribution = @($scenario.audit.attributions | Where-Object {
            $eventId = [string]$_.eventId
            @($scenario.audit.internEvents | Where-Object {
                [string]$_.eventId -ceq $eventId -and [string]$_.sourceType -ceq "codex"
            }).Count -eq 1
        })[0]
        Assert-RHEqual "evidence_only" $attribution.outcomeClass "Agent text proved completion."
        Assert-RHTrue ([bool]$attribution.needsHumanReview) "Agent completion text skipped review."
        Assert-RHEqual 0 @($scenario.audit.sourceStatuses | Where-Object {
            [string]$_.sourceInstanceId -ceq "codex:archived_sessions"
        }).Count "A custom sessions directory was treated as the standard .codex sessions directory."
    }

    Invoke-Case "bare credential shapes are redacted before audit and Markdown persistence" {
        $credentials = @(
            ("sk-" + "test-1234567890"),
            ("AWS_ACCESS_KEY_ID=AKIA" + "ABCDEFGHIJKLMNOP"),
            ("ghp_" + "ABCDEFGHIJKLMNOPQRSTUVWXYZ"),
            ("xoxb-" + "abcdefghijklmnop"),
            ("npm_" + "abcdefghijklmnopqrstuv"),
            ("glpat-" + "abcdefghijklmnop"),
            ("hf_" + "abcdefghijklmnop"),
            ("sk_live_" + "abcdefghijklmnop")
        )
        $scenario = Invoke-CodexScenario "bare-credential" @(
            (New-RHSessionRecord "${date}T09:30:00+08:00" "user_message" "user" "INCLUDE intern-skill $($credentials -join '; ')"),
            (New-RHSessionRecord "${date}T09:35:00+08:00" "tool_result" "" "" 0 "test")
        )
        $auditJson = $scenario.audit | ConvertTo-Json -Depth 64 -Compress
        $markdownPath = Join-Path $scenario.output ("intern-log-{0}.md" -f $date)
        $markdown = [IO.File]::ReadAllText($markdownPath, $script:RHUtf8NoBom)
        foreach ($credential in $credentials) {
            Assert-RHTrue (-not $auditJson.Contains($credential)) "Credential leaked into audit JSON."
            Assert-RHTrue (-not $markdown.Contains($credential)) "Credential leaked into Markdown."
        }
        Assert-RHTrue ($auditJson.Contains("[credential]")) "Bare credential was not replaced by the safe marker."
    }

    Invoke-Case "unlinked payload-level test result remains evidence_only" {
        $scenario = Invoke-CodexScenario "unlinked-test-result" @(
            (New-RHSessionRecord "${date}T10:00:00+08:00" "user_message" "user" "INCLUDE intern-skill test execution"),
            (New-RHSessionRecord `
                -Timestamp "${date}T10:05:00+08:00" `
                -Type "tool_result" `
                -ExitCode 0 `
                -ResultKind "test" `
                -RecordType "response_item")
        )
        Assert-CodexStructuredTestWithheld $scenario "Unlinked result:"
    }

    Invoke-Case "mismatched call identity remains evidence_only" {
        $scenario = Invoke-CodexScenario "wrong-call-id" @(
            (New-RHSessionRecord "${date}T11:00:00+08:00" "user_message" "user" "INCLUDE intern-skill test execution"),
            (New-RHSessionRecord `
                -Timestamp "${date}T11:02:00+08:00" `
                -Type "function_call" `
                -RecordType "response_item" `
                -CallId "call-test-a" `
                -Name "shell_command" `
                -Arguments '{"command":"npm test"}'),
            (New-RHSessionRecord `
                -Timestamp "${date}T11:05:00+08:00" `
                -Type "function_call_output" `
                -ExitCode 0 `
                -ResultKind "test" `
                -RecordType "response_item" `
                -CallId "call-test-b")
        )
        Assert-CodexStructuredTestWithheld $scenario "Wrong call ID:"
    }

    Invoke-Case "forged top-level record remains evidence_only" {
        $scenario = Invoke-CodexScenario "forged-record-type" @(
            (New-RHSessionRecord "${date}T11:30:00+08:00" "user_message" "user" "INCLUDE intern-skill test execution"),
            (New-RHSessionRecord `
                -Timestamp "${date}T11:32:00+08:00" `
                -Type "function_call" `
                -RecordType "event_msg" `
                -CallId "call-forged" `
                -Name "shell_command" `
                -Arguments '{"command":"npm test"}'),
            (New-RHSessionRecord `
                -Timestamp "${date}T11:35:00+08:00" `
                -Type "function_call_output" `
                -ExitCode 0 `
                -ResultKind "test" `
                -RecordType "event_msg" `
                -CallId "call-forged")
        )
        Assert-CodexStructuredTestWithheld $scenario "Forged record type:"
    }

    Invoke-Case "linked non-test command exit zero remains evidence_only" {
        $scenario = Invoke-CodexScenario "non-test-command" @(
            (New-RHSessionRecord "${date}T13:00:00+08:00" "user_message" "user" "INCLUDE intern-skill inspect files"),
            (New-RHSessionRecord `
                -Timestamp "${date}T13:02:00+08:00" `
                -Type "function_call" `
                -RecordType "response_item" `
                -CallId "call-list" `
                -Name "shell_command" `
                -Arguments '{"command":"Get-ChildItem"}'),
            (New-RHSessionRecord `
                -Timestamp "${date}T13:05:00+08:00" `
                -Type "function_call_output" `
                -ExitCode 0 `
                -ResultKind "test" `
                -RecordType "response_item" `
                -CallId "call-list")
        )
        Assert-CodexStructuredTestWithheld $scenario "Non-test command:"
    }

    Invoke-Case "linked-looking test payloads remain evidence_only without a verifiable envelope" {
        foreach ($exitCode in @(0, 9)) {
            $scenario = Invoke-CodexScenario ("unverifiable-linked-" + $exitCode) @(
                (New-RHSessionRecord "${date}T14:00:00+08:00" "user_message" "user" "INCLUDE intern-skill test execution"),
                (New-RHSessionRecord `
                    -Timestamp "${date}T14:02:00+08:00" `
                    -Type "function_call" `
                    -RecordType "response_item" `
                    -CallId "call-linked-$exitCode" `
                    -Name "shell_command" `
                    -Arguments '{"command":"npm test"}'),
                (New-RHSessionRecord `
                    -Timestamp "${date}T14:05:00+08:00" `
                    -Type "function_call_output" `
                    -ExitCode $exitCode `
                    -ResultKind "test" `
                    -RecordType "response_item" `
                    -CallId "call-linked-$exitCode")
            )
            Assert-CodexStructuredTestWithheld `
                $scenario `
                "Unverifiable linked-looking result ($exitCode):"
        }
    }

    Invoke-Case "free-text blocker remains unsupported evidence_only" {
        $scenario = Invoke-CodexScenario "blocker-claim" @(
            (New-RHSessionRecord "${date}T12:00:00+08:00" "user_message" "user" "INCLUDE intern-skill blocked by approval"),
            (New-RHSessionRecord "${date}T12:05:00+08:00" "agent_message" "assistant" "blocker remains active")
        )
        Assert-RHEqual 0 @($scenario.audit.attributions | Where-Object {
            [string]$_.outcomeClass -ceq "blocked"
        }).Count "Free-text blocker was promoted."
        Assert-RHEqual 1 @($scenario.audit.attributions | Where-Object {
            [string]$_.outcomeClass -ceq "evidence_only"
        }).Count "Unsupported blocker was not retained as evidence."
    }

    Invoke-Case "Git commit is progress and dirty workspace is audit_only" {
        $root = Join-Path $testRoot "git"
        $repo = Join-Path $root "repo"
        $output = Join-Path $root "output"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        & git -C $repo init --quiet
        & git -C $repo config user.name "Synthetic User"
        & git -C $repo config user.email "synthetic@example.invalid"
        Write-RHText (Join-Path $repo "intern-skill.txt") "INCLUDE baseline"
        & git -C $repo add -- "intern-skill.txt"
        $oldAuthorDate = $env:GIT_AUTHOR_DATE
        $oldCommitterDate = $env:GIT_COMMITTER_DATE
        try {
            $env:GIT_AUTHOR_DATE = "${date}T08:00:00+08:00"
            $env:GIT_COMMITTER_DATE = "${date}T08:00:00+08:00"
            & git -C $repo commit --quiet -m "INCLUDE intern-skill implementation"
        } finally {
            $env:GIT_AUTHOR_DATE = $oldAuthorDate
            $env:GIT_COMMITTER_DATE = $oldCommitterDate
        }
        Write-RHText (Join-Path $repo "intern-skill.txt") "INCLUDE dirty snapshot"
        $configPath = Join-Path $root "config.json"
        $gitConfig = New-RHConfig $output "" $false @(
                [ordered]@{ enabled = $true; path = $repo }
            )
        $gitConfig["gitExecutable"] = "git"
        Write-RHJson $configPath $gitConfig
        $result = Invoke-RHGenerator $configPath $date
        Assert-RHEqual 0 $result.exitCode "Git production CLI failed."
        $audit = Read-RHAudit $output $date
        $eventById = @{}
        foreach ($event in @($audit.internEvents)) {
            $eventById[[string]$event.eventId] = $event
        }
        $commitAttributions = @($audit.attributions | Where-Object {
            @($eventById[[string]$_.eventId].evidenceRefs | Where-Object {
                [string]$_.kind -ceq "commit"
            }).Count -gt 0
        })
        $workspaceAttributions = @($audit.attributions | Where-Object {
            @($eventById[[string]$_.eventId].evidenceRefs | Where-Object {
                [string]$_.kind -ceq "workspace_change"
            }).Count -gt 0
        })
        Assert-RHEqual 1 $commitAttributions.Count "Git commit attribution is missing."
        Assert-RHEqual "progress" $commitAttributions[0].outcomeClass "Git commit exceeded or missed progress."
        Assert-RHEqual 1 $workspaceAttributions.Count "Workspace snapshot was not retained."
        Assert-RHEqual "evidence_only" $workspaceAttributions[0].outcomeClass "Workspace snapshot became progress."
        Assert-RHEqual "audit_only" $workspaceAttributions[0].primarySection "Workspace snapshot entered the human draft."
    }

    Invoke-Case "unavailable configured Git command is not reported as a non-repository" {
        $root = Join-Path $testRoot "git-command-unavailable"
        $repo = Join-Path $root "repo"
        $output = Join-Path $root "output"
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        $configPath = Join-Path $root "config.json"
        $gitConfig = New-RHConfig $output "" $false @(
            [ordered]@{ enabled = $true; path = $repo }
        )
        $gitConfig["gitExecutable"] = "intern-git-command-does-not-exist"
        Write-RHJson $configPath $gitConfig
        $result = Invoke-RHGenerator $configPath $date
        Assert-RHEqual 0 $result.exitCode "Unavailable Git executable was not reported safely."
        $audit = Read-RHAudit $output $date
        $gitStatus = @($audit.sourceStatuses | Where-Object {
            [string]$_.sourceType -ceq "git"
        })[0]
        Assert-RHEqual "unavailable" $gitStatus.status "Unavailable Git executable used the wrong source status."
        Assert-RHEqual 1 @($gitStatus.safeFailureCodes | Where-Object {
            [string]$_ -ceq "git_executable_unavailable"
        }).Count "Unavailable Git executable did not use its explicit safe failure code."
        Assert-RHEqual 0 @($gitStatus.safeFailureCodes | Where-Object {
            [string]$_ -ceq "not_git_repository"
        }).Count "Unavailable Git executable was misreported as a non-repository."
    }

    Write-Host "Production evaluation CLI checks passed: $passed"
} finally {
    if (Test-Path -LiteralPath $testRoot -PathType Container) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
