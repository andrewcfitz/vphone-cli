// The CarPlay display's request, picture and touch. The guest half is
// VPhoneGuestComponents/CarPlay.

#import "Include/VphonedNative.h"
#import "../../VPhoneGuestComponents/CarPlay/VPhoneCarPlayState.h"
#include <pthread.h>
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

// Calls arrive in parallel. One change or finger event at a time.
static pthread_mutex_t carPlayLock = PTHREAD_MUTEX_INITIALIZER;
static bool carPlayFingerDown;
static double carPlayFingerX, carPlayFingerY;

static uint64_t uptime(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static bool postRequest(uint64_t state) {
    return notify_set_state(CARPLAY_TOKEN(VP_CARPLAY_REQUEST), state) == NOTIFY_STATUS_OK &&
        notify_post(VP_CARPLAY_REQUEST) == NOTIFY_STATUS_OK;
}

// Returns when backboardd has routed the lift: a display turned off, or a
// finger put on the phone, before that would leave this one down in the car.
static void liftFinger(double x, double y) {
    int touch = CARPLAY_TOKEN(VP_CARPLAY_TOUCH);
    carPlayFingerDown = false;
    notify_set_state(touch, (uptime() + 5 * NSEC_PER_SEC) | VP_CARPLAY_LIFTING);
    vp_hid_touch_edge(3, x, y, 0);
    for (int attempt = 0; attempt < 1000 && VPhoneCarPlayGetState(touch); attempt++) usleep(2000);
}

static bool configure(BOOL enabled) {
    if (carPlayFingerDown) liftFinger(carPlayFingerX, carPlayFingerY);
    int status = CARPLAY_TOKEN(VP_CARPLAY_STATUS);
    uint64_t state = (uptime() & ~VP_CARPLAY_FLAGS) | (enabled ? VP_CARPLAY_ENABLED : 0);
    if (!postRequest(state)) return false;
    for (int attempt = 0; attempt < 100; attempt++) {
        uint64_t answer = VPhoneCarPlayGetState(status);
        if ((answer & ~VP_CARPLAY_FLAGS) == (state & ~VP_CARPLAY_FLAGS)) return answer == state;
        usleep(50000);
    }
    // The caller is told this failed, so it must not come on later.
    if (enabled) postRequest(uptime() & ~VP_CARPLAY_FLAGS);
    return false;
}

bool vp_carplay_configure(BOOL enabled) {
    pthread_mutex_lock(&carPlayLock);
    bool done = configure(enabled);
    pthread_mutex_unlock(&carPlayLock);
    return done;
}

NSData *vp_carplay_frame(NSString **error) {
    if (!carPlayIsOn()) {
        if (error) *error = @"The CarPlay display is off";
        return nil;
    }
    // iOS holds a CarPlay app back for about ten seconds after the last one
    // ended, and the display is black until it runs.
    if (VPhoneCarPlayGetState(CARPLAY_TOKEN(VP_CARPLAY_APP)) != VPhoneCarPlayGetState(CARPLAY_TOKEN(VP_CARPLAY_STATUS))) {
        if (error) *error = @"CarPlay is starting";
        return nil;
    }
    return vp_render_display_frame(@VP_CARPLAY_DISPLAY_NAME, VP_CARPLAY_WIDTH, VP_CARPLAY_HEIGHT, error);
}

static bool touch(int phase, double x, double y) {
    // Turning the display off has already lifted the finger.
    if (phase != 0 && !carPlayFingerDown) return phase == 3 || carPlayIsOn();
    if (!carPlayIsOn()) {
        carPlayFingerDown = false;
        return false;
    }
    if (phase == 3) {
        liftFinger(x, y);
        return true;
    }
    carPlayFingerDown = true;
    carPlayFingerX = x;
    carPlayFingerY = y;
    // Long enough to hold a finger still.
    notify_set_state(CARPLAY_TOKEN(VP_CARPLAY_TOUCH), (uptime() + 30 * NSEC_PER_SEC) & ~VP_CARPLAY_LIFTING);
    vp_hid_touch_edge(phase, x, y, 0);
    return true;
}

bool vp_carplay_touch(int phase, double x, double y) {
    pthread_mutex_lock(&carPlayLock);
    bool sent = touch(phase, x, y);
    pthread_mutex_unlock(&carPlayLock);
    return sent;
}
