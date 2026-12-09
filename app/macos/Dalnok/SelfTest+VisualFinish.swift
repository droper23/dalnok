// Visual finishing contracts: the displayed quantities remain measured and independently addressable.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

extension SelfTest {
    func visualFinish() {
        let stereo = StereoNeedleMeter(frame: CGRect(x: 0, y: 0, width: 160, height: 74))
        stereo.layoutSubtreeIfNeeded()
        stereo.push(0.02, 0.002)
        check(abs((stereo.left.levelVu - stereo.right.levelVu) - 20) < 0.001,
              "analogue master movements preserve a measured 20 dB stereo difference")
        stereo.push(0.002, 0.02)
        check(stereo.left.levelVu < stereo.right.levelVu,
              "left and right analogue movements follow their own channel, without summing")
        check(stereo.left.accessibilityLabel() != stereo.right.accessibilityLabel() &&
              (stereo.left.accessibilityValue() as? String)?.contains("VU") == true,
              "stereo analogue levels have independent accessible names, values and units")
        check(stereo.left.frame.maxX < stereo.right.frame.minX && stereo.bounds.contains(stereo.left.frame) && stereo.bounds.contains(stereo.right.frame),
              "stereo movements and their labels fit the console housing")
        let output = MovingCoilMeter(mode: .output)
        output.update(rms: 0.1)
        check(abs(output.levelVu + 2) < 0.001 && output.telemetryValueText == "-20.0", "output telemetry keeps −20 dBFS RMS calibrated at −2 VU")
        output.update(rms: 0)
        check(output.telemetryValueText == "−∞" && output.accessibilityValue() as? String == "Silence",
              "silent RMS telemetry displays negative infinity rather than a finite floor")
        let reduction = MovingCoilMeter(mode: .gainReduction)
        reduction.update(reported: 6, inRms: 0.2, outRms: 0.1)
        check(abs(reduction.reductionDb - 6) < 0.001 && reduction.traceHistory.last?.reduction == 6,
              "digital gain-reduction history uses the reported measurement")
        if Theme.look.devices == .schematic {
            let probe = VisualFinishActionProbe()
            let key = NSButton(title: "Audio Settings…", target: probe, action: #selector(VisualFinishActionProbe.press(_:)))
            key.bezelStyle = .rounded
            Atelier.unifyFonts(in: key)
            key.performClick(nil)
            check(probe.presses == 1 && key.title == "Audio Settings…" && key.isBordered,
                  "engraved momentary keys preserve their label, native tracking and target action")
        }
        if Theme.look.devices == .schematic || Theme.activeStyle == .prism {
            let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 160, height: 100))
            scroll.hasHorizontalScroller = true; scroll.hasVerticalScroller = true
            scroll.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 300))
            scroll.contentView.scroll(to: CGPoint(x: 80, y: 40))
            let position = scroll.contentView.bounds.origin
            if Theme.activeStyle == .prism { Prism.installScrollers(in: scroll) } else { Atelier.installScrollers(in: scroll) }
            let horizontal = scroll.horizontalScroller, vertical = scroll.verticalScroller
            if Theme.activeStyle == .prism { Prism.installScrollers(in: scroll) } else { Atelier.installScrollers(in: scroll) }
            check(scroll.contentView.bounds.origin == position && horizontal?.target != nil && vertical?.target != nil,
                  "themed rails preserve scroll position and native action routing")
            check(scroll.horizontalScroller === horizontal && scroll.verticalScroller === vertical,
                  "repeated surface passes keep the same working scroll controls")
        }
    }
}

@MainActor
private final class VisualFinishActionProbe: NSObject {
    var presses = 0
    @objc func press(_ sender: Any?) { presses += 1 }
}
