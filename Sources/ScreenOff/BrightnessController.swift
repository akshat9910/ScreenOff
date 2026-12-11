import DisplayKit
import Foundation

/// What the UI knows about external monitor brightness, and the only place it
/// is changed from.
///
/// A monitor takes about 50 ms to answer one message, so every exchange runs on
/// a background queue and the menu works from a cached level.
///
/// It is also sparing with commands. A monitor keeps its brightness in a small
/// memory chip that can only be rewritten so many times, and nobody publishes
/// how many. So nothing here changes brightness on its own, a command the
/// monitor would not notice is never sent, and a dragged slider costs one
/// command rather than one per step.
///
/// All properties and methods are main thread only.
final class BrightnessController {
    static let shared = BrightnessController()
    private init() {}

    private let ddc = ExternalBrightness.shared
    private let queue = DispatchQueue(label: "screenoff.brightness")

    /// 0...100, or nil when no external monitor answers. With several monitors
    /// this is the first one's level; setting it moves all of them.
    ///
    /// This is what the UI shows. While a slider is being dragged it runs ahead
    /// of what the monitor has been told.
    private(set) var level: Int?
    /// False until the monitors have been asked once. Until then a nil `level`
    /// means "not known yet", not "no monitor answers".
    private(set) var hasAsked = false
    /// Runs whenever `level` or `hasAsked` changes.
    var onChange: (() -> Void)?

    /// The newest level that is ready to go out but has not been sent yet.
    private var wanted: Int?
    private var sending = false
    /// What the monitor was last told, or last reported. Nil when unknown.
    private var lastSent: Int?
    /// Running while a dragged control has not come to rest.
    private var settleTimer: Timer?
    private static let settleDelay: TimeInterval = 0.2

    // MARK: - How far one shortcut press moves

    static let stepChoices = [1, 2, 5, 10, 15, 20, 25]
    private static let stepKey = "brightnessStep"

    var stepSize: Int {
        get {
            let saved = UserDefaults.standard.integer(forKey: BrightnessController.stepKey)
            return BrightnessController.stepChoices.contains(saved) ? saved : 10
        }
        set { UserDefaults.standard.set(newValue, forKey: BrightnessController.stepKey) }
    }

    // MARK: - Reading

    /// Asks the monitors again, in the background. Reading costs the monitor
    /// nothing, so this is fine on every menu open.
    func refresh(then completion: (() -> Void)? = nil) {
        queue.async {
            let readings = self.ddc.read()
            DispatchQueue.main.async {
                // A reading taken while a change is still on its way out is
                // already stale, and would make the slider jump backwards.
                if !self.sending, self.wanted == nil, self.settleTimer == nil {
                    self.adopt(readings.first.map { Int(($0.fraction * 100).rounded()) },
                               monitorCount: readings.count)
                }
                completion?()
            }
        }
    }

    private func adopt(_ newLevel: Int?, monitorCount: Int) {
        let firstAnswer = !hasAsked
        hasAsked = true
        lastSent = newLevel
        guard newLevel != level || firstAnswer else { return }
        if firstAnswer || (newLevel == nil) != (level == nil) {
            Log.shared.info(newLevel == nil
                ? "brightness: no external monitor answers"
                : "brightness: \(monitorCount) external monitor(s) answering, level \(newLevel!)%")
        }
        level = newLevel
        onChange?()
    }

    // MARK: - Changing

    /// Moves every answering monitor to `percent` now, as one command. Does
    /// nothing while no monitor answers.
    func set(_ percent: Int) {
        guard level != nil else { return }
        settleTimer?.invalidate()
        settleTimer = nil
        show(percent)
        wanted = level
        sendNext()
    }

    /// For a control that is being dragged. The UI follows at once, but the
    /// monitor is told only after the value has rested for a moment, so a whole
    /// drag costs it one command instead of dozens.
    func setWhenSteady(_ percent: Int) {
        guard level != nil else { return }
        show(percent)
        settleTimer?.invalidate()
        let timer = Timer(timeInterval: BrightnessController.settleDelay, repeats: false) { _ in
            self.settleTimer = nil
            self.wanted = self.level
            self.sendNext()
        }
        // Common modes, because a drag inside a menu runs the run loop in its
        // event-tracking mode and a default-mode timer would not fire.
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }

    private func show(_ percent: Int) {
        let clamped = min(max(percent, 0), 100)
        guard clamped != level else { return }
        level = clamped
        onChange?()
    }

    private func sendNext() {
        guard !sending, let next = wanted else { return }
        wanted = nil
        // Telling the monitor what it already has would be a wasted write.
        guard next != lastSent else { return }
        lastSent = next
        sending = true
        Log.shared.info("brightness: sending \(next)%")
        queue.async {
            let accepted = self.ddc.set(fraction: Double(next) / 100)
            DispatchQueue.main.async {
                self.sending = false
                if accepted == 0 {
                    Log.shared.warn("brightness: no monitor accepted \(next)%")
                    // What the monitor holds is now unknown, so the next
                    // request must go out even if it repeats this one.
                    self.lastSent = nil
                    if self.wanted == nil, self.settleTimer == nil { self.refresh() }
                }
                self.sendNext()
            }
        }
    }

    enum StepResult: Equatable {
        case changed(Int)
        /// Already at 0 or 100.
        case atLimit(Int)
        case unavailable
    }

    /// One shortcut press. `direction` is +1 or -1.
    func step(_ direction: Int, completion: @escaping (StepResult) -> Void) {
        if level != nil {
            completion(stepNow(direction))
            return
        }
        // The monitor may simply not have been asked since it was plugged in.
        refresh { completion(self.stepNow(direction)) }
    }

    private func stepNow(_ direction: Int) -> StepResult {
        guard let current = level else { return .unavailable }
        let target = min(max(current + direction * stepSize, 0), 100)
        guard target != current else { return .atLimit(current) }
        set(target)
        return .changed(target)
    }
}
