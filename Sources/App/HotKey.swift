#if canImport(AppKit)
import AppKit
import Carbon.HIToolbox

/// The keyboard shortcut that opens the quick switcher from any app.
final class HotKey {
    enum Choice: String, CaseIterable {
        case optionSpace, controlSpace, optionJ, off
        var name: String {
            switch self {
            case .optionSpace: return "⌥ Space"
            case .controlSpace: return "⌃ Space"
            case .optionJ: return "⌥ J"
            case .off: return "Off"
            }
        }
        fileprivate var code: (key: Int, modifiers: Int)? {
            switch self {
            case .optionSpace: return (kVK_Space, optionKey)
            case .controlSpace: return (kVK_Space, controlKey)
            case .optionJ: return (kVK_ANSI_J, optionKey)
            case .off: return nil
            }
        }
    }

    static var choice: Choice {
        get { UserDefaults.standard.string(forKey: "switcherKey").flatMap(Choice.init) ?? .optionSpace }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "switcherKey") }
    }

    fileprivate static var action: () -> Void = {}
    private var key: EventHotKeyRef?

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action() }
            return noErr
        }, 1, &type, nil, nil)
        register()
    }

    /// Returns false if another app already uses the shortcut.
    @discardableResult
    func register() -> Bool {
        if let key { UnregisterEventHotKey(key); self.key = nil }
        guard let code = Self.choice.code else { return true }
        let id = EventHotKeyID(signature: OSType(0x6A32_7462), id: 1)
        return RegisterEventHotKey(UInt32(code.key), UInt32(code.modifiers), id, GetApplicationEventTarget(), 0, &key) == noErr
    }
}
#endif
