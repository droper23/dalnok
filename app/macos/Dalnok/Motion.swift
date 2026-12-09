// Motion: short, purposeful animations shared by every control. All of them respect
// System Settings ▸ Accessibility ▸ Display ▸ Reduce Motion (then state changes are instant,
// and pulses become a steady highlight). Durations follow the knob reveal (0.16 s ease-out).
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import QuartzCore

@MainActor
enum Motion {
    static let quick = 0.12, standard = 0.16, gentle = 0.24
    /// Self-tests and screenshots force motion on or off; otherwise follow the system setting.
    static var override: Bool? {
        didSet { if oldValue != override { refreshPulses() } }
    }
    static var reduced: Bool { override.map { !$0 } ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Implicit layer animations inside `body` (instant when motion is reduced).
    static func layers(_ duration: Double = standard, timing: CAMediaTimingFunctionName = .easeOut, _ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(reduced)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: timing))
        body()
        CATransaction.commit()
    }

    /// Panels opening and closing (side panels, mixer, device panel, launcher) in the look's character (the motion review:
    /// every look used one 0.24 s ease-out): Graphite quick and exact, Warm Analog a heavier mechanical travel, Prism a
    /// soft glide, Atelier a sheet slid across the table.
    static func panels(_ body: () -> Void, completion: (@Sendable () -> Void)? = nil) {
        let (d, curve): (Double, CAMediaTimingFunction) = switch Theme.look.motion {
        case .glass: (0.32, CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1))
        case .lamp: (0.28, CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1))
        case .drafting: (0.28, CAMediaTimingFunction(name: .easeInEaseOut))
        default: (0.18, CAMediaTimingFunction(name: .easeOut))
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduced ? 0 : d
            ctx.allowsImplicitAnimation = !reduced
            ctx.timingFunction = curve
            body()
        }, completionHandler: completion)
    }

    /// NSView animator changes (alpha, frames) inside `body`.
    static func views(_ duration: Double = standard, _ body: () -> Void, completion: (@Sendable () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduced ? 0 : duration
            ctx.allowsImplicitAnimation = !reduced
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            body()
        }, completionHandler: completion)
    }

    // Weak keys let a removed strip or window disappear even during recording.
    private static let pulses = NSMapTable<CALayer, CABasicAnimation>.weakToStrongObjects()
    private static let accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { refreshPulses() } }

    private static func refreshPulses() {
        let steady = reduced
        for case let layer as CALayer in pulses.keyEnumerator() {
            if steady { layer.removeAnimation(forKey: "pulse") }
            else if layer.animation(forKey: "pulse") == nil, let pulse = pulses.object(forKey: layer) {
                layer.add(pulse, forKey: "pulse")
            }
        }
    }

    /// Recording indicators follow live accessibility changes even when the transport state stays the same.
    static func pulse(_ layer: CALayer?, from: Float = 1, to: Float = 0.35, period: Double = 1.0) {
        guard let layer, pulses.object(forKey: layer) == nil else { return }
        _ = accessibilityObserver
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = period / 2
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulses.setObject(a, forKey: layer)
        if !reduced { layer.add(a, forKey: "pulse") }
    }
    static func stopPulse(_ layer: CALayer?) {
        guard let layer else { return }
        pulses.removeObject(forKey: layer)
        layer.removeAnimation(forKey: "pulse")
    }

    /// The text becomes legible early while the sheet or glass finishes moving.
    static func pageIn(_ view: NSView?) {
        guard let view else { return }
        guard !reduced, !view.isHiddenOrHasHiddenAncestor else {
            view.layer?.removeAnimation(forKey: "pageIn")
            return
        }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let visible = layer.animation(forKey: "pageIn") == nil ? nil : layer.presentation()
        let travel: CATransform3D
        let duration: Double
        switch Theme.look.motion {
        case .standard: travel = CATransform3DMakeTranslation(5, 0, 0); duration = 0.16
        case .glass: travel = CATransform3DMakeScale(0.986, 0.986, 1); duration = 0.27
        case .drafting: travel = CATransform3DMakeTranslation(0, view.isFlipped ? 5 : -5, 0); duration = 0.23
        case .lamp: travel = CATransform3DIdentity; duration = 0.21
        }
        let group = CAAnimationGroup()
        group.duration = duration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = visible?.opacity ?? (Theme.look.motion == .lamp ? 0.38 : 0.12) * layer.opacity
        fade.toValue = layer.opacity
        fade.duration = Theme.look.motion == .lamp ? duration : duration * 0.72
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if Theme.look.motion == .lamp {
            group.animations = [fade]
        } else {
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: visible?.transform ?? CATransform3DConcat(layer.transform, travel))
            move.toValue = NSValue(caTransform3D: layer.transform)
            move.duration = duration
            move.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.77, 0.22, 1)
            group.animations = [fade, move]
        }
        layer.add(group, forKey: "pageIn")
    }

    /// Warm lamp filaments catch quickly and cool gradually. Start at the visible brightness
    /// so rapid state changes continue smoothly instead of restarting from an endpoint.
    static func filament(_ layer: CALayer, from brightness: Float, lit: Bool) {
        layer.removeAnimation(forKey: "filament")
        guard !reduced else { return }
        let a = CAKeyframeAnimation(keyPath: "shadowOpacity")
        a.values = lit ? [brightness, 1, 0.85] : [brightness, brightness * 0.45, 0]
        a.keyTimes = lit ? [0, 0.25, 1] : [0, 0.45, 1]
        a.duration = lit ? 0.18 : 0.38
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        layer.add(a, forKey: "filament")
    }

    /// Normal operation can skip an entirely covered window. A forced animation also works in
    /// a scripted background capture. Hidden controls and ordered-out windows always land immediately.
    fileprivate static func canDraw(_ view: NSView) -> Bool {
        guard !view.isHiddenOrHasHiddenAncestor, let window = view.window,
              window.isVisible, !window.isMiniaturized else { return false }
        return override == true || window.occlusionState.contains(.visible)
    }

    /// A transport or toolbar press. The model is set immediately. A release or second press
    /// picks up from the size currently on screen, including an in-flight beat or confirmation.
    static func press(_ view: NSView, down: Bool) {
        guard let layer = view.layer else { return }
        let depth: CGFloat, release: Double
        let settle: CAMediaTimingFunction
        switch Theme.look.motion {
        case .standard: (depth, release) = (0.950, 0.11); settle = CAMediaTimingFunction(name: .easeOut)
        case .lamp: (depth, release) = (0.915, 0.16); settle = CAMediaTimingFunction(controlPoints: 0.16, 0.78, 0.25, 1)
        case .glass: (depth, release) = (0.940, 0.22); settle = CAMediaTimingFunction(controlPoints: 0.19, 1.25, 0.32, 1)
        case .drafting: (depth, release) = (0.970, 0.14); settle = CAMediaTimingFunction(name: .easeInEaseOut)
        }
        let animated = !reduced && canDraw(view)
        let start = (layer.presentation() ?? layer).transform.m11
        let target = down && animated ? depth : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        centerAnchor(layer)
        layer.removeAnimation(forKey: "press")
        layer.removeAnimation(forKey: "bounce")
        layer.transform = CATransform3DMakeScale(target, target, 1)
        if animated && abs(start - target) > 0.0001 {
            let a = CABasicAnimation(keyPath: "transform.scale")
            a.fromValue = start
            a.toValue = target
            a.duration = down ? 0.075 : release
            a.timingFunction = down ? CAMediaTimingFunction(name: .easeOut) : settle
            layer.add(a, forKey: "press")
        }
        CATransaction.commit()
    }

    /// A beat or confirmation. Scale relative to the resting size and soften the last
    /// frames of the return so adjacent beats never snap back to the model.
    static func bounce(_ layer: CALayer?, scale: CGFloat = 1.18, duration: Double = 0.18) {
        guard let layer else { return }
        guard !reduced else { layer.removeAnimation(forKey: "bounce"); return }
        let rest = layer.transform.m11
        let strength: CGFloat = switch Theme.look.motion {
        case .standard: 0.72
        case .lamp: 0.82
        case .glass: 1
        case .drafting: 0.52
        }
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [(layer.presentation() ?? layer).transform.m11, rest * (1 + (scale - 1) * strength), rest]
        a.keyTimes = [0, 0.26, 1]
        a.duration = duration
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        layer.add(a, forKey: "bounce")
    }

    /// A 0…1 breathing level for states drawn in `draw(_:)` that are waiting (a queued launch, a slot being recorded):
    /// the view redraws on its tick and reads this. With Reduce Motion it is a steady 1 (the state shows by its shape).
    static func breathe(period: Double = 0.9) -> Double {
        reduced ? 1 : 0.5 + 0.5 * cos(2 * .pi * CACurrentMediaTime() / period)
    }

    /// Cross-fades a layer's next content change (text, image, color).
    static func fadeNextChange(_ layer: CALayer?, duration: Double = quick) {
        guard let layer, !reduced else { return }
        let t = CATransition()
        t.type = .fade
        t.duration = duration
        layer.add(t, forKey: "fade")
    }

    /// Draws a new patch cable, seats its plug, and lets its curve settle under gravity.
    static func connectCable(_ cable: CAShapeLayer, plug: CALayer, paths: [CGPath]) {
        guard !reduced else { return }
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.35
        draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
        cable.add(draw, forKey: "plug")
        let settle = CAKeyframeAnimation(keyPath: "path")
        settle.values = paths
        settle.keyTimes = [0, 0.48, 0.72, 0.88, 1]
        settle.duration = 0.65
        settle.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
        cable.add(settle, forKey: "settle")
        let seat = CAKeyframeAnimation(keyPath: "transform.translation.x")
        seat.values = [-12, -12, 1.5, 0]
        seat.keyTimes = [0, 0.6, 0.85, 1]
        seat.duration = 0.5
        plug.add(seat, forKey: "seat")
    }

    /// Eases a value from 0 to 1 over `duration`, one step per display refresh, for things drawn in `draw(_:)` (zoom,
    /// scrolling, lane highlights) that layer animations can't reach. With Reduce Motion it jumps straight to 1.
    /// Keep the returned driver to cancel it; it stops itself when done.
    @discardableResult
    static func drive(_ view: NSView, duration: Double = gentle, curve: Curve = .easeOut,
                      _ step: @escaping @MainActor (Double) -> Void, completion: (@MainActor () -> Void)? = nil) -> MotionDriver {
        let d = MotionDriver(duration: reduced ? 0 : duration, curve: curve, step: step, completion: completion)
        d.start(on: view)
        return d
    }
    enum Curve {
        case easeOut, easeInOut, spring
        func callAsFunction(_ t: Double) -> Double {
            switch self {
            case .easeOut: return 1 - pow(1 - t, 3)
            case .easeInOut: return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            case .spring:
                // Underdamped unit step, from rest to rest over one damped cycle.
                // Normalize its displacement so the final frame lands exactly on the model.
                let omega = 2 * Double.pi
                return (1 - exp(-7 * t) * (cos(omega * t) + 7 / omega * sin(omega * t))) / (1 - exp(-7))
            }
        }
    }

    /// Centers a layer's anchor point without moving it, so scale animations grow from the middle.
    static func centerAnchor(_ layer: CALayer?) {
        guard let layer, layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) else { return }
        let frame = layer.frame
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.frame = frame
    }
}

/// A display-linked 0→1 progress (see `Motion.drive`).
@MainActor
final class MotionDriver: NSObject {
    private let duration: Double, curve: Motion.Curve
    private let step: @MainActor (Double) -> Void
    private let completion: (@MainActor () -> Void)?
    private var link: CADisplayLink?
    private weak var view: NSView?
    private var began = 0.0
    private(set) var running = false
    init(duration: Double, curve: Motion.Curve, step: @escaping @MainActor (Double) -> Void, completion: (@MainActor () -> Void)?) {
        self.duration = duration; self.curve = curve; self.step = step; self.completion = completion
    }
    func start(on view: NSView) {
        guard !ended, !running else { return }
        guard duration > 0, Motion.canDraw(view) else { finish(); return }
        self.view = view
        began = CACurrentMediaTime()
        running = true
        let l = view.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
        // The display link pauses while the display sleeps, the screen is locked or the window is hidden. A glide
        // must still land: the end state is applied on time whether or not a frame was drawn.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { [weak self] in
            MainActor.assumeIsolated { if let self, self.running { self.finish() } }
        }
    }
    @objc private func tick(_ l: CADisplayLink) {
        guard running else { return }
        guard !Motion.reduced, let view, Motion.canDraw(view) else { finish(); return }
        let t = min(1, max(0, (l.targetTimestamp - began) / duration))
        if t >= 1 { finish() } else { step(curve(t)) }
    }
    private var ended = false
    private func finish() {
        guard !ended else { return }
        ended = true
        link?.invalidate(); link = nil
        running = false
        step(1)
        completion?()
    }
    /// Stops where it is (the value stays at its last step) without calling the completion.
    func cancel() { ended = true; link?.invalidate(); link = nil; running = false }
}
