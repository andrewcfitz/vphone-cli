// backboardd: the car's render display, and the phone's one digitizer lent to
// it for the length of a touch.

#import "CarPlayPrivate.h"
#include <dlfcn.h>
#include <time.h>

typedef struct __IOHIDEvent *IOHIDEventRef;
extern uint32_t IOHIDEventGetType(IOHIDEventRef event);
extern CFIndex IOHIDEventGetIntegerValue(IOHIDEventRef event, uint32_t field);
// IOHIDEventTypes.h: kIOHIDEventTypeDigitizer, kIOHIDEventFieldDigitizerTouch.
#define VP_HID_DIGITIZER 11u
#define VP_HID_DIGITIZER_TOUCH ((VP_HID_DIGITIZER << 16) | 9u)

static id vpCarDisplay;
static BOOL vpCarDisplayOn;
static _Atomic long long vpHeldTag;
static int vpCarStatusToken, vpCarTouchToken;
static IMP vpOriginalDetectDisplays, vpOriginalSetTag, vpOriginalDisplayUUID, vpOriginalDigitizerState, vpOriginalProcessEvent;

// MARK: - The display

// Added disabled and untagged while the render server detects its displays, so
// every client has it in the inventory it reads at start.
static void vpDetectDisplays(id self, SEL selector) {
    ((void (*)(id, SEL))vpOriginalDetectDisplays)(self, selector);
    if (vpCarDisplay) return;
    @try {
        id display = VP_CALL(id, id)(
            [objc_getClass("CAWindowServerVirtualDisplay") alloc], sel_registerName("initWithOptions:"), @{
                @"kCAVirtualDisplayWidth": @VP_CARPLAY_WIDTH, @"kCAVirtualDisplayHeight": @VP_CARPLAY_HEIGHT,
                // Inches: a common 8-inch head unit.
                @"kCAVirtualDisplayPhysicalWidth": @7.0, @"kCAVirtualDisplayPhysicalHeight": @3.94,
                @"kCAVirtualDisplayUpdateRate": @60, @"kCAVirtualDisplayName": @VP_CARPLAY_DISPLAY_NAME,
            });
        if (!display) { vpCarPlayLog(@"display: initializer returned nil"); return; }
        VP_CALL(void, id)(self, sel_registerName("addDisplay:"), display);
        VP_CALL(void, long long)(display, sel_registerName("setTag:"), 0);
        VP_CALL(void, BOOL)(display, sel_registerName("setEnabled:"), NO);
        vpCarDisplay = display;
    } @catch (NSException *exception) {
        vpCarPlayLog([NSString stringWithFormat:@"display: %@", exception.reason]);
    }
}

// The connection tag the guest itself calls "car"; FrontBoard gives a display
// with it the Car identity. The CarPlay Instruments tag follows it.
static long long vpCarTag(void) {
    NSString *(*describe)(NSUInteger) = dlsym(RTLD_DEFAULT, "NSStringFromBKSDisplayTags");
    for (unsigned int bit = 0; describe && bit < 24; bit++) {
        NSString *label = describe((NSUInteger)1 << bit);
        if ([label rangeOfString:@"car" options:NSCaseInsensitiveSearch].location != NSNotFound) return 1LL << bit;
    }
    return 0;
}

// backboardd tags every display again while SpringBoard starts. Losing the car
// tag then takes the screen away from CarPlay, which looks for it only once.
static void vpSetTag(id self, SEL selector, long long tag) {
    long long held = self == vpCarDisplay ? vpHeldTag : 0;
    ((void (*)(id, SEL, long long))vpOriginalSetTag)(self, selector, held ?: tag);
}

static void vpApplyRequest(uint64_t request) {
    BOOL enable = (request & VP_CARPLAY_ENABLED) != 0;
    long long tag = enable ? vpCarTag() : 0;
    if (enable && (!vpCarDisplay || !tag)) {
        vpCarPlayLog(vpCarDisplay ? @"display: no car tag" : @"display: not added at start");
        request |= VP_CARPLAY_FAILED;
    } else if (vpCarDisplay) {
        vpHeldTag = tag;
        VP_CALL(void, long long)(vpCarDisplay, sel_registerName("setTag:"), tag);
        VP_CALL(void, BOOL)(vpCarDisplay, sel_registerName("setEnabled:"), enable);
        vpCarDisplayOn = enable;
        vpCarPlayLog(enable ? @"display: on" : @"display: off");
    }
    notify_set_state(vpCarStatusToken, request);
    notify_post(VP_CARPLAY_STATUS);
}

// MARK: - Touch

// backboardd asks which display a digitizer belongs to on every event and
// keeps its state per display, as in FoldDisplay/FoldDisplayBackboard.m.
static BOOL vpTouchIsForCar(void) {
    return vpCarDisplayOn && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < VPhoneCarPlayGetState(vpCarTouchToken);
}

static id vpDisplayUUID(id self, SEL selector, id service) {
    id car = vpTouchIsForCar() ? vpCarPlayRead(vpCarDisplay, "uniqueId") : nil;
    return car ?: ((id (*)(id, SEL, id))vpOriginalDisplayUUID)(self, selector, service);
}

static id vpDigitizerState(id self, SEL selector, id service) {
    id state = ((id (*)(id, SEL, id))vpOriginalDigitizerState)(self, selector, service);
    if (state || !vpTouchIsForCar()) return state;
    VP_CALL(id, id)(self, sel_registerName("_queue_addDigitizerStateForService:"), service);
    return ((id (*)(id, SEL, id))vpOriginalDigitizerState)(self, selector, service);
}

// The event has been routed when the original returns, so this is where a lift
// is known to have reached the car.
static long long vpProcessEvent(id self, SEL selector, IOHIDEventRef *event, id sender, id dispatcher) {
    BOOL lift = event && *event && IOHIDEventGetType(*event) == VP_HID_DIGITIZER &&
        !IOHIDEventGetIntegerValue(*event, VP_HID_DIGITIZER_TOUCH);
    long long result = ((long long (*)(id, SEL, IOHIDEventRef *, id, id))vpOriginalProcessEvent)(
        self, selector, event, sender, dispatcher);
    if (lift && (VPhoneCarPlayGetState(vpCarTouchToken) & VP_CARPLAY_LIFTING)) notify_set_state(vpCarTouchToken, 0);
    return result;
}

// MARK: - Installation

void vpCarPlayInstallBackboard(void) {
    const VPCarPlayHook hooks[] = {
        {"CAWindowServer", "_detectDisplays", "v16@0:8", (IMP)vpDetectDisplays, &vpOriginalDetectDisplays},
        {"CAWindowServerDisplay", "setTag:", "v24@0:8q16", (IMP)vpSetTag, &vpOriginalSetTag},
        {"BKHIDDirectTouchEventProcessor", "_queue_displayUUIDForDigitizerService:", "@24@0:8@16",
            (IMP)vpDisplayUUID, &vpOriginalDisplayUUID},
        {"BKHIDDirectTouchEventProcessor", "_queue_digitizerStateForService:", "@24@0:8@16",
            (IMP)vpDigitizerState, &vpOriginalDigitizerState},
        {"BKHIDDirectTouchEventProcessor", "_queue_addDigitizerStateForService:", "@24@0:8@16", NULL, NULL},
        {"BKHIDDirectTouchEventProcessor", "processEvent:sender:dispatcher:", "q40@0:8N^^{__IOHIDEvent}16@24@32",
            (IMP)vpProcessEvent, &vpOriginalProcessEvent},
    };
    notify_register_check(VP_CARPLAY_STATUS, &vpCarStatusToken);
    notify_register_check(VP_CARPLAY_TOUCH, &vpCarTouchToken);
    // States outlive backboardd; the display does not.
    notify_set_state(vpCarStatusToken, 0);
    notify_set_state(vpCarTouchToken, 0);
    if (!vpCarPlayInstallHooks(hooks, sizeof(hooks) / sizeof(*hooks))) return;
    static int request;
    notify_register_dispatch(VP_CARPLAY_REQUEST, &request, dispatch_get_main_queue(), ^(int token) {
        vpApplyRequest(VPhoneCarPlayGetState(token));
    });
}
