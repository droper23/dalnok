// Self-test: the window's vertical budget on a laptop. The mixer's top edge resizes it (remembered and clamped); a
// short mixer folds its sends and inserts away; on a 14-inch window with the device panel open the mixer gives way so
// the arrangement keeps its floor, and takes its height back when the panel closes.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

extension SelfTest {
    func mixerFit() async {
        guard let main = w.window else { return check(false, "mixer fit: main window") }
        let frame = main.frame
        let stored = MixerPanel.height
        let shown = (MainWindowController.showMixer, MainWindowController.showDevicePanel)
        defer {
            MixerPanel.height = stored
            if MainWindowController.showMixer != shown.0 { w.toggleMixer(nil) }
            if MainWindowController.showDevicePanel != shown.1 { w.toggleDevicePanel(nil) }
            main.setFrame(frame, display: true)
            w.refitMixer()
        }
        if !MainWindowController.showMixer { w.toggleMixer(nil) }
        if !MainWindowController.showDevicePanel { w.toggleDevicePanel(nil) }
        main.setContentSize(NSSize(width: 1800, height: 1100))
        main.contentView?.layoutSubtreeIfNeeded()
        // Dragging the top edge.
        MixerPanel.height = 360; w.refitMixer(); main.contentView?.layoutSubtreeIfNeeded()
        w.mixer.resizeEdge.onDrag?(420); main.contentView?.layoutSubtreeIfNeeded()
        check(abs(MixerPanel.height - 420) < 1 && abs(w.mixer.frame.height - 420) < 1, "dragging the mixer's top edge resizes it and remembers the height (\(w.mixer.frame.height))")
        check(w.mixer.strips.allSatisfy { !$0.routingScroll.isHidden }, "a tall mixer shows sends and inserts")
        w.mixer.resizeEdge.onDrag?(100); main.contentView?.layoutSubtreeIfNeeded()
        check(MixerPanel.height == MixerPanel.heightRange.lowerBound && w.mixer.isCompact, "the mixer's height is clamped to its compact least (\(MixerPanel.height))")
        check(w.mixer.strips.allSatisfy { $0.routingScroll.isHidden } && w.mixer.strips.allSatisfy { $0.fader.frame.height >= 60 },
              "a short mixer folds sends and inserts away and keeps a usable fader throw (\(w.mixer.strips.first?.fader.frame.height ?? 0) pt)")
        try? w.snapshot(to: workdir.appendingPathComponent("mixer-compact.png"))
        // A 14-inch MacBook Pro window (1512 × 945 points usable) with the mixer and the device panel open.
        MixerPanel.height = 400
        main.setContentSize(NSSize(width: 1512, height: 945))
        main.contentView?.layoutSubtreeIfNeeded()
        let arrangement = w.timeline.frame.height
        try? w.snapshot(to: workdir.appendingPathComponent("laptop-14in.png"))
        check(arrangement >= MainWindowController.arrangementFloor - 1 || w.mixer.frame.height <= MixerPanel.heightRange.lowerBound + 1,
              "on a 14-inch window the mixer gives way so the arrangement keeps its floor (\(arrangement) pt, mixer \(w.mixer.frame.height))")
        check(w.mixer.frame.height < 400, "the fitted mixer is shorter than its remembered height (\(w.mixer.frame.height))")
        check(abs(MixerPanel.height - 400) < 1, "fitting the window doesn't forget the remembered height")
        w.toggleDevicePanel(nil)
        _ = await waitUntil { abs(self.w.mixer.frame.height - 400) < 1 }
        main.contentView?.layoutSubtreeIfNeeded()
        check(abs(w.mixer.frame.height - 400) < 1, "closing the device panel gives the mixer its height back (\(w.mixer.frame.height))")
    }
}
