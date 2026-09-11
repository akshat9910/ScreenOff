import CoreGraphics
import DisplayKit
import Foundation

// Last-resort rescue tool. Run it from Terminal if both the app and the
// watchdog are gone and the built-in panel is still dark:
//
//   /Applications/ScreenOff.app/Contents/MacOS/screenoff-fix
//
// Rebooting also always works, because the disable is session-scoped.

setvbuf(stdout, nil, _IONBF, 0)

let arguments = Set(CommandLine.arguments.dropFirst())
let store = StateStore.shared
let controller = DisplayController.shared
let state = store.load()

func printStatus() {
    print("private API: \(PrivateDisplayAPI.resolved?.symbolName ?? "UNAVAILABLE")")
    print("state file : \(StateStore.fileURL.path)")
    print("  builtinIsOff      = \(state.builtinIsOff)")
    print("  builtinDisplayID  = \(state.builtinDisplayID.map(String.init) ?? "nil")")
    print("  offSnapshot       = \(state.offSnapshot?.summary ?? "nil")")
    print("  soloSnapshot      = \(state.soloSnapshot?.summary ?? "nil")")
    print("  keepOffAcrossWake = \(state.keepOffAcrossWake)")
    print("displays:")
    print(DisplayInfo.stateSummary())
    print("built-in drawable: \(DisplayInfo.builtinIsDrawable())")
}

if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    screenoff-fix — force the built-in display back on

    usage:
      screenoff-fix            restore the built-in display if it is off
      screenoff-fix --status   print current display and saved state, change nothing
      screenoff-fix --force    run the restore even if the panel looks fine
      screenoff-fix --tell off|on|toggle
                               ask the running ScreenOff app to switch the
                               built-in display, same as clicking the menu
    """)
    exit(0)
}

// Ask a running ScreenOff app to toggle, instead of touching displays directly.
// This is the automation entry point: the app keeps ownership of the state
// machine and the watchdog, so nothing gets out of sync.
if let index = CommandLine.arguments.firstIndex(of: "--tell") {
    let verb = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : "toggle"
    let name: Notification.Name
    switch verb {
    case "off": name = Notification.Name("io.github.akshat9910.screenoff.turnOff")
    case "on": name = Notification.Name("io.github.akshat9910.screenoff.turnOn")
    case "toggle": name = Notification.Name("io.github.akshat9910.screenoff.toggle")
    default:
        print("unknown verb '\(verb)' — expected off, on or toggle")
        exit(2)
    }
    DistributedNotificationCenter.default().postNotificationName(
        name, object: nil, userInfo: nil, deliverImmediately: true)
    print("sent '\(verb)' to ScreenOff")
    exit(0)
}

if arguments.contains("--status") {
    printStatus()
    exit(0)
}

if DisplayInfo.builtinIsDrawable() && !arguments.contains("--force") {
    print("Built-in display is already on. Nothing to do.")
    print("(use --force to run the restore anyway, or --status to inspect)")
    exit(0)
}

print("Restoring built-in display (cached id: \(state.builtinDisplayID.map(String.init) ?? "none"))…")
do {
    let id = try controller.restoreBuiltin(cachedID: state.builtinDisplayID)
    let actions = controller.repairArrangement(
        offSnapshot: state.offSnapshot, soloSnapshot: state.soloSnapshot)
    actions.forEach { print("  \($0)") }
    _ = store.mutate { $0.builtinIsOff = false }
    print("Done — built-in display \(id) is back on.")
    exit(0)
} catch {
    print("FAILED: \(error.localizedDescription)")
    print("")
    printStatus()
    print("")
    print("Next things to try, in order:")
    print("  1. unplug the external monitor")
    print("  2. close the lid, wait 3 seconds, open it")
    print("  3. reboot — the disable is session-scoped, so a reboot always clears it")
    exit(1)
}
