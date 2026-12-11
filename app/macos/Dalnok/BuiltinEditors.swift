// Native editor registration. DSP and parameter ownership remain in the engine.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

@MainActor
protocol NativePluginEditor: AnyObject {
    /// Suspend polling and decorative work while hidden, occluded or inactive.
    func setEditorActive(_ active: Bool)
}

@MainActor
enum BuiltinEditors {
    struct Registration {
        let preferredSize: CGSize
        let minimumSize: CGSize
        let make: @MainActor (Engine, Int32) -> NSView & NativePluginEditor
    }

    private static var registrations: [String: Registration] = [
        "guitar-studio": Registration(preferredSize: GuitarStudioEditor.preferredSize,
                                      minimumSize: CGSize(width: 640, height: 380), make: GuitarStudioEditor.init),
        "guitar-tune": Registration(preferredSize: GuitarTuneEditor.preferredSize,
                                    minimumSize: CGSize(width: 640, height: 380), make: GuitarTuneEditor.init),
        "channel-eq": Registration(preferredSize: ChannelEQEditor.preferredSize,
                                   minimumSize: CGSize(width: 660, height: 440), make: ChannelEQEditor.init),
        "delay": Registration(preferredSize: DelayEditor.preferredSize,
                              minimumSize: CGSize(width: 640, height: 420), make: DelayEditor.init),
        "reverb": Registration(preferredSize: ReverbEditor.preferredSize,
                               minimumSize: CGSize(width: 640, height: 420), make: ReverbEditor.init),
        "saturator": Registration(preferredSize: SaturatorEditor.preferredSize,
                                  minimumSize: CGSize(width: 620, height: 420), make: SaturatorEditor.init),
        "limiter": Registration(preferredSize: LimiterEditor.preferredSize,
                                minimumSize: CGSize(width: 600, height: 400), make: LimiterEditor.init),
        "filter": Registration(preferredSize: FilterEditor.preferredSize,
                               minimumSize: CGSize(width: 660, height: 420), make: FilterEditor.init),
        "chorus": Registration(preferredSize: ChorusEditor.preferredSize,
                               minimumSize: CGSize(width: 620, height: 400), make: ChorusEditor.init),
        "utility": Registration(preferredSize: UtilityEditor.preferredSize,
                                minimumSize: CGSize(width: 620, height: 400), make: UtilityEditor.init),
        "gate": Registration(preferredSize: GateEditor.preferredSize,
                             minimumSize: CGSize(width: 620, height: 400), make: GateEditor.init),
        "compressor": Registration(preferredSize: CompressorEditor.preferredSize,
                                   minimumSize: CGSize(width: 640, height: 420), make: CompressorEditor.init),
    ]

    static func plugin(_ path: String) -> String { path.hasPrefix("dalnok:") ? String(path.dropFirst(7)) : path }
    static func registration(_ path: String) -> Registration? { registrations[plugin(path)] }
    static func has(_ path: String) -> Bool { registration(path) != nil }

    /// Duplicate IDs are rejected, so an integration cannot silently replace an existing editor.
    @discardableResult
    static func register(_ path: String, _ registration: Registration) -> Bool {
        let id = plugin(path)
        guard !id.isEmpty, registrations[id] == nil,
              registration.preferredSize.width.isFinite, registration.preferredSize.height.isFinite,
              registration.minimumSize.width.isFinite, registration.minimumSize.height.isFinite,
              registration.minimumSize.width > 0, registration.minimumSize.height > 0,
              registration.preferredSize.width >= registration.minimumSize.width,
              registration.preferredSize.height >= registration.minimumSize.height else { return false }
        registrations[id] = registration
        return true
    }
}
