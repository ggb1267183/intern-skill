$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

$integrationRoot = Join-Path (Split-Path -Parent $PSScriptRoot) "integration"
. (Join-Path $integrationRoot "ReleaseHardening.TestSupport.ps1")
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
    "intern-v012-tail-recent-" + [guid]::NewGuid().ToString("N")
)
$date = "2026-07-31"
$start = [datetime]::ParseExact($date, "yyyy-MM-dd", $null)
$end = $start.AddDays(1)
$filters = [pscustomobject]@{
    includeKeywords = @("INCLUDE", "intern-skill", "test")
    projectKeywords = @("intern-skill")
    excludeKeywords = @("EXCLUDE")
}
$script:InternIncludeKeywords = @($filters.includeKeywords)
$script:InternProjectKeywords = @($filters.projectKeywords)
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

function New-CodexConfig {
    param(
        [string]$Sessions,
        [int]$MaxLines,
        [int]$RecentDays
    )

    return [pscustomobject]@{
        enabled = $true
        sessionsDirectory = $Sessions
        includeRecentDays = $RecentDays
        parseSessionContent = $true
        maxSessions = 0
        maxSessionLines = $MaxLines
        maxTitleChars = 80
        maxDetailsChars = 300
    }
}

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    Invoke-Case "rolling tail finds target evidence after line 1200" {
        $root = Join-Path $testRoot "tail"
        $sessions = Join-Path $root "sessions"
        $path = Join-Path $sessions "2026\07\31\rollout-31111111-1111-1111-1111-111111111111.jsonl"
        $lines = New-Object System.Collections.Generic.List[string]
        for ($index = 0; $index -lt 1300; $index++) {
            [void]$lines.Add((New-RHSessionRecord `
                "${date}T07:00:00+08:00" `
                "message" `
                "system" `
                "bounded prefix"))
        }
        [void]$lines.Add((New-RHSessionRecord `
            "${date}T13:00:00+08:00" `
            "user_message" `
            "user" `
            "INCLUDE intern-skill tail task"))
        [void]$lines.Add((New-RHSessionRecord `
            "${date}T13:05:00+08:00" `
            "tool_result" `
            "" `
            "" `
            0 `
            "test"))
        Write-RHText $path ($lines.ToArray() -join "`n")
        $status = New-SourceStatus
        $events = @(Get-CodexSessionEvents `
            (New-CodexConfig $sessions 100 1) `
            $start `
            $end `
            $date `
            $filters `
            $status)
        Assert-RHTrue ($events.Count -gt 0) "Tail evidence was missed."
        Assert-RHEqual 0 @($events | Where-Object {
            $_.PSObject.Properties.Name -contains "structuredEvidenceFacts"
        }).Count "An unverified payload-level test result became a fact."
        $source = @(Get-SourceStatusRecords $status | Where-Object {
            [string]$_.sourceType -ceq "codex" -and
            [string]$_.sourceInstanceId -ceq "codex:sessions"
        })[0]
        Assert-RHEqual 0 @(Get-SourceStatusRecords $status | Where-Object {
            [string]$_.sourceInstanceId -ceq "codex:archived_sessions"
        }).Count "A non-standard sessions directory triggered .codex archived-session discovery."
        $cutoff = @(Get-CutoffMetadataRecords $status | Where-Object {
            [string]$_.sourceStatusId -ceq [string]$source.sourceStatusId
        })[0]
        Assert-RHEqual "truncated" $source.status "Tail overflow was not explicit."
        Assert-RHEqual "line_limit" $cutoff.cutoffKind "Tail overflow cutoff is wrong."
        Assert-RHTrue ([bool]$cutoff.wasTruncated) "Tail overflow lost wasTruncated."
    }

    Invoke-Case "includeRecentDays expands files but final events stay on target date" {
        $root = Join-Path $testRoot "recent"
        $sessions = Join-Path $root "sessions"
        $path = Join-Path $sessions "2026\07\30\rollout-32222222-2222-2222-2222-222222222222.jsonl"
        Write-RHText $path (@(
            (New-RHSessionRecord "${date}T14:00:00+08:00" "user_message" "user" "INCLUDE target record in prior-day file"),
            (New-RHSessionRecord "2026-07-30T14:00:00+08:00" "user_message" "user" "INCLUDE prior-day record")
        ) -join "`n")
        [IO.File]::SetLastWriteTime($path, $start.AddDays(-1).AddHours(14))

        $narrowStatus = New-SourceStatus
        $narrowEvents = @(Get-CodexSessionEvents `
            (New-CodexConfig $sessions 1200 1) `
            $start `
            $end `
            $date `
            $filters `
            $narrowStatus)
        Assert-RHEqual 0 $narrowEvents.Count "One-day enumeration included a prior-day file."

        $wideStatus = New-SourceStatus
        $wideEvents = @(Get-CodexSessionEvents `
            (New-CodexConfig $sessions 1200 2) `
            $start `
            $end `
            $date `
            $filters `
            $wideStatus)
        Assert-RHTrue ($wideEvents.Count -gt 0) "Two-day enumeration missed the prior-day file."
        Assert-RHEqual 0 @($wideEvents | Where-Object {
            [string]$_.date -cne $date
        }).Count "Recent-day enumeration leaked a non-target event."
    }

    Invoke-Case "identical workspace snapshots never become progress" {
        foreach ($snapshotDate in @("2026-07-29", "2026-07-30", "2026-07-31")) {
            $legacyEvent = New-InternEvent `
                -Date $snapshotDate `
                -Source "git" `
                -Category "code" `
                -Actor "human" `
                -Title "INCLUDE unchanged workspace snapshot" `
                -Details "safe snapshot state" `
                -Evidence "structured workspace snapshot" `
                -Confidence "high" `
                -Include $true `
                -NeedsHumanReview $false `
                -Relevance "high" `
                -ArtifactType "code" `
                -EventKey "git|workspace|same-snapshot"
            $status = New-SourceStatus
            $snapshotStart = [datetime]::ParseExact($snapshotDate, "yyyy-MM-dd", $null)
            Set-ReliabilityDateWindow $status $snapshotStart $snapshotStart.AddDays(1)
            $artifacts = New-InternV012IntegratedArtifacts `
                -LegacyEvents @($legacyEvent) `
                -Date $snapshotDate `
                -Filters $filters `
                -SourceStatus $status `
                -GenerationId ("gen:" + ($snapshotDate.Replace("-", "")).PadRight(32, "0")) `
                -SummaryEnabled $false
            Assert-RHEqual 1 @($artifacts.auditModel.internEvents).Count "Workspace snapshot left the audit."
            Assert-RHEqual 1 @($artifacts.auditModel.attributions).Count "Workspace attribution is missing."
            Assert-RHEqual "evidence_only" $artifacts.auditModel.attributions[0].outcomeClass "Workspace snapshot became progress."
            Assert-RHEqual "audit_only" $artifacts.auditModel.attributions[0].primarySection "Workspace snapshot entered the human draft."
            Assert-RHTrue (-not $artifacts.markdown.Contains("unchanged workspace snapshot")) "Workspace snapshot rendered in the human draft."
        }
    }

    Write-Host "Tail, recent-days, and workspace checks passed: $passed"
} finally {
    if (Test-Path -LiteralPath $testRoot -PathType Container) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
