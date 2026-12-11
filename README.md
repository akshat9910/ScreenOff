# ScreenOff

[![Build](https://github.com/akshat9910/ScreenOff/actions/workflows/build.yml/badge.svg)](https://github.com/akshat9910/ScreenOff/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-lightgrey.svg)](#requirements)
[![Download](https://img.shields.io/github/v/release/akshat9910/ScreenOff?label=download)](https://github.com/akshat9910/ScreenOff/releases/latest)

Two things macOS will not do for a MacBook with an external monitor, in one
small menu bar app:

- **Turn the built-in display completely off** while the monitor is connected —
  with the lid **open**, on battery or on power, with no external keyboard or
  mouse required.
- **Change the external monitor's brightness**, from the menu bar or the
  keyboard. macOS itself only offers this for Apple's own displays.

Free and open source. The switch is a real disconnect rather than the
dim-and-mirror trick, and the brightness is the monitor's real backlight rather
than a software dim. Menu bar only. No Accessibility or Screen Recording
permission requested.

Built and verified on an **Apple Silicon MacBook Pro**, on macOS 26 and 27.

---

## Install

### Download the app

1. Grab `ScreenOff.zip` from the [latest release](https://github.com/akshat9910/ScreenOff/releases/latest) and unzip it.
2. Drag `ScreenOff.app` into `/Applications`.
3. Remove the download quarantine flag — **macOS will refuse to open it otherwise**:

   ```bash
   xattr -dr com.apple.quarantine /Applications/ScreenOff.app
   ```

4. Launch it:

   ```bash
   open -a ScreenOff
   ```

Step 3 is needed because the app is signed ad-hoc rather than notarised. Notarising
requires a paid Apple Developer account, and this app uses a private API that
Apple would not notarise anyway. If you would rather not trust a downloaded
binary, build it yourself — see below, it takes about a minute.

### Or build from source

```bash
git clone https://github.com/akshat9910/ScreenOff.git
cd ScreenOff
./build.sh              # produces build/ScreenOff.app
./build.sh --install    # also copies it to /Applications
open -a ScreenOff
```

Then tick *Launch at Login* in the menu if you want it always available.

### Requirements

- macOS 13 or later (developed and tested on macOS 26 and 27)
- Apple Silicon or Intel — Apple Silicon is what has been verified
- Xcode command line tools, for building only: `xcode-select --install`

No Apple Developer account needed. No dependencies.

---

## Usage

Click the menu bar icon, then **Turn Off Built-in Display**. Or press
**⌃⌥D** (Control-Option-D) from any app; the same shortcut turns it back on.

Everything else about the switch is automatic:

- The toggle is **disabled unless a real external monitor is connected**, so you
  cannot leave yourself with no screen.
- The built-in display **comes back the instant the last monitor is unplugged**.
- The built-in display **comes back when you quit** the app.
- The built-in display **comes back if the app crashes**, via a separate
  watchdog process.

### External monitor brightness

Three ways, all in or from the menu bar:

- Drag the **External brightness** slider. The monitor follows when the slider
  pauses or you let go.
- Pick **Set Brightness…** and type the level you want, for example `25`.
- Press **⌃⌥↑** and **⌃⌥↓** from any app. Each press moves the level by 10% and
  shows a small bubble with the new level.

This changes the monitor's real backlight, the same setting its own buttons
change, not a software dim. The monitor remembers the level itself.

Typing a level is the gentlest on the monitor: going from 75 to 25 is one
command, where five shortcut presses are five. See *Known limits* for why that
can matter.

- The slider appears only when a monitor answers. Some docks, adapters and TVs
  do not pass brightness commands through, and then the menu says so instead.
- With more than one external monitor, the one slider moves all of them.

### Shortcuts

All three shortcuts work from any app, and all three can be changed: open
**Shortcuts** in the menu, click one, and press the new combination. The same
submenu sets how far one brightness press moves, from 1% to 25%.

| Shortcut | Default |
|---|---|
| Turn the built-in display off / on | ⌃⌥D |
| Brightness up | ⌃⌥↑ |
| Brightness down | ⌃⌥↓ |

### Menu options

| Item | What it does |
|---|---|
| Turn Off / On Built-in Display | The main toggle. Also on ⌃⌥D, from any app. |
| External brightness | Slider for the backlight of the external monitor |
| Set Brightness… | Type an exact level from 0 to 100 |
| Keep Off After Sleep / Wake | Re-applies the change if macOS switches the panel back on after a wake. On by default. |
| Launch at Login | Registers the app as a login item |
| Shortcuts | Re-record any of the three shortcuts, and pick the brightness step |
| Reveal Log in Finder | Opens `~/Library/Logs/ScreenOff.log` |
| Copy Rescue Command | Puts the rescue command on your clipboard |

---

## What makes this different from dimming

There are two ways an app can "turn off" your built-in screen, and they behave
very differently.

**The soft way** (what most free apps do, including Lunar's BlackOut): turn on
mirroring, then set the panel's brightness and gamma to zero. The panel is still
powered. It is still rendering ~6 million pixels. macOS still counts it as a
display. And because mirroring forces both screens to share one resolution, your
built-in display gets dragged to the monitor's resolution — which is why
unplugging the monitor gives you a lag and the wrong resolution.

**The real way** (what this app does): tell WindowServer to remove the panel from
the display list entirely. Measured on the test machine, the built-in display
drops out of `CGGetOnlineDisplayList` — `online count` goes from 2 to 1. Nothing
renders to it. No mirroring is involved, so there is no shared resolution to
untangle when the monitor goes away.

A pleasant side effect: while the built-in panel is disconnected, the external
monitor is freed from the mirror constraint. On the test machine the monitor's
backing store went from `2560x1440` to `5120x2880`, i.e. true HiDPI, so text
renders noticeably sharper.

---

## Behaviour

- **Menu bar only.** No Dock icon, no main window, no Accessibility or Screen
  Recording permission requested.
- **Manual toggle.** Click the menu bar icon, then *Turn Off Built-in Display*.
- **Global shortcuts.** ⌃⌥D toggles the built-in display from any app, and the
  *Shortcuts* submenu lets you record a different combination. They are
  registered as Carbon hot keys, which need no permission: macOS only reports
  that a shortcut was pressed and never shows the app any other key. A second
  toggle press while the display is still switching is ignored, so an impatient
  double tap does not undo itself.
- **External brightness over DDC/CI.** The slider and the ⌃⌥↑ / ⌃⌥↓ shortcuts
  send the monitor the standard "set luminance" command over the control channel
  inside the display cable. The app is sparing with those commands: a dragged
  slider sends one when it comes to rest, a typed level is one, a level the
  monitor already has sends none, and nothing ever changes brightness on its
  own. The brightness code is separate from the on/off logic and the watchdog:
  if it fails, the slider is simply not shown.
- **Refuses to leave you blind.** The toggle is disabled unless a real external
  monitor is connected. The shortcut follows the same rule and just beeps.
- **Automatic restore, always on.** The built-in display comes back the instant
  the last external monitor is unplugged. Measured at **341 ms** from the
  monitor disappearing to the panel being back.
- **Correct resolution on return.** After a restore the app compares the panel
  against a reference snapshot and repairs the mode and mirroring if they drifted.
  It keeps two references: the arrangement at the moment you turned the panel off
  (used when a monitor is still attached), and a *learned* solo arrangement
  observed during normal undocked use (used after an unplug).
- **Survives sleep/wake.** If macOS switches the panel back on after a wake, the
  app turns it off again. Toggle this off with *Keep Off After Sleep / Wake*.
  Capped at 5 re-applies per minute so it can never sit there flapping.
- **Survives an app restart.** Relaunch while the panel is off and the app adopts
  the existing state and re-arms its watchdog.
- **One instance only.** Opening the app again from Spotlight pops the existing
  menu open instead of adding a second icon.

---

## Three layers of failsafe

The whole point is that you can never end up staring at a dark laptop.

1. **In-app.** The panel is restored when you quit, when the last monitor is
   unplugged, and on wake from sleep.
2. **A separate watchdog process.** Started *before* the panel is disabled and
   stopped only after it is verifiably back on. It watches the app for exit and
   the display list for the monitor going away. Verified: `kill -9` on the app
   had the panel back **328 ms** later.
3. **A command line rescue tool**, for when everything else is gone:

   ```bash
   /Applications/ScreenOff.app/Contents/MacOS/screenoff-fix
   ```

And underneath all three: the change is made with `kCGConfigureForSession` scope,
which is discarded when the login session ends. **A reboot always gives your
screen back**, whatever else has gone wrong.

---

## Known limits

Read this before installing. None of these can leave you without a screen, but
they are real.

- **This uses a private Apple API.** A future macOS release could remove or
  change it. If that happens the menu says the app is unsupported rather than
  crashing, and your displays are untouched.
- **Not sandboxed, not on the App Store, not notarised.** A consequence of the
  private API, not an oversight. That is why the `xattr` step above exists.
- **Verified on one machine.** An Apple Silicon MacBook Pro, on macOS 26 and 27. It should
  work on any Apple Silicon or Intel Mac on macOS 13+, but that is untested.
  Reports from other hardware are welcome — [open an issue](https://github.com/akshat9910/ScreenOff/issues).
- **Brightness uses a second private API, and needs a monitor that listens.**
  The control channel is reached through `IOAVService`, which exists only on
  Apple Silicon. Verified with a Dell monitor over HDMI. It moves
  several monitors together, but that is untested with more than one.
- **Each brightness change may cost the monitor one write to its settings
  memory.** That memory can only be rewritten a limited number of times. No
  manufacturer publishes the number; the figure usually quoted, 100,000, is an
  estimate, and there are no confirmed reports of a monitor killed this way.
  Changing brightness by hand a few dozen times a day is far inside any
  estimate. What to avoid is automation that changes it continuously, which
  this app deliberately does not offer.
- **The brightness shortcuts cannot be the Mac's own brightness keys.** Taking
  those over needs the Accessibility permission, which this app does not ask
  for. On a MacBook keyboard F1 and F2 *are* those keys unless Fn is held, and
  macOS already uses ⌘ with brightness-down to toggle mirroring. A shortcut such
  as ⌘F1 therefore only fires as Fn-⌘-F1, or after switching the function keys
  to standard behaviour in System Settings.
- **No hold-to-repeat.** Holding a brightness shortcut moves one step, not a
  stream of them.
- **No automated tests.** The behaviour is about real displays being physically
  disconnected, which a CI runner cannot do. CI checks that it builds and that
  the signature is valid; everything else is the manual checklist in
  [CONTRIBUTING.md](CONTRIBUTING.md).
- **Any program running as you can toggle the display.** The `--tell` automation
  hook (`screenoff-fix --tell off`) works by posting a system-wide notification,
  and the app accepts it from any sender. This is not a privilege escalation —
  anything able to post that notification already runs as your user and could do
  worse directly — but it is worth knowing the hook is unauthenticated. Nothing
  reaches it from outside your machine; the app has no network code at all.

- **Clamshell mode is not this app.** If you close the lid, macOS already turns
  the panel off on its own. This app is for keeping the lid open.

---

## How it works

One private symbol does the real work:

```
SLSConfigureDisplayEnabled(CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
```

It lives in the SkyLight private framework, is also exported from CoreGraphics as
`CGSConfigureDisplayEnabled` (both names resolve to the same address), and is
called inside a normal CoreGraphics display-configuration transaction. It is
resolved at runtime with `dlsym`, and an unresolved symbol is treated as a
recoverable error — the menu says the app is unsupported rather than crashing.

Because it is private, this app cannot be sandboxed or shipped on the App Store,
and a future macOS release could remove it.

### Things that cost real debugging time

Each of these was found by measurement on the test machine, not from
documentation, and each one is a bug you would otherwise hit:

- **A transaction containing a no-op change is rejected wholesale**, with
  `illegalArgument(1001)`. Enabling an already-enabled display counts as a no-op.
  So changes are applied strictly one display per transaction, or a good change
  gets silently discarded alongside the pointless one.

- **A disabled display disappears from every enumeration API**, so its ID cannot
  be looked up when you need to switch it back on. The ID is cached to disk
  *before* the panel is disabled. That file is how the watchdog and the rescue
  tool find it after a crash.

- **macOS invents a phantom display when nothing real is attached.** With every
  display disabled, a synthetic 1920x1080 display appeared, reporting vendor
  `unkn` (`0x756E6B6E`), model `virt` (`0x76697274`), serial 0, unit number 0 and
  exactly one mode. Naively counting displays therefore concludes "a monitor is
  still connected" and never restores the panel — a dark machine. Note its
  *physical size* looked perfectly plausible (677 x 381 mm), so size is not a
  usable test. `DisplayInfo.isPhantom` filters these out.

- **CoreGraphics caches the display list per process and invalidates it from a
  run loop source.** A helper that polls `CGGetOnlineDisplayList` without running
  a run loop reads stale data forever. Measured side by side: at the same instant
  the app (run loop) saw the monitor vanish immediately, while a polling tool
  never noticed in 15 seconds. The watchdog therefore uses `CFRunLoopRun()`,
  not `dispatchMain()`.

- **`kCGConfigureForAppOnly` does not revert when the process exits**, despite
  what the name suggests. There is no free failsafe from scope alone, which is
  why the separate watchdog process exists.

- **Two copies of the bundle at different paths are two apps to LaunchServices.**
  `build/ScreenOff.app` and `/Applications/ScreenOff.app` share a bundle
  identifier, and macOS will still happily run both, putting two icons in the
  menu bar to fight over the same display. Checking for a running app with the
  same bundle identifier does not reliably catch this, so `SingleInstance` takes
  an advisory `flock` instead. The kernel releases it when the process dies, so a
  crash never leaves a stale lock behind.

---

## Layout

```
Sources/DisplayKit/          shared core: private API, enumeration, control, state, log
Sources/ScreenOff/           the menu bar app (Coordinator holds the state machine)
Sources/ScreenOffWatchdog/   crash failsafe helper -> screenoff-watchdog
Sources/ScreenOffFix/        command line rescue  -> screenoff-fix
Tools/MakeIcon/              generates the app icon at build time
```

Every event — a menu click, a monitor unplug, a wake, a one-second safety tick —
funnels into `Coordinator.reconcile`, which compares what you asked for against
what the hardware is doing and closes the gap. There is one decision function, so
there are no competing code paths to get out of sync.

---

## Diagnostics

```bash
screenoff-fix --status        # saved state and live display list, changes nothing
screenoff-fix                 # force the built-in display back on
screenoff-fix --tell off|on   # drive the toggle from a script
tail -f ~/Library/Logs/ScreenOff.log
```

Those live inside the bundle, at
`/Applications/ScreenOff.app/Contents/MacOS/`. To call them by name from
anywhere, link them onto your `PATH`:

```bash
ln -sf /Applications/ScreenOff.app/Contents/MacOS/screenoff-fix /usr/local/bin/screenoff-fix
```

State lives at `~/Library/Application Support/ScreenOff/state.json`. Shortcuts
you recorded yourself and the brightness step are kept in the app's preferences
(`defaults read io.github.akshat9910.screenoff`). The brightness level is not
stored anywhere: the monitor keeps it.

---

## Why not an existing app

| App | Open source | Real disconnect |
|---|---|---|
| BetterDisplay | No | Yes, but *Disconnect displays* is a paid Pro feature |
| Lunar | Yes (MIT) | No — BlackOut is the soft mirror-and-dim trick |
| DisableMonitor | Yes | Archived in 2018, Intel era |
| displayplacer | Yes (MIT) | No — resolution and arrangement only |
| InternalDisplayOff | Source public, **no licence file** | Claims yes; no licence means no right to reuse the code |

Nothing free and open source did the job, so this was written from scratch. The
underlying technique is public knowledge; no code was copied from the projects
above.

---

## Contributing

Bug reports from other Macs and other macOS versions are the most useful thing
you can send. See [CONTRIBUTING.md](CONTRIBUTING.md) for the build steps, the
manual test checklist, and the safety rules a patch must not break.

## Licence

[MIT](LICENSE). Do what you like with it; keep the copyright notice.

## Disclaimer

This software drives your displays through an undocumented Apple API. It ships
with three independent failsafes and a session-scoped change that a reboot
always undoes, but it comes with no warranty of any kind. See [LICENSE](LICENSE).
