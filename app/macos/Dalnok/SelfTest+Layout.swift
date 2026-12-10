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

    /// Window ▸ Workspaces: built-in arrangements of the panels, saving and recalling your own, menu ticks, Reset
    /// Panel Sizes. Workspaces drive the ordinary panel toggles, so the panels' own state is what's checked.
    func workspaces() async {
        typealias W = MainWindowController
        guard let main = w.window else { return check(false, "workspaces: main window") }
        let before = Workspace.current()
        let savedBefore = Workspace.saved
        defer { Workspace.saved = savedBefore; var ws = before; ws.name = "restore"; w.apply(ws) }
        check(perform("Mix Workspace") && W.showMixer && W.showInspector && !W.showLibrary && !W.showDevicePanel && !W.showLauncher
              && abs(MixerPanel.height - 460) < 1, "Window > Mix Workspace opens the mixer and Inspector and closes the rest")
        _ = await waitUntil { self.w.mixer.frame.height > 300 && self.w.library.frame.width < 1 }
        main.contentView?.layoutSubtreeIfNeeded()
        check(w.mixer.frame.height > 300 && w.library.frame.width < 1, "the panels move to the workspace (mixer \(w.mixer.frame.height) pt)")
        check(menuItem("Mix Workspace")?.state == .on || { if let it = menuItem("Mix Workspace") { _ = w.validateMenuItem(it); return it.state == .on }; return false }(),
              "the Window menu ticks the workspace in use")
        check(perform("Compose Workspace") && W.showLibrary && !W.showMixer && W.showDevicePanel && W.bottomMode == .clip && abs(ClipEditorPanel.height - 380) < 1,
              "Compose Workspace opens the Library and a tall clip editor")
        check(perform("Focus Workspace") && !W.showLibrary && !W.showInspector && !W.showMixer && !W.showDevicePanel && !W.showLauncher,
              "Focus Workspace closes every panel")
        _ = await waitUntil { self.w.devicePanel.frame.height < 1 && self.w.mixer.frame.height < 1 && self.w.library.frame.width < 1 }
        main.contentView?.layoutSubtreeIfNeeded()
        check(w.timeline.frame.height > main.contentView!.bounds.height - Theme.transportHeight - 2, "Focus gives the arrangement the whole window (\(w.timeline.frame.height) pt)")
        // Your own: arrange by hand, save, change, recall.
        _ = perform("Arrange Workspace")
        w.toggleLibrary(nil)
        LibraryPanel.storedWidth = 300
        w.libraryWidth.constant = 300
        check(w.saveWorkspace(named: "Selftest Layout") && Workspace.saved.contains { $0.name == "Selftest Layout" && $0.library && $0.inspector && $0.bottom },
              "Save Workspace stores the panels as they are")
        check(!w.saveWorkspace(named: "mix") && !w.saveWorkspace(named: "  "), "a built-in name or a blank name is refused")
        _ = perform("Focus Workspace")
        let item = NSMenuItem(title: "Selftest Layout", action: #selector(MainWindowController.applyWorkspaceItem(_:)), keyEquivalent: "")
        item.representedObject = "Selftest Layout"
        w.applyWorkspaceItem(item)
        check(W.showLibrary && W.showInspector && W.showDevicePanel && !W.showMixer && abs(LibraryPanel.storedWidth - 300) < 1,
              "choosing a saved workspace brings its panels and sizes back")
        let menu = NSMenu(title: "Saved Workspaces")
        w.buildSavedWorkspacesMenu(menu)
        check(menu.items.first { $0.title == "Selftest Layout" }?.state == .on, "the saved workspace is listed and ticked while in use")
        w.resetPanelSizes(nil)
        check(abs(LibraryPanel.storedWidth - LibraryPanel.defaultWidth) < 1 && abs(MixerPanel.height - 360) < 1 && W.showLibrary,
              "Reset Panel Sizes restores default sizes and keeps panels open")
        let del = NSMenuItem(title: "Selftest Layout", action: nil, keyEquivalent: ""); del.representedObject = "Selftest Layout"
        w.deleteWorkspaceItem(del)
        check(!Workspace.saved.contains { $0.name == "Selftest Layout" }, "Delete Workspace removes it")
    }

    /// The mixer's latched peak readouts: they follow the meter's loudest peak, turn red over full scale, reset on a
    /// click (one strip) or ⌥-click (all), and fill from the engine while playing.
    func mixerPeaks() async {
        if !MainWindowController.showMixer { w.toggleMixer(nil) }
        defer { if MainWindowController.showMixer { w.toggleMixer(nil) } }
        w.mixer.rebuild()
        guard w.mixer.strips.count >= 2 else { return check(false, "mixer peaks: two strips") }
        let a = w.mixer.strips[0], b = w.mixer.strips[1]
        a.meter.resetMaxPeak(); b.meter.resetMaxPeak()
        check(a.peakLabel.stringValue == "–", "a fresh peak readout shows nothing yet")
        a.meter.push(0.5, 0.25)
        check(a.peakLabel.stringValue == "−6.0" && a.peakLabel.textColor == Theme.text, "the readout latches the loudest peak (\(a.peakLabel.stringValue))")
        a.meter.push(0.1, 0.1)
        check(a.peakLabel.stringValue == "−6.0", "and holds it when the level falls")
        b.meter.push(1.2, 0.3)
        check(b.peakLabel.stringValue == "1.6" && b.peakLabel.textColor == Theme.clipRed, "a peak over full scale reads red (\(b.peakLabel.stringValue))")
        a.peakLabel.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                       eventNumber: 0, clickCount: 1, pressure: 1)!)
        check(a.peakLabel.stringValue == "–" && b.peakLabel.stringValue == "1.6", "a click resets only its own strip")
        b.peakLabel.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [.option], timestamp: 0, windowNumber: 0, context: nil,
                                                       eventNumber: 0, clickCount: 1, pressure: 1)!)
        check(w.mixer.strips.allSatisfy { $0.peakLabel.stringValue == "–" }, "⌥-click resets every strip")
    }
}
