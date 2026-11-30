//
//  TBLocSimHost.swift — TrollBox glue (not part of Andromeda).
//
//  The Andromeda LocSim UI is built into its own dylib (LocSimUI.dylib,
//  embedded in TrollBox.app/Frameworks) and loaded on demand. The
//  Objective-C side finds this class with NSClassFromString(@"TBLocSimHost")
//  and calls +makeViewController, so no generated Swift header is needed.
//

import SwiftUI
import UIKit

@objc(TBLocSimHost)
public final class TBLocSimHost: NSObject {
    @objc public static func makeViewController() -> UIViewController {
        let vc = UIHostingController(rootView: LocSimView())
        vc.title = "LocSim"
        return vc
    }
}
