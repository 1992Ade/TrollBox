// ============================================================================
// LSManager — thin wrapper over the private CLSimulationManager.
// Kept as a shared single instance so start / set / stop pair up.
// ============================================================================

#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LSManager : NSObject

// Legacy API used by the first LocSim builds.
+ (void)startWithLocation:(CLLocation *)location;
+ (void)stop;
+ (BOOL)isActive;

// 2.0.7 — higher-level API used by the FloatingQuickMenu drivers
// (Joystick, Route, Timer, Bookmarks, App profiles). All of these
// write to the same underlying CLSimulationManager; whichever source
// wrote last wins, same convention as Andromeda.
+ (void)startSimulationAt:(CLLocationCoordinate2D)coord
                 altitude:(double)altitude;
+ (void)setCoord:(CLLocationCoordinate2D)coord
         altitude:(double)altitude;
+ (void)stopSimulation;
+ (BOOL)isSimulating;
+ (CLLocationCoordinate2D)simulatedCoordinate;

@end

NS_ASSUME_NONNULL_END
