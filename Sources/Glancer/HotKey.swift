import AppKit
import Carbon.HIToolbox
import GlancerCore

/// One system-wide shortcut. Uses Carbon's hot keys because they need no Accessibility permission.
@MainActor
final class HotKey {
    static let shared = HotKey()

    var action: () -> Void = {}
    /// Lets go of the shortcut for a moment, so it can be typed into the recorder.
    var isPaused = false { didSet { if isPaused != oldValue { install() } } }
    private var shortcut: Shortcut?
    private var isRefused = false
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { hotKey.action() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Returns false if macOS refused, usually because another app already uses the shortcut.
    func register(_ new: Shortcut?) -> Bool {
        if new != shortcut || isRefused {
            shortcut = new
            install()
        }
        return !isRefused
    }

    private func install() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        isRefused = false
        guard let shortcut, !isPaused else { return }
        var modifiers = 0
        if shortcut.modifiers.contains(.control) { modifiers |= controlKey }
        if shortcut.modifiers.contains(.option) { modifiers |= optionKey }
        if shortcut.modifiers.contains(.shift) { modifiers |= shiftKey }
        if shortcut.modifiers.contains(.command) { modifiers |= cmdKey }
        if Self.isUsedByMacOS(keyCode: shortcut.keyCode, modifiers: modifiers) {
            isRefused = true
            return
        }
        let id = EventHotKeyID(signature: 0x474C_4E43 /* GLNC */, id: 1)
        func register(_ options: Int) -> OSStatus {
            RegisterEventHotKey(shortcut.keyCode, UInt32(modifiers), id, GetApplicationEventTarget(), OptionBits(options), &reference)
        }
        // If another app holds the shortcut exclusively, a normal registration seems to work but never hears a key press.
        // Only asking for it exclusively shows that. Keeping it so would silence other apps in turn, so it is swapped
        // for a normal one straight away. (macOS doesn't tell about apps that share the shortcut normally.)
        if register(kEventHotKeyExclusive) == noErr, let probe = reference {
            UnregisterEventHotKey(probe)
            reference = nil
            isRefused = register(kEventHotKeyNoOptions) != noErr
        } else {
            isRefused = true
        }
        if isRefused { reference = nil }
    }
}

private extension HotKey {
    /// Screenshots, Spotlight and so on. macOS would let Glancer register these too, and then only one of them works.
    static func isUsedByMacOS(keyCode: UInt32, modifiers: Int) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == modifiers
        }
    }
}

extension Shortcut {
    init(event: NSEvent) {
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, characters: event.characters(byApplyingModifiers: []))
    }
}
