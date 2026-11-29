[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Build','Import','Verify')][string]$Action,
    [ValidateSet('mock','preview','emulator','emulator-usb','staging-unsigned','production-unsigned','staging','production')][string]$Configuration,
    [string[]]$Artifact,
    [ValidateSet('unknown','mock','preview','emulator','staging','production')][string]$FirebaseEnvironment = 'unknown',
    [string]$OriginCommit,
    [string]$ClientOptions,
    [string]$ReleaseDirectory,
    [string]$Flutter = 'flutter',
    [string]$AndroidSdk = $(if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT })
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$releases = if ($ReleaseDirectory) {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReleaseDirectory)
} else { Join-Path $root 'releases' }
$archive = Join-Path $releases 'archive'
$latest = Join-Path $releases 'latest/manifest.json'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$exitCode = 2
$buildLock = $null

function Read-Tool($tool, [string[]]$arguments) {
    $ErrorActionPreference = 'Continue'
    $output = & $tool @arguments 2>&1
    [pscustomobject]@{Code = $LASTEXITCODE; Text = ($output -join "`n")}
}

function Write-Text($path, $content) {
    $temp = "$path.$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::WriteAllText($temp, $content.TrimEnd() + "`n", $utf8)
    if ([IO.File]::Exists($path)) {
        $backup = "$temp.backup"
        [IO.File]::Replace($temp, $path, $backup)
        [IO.File]::Delete($backup)
    } else {
        [IO.File]::Move($temp, $path)
    }
}

function Verify-Entry($folder, $entry) {
    if ($entry.path -notmatch '^android/(debug|emulator|unsigned|signed)/trackx-[0-9A-Za-z._+-]+\.apk$') {
        throw "Invalid archive path $($entry.path)."
    }
    $path = Join-Path $folder $entry.path
    if (!(Test-Path -LiteralPath $path -PathType Leaf) -or
        (Get-Item -LiteralPath $path).Length -ne $entry.sizeBytes -or
        (Get-FileHash -LiteralPath $path).Hash -ne $entry.sha256) {
        throw "Missing or damaged archive entry $($entry.path)."
    }
}

function Get-ZipText($entry) {
    $stream = $entry.Open()
    $buffer = New-Object IO.MemoryStream
    try {
        $stream.CopyTo($buffer)
        return [Text.Encoding]::GetEncoding(28591).GetString($buffer.ToArray())
    } finally { $stream.Dispose(); $buffer.Dispose() }
}

function Inventory-Apk($file) {
    if ($file.Extension -ne '.apk') { throw 'The Android archive manager currently supports APKs.' }
    $badging = Read-Tool $aapt @('dump','badging',$file.FullName)
    $identity = [regex]::Match($badging.Text, "package: name='([^']+)' versionCode='(\d+)' versionName='(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)'")
    if ($badging.Code -ne 0 -or !$identity.Success) { throw "Cannot read Android version from $($file.Name)." }
    $manifest = Read-Tool $aapt @('dump','xmltree',$file.FullName,'AndroidManifest.xml')
    if ($manifest.Code -ne 0) { throw "Cannot read APK manifest for $($file.Name)." }
    $debug = $badging.Text -match '(?m)^application-debuggable'
    $emulatorConfig = $manifest.Text -match 'debug_network_security_config|android:networkSecurityConfig|android:usesCleartextTraffic.*(?:0xffffffff|true)'
    $emulatorMarkers = $false
    $mockImplementation = $false
    $verification = Read-Tool $signer @('verify','--print-certs',$file.FullName)
    $cert = [regex]::Match($verification.Text, 'certificate SHA-256 digest:\s*([a-fA-F0-9]{64})')
    $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
    try {
        $native = @($zip.Entries | Where-Object FullName -Match '^lib/[^/]+/libflutter\.so$' | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique)
        $aot = @($zip.Entries | Where-Object FullName -Match '^lib/[^/]+/libapp\.so$')
        $abis = if ($aot.Count) { @($aot | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique) } else { $native }
        if (!$abis) { throw "Flutter ABI unavailable for $($file.Name)." }
        if ($verification.Code -eq 0 -and $cert.Success) {
            $signing = if ($verification.Text -match 'CN=Android Debug(?:\s|,|$)') { 'debug-signed' } else { 'signed' }
        } elseif ($verification.Text -match 'Missing META-INF/MANIFEST\.MF|No signatures' -and
                  !($zip.Entries | Where-Object FullName -Match '^META-INF/.*\.(RSA|DSA|EC|SF)$')) {
            $signing = 'unsigned'
        } else { throw "APK signature is invalid or unverifiable for $($file.Name)." }
        if ($debug -and $signing -ne 'debug-signed') { throw 'Expected a debug certificate.' }
        if (!$debug) {
            if (!$aot.Count) { throw 'Release APK is missing Flutter AOT code.' }
            foreach ($library in $aot) {
                $binaryText = Get-ZipText $library
                if ($binaryText -match '10\.0\.2\.2|127\.0\.0\.1|TRACKX_EMULATOR_USB|demo-trackx|FIRESTORE_EMULATOR_HOST|FIREBASE_AUTH_EMULATOR_HOST') {
                    $emulatorMarkers = $true
                }
                if ($binaryText -match 'trackx/mock-workspace|sample@example\.test') { $mockImplementation = $true }
            }
            foreach ($dex in $zip.Entries | Where-Object FullName -Match '^classes\d*\.dex$') {
                if ((Get-ZipText $dex) -match 'trackx/mock-workspace|trackx-local-mock-v1') {
                    $mockImplementation = $true
                }
            }
        }
    } finally { $zip.Dispose() }
    [pscustomobject]@{
        applicationId = $identity.Groups[1].Value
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

function Save-Apk($file, $info, $commit, $finishedUtc, $clientConfigured) {
    $version = "v$($info.version)+$($info.buildNumber)"
    $folder = Join-Path $archive $version
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $metadata = Join-Path $folder 'metadata.json'
    $items = @()
    if (Test-Path -LiteralPath $metadata) {
        $items = @((Get-Content -LiteralPath $metadata -Raw | ConvertFrom-Json).artifacts)
        foreach ($item in $items) { Verify-Entry $folder $item }
    }
    $hash = (Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant()
    $source = $file.Name
    if ($file.FullName.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        $source = $file.FullName.Substring($root.Length + 1).Replace('\','/')
    }
    $item = $items | Where-Object sha256 -EQ $hash | Select-Object -First 1
    if ($item) {
        if ($item.sources -notcontains $source) { $item.sources = @($item.sources) + $source }
    } else {
        $kind = if ($info.debuggable) {
            if ($FirebaseEnvironment -eq 'emulator') { 'emulator' } else { 'debug' }
        } elseif ($info.signing -eq 'unsigned') { 'unsigned' } else { 'signed' }
        $abi = $info.architectures -join '-'
        $relative = "android/$kind/trackx-$version-$abi-$kind-$($hash.Substring(0,12)).apk"
        $destination = Join-Path $folder $relative
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        if (!(Test-Path -LiteralPath $destination)) {
            $temp = "$destination.$([guid]::NewGuid().ToString('N')).tmp"
            try {
                [IO.File]::Copy($file.FullName, $temp, $false)
                if ((Get-FileHash -LiteralPath $temp).Hash -ne $hash) { throw 'APK changed during archival.' }
                [IO.File]::Move($temp, $destination)
            } finally { [IO.File]::Delete($temp) }
        }
        $verification = if (!$info.debuggable -and ($info.emulatorNetworkConfig -or $info.emulatorMarkersInAot -or
            $info.mockImplementationPresent -or $info.signing -eq 'debug-signed')) {
            'release-isolation-failed'
        } else { 'artifact-checks-passed' }
        $item = [pscustomobject]@{
            path = $relative; applicationId = $info.applicationId
            architectures = @($info.architectures); packagedFlutterAbis = @($info.packagedFlutterAbis)
            sizeBytes = $file.Length; sha256 = $hash; buildTimestampUtc = $finishedUtc
            sourceFileModifiedUtc = $file.LastWriteTimeUtc.ToString('o')
            sourceCommit = $(if ($commit) { $commit } else { $null })
            firebaseEnvironment = $FirebaseEnvironment; firebaseClientConfigured = $clientConfigured
            firebaseProject = $(if ($Action -eq 'Build' -and $FirebaseEnvironment -eq 'emulator') { 'demo-trackx' } else { $null })
            firebaseTransport = $(if ($Action -eq 'Build') {
                switch ($Configuration) {
                    'emulator' { 'android-emulator-host' }
                    'emulator-usb' { 'adb-reverse-loopback' }
                }
            } else { $null })
            debuggable = $info.debuggable; emulatorNetworkConfig = $info.emulatorNetworkConfig
            emulatorMarkersInAot = $info.emulatorMarkersInAot
            mockImplementationPresent = $info.mockImplementationPresent
            signing = $info.signing; certificateSha256 = $info.certificateSha256
            verification = $verification; productionReady = $false; sources = @($source)
        }
        Verify-Entry $folder $item
        $items += $item
    }
    $catalog = [ordered]@{schemaVersion = 1; version = $info.version; buildNumber = $info.buildNumber; artifacts = $items}
    Write-Text $metadata (ConvertTo-Json -Depth 8 -InputObject $catalog)
    Write-Text (Join-Path $folder 'SHA256SUMS.txt') (($items | Sort-Object path | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n")
    if (!$ReleaseDirectory) {
        $notesDirectory = Join-Path $root "docs/release-notes/$version"
        $notes = Join-Path $notesDirectory 'RELEASE_NOTES.md'
        if (!(Test-Path -LiteralPath $notes)) {
            New-Item -ItemType Directory -Force -Path $notesDirectory | Out-Null
            Write-Text $notes "# TrackX $version`n`nSee the [artifact catalog](../../../releases/archive/$version/metadata.json) for provenance and the [release runbook](../../RELEASE.md) for distribution gates."
        }
    }
    if ($Action -eq 'Build') {
        $channels = [ordered]@{}
        if (Test-Path -LiteralPath $latest) {
            foreach ($channel in (Get-Content -LiteralPath $latest -Raw | ConvertFrom-Json).configurations.PSObject.Properties) {
                $channels[$channel.Name] = $channel.Value
            }
        }
        $channels[$Configuration] = [ordered]@{
            path = "archive/$version/$($item.path)"; sha256 = $hash
            signing = $info.signing; verification = $item.verification; productionReady = $false
        }
        Write-Text $latest (ConvertTo-Json -Depth 8 -InputObject ([ordered]@{schemaVersion = 1; configurations = $channels}))
    }
    Write-Host "Verified $version/$($item.path)"
}

function Verify-Archive {
    $index = @{}
    foreach ($metadata in Get-ChildItem -LiteralPath $archive -Filter metadata.json -File -Recurse) {
        $catalog = Get-Content -LiteralPath $metadata.FullName -Raw | ConvertFrom-Json
        $expected = ($catalog.artifacts | Sort-Object path | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n"
        $actual = (Get-Content -LiteralPath (Join-Path $metadata.DirectoryName 'SHA256SUMS.txt')) -join "`n"
        if ($expected -cne $actual) { throw 'SHA256SUMS.txt and metadata.json disagree.' }
        foreach ($item in $catalog.artifacts) {
            Verify-Entry $metadata.DirectoryName $item
            $index["archive/$($metadata.Directory.Name)/$($item.path)"] = $item
        }
    }
    if (!$index.Count) { throw 'The local archive is empty.' }
    if (Test-Path -LiteralPath $latest) {
        foreach ($channel in (Get-Content -LiteralPath $latest -Raw | ConvertFrom-Json).configurations.PSObject.Properties) {
            $pointer = $channel.Value
            $entry = $index[$pointer.path]
            if (!$entry -or $entry.sha256 -cne $pointer.sha256 -or
                $entry.signing -cne $pointer.signing -or
                $entry.verification -ne 'artifact-checks-passed' -or
                $entry.verification -cne $pointer.verification -or
                $entry.productionReady -ne $false -or $pointer.productionReady -ne $false) {
                throw "Latest pointer mismatch for $($channel.Name)."
            }
        }
    }
    Write-Host "Verified $($index.Count) archived APKs and all latest pointers."
}

Push-Location $root
try {
    if ($Action -eq 'Build') {
        $buildDirectory = Join-Path $root 'build'
        New-Item -ItemType Directory -Force -Path $buildDirectory | Out-Null
        $buildLock = [IO.File]::Open((Join-Path $buildDirectory '.trackx-build.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    }
    New-Item -ItemType Directory -Force -Path @($archive,(Split-Path -Parent $latest)) | Out-Null
    $lock = [IO.File]::Open((Join-Path $releases '.archive.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    try {
        if ($Action -eq 'Verify') {
            $exitCode = 3
            Verify-Archive
            exit 0
        }
        if (!$AndroidSdk -and $env:LOCALAPPDATA) { $AndroidSdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
        $windowsHost = $env:OS -eq 'Windows_NT'
        if ($windowsHost) { Add-Type -AssemblyName System.IO.Compression.FileSystem }
        $aaptName = if ($windowsHost) { 'aapt.exe' } else { 'aapt' }
        $signerName = if ($windowsHost) { 'apksigner.bat' } else { 'apksigner' }
        if (!$AndroidSdk) { throw 'Set ANDROID_HOME or specify AndroidSdk.' }
        $tools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory |
            Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' -and (Test-Path (Join-Path $_.FullName $aaptName)) -and (Test-Path (Join-Path $_.FullName $signerName)) } |
            Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
        if (!$tools) { throw 'Android SDK Build Tools with aapt and apksigner are required.' }
        $aapt = Join-Path $tools.FullName $aaptName
        $signer = Join-Path $tools.FullName $signerName
        if ($Action -eq 'Import') {
            if (!$Artifact) { throw 'Provide at least one Artifact path.' }
            if ($OriginCommit) {
                if ($OriginCommit -notmatch '^[0-9a-f]{7,40}$') { throw 'OriginCommit must be a Git commit hash.' }
                $OriginCommit = & git rev-parse --verify "$OriginCommit^{commit}"
                if ($LASTEXITCODE -ne 0) { throw 'OriginCommit does not identify a local commit.' }
            }
            $exitCode = 3
            foreach ($source in $Artifact) {
                $file = Get-Item -LiteralPath $source
                Save-Apk $file (Inventory-Apk $file) $OriginCommit $null $null
            }
            exit 0
        }

        if (!$Configuration) { throw 'Select an explicit Configuration.' }
        if ($Configuration -eq 'preview') { $Configuration = 'mock' }
        $debug = $Configuration -in @('mock','emulator','emulator-usb')
        $signed = $Configuration -in @('staging','production')
        $FirebaseEnvironment = if ($Configuration -eq 'emulator-usb') { 'emulator' } else { $Configuration -replace '-unsigned$', '' }
        if ($signed -and (!$ClientOptions -or $env:TRACKX_SIGN_RELEASE -ne 'true')) {
            throw 'Signed builds require ClientOptions and the configured signing environment.'
        }
        if (!$signed -and $ClientOptions) { throw 'ClientOptions are accepted only for signed cloud builds.' }
        $version = [regex]::Match((Get-Content -LiteralPath pubspec.yaml -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\+(\d+)\s*$')
        if (!$version.Success) { throw 'pubspec.yaml needs an explicit version and build number.' }
        $commit = & git rev-parse HEAD
        if ($LASTEXITCODE -ne 0 -or !$commit) { throw 'Cannot resolve the Git checkout.' }
        $inputPaths = @('lib','android','assets','pubspec.yaml','pubspec.lock','.metadata')
        $dirty = & git status --porcelain -- @inputPaths
        if ($LASTEXITCODE -ne 0) { throw 'Cannot check Git build inputs.' }
        if ($dirty) { $commit = $null }

        $mode = if ($debug) { 'debug' } else { 'release' }
        $arguments = @('build','apk',"--$mode","--dart-define=TRACKX_ENV=$FirebaseEnvironment")
        if ($debug) {
            $arguments += '--no-pub'
        } else {
            # Flutter regenerates the Android plugin registrant without dev dependencies for release.
            $arguments += @('--target-platform','android-arm64')
        }
        if ($Configuration -eq 'emulator') { $arguments += @('--target-platform','android-x64') }
        if ($Configuration -eq 'emulator-usb') {
            $arguments += @('--target-platform','android-arm64','--dart-define=TRACKX_EMULATOR_USB=true')
        }
        if ($signed) {
            $resolved = (Resolve-Path -LiteralPath $ClientOptions).Path
            $options = Get-Content -LiteralPath $resolved -Raw | ConvertFrom-Json
            $prefix = 'TRACKX_' + $FirebaseEnvironment.ToUpperInvariant() + '_'
            foreach ($suffix in @('PROJECT_ID','APP_ID','API_KEY','SENDER_ID')) {
                $field = $options.PSObject.Properties[$prefix + $suffix]
                if (!$field -or [string]::IsNullOrWhiteSpace([string]$field.Value)) { throw "Missing Android client option $prefix$suffix." }
            }
            if ($options.PSObject.Properties[$prefix + 'PROJECT_ID'].Value -match '^demo-' -or
                $options.PSObject.Properties.Name -contains 'TRACKX_ENV') { throw 'Invalid cloud client options.' }
            $arguments += "--dart-define-from-file=$resolved"
        }

        $previousSigning = $env:TRACKX_SIGN_RELEASE
        $previousDebug = $env:DEBUG
        $previousApplicationId = $env:TRACKX_ANDROID_APPLICATION_ID
        if ($Configuration -eq 'mock') { $env:TRACKX_ANDROID_APPLICATION_ID = 'com.srishanth.trackx.mock' }
        if ($Configuration -eq 'emulator-usb') { $env:TRACKX_ANDROID_APPLICATION_ID = 'com.srishanth.trackx.usbtest' }
        if (!$signed) { $env:TRACKX_SIGN_RELEASE = 'false' }
        if ($windowsHost) { $env:DEBUG = $null }
        $started = [DateTime]::UtcNow
        $exitCode = 4
        try {
            & $Flutter @arguments
            if ($LASTEXITCODE -ne 0) { throw "Flutter build failed with exit code $LASTEXITCODE." }
        } finally {
            $env:TRACKX_SIGN_RELEASE = $previousSigning
            $env:DEBUG = $previousDebug
            $env:TRACKX_ANDROID_APPLICATION_ID = $previousApplicationId
        }
        $finished = [DateTime]::UtcNow.ToString('o')

        $exitCode = 3
        $file = Get-Item -LiteralPath "build/app/outputs/flutter-apk/app-$mode.apk"
        if ($file.LastWriteTimeUtc -lt $started.AddSeconds(-2)) { throw 'Flutter did not produce a fresh APK.' }
        $info = Inventory-Apk $file
        if ($info.version -ne $version.Groups[1].Value -or $info.buildNumber -ne $version.Groups[2].Value) {
            throw 'APK version does not match pubspec.yaml.'
        }
        $expected = if ($debug) { 'debug-signed' } elseif ($signed) { 'signed' } else { 'unsigned' }
        if ($info.debuggable -ne $debug -or $info.signing -ne $expected) { throw 'APK mode or signing differs from the selected configuration.' }
        $expectedAbis = switch ($Configuration) {
            'mock' { @('arm64-v8a','armeabi-v7a','x86_64') }
            'emulator' { 'x86_64' }
            default { 'arm64-v8a' }
        }
        if (($info.architectures -join ',') -ne ($expectedAbis -join ',')) { throw 'APK Flutter ABIs differ from the selected configuration.' }
        if ($FirebaseEnvironment -eq 'emulator' -and !$info.emulatorNetworkConfig) { throw 'Emulator network config is missing.' }
        if ($Configuration -eq 'emulator-usb' -and $info.applicationId -cne 'com.srishanth.trackx.usbtest') {
            throw 'USB testing APK must use the isolated application ID.'
        }
        if ($Configuration -eq 'mock' -and $info.applicationId -cne 'com.srishanth.trackx.mock') {
            throw 'Mock testing APK must use the isolated application ID.'
        }
        if (!$debug -and ($info.emulatorNetworkConfig -or $info.emulatorMarkersInAot)) {
            throw 'Release APK contains TrackX emulator markers or debug network configuration.'
        }
        if (!$debug -and $info.mockImplementationPresent) {
            throw 'Release APK contains the TrackX mock implementation.'
        }
        if ($commit) {
            $dirty = & git status --porcelain -- @inputPaths
            if ($LASTEXITCODE -ne 0 -or $dirty) { $commit = $null }
            if ($commit -and (& git rev-parse HEAD) -cne $commit) { $commit = $null }
        }
        Save-Apk $file $info $commit $finished $signed
        exit 0
    } finally { $lock.Dispose() }
} catch {
    [Console]::Error.WriteLine("TrackX build management: $($_.Exception.Message)")
    exit $exitCode
} finally {
    if ($buildLock) { $buildLock.Dispose() }
    Pop-Location
}
