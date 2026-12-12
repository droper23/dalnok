// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Time-signature menus: common meters, any others already in use, and "Other…" for any meter the engine accepts
/// (1-99 beats over 1, 2, 4, 8, 16, 32 or 64).
@MainActor enum MeterChoice {
    static let common = ["2/4", "3/4", "4/4", "5/4", "6/8", "7/8", "12/8"]
    static let other = "Other…"

    static func fill(_ popup: NSPopUpButton) {
        popup.removeAllItems()
        popup.addItems(withTitles: common)
        popup.menu?.addItem(.separator())
        popup.addItem(withTitle: other)
    }

    /// Selects "n/d", adding it above the separator when it isn't one of the listed meters.
    static func select(_ popup: NSPopUpButton, _ n: Int32, _ d: Int32) {
        let title = "\(n)/\(d)"
        if popup.item(withTitle: title) == nil {
            let at = popup.menu?.items.firstIndex(where: { $0.isSeparatorItem }) ?? popup.numberOfItems
            popup.insertItem(withTitle: title, at: at)
        }
        popup.selectItem(withTitle: title)
    }

    /// Parses one meter: "7/8" or "7 / 8"; nil unless the engine accepts it.
    static func parse(_ s: String) -> (Int32, Int32)? {
        let parts = s.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.compactMap { Int32($0) }
        guard parts.count == 2, (1...99).contains(parts[0]), (1...64).contains(parts[1]), parts[1] & (parts[1] - 1) == 0 else { return nil }
        return (parts[0], parts[1])
    }

    /// Parses a meter or a bar pattern: "3/4 3/4 3/4 2/4", "3x3/4, 2/4" or "3×3/4 + 2/4" (one entry per bar).
    static func parsePattern(_ s: String) -> [(Int32, Int32)]? {
        let tokens = s.replacingOccurrences(of: " / ", with: "/").split(whereSeparator: { $0 == "," || $0 == "+" || $0 == " " })
        var bars: [(Int32, Int32)] = []
        for t in tokens {
            let parts = t.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: "*", with: "x").split(separator: "x")
            guard (1...2).contains(parts.count), let m = parse(String(parts.last!)) else { return nil }
            let n = parts.count == 2 ? Int(parts[0]) ?? 0 : 1
            guard (1...999).contains(n) else { return nil }
            bars += Array(repeating: m, count: n)
        }
        return bars.isEmpty || bars.count > 9_999 ? nil : bars
    }

    /// Asks for a meter or a repeating bar pattern (modal); nil when cancelled. Re-asks after an invalid entry.
    /// `bars` is how far a pattern repeats (ignored for a single meter).
    static func ask(current: String, defaultBars: Int) -> (pattern: [(Int32, Int32)], bars: Int)? {
        var text = current, barsText = String(defaultBars)
        var hint = "A meter like 7/8, or a pattern of bars that repeats, like 3x3/4, 2/4 (three bars of 3/4, then one of 2/4). Beats 1-99 over 1, 2, 4, 8, 16, 32 or 64."
        while true {
            let alert = NSAlert()
            alert.messageText = "Time Signature"
            alert.informativeText = hint
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(string: text)
            field.placeholderString = "7/8  or  3x3/4, 2/4"
            field.setAccessibilityLabel("Time signature or pattern")
            let barsField = NSTextField(string: barsText)
            barsField.setAccessibilityLabel("Repeat the pattern for this many bars")
            barsField.widthAnchor.constraint(equalToConstant: 64).isActive = true
            let repeatRow = NSStackView(views: [NSTextField(labelWithString: "Repeat a pattern for"), barsField, NSTextField(labelWithString: "bars")])
            repeatRow.spacing = 6
            let stack = NSStackView(views: [field, repeatRow])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 8
            field.widthAnchor.constraint(equalToConstant: 260).isActive = true
            stack.frame = NSRect(x: 0, y: 0, width: 260, height: 58)
            alert.accessoryView = stack
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            text = field.stringValue; barsText = barsField.stringValue
            let bars = Int(barsText.trimmingCharacters(in: .whitespaces)) ?? 0
            if let p = parsePattern(text), p.count == 1 || (1...9_999).contains(bars) { return (p, max(bars, p.count)) }
            hint = parsePattern(text) == nil
                ? "\"\(text)\" isn't a time signature or pattern Dalnok can use. Try 7/8, or 3x3/4, 2/4. Beats 1-99 over 1, 2, 4, 8, 16, 32 or 64."
                : "Repeat the pattern for 1 to 9,999 bars."
        }
    }
}
