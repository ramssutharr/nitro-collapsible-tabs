# Profile tabs example

This NitroUI 0.3 app uses the package in this checkout. It renders a profile with six tabs that cover the package's behaviours:

- Posts and Reels: long recycling `TabList` feeds. Reels mounts lazily.
- Photos: a `TabScrollView` grid.
- Likes and Tagged: short pages that still collapse the header.
- About: the target of the "Jump to About" button (`setIndex` without animation).

The header has a cover that stretches and drifts with `onHeaderOffsetChange`, an avatar that shrinks, and a horizontal chip strip that keeps its own swipe. Its buttons call `collapse()` and `expand()`, and toggle `collapseMode`, `pinTabBar` and `headerMinHeight` (the search bar). Pull down to refresh. Tap the active tab to scroll back to the top. The "Back to top" pill appears through `onScrollOffsetChange`.

```sh
cd example
bun install
bun run ios --device <simulator-id> --release
# Or use the Android emulator or device serial.
bun run android --device <adb-serial> --release
```

Use Xcode 27 for iOS. Android uses JDK 17, SDK 36, NDK 29.0.14206865, CMake 3.22.1, and an `ANDROID_HOME` pointing to the SDK.

## Checks

The iOS UI tests cover:

- collapsing and pinning
- a short tab and a swipe keeping the header collapsed
- tapping the active tab to scroll to the top
- dragging the header
- the imperative API
- direction mode with a scrolling tab bar
- pull-to-refresh

Run them after building the release app:

```sh
xcodebuild -project ios/NitroUI.xcodeproj -scheme NitroUI -configuration Release \
  -destination 'platform=iOS Simulator,id=<simulator-id>' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

To also write a PNG per step, prefix the command with `TEST_RUNNER_SCREENSHOT_DIR=<dir>`.

On Android, `benchmark/android_checks.py` drives the installed release app through the same behaviours over adb, plus pull-to-refresh from the header. It saves a screenshot per step:

```sh
python3 benchmark/android_checks.py --serial <adb-serial> --out /tmp/nitro-tabs-checks
```

## Frame timing on Android

`benchmark/android.py` collapses the header, switches to Likes and back, expands the header again, and reports `dumpsys gfxinfo` frame timing after five cycles:

```sh
python3 benchmark/android.py --serial <adb-serial> > /tmp/nitro-tabs-android-framestats.txt
```

Emulator results describe the local development setup. To compare performance, use hardware with a release build.
