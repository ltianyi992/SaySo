import AppKit
import ApplicationServices
import Carbon
import Foundation
import Security

private enum AppConfig {
    static let appName = "SaySo"
    static let serviceName = "SaySo.DeepSeekAPIKey"
    static let legacyServiceName = "ContextTranslator.DeepSeekAPIKey"
    static let model = "deepseek-v4-flash"
    static let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    static let hotKeyCode = UInt32(kVK_Space)
    static let hotKeyModifiers = UInt32(optionKey)
}

private enum KeychainStore {
    static func readAPIKey() -> String? {
        readAPIKey(serviceName: AppConfig.serviceName)
            ?? readAPIKey(serviceName: AppConfig.legacyServiceName)
    }

    private static func readAPIKey(serviceName: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    static func saveAPIKey(_ apiKey: String) throws {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = Data(cleanKey.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppConfig.serviceName
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
        }
    }
}

private struct DeepSeekResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }

        let message: Message
    }

    struct APIError: Decodable {
        let message: String
    }

    let choices: [Choice]?
    let error: APIError?
}

private final class DeepSeekTranslator: Sendable {
    func translate(_ text: String, apiKey: String) async throws -> String {
        var request = URLRequest(url: AppConfig.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": AppConfig.model,
            "messages": [
                [
                    "role": "system",
                    "content": """
                    你是一个特别擅长理解美国日常英语、社交媒体语气、emoji、俚语、梗、讽刺、大写强调和省略表达的中英翻译。
                    你的任务是先理解原文真正想表达的意思、情绪和上下文，再把它改写成一段完整、自然、顺口的中文。

                    翻译规则：
                    - 只输出最终中文译文，不要解释，不要标题，不要项目符号，不要保留原文。
                    - 不要逐词硬翻，也不要像机器一样把英文成分逐个搬到中文里。
                    - 可以调整语序、合并或拆开句子，让中文读起来像真人自然表达。
                    - 大写、emoji、重复标点通常表示强调、兴奋、吐槽或惊讶，要用中文语气自然表达出来。
                    - 遇到生活分享、穿搭、网帖语境时，优先使用中文里更常见的说法。

                    风格示例：
                    英文：These fit nicely in the bag and there’s room for undies, MATCHING SOCKS 🤯, bra, and one of the tiny bags to hold any jewelry I want to wear with the specific outfit.
                    中文：这些东西放进包里刚刚好，而且居然还塞得下内裤、配套的袜子🤯、胸衣，甚至还能再放一个小小的收纳袋，用来装和这套穿搭相搭配的首饰。
                    """
                ],
                [
                    "role": "user",
                    "content": """
                    请把下面这段英文翻译成自然中文：

                    \(text)
                    """
                ]
            ],
            "thinking": [
                "type": "disabled"
            ],
            "temperature": 0.2,
            "max_tokens": 800
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        let decoded = try JSONDecoder().decode(DeepSeekResponse.self, from: data)

        if let message = decoded.error?.message {
            throw TranslationError.api(message)
        }

        guard (200..<300).contains(statusCode) else {
            throw TranslationError.api("DeepSeek 请求失败：HTTP \(statusCode)")
        }

        let translated = decoded.choices?.first?.message.content?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let translated, !translated.isEmpty else {
            throw TranslationError.api("DeepSeek 没有返回译文")
        }

        return translated
    }
}

private enum TranslationError: LocalizedError {
    case api(String)
    case noSelection
    case accessibilityMissing

    var errorDescription: String? {
        switch self {
        case .api(let message):
            return message
        case .noSelection:
            return "没有读到选中的英文。请先选中一段文字，再按 Option + Space。"
        case .accessibilityMissing:
            return "还没拿到辅助功能权限。如果你已经打开了开关，请退出 SaySo 后重新打开；如果仍然不行，在系统设置里删除 SaySo，再重新添加这个 App。"
        }
    }
}

@MainActor
private final class TranslationPanelWindow: NSPanel {
    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }
}

private final class DraggableContainerView: NSView {
    override var mouseDownCanMoveWindow: Bool {
        true
    }
}

private final class DragHandleView: NSImageView {
    override var mouseDownCanMoveWindow: Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

private final class SelectableTranslationTextView: NSTextView {
    override var acceptsFirstResponder: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        super.rightMouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isCopyShortcut(event), copySelectionToPasteboard() {
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if isCopyShortcut(event), copySelectionToPasteboard() {
            return
        }

        super.keyDown(with: event)
    }

    private func isCopyShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasCommandOnly = flags.contains(.command)
            && !flags.contains(.option)
            && !flags.contains(.control)
        let isC = event.keyCode == UInt16(kVK_ANSI_C)
            || event.charactersIgnoringModifiers?.lowercased() == "c"

        return hasCommandOnly && isC
    }

    @discardableResult
    private func copySelectionToPasteboard() -> Bool {
        let range = selectedRange()
        guard range.length > 0, let textRange = Range(range, in: string) else {
            return false
        }

        let selectedText = String(string[textRange])
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(selectedText, forType: .string)
        return true
    }
}

@MainActor
private final class FloatingTranslationPanel {
    private let panel: NSPanel
    private let textView = SelectableTranslationTextView()
    private let progress = NSProgressIndicator()
    private let closeButton = NSButton()
    private let dragHandle = DragHandleView()

    init() {
        panel = TranslationPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true

        let container = DraggableContainerView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        container.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 0
        scrollView.documentView = textView

        progress.style = .spinning
        progress.controlSize = .small
        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        closeButton.imagePosition = .imageOnly
        closeButton.bezelStyle = .circular
        closeButton.isBordered = false
        closeButton.toolTip = "关闭"
        closeButton.target = self
        closeButton.action = #selector(close)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        dragHandle.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "拖动")
        dragHandle.contentTintColor = .secondaryLabelColor
        dragHandle.toolTip = "拖动浮窗"
        dragHandle.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(container)
        container.addSubview(scrollView)
        container.addSubview(progress)
        container.addSubview(dragHandle)
        container.addSubview(closeButton)
        panel.contentView = content

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -80),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),

            progress.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            progress.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),

            dragHandle.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            dragHandle.topAnchor.constraint(equalTo: container.topAnchor, constant: 13),
            dragHandle.widthAnchor.constraint(equalToConstant: 18),
            dragHandle.heightAnchor.constraint(equalToConstant: 18),

            closeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            closeButton.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    func showLoading() {
        progress.isHidden = false
        progress.startAnimation(nil)
        closeButton.isHidden = true
        show("翻译中...")
    }

    func showResult(_ text: String) {
        progress.stopAnimation(nil)
        progress.isHidden = true
        closeButton.isHidden = false
        show(text)
    }

    func showError(_ text: String) {
        progress.stopAnimation(nil)
        progress.isHidden = true
        closeButton.isHidden = false
        show(text)
    }

    @objc private func close() {
        progress.stopAnimation(nil)
        panel.orderOut(nil)
    }

    private func show(_ text: String) {
        textView.string = text

        let width: CGFloat = 460
        let height = min(max(heightForText(text, width: width - 96) + 32, 96), 300)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.visibleFrame.contains(mouse) } ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero

        var origin = NSPoint(x: mouse.x + 16, y: mouse.y - height - 16)
        if origin.x + width > frame.maxX {
            origin.x = frame.maxX - width - 8
        }
        if origin.y < frame.minY {
            origin.y = mouse.y + 20
        }
        if origin.y + height > frame.maxY {
            origin.y = frame.maxY - height - 8
        }

        panel.setFrame(NSRect(x: origin.x, y: origin.y, width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }

    private func heightForText(_ text: String, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 16)
        ])
        let container = NSTextContainer(containerSize: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.glyphRange(for: container)
        return ceil(manager.usedRect(for: container).height)
    }
}

@MainActor
private final class ClipboardReader {
    func readSelectedText() async throws -> String {
        guard isAccessibilityTrusted(prompt: true) else {
            throw TranslationError.accessibilityMissing
        }

        let pasteboard = NSPasteboard.general
        let previousItems = cloneItems(pasteboard.pasteboardItems ?? [])
        let previousChangeCount = pasteboard.changeCount

        sendCopyShortcut()

        var selectedText: String?
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds: 60_000_000)
            if pasteboard.changeCount != previousChangeCount {
                selectedText = pasteboard.string(forType: .string)
                break
            }
        }

        restore(previousItems, to: pasteboard)

        let cleanText = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanText.isEmpty else {
            throw TranslationError.noSelection
        }

        return cleanText
    }

    private func isAccessibilityTrusted(prompt: Bool) -> Bool {
        if AXIsProcessTrusted() {
            return true
        }

        guard prompt else {
            return false
        }

        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        return AXIsProcessTrusted()
    }

    private func sendCopyShortcut() {
        let source = CGEventSource(stateID: .hidSystemState)
        let commandDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: true)
        let cDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true)
        let cUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        let commandUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false)

        cDown?.flags = .maskCommand
        cUp?.flags = .maskCommand

        commandDown?.post(tap: .cghidEventTap)
        cDown?.post(tap: .cghidEventTap)
        cUp?.post(tap: .cghidEventTap)
        commandUp?.post(tap: .cghidEventTap)
    }

    private func cloneItems(_ items: [NSPasteboardItem]) -> [NSPasteboardItem] {
        items.map { item in
            let clone = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    clone.setData(data, forType: type)
                }
            }
            return clone
        }
    }

    private func restore(_ items: [NSPasteboardItem], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        _ = pasteboard.writeObjects(items)
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = FloatingTranslationPanel()
    private let clipboardReader = ClipboardReader()
    private let translator = DeepSeekTranslator()
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var isTranslating = false

    override init() {
        super.init()
        Self.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenu()
        registerHotKey()

        if KeychainStore.readAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.setAPIKey()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    private func configureMenu() {
        statusItem.length = NSStatusItem.squareLength
        if let statusIcon = NSImage(named: "SaySoStatusIcon") {
            statusIcon.size = NSSize(width: 18, height: 18)
            statusIcon.isTemplate = false
            statusItem.button?.image = statusIcon
            statusItem.button?.imagePosition = .imageOnly
        } else {
            statusItem.button?.title = AppConfig.appName
        }
        statusItem.button?.toolTip = "\(AppConfig.appName)：选中文本后按 Option + Space"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "设置 DeepSeek API Key...", action: #selector(setAPIKey), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "打开辅助功能权限设置", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func registerHotKey() {
        let hotKeyID = EventHotKeyID(signature: OSType(0x4354524E), id: 1)
        RegisterEventHotKey(
            AppConfig.hotKeyCode,
            AppConfig.hotKeyModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var receivedID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &receivedID
                )

                if receivedID.signature == OSType(0x4354524E), receivedID.id == 1 {
                    Task { @MainActor in
                        AppDelegate.shared?.handleHotKey()
                    }
                }

                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandler
        )
    }

    private func handleHotKey() {
        guard !isTranslating else {
            return
        }

        Task { @MainActor in
            isTranslating = true
            panel.showLoading()

            do {
                let apiKey = try ensureAPIKey()
                let selectedText = try await clipboardReader.readSelectedText()
                let translation = try await translator.translate(selectedText, apiKey: apiKey)
                panel.showResult(translation)
            } catch {
                panel.showError(error.localizedDescription)
            }

            isTranslating = false
        }
    }

    @objc private func setAPIKey() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "设置 DeepSeek API Key"
        alert.informativeText = "API Key 会保存到 macOS Keychain。也可以用环境变量 DEEPSEEK_API_KEY 临时覆盖。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        input.placeholderString = "sk-..."
        input.stringValue = KeychainStore.readAPIKey() ?? ""
        alert.accessoryView = input

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        do {
            try KeychainStore.saveAPIKey(input.stringValue)
        } catch {
            showAlert(title: "保存失败", message: error.localizedDescription)
        }
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func ensureAPIKey() throws -> String {
        if let environmentKey = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"],
           !environmentKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return environmentKey
        }

        if let storedKey = KeychainStore.readAPIKey(),
           !storedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return storedKey
        }

        setAPIKey()

        if let storedKey = KeychainStore.readAPIKey(),
           !storedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return storedKey
        }

        throw TranslationError.api("还没有设置 DeepSeek API Key")
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
