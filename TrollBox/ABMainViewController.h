// ============================================================================
// ABMainViewController — Ad Blocking.
//
// Port of MYbloXX for iOS (pegakmupyem/myxxdev) with the blocklists
// embedded locally (nothing fetched over HTTP at install time). Two
// strength modes (Standard / No temptation), optional local allow/block
// lists, and a supervision toggle sharing TBSupervisionManager with the
// Supervise tab. Facebook/Instagram login is always allowed. Generates the
// .mobileconfig on-device, installs silently via MCProfileConnection
// (com.apple.managedconfiguration.profiled-access).
// ============================================================================

#import <UIKit/UIKit.h>

@interface ABMainViewController : UITableViewController
@end
