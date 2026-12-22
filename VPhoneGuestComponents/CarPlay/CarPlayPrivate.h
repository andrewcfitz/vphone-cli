#ifndef CARPLAY_PRIVATE_H
#define CARPLAY_PRIVATE_H

#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "VPhoneCarPlayState.h"

#pragma GCC visibility push(hidden)

#define VP_CALL(result, ...) ((result (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)

// One method to replace. `original` receives the old implementation. With no
// replacement the method is only required to be there.
typedef struct {
    const char *className;
    const char *selector;
    const char *types;
    IMP replacement;
    IMP *original;
} VPCarPlayHook;

void vpCarPlayLog(NSString *line);
id vpCarPlayRead(id object, const char *name);
/// The render display's CADisplay in this process, nil before it is published.
id vpCarPlayDisplay(void);
/// Replaces every method or none: one missing method or changed signature
/// leaves the process as it was.
BOOL vpCarPlayInstallHooks(const VPCarPlayHook *hooks, size_t count);

void vpCarPlayInstallBackboard(void);
void vpCarPlayInstallSpringBoard(void);
void vpCarPlayInstallApp(void);

#pragma GCC visibility pop

#endif
