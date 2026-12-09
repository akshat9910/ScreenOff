import AppKit
import Carbon.HIToolbox
import DisplayKit

/// C callback handed to Carbon. It runs on the main thread, from the app's
/// event loop, once per press of any hot key this process has registered.
private func hotKeyPressed(call: EventHandlerCallRef?, event: EventRef?,
                           userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var pressed = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
    guard status == noErr else { return status }

    let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
    // Every handler sees every hot key, so pass on the ones that are not ours.
    guard hotKey.matches(pressed) else { return OSStatus(eventNotHandledErr) }
    hotKey.onPress()
    return noErr
}

/// A system-wide keyboard shortcut: it fires whichever app is in front.
///
/// Built on Carbon's `RegisterEventHotKey` on purpose. It is the one route that
/// needs no Accessibility or Input Monitoring permission, because the system
/// only ever reports "your shortcut was pressed" and never shows this process
/// any other key. An `NSEvent` global monitor or an event tap would both put a
/// permission prompt in front of the user.
///
/// The menu item carries the same combination as its key equivalent, which is
/// what draws the shortcut beside it.
final class GlobalHotKey {
    private static let signature: OSType = 0x534F_6666  // 'SOff'
    private static var nextID: UInt32 = 1

    fileprivate let onPress: () -> Void
    private let id: UInt32
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Returns nil if the system refuses the registration.
    init?(_ combo: KeyCombo, onPress: @escaping () -> Void) {
        self.onPress = onPress
        id = GlobalHotKey.nextID
        GlobalHotKey.nextID += 1

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(
            GetEventDispatcherTarget(), hotKeyPressed, 1, &eventType,
            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard installed == noErr else {
            Log.shared.error("shortcut: could not install the event handler (status \(installed))")
            return nil
        }

        let registered = RegisterEventHotKey(
            UInt32(combo.keyCode), combo.carbonModifiers,
            EventHotKeyID(signature: GlobalHotKey.signature, id: id),
            GetEventDispatcherTarget(), 0, &hotKeyRef)
        guard registered == noErr else {
            Log.shared.error("shortcut: the system refused the registration (status \(registered))")
            unregister()
            return nil
        }
    }

    deinit { unregister() }

    fileprivate func matches(_ other: EventHotKeyID) -> Bool {
        other.signature == GlobalHotKey.signature && other.id == id
    }

    private func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
        hotKeyRef = nil
        handlerRef = nil
    }
}
