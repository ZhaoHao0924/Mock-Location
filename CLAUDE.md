# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A SwiftUI iOS app (deployment target 15.0) that drives the system location-simulation
queue through the private `CLSimulationManager` API. It only works when installed by
TrollStore, because the `com.apple.locationd.simulation` entitlement cannot be granted
by an Apple-issued profile. The build is therefore deliberately **unsigned** —
`CODE_SIGNING_ALLOWED=NO` plus an ad-hoc `codesign -s -` pass — and TrollStore applies
the real installation signature.

All UI text is Chinese. Bundle ID `com.personal.mocklocation`, app group
`group.com.personal.mocklocation`.

## Build, test, and the Windows reality

**This workstation is Windows and has no Xcode, `xcodebuild`, `xcodegen`, or `pod`.**
Nothing here compiles locally. The real verification loop is GitHub Actions
(`.github/workflows/build-ios.yml`, macOS-14 runner) on push to `master`; check runs
with `gh run list` / `gh run view` against `ZhaoHao0924/Mock-Location`. Expect to reason
about Swift/ObjC correctness by reading, then confirm via CI.

On macOS:

```bash
bash Scripts/build-trollstore-ipa.sh   # xcodegen → pod install → xcodebuild → codesign → MockLocation.ipa
```

`MockLocation.xcodeproj`, `MockLocation.xcworkspace`, and `Pods/` are generated and
gitignored. Sources are picked up by directory from `project.yml`, so **new files need
no project edits** — just put them under `MockLocation/`, `ShareExtension/`, `Shared/`,
or `Tests/`.

Tests (`Tests/RouteInterpolatorTests.swift`, the only test target) are wired into the
`MockLocation` scheme but **CI never runs them** — the workflow builds `-sdk iphoneos`
only, so the simulator path below is documented rather than exercised:

```bash
xcodebuild test -workspace MockLocation.xcworkspace -scheme MockLocation \
  -destination 'platform=iOS Simulator,name=iPhone 15'
# single test
xcodebuild test -workspace MockLocation.xcworkspace -scheme MockLocation \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  -only-testing:MockLocationTests/RouteInterpolatorTests/testDistanceIsSymmetric
```

The build script is more than a compile: it asserts the *signed* entitlement blob
carries `com.apple.locationd.simulation`, `platform-application`,
`com.apple.private.security.no-sandbox`, `com.apple.private.security.storage.AppDataContainers`,
and both IOKit user-client class names; it validates `AMap.bundle` contents and that
`bundleVersion.txt` equals the `amap_sdk_version` variable; and it verifies the IPA
layout. Changing the AMap pod version in `Podfile` means changing `amap_sdk_version`
in the script too.

## Architecture

**One source of truth.** `LocationRepository.selectedCoordinate` (+ `selectedTitle`)
is the single selected place, always in **WGS-84**. Every screen reads and writes it;
nothing else holds selection state. `LocationRepository`, `LocationSimulationService`,
and `CurrentLocationProvider` are `@StateObject`s created in `MockLocationApp` and the
first two are injected as environment objects. Persistence is JSON in `UserDefaults`.

**Simulation path.** `LocationSimulationService` (state machine: `idle` / `active` /
`unavailable` / `failed`) → `PrivateLocationBridge` (`.mm`) → `objc_msgSend` on
`CLSimulationManager`. The bridge resolves everything at runtime (`NSClassFromString`,
`respondsToSelector:` over `requiredSelectors`, `dlsym` for `SecTaskCreateFromSelf`) so
an unsupported OS or a missing entitlement fails closed with a Chinese message rather
than crashing. **The manager is a `dispatch_once` process-lifetime singleton** — a fresh
instance per call was a real bug: start and stop addressed different objects and
locationd lost its client the moment `startWithLocations:` returned.

**Three map providers, three coordinate systems, one style enum.** 高德
(`LocationAMapSDKView`, AMap3DMap-NO-IDFA) works in GCJ-02; 百度
(`LocationBaiduSDKView`, BaiduMapKit) works in BD09LL; both cross through
`ChinaCoordinateConverter` and both require a user-supplied iOS key bound to this
exact Bundle ID (百度 calls it 安全码), entered in Settings and stored plaintext in
`UserDefaults` — **no key is embedded**, and with no key the dashboard shows a
placeholder instead of a map. 苹果地图 (`LocationAppleMapView`, MapKit) needs no
key and deliberately performs **no** conversion: MapKit's coordinate API is
WGS-84 and it applies the China display shift to its own tiles internally, so
converting here would shift every pin twice.

`MapSource` and `MapDisplayStyle` (both in `Models/MapSource.swift`) drive the
two segmented pickers. Only MapKit has a native hybrid type — `MAMapType` and
`BMKMapType` do not — so on 高德 and 百度, 混合 is satellite imagery with the base
map's label layer on and 卫星 is the same imagery with it off
(`MAMapView.isShowsLabels` / `BMKMapView.showMapPoi`). Each provider view owns a
file-private `MapDisplayStyle` extension mapping the enum onto its SDK.

Style is intentionally **not** part of `mapViewIdentity`: every provider applies
a mode change live in `updateUIView`, and rebuilding the native view instead
would restart 百度's auth round and 高德's load watchdog.

Both 高德 and 百度 read a tapped point from an SDK delegate callback; MapKit has no
equivalent, so `LocationAppleMapView` installs tap and long-press recognizers and
declines touches that start on an `MKAnnotationView` so the pin stays draggable.

Each provider's coordinator implements the same non-obvious invariant: `mapOriginCoordinate`
records what the map itself just published, so the SwiftUI round-trip does not recenter
the camera and yank the view out from under the finger that tapped. Selections from
search, favorites, coordinate entry, or a share *do* recenter, because they may be off
screen. All three provider views repeat this logic — keep them in step.

**SDK start ordering is load-bearing, not incidental.** 高德 is configured in
`MockLocationApp.init()` (the key must reach `AMapServices` before the first map view).
百度 is started from `.onAppear` instead — started from `init`, its async auth verdict
was observed never to arrive on-device. `BMKMapManager` must stay alive for the process;
`BaiduSDKConfiguration.restartIfAuthStalled()` exists because the verdict callback can
go missing entirely, and recreating the map view (source switch / 刷新) is the retry
gesture. Neither SDK honors a changed key without a full app relaunch — the save flow
says so explicitly.

**Returning to the real location.** After a stop, `CurrentLocationProvider.requestFresh(after:)`
filters on `CLLocation.timestamp`, because locationd replays the mocked fix with current
timestamps and keeps the last one cached; only a measurement taken after the stop proves
to be the real position. Launch centering uses `requestOnce` (cached fix, wants speed).
The stop is broadcast via the `.simulationDidStop` notification so any screen can
trigger it. Both paths abandon their result if the user picked another place while waiting.

**Share handoff is dual-delivery.** `ShareViewController` extracts a coordinate from an
`MKMapItem`, a URL, or a regex over text; writes a `SharedLocationPayload` into the
app-group defaults; *and* opens `mocklocation://set?lat=&lon=&title=`. The app consumes
whichever arrives (`consumePendingSharedLocation` on appear, `consumeLocationURL` from
`onOpenURL`).

## Entitlements are the hard part

`MockLocation/MockLocation.entitlements` is heavily commented and those comments encode
expensive debugging — read them before touching it. The short version: `no-sandbox` is
required by the location bridge but costs the app write access to its own data container
(hence `storage.AppDataContainers`) and GPU access; GPU comes back only via
`com.apple.security.exception.iokit-user-client-class` with `AGXDeviceUserClient` and
`IOSurfaceRootUserClient` as **values** (as bare boolean keys they were inert, and the
build script's old assertion passed trivially); ad-hoc signing has no team ID, so
`application-identifier` is the bare bundle ID, without which every keychain call fails
`-34018`.

Because Metal can still be denied, `AMapMapViewFactory.prepareSDK` never hands Metal to
the SDK when `MTLCreateSystemDefaultDevice()` returns nil, and Settings exposes a manual
renderer toggle (Metal → GLES) that needs a full app restart.

## Conventions and traps

- `AMapMetalEnabledDefaultsKey` is declared twice — `AMapMapViewFactory.m` and
  `AMapSDKConfiguration.metalEnabledDefaultsKey`. They must stay identical.
- 百度's long-press delegate method is spelled `mapview(_:onLongClick:)` with a lowercase
  `view`; that is the SDK's own selector. Every `BMKGeneralDelegate` method carries an
  explicit `@objc` so a selector mismatch can't silently drop callbacks.
- Some Chinese literals are written as `\u{...}` escapes and others as plain text; both
  forms coexist and are equivalent.
- `isApplied` / `isStarted` mean "the key was handed to the SDK", never "the provider
  accepted it" — validation is a network round trip reported through delegates.
- `MapDashboardView` still threads a `mapError` binding into the 高德 view, but the error
  banner was removed; the value is currently written and never displayed.
- `PROGRESS.md` has drifted: it describes a key-free raster tile path
  (`LocationMapProviderView`, `AMapWebMercator`) that no longer exists, and its
  "Next session" plan is obsolete. Trust the code.
- New ObjC types exposed to Swift go through `MockLocation-Bridging-Header.h`.
