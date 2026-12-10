// Workspaces (Window ▸ Workspaces): named arrangements of the main window's panels — which of the Library, Inspector,
// mixer, bottom panel (clip editor or devices) and clip launcher are open, and their sizes. A workspace is a set of
// values for the same preferences the panels already remember, so there is one layout system: applying one runs the
// ordinary panel toggles (with their motion) and changing a panel by hand never fights a workspace.
// Built-in workspaces cover common jobs; your own are saved by name. Nothing here is project state.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

struct Workspace: Equatable {
    var name: String
    var library = false, inspector = false, mixer = false, bottom = false, launcher = false
    var bottomMode: MainWindowController.BottomMode = .devices
    /// Sizes; nil keeps the current one (built-in workspaces only set what defines them).
    var libraryWidth: CGFloat?, inspectorWidth: CGFloat?, mixerHeight: CGFloat?, deviceExtra: CGFloat?, clipHeight: CGFloat?
    /// What the workspace is for (menu tooltip).
    var purpose = ""

    static let builtIn: [Workspace] = [
        Workspace(name: "Arrange", inspector: true, bottom: true, bottomMode: .devices,
                  purpose: "The arrangement, the Inspector and the selected track's plug-ins"),
        Workspace(name: "Record", inspector: true, mixer: true, mixerHeight: 300,
                  purpose: "Arming, inputs, monitoring and levels: the Inspector and a compact mixer"),
        Workspace(name: "Compose", library: true, bottom: true, bottomMode: .clip, clipHeight: 380,
                  purpose: "MIDI and clip editing: instruments in the Library, a tall clip editor"),
        Workspace(name: "Sound Design", library: true, bottom: true, bottomMode: .devices, deviceExtra: 140,
                  purpose: "Building chains: the plug-in browser and a tall device panel"),
        Workspace(name: "Mix", inspector: true, mixer: true, mixerHeight: 460,
                  purpose: "The full mixer with the Inspector for sends and inserts"),
        Workspace(name: "Perform", mixer: true, launcher: true, mixerHeight: 300,
                  purpose: "Clip launcher and mixer for playing live"),
        Workspace(name: "Focus",
                  purpose: "Only the arrangement: every panel closed"),
    ]

    /// Saved workspaces, by name (preferences key "workspaces").
    static var saved: [Workspace] {
        get {
            let list = UserDefaults.standard.array(forKey: "workspaces") as? [[String: Any]] ?? []
            return list.compactMap(Workspace.init(plist:))
        }
        set { UserDefaults.standard.set(newValue.map(\.plist), forKey: "workspaces") }
    }

    var plist: [String: Any] {
        var d: [String: Any] = ["name": name, "library": library, "inspector": inspector, "mixer": mixer, "bottom": bottom,
                                "launcher": launcher, "bottomMode": bottomMode == .clip ? "clip" : "devices"]
        if let libraryWidth { d["libraryWidth"] = Double(libraryWidth) }
        if let inspectorWidth { d["inspectorWidth"] = Double(inspectorWidth) }
        if let mixerHeight { d["mixerHeight"] = Double(mixerHeight) }
        if let deviceExtra { d["deviceExtra"] = Double(deviceExtra) }
        if let clipHeight { d["clipHeight"] = Double(clipHeight) }
        return d
    }
    init(name: String, library: Bool = false, inspector: Bool = false, mixer: Bool = false, bottom: Bool = false, launcher: Bool = false,
         bottomMode: MainWindowController.BottomMode = .devices, libraryWidth: CGFloat? = nil, inspectorWidth: CGFloat? = nil,
         mixerHeight: CGFloat? = nil, deviceExtra: CGFloat? = nil, clipHeight: CGFloat? = nil, purpose: String = "") {
        self.name = name; self.library = library; self.inspector = inspector; self.mixer = mixer; self.bottom = bottom
        self.launcher = launcher; self.bottomMode = bottomMode; self.libraryWidth = libraryWidth; self.inspectorWidth = inspectorWidth
        self.mixerHeight = mixerHeight; self.deviceExtra = deviceExtra; self.clipHeight = clipHeight; self.purpose = purpose
    }
    init?(plist d: [String: Any]) {
        guard let name = d["name"] as? String, !name.isEmpty else { return nil }
        func size(_ k: String) -> CGFloat? { (d[k] as? Double).map { CGFloat($0) } }
        self.init(name: name, library: d["library"] as? Bool ?? false, inspector: d["inspector"] as? Bool ?? false,
                  mixer: d["mixer"] as? Bool ?? false, bottom: d["bottom"] as? Bool ?? false, launcher: d["launcher"] as? Bool ?? false,
                  bottomMode: d["bottomMode"] as? String == "clip" ? .clip : .devices,
                  libraryWidth: size("libraryWidth"), inspectorWidth: size("inspectorWidth"), mixerHeight: size("mixerHeight"),
                  deviceExtra: size("deviceExtra"), clipHeight: size("clipHeight"))
    }

    /// The panels as they are now (all sizes recorded).
    @MainActor static func current() -> Workspace {
        typealias W = MainWindowController
        return Workspace(name: "", library: W.showLibrary, inspector: W.showInspector, mixer: W.showMixer, bottom: W.showDevicePanel,
                         launcher: W.showLauncher, bottomMode: W.bottomMode, libraryWidth: LibraryPanel.storedWidth,
                         inspectorWidth: InspectorPanel.storedWidth, mixerHeight: MixerPanel.height, deviceExtra: DevicePanel.extra,
                         clipHeight: ClipEditorPanel.height)
    }

    /// Whether the panels now match this workspace (what it sets; sizes within a point).
    @MainActor func matchesCurrent() -> Bool {
        let c = Workspace.current()
        func near(_ a: CGFloat?, _ b: CGFloat?) -> Bool { a == nil || b == nil || abs(a! - b!) < 1 }
        return c.library == library && c.inspector == inspector && c.mixer == mixer && c.bottom == bottom && c.launcher == launcher
            && (!bottom || c.bottomMode == bottomMode)
            && near(libraryWidth, c.libraryWidth) && near(inspectorWidth, c.inspectorWidth) && near(mixerHeight, c.mixerHeight)
            && near(deviceExtra, c.deviceExtra) && near(clipHeight, c.clipHeight)
    }
}

extension MainWindowController {
    /// Opens and closes the panels (and sets their sizes) to match a workspace, through the usual panel toggles.
    func apply(_ ws: Workspace) {
        typealias W = MainWindowController
        // Sizes first, so a panel that opens takes its new size; open panels ease to theirs.
        if let v = ws.libraryWidth { LibraryPanel.storedWidth = min(max(v, LibraryPanel.widthRange.lowerBound), LibraryPanel.widthRange.upperBound) }
        if let v = ws.inspectorWidth { InspectorPanel.storedWidth = min(max(v, InspectorPanel.widthRange.lowerBound), InspectorPanel.widthRange.upperBound) }
        if let v = ws.mixerHeight { MixerPanel.height = v }
        if let v = ws.deviceExtra { DevicePanel.extra = v }
        if let v = ws.clipHeight { ClipEditorPanel.height = v }
        if W.showLibrary != ws.library { toggleLibrary(nil) }
        else if ws.library && !sidePanelsSuppressed, abs(libraryWidth.constant - LibraryPanel.storedWidth) > 0.5 { ease(libraryWidth, LibraryPanel.storedWidth) }
        if W.showInspector != ws.inspector { toggleInspector(nil) }
        else if ws.inspector && !sidePanelsSuppressed, abs(inspectorWidth.constant - InspectorPanel.storedWidth) > 0.5 { ease(inspectorWidth, InspectorPanel.storedWidth) }
        if W.showLauncher != ws.launcher { toggleLauncher(nil) }
        if ws.bottom {
            if !W.showDevicePanel || W.bottomMode != ws.bottomMode { setBottomMode(ws.bottomMode) }
            let h = bottomHeight
            if abs(devicePanelHeight.constant - h) > 0.5 { ease(devicePanelHeight, h) }
            if ws.bottomMode == .devices { devicePanel.applyHeight(); devicePanel.rebuildAll() }
        } else if W.showDevicePanel { toggleDevicePanel(nil) }
        if W.showMixer != ws.mixer { toggleMixer(nil) }
        else if ws.mixer && !sidePanelsSuppressed {
            let h = fittedMixerHeight()
            mixer.applyHeight(h)
            if abs(mixerHeight.constant - h) > 0.5 { ease(mixerHeight, h) }
        }
        fitSidePanels()
        syncViewButtons()
    }
    private func ease(_ c: NSLayoutConstraint, _ to: CGFloat) {
        if Motion.reduced { c.constant = to } else { Motion.panels({ c.animator().constant = to }) }
    }

    @objc func applyWorkspaceItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let ws = (Workspace.builtIn + Workspace.saved).first(where: { $0.name == name }) else { return }
        apply(ws)
        flash("Workspace: \(ws.name)")
    }
    @objc func workspaceArrange(_ sender: Any?) { applyBuiltIn(0) }
    @objc func workspaceRecord(_ sender: Any?) { applyBuiltIn(1) }
    @objc func workspaceCompose(_ sender: Any?) { applyBuiltIn(2) }
    @objc func workspaceSoundDesign(_ sender: Any?) { applyBuiltIn(3) }
    @objc func workspaceMix(_ sender: Any?) { applyBuiltIn(4) }
    @objc func workspacePerform(_ sender: Any?) { applyBuiltIn(5) }
    @objc func workspaceFocus(_ sender: Any?) { applyBuiltIn(6) }
    private func applyBuiltIn(_ i: Int) { let ws = Workspace.builtIn[i]; apply(ws); flash("Workspace: \(ws.name)") }
    static let builtInWorkspaceActions: [Selector] = [#selector(workspaceArrange(_:)), #selector(workspaceRecord(_:)),
        #selector(workspaceCompose(_:)), #selector(workspaceSoundDesign(_:)), #selector(workspaceMix(_:)),
        #selector(workspacePerform(_:)), #selector(workspaceFocus(_:))]

    /// Window ▸ Workspaces ▸ Save Workspace…: the panels as they are now, under a name (an existing name is replaced).
    @objc func saveWorkspace(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Save Workspace"
        alert.informativeText = "Saves which panels are open and their sizes. Choose it again from Window ▸ Workspaces."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Workspace name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.saveWorkspace(named: field.stringValue) }
        }
    }
    @discardableResult func saveWorkspace(named raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { flash("A workspace needs a name"); return false }
        guard !Workspace.builtIn.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            flash("“\(name)” is a built-in workspace: choose another name"); return false
        }
        var ws = Workspace.current()
        ws.name = name
        var list = Workspace.saved.filter { $0.name != name }
        list.append(ws)
        Workspace.saved = list
        flash("Saved workspace “\(name)”")
        return true
    }
    @objc func deleteWorkspaceItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        Workspace.saved = Workspace.saved.filter { $0.name != name }
        flash("Deleted workspace “\(name)”")
    }
    /// Window ▸ Workspaces ▸ Reset Panel Sizes: every panel back to its default width or height (open panels stay open).
    @objc func resetPanelSizes(_ sender: Any?) {
        for key in ["libraryWidth", "inspectorWidth", "mixerHeight", "devicePanelExtra", "clipEditorHeight"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        var ws = Workspace.current()
        ws.name = "defaults"
        apply(ws)
        flash("Panel sizes reset")
    }

    /// Fills Window ▸ Saved Workspaces each time it opens (they change).
    func buildSavedWorkspacesMenu(_ menu: NSMenu) {
        let saved = Workspace.saved
        for ws in saved {
            let item = NSMenuItem(title: ws.name, action: #selector(applyWorkspaceItem(_:)), keyEquivalent: "")
            item.representedObject = ws.name
            item.target = self
            item.state = ws.matchesCurrent() ? .on : .off
            menu.addItem(item)
        }
        if saved.isEmpty {
            menu.addItem(withTitle: "None yet: Window ▸ Save Workspace…", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        menu.addItem(.separator())
        let delete = NSMenuItem(title: "Delete Workspace", action: nil, keyEquivalent: "")
        delete.submenu = NSMenu(title: "Delete Workspace")
        for ws in saved {
            let it = NSMenuItem(title: ws.name, action: #selector(deleteWorkspaceItem(_:)), keyEquivalent: "")
            it.representedObject = ws.name; it.target = self
            delete.submenu?.addItem(it)
        }
        menu.addItem(delete)
    }
    /// Menu state for the built-in workspace items: ticked while the panels match.
    func validateWorkspaceItem(_ item: NSMenuItem) -> Bool? {
        guard let action = item.action, let i = Self.builtInWorkspaceActions.firstIndex(of: action) else { return nil }
        item.state = Workspace.builtIn[i].matchesCurrent() ? .on : .off
        item.toolTip = Workspace.builtIn[i].purpose
        return true
    }
}
