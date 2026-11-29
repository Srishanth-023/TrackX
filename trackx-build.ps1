[CmdletBinding()]
param(
    [string]$Version,
    [string]$ClientOptions,
    [switch]$Yes,
    [switch]$Verify,
    [switch]$UnsignedVerification,
    [string]$ReleaseDirectory,
    [string]$Flutter = 'flutter',
    [string]$AndroidSdk
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'scripts/trackx-release-common.ps1')

function Resolve-TrackXProductionClientOptions([string]$ExplicitPath, [string]$RepoRoot) {
    $candidates = @()
    if ($ExplicitPath) { $candidates += $ExplicitPath }
    if ($env:TRACKX_PRODUCTION_OPTIONS) { $candidates += $env:TRACKX_PRODUCTION_OPTIONS }
    foreach ($localName in @('.trackx-production.json', 'android/production-client-options.json')) {
        $localPath = Join-Path $RepoRoot $localName
        if (Test-Path -LiteralPath $localPath -PathType Leaf) {
            $candidates += $localPath
        }
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $validatedPath = Validate-TrackXClientOptions $candidate 'production'
            return [pscustomobject]@{
                Mode = 'file'
                FilePath = $validatedPath
                Defines = @("--dart-define-from-file=$validatedPath")
            }
        }
        if ($ExplicitPath -and $candidate -eq $ExplicitPath) {
            throw "Production client options file '$ExplicitPath' was not found."
        }
        if ($env:TRACKX_PRODUCTION_OPTIONS -and $candidate -eq $env:TRACKX_PRODUCTION_OPTIONS) {
            throw "TRACKX_PRODUCTION_OPTIONS path '$($env:TRACKX_PRODUCTION_OPTIONS)' was not found."
        }
    }

    $projectId = if ($env:TRACKX_PRODUCTION_PROJECT_ID) { $env:TRACKX_PRODUCTION_PROJECT_ID.Trim() } else { '' }
    $appId = if ($env:TRACKX_PRODUCTION_APP_ID) { $env:TRACKX_PRODUCTION_APP_ID.Trim() } else { '' }
    $apiKey = if ($env:TRACKX_PRODUCTION_API_KEY) { $env:TRACKX_PRODUCTION_API_KEY.Trim() } else { '' }
    $senderId = if ($env:TRACKX_PRODUCTION_SENDER_ID) { $env:TRACKX_PRODUCTION_SENDER_ID.Trim() } else { '' }
    if ($projectId -or $appId -or $apiKey -or $senderId) {
        if (!$projectId -or !$appId -or !$apiKey -or !$senderId) {
            throw 'Incomplete TRACKX_PRODUCTION_* environment variables. Set PROJECT_ID, APP_ID, API_KEY, and SENDER_ID.'
        }
        if ($projectId -cnotmatch '^[a-z][a-z0-9-]{4,28}[a-z0-9]$' -or $projectId -match '^demo-') {
            throw "Invalid TRACKX_PRODUCTION_PROJECT_ID '$projectId'."
        }
        if ($senderId -notmatch '^\d+$' -or $appId -cnotmatch "^1:${senderId}:android:[0-9a-f]+$") {
            throw 'Invalid TRACKX_PRODUCTION_APP_ID / TRACKX_PRODUCTION_SENDER_ID pair.'
        }
        return [pscustomobject]@{
            Mode = 'env'
            FilePath = $null
            Defines = @(
                "--dart-define=TRACKX_PRODUCTION_PROJECT_ID=$projectId",
                "--dart-define=TRACKX_PRODUCTION_APP_ID=$appId",
                "--dart-define=TRACKX_PRODUCTION_API_KEY=$apiKey",
                "--dart-define=TRACKX_PRODUCTION_SENDER_ID=$senderId"
            )
        }
    }

    throw 'Missing production Firebase Android options. Supply -ClientOptions <path>, set TRACKX_PRODUCTION_OPTIONS, create an ignored .trackx-production.json or android/production-client-options.json, or set TRACKX_PRODUCTION_{PROJECT_ID,APP_ID,API_KEY,SENDER_ID}.'
}

function Assert-TrackXProductionSigning([string]$RepoRoot) {
    $signFlag = $env:TRACKX_SIGN_RELEASE
    if ($signFlag -eq 'true') {
        $keystore = $env:TRACKX_KEYSTORE_FILE
        if ([string]::IsNullOrWhiteSpace($keystore) -or
            [string]::IsNullOrWhiteSpace($env:TRACKX_KEYSTORE_PASSWORD) -or
            [string]::IsNullOrWhiteSpace($env:TRACKX_KEY_ALIAS) -or
            [string]::IsNullOrWhiteSpace($env:TRACKX_KEY_PASSWORD)) {
            throw 'TRACKX_SIGN_RELEASE=true requires TRACKX_KEYSTORE_FILE, TRACKX_KEYSTORE_PASSWORD, TRACKX_KEY_ALIAS, and TRACKX_KEY_PASSWORD.'
        }
        if (!(Test-Path -LiteralPath $keystore -PathType Leaf)) {
            throw "Configured release keystore at TRACKX_KEYSTORE_FILE ('$keystore') does not exist."
        }
        return 'env'
    }

    $keyPropsPath = Join-Path $RepoRoot 'android/key.properties'
    if ($signFlag -ne 'false' -and (Test-Path -LiteralPath $keyPropsPath -PathType Leaf)) {
        $props = @{}
        foreach ($line in Get-Content -LiteralPath $keyPropsPath) {
            $trimmed = $line.Trim()
            if (!$trimmed -or $trimmed.StartsWith('#') -or $trimmed.StartsWith('!')) { continue }
            $sep = $trimmed.IndexOf('=')
            if ($sep -le 0) { continue }
            $k = $trimmed.Substring(0, $sep).Trim()
            $v = $trimmed.Substring($sep + 1).Trim()
            $props[$k] = $v
        }
        foreach ($req in @('storeFile', 'storePassword', 'keyAlias', 'keyPassword')) {
            if ([string]::IsNullOrWhiteSpace($props[$req])) {
                throw "Missing '$req' in android/key.properties."
            }
        }
        $rawStore = $props['storeFile']
        $candidates = if ([IO.Path]::IsPathRooted($rawStore)) {
            @($rawStore)
        } else {
            @(
                (Join-Path (Join-Path $RepoRoot 'android/app') $rawStore),
                (Join-Path (Join-Path $RepoRoot 'android') $rawStore)
            )
        }
        $found = $candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (!$found) {
            throw "Keystore file '$rawStore' configured in android/key.properties was not found."
        }
        return 'key.properties'
    }

    throw 'Missing approved production signing configuration. Configure ignored android/key.properties or set TRACKX_SIGN_RELEASE=true with TRACKX_KEYSTORE_FILE, TRACKX_KEYSTORE_PASSWORD, TRACKX_KEY_ALIAS, and TRACKX_KEY_PASSWORD.'
}

function New-TrackXProductionReleaseNotes {
    param(
        [string]$RepoRoot,
        [string]$ProductionRoot,
        [string]$Version,
        [int]$BuildNumber,
        [string]$ArtifactName,
        [string]$Sha256,
        [string]$CertificateSha256,
        [long]$SizeBytes,
        [string]$GitBranch,
        [string]$GitCommit,
        [string]$WorkingTreeStatus,
        [string]$BuildTimestampUtc
    )

    $prevVersion = $null
    $prevCommit = $null
    $latestPath = Join-Path $ProductionRoot 'latest.json'
    if (Test-Path -LiteralPath $latestPath -PathType Leaf) {
        try {
            $prevLatest = Get-Content -LiteralPath $latestPath -Raw | ConvertFrom-Json
            $prevVersion = [string]$prevLatest.version
            $prevCommit = [string]$prevLatest.gitCommit
        } catch {
            $prevCommit = $null
        }
    }

    $commitLines = @()
    $rangeLabel = 'Recent repository changes'
    if ($prevCommit -and ($prevCommit -match '^[0-9a-f]{7,40}$')) {
        & git -C $RepoRoot cat-file -e "$prevCommit^{commit}" 2>$null
        if ($LASTEXITCODE -eq 0 -and $GitCommit) {
            if ($prevCommit -cne $GitCommit) {
                $rangeLabel = "Changes since previous production build ($prevVersion @ $($prevCommit.Substring(0, 7)))"
                $rawLog = & git -C $RepoRoot log --no-merges --pretty=format:'- %s (%h)' "$prevCommit..$GitCommit" 2>$null
                if ($LASTEXITCODE -eq 0 -and $rawLog) {
                    $commitLines = @($rawLog | Where-Object { ![string]::IsNullOrWhiteSpace($_) })
                }
            } else {
                $rangeLabel = "Changes since previous production build ($prevVersion @ $($prevCommit.Substring(0, 7)))"
                $commitLines = @("- Rebuild of verified commit $($GitCommit.Substring(0, 7)) with no new Git commits.")
            }
        }
    }
    if ($commitLines.Count -eq 0) {
        $rawLog = & git -C $RepoRoot log -n 15 --no-merges --pretty=format:'- %s (%h)' 2>$null
        if ($LASTEXITCODE -eq 0 -and $rawLog) {
            $commitLines = @($rawLog | Where-Object { ![string]::IsNullOrWhiteSpace($_) })
        }
    }
    if ($commitLines.Count -eq 0) {
        $commitLines = @('- Initial verified Production build from local repository snapshot.')
    }

    $suggestedTag = "v$Version"
    $shortCommit = if ($GitCommit) { $GitCommit.Substring(0, [Math]::Min(7, $GitCommit.Length)) } else { 'unknown' }
    $notes = @(
        "# TrackX $suggestedTag (Build $BuildNumber)",
        '',
        "**Suggested Git Release Tag:** ``$suggestedTag``",
        "**Application ID:** ``com.srishanth.trackx``",
        "**Environment:** Production (`Release`, `arm64-v8a`)",
        "**Built At (UTC):** ``$BuildTimestampUtc``",
        "**Source:** ``$GitBranch`` @ ``$shortCommit`` (working tree: $WorkingTreeStatus)",
        '',
        "## $rangeLabel",
        ''
    ) + $commitLines + @(
        '',
        '## Artifact Verification',
        '',
        "| File | Size (bytes) | SHA-256 | Signing Cert SHA-256 |",
        "|---|---:|---|---|",
        "| ``$ArtifactName`` | $SizeBytes | ``$Sha256`` | ``$CertificateSha256`` |",
        '',
        'Checks passed: release signing verified (`apksigner`), non-debuggable manifest, and zero mock/emulator markers in Flutter AOT (`libapp.so`) and Android bytecode (`classes*.dex`).',
        '',
        '## Manual GitHub Release Steps (Not Auto-Published)',
        '',
        "1. Ensure verified commits are promoted to ``main`` with owner approval.",
        "2. Create annotated tag ``$suggestedTag`` after review.",
        "3. Upload ``$ArtifactName``, ``SHA256SUMS.txt``, and ``metadata.json`` to GitHub Releases with these notes."
    )
    return ($notes -join "`n")
}

Push-Location -LiteralPath $root
$exitCode = 2
$buildLock = $null
$archiveLock = $null
try {
    $releasesRoot = if ($ReleaseDirectory) {
        $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReleaseDirectory)
    } else {
        Join-Path $root 'releases'
    }
    $productionRoot = Join-Path $releasesRoot 'production'

    if ($Verify) {
        $exitCode = 3
        $summary = Verify-TrackXAllReleases $releasesRoot
        Write-Host "Verified $($summary.LegacyCount) legacy APKs, $($summary.TestingCount) Testing stream APKs, and $($summary.ProductionCount) Production stream APKs."
        $exitCode = 0
        exit 0
    }

    if ($env:TRACKX_STREAM -eq 'testing' -or ($env:TRACKX_ENV -and $env:TRACKX_ENV -ne 'production')) {
        throw 'trackx-build.ps1 builds TrackX Production exclusively. Clear TRACKX_STREAM/TRACKX_ENV testing overrides or use .\scripts\build_testing.ps1 for Testing builds.'
    }

    Write-Host '========================================'
    Write-Host '         TrackX Production Build'
    Write-Host '========================================'
    Write-Host ''

    if (!$Version) {
        [Console]::Write('Enter application version [0.1.0]: ')
        $entered = [Console]::ReadLine()
        $Version = if ([string]::IsNullOrWhiteSpace($entered)) { '0.1.0' } else { $entered.Trim() }
    } else {
        $Version = $Version.Trim()
    }

    if ($Version -cnotmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') {
        throw "Invalid application version '$Version'. Expected MAJOR.MINOR.PATCH format (e.g. 0.1.0)."
    }

    $buildNumber = Get-NextTrackXProductionBuildNumber -ProductionRoot $productionRoot -GitRoot $root
    $targetBuildFolder = Join-Path $productionRoot "v$Version/build-$buildNumber"
    if (Test-Path -LiteralPath $targetBuildFolder) {
        throw "Production archive folder '$targetBuildFolder' already exists; refusing to overwrite."
    }

    $buildModeDisplay = if ($UnsignedVerification) { 'Release (Unsigned Isolation Verification)' } else { 'Release' }
    Write-Host "Application version : $Version"
    Write-Host "Build number        : $buildNumber"
    Write-Host 'Environment         : Production'
    Write-Host "Build mode          : $buildModeDisplay"
    Write-Host ''

    if (!$Yes) {
        [Console]::Write('Proceed with build? [Y/n]: ')
        $confirm = [Console]::ReadLine()
        if ($null -eq $confirm -or $confirm.Trim() -notin @('', 'y', 'yes')) {
            Write-Host 'Build cancelled by user.'
            $exitCode = 1
            exit 1
        }
        Write-Host ''
    }

    Write-Host '[1/5] Validating configuration...'
    $resolvedFlutter = Resolve-TrackXFlutter $Flutter $root
    $tools = Resolve-TrackXAndroidTools $AndroidSdk

    $gitBranch = (& git -C $root rev-parse --abbrev-ref HEAD 2>$null)
    if ($LASTEXITCODE -ne 0 -or !$gitBranch) { throw 'Cannot resolve Git branch.' }
    $gitBranch = $gitBranch.Trim()
    $gitCommit = (& git -C $root rev-parse HEAD 2>$null)
    if ($LASTEXITCODE -ne 0 -or !$gitCommit) { throw 'Cannot resolve Git commit hash.' }
    $gitCommit = $gitCommit.Trim()
    $porcelain = @(& git -C $root status --porcelain 2>$null | Where-Object { ![string]::IsNullOrWhiteSpace($_) })
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect Git working-tree status.' }
    $workingTreeClean = ($porcelain.Count -eq 0)
    $workingTreeStatus = if ($workingTreeClean) { 'clean' } else { "dirty ($($porcelain.Count) uncommitted paths)" }

    $clientDefines = @()
    $clientConfigured = $false
    if (!$UnsignedVerification) {
        $resolvedOptions = Resolve-TrackXProductionClientOptions $ClientOptions $root
        $clientDefines = $resolvedOptions.Defines
        $clientConfigured = $true
    } elseif ($ClientOptions) {
        throw '-ClientOptions is not combined with -UnsignedVerification.'
    }

    Write-Host '[2/5] Checking production signing...'
    if (!$UnsignedVerification) {
        $signingSource = Assert-TrackXProductionSigning $root
    }

    Write-Host '[3/5] Building production APK...'
    $buildDir = Join-Path $root 'build'
    New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
    $buildLock = [IO.File]::Open((Join-Path $buildDir '.trackx-build.lock'), 'OpenOrCreate', 'ReadWrite', 'None')

    $arguments = @(
        'build', 'apk', '--flavor', 'production', '--release',
        '--target-platform', 'android-arm64',
        '--build-name', $Version,
        '--build-number', $buildNumber.ToString(),
        '--dart-define=TRACKX_STREAM=production',
        '--dart-define=TRACKX_ENV=production'
    ) + $clientDefines

    $prevSigning = $env:TRACKX_SIGN_RELEASE
    $prevDebug = $env:DEBUG
    $prevAppId = $env:TRACKX_ANDROID_APPLICATION_ID
    if ($UnsignedVerification) { $env:TRACKX_SIGN_RELEASE = 'false' }
    if ($tools.WindowsHost) { $env:DEBUG = $null }
    Remove-Item Env:TRACKX_ANDROID_APPLICATION_ID -ErrorAction SilentlyContinue

    $started = [DateTime]::UtcNow
    $exitCode = 4
    try {
        & $resolvedFlutter @arguments
        if ($LASTEXITCODE -ne 0) { throw "Flutter Production build failed with exit code $LASTEXITCODE." }
    } finally {
        $env:TRACKX_SIGN_RELEASE = $prevSigning
        $env:DEBUG = $prevDebug
        $env:TRACKX_ANDROID_APPLICATION_ID = $prevAppId
        if ($buildLock) {
            $buildLock.Dispose()
            $buildLock = $null
        }
    }
    $finishedUtc = [DateTime]::UtcNow.ToString('o')

    Write-Host '[4/5] Verifying build artifact...'
    $exitCode = 3
    $builtApkPath = Join-Path $root 'build/app/outputs/flutter-apk/app-production-release.apk'
    if (!(Test-Path -LiteralPath $builtApkPath -PathType Leaf)) {
        throw "Expected production APK not found at $builtApkPath."
    }
    $builtApk = Get-Item -LiteralPath $builtApkPath
    if ($builtApk.LastWriteTimeUtc -lt $started.AddSeconds(-2)) {
        throw "Flutter did not produce a fresh APK at $builtApkPath."
    }

    $info = Inspect-TrackXApk $builtApk $tools
    if ($info.applicationId -cne 'com.srishanth.trackx') {
        throw "Production APK applicationId '$($info.applicationId)' must be 'com.srishanth.trackx'."
    }
    if ($info.appLabel -cne 'TrackX') {
        throw "Production APK label '$($info.appLabel)' must be 'TrackX'."
    }
    if ($info.version -cne $Version -or [int]$info.buildNumber -ne $buildNumber) {
        throw "Production APK version '$($info.version)+$($info.buildNumber)' differs from '$Version+$buildNumber'."
    }
    if ($info.debuggable) {
        throw 'Production APK must not be debuggable.'
    }
    if (($info.architectures -join ',') -ne 'arm64-v8a') {
        throw 'Production APK must package arm64-v8a.'
    }
    if ($info.emulatorNetworkConfig -or $info.emulatorMarkersInAot -or $info.mockImplementationPresent) {
        throw 'Production APK isolation check failed: mock, testing, or emulator markers detected.'
    }

    if ($UnsignedVerification) {
        if ($info.signing -ne 'unsigned') {
            throw "Expected unsigned isolation check APK, found '$($info.signing)'."
        }
    } else {
        if ($info.signing -cne 'signed' -or !$info.certificateSha256) {
            throw "Production release APK must be properly signed (found signing state '$($info.signing)'). Refusing to classify an unsigned or debug APK as a verified production release."
        }
    }

    Write-Host '[5/5] Archiving release...'
    $sourceHash = (Get-FileHash -LiteralPath $builtApk.FullName).Hash.ToLowerInvariant()

    if ($UnsignedVerification) {
        if ($ReleaseDirectory) {
            $verifyDir = Join-Path $productionRoot 'verification-unsigned'
            New-Item -ItemType Directory -Force -Path $verifyDir | Out-Null
            $verifyMeta = [ordered]@{
                schemaVersion = 1
                releaseStream = 'production'
                version = $Version
                buildNumber = $buildNumber
                applicationId = $info.applicationId
                appLabel = $info.appLabel
                firebaseEnvironment = 'production'
                firebaseClientConfigured = $false
                architectures = @($info.architectures)
                debuggable = $false
                signing = $info.signing
                sizeBytes = $builtApk.Length
                sha256 = $sourceHash
                verification = 'artifact-checks-passed'
                productionReady = $false
                emulatorNetworkConfig = $false
                emulatorMarkersInAot = $false
                mockImplementationPresent = $false
                gitBranch = $gitBranch
                gitCommit = $gitCommit
                workingTreeClean = $workingTreeClean
                workingTreeStatus = $workingTreeStatus
                buildTimestampUtc = $finishedUtc
            }
            Write-TrackXText (Join-Path $verifyDir 'metadata.json') (ConvertTo-Json -Depth 6 -InputObject $verifyMeta)
            Write-TrackXText (Join-Path $verifyDir 'SHA256SUMS.txt') "$sourceHash  app-production-release-unsigned.apk"
        }
        Write-Host ''
        Write-Host '========================================'
        Write-Host '   UNSIGNED ISOLATION CHECK PASSED'
        Write-Host '========================================'
        Write-Host ''
        Write-Host "Version  : $Version"
        Write-Host "Build    : $buildNumber"
        Write-Host "SHA-256  : $sourceHash"
        Write-Host 'Status   : Not release-ready (unsigned; latest.json unchanged)'
        $exitCode = 0
        exit 0
    }

    New-Item -ItemType Directory -Force -Path $productionRoot | Out-Null
    $archiveLock = [IO.File]::Open((Join-Path $productionRoot '.archive.lock'), 'OpenOrCreate', 'ReadWrite', 'None')

    if (Test-Path -LiteralPath $targetBuildFolder) {
        throw "Target archive directory '$targetBuildFolder' already exists; refusing to overwrite."
    }

    $artifactName = "TrackX-v$Version.apk"
    $suggestedTag = "v$Version"
    $stagingRoot = Join-Path $productionRoot ".staging-$([guid]::NewGuid().ToString('N'))"
    $stagingBuildFolder = Join-Path $stagingRoot "build-$buildNumber"
    New-Item -ItemType Directory -Force -Path $stagingBuildFolder | Out-Null

    try {
        $stagedApkPath = Join-Path $stagingBuildFolder $artifactName
        [IO.File]::Copy($builtApk.FullName, $stagedApkPath, $false)
        if ((Get-Item -LiteralPath $stagedApkPath).Length -ne $builtApk.Length -or
            (Get-FileHash -LiteralPath $stagedApkPath).Hash.ToLowerInvariant() -cne $sourceHash) {
            throw "Archived APK verification failed at $stagedApkPath."
        }

        Write-TrackXText (Join-Path $stagingBuildFolder 'SHA256SUMS.txt') "$sourceHash  $artifactName"

        $notesContent = New-TrackXProductionReleaseNotes `
            -RepoRoot $root `
            -ProductionRoot $productionRoot `
            -Version $Version `
            -BuildNumber $buildNumber `
            -ArtifactName $artifactName `
            -Sha256 $sourceHash `
            -CertificateSha256 $info.certificateSha256 `
            -SizeBytes $builtApk.Length `
            -GitBranch $gitBranch `
            -GitCommit $gitCommit `
            -WorkingTreeStatus $workingTreeStatus `
            -BuildTimestampUtc $finishedUtc
        Write-TrackXText (Join-Path $stagingBuildFolder 'RELEASE_NOTES.md') $notesContent

        $metadataObj = [ordered]@{
            schemaVersion = 1
            releaseStream = 'production'
            version = $Version
            buildNumber = $buildNumber
            suggestedTag = $suggestedTag
            artifactFile = $artifactName
            applicationId = $info.applicationId
            appLabel = $info.appLabel
            firebaseEnvironment = 'production'
            firebaseClientConfigured = $clientConfigured
            architectures = @($info.architectures)
            debuggable = $false
            signing = $info.signing
            certificateSha256 = $info.certificateSha256
            sizeBytes = $builtApk.Length
            sha256 = $sourceHash
            verification = 'artifact-checks-passed'
            productionReady = $true
            emulatorNetworkConfig = $false
            emulatorMarkersInAot = $false
            mockImplementationPresent = $false
            gitBranch = $gitBranch
            gitCommit = $gitCommit
            workingTreeClean = $workingTreeClean
            workingTreeStatus = $workingTreeStatus
            buildTimestampUtc = $finishedUtc
        }
        Write-TrackXText (Join-Path $stagingBuildFolder 'metadata.json') (ConvertTo-Json -Depth 6 -InputObject $metadataObj)

        $null = Verify-TrackXProductionBuildFolder $stagingBuildFolder "v$Version"

        $versionParent = Join-Path $productionRoot "v$Version"
        New-Item -ItemType Directory -Force -Path $versionParent | Out-Null
        [IO.Directory]::Move($stagingBuildFolder, $targetBuildFolder)
    } finally {
        if (Test-Path -LiteralPath $stagingRoot) {
            Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    $null = Verify-TrackXProductionBuildFolder $targetBuildFolder "v$Version"

    $relArtifactPath = "v$Version/build-$buildNumber/$artifactName"
    $latestObj = [ordered]@{
        schemaVersion = 1
        version = $Version
        buildNumber = $buildNumber
        suggestedTag = $suggestedTag
        artifactPath = $relArtifactPath
        metadataPath = "v$Version/build-$buildNumber/metadata.json"
        releaseNotesPath = "v$Version/build-$buildNumber/RELEASE_NOTES.md"
        checksumsPath = "v$Version/build-$buildNumber/SHA256SUMS.txt"
        applicationId = $info.applicationId
        firebaseEnvironment = 'production'
        architectures = @($info.architectures)
        signing = $info.signing
        sizeBytes = $builtApk.Length
        sha256 = $sourceHash
        verification = 'artifact-checks-passed'
        productionReady = $true
        gitBranch = $gitBranch
        gitCommit = $gitCommit
        workingTreeStatus = $workingTreeStatus
        buildTimestampUtc = $finishedUtc
    }
    Write-TrackXText (Join-Path $productionRoot 'latest.json') (ConvertTo-Json -Depth 6 -InputObject $latestObj)

    $displayArtifact = "releases/production/$relArtifactPath"
    Write-Host ''
    Write-Host '========================================'
    Write-Host '          BUILD SUCCESSFUL'
    Write-Host '========================================'
    Write-Host ''
    Write-Host "Version  : $Version"
    Write-Host "Build    : $buildNumber"
    Write-Host "Artifact : $displayArtifact"
    Write-Host "Tag      : $suggestedTag"
    Write-Host 'Status   : Ready for release review'

    $exitCode = 0
    exit 0
} catch {
    [Console]::Error.WriteLine("TrackX Production Build Error: $($_.Exception.Message)")
    exit $exitCode
} finally {
    if ($archiveLock) { $archiveLock.Dispose() }
    if ($buildLock) { $buildLock.Dispose() }
    Pop-Location
}
