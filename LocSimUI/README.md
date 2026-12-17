# LocSimUI — Andromeda LocSim inside TrollBox

The LocSim section is the LocSim screen of **Andromeda** by son3ra1n
(https://github.com/Son3ra1n/Andromeda, GPL-3.0), reused as-is:

- `Andromeda/` — every file of `Geranium/LocSim/` (+ `BookMark/`) from
  Andromeda commit `bc1e1d3c0646cf03d99d3975c000c49d478bf2a8`.
  Only changes: `import AlertKit` commented out (AlertKit is compiled into
  the same module), the Xcode `#Preview` compiled out, and the
  **TrollBox additions** marked in `CustomMapView.swift`
  (long-press pin + recenter button).
- `AndromedaSupport.swift` — the few Andromeda helpers those files use
  (`AppSettings`, `UIApplication.alert/confirmAlert/TextFieldAlert`,
  `successVibrate`), copied verbatim.
- `AlertKit/` — **AlertKit 5.1.10** by Ivan Vorobei / sparrowcode
  (https://github.com/sparrowcode/AlertKit, MIT, see `AlertKit/LICENSE`),
  the version Andromeda resolves (`upToNextMajor 5.1.8`).
- `TBLocSimHost.swift` — TrollBox glue exposing the SwiftUI view to the
  Objective-C app.

Built by the Makefile into `TrollBox.app/Frameworks/LocSimUI.dylib`
(iOS 15+, like Andromeda). Below iOS 15 (iOS 14, and the iOS 12 build)
TrollBox shows `TrollBox/LSMainViewController.m`, a UIKit replica of the same
screen: same buttons, favourites and UserDefaults keys.
