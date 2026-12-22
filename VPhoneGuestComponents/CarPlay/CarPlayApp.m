// The CarPlay app: a car for CarKit to find. The session is a real CARSession
// whose answers come from here instead of from an accessory.

#import "CarPlayPrivate.h"
#include <stdlib.h>

static id vpCar;
static NSDictionary *vpCarProperties;
static uint64_t vpStartedUnder;
static int vpAppToken;
static IMP vpOriginalUpdateSession, vpOriginalEndpointValue, vpOriginalReady, vpOriginalAuthenticated,
    vpOriginalActivated, vpOriginalSiriEnabled;

// What an accessory reports when it connects.
static NSDictionary *vpDescribeCar(NSString *displayID) {
    NSDictionary *pixels = @{@"Width": @(VP_CARPLAY_WIDTH), @"Height": @(VP_CARPLAY_HEIGHT)};
    NSDictionary *area = @{@"X": @0, @"Y": @0, @"Width": @(VP_CARPLAY_WIDTH), @"Height": @(VP_CARPLAY_HEIGHT)};
    return @{
        @"ID": @"vphone-car", @"StartSessionWithHostRequestIdentifier": @"vphone-session",
        @"Name": @"vphone", @"Model": @"Virtual", @"Manufacturer": @"vphone", @"TransportType": @"USB",
        @"RightHandDrive": @NO, @"NightMode": @NO, @"LimitedUI": @NO,
        @"ScreenInfo": @[@{
            @"ScreenID": displayID, @"ScreenPixelSize": pixels,
            // Millimetres.
            @"ScreenPhysicalSize": @{@"Width": @178, @"Height": @100},
            @"ScreenMaxFPS": @60, @"IsLimitedUI": @NO, @"IsNightMode": @NO,
            @"ScreenViewAreas": @[@{
                @"ViewArea": area, @"SafeArea": area,
                @"ViewAreaTransitionControl": @NO, @"viewAreaStatusBarEdge": @0,
            }],
        }],
    };
}

static BOOL vpSetIvar(id object, const char *name, id value) {
    Ivar ivar = value ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    if (!ivar) return NO;
    object_setIvarWithStrongDefault(object, ivar, value);
    return YES;
}

static id vpMakeCar(unsigned long long options) {
    NSString *displayID = vpCarPlayRead(vpCarPlayDisplay(), "uniqueId");
    if (![displayID isKindOfClass:NSString.class]) { vpCarPlayLog(@"car: no display"); return nil; }
    vpCarProperties = vpDescribeCar(displayID);
    // CARSession's own initializer wants an accessory endpoint, so the two
    // things it would have built from one are put in place directly.
    id car = VP_CALL(id)([objc_getClass("CARSession") alloc], sel_registerName("init"));
    id observers = VP_CALL(id, id)([objc_getClass("CARObserverHashTable") alloc],
        sel_registerName("initWithProtocol:"), objc_getProtocol("CARSessionObserving"));
    id configuration = VP_CALL(id, unsigned long long, id)([objc_getClass("CARSessionConfiguration") alloc],
        sel_registerName("initWithSessionStatusOptions:propertySupplier:"), options,
        ^id(NSString *key) { return vpCarProperties[key]; });
    NSArray *screens = vpCarPlayRead(configuration, "screens");
    if (!screens.count || !vpSetIvar(car, "_observers", observers) || !vpSetIvar(car, "_configuration", configuration)) {
        vpCarPlayLog(@"car: CARSession has changed");
        return nil;
    }
    // An accessory picks the view area after connecting. Until one is current
    // the dock and wallpaper have no size and the screen stays black.
    for (id screen in screens)
        VP_CALL(void, id)(screen, sel_registerName("setCurrentViewArea:"),
            [vpCarPlayRead(screen, "viewAreas") firstObject]);
    return car;
}

// The app creates a CARSessionStatus and then registers for its news, which is
// not repeated for a late observer. An accessory takes longer than that to
// connect; this car would not. The main queue is free once the app has done both.
static void vpAnnounceCar(id status) {
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_async(VP_CALL(id)(object_getClass(status), sel_registerName("sessionUpdatesQueue")), ^{
            VP_CALL(void, id)(status, sel_registerName("_sessionUpdatesQueue_notifyDidConnectSession:"), vpCar);
            notify_set_state(vpAppToken, vpStartedUnder);
            vpCarPlayLog(@"car: connected");
        });
    });
}

static void vpUpdateSession(id self, SEL selector) {
    if (vpCarPlayRead(self, "session")) return;
    @try {
        if (!vpCar)
            vpCar = vpMakeCar(VP_CALL(unsigned long long)(self, sel_registerName("sessionStatusOptions")));
        if (!vpCar) return;
        VP_CALL(void, id)(self, sel_registerName("setSession:"), vpCar);
        vpAnnounceCar(self);
    } @catch (NSException *exception) {
        vpCarPlayLog([NSString stringWithFormat:@"car: %@", exception.reason]);
    }
}

static id vpEndpointValue(id self, SEL selector, CFStringRef key) {
    if (self == vpCar) return vpCarProperties[(__bridge NSString *)key];
    return ((id (*)(id, SEL, CFStringRef))vpOriginalEndpointValue)(self, selector, key);
}

#define VP_YES_FOR_CAR(name, original) \
    static BOOL name(id self, SEL selector) { \
        return self == vpCar || ((BOOL (*)(id, SEL))original)(self, selector); \
    }
VP_YES_FOR_CAR(vpReady, vpOriginalReady)
VP_YES_FOR_CAR(vpAuthenticated, vpOriginalAuthenticated)
VP_YES_FOR_CAR(vpActivated, vpOriginalActivated)

// CarPlay shows only a lock-out screen while Siri is off, and a guest without
// an Apple Account has no way to turn it on.
static BOOL vpSiriEnabled(id self, SEL selector) { return YES; }

void vpCarPlayInstallApp(void) {
    static int status;
    if (notify_register_dispatch(VP_CARPLAY_STATUS, &status, dispatch_get_main_queue(), ^(int token) {
        // CarKit reads the car once, so neither turning the display off nor
        // turning it on under an app that started without it can be undone in
        // place. The next session launches a new one.
        exit(0);
    }) != NOTIFY_STATUS_OK) return;
    vpStartedUnder = VPhoneCarPlayGetState(status);
    if (!VPhoneCarPlayIsOn(vpStartedUnder)) return;
    notify_register_check(VP_CARPLAY_APP, &vpAppToken);
    const VPCarPlayHook hooks[] = {
        {"CARSessionStatus", "_sessionUpdatesQueue_updateSession", "v16@0:8",
            (IMP)vpUpdateSession, &vpOriginalUpdateSession},
        {"CARSessionStatus", "_sessionUpdatesQueue_notifyDidConnectSession:", "v24@0:8@16", NULL, NULL},
        {"CARSession", "_endpointValueForKey:", "@24@0:8^{__CFString=}16", (IMP)vpEndpointValue, &vpOriginalEndpointValue},
        {"CARSession", "_sessionReady", "B16@0:8", (IMP)vpReady, &vpOriginalReady},
        {"CARSession", "isAuthenticated", "B16@0:8", (IMP)vpAuthenticated, &vpOriginalAuthenticated},
        {"CARSession", "isActivated", "B16@0:8", (IMP)vpActivated, &vpOriginalActivated},
        {"DBSiriMonitor", "siriEnabled", "B16@0:8", (IMP)vpSiriEnabled, &vpOriginalSiriEnabled},
    };
    vpCarPlayInstallHooks(hooks, sizeof(hooks) / sizeof(*hooks));
}
