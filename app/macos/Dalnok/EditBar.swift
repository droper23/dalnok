import AppKit

/// Arrangement editing preferences: snapping, the grid value and playhead follow. View settings, not project state
/// (nothing here is undoable or saved in the project), so they live in user defaults like the ruler format.
@MainActor
enum EditGrid {
    static let changed = Notification.Name("DalnokEditGridChanged")

    /// One choice in the grid menu. `beats` is in quarter notes; 0 = Adaptive (follows the zoom), -1 = one bar.
    struct Value: Equatable { let title: String; let beats: Double; var triplet: Bool { title.hasSuffix("T") } }
    static let adaptive = Value(title: "Adaptive", beats: 0)
    static let bar = Value(title: "1 Bar", beats: -1)
    static let straight: [Value] = [bar, Value(title: "1/2", beats: 2), Value(title: "1/4", beats: 1),
                                    Value(title: "1/8", beats: 0.5), Value(title: "1/16", beats: 0.25), Value(title: "1/32", beats: 0.125)]
    static let triplets: [Value] = [Value(title: "1/2T", beats: 4.0 / 3), Value(title: "1/4T", beats: 2.0 / 3),
                                    Value(title: "1/8T", beats: 1.0 / 3), Value(title: "1/16T", beats: 1.0 / 6)]
    static var all: [Value] { [adaptive] + straight + triplets }

    private static func post() { NotificationCenter.default.post(name: changed, object: nil) }

    /// Snapping on (default). With it off, edits land exactly where the pointer is; ⌃ still bypasses while it's on.
    static var snapEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "snapEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "snapEnabled"); post() }
    }
    static var value: Value {
        get {
            let title = UserDefaults.standard.string(forKey: "gridValue") ?? adaptive.title
            return all.first { $0.title == title } ?? adaptive
        }
        set { UserDefaults.standard.set(newValue.title, forKey: "gridValue"); post() }
    }
    /// Page-follow the playhead while playing (default on).
    static var follow: Bool {
        get { UserDefaults.standard.object(forKey: "followPlayhead") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "followPlayhead"); post() }
    }

    /// The fixed snap unit in quarter notes, or nil while the grid is Adaptive.
    static func fixedBeats(beatsPerBar: Double) -> Double? {
        let v = value
        if v.beats == 0 { return nil }
        return v.beats < 0 ? beatsPerBar : v.beats
    }

    /// ⌘1 / ⌘2: a finer or coarser grid in the same family (straight or triplet). From Adaptive, starts at the
    /// value nearest what Adaptive snaps to now (`currentBeats`).
    static func step(finer: Bool, currentBeats: Double) {
        let v = value
        let family = v.triplet ? triplets : straight
        let index: Int
        if let i = family.firstIndex(of: v) {
            index = finer ? min(family.count - 1, i + 1) : max(0, i - 1)
        } else {
            let target = log2(max(currentBeats, 1e-6))
            index = family.indices.min { abs(log2(beats(family[$0])) - target) < abs(log2(beats(family[$1])) - target) } ?? 0
        }
        value = family[index]
    }
    private static func beats(_ v: Value) -> Double { v.beats < 0 ? 4 : v.beats }

    /// ⌘3: the triplet form of the current note value, or back to straight.
    static func toggleTriplet() {
        let v = value
        if let i = triplets.firstIndex(of: v) { value = straight[min(straight.count - 1, i + 1)]; return } // 1/4T → 1/4
        if let i = straight.firstIndex(of: v), i >= 1 { value = triplets[min(triplets.count - 1, i - 1)]; return } // 1/8 → 1/8T
        value = triplets[2] // Adaptive or a bar: 1/8 triplets
    }
}

/// The arrangement's editing controls, in the corner above the track headers (beside the ruler): snap, grid
/// value and follow. The corner held only a title, so this costs the arrangement no height.
@MainActor
final class EditBar: NSView {
    let snapButton = IconButton("squareshape.split.3x3", help: "Snap to Grid (⌘4): edits land on the grid; hold ⌃ to place freely", size: 11, width: 26)
    let gridPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let followButton = IconButton("arrow.right.to.line", help: "Follow Playhead: the arrangement pages along while playing", size: 11, width: 26)

    override init(frame: NSRect) {
        super.init(frame: frame)
        snapButton.target = self; snapButton.action = #selector(snapTapped)
        followButton.target = self; followButton.action = #selector(followTapped)
        gridPopup.isBordered = false
        gridPopup.controlSize = .small
        gridPopup.target = self
        gridPopup.action = #selector(gridChosen)
        gridPopup.toolTip = "Grid value (⌘1 finer, ⌘2 coarser, ⌘3 triplets). Adaptive follows the zoom"
        gridPopup.setAccessibilityLabel("Grid value")
        let menu = NSMenu()
        for (i, v) in EditGrid.all.enumerated() {
            if i == 1 || i == 1 + EditGrid.straight.count { menu.addItem(.separator()) }
            let item = NSMenuItem(title: v.title, action: nil, keyEquivalent: "")
            item.representedObject = v.title
            menu.addItem(item)
        }
        gridPopup.menu = menu
        for v in [snapButton, gridPopup, followButton] as [NSView] { addSubview(v) }
        NotificationCenter.default.addObserver(self, selector: #selector(gridChanged), name: EditGrid.changed, object: nil)
        sync()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func gridChanged() { sync() }

    /// Width the three controls take.
    static let width: CGFloat = 26 + 4 + 64 + 4 + 26

    override func layout() {
        super.layout()
        let h = bounds.height
        snapButton.frame = CGRect(x: 0, y: (h - 28) / 2, width: 26, height: 28)
        gridPopup.frame = CGRect(x: 30, y: (h - 22) / 2, width: 64, height: 22)
        followButton.frame = CGRect(x: 98, y: (h - 28) / 2, width: 26, height: 28)
    }

    func sync() {
        snapButton.isActive = EditGrid.snapEnabled
        snapButton.setAccessibilityValue(EditGrid.snapEnabled ? "on" : "off")
        followButton.isActive = EditGrid.follow
        followButton.setAccessibilityValue(EditGrid.follow ? "on" : "off")
        let v = EditGrid.value
        if let item = gridPopup.itemArray.first(where: { ($0.representedObject as? String) == v.title }) { gridPopup.select(item) }
        let ink = EditGrid.snapEnabled ? Theme.text : Theme.textDim // the value is moot while snapping is off
        for item in gridPopup.itemArray where !item.isSeparatorItem {
            let title = item.title == EditGrid.adaptive.title && item == gridPopup.selectedItem ? "Auto" : item.title
            item.attributedTitle = item == gridPopup.selectedItem
                ? NSAttributedString(string: title, attributes: [.font: LookChrome.font, .foregroundColor: ink])
                : nil
        }
    }

    @objc private func snapTapped() { EditGrid.snapEnabled.toggle() }
    @objc private func followTapped() { EditGrid.follow.toggle() }
    @objc private func gridChosen() {
        guard let title = gridPopup.selectedItem?.representedObject as? String,
              let v = EditGrid.all.first(where: { $0.title == title }) else { return }
        EditGrid.value = v
        if !EditGrid.snapEnabled { EditGrid.snapEnabled = true } // choosing a grid means wanting to snap to it
    }
}
