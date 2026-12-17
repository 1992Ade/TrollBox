// ============================================================================
// LSMainViewController — "LocSim" section below iOS 15.
//
// iOS 15+ shows Andromeda's SwiftUI LocSim screen (LocSimUI.dylib). SwiftUI
// isn't there on iOS 12 and that screen needs iOS 15, so this is a UIKit
// replica of the SAME screen (LocSimUI/Andromeda/LocSimView.swift +
// CustomMapView.swift + FavoritesView.swift): same buttons in the same
// order, same sizes and colours, same alerts, and the same UserDefaults
// keys — the pin, the running spoof and the favourites survive exactly like
// on iOS 15.
// ============================================================================

#import <UIKit/UIKit.h>

@interface LSMainViewController : UIViewController
@end
