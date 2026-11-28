# Set up Firebase for TrackX

Start with **staging**, a test project where you can sign in and record sample transactions. Use a separate project for production when the release gates are complete. Both projects use the **Spark** plan and **Mumbai (`asia-south1`)**.

For the PowerShell commands, use the toolchain in the [TrackX README](../README.md#run-the-local-preview) and the Node.js version listed under its checks.

## 1. Create your staging project

1. Sign in to the Firebase Console with the Google account you want to manage TrackX. Choose **Add project** and give it a name such as **TrackX Staging**.
2. Open **Project settings → General** and copy the actual **Project ID**. You'll use this value in PowerShell and in the Android build configuration. Keep the project on **Spark** and leave Google Analytics off.

[Open Firebase Console](https://console.firebase.google.com/) · [Firebase plans](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans)

## 2. Create the Cloud Firestore database

In your staging project, open **Firestore Database → Create database**. Select these settings before clicking **Create**.

| Setting | Select |
| --- | --- |
| Edition | Standard |
| Database ID | `(default)` |
| Location | Mumbai (`asia-south1`) |
| Rules mode | Production mode |

Confirm the location before creating the database. Production mode starts with locked access. Step 5 deploys TrackX's Rules to grant the access the app needs. The app creates the profile, wallet, and ledger documents when you use it.

[Firestore setup](https://firebase.google.com/docs/firestore/quickstart) · [Firestore locations](https://firebase.google.com/docs/firestore/locations)

## 3. Enable email and password sign-in

Open **Authentication → Get started → Sign-in method**. Enable **Email/Password** and save. Leave the separate email-link sign-in option off. TrackX uses the first option for accounts and Firebase's password-reset email for recovery.

[Firebase email/password setup](https://firebase.google.com/docs/auth/android/password-auth)

## 4. Register the Android app

Open **Project settings → General → Your apps → Add app → Android**. Register `com.srishanth.trackx`, the current TrackX application ID. If you've approved a different ID, use it in both the Console and the build command. Download the Android app's `google-services.json` to a folder outside the repository. You'll use four values from it in step 6.

For testing a signed staging build, add the **SHA-256** fingerprint of the certificate that signs the APK you actually install. For a Play-distributed build, use the Play app signing certificate. Configure **App Check → Apps → Play Integrity** for that Firebase project and follow the linking and distribution settings for your install method. Start by monitoring verification metrics. Enable enforcement only after your signed app shows valid requests on your test device.

If you already have the staging keystore, JDK's `keytool` can show its SHA-256 fingerprint. Replace the path and alias. The command prompts for the password.

```powershell
keytool -list -v -keystore 'C:\path\to\staging-keystore.jks' -alias 'YOUR-STAGING-KEY-ALIAS'
```

[Register an Android app](https://firebase.google.com/docs/android/setup#register-app) · [Play Integrity setup](https://firebase.google.com/docs/app-check/android/play-integrity-provider)

## 5. Publish the staging Rules and indexes

On your PC, open PowerShell in the TrackX repository. Run this first and continue when the Rules tests pass.

```powershell
npm --prefix rules-tests ci --ignore-scripts
npm --prefix rules-tests run test:emulator
```

Then sign in to the Firebase CLI. Replace the placeholder with the **staging Project ID** from step 1 and check that it appears in the project list.

```powershell
$firebase = '.\rules-tests\node_modules\.bin\firebase.cmd'
& $firebase login
& $firebase projects:list
$projectId = 'YOUR-STAGING-PROJECT-ID'
```

Once you've checked the ID, deploy the checked-in `firestore.rules` and `firestore.indexes.json` to that project.

```powershell
& $firebase deploy --only 'firestore:rules,firestore:indexes' --project $projectId
```

Look for **Deploy complete** and check the **Rules** and **Indexes** tabs in that same project. Keep the repository's `.firebaserc` pointing at the local `demo-trackx` emulator project. The explicit `--project` flag selects staging for this deployment. The existing repository configuration already points at the correct files.

[Firebase CLI reference](https://firebase.google.com/docs/cli) · [Firestore Security Rules](https://firebase.google.com/docs/firestore/security/get-started)

## 6. Connect TrackX and test it

Create a file named `trackx-staging.json` outside the repository. Copy the matching values from the downloaded Android configuration. Use the `client` entry whose `client_info.android_client_info.package_name` matches the Android app you registered. Keep all four values as JSON strings.

| Key in `trackx-staging.json` | Field in `google-services.json` |
| --- | --- |
| `TRACKX_STAGING_PROJECT_ID` | `project_info.project_id` |
| `TRACKX_STAGING_APP_ID` | `client[].client_info.mobilesdk_app_id` |
| `TRACKX_STAGING_API_KEY` | `client[].api_key[].current_key` |
| `TRACKX_STAGING_SENDER_ID` | `project_info.project_number` |

```json
{
  "TRACKX_STAGING_PROJECT_ID": "YOUR-STAGING-PROJECT-ID",
  "TRACKX_STAGING_APP_ID": "YOUR-FIREBASE-ANDROID-APP-ID",
  "TRACKX_STAGING_API_KEY": "YOUR-FIREBASE-CLIENT-API-KEY",
  "TRACKX_STAGING_SENDER_ID": "YOUR-NUMERIC-PROJECT-NUMBER"
}
```

TrackX reads this file at build time. Firebase client values are separate from private signing material. Keep keystores, their passwords, and service-account keys out of the JSON and out of Git. Use the signing inputs in the release runbook. [Firebase client API keys](https://firebase.google.com/docs/projects/api-keys) · [TrackX signing instructions](RELEASE.md#configure-an-approved-target)

From the repository root, after configuring staging signing in the current PowerShell session, run the build with the path to your file.

```powershell
flutter pub get --enforce-lockfile
$clientOptions = 'C:\path\to\trackx-staging.json'
.\scripts\trackx-build.ps1 -Action Build -Configuration staging -ClientOptions $clientOptions
```

Install the signed staging APK from the [build manifest](../releases/latest/manifest.json) on a test Android phone using the distribution channel you registered for Play Integrity. Create a test account, record a small credit and debit, and sign out and back in. In Firebase Console, confirm the account under **Authentication → Users** and check that Firestore contains its profile and the `wallets`, `transactions`, and `operations` subcollections under its UID. Try a password reset and confirm the email arrives.

| If you see | Check |
| --- | --- |
| TrackX won't start | Confirm the four client values came from the same project and Android registration. Use the signed `staging` build created with that JSON. |
| Account setup or a transaction is denied | Check the staging Project ID, email/password provider, deployed Rules, and App Check metrics. |
| Reset email doesn't arrive | Check spam and confirm you're using the staging account's email and reviewing the staging password-reset template. |

Once staging passes, use the [release readiness checklist](audit/RELEASE_READINESS.md) before setting up a separate production project. Use its own Android registration and the `TRACKX_PRODUCTION_` equivalents of the four keys. Review [Firestore's Spark quotas](https://firebase.google.com/docs/firestore/pricing) as you test.
