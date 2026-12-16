// ============================================================================
// TWLegacyViewController — "Tweaks" section of the ios12 build.
//
// On a jailbroken iOS 12 device the jailbreak's injector (Cydia Substrate,
// or Substitute / libhooker depending on the jailbreak) already loads tweaks
// into apps, so TrollBox's TrollStore injector (TrollFools method — its
// binaries need iOS 14+) is not shipped. This screen points to the jailbreak
// equivalent instead: package manager, MobileSubstrate/DynamicLibraries,
// and Choicy / libhooker-configurator for per-app control.
// ============================================================================
#import <UIKit/UIKit.h>

@interface TWLegacyViewController : UITableViewController
@end
