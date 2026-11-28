# Set up TrackX in Firebase on Windows

Use your existing Firebase project **TrackX** (Project ID **`trackx-23`**) for staging. Staging is where you test sign-in and record sample transactions. **Firebase Authentication** handles sign-in and password resets. **Cloud Firestore** stores the profile, wallet balances, and transactions. **App Check** verifies that requests come from your Android app.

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
4. Select **Start in production mode**, then click **Create**. Here, “production mode” means the database starts locked. Your project is still staging.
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
2. In **Android package name**, enter **`com.srishanth.trackx`** for the current TrackX build. The app nickname is optional. You can call it **TrackX Android**. Leave the certificate fingerprint blank for now if you do not have it yet.
3. Click **Register app**. Click **Download google-services.json** and save it in Downloads or another folder outside the TrackX repository.
4. Finish the registration wizard and return to the Console. TrackX already includes the Firebase libraries and uses a build-time configuration file. Keep the downloaded file handy for Part B.

**You’re done when** **Your apps** lists `com.srishanth.trackx` and you have the downloaded JSON file.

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

## Part B — Connect and verify the Android app

### 6. Make TrackX’s configuration file

Run this in PowerShell from the repository root. When prompted, paste the full path to the `google-services.json` you downloaded in step 4. In File Explorer, right-click the file and choose **Copy as path**. The command reads the Android registration and creates `trackx-staging.json` beside the download.

```powershell
$download = (Read-Host '"D:\Dev\Projects\Expense Tracker\google-services.json"').Trim('"')
$config = Get-Content -LiteralPath $download -Raw -ErrorAction Stop | ConvertFrom-Json
$package = 'com.srishanth.trackx'
$app = @($config.client | Where-Object {
    $_.client_info.android_client_info.package_name -eq $package
})
if ($app.Count -ne 1) { throw "Expected one Android registration for $package." }

$clientOptions = Join-Path (Split-Path -Parent (Resolve-Path -LiteralPath $download).Path) 'trackx-staging.json'
$values = [ordered]@{
    TRACKX_STAGING_PROJECT_ID = [string]$config.project_info.project_id
    TRACKX_STAGING_APP_ID     = [string]$app[0].client_info.mobilesdk_app_id
    TRACKX_STAGING_API_KEY    = [string]$app[0].api_key[0].current_key
    TRACKX_STAGING_SENDER_ID  = [string]$config.project_info.project_number
}
if ($values.Values -contains '') { throw 'The downloaded configuration is missing a required field.' }
if ($values.TRACKX_STAGING_PROJECT_ID -ne 'trackx-23') {
    throw 'This download belongs to a different project. Download it again from TrackX (trackx-23).'
}
if (Test-Path -LiteralPath $clientOptions) { throw "File already exists. Check or rename it before retrying." }
[IO.File]::WriteAllText($clientOptions, ($values | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
"Created $clientOptions for project $($values.TRACKX_STAGING_PROJECT_ID)"
```

**You’re done when** the printed Project ID is `trackx-23`. Keep the file outside the repository. It holds four Android client settings. Signing passwords and service-account keys belong outside this file. [Firebase client API keys](https://firebase.google.com/docs/projects/api-keys)

### 7. Register the staging signing certificate and App Check

This step needs an approved staging **keystore**, the file that holds the key used to sign the app, and its **key alias**, the name of that key. If you are waiting for the key or Play Console access, your database setup is complete through step 5. Continue here once you have those inputs.

1. For an APK you will sign and install yourself, run `keytool` with your keystore path and alias. It prompts for the password. Copy the fingerprint next to **SHA256**. If the build will be installed from Google Play, get the **app signing certificate** SHA-256 from Play Console → **App integrity** instead. The fingerprint must match the copy you will install on the phone.

   ```powershell
   $keystore = (Read-Host 'Full path to your approved staging keystore').Trim('"')
   $keyAlias = Read-Host 'Staging key alias'
   keytool -list -v -keystore $keystore -alias $keyAlias
   ```

2. In Firebase, open **Project settings → General → Your apps** and choose the Android app with package name `com.srishanth.trackx`. Click **Add fingerprint**, paste the SHA-256 fingerprint, and save.
3. In **Play Console → App integrity → Play Integrity API**, link the Firebase project `trackx-23` as directed in the official setup. In **Firebase Console → App Check → Apps**, register the same Android app using **Play Integrity**. Use the settings for how you will install the app. A direct install and a Google Play install can receive different integrity verdicts.
4. Leave **Enforce** off while you test. After step 9, look for valid requests in **App Check → APIs** before considering enforcement.

[Play Integrity setup and install options](https://firebase.google.com/docs/app-check/android/play-integrity-provider)

### 8. Build the signed staging APK

Use the pinned Flutter and Android tools from the [TrackX README](../README.md#run-the-local-preview). Open a dedicated PowerShell window in the repository root. Run the following. Prompts ask for the file paths, alias, and passwords. The passwords are hidden as you type and cleared from the environment at the end.

```powershell
$clientOptions = (Read-Host 'Full path to trackx-staging.json').Trim('"')
$env:TRACKX_ANDROID_APPLICATION_ID = 'com.srishanth.trackx'
try {
    $env:TRACKX_KEYSTORE_FILE = (Read-Host 'Full path to your staging keystore').Trim('"')
    $env:TRACKX_KEY_ALIAS = Read-Host 'Staging key alias'
    $env:TRACKX_KEYSTORE_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'Keystore password' -AsSecureString)).Password
    $env:TRACKX_KEY_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'Key password' -AsSecureString)).Password
    $env:TRACKX_SIGN_RELEASE = 'true'

    flutter pub get --enforce-lockfile
    if ($LASTEXITCODE -ne 0) { throw 'Flutter could not fetch dependencies.' }
    .\scripts\trackx-build.ps1 -Action Build -Configuration staging -ClientOptions $clientOptions
    if ($LASTEXITCODE -ne 0) { throw 'The signed staging build failed. Check the message above.' }
} finally {
    Remove-Item Env:TRACKX_SIGN_RELEASE, Env:TRACKX_KEYSTORE_FILE, Env:TRACKX_KEY_ALIAS,
        Env:TRACKX_KEYSTORE_PASSWORD, Env:TRACKX_KEY_PASSWORD, Env:TRACKX_ANDROID_APPLICATION_ID -ErrorAction SilentlyContinue
}
```

**You’re done when** the script reports a verified APK. Run this to find its exact path.

```powershell
$latest = Get-Content .\releases\latest\manifest.json -Raw | ConvertFrom-Json
$apk = Join-Path (Resolve-Path .\releases).Path $latest.configurations.staging.path
$apk
```

**If you set up direct installation in step 7**, open **Settings → About phone** on your test phone and tap **Build number** seven times to unlock **Developer options**. In **Developer options**, turn on **USB debugging**. Plug the phone into your PC and accept the debugging prompt on the phone. Run the first two lines below. When the device list shows your phone as `device`, run the last two lines and enter its serial number. If the device shows `unauthorized`, unlock the phone and approve the prompt. If Android reports a signature conflict, use a clean test device to preserve any data on the original device.

```powershell
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
& $adb devices
$serial = Read-Host 'Serial number of your test phone from the first column'
& $adb -s $serial install -r $apk
```

If Android Studio uses a different SDK folder, use the path to its `platform-tools\adb.exe`. For a **Google Play test install**, follow the [signed App Bundle instructions](RELEASE.md#configure-an-approved-target) and install through the approved Play test track. [Android USB debugging](https://developer.android.com/studio/debug/dev-options#debugging)

### 9. Confirm your phone and Firebase agree

1. Open TrackX on the test phone and create a test account with an email address you can access.
2. Open **Home** and confirm Cash and Digital start at **₹0.00**.
3. Use **Credit** to add **₹10.00** to Cash. Use **Debit** to subtract **₹3.00** from Cash. The total and Cash should both show **₹7.00**.
4. In the Firebase Console, open **Authentication → Users**. Find the test email and copy its **UID**, the account’s unique identifier.
5. Open **Firestore → Data → users → the UID you copied**. Open **wallets → current** and confirm `cashPaise` is **700**. Firestore keeps integer paise, so ₹7.00 is 700 paise. The `transactions` and `operations` subcollections should each have two documents for this test.
6. Sign out and back in. Confirm the total stays at **₹7.00**. Then try **Forgot password?** and check that the reset email arrives.

| If you get stuck | What to check first |
| --- | --- |
| The project is missing from `projects:list` | Run `& $firebase login:list` and check that the active account is the same one that can open TrackX (`trackx-23`) in the Console. |
| TrackX will not start | Check that you installed the signed staging build from step 8 and created its JSON from the matching Android registration. |
| Sign-in works but TrackX cannot save a transaction | Check that the Rules were deployed to `trackx-23`. Then review App Check metrics for the installed app and signing certificate. |
| The reset email does not arrive | Confirm the test email appears under **Authentication → Users** in staging, then check its spam folder and the password-reset template. |

Once staging works, use the [release readiness checklist](audit/RELEASE_READINESS.md) before configuring a separate production project.
