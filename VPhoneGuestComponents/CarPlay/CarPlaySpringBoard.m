// SpringBoard: publishes the display's change and holds the session that has
// iOS launch the CarPlay app.

#import "CarPlayPrivate.h"
#include <dlfcn.h>

static id vpCarSessionController;

static void vpEndSession(void) {
    if (!vpCarSessionController) return;
    SEL invalidate = sel_registerName("invalidate");
    if ([vpCarSessionController respondsToSelector:invalidate]) VP_CALL(void)(vpCarSessionController, invalidate);
    vpCarSessionController = nil;
}

static void vpStartSession(void) {
    vpEndSession();
    dlopen("/System/Library/PrivateFrameworks/CarPlayServices.framework/CarPlayServices", RTLD_NOW);
    @try {
        vpCarSessionController = [objc_getClass("CRSSessionController") new];
        vpCarPlayLog(vpCarSessionController ? @"session: started" : @"session: CRSSessionController unavailable");
    } @catch (NSException *exception) {
        vpCarPlayLog([NSString stringWithFormat:@"session: %@", exception.reason]);
    }
}

void vpCarPlayInstallSpringBoard(void) {
    static int status;
    notify_register_dispatch(VP_CARPLAY_STATUS, &status, dispatch_get_main_queue(), ^(int token) {
        uint64_t state = VPhoneCarPlayGetState(token);
        // The app exits on every change, so an enable while on starts afresh.
        vpEndSession();
        // Render displays do not drive the hardware observer's refresh; the
        // object's own update tells FrontBoard its tag and state changed.
        id display = vpCarPlayDisplay();
        if ([display respondsToSelector:sel_registerName("update")])
            VP_CALL(void)(display, sel_registerName("update"));
        // CarPlay looks for its screen once, when it launches.
        if (VPhoneCarPlayIsOn(state)) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            // A later change has its own start.
            if (VPhoneCarPlayGetState(token) == state) vpStartSession();
        });
    });
}
