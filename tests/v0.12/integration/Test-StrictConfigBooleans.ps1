$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

. (Join-Path $PSScriptRoot "ReleaseHardening.TestSupport.ps1")
. (Join-Path $script:RHRepositoryRoot "scripts\InternDailyDraft\Core.ps1")

$testRoot = Join-Path ([IO.Path]::GetTempPath()) (
    "intern-v012-strict-booleans-" + [guid]::NewGuid().ToString("N")
)
$date = "2026-07-31"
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

function Assert-RejectedByCli {
    param(
        [string]$Name,
        [object]$Config
    )

    $root = Join-Path $testRoot $Name
    $config.outputDirectory = Join-Path $root "output"
    $path = Join-Path $root "config.json"
    Write-RHJson $path $Config
    $result = Invoke-RHGenerator $path $date
    Assert-RHEqual 1 $result.exitCode "Invalid JSON boolean reached production."
    Assert-RHEqual "Intern daily draft generation failed." $result.stderr.Trim() "Generic CLI error changed."
    Assert-RHTrue ([string]::IsNullOrWhiteSpace($result.stdout)) "Invalid boolean emitted output."
}

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    Invoke-Case "missing boolean alone uses the default" {
        Assert-RHEqual $true (Get-ConfigBool ([pscustomobject]@{}) "enabled" $true) "Missing property lost its default."
        Assert-RHEqual $false (Get-ConfigBool $null "enabled" $false) "Missing object lost its default."
    }

    Invoke-Case "existing non-boolean values are all rejected" {
        $invalidValues = @(
            "true",
            "false",
            0,
            1,
            $null,
            @(),
            [pscustomobject]@{ value = $true }
        )
        foreach ($value in $invalidValues) {
            $threw = $false
            try {
                [void](Get-ConfigBool ([pscustomobject]@{ enabled = $value }) "enabled" $false)
            } catch {
                $threw = $true
            }
            Assert-RHTrue $threw "A non-boolean value was coerced."
        }
    }

    Invoke-Case "all non-boolean JSON types fail through the real CLI" {
        $invalidValues = @(
            [pscustomobject]@{ label = "string-true"; value = "true" },
            [pscustomobject]@{ label = "string-false"; value = "false" },
            [pscustomobject]@{ label = "zero"; value = 0 },
            [pscustomobject]@{ label = "one"; value = 1 },
            [pscustomobject]@{ label = "null"; value = $null },
            [pscustomobject]@{ label = "array"; value = @() },
            [pscustomobject]@{ label = "object"; value = [ordered]@{ nested = $true } }
        )
        foreach ($entry in $invalidValues) {
            $config = New-RHConfig "" "" $false
            $config.summary.enabled = $entry.value
            Assert-RejectedByCli ("type-" + $entry.label) $config
        }
    }

    Invoke-Case "every production boolean gate rejects string false" {
        $cases = @(
            [pscustomobject]@{
                name = "codex-enabled"
                mutate = { param($c) $c.codex.enabled = "false" }
            },
            [pscustomobject]@{
                name = "codex-content"
                mutate = {
                    param($c)
                    $c.codex.enabled = $true
                    $c.codex.sessionsDirectory = $testRoot
                    $c.codex.parseSessionContent = "false"
                }
            },
            [pscustomobject]@{
                name = "git-enabled"
                mutate = {
                    param($c)
                    $c.gitRepositories = @([ordered]@{
                        enabled = "false"
                        path = $testRoot
                    })
                }
            },
            [pscustomobject]@{
                name = "manual-enabled"
                mutate = { param($c) $c.feishu.enabled = "false" }
            },
            [pscustomobject]@{
                name = "communication-enabled"
                mutate = { param($c) $c.feishuCommunication.enabled = "false" }
            },
            [pscustomobject]@{
                name = "polling-enabled"
                mutate = { param($c) $c.feishuReadOnlyCollection.enabled = "false" }
            },
            [pscustomobject]@{
                name = "event-enabled"
                mutate = { param($c) $c.feishuEventReceiver.enabled = "false" }
            },
            [pscustomobject]@{
                name = "github-enabled"
                mutate = { param($c) $c.github.enabled = "false" }
            },
            [pscustomobject]@{
                name = "github-cli"
                mutate = {
                    param($c)
                    $c.github.enabled = $true
                    $c.github.useGhCli = "false"
                }
            },
            [pscustomobject]@{
                name = "summary-enabled"
                mutate = { param($c) $c.summary.enabled = "false" }
            },
            [pscustomobject]@{
                name = "dedup-enabled"
                mutate = { param($c) $c.deduplication.enabled = "false" }
            }
        )
        foreach ($case in $cases) {
            $config = New-RHConfig "" "" $false
            & $case.mutate $config
            Assert-RejectedByCli ("gate-" + $case.name) $config
        }
    }

    Invoke-Case "real JSON false remains false across all offline gates" {
        $root = Join-Path $testRoot "all-false"
        $config = New-RHConfig (Join-Path $root "output") "" $false @(
            [ordered]@{ enabled = $false; path = $testRoot }
        )
        $config.codex.parseSessionContent = $false
        $config.summary.enabled = $false
        $config.deduplication.enabled = $false
        $path = Join-Path $root "config.json"
        Write-RHJson $path $config
        $result = Invoke-RHGenerator $path $date
        Assert-RHEqual 0 $result.exitCode "Real JSON false was rejected."
        Assert-RHTrue ([string]::IsNullOrWhiteSpace($result.stderr)) "All-false offline run emitted an error."
        $audit = Read-RHAudit $config.outputDirectory $date
        Assert-RHEqual 0 @($audit.internEvents).Count "Disabled sources produced events."
    }

    Write-Host "Strict boolean checks passed: $passed"
} finally {
    if (Test-Path -LiteralPath $testRoot -PathType Container) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
