// The CarPlay display's request, picture and touch. The guest half is
// VPhoneGuestComponents/CarPlay.

#import "Include/VphonedNative.h"
#import "../../VPhoneGuestComponents/CarPlay/VPhoneCarPlayState.h"
#include <time.h>
#include <unistd.h>

// A state lasts while someone is registered for its name, so the tokens stay.
static int carPlayToken(const char *name, int *token, dispatch_once_t *once) {
    dispatch_once(once, ^{ notify_register_check(name, token); });
    return *token;
}
#define CARPLAY_TOKEN(name) ({ static int token; static dispatch_once_t once; carPlayToken(name, &token, &once); })

bool vp_carplay_installed(void) { return access("/usr/lib/libvphonecarplay.dylib", R_OK) == 0; }

static bool carPlayIsOn(void) { return VPhoneCarPlayIsOn(VPhoneCarPlayGetState(CARPLAY_TOKEN(VP_CARPLAY_STATUS))); }

NSDictionary<NSString *, id> *vp_carplay_status(void) {
    return @{@"enabled": @(carPlayIsOn()), @"width": @(VP_CARPLAY_WIDTH), @"height": @(VP_CARPLAY_HEIGHT)};
}

bool vp_carplay_configure(BOOL enabled) {
    int request = CARPLAY_TOKEN(VP_CARPLAY_REQUEST), status = CARPLAY_TOKEN(VP_CARPLAY_STATUS);
    uint64_t state = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) & ~VP_CARPLAY_FLAGS) | (enabled ? VP_CARPLAY_ENABLED : 0);
    if (notify_set_state(request, state) != NOTIFY_STATUS_OK || notify_post(VP_CARPLAY_REQUEST) != NOTIFY_STATUS_OK)
        return false;
    for (int attempt = 0; attempt < 100; attempt++) {
        uint64_t answer = VPhoneCarPlayGetState(status);
        if ((answer & ~VP_CARPLAY_FLAGS) == (state & ~VP_CARPLAY_FLAGS)) return answer == state;
        usleep(50000);
    }
    return false;
}

NSData *vp_carplay_frame(NSString **error) {
    if (!carPlayIsOn()) {
        if (error) *error = @"The CarPlay display is off";
        return nil;
    }
    return vp_render_display_frame(@VP_CARPLAY_DISPLAY_NAME, VP_CARPLAY_WIDTH, VP_CARPLAY_HEIGHT, error);
}

bool vp_carplay_touch(int phase, double x, double y) {
    if (!carPlayIsOn()) return false;
    // Long enough to hold a finger still; after the finger lifts, only long
    // enough for backboardd to have handled that event.
    uint64_t lease = phase == 3 ? 100 * NSEC_PER_MSEC : 30 * NSEC_PER_SEC;
    notify_set_state(CARPLAY_TOKEN(VP_CARPLAY_TOUCH), clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + lease);
    vp_hid_touch_edge(phase, x, y, 0);
    return true;
}
