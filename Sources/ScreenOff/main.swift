import AppKit
import DisplayKit

// Only one instance may run, or the user gets two menu bar icons that fight
// over the same display.
if !SingleInstance.claim() {
    let holder = SingleInstance.holderPID().map(String.init) ?? "unknown"
    Log.shared.info("another ScreenOff instance (pid \(holder)) already holds the lock — exiting")
    // Opening the app from Spotlight should feel like it did something, so ask
    // the instance that is already running to pop its menu open.
    DistributedNotificationCenter.default().postNotificationName(
        AppDelegate.showMenuNotification, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
// Menu bar only: no Dock icon, never becomes the active app on its own.
application.setActivationPolicy(.accessory)
application.run()
