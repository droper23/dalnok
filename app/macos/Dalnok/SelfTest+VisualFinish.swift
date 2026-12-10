// Visual finishing contracts: the displayed quantities remain measured and independently addressable.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

extension SelfTest {
    func visualFinish() {
        graphiteControllerChoice()
        increaseContrastTokens()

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

    private func graphiteControllerChoice() {
        let key = "graphiteBrushedMetal", defaults = UserDefaults.standard
        let saved = defaults.object(forKey: key), previousPane = w.settings.pane
        let settingsWasVisible = w.settings.window?.isVisible == true
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            NotificationCenter.default.post(name: Faceplate.wearChanged, object: nil)
            w.settings.refresh()
            w.settings.show(previousPane)
            if !settingsWasVisible { w.settings.window?.orderOut(nil) }
        }
        let priorSearch = w.settings.search.stringValue
        w.settings.search.stringValue = "brushed metal"
        w.settings.searchChanged(nil)
        check(w.settings.matches.contains(.appearance) == (Theme.look.devices == .rack),
              "Graphite controller appearance choice is searchable only in Graphite")
        w.settings.search.stringValue = priorSearch; w.settings.searchChanged(nil)
        let tracks = s.tracks.map(\.id), undo = s.engine.undoName
        let units = w.devicePanel.devices.map(ObjectIdentifier.init)
        defaults.removeObject(forKey: key)
        check(!Faceplate.brushedMetal, "Graphite controllers default to digital")
        w.settings.refresh()
        w.settings.graphiteControllers.selectItem(at: 1)
        w.settings.graphiteControllersChanged(nil)
        check(Faceplate.brushedMetal && defaults.bool(forKey: key) && !Faceplate.digitalControls,
              "brushed-metal controller choice applies through Settings and persists")
        w.settings.refresh()
        check(w.settings.graphiteControllers.indexOfSelectedItem == 1,
              "Settings restores the persisted brushed-metal choice")
        w.settings.graphiteControllers.selectItem(at: 0)
        w.settings.graphiteControllersChanged(nil)
        check(!Faceplate.brushedMetal && Faceplate.digitalControls == (Theme.look.devices == .rack),
              "digital controller choice applies only to Graphite")
        check(s.tracks.map(\.id) == tracks && s.engine.undoName == undo &&
              w.devicePanel.devices.map(ObjectIdentifier.init) == units,
              "controller presentation changes preserve project, undo history and hosted device views")
        check(Faceplate.preferenceKeys.contains(key), "plug-in defaults include the controller style choice")
    }

    /// Increase Contrast: secondary text reads at WCAG AA (4.5:1) on the look's panels and rules get stronger, in every look.
    func increaseContrastTokens() {
        func lum(_ c: NSColor) -> CGFloat {
            let c = c.usingColorSpace(.sRGB) ?? c
            func ch(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(c.redComponent) + 0.7152 * ch(c.greenComponent) + 0.0722 * ch(c.blueComponent)
        }
        func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat { let (x, y) = (lum(a), lum(b)); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        let was = Theme.increaseContrast
        defer { Theme.increaseContrast = was }
        Theme.increaseContrast = false
        let normal = (ratio(Theme.textDim, Theme.panel), Theme.hairline.alphaComponent)
        Theme.increaseContrast = true
        let high = (ratio(Theme.textDim, Theme.panel), Theme.hairline.alphaComponent)
        check(high.0 > normal.0 && high.0 >= 4.5 && high.1 > normal.1,
              String(format: "Increase Contrast: dim text %.1f:1 → %.1f:1 on the panel, rules stronger", normal.0, high.0))
    }
}

@MainActor
private final class VisualFinishActionProbe: NSObject {
    var presses = 0
    @objc func press(_ sender: Any?) { presses += 1 }

}
