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

## Release example measurements

Measured on an Apple M1 Pro with NitroUI 0.3.0 and package 0.1.0.

| Target | Workload | Observed |
| --- | --- | --- |
| iPhone 18 Pro simulator, iOS 27.0 | Three XCTest iterations of three scroll-and-switch cycles | 14.38 s mean per iteration (11.85, 19.29, 11.99 s) |
| Pixel 8 emulator, Android API 37, Apple M1 Pro host GPU | Five cycles after resetting `gfxinfo` | 490 frames, 35 janky (7.14%), 17 ms p50, 32 ms p95 |
| Pixel 8 emulator, Android API 37, software renderer | Five cycles after resetting `gfxinfo` | 290 frames, 188 janky (64.83%), 38 ms p50, 117 ms p95 |

Both targets passed the profile-collapse, pinned-bar, tab-switch, and header-reopen checks. The iOS sample includes XCTest gesture and idle waits. Instruments reports that its Animation Hitches instrument is unavailable on this simulator. The software-rendered Android run used SwiftShader. The second run used the host GPU with the same release APK and workload.
