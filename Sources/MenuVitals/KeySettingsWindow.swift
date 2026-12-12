import AppKit

private final class KeyInputWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            let action: Selector?
            switch event.charactersIgnoringModifiers {
            case "v": action = #selector(NSText.paste(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            case "x": action = #selector(NSText.cut(_:))
            default: action = nil
            }
            if let action, NSApp.sendAction(action, to: firstResponder, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

protocol KeySettingsAccount: AnyObject {
    var configured: Bool { get }
    var configurationError: String? { get }
    func save(_ value: String) -> Bool
    func remove()
}

extension BalanceStore: KeySettingsAccount {}
extension AccountUsageStore: KeySettingsAccount {}

final class KeySettingsWindow: NSWindowController, NSWindowDelegate {
    private let store: KeySettingsAccount
    let input = NSSecureTextField()
    private let message = NSTextField(wrappingLabelWithString: "")

    init(store: KeySettingsAccount, title: String = "DeepSeek API Key",
         help: String = "输入新 Key，保存到本机钥匙串。已保存的 Key 不会回显。") {
        self.store = store
        let window = KeyInputWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 210),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 210))
        window.contentView = content
        let description = NSTextField(wrappingLabelWithString: help)
        description.frame = NSRect(x: 20, y: 153, width: 420, height: 36)
        input.frame = NSRect(x: 20, y: 116, width: 420, height: 26)
        input.placeholderString = "API Key"
        input.setAccessibilityLabel(title)
        input.target = self
        input.action = #selector(save)
        message.frame = NSRect(x: 20, y: 55, width: 420, height: 50)
        message.textColor = .systemRed
        message.font = .systemFont(ofSize: 11)
        let save = NSButton(title: "保存并查询", target: self, action: #selector(save))
        save.frame = NSRect(x: 322, y: 15, width: 120, height: 32)
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancel))
        cancel.frame = NSRect(x: 240, y: 15, width: 80, height: 32)
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        let remove = NSButton(title: "删除已保存 Key", target: self, action: #selector(remove))
        remove.frame = NSRect(x: 15, y: 15, width: 145, height: 32)
        remove.bezelStyle = .rounded
        for view in [description, input, message, save, cancel, remove] { content.addSubview(view) }
        window.initialFirstResponder = input
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        input.stringValue = ""
        message.stringValue = ""
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(input)
    }

    @objc func save() {
        if store.save(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
            close()
        } else {
            message.stringValue = store.configurationError ?? "无法保存 Key"
        }
    }

    @objc private func remove() {
        store.remove()
        if !store.configured && store.configurationError == nil { close() }
        else { message.stringValue = store.configurationError ?? "无法删除 Key" }
    }

    @objc private func cancel() { close() }

    func windowWillClose(_ notification: Notification) {
        input.currentEditor()?.string = ""
        input.stringValue = ""
    }
}
