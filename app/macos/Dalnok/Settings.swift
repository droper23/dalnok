// Settings: every preference in one window, a page per thing it affects (General, Appearance, Audio, MIDI, Recording,
// Plug-ins, Keyboard Shortcuts, Files and Library, Advanced), with a search across every page. Changes apply at once;
// the theme switches live. Rows that only one look draws (a rack unit's wear and meters) show only in that look.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

@MainActor
final class SettingsController: NSWindowController, NSWindowDelegate, NSMenuDelegate {
    enum Pane: Int, CaseIterable {
        case general, appearance, audio, midi, recording, plugins, shortcuts, files, advanced
        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .audio: "Audio"
            case .midi: "MIDI"
            case .recording: "Recording"
            case .plugins: "Plug-ins"
            case .shortcuts: "Keyboard Shortcuts"
            case .files: "Files and Library"
            case .advanced: "Advanced"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "paintbrush"
            case .audio: "hifispeaker"
            case .midi: "pianokeys"
            case .recording: "record.circle"
            case .plugins: "puzzlepiece.extension"
            case .shortcuts: "keyboard"
            case .files: "folder"
            case .advanced: "wrench.and.screwdriver"
            }
        }
    }

    // General
    let comingFrom = NSPopUpButton(frame: .zero, pullsDown: false)
    let copyAudio = SettingsController.checkbox("Copy audio into the project folder when saving")
    let automationMode = NSPopUpButton(frame: .zero, pullsDown: false)
    // Appearance
    let themePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Light or dark version of themes that have both (Prism, Atelier): Match System, Light, Dark.
    let variantPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    static let variantChoices = ["system", "light", "dark"]
    let appearanceNote = NSTextField(wrappingLabelWithString: "")
    let relaunch = NSButton(title: "Relaunch Now", target: nil, action: nil)
    let barsAndBeats = SettingsController.checkbox("Bars and beats (otherwise minutes and seconds)")
    let secondaryClock = SettingsController.checkbox("Show a small second clock under the position display")
    let trackHeight = NSSlider(value: 88, minValue: 48, maxValue: 400, target: nil, action: nil)
    let clipBounce = NSSlider(value: 0.65, minValue: 0, maxValue: 1, target: nil, action: nil)
    let showHints = SettingsController.checkbox("Describe the control under the pointer below the project name")
    private let trackHeightValue = NSTextField(labelWithString: "")
    // Audio & MIDI
    let outputPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    let inputPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    let inputMonitoring = SettingsController.checkbox("Armed tracks play their input (auto input monitoring)")
    private let midiInputs = NSTextField(wrappingLabelWithString: "")
    // Recording
    let countIn = SettingsController.checkbox("Count in one bar before recording")
    let metronome = SettingsController.checkbox("Metronome click")
    // Plug-ins
    let graphiteControllers = NSPopUpButton(frame: .zero, pullsDown: false)
    let deviceMeters = SettingsController.checkbox("Show input and output meters on plug-ins (Graphite)")
    let isolatePlugins = SettingsController.checkbox("Run plug-ins in separate processes")
    /// How worn the plug-in units look (Graphite): 0 new … 1 well used.
    let wear = NSSlider(value: 0.25, minValue: 0, maxValue: 1, target: nil, action: nil)
    let peakHold = NSSlider(value: 1.5, minValue: 0, maxValue: 3, target: nil, action: nil)
    private let peakHoldValue = NSTextField(labelWithString: "")
    let vuBallistics = NSPopUpButton(frame: .zero, pullsDown: false)
    let bypassShrink = NSSlider(value: 0.045, minValue: 0, maxValue: 0.1, target: nil, action: nil)
    let bypassDim = NSSlider(value: 0.12, minValue: 0, maxValue: 0.5, target: nil, action: nil)
    let bypassMotion = NSSlider(value: 0.5, minValue: 0.1, maxValue: 1.5, target: nil, action: nil)
    let lightFade = NSSlider(value: 0.7, minValue: 0, maxValue: 2, target: nil, action: nil)
    let readoutsFade = SettingsController.checkbox("Readouts fade with the other lights (otherwise they switch off at once)")
    let selectionGlow = SettingsController.checkbox("Outline the selected plug-in")
    let gainRings = SettingsController.checkbox("Gain knobs light up with their track's level")
    let plainDials = NSPopUpButton(frame: .zero, pullsDown: false)
    let figureMotion = NSPopUpButton(frame: .zero, pullsDown: false)
    /// The device panel's height above its smallest (the same as dragging its top edge).
    let panelHeight = NSSlider(value: 0, minValue: Double(DevicePanel.extraRange.lowerBound), maxValue: Double(DevicePanel.extraRange.upperBound), target: nil, action: nil)
    // Files and Library
    let libraryPreview = SettingsController.checkbox("Play an audio file when it is clicked in Library ▸ Files")
    private let libraryFolders = NSStackView()
    /// Search across every page: the words of each row, by page.
    let search = NSSearchField()
    private var searchIndex: [(pane: Pane, text: String, label: NSTextField?)] = []
    private var rowsOnlyFor: [(rows: [NSGridRow], when: () -> Bool)] = []
    private(set) var matches: [Pane] = []
    private var sliderValues: [NSSlider: (NSTextField, (Double) -> String)] = [:]
    /// The keyboard-shortcut editor, shown in its own pane.
    let shortcuts = ShortcutEditorController()

    private var paneViews: [Pane: NSView] = [:]
    private var sidebarButtons: [NSButton] = []
    /// The chosen page's highlight: one layer that glides from page to page (the motion review: selection snapped).
    private let selectionMark = CALayer()
    private weak var sidebarView: NSView?
    private lazy var backdrop: PrismBackdropView = {
        let back = PrismBackdropView(frame: .zero)
        back.autoresizingMask = [.width, .height]
        back.panes = { b in [NSRect(x: 8, y: 8, width: 174, height: b.height - 16), NSRect(x: 190, y: 8, width: b.width - 198, height: b.height - 16)] }
        return back
    }()
    /// Prism: glass over the light field (one pane for the sidebar, one for the pages); other looks: solid panels.
    private func applyLookBackground() {
        let prism = Theme.activeStyle == .prism
        if let content = window?.contentView { backdrop.frame = content.bounds; content.layer?.backgroundColor = (prism ? NSColor.clear : Theme.panel).cgColor }
        backdrop.isHidden = !prism
        backdrop.needsDisplay = true
        sidebarView?.layer?.backgroundColor = (prism ? NSColor.clear : Theme.window).cgColor
    }
    private let paneHost = NSView()
    private(set) var pane: Pane = .general
    private var main: MainWindowController? { (NSApp.delegate as? AppDelegate)?.main }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.autorecalculatesKeyViewLoop = true // Tab follows the layout (keyboard-only use)
        window.title = "Settings"
        window.appearance = Theme.appearance
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.panel.cgColor
        window.contentView = content
        defer {
            if Theme.activeStyle == .atelier { // the parchment over the whole sheet (never takes clicks)
                let paper = PaperGrainView(frame: content.bounds)
                paper.autoresizingMask = [.width, .height]
                content.addSubview(paper)
            }
        }
        let atelier = Theme.look.mixer == .instrument
        // Sidebar.
        content.addSubview(backdrop) // Prism's glass; shown and hidden by applyLookBackground (a theme switch keeps this window)
        let sidebar = NSStackView()
        sidebarView = sidebar
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 2
        sidebar.edgeInsets = NSEdgeInsets(top: 16, left: 10, bottom: 10, right: 10)
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = (Theme.activeStyle == .prism ? NSColor.clear : Theme.window).cgColor
        search.placeholderAttributedString = NSAttributedString(string: "Search Settings", attributes: [.foregroundColor: Theme.textDim, .font: Theme.ui(11.5)])
        search.sendsSearchStringImmediately = true
        search.target = self; search.action = #selector(searchChanged(_:))
        search.translatesAutoresizingMaskIntoConstraints = false
        search.widthAnchor.constraint(equalToConstant: 170).isActive = true
        search.setAccessibilityLabel("Search Settings")
        sidebar.addArrangedSubview(search)
        sidebar.setCustomSpacing(10, after: search)
        for p in Pane.allCases {
            // Symbols centred in one fixed-width box, so every title starts at the same x (the audit: ragged labels).
            let b = NSButton(title: "  " + p.title, image: Self.fixedSymbol(p.symbol, width: 20),
                             target: self, action: #selector(paneChosen(_:)))
            b.tag = p.rawValue
            b.isBordered = false
            b.imagePosition = .imageLeading
            b.alignment = .left
            b.font = atelier ? Theme.title(13.5) : Theme.ui(12.5, .medium)
            b.contentTintColor = Theme.textDim
            b.wantsLayer = true
            b.layer?.cornerRadius = atelier ? 0 : 6
            if atelier { // the chosen section is marked by a red rule at its edge (no rounded pill)
                let rule = CALayer()
                rule.name = "rule"
                rule.backgroundColor = Atelier.vermilion.cgColor
                rule.frame = CGRect(x: 0, y: 4, width: 2, height: 22)
                rule.isHidden = true
                b.layer?.addSublayer(rule)
            }
            b.translatesAutoresizingMaskIntoConstraints = false
            b.heightAnchor.constraint(equalToConstant: 28).isActive = true
            b.widthAnchor.constraint(equalToConstant: 170).isActive = true
            b.setAccessibilityLabel(p.title)
            sidebarButtons.append(b)
            sidebar.addArrangedSubview(b)
        }
        for v in [sidebar, paneHost] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor), sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor), sidebar.widthAnchor.constraint(equalToConstant: 190),
            paneHost.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor), paneHost.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            paneHost.topAnchor.constraint(equalTo: content.topAnchor), paneHost.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        buildPanes()
        // The shortcut editor lives in this window: its sheets and focus belong here now.
        if let editorContent = shortcuts.window?.contentView {
            shortcuts.window?.contentView = NSView()
            paneViews[.shortcuts] = editorContent
        }
        shortcuts.window = window
        select(.general)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ pane: Pane? = nil) {
        if let pane { select(pane) }
        refresh()
        Atelier.unifyFonts(in: window?.contentView)
        // Placed before it shows: showWindow made it visible first, so the old check never centered it and it opened at
        // its creation origin, the screen's bottom-left corner.
        guard let window else { return }
        if window.isVisible { window.makeKeyAndOrderFront(nil) } else { showCentered(window) }
    }
    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    func windowWillClose(_ notification: Notification) { shortcuts.windowWillClose(notification) }

    @objc private func paneChosen(_ sender: NSButton) { Pane(rawValue: sender.tag).map(select) }
    func select(_ p: Pane) {
        pane = p
        paneHost.subviews.forEach { $0.removeFromSuperview() }
        guard let v = paneViews[p] else { return }
        Theme.tintControls(in: v)
        if window?.isVisible == true { Motion.pageIn(v) }
        v.translatesAutoresizingMaskIntoConstraints = false
        paneHost.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: paneHost.leadingAnchor), v.trailingAnchor.constraint(equalTo: paneHost.trailingAnchor),
            v.topAnchor.constraint(equalTo: paneHost.topAnchor), v.bottomAnchor.constraint(equalTo: paneHost.bottomAnchor),
        ])
        let atelier = Theme.look.mixer == .instrument
        for b in sidebarButtons {
            let on = b.tag == p.rawValue
            b.layer?.backgroundColor = nil
            b.layer?.sublayers?.first { $0.name == "rule" }?.isHidden = !on || !atelier
            b.contentTintColor = on ? Theme.text : Theme.textDim
        }
        if let side = sidebarView, let chosen = sidebarButtons.first(where: { $0.tag == p.rawValue }) {
            side.wantsLayer = true
            side.layoutSubtreeIfNeeded()
            if selectionMark.superlayer == nil {
                selectionMark.backgroundColor = (atelier ? Theme.laneHighlight : Theme.selection.withAlphaComponent(0.35)).cgColor
                selectionMark.cornerRadius = atelier ? 0 : 6
                side.layer?.insertSublayer(selectionMark, at: 0)
                CATransaction.begin(); CATransaction.setDisableActions(true); selectionMark.frame = chosen.frame; CATransaction.commit()
            } else {
                // Graphite quick and exact, Warm Analog a touch slower, Prism and Atelier softer.
                let d = switch Theme.look.motion { case .glass: 0.3; case .drafting: 0.28; case .lamp: 0.22; default: 0.16 }
                Motion.layers(d, timing: .easeInEaseOut) { selectionMark.frame = chosen.frame }
            }
        }
        window?.title = p == .general ? "Settings" : "Settings: \(p.title)"
    }

    // MARK: Building

    /// A check box in the sheet's label style (the audit: two were set larger, in another face).
    static func checkbox(_ title: String) -> NSButton {
        let b = Theme.checkbox(title)
        b.font = Theme.look.mixer == .instrument ? Theme.title(13) : Theme.ui(12)
        return b
    }
    /// An SF Symbol drawn centred in a box of fixed width, so a column of icon buttons lines its titles up.
    static func fixedSymbol(_ name: String, width: CGFloat) -> NSImage {
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) ?? NSImage()
        let h = max(16, symbol.size.height)
        let img = NSImage(size: NSSize(width: width, height: h), flipped: false) { r in
            symbol.draw(in: NSRect(x: (r.width - symbol.size.width) / 2, y: (r.height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height))
            return true
        }
        img.isTemplate = true
        return img
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = Theme.look.mixer == .instrument ? Theme.title(13) : Theme.ui(12, .medium)
        l.textColor = Theme.text
        l.alignment = .right
        return l
    }
    private func note(_ s: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = Theme.ui(11)
        l.textColor = Theme.textDim
        l.preferredMaxLayoutWidth = 420
        return l
    }
    private func smallButton(_ title: String, _ sel: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = Theme.ui(11)
        return b
    }
    private func row(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.spacing = 8
        s.alignment = .centerY
        return s
    }
    /// A pane: a title, then rows of (label, control, optional explanation) in a form grid.
    private func pane(_ id: Pane, _ title: String, _ intro: String, _ rows: [(String, NSView, String?)],
                      onlyFor: [String: () -> Bool] = [:]) -> NSView {
        let v = FlippedView()
        let heading = NSTextField(labelWithString: title)
        heading.font = Theme.ui(20, .semibold)
        heading.textColor = Theme.text
        let sub = note(intro)
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 14
        searchIndex.append((id, title + " " + intro, nil))
        for (name, control, explain) in rows {
            let l = label(name)
            // VoiceOver names the control by its row label (unless it already has its own name).
            if (control.accessibilityLabel() ?? "").isEmpty { control.setAccessibilityTitleUIElement(l) }
            let first = grid.numberOfRows
            grid.addRow(with: [l, control])
            let e = explain.map(note)
            if let e { grid.addRow(with: [NSGridCell.emptyContentView, e]) }
            if let r = grid.row(at: grid.numberOfRows - 1) as NSGridRow? { r.bottomPadding = 10 }
            let words = [name, (control as? NSButton)?.title ?? "", control.toolTip ?? "", explain ?? "",
                         (control as? NSPopUpButton)?.itemTitles.joined(separator: " ") ?? ""].joined(separator: " ")
            searchIndex.append((id, words, l))
            if let when = onlyFor[name] { rowsOnlyFor.append(((first..<grid.numberOfRows).map { grid.row(at: $0) }, when)) }
        }
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 150
        grid.rowAlignment = .firstBaseline
        for v2 in [heading, sub, grid] as [NSView] { v2.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(v2) }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 28), heading.topAnchor.constraint(equalTo: v.topAnchor, constant: 22),
            sub.leadingAnchor.constraint(equalTo: heading.leadingAnchor), sub.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 4),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -28),
            grid.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10), grid.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -28),
            grid.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -24),
        ])
        // Long panes scroll.
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        v.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = v
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            v.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])
        return scroll
    }
    /// A slider with its value printed beside it (and optional end captions).
    private func slider(_ s: NSSlider, _ sel: Selector, width: CGFloat = 200, _ format: @escaping (Double) -> String,
                        from: String? = nil, to: String? = nil) -> NSView {
        s.target = self; s.action = sel
        s.isContinuous = true
        s.widthAnchor.constraint(equalToConstant: width).isActive = true
        let value = NSTextField(labelWithString: "")
        value.font = Theme.mono(10.5); value.textColor = Theme.textDim
        sliderValues[s] = (value, format)
        var views: [NSView] = []
        func caption(_ t: String) -> NSTextField { let l = NSTextField(labelWithString: t); l.font = Theme.ui(10.5); l.textColor = Theme.textDim; return l }
        if let from { views.append(caption(from)) }
        views.append(s)
        if let to { views.append(caption(to)) }
        views.append(value)
        return row(views)
    }
    private func showSliderValues() { for (s, (label, format)) in sliderValues { label.stringValue = format(s.doubleValue) } }

    private func buildPanes() {
        // General
        comingFrom.addItem(withTitle: "Not chosen")
        comingFrom.addItems(withTitles: SourceDAW.allCases.map(\.title))
        comingFrom.target = self; comingFrom.action = #selector(comingFromChanged(_:))
        copyAudio.target = self; copyAudio.action = #selector(copyChanged(_:))
        copyAudio.toolTip = "Keeps saved projects easier to move between computers."
        automationMode.addItems(withTitles: ["Read", "Touch", "Latch"])
        automationMode.target = self; automationMode.action = #selector(automationChanged(_:))
        for (b, sel) in [(readoutsFade, #selector(readoutsChanged(_:))), (selectionGlow, #selector(selectionChanged(_:))),
                         (gainRings, #selector(gainRingsChanged(_:))), (showHints, #selector(showHintsChanged(_:))),
                         (libraryPreview, #selector(libraryPreviewChanged(_:)))] { b.target = self; b.action = sel }
        paneViews[.general] = pane(.general, "General", "How Dalnok writes automation, explains itself and speaks your old DAW's language.", [
            ("Coming from", comingFrom, "The command palette and Concept Guide also answer to that DAW's words for things."),
            ("Automation", automationMode, "Read plays automation. Touch writes while you hold a control during playback; Latch keeps writing until the transport stops."),
            ("Hints", showHints, "Like a hover tooltip without the wait: every button, knob and clip edge says what it does."),
            ("Welcome", smallButton("Show the Welcome Guide", #selector(showWelcome)), nil),
            ("First launch", smallButton("Choose Look and Shortcuts Again…", #selector(showFirstLaunch)), nil),
        ])
        // Appearance
        for s in Theme.Style.allCases { themePicker.addItem(withTitle: s.title) }
        themePicker.target = self; themePicker.action = #selector(themeChanged(_:))
        variantPicker.addItems(withTitles: ["Match System", "Light", "Dark"])
        variantPicker.target = self; variantPicker.action = #selector(variantChanged(_:))
        variantPicker.setAccessibilityLabel("Light or dark version")
        relaunch.bezelStyle = .rounded
        relaunch.controlSize = .small
        relaunch.target = self; relaunch.action = #selector(relaunchTapped(_:))
        relaunch.toolTip = "Quit and reopen Dalnok with the new appearance (you'll be asked to save changes first)"
        appearanceNote.font = Theme.ui(11); appearanceNote.textColor = Theme.textDim
        appearanceNote.preferredMaxLayoutWidth = 380
        barsAndBeats.target = self; barsAndBeats.action = #selector(barsChanged(_:))
        secondaryClock.target = self; secondaryClock.action = #selector(clockChanged(_:))
        trackHeight.setAccessibilityLabel("Default track height")
        clipBounce.setAccessibilityLabel("Clip bounce")
        peakHold.setAccessibilityLabel("Plug-in meter peak hold")
        trackHeight.target = self; trackHeight.action = #selector(trackHeightChanged(_:))
        trackHeight.widthAnchor.constraint(equalToConstant: 200).isActive = true
        trackHeightValue.font = Theme.mono(11); trackHeightValue.textColor = Theme.textDim
        deviceMeters.target = self; deviceMeters.action = #selector(metersChanged(_:))
        deviceMeters.title = "Show input and output meters on each unit"
        deviceMeters.toolTip = "Thin level meters on each plug-in's faceplate in the device panel"
        graphiteControllers.addItems(withTitles: ["Digital", "Brushed Metal"])
        graphiteControllers.target = self; graphiteControllers.action = #selector(graphiteControllersChanged(_:))
        graphiteControllers.setAccessibilityLabel("Graphite plug-in controllers")
        wear.toolTip = "Scratches and grime on the metal, dust and smudges on the displays' glass"
        wear.setAccessibilityLabel("Plug-in wear")
        vuBallistics.addItems(withTitles: ["Standard VU (300 ms)", "Fast (100 ms)"])
        vuBallistics.target = self; vuBallistics.action = #selector(vuChanged(_:))
        panelHeight.setAccessibilityLabel("Device panel height")
        plainDials.addItems(withTitles: ["Drawn instruments", "Plain dials"])
        plainDials.target = self; plainDials.action = #selector(plainDialsChanged(_:))
        plainDials.setAccessibilityLabel("Plug-in controls")
        figureMotion.addItems(withTitles: ["Moving, still under the pointer", "Always moving", "Still until pointed at"])
        figureMotion.target = self; figureMotion.action = #selector(figureMotionChanged(_:))
        figureMotion.setAccessibilityLabel("Figure motion")
        let pct: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }, secs: (Double) -> String = { String(format: "%.1f s", $0) }
        let rack = { Theme.look.devices == .rack } // the faceplate rows: Graphite's rack units only
        paneViews[.appearance] = pane(.appearance, "Appearance", "The look of Dalnok and how the arrangement and plug-ins are laid out.", [
            ("Theme", themePicker, nil),
            ("Light or dark", variantPicker, "Prism and Atelier come in light and dark versions; Graphite and Warm Analog are dark."),
            ("", row([appearanceNote, relaunch]), nil),
            ("Ruler and clock", barsAndBeats, nil),
            ("", secondaryClock, "Real time when the main display shows bars, and bars when it shows real time."),
            ("Track meters", gainRings, nil),
            ("Track height", row([trackHeight, trackHeightValue, smallButton("Reset All Tracks", #selector(resetTrackHeights))]),
             "Drag a track header's bottom edge to size one track (double-click it for the default), or ⌥-scroll over the tracks to size them all."),
            ("Clip bounce", slider(clipBounce, #selector(clipBounceChanged(_:)), { String(format: "%.0f%%", $0 * 100) }, from: "Calm", to: "Bouncy"),
             "How lively dragged, dropped, new and deleted clips move: the lift, the spring between grid steps, the lean and the settle."),
            ("Device panel", slider(panelHeight, #selector(panelHeightChanged(_:)), { "+\(Int($0)) pt" }, from: "Compact", to: "Tall"),
             "Also by dragging the panel's top edge. Taller panels show more of each plug-in's parameters at once."),
            ("Graphite controllers", graphiteControllers, "Digital telemetry surfaces or brushed metal faceplates with machined knobs and moving-coil meters. Applies immediately."),
            ("Wear", slider(wear, #selector(wearChanged(_:)), pct), "Scratches and patina on brushed-metal controllers."),
            ("VU needle", vuBallistics, "Response speed of moving-coil plug-in meters."),
            ("Plug-in controls", plainDials, "Atelier draws each parameter as an instrument (a sextant, a ruler, an inclined plane…); plain dials are quicker to read at a glance."),
            ("Figure motion", figureMotion, "Whether a plug-in's drawing keeps moving while you point at it, or moves only then."),
            ("Selection", selectionGlow, nil),
            ("Plug-in meters", deviceMeters, nil),
            ("Peak hold", slider(peakHold, #selector(peakHoldChanged(_:)), secs), "How long the IN/OUT meters hold their highest LED."),
            ("Displays", smallButton("Reset Display Choices", #selector(resetDisplays)), "Back to the display Dalnok picks for each plug-in (right-click a unit ▸ Display to choose one)."),
            ("Motion", note("Animations follow System Settings ▸ Accessibility ▸ Display ▸ Reduce motion."), nil),
        ], onlyFor: ["Graphite controllers": rack, "Plug-in controls": { Theme.look.devices == .schematic }, "Figure motion": { [.schematic, .cards].contains(Theme.look.devices) }, "Plug-in meters": rack, "Peak hold": rack, "VU needle": { rack() && Faceplate.brushedMetal }, "Wear": { rack() && Faceplate.brushedMetal }, "Displays": { Theme.look.devices != .schematic }])
        // Audio
        for p in [outputPopup, inputPopup] { p.menu?.delegate = self; p.widthAnchor.constraint(equalToConstant: 320).isActive = true }
        outputPopup.menu?.title = "Output Device"
        inputPopup.menu?.title = "Recording Input"
        paneViews[.audio] = pane(.audio, "Audio", "Where Dalnok plays to and records from.", [
            ("Output", outputPopup, "The sample rate follows the device."),
            ("Recording input", inputPopup, "A device with inputs and outputs; Dalnok compensates for the latency it reports."),
        ])
        // MIDI
        midiInputs.font = Theme.ui(12); midiInputs.textColor = Theme.text
        midiInputs.preferredMaxLayoutWidth = 380
        paneViews[.midi] = pane(.midi, "MIDI", "Keyboards and controllers.", [
            ("MIDI inputs", midiInputs, "Every connected MIDI input plays the armed instrument track. Devices appear here as they are connected."),
        ])
        // Recording
        countIn.target = self; countIn.action = #selector(countInChanged(_:))
        metronome.target = self; metronome.action = #selector(metronomeChanged(_:))
        inputMonitoring.target = self; inputMonitoring.action = #selector(monitoringChanged(_:))
        paneViews[.recording] = pane(.recording, "Recording", "What happens when you press Record.", [
            ("Before recording", countIn, nil),
            ("Click", metronome, "Also on the control bar (K)."),
            ("Monitoring", inputMonitoring, "Use headphones to avoid feedback."),
            ("Takes", smallButton("Show Recordings in Finder", #selector(showRecordings)), "Every take is written as it records, so a crash or power cut keeps what was played."),
        ])
        // Plug-ins
        isolatePlugins.target = self; isolatePlugins.action = #selector(isolationChanged(_:))
        isolatePlugins.toolTip = "Each third-party plug-in runs in its own process, so a crash or hang can't take Dalnok down"
        paneViews[.plugins] = pane(.plugins, "Plug-ins", "Where plug-ins come from and how safely they run.", [
            ("Library", smallButton("Open Plug-in Manager…", #selector(openPlugins)), "Scan, validate, favorite and tag your VST3, CLAP and Audio Unit plug-ins."),
            ("Safety", isolatePlugins, "A plug-in that crashes or stops responding is switched off and reported instead of stopping Dalnok; Load restarts it. Applies to plug-ins loaded from now on. Each plug-in's editor opens in its own window beside the plug-in window."),
        ])
        // Files and Library
        libraryFolders.orientation = .vertical
        libraryFolders.alignment = .leading
        libraryFolders.spacing = 4
        paneViews[.files] = pane(.files, "Files and Library", "Where projects keep their audio and which folders the Library browses.", [
            ("Projects", copyAudio, nil),
            ("Preview", libraryPreview, "Also on the Files place in the Library."),
            ("Library folders", libraryFolders, "Music, Desktop, Downloads and Home are always listed; add your sample folders here or with Library ▸ Files ▸ Add Folder."),
            ("Recovery", smallButton("Show Recovery Snapshots in Finder", #selector(showRecovery)), "Dalnok saves a copy of your work every few minutes; after a crash it offers the latest."),
        ])
        // Advanced: fine-tuning nobody needs to touch.
        paneViews[.advanced] = pane(.advanced, "Advanced", "Fine-tuning for how plug-ins move and light. You shouldn't need these.", [
            ("Bypassed: shrink", slider(bypassShrink, #selector(bypassChanged(_:)), pct), "How far a turned-off unit sits back."),
            ("Bypassed: dim", slider(bypassDim, #selector(bypassChanged(_:)), pct), "How much darker a turned-off unit looks."),
            ("Bypass motion", slider(bypassMotion, #selector(bypassChanged(_:)), secs), "How long the unit takes to sit back or come forward."),
            ("Lights fade", slider(lightFade, #selector(bypassChanged(_:)), secs), "How long LEDs, screens and lamps take to go out or warm up (0 s: at once)."),
            ("Readouts", readoutsFade, nil),
            ("", smallButton("Restore Plug-in Defaults", #selector(restorePluginDefaults)), nil),
        ])
        searchIndex.append((.shortcuts, "Keyboard Shortcuts keys preset Logic Ableton Pro Tools Cubase Studio One REAPER", nil))
    }

    /// The Library's added folders, each with a Remove button, then Add Folder.
    private func refreshLibraryFolders() {
        libraryFolders.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, u) in LibraryFiles.userFolders.enumerated() {
            let name = NSTextField(labelWithString: u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            name.font = Theme.ui(12); name.textColor = Theme.text; name.lineBreakMode = .byTruncatingMiddle
            name.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true
            let remove = smallButton("Remove", #selector(removeLibraryFolder(_:)))
            remove.tag = i
            remove.setAccessibilityLabel("Remove \(u.lastPathComponent) from the Library")
            libraryFolders.addArrangedSubview(row([name, remove]))
        }
        if LibraryFiles.userFolders.isEmpty { libraryFolders.addArrangedSubview(note("No folders added.")) }
        libraryFolders.addArrangedSubview(smallButton("Add Folder…", #selector(addLibraryFolder)))
    }

    /// Search: the pages with a match stay lit in the sidebar, the first one opens, and matching row names light up.
    @objc func searchChanged(_ sender: Any?) {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        let hidden = Set(rowsOnlyFor.filter { !$0.when() }.flatMap(\.rows).compactMap { row in (0..<row.numberOfCells).compactMap { row.cell(at: $0).contentView as? NSTextField }.first }.map(ObjectIdentifier.init))
        let hits = q.isEmpty ? [] : searchIndex.filter { e in
            e.text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil && !(e.label.map { hidden.contains(ObjectIdentifier($0)) } ?? false)
        }
        matches = Pane.allCases.filter { p in hits.contains { $0.pane == p } }
        for b in sidebarButtons { b.alphaValue = q.isEmpty || matches.contains { $0.rawValue == b.tag } ? 1 : 0.35 }
        for e in searchIndex { e.label?.textColor = hits.contains { $0.label === e.label && e.label != nil } ? Theme.accent : Theme.text }
        if let first = matches.first, !matches.contains(pane) { select(first) }
    }

    // MARK: State

    func refresh() {
        applyLookBackground()
        comingFrom.selectItem(at: SourceDAW.preferred.flatMap { SourceDAW.allCases.firstIndex(of: $0).map { $0 + 1 } } ?? 0)
        copyAudio.state = MainWindowController.copyAudioOnSave ? .on : .off
        automationMode.selectItem(at: AutomationWriter.mode.rawValue)
        themePicker.selectItem(at: Theme.Style.allCases.firstIndex(of: Theme.preferredStyle) ?? 0)
        variantPicker.selectItem(at: Self.variantChoices.firstIndex(of: Theme.variantPreference) ?? 0)
        variantPicker.isEnabled = Theme.preferredStyle.variants.count > 1
        appearanceNote.stringValue = Theme.preferredStyle == Theme.activeStyle
            ? Theme.activeStyle.summary + "."
            : "The appearance changes when recording stops, or relaunch now."
        relaunch.isHidden = Theme.preferredStyle == Theme.activeStyle
        barsAndBeats.state = TimelineView.barsAndBeats ? .on : .off
        secondaryClock.state = TransportBar.showsSecondaryClock ? .on : .off
        trackHeight.doubleValue = Double(Theme.trackHeight)
        trackHeightValue.stringValue = "\(Int(Theme.trackHeight)) pt"
        outputPopup.removeAllItems(); outputPopup.addItem(withTitle: main?.outputDeviceDescription() ?? "Output")
        inputPopup.removeAllItems(); inputPopup.addItem(withTitle: main?.recordingDevice?.name ?? "No recording input")
        let sources = Engine.midiSources().map(\.name)
        midiInputs.stringValue = sources.isEmpty ? "None connected" : sources.joined(separator: ", ")
        inputMonitoring.state = MainWindowController.inputMonitoring ? .on : .off
        countIn.state = MainWindowController.countIn ? .on : .off
        metronome.state = MainWindowController.metronomeOn ? .on : .off
        deviceMeters.state = Faceplate.showMeters ? .on : .off
        isolatePlugins.state = Engine.isolatePlugins ? .on : .off
        isolatePlugins.isEnabled = Engine.pluginHostAvailable
        graphiteControllers.selectItem(at: Faceplate.brushedMetal ? 1 : 0)
        wear.doubleValue = Faceplate.wear
        clipBounce.doubleValue = Double(ClipLift.bounce)
        showHints.state = MainWindowController.showsHints ? .on : .off
        peakHold.doubleValue = Faceplate.peakHold
        vuBallistics.selectItem(at: Faceplate.fastVU ? 1 : 0)
        bypassShrink.doubleValue = Faceplate.bypassShrink
        bypassDim.doubleValue = Faceplate.bypassDim
        bypassMotion.doubleValue = Faceplate.bypassMotion
        lightFade.doubleValue = Faceplate.lightFade
        readoutsFade.state = Faceplate.readoutsFade ? .on : .off
        selectionGlow.state = Faceplate.selectionGlow ? .on : .off
        gainRings.state = GainKnob.showsLevel ? .on : .off
        panelHeight.doubleValue = Double(DevicePanel.extra)
        plainDials.selectItem(at: Faceplate.plainDials ? 1 : 0)
        figureMotion.selectItem(at: Faceplate.figureMotion.rawValue)
        libraryPreview.state = LibraryPreview.enabled ? .on : .off
        refreshLibraryFolders()
        for (rows, when) in rowsOnlyFor { let on = when(); rows.forEach { $0.isHidden = !on } }
        showSliderValues()
    }

    /// The device pull-downs list what the main window's menus list, built fresh each time they open.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let main else { return }
        let source = NSMenu(title: menu.title)
        main.menuNeedsUpdate(source)
        let title = menu.items.first?.title ?? menu.title
        menu.removeAllItems()
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "") // a pull-down's title
        for item in source.items {
            if item.isSeparatorItem { menu.addItem(.separator()); continue }
            guard let action = item.action else {
                let info = NSMenuItem(title: item.title, action: nil, keyEquivalent: ""); info.isEnabled = false; menu.addItem(info); continue
            }
            let target = item.target ?? main
            let copy = ClosureMenuItem(title: item.title) { [weak self] in
                NSApp.sendAction(action, to: target, from: item)
                self?.refresh()
            }
            copy.state = item.state
            copy.isEnabled = item.isEnabled
            copy.toolTip = item.toolTip
            menu.addItem(copy)
        }
    }

    // MARK: Actions

    @objc func comingFromChanged(_ sender: Any?) {
        let i = comingFrom.indexOfSelectedItem
        SourceDAW.preferred = i > 0 ? SourceDAW.allCases[i - 1] : nil
    }
    @objc func copyChanged(_ sender: Any?) { MainWindowController.copyAudioOnSave = copyAudio.state == .on }
    @objc func automationChanged(_ sender: Any?) {
        let sel: Selector = [#selector(MainWindowController.automationRead(_:)), #selector(MainWindowController.automationTouch(_:)),
                             #selector(MainWindowController.automationLatch(_:))][max(0, min(2, automationMode.indexOfSelectedItem))]
        if let main { NSApp.sendAction(sel, to: main, from: self) }
    }
    @objc private func showWelcome() { main?.welcome.show() }
    @objc func relaunchTapped(_ sender: Any?) {
        (NSApp.delegate as? AppDelegate)?.relaunchOnQuit = true
        NSApp.terminate(nil) // a cancelled save prompt clears the flag (AppDelegate.applicationShouldTerminate)
    }
    @objc func themeChanged(_ sender: Any?) {
        let i = themePicker.indexOfSelectedItem
        guard Theme.Style.allCases.indices.contains(i) else { return }
        Theme.preferredStyle = Theme.Style.allCases[i]
        // Live: the windows rebuild in the new style (while recording, the change waits for a relaunch).
        _ = (NSApp.delegate as? AppDelegate)?.switchTheme(to: Theme.preferredStyle)
        refresh()
    }
    @objc func variantChanged(_ sender: Any?) {
        let i = variantPicker.indexOfSelectedItem
        guard Self.variantChoices.indices.contains(i) else { return }
        Theme.variantPreference = Self.variantChoices[i]
        _ = (NSApp.delegate as? AppDelegate)?.switchTheme(to: Theme.activeStyle)
        refresh()
    }
    @objc func barsChanged(_ sender: Any?) {
        if (barsAndBeats.state == .on) != TimelineView.barsAndBeats, let main { main.toggleBarsAndBeats(nil) }
    }
    @objc func clockChanged(_ sender: Any?) { TransportBar.showsSecondaryClock = secondaryClock.state == .on }
    @objc func trackHeightChanged(_ sender: Any?) {
        main?.setTrackHeight(CGFloat(trackHeight.doubleValue.rounded()))
        trackHeightValue.stringValue = "\(Int(Theme.trackHeight)) pt"
    }
    @objc private func resetTrackHeights() {
        main?.setTrackHeight(Theme.baseTrackHeight)
        refresh()
    }
    @objc func monitoringChanged(_ sender: Any?) {
        if (inputMonitoring.state == .on) != MainWindowController.inputMonitoring { main?.toggleInputMonitoring(nil) }
        refresh()
    }
    @objc func countInChanged(_ sender: Any?) {
        if (countIn.state == .on) != MainWindowController.countIn { main?.toggleCountIn(nil) }
        refresh()
    }
    @objc func metronomeChanged(_ sender: Any?) {
        if (metronome.state == .on) != MainWindowController.metronomeOn { main?.toggleMetronome(nil) }
        refresh()
    }
    @objc func metersChanged(_ sender: Any?) { Faceplate.showMeters = deviceMeters.state == .on }
    @objc func isolationChanged(_ sender: Any?) { Engine.isolatePlugins = isolatePlugins.state == .on }
    @objc func showHintsChanged(_ sender: Any?) { MainWindowController.showsHints = showHints.state == .on }
    @objc func clipBounceChanged(_ sender: Any?) { ClipLift.bounce = CGFloat(clipBounce.doubleValue); showSliderValues() }
    @objc func graphiteControllersChanged(_ sender: Any?) {
        Faceplate.brushedMetal = graphiteControllers.indexOfSelectedItem == 1
        refresh()
    }
    @objc func wearChanged(_ sender: Any?) { Faceplate.wear = wear.doubleValue; showSliderValues() }
    @objc func peakHoldChanged(_ sender: Any?) { Faceplate.peakHold = peakHold.doubleValue; showSliderValues() }
    @objc func vuChanged(_ sender: Any?) { Faceplate.fastVU = vuBallistics.indexOfSelectedItem == 1 }
    @objc func bypassChanged(_ sender: Any?) {
        Faceplate.bypassShrink = bypassShrink.doubleValue
        Faceplate.bypassDim = bypassDim.doubleValue
        Faceplate.bypassMotion = bypassMotion.doubleValue
        Faceplate.lightFade = lightFade.doubleValue
        showSliderValues()
    }
    @objc func readoutsChanged(_ sender: Any?) { Faceplate.readoutsFade = readoutsFade.state == .on }
    @objc func selectionChanged(_ sender: Any?) { Faceplate.selectionGlow = selectionGlow.state == .on }
    @objc func gainRingsChanged(_ sender: Any?) { GainKnob.showsLevel = gainRings.state == .on }
    @objc private func restorePluginDefaults() {
        for key in Faceplate.preferenceKeys { UserDefaults.standard.removeObject(forKey: key) }
        NotificationCenter.default.post(name: Faceplate.wearChanged, object: nil)
        NotificationCenter.default.post(name: Faceplate.metersChanged, object: nil)
        refresh()
    }
    @objc private func resetDisplays() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("faceplate.display.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        main?.devicePanel.rebuildAll()
    }
    @objc private func openPlugins() { main?.showPlugins(nil) }
    @objc private func showFirstLaunch() { main?.shortcutChooser.show() }
    @objc func figureMotionChanged(_ sender: Any?) {
        Faceplate.figureMotion = Faceplate.FigureMotion(rawValue: figureMotion.indexOfSelectedItem) ?? .holdUnderPointer
    }
    @objc func plainDialsChanged(_ sender: Any?) {
        Faceplate.plainDials = plainDials.indexOfSelectedItem == 1
        main?.devicePanel.rebuildAll()
    }
    @objc func panelHeightChanged(_ sender: Any?) {
        DevicePanel.extra = CGFloat(panelHeight.doubleValue.rounded())
        showSliderValues()
        guard let main else { return }
        main.devicePanel.applyHeight()
        if NSApp.currentEvent?.type != .leftMouseDragged { main.devicePanel.rebuildAll() } // rebuilt once, when let go
    }
    @objc func libraryPreviewChanged(_ sender: Any?) {
        LibraryPreview.enabled = libraryPreview.state == .on
        main?.library.previewToggle.state = libraryPreview.state
    }
    @objc private func addLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.prompt = "Add to Library"
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK else { return }
            for u in panel.urls { self?.main?.library.addFolder(u) }
            self?.refresh()
        }
    }
    @objc private func removeLibraryFolder(_ sender: NSButton) {
        var folders = LibraryFiles.userFolders
        guard folders.indices.contains(sender.tag) else { return }
        folders.remove(at: sender.tag)
        LibraryFiles.userFolders = folders
        main?.library.reload()
        refresh()
    }
    @objc private func showRecordings() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Dalnok/Recordings")
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }
    @objc private func showRecovery() { if let d = main?.recoveryDirectory { NSWorkspace.shared.activateFileViewerSelecting([d]) } }
}
