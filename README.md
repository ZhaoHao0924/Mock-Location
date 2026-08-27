# MockLocation

MockLocation is a personal-use iOS location simulator for TrollStore-capable
devices. It is an original implementation of the common workflow used by
TrollStore location tools: choose a point on a map, receive a point from an
Apple Maps share action, and control the system location-simulation queue.

## What is included

- Map long-press selection, coordinate entry, and Apple Maps search
- 高德 / 百度 / 苹果 map sources, each with standard, satellite, and hybrid modes
- Start and stop controls backed by `CLSimulationManager`
- Saved places, recent locations, and JSON persistence
- Route waypoints with distance-based interpolation and configurable speed
- An Apple Maps Share extension for handoff into the app
- A status/settings view and a small unit-test target for route math

## Important platform boundary

Global location simulation is not available to normal App Store applications.
The live bridge in this project requires the private
`com.apple.locationd.simulation` entitlement, which is why it is intended for
installation through TrollStore on a device you control. A standard Xcode or
App Store signature will compile the UI but cannot grant this capability.

The app deliberately uses its own name and assets; it does not copy TrollLoc
branding, source code, or binaries.

## Build on macOS

1. Install Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and [CocoaPods](https://cocoapods.org/).
2. Run `bash Scripts/build-trollstore-ipa.sh` in this directory.
3. Install the generated `MockLocation.ipa` with TrollStore.

The build script compiles without a developer signature because Apple-issued
development profiles cannot carry the private location-simulation entitlement.
TrollStore applies its own installation signature. The development target is
iOS 15. The private bridge checks for the required runtime selectors before it
changes any location state, so unsupported OS versions fail closed.

## Map rendering

Three map sources are selectable, each with 标准 / 卫星 / 混合 modes. Tap the map to
move the pin, or press and hold the pin to drag it.

- 高德 renders through the native AMap 3D SDK. It requires an API Key whose
  platform is iOS and whose bound Bundle ID is exactly
  `com.personal.mocklocation`, entered under Settings > 高德地图.
- 百度 renders through the native BaiduMapKit SDK. It requires an AK created as
  an iOS application whose 安全码 is the same Bundle ID, entered under
  Settings > 百度地图.
- 苹果 renders through MapKit and needs no key.

Only MapKit has a native hybrid map type. On 高德 and 百度, 混合 is satellite
imagery with the base map's label layer left on, and 卫星 is the same imagery
with it switched off.

The two native SDKs need GPU access, which under an ad-hoc TrollStore signature
comes from `com.apple.security.exception.iokit-user-client-class` in the
entitlements. Without it `MTLCreateSystemDefaultDevice()` returns nil and the
base map stays blank while the 高德 logo still draws. Settings reports the
renderer and whether a Metal device is creatable.

## Project layout

- `MockLocation/` - main SwiftUI application and Objective-C runtime bridge
- `ShareExtension/` - Apple Maps / URL share action
- `Shared/` - app-group payload shared by both targets
- `Tests/` - route interpolation tests
- `project.yml` - XcodeGen project definition
- `Scripts/` - unsigned TrollStore IPA build script
