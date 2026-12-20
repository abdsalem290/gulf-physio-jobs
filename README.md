# NetPulse Optimizer

Cross-platform Wi-Fi and internet optimizer for **Android 10+, iOS 15+, Windows 10 and Windows 11**, built with Flutter.

This branch holds only NetPulse; it is unrelated to the Gulf physiology jobs app on `main`.

- App source: [`netpulse/`](netpulse/)
- Cloud builds: [`.github/workflows/netpulse-build.yml`](.github/workflows/netpulse-build.yml) builds the Android APK/AAB, the Windows installer (Inno Setup EXE, portable ZIP, Store MSIX) and an unsigned iOS IPA, then publishes them as a GitHub pre-release.

## Build locally

```bash
cd netpulse
flutter pub get
flutter test
flutter build apk --release          # Android
flutter build windows --release      # Windows (on Windows), then: iscc windows/installer/netpulse.iss
flutter build ios --release          # iOS (on macOS with Xcode and an Apple team)
```

## iOS signing

Apple only installs signed apps. Options:
1. **TestFlight / App Store (recommended):** Apple Developer Program (99 USD/year). In Xcode open `ios/Runner.xcworkspace`, set your Team, enable the capabilities *Access Wi-Fi Information* and *Network Extensions > DNS Settings*, then Product > Archive > Distribute.
2. **Sideload the unsigned IPA** with Sideloadly or AltStore using your Apple ID. A free Apple ID re-signs for 7 days and cannot grant the DNS Settings entitlement, so the encrypted DNS feature is unavailable in that mode; diagnostics still work.
