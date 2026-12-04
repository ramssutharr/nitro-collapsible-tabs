# Profile tabs example

This NitroUI 0.3 app uses the package in this checkout. It renders a profile header above a 24-row Posts tab and a short, two-row Likes tab.

```sh
cd example
bun install
bun run ios --device <simulator-id> --release
# Or use the Android emulator or device serial.
bun run android --device <adb-serial> --release
```

Use Xcode 27 for iOS. Android uses JDK 17, SDK 36, NDK 29.0.14206865, CMake 3.22.1, and an `ANDROID_HOME` pointing to the SDK.

## Benchmark the installed release app

The workload scrolls until the profile header collapses, switches to Likes and back to Posts, and scrolls back to the expanded header. The checks also verify that the pinned bar stays in place across tab switches.

```sh
# iOS. Run from example/ after bun install.
xcodebuild -project ios/NitroUI.xcodeproj -scheme NitroUI -configuration Release \
  -destination 'platform=iOS Simulator,id=<simulator-id>' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test

# Android. Run from example/ after installing the release build.
python3 benchmark/android.py --serial <adb-serial> > /tmp/nitro-tabs-android-framestats.txt
```

The iOS UI test records XCTest hitch metrics and wall time over three measured iterations, each running three cycles. Android reports `dumpsys gfxinfo` frame timing after five cycles by default. Simulator and emulator results describe the local development setup. Use hardware with a release build to compare device performance.
