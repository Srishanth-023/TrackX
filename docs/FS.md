# Set up TrackX in Firebase on Windows

Use your existing Firebase project **TrackX** (Project ID **`trackx-23`**) for the signed release. For local testing, plain `flutter run` launches TrackX Testing with its own on-device data. **Firebase Authentication** handles sign-in and password resets. **Cloud Firestore** stores the profile, wallet balances, and transactions. **App Check** verifies that requests come from your Android app.

Complete **Part A** first. You can set up the Firebase project and database before you have a signed APK. **Part B** connects the signed app and checks that it can save a real test transaction.

## Part A — Set up Firebase

### 1. Open your existing TrackX project

1. Open [TrackX in Firebase Console](https://console.firebase.google.com/project/trackx-23/overview) and sign in with the Google account that can access it.
2. Choose **Project settings → General**. Confirm **Project name** shows **TrackX** and **Project ID** shows **`trackx-23`**.
3. Check that TrackX is on **Spark**, Firebase’s no-cost plan. If you see an offer to upgrade, leave the project on Spark.

**You’re done when** the open project shows **TrackX** and **`trackx-23`**. Continue to step 2 in that project.

[Firebase plans](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans)

### 2. Create the database

1. With **TrackX (`trackx-23`)** selected, open **Firestore** or **Firestore Database**. If its default database already exists, confirm it is in **Mumbai (`asia-south1`)** and continue to step 3. Otherwise, click **Create database**.
2. Choose **Standard** if asked for an edition. Keep the database ID as **`(default)`**.
3. Choose **Mumbai (`asia-south1`)**. Check the region before continuing because you cannot change the location of that database after creation.
4. Select **Start in production mode**, then click **Create**. Here, “production mode” means the database starts locked. The database stays locked until you apply the TrackX Rules.
5. Wait for the **Data** tab. An empty database is expected. TrackX creates the documents after you sign in and record transactions.

**You’re done when** the default database opens and its location is Mumbai.

[Firestore setup](https://firebase.google.com/docs/firestore/quickstart) · [Firestore locations](https://firebase.google.com/docs/firestore/locations)

### 3. Turn on email and password sign-in

1. Open **Authentication** in the left menu and click **Get started** if prompted.
2. Go to **Sign-in method → Email/Password**.
3. Turn on the first **Email/Password** switch. Leave **Email link (passwordless sign-in)** off. Click **Save**.

**You’re done when** the Sign-in method list shows **Email/Password — Enabled**. The Users tab can stay empty until you test the app.

[Firebase email and password setup](https://firebase.google.com/docs/auth/android/password-auth)

### 4. Register TrackX as an Android app

1. Go to **Project settings → General → Your apps**. Click **Add app**, then choose the **Android** icon.
2. In **Android package name**, enter **`com.srishanth.trackx`**. Use **TrackX** as the optional nickname. If the project already lists a different package, add this one as a separate Android app. Leave the certificate fingerprint blank for now if you do not have it yet.
3. Click **Register app**. Click **Download google-services.json** and save it in Downloads or another folder outside the TrackX repository.
4. Finish the registration wizard and return to the Console. TrackX already includes the Firebase libraries and uses a build-time configuration file. Keep the downloaded file handy for Part B.

**You’re done when** **Your apps** lists `com.srishanth.trackx` and you have the JSON downloaded from that app's registration.

[Register an Android app](https://firebase.google.com/docs/android/setup#register-app)

### 5. Apply TrackX’s database access rules

**Security Rules** decide what each signed-in user can read and write. TrackX keeps its rules and query index definitions in the repository.

1. Open PowerShell on your PC. Run this from the folder that contains `firebase.json`. The first line opens your current TrackX folder.

   ```powershell
   Set-Location 'D:\Dev\Projects\Expense Tracker\TrackX'
   Get-Item .\firebase.json, .\firestore.rules, .\firestore.indexes.json
   node --version
   java -version
   ```

   You should see all three files. Use Node.js 24.18.0 and JDK 21 for the emulator tests. If PowerShell cannot find `node` or `java`, finish the local tool setup first. [TrackX toolchain](../README.md#run-the-checks)

2. Install the repository’s Firebase CLI and run the local Rules tests. Continue after they pass.

   ```powershell
   npm --prefix rules-tests ci --ignore-scripts
   npm --prefix rules-tests run test:emulator
   ```

3. In the same window, sign in to Firebase with the Google account you used in step 1. If a browser opens, finish the sign-in there and return to PowerShell.

   ```powershell
   $firebase = '.\rules-tests\node_modules\.bin\firebase.cmd'
   & $firebase login
   & $firebase projects:list
   $projectId = 'trackx-23'
   ```

4. Find **TrackX** in the printed list and confirm its **Project ID** is **`trackx-23`**. Once you see that exact pair, run this to apply the Rules and index definitions to TrackX.

   ```powershell
   & $firebase deploy --only 'firestore:rules,firestore:indexes' --project $projectId
   ```

**You’re done when** the terminal says **Deploy complete** and **Firestore → Rules** shows TrackX’s rules, including `match /users/{uid}`. The **Indexes** tab may show no custom indexes because the current repository has no composite indexes. Keep `.firebaserc` set to `demo-trackx` for local emulators. The command above uses `--project` to select `trackx-23`.

[Firebase CLI reference](https://firebase.google.com/docs/cli) · [Firestore Security Rules](https://firebase.google.com/docs/firestore/security/get-started)

## Part B — Publish TrackX on GitHub Releases

Use **TrackX (`com.srishanth.trackx`)** for the signed APK. Start at Step 6 and use that package throughout.

### 6. Prepare the Firebase configuration for the release

1. Use **TrackX (`trackx-23`)** as the live Firebase project on Spark. The reset script refuses this project. If you already applied the Rules and indexes in step 5, continue with the Android registration below.
2. In the approved live project, open **Project settings → General → Your apps**. Use the existing Android registration for **`com.srishanth.trackx`** if it is listed. Otherwise, register that exact package. Download its **google-services.json** and save it outside the repository. Reuse your existing download if it came from that same project and registration.
3. Paste the entire block below into PowerShell. When prompted, paste the full path to your existing `google-services.json`. If you saved it in `D:\Dev\Projects\Expense Tracker`, copy the file’s full path from that folder. If you already have the generated `trackx-production.json` from this setup, proceed to step 7 with that file. This creates `trackx-production.json` beside the download with the fields the Production builder expects.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $liveProjectId = 'trackx-23'
    $download = (Read-Host 'Full path to the Production google-services.json').Trim().Trim('"')
    if (!$download -or !(Test-Path -LiteralPath $download -PathType Leaf)) {
        throw 'Enter the full path to the JSON downloaded from the live app registration.'
    }

    $inputFile = Get-Item -LiteralPath $download
    $config = Get-Content -LiteralPath $inputFile.FullName -Raw | ConvertFrom-Json
    if ($config.project_info.project_id -ne $liveProjectId) {
        throw 'The downloaded JSON belongs to a different Firebase project.'
    }

    $package = 'com.srishanth.trackx'
    $app = @($config.client | Where-Object {
        $_.client_info.android_client_info.package_name -eq $package
    })
    if ($app.Count -ne 1) { throw "Download the JSON for package $package." }

    $clientOptions = Join-Path $inputFile.DirectoryName 'trackx-production.json'
    $values = [ordered]@{
        TRACKX_PRODUCTION_PROJECT_ID = [string]$config.project_info.project_id
        TRACKX_PRODUCTION_APP_ID     = [string]$app[0].client_info.mobilesdk_app_id
        TRACKX_PRODUCTION_API_KEY    = [string]$app[0].api_key[0].current_key
        TRACKX_PRODUCTION_SENDER_ID  = [string]$config.project_info.project_number
    }
    if ($values.Values -contains '') { throw 'The download is missing a required Firebase field.' }
    if (Test-Path -LiteralPath $clientOptions) { throw 'trackx-production.json already exists. Check the existing file before retrying.' }
    [IO.File]::WriteAllText($clientOptions, ($values | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    "Created $clientOptions for project $liveProjectId"
}
```

**You’re done when** PowerShell prints the path to `trackx-production.json` and the approved live Project ID. Keep the JSON files outside the repository. [Firebase Android client settings](https://firebase.google.com/docs/projects/api-keys)

### 7. Register your signing key and configure App Check

1. If you already have the signing key for your TrackX APKs, use that same **keystore** file and **key alias**. Android uses the signing key to identify updates to the installed app. If this is your first signed TrackX build and you need a key, run this in PowerShell with JDK 21. Choose a strong password when prompted and keep a secure backup of the file and password. [Android app signing](https://developer.android.com/studio/publish/app-signing#generate-key)

   ```powershell
   & {
       $keyFolder = Join-Path $env:USERPROFILE 'TrackX Signing'
       $keystore = Join-Path $keyFolder 'trackx-production.p12'
       New-Item -ItemType Directory -Path $keyFolder -Force | Out-Null
       if (Test-Path -LiteralPath $keystore) { throw 'This keystore already exists. Use the existing file.' }
       keytool -genkeypair -keystore $keystore -storetype PKCS12 -alias trackx-production -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=TrackX'
       if ($LASTEXITCODE -ne 0) { throw 'Keystore creation failed.' }
       $keystore
   }
   ```

2. Run the next block with the keystore and alias you will use to sign the APK. If you just made the key, the alias is **`trackx-production`**. Enter the keystore password when prompted. Paste the whole block, then answer each prompt. Copy the fingerprint next to **SHA256**.

   ```powershell
   & {
       $keystore = (Read-Host 'Full path to the Production keystore').Trim().Trim('"')
       $keyAlias = Read-Host 'Production key alias'
       keytool -list -v -keystore $keystore -alias $keyAlias
   }
   ```

3. In Firebase, open **Project settings → General → Your apps** and select **`com.srishanth.trackx`**. Click **Add fingerprint**, paste the SHA-256, and save.
4. In Google Cloud Console, select the approved live project from step 6, open **APIs & Services → Library**, and enable **Play Integrity API**. Google’s API setup supports enabling it in Cloud Console. Firebase’s Android guide also shows the Play Console linking route. For the GitHub path, verify your setup by checking for valid requests from the sideloaded APK in step 9. Keep the project on Spark. [Play Integrity API setup](https://developer.android.com/google/play/integrity/setup#enable-play-integrity-api) · [Firebase provider setup](https://firebase.google.com/docs/app-check/android/play-integrity-provider)
5. In Firebase, go to **App Check → Apps**, select **TrackX**, and register it with **Play Integrity** using the same SHA-256. In that app’s advanced settings, use the values for an APK distributed exclusively outside Google Play. Keep the default token lifetime. [Firebase’s off-Play settings](https://firebase.google.com/docs/app-check/android/play-integrity-provider#configure_advanced_settings_optional)

   | Setting | Choose |
   | --- | --- |
   | Require `PLAY_RECOGNIZED` | Off |
   | Require `LICENSED` | Off |
   | Minimum device integrity | **Device integrity** (`MEETS_DEVICE_INTEGRITY`) |

6. Leave App Check in monitoring mode during the first test if enforcement is currently off. If enforcement is already on, keep it in place and resolve any failed checks using step 9. [App Check metrics and enforcement](https://firebase.google.com/docs/app-check/android/play-integrity-provider#monitor-metrics-and-enable-enforcement)

### 8. Build and install the signed TrackX APK

Open a dedicated PowerShell window. Use the keystore from step 7 and the `trackx-production.json` from step 6. Paste the whole block to use the Flutter SDK in the local `.trackx-tooling` folder. On a fresh checkout, install the pinned Flutter SDK and replace the `$flutter` assignment with the full path to its `flutter.bat`. Answer the signing prompts after dependency setup succeeds. The password prompts hide your input. For a new PKCS12 file created above, enter the same password at both prompts. Enter your release version and confirm when the builder prompts you. This block clears the signing environment variables when it exits. [TrackX toolchain](../README.md#run-trackx-locally)

```powershell
& {
    Set-Location 'D:\Dev\Projects\Expense Tracker\TrackX' -ErrorAction Stop
    $flutter = (Resolve-Path -LiteralPath '.trackx-tooling\flutter\bin\flutter.bat' -ErrorAction Stop).Path
    $previousPubCache = $env:PUB_CACHE
    try {
        if (Test-Path -LiteralPath '.pub-cache' -PathType Container) {
            $env:PUB_CACHE = (Resolve-Path -LiteralPath '.pub-cache').Path
        }
        & $flutter pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0) { throw 'The bundled Flutter SDK could not fetch dependencies.' }

        $clientOptions = (Read-Host 'Full path to trackx-production.json').Trim().Trim('"')
        $env:TRACKX_KEYSTORE_FILE = (Read-Host 'Full path to the Production keystore').Trim().Trim('"')
        $env:TRACKX_KEY_ALIAS = Read-Host 'Production key alias'
        $env:TRACKX_KEYSTORE_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'Keystore password' -AsSecureString)).Password
        $env:TRACKX_KEY_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'Key password' -AsSecureString)).Password
        $env:TRACKX_SIGN_RELEASE = 'true'

        .\scripts\trackx-build.ps1 -ClientOptions $clientOptions -Flutter $flutter
        if ($LASTEXITCODE -ne 0) { throw 'The signed Production build failed. Check the message above.' }
    } finally {
        $env:PUB_CACHE = $previousPubCache
        Remove-Item Env:TRACKX_SIGN_RELEASE, Env:TRACKX_KEYSTORE_FILE, Env:TRACKX_KEY_ALIAS,
            Env:TRACKX_KEYSTORE_PASSWORD, Env:TRACKX_KEY_PASSWORD -ErrorAction SilentlyContinue
    }
}
```

Run this from the repository root to find the signed APK and confirm its SHA-256. The printed paths are the files you will use in step 10.

```powershell
$productionRoot = (Resolve-Path .\releases\production).Path
$release = Get-Content -LiteralPath (Join-Path $productionRoot 'latest.json') -Raw | ConvertFrom-Json
if ($release.signing -ne 'signed' -or $release.applicationId -ne 'com.srishanth.trackx' -or
    $release.verification -ne 'artifact-checks-passed') {
    throw 'Complete the signed Production build above.'
}
$apk = Join-Path $productionRoot $release.artifactPath
$checksums = Join-Path $productionRoot $release.checksumsPath
$notes = Join-Path $productionRoot $release.releaseNotesPath
if ((Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash -ine $release.sha256) {
    throw 'The APK checksum differs from the build manifest.'
}
"Tag: $($release.suggestedTag)"
"APK: $apk"
"Checksum file: $checksums"
"Release notes: $notes"
```

On a physical Android phone, open **Settings → About phone** and tap **Build number** seven times to unlock **Developer options**. Turn on **USB debugging**, connect the USB cable, unlock the phone, and approve the prompt. Run these commands and enter the serial number of the phone marked `device`. If you see `unauthorized`, approve the prompt on the phone first. If Android reports a signing conflict, keep the existing app and check that you used its original signing key. [Android USB debugging](https://developer.android.com/studio/debug/dev-options#debugging)

```powershell
& {
    $adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
    & $adb devices
    $serial = Read-Host 'Serial number from the first column'
    & $adb -s $serial install -r $apk
}
```

**You’re done when** ADB prints **Success** and the phone shows **TrackX**. If your Android SDK lives elsewhere, point `$adb` to its `platform-tools\adb.exe`.

### 9. Confirm Firebase and App Check work from the phone

1. Open **TrackX** on the physical phone and create a new test account using an email address you can access.
2. In **Home**, confirm both wallets start at **₹0.00**. Credit Cash with **₹10.00**, then debit **₹3.00**. Cash and Total should both show **₹7.00**.
3. In Firebase Console for the live project from step 6, find that email in **Authentication → Users** and copy its **UID**. In **Firestore → Data → users → your UID → wallets → current**, verify that `cashPaise` is **700**. Check for two test records each under **transactions** and **operations**.
4. Sign out, sign back in, and confirm the total is still **₹7.00**. Use **Forgot password?** and check that the email arrives.
5. In **App Check → APIs → Cloud Firestore**, check that the phone’s traffic appears as verified. Check Authentication too if its metrics are shown. Metrics may take time to appear. A successful write with enforcement off confirms Firebase works. Verified requests confirm app attestation. Review all registered apps and their traffic before enforcing App Check for a Firebase service. [Monitor App Check requests](https://firebase.google.com/docs/app-check/monitor-metrics)

| If you get stuck | What to check first |
| --- | --- |
| TrackX cannot connect | Confirm the APK is the signed Production build and its configuration came from the `com.srishanth.trackx` registration in the live project. |
| You can sign in but the transaction fails | Check that the Rules were deployed to the live project selected in step 6. If App Check enforcement is active, review its metrics. |
| App Check shows missing or invalid requests | Compare the APK’s signing SHA-256 to step 7, confirm Play Integrity API is enabled in the live project, and verify the off-Play app settings. Test on a Play Protect-certified phone with current Google Play services. A required project link or continuing token errors leave attestation pending. If enforcement is off, wait for verified requests before enabling it. |
| The reset email does not arrive | Confirm the address in **Authentication → Users**, then check spam and the reset-email template. |

### 10. Publish the APK on GitHub Releases

1. Complete the [release checks](RELEASE.md#stage-and-release) and confirm the installed APK generated verified App Check requests in step 9. In the APK folder, open `metadata.json` and confirm `workingTreeClean` is `true` and `gitCommit` identifies the reviewed source commit on GitHub. If the build included uncommitted changes, commit the reviewed source and rebuild from that commit before publishing.
2. On GitHub, open the TrackX repository and select **Releases → Draft a new release**. Use the tag shown as **Tag** in step 8 and point it to the reviewed commit used to build the APK. Name the release **TrackX** plus the version.
3. Paste the contents of the release notes file printed in step 8 into the release description. Attach the printed **`.apk`** and **`SHA256SUMS.txt`** files. Store your signing key, passwords, and Firebase configuration files privately.
4. Click **Publish release**. On your phone, open that release, tap the APK under **Assets**, and open the download. If Android asks for permission to install from your browser or file manager, allow it for the install and then turn it off again. Sign in and confirm your test balance is still **₹7.00**. [Create a GitHub release](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository#creating-a-release) · [Install apps from outside Google Play](https://support.google.com/android/answer/9457058)

Use the same Android signing key and a higher build number for each update so users can install it over the existing app. [Android app signing](https://developer.android.com/studio/publish/app-signing)
