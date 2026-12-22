# CarPlay on a virtual display, with no car (2026-12-22)

Scope: iPhone17,3 on iOS 27.3 (24C69). `system-springboard-exp-carplay_display`
installs `libvphonecarplay.dylib`, off in every preset, for iPhones other than
the Duo on iOS 27. It does not touch a real CarPlay connection
(`carplay_connection_diagnosis.md`), needs no accessory, no CarPlay Simulator
and no pairing, and changes no file iOS ships.

Device > CarPlay opens the car's screen in a Mac window, and the mouse is a
finger on it. The guest methods are `display.carplay.configure`, `status`,
`frame` and `touch` (`Research/vphoned_http_api.md`).

## How it works

Three processes each do one thing (`VPhoneGuestComponents/CarPlay`):

| Process | Part |
| --- | --- |
| backboardd | Adds a 1280x720 `CAWindowServerVirtualDisplay` in `_detectDisplays`, disabled and untagged. Turning it on gives it the connection tag the guest calls "car", held until it is off, and enables it. FrontBoard then publishes a `Car` display of 640x360 points at 2x. |
| SpringBoard | Sends the display's `CADisplay` an `update`, so FrontBoard sees the tag change, then creates and holds a `CRSSessionController`. That is what has iOS launch the CarPlay app. |
| CarPlay | Gives `CARSessionStatus` a `CARSession` in place of the one an accessory endpoint would have built. CarKit asks the session for each property by name; the answers describe one touch screen. |

An app with a CarPlay scene needs nothing: iOS opens it on the car's display as
it would in a car.

### Keeping the car tag

backboardd tags every display more than once: when it detects them, and again
when SpringBoard asks for it late in its start. A display it does not know gets
bit 16, `(unknown)`. Turned on before that second pass, the screen lost its car
tag 33 ms after CarPlay had found it, FrontBoard withdrew it, and CarPlay
stayed black, since it looks for its screen only at launch. So while the
display is on, `-[CAWindowServerDisplay setTag:]` keeps the car tag for it.

### The session

`-[CARSessionStatus _sessionUpdatesQueue_updateSession]` normally looks for an
endpoint. The replacement builds a `CARSession` with plain `init`, sets the two
ivars its own initializer would have (`_observers`, `_configuration`), and
announces it with `_sessionUpdatesQueue_notifyDidConnectSession:`.

- `ScreenID` must be the `uniqueId` of the `Car` display, or the scene never
  finds its screen.
- Each `CARScreenInfo` needs `setCurrentViewArea:`. An accessory chooses the
  view area after it connects. With none current, the dock and the wallpaper
  are 0x0 and the screen stays black with no error.
- The announcement goes through the main queue first. `DBSessionController`
  creates its `CARSessionStatus`, which queues the first update, and registers
  for `sessionDidConnect:` after that. A late observer is never told, so a car
  that answered at once sometimes left the app idle and the screen black: 3
  `car: connected` lines in the log instead of 4. Delaying that registration by
  200 ms made it happen every time.
- `isAuthenticated`, `isActivated` and `_sessionReady` answer yes for this one
  session. Every other session gets the original answer.
- `-[DBSiriMonitor siriEnabled]` answers yes. CarPlay shows only a lock-out
  screen while Siri is off, and a guest with no Apple Account cannot turn Siri
  on. Siri itself does not work.

The hooks are installed only in a CarPlay app that starts while the display is
on. Each checks its method's signature first; one mismatch leaves the process
unhooked, with a line in `vphone-carplay.log`.

### Touch

backboardd asks which display a digitizer belongs to for every event. During a
car touch the phone's one digitizer answers with the car's display, the way the
Duo's moves between its panels (`FoldDisplayBackboard.m`). vphoned publishes the
time until which that holds, 30 seconds from the last event. A lost lift
therefore cannot leave the phone's screen dead, but a finger on the phone during
a car touch lands on the car.

The lift ends it. `-[BKHIDDirectTouchEventProcessor
processEvent:sender:dispatcher:]` has routed an event by the time it returns, so
backboardd clears the time there, and vphoned holds the `up` call until it has.
A fixed delay instead would send a late lift to the phone and leave the finger
down in the car. vphoned also lifts a finger that is still down before it
switches the display.

### Turning it off

Closing the window turns the display off, invalidates the
`CRSSessionController` and has the CarPlay app exit. A paused guest gets the
request when it resumes. A start that backboardd does not answer in five seconds
is withdrawn, so it cannot come on after it was reported as failed. CarKit reads the car once,
so the next connection starts a new app. iOS starts it about ten seconds after
the previous one ended, so reopening the window at once takes that long: 8.8 to
10 seconds to a full picture one second after closing, under 2.1 after twelve.
`frame` answers `CarPlay is starting` meanwhile. A respring ends the session; close the
window and open it again.

## Finding the parts again on another iOS

1. `NSStringFromBKSDisplayTags` for each bit names the car tag. It was bit 5;
   bit 6 is CarPlay Instruments.
2. Disassemble CarKit. The property names are the keys
   `CARSessionConfiguration` and `CARScreenInfo` pass to their supplier. To see
   which are missing, answer from an `NSDictionary` subclass that logs
   `objectForKey:`.
3. A black car screen with a running CarPlay app: read
   `-[DBLockOutController lockOutMode]` (3 is Siri off) and the current view
   area of the first `CARScreenInfo`.
4. `/var/mobile/Library/Caches/vphone-carplay.log` has one line per step from
   each process.

## Checks

iPhone17,3 on iOS 27.3 with the `standard` patches plus this one, from a cold
boot:

- Turned on as soon as the guest answered after a cold boot, it drew 8 of 8
  times, in 3.6 to 10.6 seconds, with a library that also logged each tag, and
  4 of 4 without the logging. The second tagging came while it was on in 5.
  Without the held tag, 7 of 8 stayed black.
- A guest still starting can refuse the first try. A start after
  that took up to 19 seconds to draw.
- A held finger is lifted before the display goes off, and `up` returned 4 to
  27 ms after the call.
- The CarPlay home screen draws, with the wallpaper and dock at full size.
- A tap opens Settings, and the home button returns. Swipes in
  both directions change the page, 11 times in a row.
- A tap on the phone while the car is on goes to the phone.
- Turning it off ends the CarPlay process. Turning it on again, or on while it
  is on, starts a new one that draws.
- `frame` and `touch` are refused while the display is off.
- `frame` answered 78 times a second, one request at a time.

The patch was installed with `cfw update-environment`, as an ordinary user.

## Not covered

- One screen size, 1280x720, and no instrument cluster, knob or hardware keys.
- No other iPhone model or iOS version has been run. iOS 26 and earlier are
  gated off, and iPads have no CarPlay.
- Siri, phone calls and the car's own audio route.
