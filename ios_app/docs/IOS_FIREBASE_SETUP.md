# Firebase setup for iPhone

1. Sign in to Firebase Console and select TrackX (trackx-23). Leave Spark billing unchanged.
2. In Project settings > General > Your apps, add an Apple app with bundle ID com.srishanth.trackx. Copy the app ID, project ID, API key and sender ID from the downloaded GoogleService-Info.plist.
3. Copy config/production/client-options.example.json to config/production/client-options.json. Fill in the iOS-specific values. Keep the file local. The app initializes Firebase with explicit options; the plist is not required in the repository.
4. In App Check register the Apple app with App Attest and DeviceCheck fallback as supported by the project. Complete the Apple signing and entitlement setup. Verify requests on a real signed iPhone before changing enforcement. Existing Android registration and data remain in the same production project.
5. Use the separate testing identifier and separate Firebase project for any cloud staging tests. Mock testing needs no Firebase registration. Emulator tests use local Auth and Firestore ports 9099 and 8180 with TRACKX_IOS_EMULATOR_HOST when necessary.

[Firebase Apple setup](https://firebase.google.com/docs/ios/setup) · [App Attest](https://firebase.google.com/docs/app-check/ios/app-attest-provider) · [DeviceCheck](https://firebase.google.com/docs/app-check/ios/devicecheck-provider)
