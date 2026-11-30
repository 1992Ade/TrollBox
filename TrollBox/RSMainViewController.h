#import <UIKit/UIKit.h>

// ResSetter — display resolution multiplier (2.1.0).
//
// Write path = haoict's ResolutionSetterSwift 1.1 (TrollStore version),
// reproduced from its binary:
//   1. write {canvas_width, canvas_height} to
//      /private/var/tmp/com.haoict.iokit.IOMobileGraphicsFamily/com.apple.iokit.IOMobileGraphicsFamily.plist
//   2. replace /var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist
//      with a symlink to it (relative: ../../../tmp/…)
//   3. killall cfprefsd + backboardd (bundled TrollStore killall).
// /var/tmp is wiped at every boot, so a reboot ALWAYS restores the native
// resolution — the system file is never written permanently.
//
// TrollBox additions: factor slider + ON/OFF toggle, the native size saved
// once (never overwritten), and re-applying the chosen size when TrollBox
// launches after a reboot (with a countdown that lets you cancel).
@interface RSMainViewController : UIViewController
// Called from TBAppDelegate at launch.
+ (void)reapplyResolutionAtLaunchIfNeeded;
@end
