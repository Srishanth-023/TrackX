# iOS setup

1. Use a Mac with Xcode 26 or later (Swift 6.2 or later). CI selects Xcode 26.3. Open Xcode once and install the iOS simulator runtime.
2. Install Flutter 3.44.5 and run flutter doctor -v.
3. From the repository root run bash ios_app/scripts/setup-ios.sh.
4. Open Simulator and run cd ios_app, followed by flutter run --flavor testing --dart-define=TRACKX_STREAM=testing --dart-define=TRACKX_ENV=mock. Select an iPhone simulator.
5. For device testing configure a development team in Xcode and select the Testing scheme. Live production requires the additional Firebase and signing steps.

[Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)
