[CmdletBinding(DefaultParameterSetName = 'Production')]
param(
    [Parameter(ParameterSetName = 'Production')][string]$Version,
    [Parameter(ParameterSetName = 'Production')][switch]$Yes,
    [Parameter(ParameterSetName = 'Production')][switch]$UnsignedVerification,
    [Parameter(ParameterSetName = 'Production')]
    [ValidateSet('both', 'github', 'play')][string]$Distribution = 'both',
    [Parameter(ParameterSetName = 'Testing')]
    [ValidateSet('mock', 'emulator', 'staging')][string]$Environment,
    [Parameter(ParameterSetName = 'Testing')][switch]$Usb,
    [Parameter(ParameterSetName = 'Testing')][switch]$Unsigned,
    [Parameter(ParameterSetName = 'Testing')][switch]$BumpBuild,
    [Parameter(ParameterSetName = 'Testing')][string]$VersionOverride,
    [string]$ClientOptions,
    [switch]$Verify,
    [string]$ReleaseDirectory,
    [string]$Flutter = 'flutter',
    [string]$AndroidSdk
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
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
    Initialize-TrackXJavaHome $script:root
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
        $packaged = @($zip.Entries | Where-Object FullName -Match '^lib/[^/]+/[^/]+\.so$' | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique)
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
        minimumSdk = [int]([regex]::Match($badging.Text, "(?m)^sdkVersion:'(\d+)'").Groups[1].Value)
        buildNumber = $identity.Groups[2].Value
        version = $identity.Groups[3].Value
        architectures = @($abis)
        packagedFlutterAbis = @($native)
        packagedNativeAbis = @($packaged)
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
    $globalCmd = Get-Command 'flutter' -ErrorAction SilentlyContinue
    if ($globalCmd) { return $globalCmd.Source }
    $localBat = Join-Path $RepoRoot '.trackx-tooling/flutter/bin/flutter.bat'
    if ($env:OS -eq 'Windows_NT' -and (Test-Path -LiteralPath $localBat -PathType Leaf)) {
        return $localBat
    }
    $localSh = Join-Path $RepoRoot '.trackx-tooling/flutter/bin/flutter'
    if ($env:OS -ne 'Windows_NT' -and (Test-Path -LiteralPath $localSh -PathType Leaf)) {
        return $localSh
    }
    throw 'Flutter SDK executable was not found on PATH or in .trackx-tooling/flutter.'
}

function Test-TrackXZip16KbElfAlignment([string]$ArchivePath, [string]$EntryPattern) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    $checked = 0
    try {
        $entries = @($zip.Entries | Where-Object { $_.FullName -match $EntryPattern })
        if ($entries.Count -eq 0) {
            throw "No shared libraries matched '$EntryPattern' in '$ArchivePath'."
        }
        foreach ($entry in $entries) {
            $stream = $entry.Open()
            $ms = New-Object IO.MemoryStream
            try {
                $stream.CopyTo($ms)
                $bytes = $ms.ToArray()
            } finally {
                $stream.Dispose()
                $ms.Dispose()
            }
            if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x7f -or $bytes[1] -ne 0x45 -or $bytes[2] -ne 0x4c -or $bytes[3] -ne 0x46) {
                throw "Native library '$($entry.FullName)' in '$ArchivePath' is not a valid ELF binary."
            }
            if ($bytes[4] -ne 2 -or $bytes[5] -ne 1) {
                throw "Native library '$($entry.FullName)' in '$ArchivePath' must be little-endian ELF64."
            }
            $phoff = [BitConverter]::ToUInt64($bytes, 32)
            $phentsize = [BitConverter]::ToUInt16($bytes, 54)
            $phnum = [BitConverter]::ToUInt16($bytes, 56)
            if ($phentsize -lt 56 -or $phnum -eq 0 -or ($phoff + [uint64]$phentsize * [uint64]$phnum) -gt [uint64]$bytes.Length) {
                throw "Native library '$($entry.FullName)' has corrupt ELF program headers."
            }
            $loadCount = 0
            for ($i = 0; $i -lt $phnum; $i++) {
                $offset = [int]($phoff + [uint64]$i * [uint64]$phentsize)
                $pType = [BitConverter]::ToUInt32($bytes, $offset)
                if ($pType -eq 1) {
                    $loadCount++
                    $pAlign = [BitConverter]::ToUInt64($bytes, $offset + 48)
                    if ($pAlign -lt 16384 -or ($pAlign % 16384) -ne 0) {
                        throw "Native library '$($entry.FullName)' PT_LOAD alignment ($pAlign) is incompatible with Android 16 KB page size."
                    }
                }
            }
            if ($loadCount -eq 0) {
                throw "Native library '$($entry.FullName)' has no PT_LOAD segments."
            }
            $checked++
        }
    } finally {
        $zip.Dispose()
    }
    return $checked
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
    if ($Environment -eq 'staging' -and $projectId -eq 'trackx-23') {
        throw 'TrackX Testing cannot use the live Firebase project trackx-23.'
    }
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
    if ($meta.PSObject.Properties['bundleFile'] -and $meta.bundleFile) {
        $aabName = [string]$meta.bundleFile
        $aabFull = Join-Path $BuildFolder $aabName
        if (!(Test-Path -LiteralPath $aabFull -PathType Leaf) -or
            (Get-Item -LiteralPath $aabFull).Length -ne [long]$meta.bundleSizeBytes -or
            (Get-FileHash -LiteralPath $aabFull).Hash.ToLowerInvariant() -cne [string]$meta.bundleSha256) {
            throw "Production AAB integrity check failed for $aabFull."
        }
        $expectedSums = (@("$($meta.bundleSha256)  $aabName", "$($meta.sha256)  $apkName") | Sort-Object) -join "`n"
    } else {
        $expectedSums = "$($meta.sha256)  $apkName"
    }
    $actualSums = (((Get-Content -LiteralPath $sumsPath) -join "`n") -replace "`r`n", "`n").Trim()
    if ($expectedSums -cne $actualSums) {
        throw "SHA256SUMS.txt disagrees with metadata.json in $BuildFolder."
    }
    if ($meta.verification -cne 'artifact-checks-passed' -or $meta.signing -cne 'signed' -or $meta.productionReady -ne $true) {
        throw "Archived production build '$apkName' in $BuildFolder is not marked as a verified signed release."
    }
    if ($meta.emulatorNetworkConfig -or $meta.emulatorMarkersInAot -or $meta.mockImplementationPresent -or $meta.debuggable) {
        throw "Archived production build '$apkName' in $BuildFolder failed isolation flags."
    }
    $updatePath = Join-Path $BuildFolder 'trackx-update.json'
    if ($meta.PSObject.Properties['minimumSdk'] -or (Test-Path -LiteralPath $updatePath)) {
        $update = Get-Content -LiteralPath $updatePath -Raw | ConvertFrom-Json
        if ($update.schemaVersion -ne 1 -or $update.releaseStream -cne 'production' -or
            $update.minimumSdk -lt 1 -or $update.workingTreeClean -isnot [bool]) {
            throw "Invalid public update manifest at '$updatePath'."
        }
        foreach ($field in @('applicationId', 'version', 'buildNumber', 'gitCommit',
                'workingTreeClean', 'artifactFile', 'minimumSdk', 'certificateSha256', 'sizeBytes', 'sha256')) {
            if ($update.$field -cne $meta.$field) {
                throw "The public update manifest disagrees with archive metadata for '$field'."
            }
        }
        if (($update.architectures -join ',') -cne ($meta.architectures -join ',')) {
            throw "The public update manifest disagrees with the archived APK architectures."
        }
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
    $floorPath = Join-Path $GitRoot 'releases/production-build-floor.json'
    $floor = Get-Content -LiteralPath $floorPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ($floor.applicationId -cne 'com.srishanth.trackx' -or
        $floor.version -notmatch '^\d+\.\d+\.\d+$' -or $floor.apkSha256 -cnotmatch '^[0-9a-f]{64}$' -or
        $floor.certificateSha256 -cnotmatch '^[0-9a-f]{64}$' -or
        ($floor.buildNumber -isnot [int] -and $floor.buildNumber -isnot [long]) -or
        $floor.buildNumber -lt 1 -or $floor.buildNumber -ge [int]::MaxValue) {
        throw "The verified Production build floor in '$floorPath' is invalid."
    }
    $maxBuild = [int]$floor.buildNumber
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

function Get-LatestTrackXProductionVersion([string]$ProductionRoot, [string]$GitRoot) {
    $semverPattern = '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$'
    $bestVersion = $null
    $bestBuild = -1

    $latestPath = Join-Path $ProductionRoot 'latest.json'
    if (Test-Path -LiteralPath $latestPath -PathType Leaf) {
        try {
            $latest = Get-Content -LiteralPath $latestPath -Raw | ConvertFrom-Json
            if ($latest.version -cmatch $semverPattern) {
                $latestBuild = if ($latest.buildNumber) { [int]$latest.buildNumber } else { 0 }
                if ($latestBuild -gt $bestBuild) {
                    $bestBuild = $latestBuild
                    $bestVersion = [string]$latest.version
                }
            }
        } catch {}
    }

    if (Test-Path -LiteralPath $ProductionRoot -PathType Container) {
        foreach ($verDir in Get-ChildItem -LiteralPath $ProductionRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -cmatch '^v((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*))$' }) {
            $folderVer = $Matches[1]
            foreach ($buildDir in Get-ChildItem -LiteralPath $verDir.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^build-(\d+)$' }) {
                $dirNum = [int]$Matches[1]
                $candVer = $folderVer
                $candBuild = $dirNum
                $metaFile = Join-Path $buildDir.FullName 'metadata.json'
                if (Test-Path -LiteralPath $metaFile -PathType Leaf) {
                    try {
                        $meta = Get-Content -LiteralPath $metaFile -Raw | ConvertFrom-Json
                        if ($meta.version -cmatch $semverPattern) { $candVer = [string]$meta.version }
                        if ($meta.buildNumber -and [int]$meta.buildNumber -gt $candBuild) { $candBuild = [int]$meta.buildNumber }
                    } catch {}
                }
                if ($candBuild -gt $bestBuild -or ($candBuild -eq $bestBuild -and (!$bestVersion -or [version]$candVer -gt [version]$bestVersion))) {
                    $bestBuild = $candBuild
                    $bestVersion = $candVer
                }
            }
        }
    }

    if (!$bestVersion) {
        $gitTags = & git -C $GitRoot tag -l 'v*' 2>$null
        if ($LASTEXITCODE -eq 0 -and $gitTags) {
            foreach ($tag in $gitTags) {
                if ($tag -cmatch '^v((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*))(?:\+(\d+))?$') {
                    $tagVer = $Matches[1]
                    $tagBuild = if ($Matches[2]) { [int]$Matches[2] } else { 0 }
                    if ($tagBuild -gt $bestBuild -or ($tagBuild -eq $bestBuild -and (!$bestVersion -or [version]$tagVer -gt [version]$bestVersion))) {
                        $bestBuild = $tagBuild
                        $bestVersion = $tagVer
                    }
                }
            }
        }
    }

    if (!$bestVersion) {
        $floorPath = Join-Path $GitRoot 'releases/production-build-floor.json'
        if (Test-Path -LiteralPath $floorPath -PathType Leaf) {
            try {
                $floor = Get-Content -LiteralPath $floorPath -Raw | ConvertFrom-Json
                if ($floor.version -cmatch $semverPattern) {
                    $bestVersion = [string]$floor.version
                }
            } catch {}
        }
    }

    if ($bestVersion) { return $bestVersion }
    return '0.1.0'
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

function Resolve-TrackXProductionClientOptions([string]$ExplicitPath, [string]$RepoRoot, [switch]$Interactive) {
    $candidates = @()
    if ($ExplicitPath) { $candidates += $ExplicitPath }
    if ($env:TRACKX_PRODUCTION_OPTIONS) { $candidates += $env:TRACKX_PRODUCTION_OPTIONS }
    foreach ($localName in @('.trackx-production.json', 'android/production-client-options.json')) {
        $localPath = Join-Path $RepoRoot $localName
        if (Test-Path -LiteralPath $localPath -PathType Leaf) {
            $candidates += $localPath
        }
    }

    $filePath = $null
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $filePath = $candidate
            break
        }
        if ($ExplicitPath -and $candidate -eq $ExplicitPath) {
            throw "Production client options file '$ExplicitPath' was not found."
        }
        if ($env:TRACKX_PRODUCTION_OPTIONS -and $candidate -eq $env:TRACKX_PRODUCTION_OPTIONS) {
            throw "TRACKX_PRODUCTION_OPTIONS path '$($env:TRACKX_PRODUCTION_OPTIONS)' was not found."
        }
    }

    if (!$filePath) {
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

        if ($Interactive) {
            $defaultPaths = @(
                (Join-Path $RepoRoot 'trackx-production.json'),
                (Join-Path (Split-Path -Parent $RepoRoot) 'trackx-production.json')
            )
            $filePath = $defaultPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
                Select-Object -First 1
            if (!$filePath) {
                $filePath = ([string](Read-Host 'Full path to trackx-production.json')).Trim().Trim('"')
            }
        }
    }

    if (!$filePath) {
        throw 'Missing production Firebase Android options. Supply -ClientOptions <path>, set TRACKX_PRODUCTION_OPTIONS, create an ignored .trackx-production.json or android/production-client-options.json, or set TRACKX_PRODUCTION_{PROJECT_ID,APP_ID,API_KEY,SENDER_ID}.'
    }
    $validatedPath = Validate-TrackXClientOptions $filePath 'production'
    return [pscustomobject]@{
        Mode = 'file'
        FilePath = $validatedPath
        Defines = @("--dart-define-from-file=$validatedPath")
    }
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

function Read-TrackXProductionSigning {
    $homeDirectory = [Environment]::GetFolderPath('UserProfile')
    $keystore = if ($homeDirectory) {
        Join-Path $homeDirectory 'TrackX Signing/trackx-production.p12'
    }
    $alias = 'trackx-production'
    if (!$keystore -or !(Test-Path -LiteralPath $keystore -PathType Leaf)) {
        $keystore = ([string](Read-Host 'Full path to the Production keystore')).Trim().Trim('"')
        if (!$keystore -or !(Test-Path -LiteralPath $keystore -PathType Leaf)) {
            throw 'Enter the path to the existing Production keystore.'
        }
        $alias = ([string](Read-Host 'Production key alias')).Trim()
        if (!$alias) { throw 'Enter the alias for the Production signing key.' }
    }
    $keystore = (Resolve-Path -LiteralPath $keystore).Path
    Write-Host "Signing keystore: $keystore"
    $storePassword = Read-Host 'Keystore password' -AsSecureString
    if (!$storePassword -or $storePassword.Length -eq 0) { throw 'Enter the keystore password.' }
    $keyPassword = if ([IO.Path]::GetExtension($keystore) -in @('.p12', '.pfx')) {
        $storePassword
    } else {
        Read-Host 'Key password' -AsSecureString
    }
    if (!$keyPassword -or $keyPassword.Length -eq 0) { throw 'Enter the signing key password.' }
    return [pscustomobject]@{
        Keystore = $keystore
        Alias = $alias
        StorePassword = $storePassword
        KeyPassword = $keyPassword
    }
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
        "3. Upload ``$ArtifactName``, ``SHA256SUMS.txt``, and ``trackx-update.json`` from the same clean build to GitHub Releases with these notes."
    )
    return ($notes -join "`n")
}

function Invoke-TrackXTestingBuild {
    Push-Location -LiteralPath $root
    $exitCode = 2
    try {
        if (!$Environment) {
            throw 'Select a Testing configuration with -Environment mock, emulator, or staging.'
        }

        if ($env:TRACKX_ENV -eq 'production' -or $env:TRACKX_STREAM -eq 'production') {
            throw 'Testing builds cannot run with production environment overrides set.'
        }

        $streamRoot = if ($ReleaseDirectory) {
            Join-Path ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReleaseDirectory)) 'testing'
        } else {
            Join-Path $root 'releases/testing'
        }
        $repoVersionRoot = Join-Path $root 'releases/testing'

        if ($Verify) {
            $exitCode = 3
            $count = Verify-TrackXStreamDirectory $streamRoot 'testing'
            Write-Host "Verified $count archived Testing APKs and latest pointers."
            $exitCode = 0
            exit 0
        }

        if ($Environment -ne 'emulator' -and $Usb) {
            throw '-Usb is valid only with -Environment emulator.'
        }
        $isReleaseMode = ($Environment -eq 'staging')
        $signed = $isReleaseMode -and !$Unsigned
        if ($signed -and (!$ClientOptions -or $env:TRACKX_SIGN_RELEASE -ne 'true')) {
            throw 'Signed staging builds require -ClientOptions and TRACKX_SIGN_RELEASE=true with signing credentials, or pass -Unsigned.'
        }
        if (!$signed -and $ClientOptions) {
            throw '-ClientOptions is only used for signed staging builds.'
        }

        $resolvedFlutter = Resolve-TrackXFlutter $Flutter $root
        $tools = Resolve-TrackXAndroidTools $AndroidSdk
        $versionInfo = Read-TrackXStreamVersion -StreamRoot $(if ($ReleaseDirectory) { $repoVersionRoot } else { $streamRoot }) -BumpBuild:$BumpBuild -VersionOverride $VersionOverride -ReadOnly:([bool]$ReleaseDirectory)

        $gitBranch = (& git rev-parse --abbrev-ref HEAD 2>$null).Trim()
        $gitCommit = (& git rev-parse HEAD 2>$null).Trim()
        $dirty = & git status --porcelain -- @('lib', 'android', 'assets', 'pubspec.yaml', 'pubspec.lock', '.metadata') 2>$null
        if ($dirty) { $gitCommit = $null }

        $mode = if ($isReleaseMode) { 'release' } else { 'debug' }
        $configKey = if ($Environment -eq 'emulator' -and $Usb) {
            'emulator-usb'
        } elseif ($Environment -eq 'staging' -and $Unsigned) {
            'staging-unsigned'
        } else {
            $Environment
        }
        $transport = switch ($configKey) {
            'emulator' { 'android-emulator-host' }
            'emulator-usb' { 'adb-reverse-loopback' }
            default { $null }
        }

        $arguments = @(
            'build', 'apk', '--flavor', 'dev', "--$mode",
            '--build-name', $versionInfo.Version,
            '--build-number', $versionInfo.BuildNumber.ToString(),
            '--dart-define=TRACKX_STREAM=testing',
            "--dart-define=TRACKX_ENV=$Environment"
        )
        if (!$isReleaseMode) {
            $arguments += '--no-pub'
        } else {
            $arguments += @('--target-platform', 'android-arm64')
        }
        if ($Environment -eq 'emulator') {
            if ($Usb) {
                $arguments += @('--target-platform', 'android-arm64', '--dart-define=TRACKX_EMULATOR_USB=true')
            } else {
                $arguments += @('--target-platform', 'android-x64')
            }
        }
        $clientConfigured = $false
        if ($signed) {
            $resolvedOptions = Validate-TrackXClientOptions $ClientOptions 'staging'
            $arguments += "--dart-define-from-file=$resolvedOptions"
            $clientConfigured = $true
        }

        $prevSigning = $env:TRACKX_SIGN_RELEASE
        $prevDebug = $env:DEBUG
        if (!$signed) { $env:TRACKX_SIGN_RELEASE = 'false' }
        if ($tools.WindowsHost) { $env:DEBUG = $null }

        $started = [DateTime]::UtcNow
        $exitCode = 4
        try {
            & $resolvedFlutter @arguments
            if ($LASTEXITCODE -ne 0) { throw "Flutter Testing build failed with exit code $LASTEXITCODE." }
        } finally {
            $env:TRACKX_SIGN_RELEASE = $prevSigning
            $env:DEBUG = $prevDebug
        }
        $finished = [DateTime]::UtcNow.ToString('o')

        $exitCode = 3
        $apkPath = "build/app/outputs/flutter-apk/app-dev-$mode.apk"
        $file = Get-Item -LiteralPath $apkPath
        if ($file.LastWriteTimeUtc -lt $started.AddSeconds(-2)) {
            throw "Flutter did not produce a fresh APK at $apkPath."
        }

        $info = Inspect-TrackXApk $file $tools
        if ($info.applicationId -cne 'com.srishanth.trackx.testing') {
            throw "Testing APK applicationId '$($info.applicationId)' must be 'com.srishanth.trackx.testing'."
        }
        if ($info.appLabel -cne 'TrackX Testing') {
            throw "Testing APK label '$($info.appLabel)' must be 'TrackX Testing'."
        }
        if ($info.version -cne $versionInfo.Version -or [int]$info.buildNumber -ne $versionInfo.BuildNumber) {
            throw "Testing APK version '$($info.version)+$($info.buildNumber)' differs from '$($versionInfo.Version)+$($versionInfo.BuildNumber)'."
        }
        $expectedDebug = !$isReleaseMode
        $expectedSign = if ($expectedDebug) { 'debug-signed' } elseif ($signed) { 'signed' } else { 'unsigned' }
        if ($info.debuggable -ne $expectedDebug -or $info.signing -ne $expectedSign) {
            throw "Testing APK debug/signing state ($($info.debuggable)/$($info.signing)) mismatches $configKey."
        }
        if ($isReleaseMode -and ($info.emulatorNetworkConfig -or $info.emulatorMarkersInAot -or $info.mockImplementationPresent)) {
            throw 'Staging release APK contains debug network config, emulator markers, or mock implementation.'
        }

        Save-TrackXStreamArtifact -StreamRoot $streamRoot -StreamName 'testing' -ConfigKey $configKey -SubFolder $Environment `
            -FirebaseEnvironment $Environment -Transport $transport -ClientConfigured $clientConfigured `
            -ApkFile $file -Info $info -GitBranch $gitBranch -GitCommit $gitCommit -FinishedUtc $finished `
            -UpdateSharedCatalog:(!$ReleaseDirectory)

        $exitCode = 0
        exit 0
    } catch {
        [Console]::Error.WriteLine("TrackX Testing build: $($_.Exception.Message)")
        exit $exitCode
    } finally {
        Pop-Location
    }
}

if ($PSCmdlet.ParameterSetName -eq 'Testing') {
    Invoke-TrackXTestingBuild
}

Push-Location -LiteralPath $root
$exitCode = 2
$buildLock = $null
$archiveLock = $null
$interactiveSigning = $null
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
        throw 'Clear TRACKX_STREAM/TRACKX_ENV testing overrides for Production, or select a Testing configuration with -Environment.'
    }

    Write-Host '========================================'
    Write-Host '         TrackX Production Build'
    Write-Host '========================================'
    Write-Host ''

    $defaultVersion = Get-LatestTrackXProductionVersion -ProductionRoot $productionRoot -GitRoot $root
    if (!$Version) {
        [Console]::Write("Enter application version [$defaultVersion]: ")
        $entered = [Console]::ReadLine()
        $Version = if ([string]::IsNullOrWhiteSpace($entered)) { $defaultVersion } else { $entered.Trim() }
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
    if ($Environment -eq 'production' -and !$UnsignedVerification -and !$workingTreeClean) {
        throw "Production release builds require a clean Git working tree (found $($porcelain.Count) uncommitted paths). Existing TrackX builds reject trackx-update.json when workingTreeClean is false. Commit or stash your changes first."
    }

    $clientDefines = @()
    $clientConfigured = $false
    $interactiveRelease = !$Yes -and !$UnsignedVerification
    if (!$UnsignedVerification) {
        $resolvedOptions = Resolve-TrackXProductionClientOptions $ClientOptions $root -Interactive:$interactiveRelease
        if ($resolvedOptions.FilePath) { Write-Host "Firebase configuration: $($resolvedOptions.FilePath)" }
        $clientDefines = $resolvedOptions.Defines
        $clientConfigured = $true
    } elseif ($ClientOptions) {
        throw '-ClientOptions is not combined with -UnsignedVerification.'
    }

    Write-Host '[2/5] Checking production signing...'
    if ($interactiveRelease -and !$env:TRACKX_SIGN_RELEASE -and
        !(Test-Path -LiteralPath (Join-Path $root 'android/key.properties') -PathType Leaf)) {
        $interactiveSigning = Read-TrackXProductionSigning
    } elseif (!$UnsignedVerification) {
        $null = Assert-TrackXProductionSigning $root
    }

    Write-Host '[3/5] Building production APK...'
    $buildDir = Join-Path $root 'build'
    New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
    $buildLock = [IO.File]::Open((Join-Path $buildDir '.trackx-build.lock'), 'OpenOrCreate', 'ReadWrite', 'None')

    $debugInfoRoot = Join-Path $buildDir "debug-info/v$Version-b$buildNumber"
    New-Item -ItemType Directory -Force -Path $debugInfoRoot | Out-Null
    $apkDebugInfoDir = Join-Path $debugInfoRoot 'apk'
    $aabDebugInfoDir = Join-Path $debugInfoRoot 'aab'
    New-Item -ItemType Directory -Force -Path $apkDebugInfoDir, $aabDebugInfoDir | Out-Null

    $baseProductionArgs = @(
        '--flavor', 'production', '--release',
        '--target-platform', 'android-arm64',
        '--obfuscate',
        '--build-name', $Version,
        '--build-number', $buildNumber.ToString(),
        '--dart-define=TRACKX_STREAM=production',
        '--dart-define=TRACKX_ENV=production'
    ) + $clientDefines
    $apkArguments = @('build', 'apk') + $baseProductionArgs + @(
        '--dart-define=TRACKX_DISTRIBUTION=github',
        "--split-debug-info=$apkDebugInfoDir"
    )
    $buildPlayBundle = ($Distribution -in @('both', 'play'))
    $aabArguments = @('build', 'appbundle') + $baseProductionArgs + @(
        '--dart-define=TRACKX_DISTRIBUTION=play',
        "--split-debug-info=$aabDebugInfoDir"
    )

    $buildEnvironment = @{}
    $previousEnvironment = @{}
    $localPubCache = Join-Path $root '.pub-cache'
    if (!$env:PUB_CACHE -and (Test-Path -LiteralPath $localPubCache -PathType Container)) {
        $buildEnvironment.PUB_CACHE = $localPubCache
    }
    if ($UnsignedVerification) { $buildEnvironment.TRACKX_SIGN_RELEASE = 'false' }
    if ($tools.WindowsHost) { $buildEnvironment.DEBUG = $null }

    $preApkPath = Join-Path $root 'build/app/outputs/flutter-apk/app-production-release.apk'
    $preAabPath = Join-Path $root 'build/app/outputs/bundle/productionRelease/app-production-release.aab'
    Remove-Item -LiteralPath $preApkPath -Force -ErrorAction SilentlyContinue
    if ($buildPlayBundle) {
        Remove-Item -LiteralPath $preAabPath -Force -ErrorAction SilentlyContinue
    }

    $started = [DateTime]::UtcNow
    $exitCode = 4
    try {
        if ($interactiveSigning) {
            $buildEnvironment.TRACKX_SIGN_RELEASE = 'true'
            $buildEnvironment.TRACKX_KEYSTORE_FILE = $interactiveSigning.Keystore
            $buildEnvironment.TRACKX_KEY_ALIAS = $interactiveSigning.Alias
            $buildEnvironment.TRACKX_KEYSTORE_PASSWORD = [Net.NetworkCredential]::new('', $interactiveSigning.StorePassword).Password
            $buildEnvironment.TRACKX_KEY_PASSWORD = [Net.NetworkCredential]::new('', $interactiveSigning.KeyPassword).Password
        }
        foreach ($name in $buildEnvironment.Keys) {
            $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            [Environment]::SetEnvironmentVariable($name, $buildEnvironment[$name], 'Process')
        }
        # Windows PowerShell can convert native stderr warnings into terminating
        # errors when output is captured. Flutter's exit code determines success.
        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & $resolvedFlutter @apkArguments
            if ($LASTEXITCODE -ne 0) { throw "Flutter Production APK build failed with exit code $LASTEXITCODE." }
            if ($buildPlayBundle) {
                Write-Host '[3/5] Building Play Store production App Bundle (AAB)...'
                & $resolvedFlutter @aabArguments
                if ($LASTEXITCODE -ne 0) { throw "Flutter Production AAB build failed with exit code $LASTEXITCODE." }
            }
        } finally {
            $ErrorActionPreference = $previousPreference
        }
    } finally {
        foreach ($name in $previousEnvironment.Keys) {
            [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
        }
        $buildEnvironment.Clear()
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
    if (($info.architectures -join ',') -cne 'arm64-v8a' -or
        ($info.packagedFlutterAbis -join ',') -cne 'arm64-v8a' -or
        ($info.packagedNativeAbis -join ',') -cne 'arm64-v8a') {
        throw 'Production APK must package Flutter and native libraries for arm64-v8a only.'
    }
    if ($info.emulatorNetworkConfig -or $info.emulatorMarkersInAot -or $info.mockImplementationPresent) {
        throw 'Production APK isolation check failed: mock, testing, or emulator markers detected.'
    }
    $apkAlignedCount = Test-TrackXZip16KbElfAlignment $builtApk.FullName '^lib/arm64-v8a/[^/]+\.so$'

    $builtAab = $null
    $aabHash = $null
    $aabAlignedCount = 0
    if ($buildPlayBundle) {
        $builtAabPath = Join-Path $root 'build/app/outputs/bundle/productionRelease/app-production-release.aab'
        if (!(Test-Path -LiteralPath $builtAabPath -PathType Leaf)) {
            throw "Expected production AAB not found at $builtAabPath."
        }
        $builtAab = Get-Item -LiteralPath $builtAabPath
        if ($builtAab.LastWriteTimeUtc -lt $started.AddSeconds(-2)) {
            throw "Flutter did not produce a fresh AAB at $builtAabPath."
        }
        $aabZip = [IO.Compression.ZipFile]::OpenRead($builtAab.FullName)
        try {
            $aabAbis = @($aabZip.Entries | Where-Object FullName -Match '^base/lib/[^/]+/[^/]+\.so$' | ForEach-Object { $_.FullName.Split('/')[2] } | Sort-Object -Unique)
            if (($aabAbis -join ',') -cne 'arm64-v8a') {
                throw "Production AAB must package arm64-v8a only (found '$($aabAbis -join ',')')."
            }
            $aabAot = @($aabZip.Entries | Where-Object FullName -Match '^base/lib/arm64-v8a/libapp\.so$')
            if ($aabAot.Count -ne 1) { throw "Production AAB is missing base/lib/arm64-v8a/libapp.so." }
            $aabText = Get-TrackXZipText $aabAot[0]
            if ($aabText -match '10\.0\.2\.2|127\.0\.0\.1|TRACKX_EMULATOR_USB|demo-trackx|FIRESTORE_EMULATOR_HOST|FIREBASE_AUTH_EMULATOR_HOST') {
                throw 'Production AAB isolation check failed: emulator markers detected in AOT.'
            }
            if ($aabText -match 'trackx/mock-workspace|sample@example\.test|demo@example\.test|TrackX@1234|trackx-local-mock-v1|MockFaultController|MockWorkspace') {
                throw 'Production AAB isolation check failed: mock markers detected in AOT.'
            }
            if ($aabText -match 'github\.com/Srishanth-023/TrackX/releases') {
                throw 'Play Store AAB must not include off-Play GitHub APK update URLs.'
            }
            foreach ($dex in $aabZip.Entries | Where-Object FullName -Match '^base/dex/classes\d*\.dex$') {
                if ((Get-ZipTextSafe $dex) -match 'trackx/mock-workspace|trackx-local-mock-v1|MockWorkspaceStorage') {
                    throw 'Production AAB isolation check failed: mock classes detected in DEX.'
                }
            }
        } finally {
            $aabZip.Dispose()
        }
        $aabAlignedCount = Test-TrackXZip16KbElfAlignment $builtAab.FullName '^base/lib/arm64-v8a/[^/]+\.so$'
        $aabHash = (Get-FileHash -LiteralPath $builtAab.FullName).Hash.ToLowerInvariant()
    }

    if ($UnsignedVerification) {
        if ($info.signing -ne 'unsigned') {
            throw "Expected unsigned isolation check APK, found '$($info.signing)'."
        }
    } else {
        $signingBaseline = Get-Content -LiteralPath (Join-Path $root 'releases/production-build-floor.json') -Raw | ConvertFrom-Json
        if ($info.signing -cne 'signed' -or !$info.certificateSha256) {
            throw "Production release APK must be properly signed (found signing state '$($info.signing)'). Refusing to classify an unsigned or debug APK as a verified production release."
        }
        if ($info.certificateSha256 -cne $signingBaseline.certificateSha256) {
            throw 'The signing certificate does not match published TrackX APKs. Use the original Production keystore and alias.'
        }
        if ($info.minimumSdk -lt 1) { throw 'Cannot read the minimum Android SDK from the APK.' }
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

        $bundleArtifactName = $null
        $checksumLines = @("$sourceHash  $artifactName")
        if ($builtAab -and $aabHash) {
            $bundleArtifactName = "TrackX-v$Version.aab"
            $stagedAabPath = Join-Path $stagingBuildFolder $bundleArtifactName
            [IO.File]::Copy($builtAab.FullName, $stagedAabPath, $false)
            if ((Get-Item -LiteralPath $stagedAabPath).Length -ne $builtAab.Length -or
                (Get-FileHash -LiteralPath $stagedAabPath).Hash.ToLowerInvariant() -cne $aabHash) {
                throw "Archived AAB verification failed at $stagedAabPath."
            }
            $checksumLines += "$aabHash  $bundleArtifactName"
        }

        $stagedSymbolsDir = Join-Path $stagingBuildFolder 'debug-symbols'
        New-Item -ItemType Directory -Force -Path $stagedSymbolsDir | Out-Null
        if (Test-Path -LiteralPath $debugInfoRoot -PathType Container) {
            Copy-Item -LiteralPath (Join-Path $debugInfoRoot '*') -Destination $stagedSymbolsDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $r8Mapping = Join-Path $root 'build/app/outputs/mapping/productionRelease/mapping.txt'
        if (Test-Path -LiteralPath $r8Mapping -PathType Leaf) {
            Copy-Item -LiteralPath $r8Mapping -Destination (Join-Path $stagedSymbolsDir 'mapping.txt') -Force
        }

        Write-TrackXText (Join-Path $stagingBuildFolder 'SHA256SUMS.txt') (($checksumLines | Sort-Object) -join "`n")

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
            bundleFile = $bundleArtifactName
            bundleSizeBytes = $(if ($builtAab) { $builtAab.Length } else { $null })
            bundleSha256 = $aabHash
            applicationId = $info.applicationId
            appLabel = $info.appLabel
            firebaseEnvironment = 'production'
            firebaseClientConfigured = $clientConfigured
            minimumSdk = $info.minimumSdk
            architectures = @($info.architectures)
            debuggable = $false
            obfuscated = $true
            elf16KbAligned = $true
            elfLibrariesAligned = @($apkAlignedCount, $aabAlignedCount)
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

        $updateManifest = [ordered]@{
            schemaVersion = 1
            releaseStream = 'production'
            applicationId = $info.applicationId
            version = $Version
            buildNumber = $buildNumber
            gitCommit = $gitCommit
            workingTreeClean = $workingTreeClean
            artifactFile = $artifactName
            architectures = @($info.architectures)
            minimumSdk = $info.minimumSdk
            certificateSha256 = $info.certificateSha256
            sizeBytes = $builtApk.Length
            sha256 = $sourceHash
        }
        Write-TrackXText (Join-Path $stagingBuildFolder 'trackx-update.json') (ConvertTo-Json -Depth 5 -InputObject $updateManifest)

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
        updateManifestPath = "v$Version/build-$buildNumber/trackx-update.json"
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
    $displayUpdate = "releases/production/v$Version/build-$buildNumber/trackx-update.json"
    Write-Host ''
    Write-Host '========================================'
    Write-Host '          BUILD SUCCESSFUL'
    Write-Host '========================================'
    Write-Host ''
    Write-Host "Version  : $Version"
    Write-Host "Build    : $buildNumber"
    Write-Host "Artifact : $displayArtifact"
    Write-Host "Tag      : $suggestedTag"
    Write-Host "Update   : $displayUpdate"
    if (!$workingTreeClean) { Write-Host 'Rebuild from a clean reviewed commit before publishing the update.' }
    Write-Host 'Status   : Ready for release review'

    $exitCode = 0
    exit 0
} catch {
    [Console]::Error.WriteLine("TrackX Production Build Error: $($_.Exception.Message)")
    exit $exitCode
} finally {
    if ($interactiveSigning) {
        if (![object]::ReferenceEquals($interactiveSigning.StorePassword, $interactiveSigning.KeyPassword)) {
            $interactiveSigning.KeyPassword.Dispose()
        }
        $interactiveSigning.StorePassword.Dispose()
    }
    if ($archiveLock) { $archiveLock.Dispose() }
    if ($buildLock) { $buildLock.Dispose() }
    Pop-Location
}
