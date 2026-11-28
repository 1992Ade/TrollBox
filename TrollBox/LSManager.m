#import "LSManager.h"
#import "LSPrivate.h"

@implementation LSManager

static CLSimulationManager *sSim = nil;
static BOOL sActive = NO;
static CLLocationCoordinate2D sLast = {0, 0};

+ (CLSimulationManager *)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sSim = [[CLSimulationManager alloc] init];
    });
    return sSim;
}

// Posts the darwin notification iOS listens for to re-evaluate automatic
// time-zone updates — keeps the clock + Weather coherent with the fake
// coordinates.
+ (void)postTZNotification {
    CFNotificationCenterPostNotificationWithOptions(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("AutomaticTimeZoneUpdateNeeded"),
        NULL, NULL, kCFNotificationDeliverImmediately);
}

#pragma mark - Legacy API

+ (void)startWithLocation:(CLLocation *)location {
    CLSimulationManager *s = [self shared];
    [s stopLocationSimulation];
    [s clearSimulatedLocations];
    [s appendSimulatedLocation:location];
    [s flush];
    [s startLocationSimulation];
    sActive = YES;
    sLast = location.coordinate;
    [self postTZNotification];
}

+ (void)stop {
    [self stopSimulation];
}

+ (BOOL)isActive { return sActive; }

#pragma mark - 2.0.7 higher-level API

+ (void)startSimulationAt:(CLLocationCoordinate2D)coord
                 altitude:(double)altitude {
    CLLocation *loc = [[CLLocation alloc]
        initWithCoordinate:coord
                  altitude:altitude
        horizontalAccuracy:5
          verticalAccuracy:5
                    course:0
                     speed:0
                 timestamp:[NSDate date]];
    [self startWithLocation:loc];
}

// setCoord: pushes a new simulated point while a simulation is already
// running. Used by the joystick, route, timer and bookmark drivers.
// CLSimulationManager keeps an internal buffer — we clear it each call
// so the user's latest intent wins instead of queueing stale points.
+ (void)setCoord:(CLLocationCoordinate2D)coord altitude:(double)altitude {
    CLSimulationManager *s = [self shared];
    if (!sActive) {
        [self startSimulationAt:coord altitude:altitude];
        return;
    }
    CLLocation *loc = [[CLLocation alloc]
        initWithCoordinate:coord
                  altitude:altitude
        horizontalAccuracy:5
          verticalAccuracy:5
                    course:0
                     speed:0
                 timestamp:[NSDate date]];
    [s clearSimulatedLocations];
    [s appendSimulatedLocation:loc];
    [s flush];
    sLast = coord;
}

+ (void)stopSimulation {
    CLSimulationManager *s = [self shared];
    [s stopLocationSimulation];
    [s clearSimulatedLocations];
    [s flush];
    sActive = NO;
    [self postTZNotification];
}

+ (BOOL)isSimulating { return sActive; }

+ (CLLocationCoordinate2D)simulatedCoordinate { return sLast; }

@end
