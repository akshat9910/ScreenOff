# Contributing

## Before you start

This app calls private Apple APIs: one to switch the built-in display off, one
to reach an external monitor's brightness. That has two consequences for
contributions:

- It cannot be sandboxed or shipped on the App Store. Do not send patches that
  try; they cannot work.
- Behaviour varies by hardware and macOS build. A change that works on your Mac
  may not work on another. So **say which machine and macOS version you tested
  on** in every pull request.

## Build it

```bash
git clone https://github.com/akshat9910/ScreenOff.git
cd ScreenOff
./build.sh              # -> build/ScreenOff.app
./build.sh --install    # also replaces /Applications/ScreenOff.app
```

Requires Xcode command line tools (`xcode-select --install`). No Apple Developer
account: the build signs ad-hoc.

## Test it by hand

There is no automated test suite — the behaviour is entirely about real
hardware, and CI runners have no displays to disconnect. Run this list before
opening a pull request:

1. Toggle off with a monitor attached. The built-in panel goes dark and
   `screenoff-fix --status` shows `online count` dropping by one.
2. Toggle back on. The panel returns at its original resolution.
3. Turn it off, then unplug the monitor. The panel comes back on its own.
4. Turn it off, then `kill -9` the app. The watchdog brings the panel back.
5. Turn it off, sleep the Mac, wake it. The panel stays off with
   *Keep Off After Sleep / Wake* ticked, and comes back with it unticked.
6. Turn it off, quit the app, relaunch it. It adopts the existing state instead
   of adding a second menu bar icon.
7. With another app in front, press ⌃⌥D. The panel goes dark; press it again
   and it returns. Unplug the monitor and press it once more: the Mac beeps and
   nothing changes.
8. Record a different combination under *Shortcuts*. The new one toggles the
   panel, the old one no longer does, and the choice survives a relaunch.
9. Drag the *External brightness* slider. The backlight follows once the slider
   pauses or is released, and the monitor's own on-screen menu shows the same
   number. The log shows one `brightness: sending` line per drag, not one per
   step.
10. Pick *Set Brightness…*, type `25` and press Return. The backlight jumps
    there, with a single `brightness: sending 25%` line in the log.
11. Press ⌃⌥↑ and ⌃⌥↓ with another app in front. The backlight moves one step,
    a bubble shows the level, and it stops cleanly at 0% and 100%.
12. Change the brightness with the monitor's own buttons, then open the menu.
    The slider shows the new level.

If any step leaves you with a dark screen, that is the bug — fix it before
sending the patch.

## Safety rules for patches

These are not style preferences. Breaking one of them can leave a user staring
at a dark laptop with no way back.

1. **Never disable a display when no external monitor is attached.** Filter
   phantom displays with `DisplayInfo.isPhantom` before counting.
2. **Always use `kCGConfigureForSession` scope.** It is discarded at logout, so
   a reboot is a guaranteed escape hatch. `kCGConfigureForAppOnly` is not — it
   does not revert on process exit, despite the name.
3. **Cache the display ID to disk before disabling.** A disabled display
   vanishes from every enumeration API, so the ID cannot be looked up afterwards.
4. **One display change per configuration transaction.** A transaction that
   contains a no-op is rejected whole, with `illegalArgument(1001)`.
5. **Start the watchdog before disabling, stop it only after the panel is
   verifiably back.**
6. **Any process that watches the display list must run a run loop**
   (`CFRunLoopRun()`), not `dispatchMain()`. CoreGraphics caches the display
   list per process and invalidates it from a run loop source, so a poller
   without a run loop reads stale data forever.
7. **Keep brightness out of the on/off path.** `ExternalBrightness` talks to a
   slow, optional side channel. Nothing in `Coordinator.reconcile`, the watchdog
   or the rescue tool may call it or wait on it.
8. **Never change brightness without the user asking, and never in a loop.**
   Each command may be one write to a memory chip in the monitor with a limited
   number of rewrites. Go through `BrightnessController`, which drops commands
   the monitor would not notice and holds a dragged control until it rests.

## Code layout

```
Sources/DisplayKit/          shared core: private API, enumeration, control, state, log
Sources/ScreenOff/           the menu bar app (Coordinator holds the state machine)
Sources/ScreenOffWatchdog/   crash failsafe helper -> screenoff-watchdog
Sources/ScreenOffFix/        command line rescue  -> screenoff-fix
Tools/MakeIcon/              generates the app icon at build time
```

Every event funnels into `Coordinator.reconcile`, which compares the requested
state against the hardware state and closes the gap. Keep it that way — add
your event as an input to `reconcile` rather than adding a second code path that
changes displays on its own.

## Style

Match the surrounding code. Comments explain *why*, not *what*, and the existing
ones record measurements taken on real hardware — if you replace a behaviour,
update the measurement rather than deleting it.

## Reporting a bug instead

Open an issue with the template. The two things that make a report actionable
are the output of `screenoff-fix --status` and the lines around the problem in
`~/Library/Logs/ScreenOff.log`.
