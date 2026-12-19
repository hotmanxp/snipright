import AppKit
import Carbon.HIToolbox

/// 基于 Carbon RegisterEventHotKey 的全局快捷键管理器（无需辅助功能权限）
final class HotKeyManager {
    static let shared = HotKeyManager()

    enum ActionID: UInt32, CaseIterable {
        case snip = 1
        case pin = 2
        case colorPicker = 3
        case quickMenu = 4
    }

    private var eventHandler: EventHandlerRef?
    private var registrations: [UInt32: (ref: EventHotKeyRef, hotkey: Hotkey)] = [:]
    private var actions: [UInt32: () -> Void] = [:]

    private init() {
        installHandler()
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            DispatchQueue.main.async {
                HotKeyManager.shared.actions[id]?()
            }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    func updateHotkeys(_ config: HotkeyConfig, handlers: [ActionID: () -> Void]) {
        for (id, handler) in handlers { actions[id.rawValue] = handler }
        register(.snip, config.snip)
        register(.pin, config.pin)
        register(.colorPicker, config.colorPicker)
        register(.quickMenu, config.quickMenu)
    }

    private func register(_ id: ActionID, _ hotkey: Hotkey) {
        unregister(id)
        guard hotkey.keyCode != UInt32.max else { return }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x534E5254), id: id.rawValue) // 'SNRT'
        let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            registrations[id.rawValue] = (ref, hotkey)
        } else {
            NSLog("SnipRight: 注册快捷键失败 id=\(id.rawValue) status=\(status)")
        }
    }

    private func unregister(_ id: ActionID) {
        if let existing = registrations.removeValue(forKey: id.rawValue) {
            UnregisterEventHotKey(existing.ref)
        }
    }
}