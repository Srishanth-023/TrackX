$TrackXUtf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-TrackXText([string]$Path, [string]$Content) {
    $parent = Split-Path -Parent $Path
    if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    $temp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::WriteAllText($temp, $Content.TrimEnd() + "`n", $TrackXUtf8NoBom)
    if ([IO.File]::Exists($Path)) {
        $backup = "$temp.backup"
        [IO.File]::Replace($temp, $Path, $backup)
        [IO.File]::Delete($backup)
    } else {
        [IO.File]::Move($temp, $Path)
    }
}

function Read-TrackXToolOutput([string]$Tool, [string[]]$Arguments) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $Tool @Arguments 2>&1
        return [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($output -join "`n") }
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Initialize-TrackXJavaHome([string]$RepoRoot) {
    $current = $env:JAVA_HOME
    $javaExe = if ($env:OS -eq 'Windows_NT') { 'java.exe' } else { 'java' }
    if ($current -and (Test-Path -LiteralPath (Join-Path $current "bin/$javaExe") -PathType Leaf)) {
        return
    }
    $toolingRoot = Join-Path $RepoRoot '.trackx-tooling'
    if (Test-Path -LiteralPath $toolingRoot -PathType Container) {
        $jdkDir = Get-ChildItem -LiteralPath $toolingRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'jdk-*' -and (Test-Path -LiteralPath (Join-Path $_.FullName "bin/$javaExe") -PathType Leaf) } |
            Sort-Object Name -Descending |
            Select-Object -First 1
        if ($jdkDir) {
            $env:JAVA_HOME = $jdkDir.FullName
            return
        }
    }
    $cmd = Get-Command $javaExe -ErrorAction SilentlyContinue
    if ($cmd) {
        $resolvedBin = Split-Path -Parent $cmd.Source
        $maybeHome = Split-Path -Parent $resolvedBin
        if (Test-Path -LiteralPath (Join-Path $maybeHome 'release') -PathType Leaf) {
            $env:JAVA_HOME = $maybeHome
            return
        }
    }
    if ($env:OS -eq 'Windows_NT' -and (Test-Path -LiteralPath 'C:\Program Files\Java' -PathType Container)) {
        $sysJdk = Get-ChildItem -LiteralPath 'C:\Program Files\Java' -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin/java.exe') -PathType Leaf } |
            Sort-Object Name -Descending |
            Select-Object -First 1
        if ($sysJdk) {
            $env:JAVA_HOME = $sysJdk.FullName
        }
    }
}

function Resolve-TrackXAndroidTools([string]$AndroidSdk) {
    Initialize-TrackXJavaHome (Split-Path -Parent $PSScriptRoot)
    $windowsHost = ($env:OS -eq 'Windows_NT')
    if (!$AndroidSdk) {
        $AndroidSdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME }
            elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT }
            elseif ($windowsHost -and $env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
            else { $null }
    }
    if (!$AndroidSdk) { throw 'Set ANDROID_HOME, ANDROID_SDK_ROOT, or pass -AndroidSdk.' }
    $buildToolsRoot = Join-Path $AndroidSdk 'build-tools'
    if (!(Test-Path -LiteralPath $buildToolsRoot -PathType Container)) {
        throw "Android SDK build-tools folder missing at $buildToolsRoot."
    }
    $aaptName = if ($windowsHost) { 'aapt.exe' } else { 'aapt' }
    $signerName = if ($windowsHost) { 'apksigner.bat' } else { 'apksigner' }
    $selected = Get-ChildItem -LiteralPath $buildToolsRoot -Directory |
        Where-Object {
            $_.Name -match '^\d+\.\d+\.\d+$' -and
            (Test-Path -LiteralPath (Join-Path $_.FullName $aaptName)) -and
            (Test-Path -LiteralPath (Join-Path $_.FullName $signerName))
        } |
        Sort-Object { [version]$_.Name } -Descending |
        Select-Object -First 1
    if (!$selected) { throw 'Android SDK Build Tools with aapt and apksigner are required.' }
    return [pscustomobject]@{
        Aapt = Join-Path $selected.FullName $aaptName
        Signer = Join-Path $selected.FullName $signerName
        WindowsHost = $windowsHost
    }
}

function Get-TrackXZipText($Entry) {
    $stream = $Entry.Open()
    $buffer = New-Object IO.MemoryStream
    try {
        $stream.CopyTo($buffer)
        return [Text.Encoding]::GetEncoding(28591).GetString($buffer.ToArray())
    } finally {
        $stream.Dispose()
        $buffer.Dispose()
    }
}

function Inspect-TrackXApk($File, $Tools) {
    if ($Tools.WindowsHost) { Add-Type -AssemblyName System.IO.Compression.FileSystem }
    if ($File.Extension -ne '.apk') { throw "Expected an .apk file, got $($File.Name)." }
    $badging = Read-TrackXToolOutput $Tools.Aapt @('dump', 'badging', $File.FullName)
    $identity = [regex]::Match(
        $badging.Text,
        "package: name='([^']+)' versionCode='(\d+)' versionName='(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)'"
    )
    if ($badging.Code -ne 0 -or !$identity.Success) {
        throw "Cannot read Android package metadata from $($File.Name)."
    }
    $labelMatch = [regex]::Match($badging.Text, "(?m)^application-label:'([^']*)'")
    $appLabel = if ($labelMatch.Success) { $labelMatch.Groups[1].Value } else { $null }
    $manifest = Read-TrackXToolOutput $Tools.Aapt @('dump', 'xmltree', $File.FullName, 'AndroidManifest.xml')
    if ($manifest.Code -ne 0) { throw "Cannot read AndroidManifest.xml from $($File.Name)." }
    $debug = $badging.Text -match '(?m)^application-debuggable'
    $emulatorConfig = $manifest.Text -match 'debug_network_security_config|android:networkSecurityConfig|android:usesCleartextTraffic.*(?:0xffffffff|true)'
    $emulatorMarkers = $false
    $mockImplementation = $false

    $verification = Read-TrackXToolOutput $Tools.Signer @('verify', '--print-certs', $File.FullName)
    $cert = [regex]::Match($verification.Text, 'certificate SHA-256 digest:\s*([a-fA-F0-9]{64})')

    $zip = [IO.Compression.ZipFile]::OpenRead($File.FullName)
    try {
        $native = @($zip.Entries | Where-Object FullName -Match '^lib/[^/]+/libflutter\.so$' | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique)
        $aot = @($zip.Entries | Where-Object FullName -Match '^lib/[^/]+/libapp\.so$')
        $abis = if ($aot.Count) { @($aot | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique) } else { $native }
        if (!$abis) { throw "Flutter ABI unavailable in $($File.Name)." }

        if ($verification.Code -eq 0 -and $cert.Success) {
            $signing = if ($verification.Text -match 'CN=Android Debug(?:\s|,|$)') { 'debug-signed' } else { 'signed' }
        } elseif ($verification.Text -match 'Missing META-INF/MANIFEST\.MF|No signatures' -and
            !($zip.Entries | Where-Object FullName -Match '^META-INF/.*\.(RSA|DSA|EC|SF)$')) {
            $signing = 'unsigned'
        } else {
            throw "APK signature is invalid or unverifiable for $($File.Name): $($verification.Text.Trim())"
        }

        if (!$debug) {
            if (!$aot.Count) { throw "Release APK is missing Flutter AOT snapshot in $($File.Name)." }
            foreach ($library in $aot) {
                $binaryText = Get-TrackXZipText $library
                if ($binaryText -match '10\.0\.2\.2|127\.0\.0\.1|TRACKX_EMULATOR_USB|demo-trackx|FIRESTORE_EMULATOR_HOST|FIREBASE_AUTH_EMULATOR_HOST') {
                    $emulatorMarkers = $true
                }
                if ($binaryText -match 'trackx/mock-workspace|sample@example\.test|demo@example\.test|TrackX@1234|trackx-local-mock-v1|MockFaultController|MockWorkspace') {
                    $mockImplementation = $true
                }
            }
            foreach ($dex in $zip.Entries | Where-Object FullName -Match '^classes\d*\.dex$') {
                if ((Get-ZipTextSafe $dex) -match 'trackx/mock-workspace|trackx-local-mock-v1|MockWorkspaceStorage') {
                    $mockImplementation = $true
                }
            }
        }
    } finally {
        $zip.Dispose()
    }

    return [pscustomobject]@{
        applicationId = $identity.Groups[1].Value
        appLabel = $appLabel
        buildNumber = $identity.Groups[2].Value
        version = $identity.Groups[3].Value
        architectures = @($abis)
        packagedFlutterAbis = @($native)
        debuggable = $debug
        signing = $signing
        certificateSha256 = $(if ($cert.Success) { $cert.Groups[1].Value.ToLowerInvariant() } else { $null })
        emulatorNetworkConfig = $emulatorConfig
        emulatorMarkersInAot = $(if (!$debug) { $emulatorMarkers } else { $null })
        mockImplementationPresent = $(if (!$debug) { $mockImplementation } else { $null })
    }
}

function Get-ZipTextSafe($Entry) {
    $stream = $Entry.Open()
    $buffer = New-Object IO.MemoryStream
    try {
        $stream.CopyTo($buffer)
        return [Text.Encoding]::GetEncoding(28591).GetString($buffer.ToArray())
    } finally {
        $stream.Dispose()
        $buffer.Dispose()
    }
}

function Read-TrackXStreamVersion([string]$StreamRoot, [switch]$BumpBuild, [string]$VersionOverride, [bool]$ReadOnly) {
    $versionFile = Join-Path $StreamRoot 'version.json'
    if (!(Test-Path -LiteralPath $versionFile -PathType Leaf)) {
        throw "Missing stream version descriptor at $versionFile."
    }
    $descriptor = Get-Content -LiteralPath $versionFile -Raw | ConvertFrom-Json
    $currentBuild = [int]$descriptor.buildNumber
    $currentVersion = [string]$descriptor.version
    if ($VersionOverride) {
        if ($VersionOverride -notmatch '^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$') {
            throw "VersionOverride '$VersionOverride' must follow SemVer (e.g. 0.2.0-alpha.2 or 1.0.0)."
        }
        $currentVersion = $VersionOverride
    }
    if ($BumpBuild -and !$ReadOnly) {
        $currentBuild = $currentBuild + 1
        $descriptor.version = $currentVersion
        $descriptor.buildNumber = $currentBuild
        Write-TrackXText $versionFile (ConvertTo-Json -Depth 4 -InputObject $descriptor)
    }
    return [pscustomobject]@{
        Stream = [string]$descriptor.stream
        Version = $currentVersion
        BuildNumber = $currentBuild
        ApplicationId = [string]$descriptor.applicationId
        AppLabel = [string]$descriptor.appLabel
    }
}

function Resolve-TrackXFlutter([string]$Flutter, [string]$RepoRoot) {
    if ($Flutter -and $Flutter -ne 'flutter') {
        if ((Test-Path -LiteralPath $Flutter -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $Flutter).Path
        }
        $cmd = Get-Command $Flutter -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        throw "Flutter executable '$Flutter' was not found."
    }
    $localBat = Join-Path $RepoRoot '.trackx-tooling/flutter/bin/flutter.bat'
    if ($env:OS -eq 'Windows_NT' -and (Test-Path -LiteralPath $localBat -PathType Leaf)) {
        return $localBat
    }
    $localSh = Join-Path $RepoRoot '.trackx-tooling/flutter/bin/flutter'
    if ($env:OS -ne 'Windows_NT' -and (Test-Path -LiteralPath $localSh -PathType Leaf)) {
        return $localSh
    }
    $globalCmd = Get-Command 'flutter' -ErrorAction SilentlyContinue
    if ($globalCmd) { return $globalCmd.Source }
    throw 'Flutter SDK executable was not found on PATH or in .trackx-tooling/flutter.'
}

function Validate-TrackXClientOptions([string]$ClientOptionsPath, [string]$Environment) {
    if (!$ClientOptionsPath) { throw 'Signed cloud builds require -ClientOptions.' }
    $resolved = (Resolve-Path -LiteralPath $ClientOptionsPath).Path
    $options = Get-Content -LiteralPath $resolved -Raw | ConvertFrom-Json
    $prefix = 'TRACKX_' + $Environment.ToUpperInvariant() + '_'
    $forbiddenPrefix = if ($Environment -eq 'production') { 'TRACKX_STAGING_' } else { 'TRACKX_PRODUCTION_' }
    foreach ($prop in $options.PSObject.Properties) {
        if ($prop.Name -in @('TRACKX_ENV', 'TRACKX_STREAM', 'TRACKX_EMULATOR_USB') -or $prop.Name.StartsWith($forbiddenPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Cloud client options file '$resolved' contains disallowed key '$($prop.Name)' for '$Environment'."
        }
    }
    foreach ($suffix in @('PROJECT_ID', 'APP_ID', 'API_KEY', 'SENDER_ID')) {
        $field = $options.PSObject.Properties[$prefix + $suffix]
        if (!$field -or [string]::IsNullOrWhiteSpace([string]$field.Value)) {
            throw "Missing Android client option $prefix$suffix in $resolved."
        }
    }
    $projectId = ([string]$options.PSObject.Properties[$prefix + 'PROJECT_ID'].Value).Trim()
    $senderId = ([string]$options.PSObject.Properties[$prefix + 'SENDER_ID'].Value).Trim()
    $appId = ([string]$options.PSObject.Properties[$prefix + 'APP_ID'].Value).Trim()
    if ($projectId -cnotmatch '^[a-z][a-z0-9-]{4,28}[a-z0-9]$' -or $projectId -match '^demo-') {
        throw "Invalid Firebase project ID '$projectId' in $resolved."
    }
    if ($senderId -notmatch '^\d+$' -or $appId -cnotmatch "^1:${senderId}:android:[0-9a-f]+$") {
        throw "Invalid Firebase Android APP_ID / SENDER_ID pair in $resolved."
    }
    return $resolved
}

function Assert-TrackXStreamEntry([string]$VersionFolder, $Entry) {
    if ($Entry.path -notmatch '^(mock|emulator|staging|android)/trackx-[0-9A-Za-z._+-]+\.apk$') {
        throw "Invalid stream archive path '$($Entry.path)'."
    }
    $full = Join-Path $VersionFolder $Entry.path
    if (!(Test-Path -LiteralPath $full -PathType Leaf) -or
        (Get-Item -LiteralPath $full).Length -ne $Entry.sizeBytes -or
        (Get-FileHash -LiteralPath $full).Hash.ToLowerInvariant() -ne $Entry.sha256) {
        throw "Missing or damaged stream archive artifact '$($Entry.path)'."
    }
}

function Save-TrackXStreamArtifact {
    param(
        [Parameter(Mandatory)][string]$StreamRoot,
        [Parameter(Mandatory)][string]$StreamName,
        [Parameter(Mandatory)][string]$ConfigKey,
        [Parameter(Mandatory)][string]$SubFolder,
        [Parameter(Mandatory)][string]$FirebaseEnvironment,
        [string]$Transport,
        [bool]$ClientConfigured,
        $ApkFile,
        $Info,
        [string]$GitBranch,
        [string]$GitCommit,
        [string]$FinishedUtc,
        [bool]$UpdateSharedCatalog
    )
    $versionTag = "v$($Info.version)+$($Info.buildNumber)"
    $versionFolder = Join-Path $StreamRoot "archive/$versionTag"
    $metadataPath = Join-Path $versionFolder 'metadata.json'
    New-Item -ItemType Directory -Force -Path $versionFolder | Out-Null

    $items = @()
    if (Test-Path -LiteralPath $metadataPath -PathType Leaf) {
        $items = @((Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json).artifacts)
        foreach ($existing in $items) { Assert-TrackXStreamEntry $versionFolder $existing }
    }

    $hash = (Get-FileHash -LiteralPath $ApkFile.FullName).Hash.ToLowerInvariant()
    $relative = "$SubFolder/trackx-$StreamName-$versionTag-$ConfigKey-$($hash.Substring(0, 12)).apk"
    $destination = Join-Path $versionFolder $relative
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null

    if (Test-Path -LiteralPath $destination -PathType Leaf) {
        $existingHash = (Get-FileHash -LiteralPath $destination).Hash.ToLowerInvariant()
        if ($existingHash -ne $hash) {
            throw "Refusing to overwrite existing archive artifact '$destination'."
        }
    } else {
        $temp = "$destination.$([guid]::NewGuid().ToString('N')).tmp"
        try {
            [IO.File]::Copy($ApkFile.FullName, $temp, $false)
            if ((Get-FileHash -LiteralPath $temp).Hash.ToLowerInvariant() -ne $hash) {
                throw 'APK checksum changed while copying to archive.'
            }
            [IO.File]::Move($temp, $destination)
        } finally {
            if (Test-Path -LiteralPath $temp) { [IO.File]::Delete($temp) }
        }
    }

    $verification = if (!$Info.debuggable -and (
        $Info.emulatorNetworkConfig -or $Info.emulatorMarkersInAot -or $Info.mockImplementationPresent -or $Info.signing -eq 'debug-signed'
    )) {
        'release-isolation-failed'
    } else {
        'artifact-checks-passed'
    }
    if ($verification -ne 'artifact-checks-passed') {
        throw "Artifact checks failed for $ConfigKey (isolation check failure). Manifest not updated."
    }

    $matched = $items | Where-Object { $_.sha256 -eq $hash -and $_.path -eq $relative } | Select-Object -First 1
    if (!$matched) {
        $entry = [ordered]@{
            path = $relative
            releaseStream = $StreamName
            configuration = $ConfigKey
            applicationId = $Info.applicationId
            appLabel = $Info.appLabel
            architectures = @($Info.architectures)
            packagedFlutterAbis = @($Info.packagedFlutterAbis)
            sizeBytes = $ApkFile.Length
            sha256 = $hash
            buildTimestampUtc = $FinishedUtc
            gitBranch = $(if ($GitBranch) { $GitBranch } else { $null })
            gitCommit = $(if ($GitCommit) { $GitCommit } else { $null })
            firebaseEnvironment = $FirebaseEnvironment
            firebaseClientConfigured = $ClientConfigured
            firebaseTransport = $(if ($Transport) { $Transport } else { $null })
            debuggable = $Info.debuggable
            emulatorNetworkConfig = $Info.emulatorNetworkConfig
            emulatorMarkersInAot = $Info.emulatorMarkersInAot
            mockImplementationPresent = $Info.mockImplementationPresent
            signing = $Info.signing
            certificateSha256 = $Info.certificateSha256
            verification = $verification
            productionReady = $false
        }
        Assert-TrackXStreamEntry $versionFolder $entry
        $items += $entry
    }

    $catalog = [ordered]@{
        schemaVersion = 1
        releaseStream = $StreamName
        version = $Info.version
        buildNumber = [int]$Info.buildNumber
        artifacts = $items
    }
    Write-TrackXText $metadataPath (ConvertTo-Json -Depth 8 -InputObject $catalog)
    Write-TrackXText (Join-Path $versionFolder 'SHA256SUMS.txt') (($items | Sort-Object path | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n")

    $notesPath = Join-Path $versionFolder 'RELEASE_NOTES.md'
    if (!(Test-Path -LiteralPath $notesPath -PathType Leaf)) {
        Write-TrackXText $notesPath "# TrackX ($StreamName) $versionTag`n`nArchived build metadata is recorded in [metadata.json](metadata.json) and verified in [SHA256SUMS.txt](SHA256SUMS.txt)."
    }

    $latestPath = Join-Path $StreamRoot 'latest/manifest.json'
    $channels = [ordered]@{}
    if (Test-Path -LiteralPath $latestPath -PathType Leaf) {
        $existingLatest = Get-Content -LiteralPath $latestPath -Raw | ConvertFrom-Json
        if ($existingLatest.configurations) {
            foreach ($prop in $existingLatest.configurations.PSObject.Properties) {
                $channels[$prop.Name] = $prop.Value
            }
        }
    }
    $channels[$ConfigKey] = [ordered]@{
        path = "archive/$versionTag/$relative"
        version = $Info.version
        buildNumber = [int]$Info.buildNumber
        applicationId = $Info.applicationId
        sha256 = $hash
        sizeBytes = $ApkFile.Length
        signing = $Info.signing
        firebaseEnvironment = $FirebaseEnvironment
        verification = $verification
        productionReady = $false
        gitBranch = $(if ($GitBranch) { $GitBranch } else { $null })
        gitCommit = $(if ($GitCommit) { $GitCommit } else { $null })
        buildTimestampUtc = $FinishedUtc
    }
    Write-TrackXText $latestPath (ConvertTo-Json -Depth 8 -InputObject ([ordered]@{
        schemaVersion = 1
        stream = $StreamName
        configurations = $channels
    }))
    Write-Host "Verified [$StreamName] $versionTag/$relative"
}

function Verify-TrackXProductionBuildFolder([string]$BuildFolder, [string]$VersionFolderName) {
    $metadataPath = Join-Path $BuildFolder 'metadata.json'
    $sumsPath = Join-Path $BuildFolder 'SHA256SUMS.txt'
    $notesPath = Join-Path $BuildFolder 'RELEASE_NOTES.md'
    foreach ($required in @($metadataPath, $sumsPath, $notesPath)) {
        if (!(Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Production archive folder '$BuildFolder' is missing '$(Split-Path -Leaf $required)'."
        }
    }
    $meta = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
    $expectedFolder = "v$($meta.version)"
    $expectedBuildFolder = "build-$($meta.buildNumber)"
    if ($VersionFolderName -cne $expectedFolder -or (Split-Path -Leaf $BuildFolder) -cne $expectedBuildFolder) {
        throw "Production archive folder '$VersionFolderName/$(Split-Path -Leaf $BuildFolder)' mismatches metadata version/build."
    }
    $apkName = [string]$meta.artifactFile
    if ($apkName -cne "TrackX-v$($meta.version).apk") {
        throw "Unexpected production APK name '$apkName' in $metadataPath."
    }
    $apkFull = Join-Path $BuildFolder $apkName
    if (!(Test-Path -LiteralPath $apkFull -PathType Leaf) -or
        (Get-Item -LiteralPath $apkFull).Length -ne [long]$meta.sizeBytes -or
        (Get-FileHash -LiteralPath $apkFull).Hash.ToLowerInvariant() -cne [string]$meta.sha256) {
        throw "Production APK integrity check failed for $apkFull."
    }
    $expectedSumLine = "$($meta.sha256)  $apkName"
    $actualSums = ((Get-Content -LiteralPath $sumsPath) -join "`n").Trim()
    if ($expectedSumLine -cne $actualSums) {
        throw "SHA256SUMS.txt disagrees with metadata.json in $BuildFolder."
    }
    if ($meta.verification -cne 'artifact-checks-passed' -or $meta.signing -cne 'signed' -or $meta.productionReady -ne $true) {
        throw "Archived production build '$apkName' in $BuildFolder is not marked as a verified signed release."
    }
    if ($meta.emulatorNetworkConfig -or $meta.emulatorMarkersInAot -or $meta.mockImplementationPresent -or $meta.debuggable) {
        throw "Archived production build '$apkName' in $BuildFolder failed isolation flags."
    }
    return $meta
}

function Verify-TrackXProductionDirectory([string]$ProductionRoot) {
    if (!(Test-Path -LiteralPath $ProductionRoot -PathType Container)) {
        return 0
    }
    $verifiedByPath = @{}
    foreach ($verDir in Get-ChildItem -LiteralPath $ProductionRoot -Directory | Where-Object { $_.Name -match '^v\d+\.\d+\.\d+$' }) {
        foreach ($buildDir in Get-ChildItem -LiteralPath $verDir.FullName -Directory | Where-Object { $_.Name -match '^build-\d+$' }) {
            $meta = Verify-TrackXProductionBuildFolder $buildDir.FullName $verDir.Name
            $rel = "$($verDir.Name)/$($buildDir.Name)/$($meta.artifactFile)"
            $verifiedByPath[$rel] = $meta
        }
    }
    $latestPath = Join-Path $ProductionRoot 'latest.json'
    if (Test-Path -LiteralPath $latestPath -PathType Leaf) {
        $latest = Get-Content -LiteralPath $latestPath -Raw | ConvertFrom-Json
        $target = $verifiedByPath[[string]$latest.artifactPath]
        if (!$target -or
            $target.sha256 -cne [string]$latest.sha256 -or
            [int]$target.buildNumber -ne [int]$latest.buildNumber -or
            $target.version -cne [string]$latest.version -or
            $latest.productionReady -ne $true -or
            $latest.signing -cne 'signed' -or
            $latest.verification -cne 'artifact-checks-passed') {
            throw "Production latest.json points to missing, unverified, or mismatched artifact '$($latest.artifactPath)'."
        }
    } elseif ($verifiedByPath.Count -gt 0) {
        throw "Production archive has $($verifiedByPath.Count) verified builds but latest.json is missing."
    }
    return $verifiedByPath.Count
}

function Get-NextTrackXProductionBuildNumber([string]$ProductionRoot, [string]$GitRoot) {
    $maxBuild = 0
    $latestPath = Join-Path $ProductionRoot 'latest.json'
    if (Test-Path -LiteralPath $latestPath -PathType Leaf) {
        $latest = Get-Content -LiteralPath $latestPath -Raw | ConvertFrom-Json
        if ($latest.buildNumber -and [int]$latest.buildNumber -gt $maxBuild) {
            $maxBuild = [int]$latest.buildNumber
        }
    }
    if (Test-Path -LiteralPath $ProductionRoot -PathType Container) {
        foreach ($verDir in Get-ChildItem -LiteralPath $ProductionRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^v\d+\.\d+\.\d+$' }) {
            foreach ($buildDir in Get-ChildItem -LiteralPath $verDir.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^build-(\d+)$' }) {
                $dirNum = [int]$Matches[1]
                if ($dirNum -gt $maxBuild) { $maxBuild = $dirNum }
                $metaFile = Join-Path $buildDir.FullName 'metadata.json'
                if (Test-Path -LiteralPath $metaFile -PathType Leaf) {
                    $meta = Get-Content -LiteralPath $metaFile -Raw | ConvertFrom-Json
                    if ($meta.buildNumber -and [int]$meta.buildNumber -gt $maxBuild) {
                        $maxBuild = [int]$meta.buildNumber
                    }
                }
            }
        }
    }
    $gitTags = & git -C $GitRoot tag -l 'v*' 2>$null
    if ($LASTEXITCODE -eq 0 -and $gitTags) {
        foreach ($tag in $gitTags) {
            if ($tag -match '^v\d+\.\d+\.\d+\+(\d+)$') {
                $tagBuild = [int]$Matches[1]
                if ($tagBuild -gt $maxBuild) { $maxBuild = $tagBuild }
            }
        }
    }
    return ($maxBuild + 1)
}

function Verify-TrackXStreamDirectory([string]$StreamRoot, [string]$StreamName) {
    $archiveRoot = Join-Path $StreamRoot 'archive'
    $index = @{}
    if (Test-Path -LiteralPath $archiveRoot -PathType Container) {
        foreach ($metaFile in Get-ChildItem -LiteralPath $archiveRoot -Filter metadata.json -File -Recurse) {
            $folder = $metaFile.DirectoryName
            $catalog = Get-Content -LiteralPath $metaFile.FullName -Raw | ConvertFrom-Json
            if ($catalog.releaseStream -and $catalog.releaseStream -ne $StreamName) {
                throw "Metadata stream mismatch in $($metaFile.FullName)."
            }
            $expectedSums = ($catalog.artifacts | Sort-Object path | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n"
            $sumsPath = Join-Path $folder 'SHA256SUMS.txt'
            $actualSums = (Get-Content -LiteralPath $sumsPath) -join "`n"
            if ($expectedSums -cne $actualSums) {
                throw "SHA256SUMS.txt disagrees with metadata.json in $folder."
            }
            $verFolder = Split-Path -Leaf $folder
            foreach ($entry in $catalog.artifacts) {
                Assert-TrackXStreamEntry $folder $entry
                $index["archive/$verFolder/$($entry.path)"] = $entry
            }
        }
    }
    $latestPath = Join-Path $StreamRoot 'latest/manifest.json'
    if (Test-Path -LiteralPath $latestPath -PathType Leaf) {
        $manifest = Get-Content -LiteralPath $latestPath -Raw | ConvertFrom-Json
        if ($manifest.configurations) {
            foreach ($prop in $manifest.configurations.PSObject.Properties) {
                $target = $index[$prop.Value.path]
                if (!$target -or $target.sha256 -ne $prop.Value.sha256) {
                    throw "Latest manifest pointer '$($prop.Name)' in $StreamName is invalid."
                }
                if ($target.verification -ne 'artifact-checks-passed') {
                    throw "Latest manifest pointer '$($prop.Name)' in $StreamName failed verification."
                }
            }
        }
    }
    return $index.Count
}

function Assert-TrackXLegacyEntry([string]$VersionFolder, $Entry) {
    if ($Entry.path -notmatch '^android/(debug|emulator|unsigned|signed)/trackx-[0-9A-Za-z._+-]+\.apk$') {
        throw "Invalid legacy archive path $($Entry.path)."
    }
    $full = Join-Path $VersionFolder $Entry.path
    if (!(Test-Path -LiteralPath $full -PathType Leaf) -or
        (Get-Item -LiteralPath $full).Length -ne $Entry.sizeBytes -or
        (Get-FileHash -LiteralPath $full).Hash.ToLowerInvariant() -ne [string]$Entry.sha256) {
        throw "Missing or damaged legacy archive entry $($Entry.path)."
    }
}

function Verify-TrackXLegacyArchive([string]$ReleasesRoot) {
    $archive = Join-Path $ReleasesRoot 'archive'
    $latest = Join-Path $ReleasesRoot 'latest/manifest.json'
    $index = @{}
    if (Test-Path -LiteralPath $archive -PathType Container) {
        foreach ($metadata in Get-ChildItem -LiteralPath $archive -Filter metadata.json -File -Recurse) {
            $catalog = Get-Content -LiteralPath $metadata.FullName -Raw | ConvertFrom-Json
            $expected = ($catalog.artifacts | Sort-Object path | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n"
            $actual = (Get-Content -LiteralPath (Join-Path $metadata.DirectoryName 'SHA256SUMS.txt')) -join "`n"
            if ($expected -cne $actual) { throw "SHA256SUMS.txt and metadata.json disagree in $($metadata.DirectoryName)." }
            foreach ($item in $catalog.artifacts) {
                Assert-TrackXLegacyEntry $metadata.DirectoryName $item
                $index["archive/$($metadata.Directory.Name)/$($item.path)"] = $item
            }
        }
    }
    if ($index.Count -gt 0 -and (Test-Path -LiteralPath $latest -PathType Leaf)) {
        foreach ($channel in (Get-Content -LiteralPath $latest -Raw | ConvertFrom-Json).configurations.PSObject.Properties) {
            $pointer = $channel.Value
            $entry = $index[$pointer.path]
            if (!$entry -or $entry.sha256 -cne $pointer.sha256 -or
                $entry.signing -cne $pointer.signing -or
                $entry.verification -ne 'artifact-checks-passed' -or
                $entry.verification -cne $pointer.verification -or
                $entry.productionReady -ne $false -or $pointer.productionReady -ne $false) {
                throw "Legacy latest pointer mismatch for $($channel.Name)."
            }
        }
    }
    return $index.Count
}

function Verify-TrackXAllReleases([string]$ReleasesRoot) {
    $legacyCount = Verify-TrackXLegacyArchive $ReleasesRoot
    $testingCount = Verify-TrackXStreamDirectory (Join-Path $ReleasesRoot 'testing') 'testing'
    $productionCount = Verify-TrackXProductionDirectory (Join-Path $ReleasesRoot 'production')
    return [pscustomobject]@{
        LegacyCount = $legacyCount
        TestingCount = $testingCount
        ProductionCount = $productionCount
    }
}
