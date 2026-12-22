// A CarPlay screen with no car: backboardd adds the display, SpringBoard
// starts CarPlay on it, and the CarPlay app is given a car to connect to.
// See Research/Guest/virtual_carplay_display.md.

#import "CarPlayPrivate.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

void vpCarPlayLog(NSString *line) {
    int fd = open("/var/mobile/Library/Caches/vphone-carplay.log", O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0666);
    if (fd < 0) return;
    // backboardd runs as root and creates it first; the others run as mobile.
    fchmod(fd, 0666);
    time_t now = time(NULL);
    struct tm local = {0};
    localtime_r(&now, &local);
    dprintf(fd, "%02d:%02d:%02d %s %s\n", local.tm_hour, local.tm_min, local.tm_sec, getprogname(), line.UTF8String);
    close(fd);
}

id vpCarPlayRead(id object, const char *name) {
    SEL selector = sel_registerName(name);
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') return nil;
    return VP_CALL(id)(object, selector);
}

id vpCarPlayDisplay(void) {
    for (id display in vpCarPlayRead(objc_getClass("CADisplay"), "displays"))
        if ([vpCarPlayRead(display, "name") isEqual:@VP_CARPLAY_DISPLAY_NAME] ||
            [vpCarPlayRead(display, "deviceName") isEqual:@VP_CARPLAY_DISPLAY_NAME])
            return display;
    return nil;
}

BOOL vpCarPlayInstallHooks(const VPCarPlayHook *hooks, size_t count) {
    for (size_t i = 0; i < count; i++) {
        Method method = class_getInstanceMethod(objc_getClass(hooks[i].className), sel_registerName(hooks[i].selector));
        const char *types = method ? method_getTypeEncoding(method) : "missing";
        if (strcmp(types, hooks[i].types) == 0) continue;
        vpCarPlayLog([NSString stringWithFormat:@"-[%s %s] is %s, expected %s; nothing hooked",
            hooks[i].className, hooks[i].selector, types, hooks[i].types]);
        return NO;
    }
    for (size_t i = 0; i < count; i++) {
        if (!hooks[i].replacement) continue;
        Method method = class_getInstanceMethod(objc_getClass(hooks[i].className), sel_registerName(hooks[i].selector));
        *hooks[i].original = method_getImplementation(method);
        method_setImplementation(method, hooks[i].replacement);
    }
    return YES;
}

__attribute__((constructor)) static void vpInstallCarPlay(void) {
    // The Duo already moves its one digitizer between two panels.
    char product[32] = {0};
    size_t length = sizeof(product);
    if (sysctlbyname("hw.machine", product, &length, NULL, 0) != 0 || strcmp(product, "iPhone19,4") == 0) return;
    const char *process = getprogname();
    if (strcmp(process, "backboardd") == 0) vpCarPlayInstallBackboard();
    else if (strcmp(process, "SpringBoard") == 0) vpCarPlayInstallSpringBoard();
    else if (strcmp(process, "CarPlay") == 0) vpCarPlayInstallApp();
}
