param(
    [string]$Flutter = 'flutter',
    [switch]$Advisories
)

$ErrorActionPreference = 'Stop'

function Read-ToolJson([string]$Tool, [string[]]$Arguments, [int[]]$ExitCodes = @(0)) {
    $lines = & $Tool @Arguments
    if ($LASTEXITCODE -notin $ExitCodes) {
        throw "$Tool $($Arguments -join ' ') failed with exit code $LASTEXITCODE."
    }
    return (($lines -join [Environment]::NewLine) | ConvertFrom-Json)
}

Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $sdk = Read-ToolJson $Flutter @('--version', '--machine')
    $ci = Get-Content -LiteralPath '.github/workflows/ci.yml' -Raw
    $pinnedFlutter = [regex]::Match($ci, "flutter-version: '([^']+)'").Groups[1].Value
    $spec = Get-Content -LiteralPath 'pubspec.yaml' -Raw
    $dart = [regex]::Match($spec, '(?m)^\s+sdk:\s+\^(\d+\.\d+\.\d+)\s*$').Groups[1].Value
    if ($sdk.frameworkVersion -cne $pinnedFlutter -or $sdk.dartSdkVersion -cne $dart) {
        throw "Use Flutter $pinnedFlutter and Dart $dart. Found Flutter $($sdk.frameworkVersion) and Dart $($sdk.dartSdkVersion)."
    }
    Write-Host "SDK pins match Flutter $pinnedFlutter and Dart $dart."

    if ($Advisories) {
        Write-Host 'Checking Pub resolver candidates from the lockfile.'
        $outdated = Read-ToolJson $Flutter @('pub', 'outdated', '--json')
        $outdated.packages | Where-Object { $_.current.version -ne $_.latest.version } |
            ForEach-Object {
                Write-Host "$($_.package) ($($_.kind)): current $($_.current.version), resolvable $($_.resolvable.version), latest $($_.latest.version)"
            }
        $dependencies = Read-ToolJson $Flutter @('pub', 'deps', '--json')
        $queries = @($dependencies.packages | Where-Object source -eq 'hosted' | ForEach-Object {
            @{ package = @{ name = $_.name; ecosystem = 'Pub' }; version = $_.version }
        })
        $request = ConvertTo-Json -Depth 5 -InputObject @{ queries = $queries } -Compress
        $matches = Invoke-RestMethod -Uri 'https://api.osv.dev/v1/querybatch' -Method Post -ContentType 'application/json' -Body $request -TimeoutSec 20
        if ($matches.results.Count -ne $queries.Count) { throw 'OSV returned an incomplete response.' }
        $affected = 0
        for ($i = 0; $i -lt $queries.Count; $i++) {
            $advisories = $matches.results[$i].vulns
            if ($advisories) {
                $affected++
                Write-Host "$($queries[$i].package.name): $($advisories.id -join ', ')"
            }
        }
        Write-Host "OSV found advisories for $affected of $($queries.Count) locked Pub packages."

        $npm = if ($env:OS -eq 'Windows_NT') { 'npm.cmd' } else { 'npm' }
        $audit = Read-ToolJson $npm @('--prefix', 'rules-tests', 'audit', '--json') @(0, 1)
        if (!$audit.metadata -or !$audit.metadata.vulnerabilities) {
            throw 'npm could not retrieve its advisory report.'
        }
        $counts = $audit.metadata.vulnerabilities
        Write-Host "Rules/emulator npm advisories - low $($counts.low), moderate $($counts.moderate), high $($counts.high), critical $($counts.critical)."
        if ($counts.high -gt 0 -or $counts.critical -gt 0) {
            throw 'Review high or critical Rules/emulator tooling advisories.'
        }
    }
} finally {
    Pop-Location
}
