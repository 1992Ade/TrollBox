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
        ignoreKeyboard(vc)
        return vc
    }

    // The keyboard goes over the map: nothing on the screen moves. The hosting
    // view is told not to follow the keyboard at all.
    private static func ignoreKeyboard<Content: View>(_ vc: UIHostingController<Content>) {
        if #available(iOS 16.4, *) {
            vc.safeAreaRegions = .container
            return
        }
        // Before iOS 16.4 there is no setting for it: this one view gets a
        // subclass whose answer to "the keyboard shows" is to do nothing.
        guard let view = vc.view, let cls = object_getClass(view) else { return }
        let show = NSSelectorFromString("keyboardWillShowWithNotification:")
        guard let method = class_getInstanceMethod(cls, show) else { return }
        let name = "TBStill_" + String(cString: class_getName(cls))
        if let made = objc_getClass(name) as? AnyClass { object_setClass(view, made); return }
        guard let still = objc_allocateClassPair(cls, name, 0) else { return }
        let nothing: @convention(block) (AnyObject, AnyObject) -> Void = { _, _ in }
        class_addMethod(still, show, imp_implementationWithBlock(nothing), method_getTypeEncoding(method))
        objc_registerClassPair(still)
        object_setClass(view, still)
    }
}
