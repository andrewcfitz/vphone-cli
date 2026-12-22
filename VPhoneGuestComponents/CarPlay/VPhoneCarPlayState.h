// The Darwin notification states vphoned and the CarPlay display share.
#ifndef VPHONE_CARPLAY_STATE_H
#define VPHONE_CARPLAY_STATE_H

#include <notify.h>
#include <stdbool.h>
#include <stdint.h>

#define VP_CARPLAY_DISPLAY_NAME "VPhone CarPlay"
#define VP_CARPLAY_WIDTH 1280
#define VP_CARPLAY_HEIGHT 720

// A request is an uptime stamp in nanoseconds with its low bits replaced by the
// flags below. backboardd answers with the same value in the status state,
// adding the failed flag when it could not comply. Zero is off.
#define VP_CARPLAY_REQUEST "com.vphone.carplay.request"
#define VP_CARPLAY_STATUS "com.vphone.carplay.status"
#define VP_CARPLAY_ENABLED UINT64_C(1)
#define VP_CARPLAY_FAILED UINT64_C(2)
#define VP_CARPLAY_FLAGS UINT64_C(3)

// The uptime in nanoseconds until which the phone's digitizer belongs to the
// car. A deadline, not a switch: a touch whose end is lost gives it back.
// The low bit is set with the finger's lift, and backboardd zeroes the state
// once it has routed that lift.
#define VP_CARPLAY_TOUCH "com.vphone.carplay.touch"
#define VP_CARPLAY_LIFTING UINT64_C(1)

// The status the CarPlay app started under, set once it has its car.
#define VP_CARPLAY_APP "com.vphone.carplay.app"

static inline bool VPhoneCarPlayIsOn(uint64_t status) {
    return (status & VP_CARPLAY_FLAGS) == VP_CARPLAY_ENABLED;
}

static inline uint64_t VPhoneCarPlayGetState(int token) {
    uint64_t state = 0;
    return notify_get_state(token, &state) == NOTIFY_STATUS_OK ? state : 0;
}

#endif
