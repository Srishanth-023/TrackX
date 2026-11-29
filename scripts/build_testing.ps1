[CmdletBinding()]
param(
    [ValidateSet('mock', 'emulator', 'staging')][string]$Environment = 'mock',
    [switch]$Usb,
    [switch]$Unsigned,
    [string]$ClientOptions,
    [switch]$BumpBuild,
    [string]$VersionOverride,
    [string]$ReleaseDirectory,
    [string]$Flutter = 'flutter',
    [string]$AndroidSdk,
    [switch]$Verify
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'trackx-release-common.ps1')

Push-Location $root
$exitCode = 2
try {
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
    $prevAppId = $env:TRACKX_ANDROID_APPLICATION_ID
    if (!$signed) { $env:TRACKX_SIGN_RELEASE = 'false' }
    if ($tools.WindowsHost) { $env:DEBUG = $null }
    Remove-Item Env:TRACKX_ANDROID_APPLICATION_ID -ErrorAction SilentlyContinue

    $started = [DateTime]::UtcNow
    $exitCode = 4
    try {
        & $resolvedFlutter @arguments
        if ($LASTEXITCODE -ne 0) { throw "Flutter Testing build failed with exit code $LASTEXITCODE." }
    } finally {
        $env:TRACKX_SIGN_RELEASE = $prevSigning
        $env:DEBUG = $prevDebug
        $env:TRACKX_ANDROID_APPLICATION_ID = $prevAppId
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
