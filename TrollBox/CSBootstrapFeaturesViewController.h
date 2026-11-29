#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Sub-menu for ClearShot features that require a Bootstrap-class install
// (Control Center modules, SpringBoard dylib injection for native gesture
// bypass, video record params). Every row is greyed when Bootstrap isn't
// detected, with a footer explaining how to activate.
@interface CSBootstrapFeaturesViewController : UITableViewController
@end

NS_ASSUME_NONNULL_END
