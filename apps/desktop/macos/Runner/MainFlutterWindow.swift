import Cocoa
import FlutterMacOS
import file_picker
import flutter_inappwebview_macos

class MainFlutterWindow: NSWindow {
  private var symbolChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = NSColor.windowBackgroundColor
    self.backgroundColor = NSColor.windowBackgroundColor
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let linkChannel = FlutterMethodChannel(
      name: "downie6/links",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    AppDelegate.attachLinkChannel(linkChannel)

    let symbols = FlutterMethodChannel(
      name: "downie6/symbols",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    symbols.setMethodCallHandler { [weak self] call, result in
      guard call.method == "render", let arguments = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let data = self?.renderSymbol(arguments) else {
        result(nil)
        return
      }
      result(FlutterStandardTypedData(bytes: data))
    }
    self.symbolChannel = symbols

    ChildWindowManager.shared.attach(
      mainMessenger: flutterViewController.engine.binaryMessenger
    )
    MenuBarPopoverController.shared.attach(
      mainMessenger: flutterViewController.engine.binaryMessenger
    )
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
      ChildWindowManager.shared.prewarm()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.7) {
      ChildWindowManager.shared.prewarmPreferences()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.9) {
      ChildWindowManager.shared.prewarmHistory()
    }
    // 预热窗口不在屏幕上，但仍是 NSWindow；主窗口关闭时直接退出，
    // 避免进程被后台预热的子引擎拖住。
    NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification,
      object: self,
      queue: .main
    ) { _ in
      NSApp.terminate(nil)
    }

    super.awakeFromNib()
  }

  /// Renders an SF Symbol into a 2x PNG so Flutter can display native iconography
  /// without bundling Apple's symbol assets.
  private func renderSymbol(_ arguments: [String: Any]) -> Data? {
    guard let name = arguments["name"] as? String,
          let pointSize = arguments["size"] as? Double else { return nil }

    let weightValue = (arguments["weight"] as? Int) ?? 500
    let weight: NSFont.Weight
    switch weightValue {
    case ..<450: weight = .regular
    case ..<550: weight = .medium
    case ..<650: weight = .semibold
    default: weight = .bold
    }

    let r = CGFloat((arguments["r"] as? Int) ?? 0) / 255.0
    let g = CGFloat((arguments["g"] as? Int) ?? 0) / 255.0
    let b = CGFloat((arguments["b"] as? Int) ?? 0) / 255.0
    let a = CGFloat((arguments["a"] as? Int) ?? 255) / 255.0
    let color = NSColor(srgbRed: r, green: g, blue: b, alpha: a)

    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
      .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(configuration) else { return nil }

    let scale: CGFloat = 2
    let pixels = max(1, Int(ceil(pointSize * scale)))
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: pixels,
      pixelsHigh: pixels,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: pointSize, height: pointSize)

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    let natural = image.size
    guard natural.width > 0, natural.height > 0 else { return nil }
    let fit = min(pointSize / natural.width, pointSize / natural.height)
    let drawSize = NSSize(width: natural.width * fit, height: natural.height * fit)
    let rect = NSRect(
      x: (pointSize - drawSize.width) / 2,
      y: (pointSize - drawSize.height) / 2,
      width: drawSize.width,
      height: drawSize.height
    )
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)

    return rep.representation(using: .png, properties: [:])
  }
}

/// 独立子窗口（自定义提取、帮助）：每个窗口有自己的 Flutter 引擎，与主窗口同时存在。
/// 子引擎跑同一个 Dart 入口，主入口根据 "multi_window" 参数分流。
final class ChildWindowManager: NSObject, NSWindowDelegate {
  static let shared = ChildWindowManager()

  final class Entry {
    let windowId: String
    var sessionId: String
    let type: String
    let title: String
    let width: Double
    let height: Double
    let fullSize: Bool
    let controller: FlutterViewController
    let bridge: FlutterMethodChannel
    var window: NSWindow?
    var allowClose = false
    var prewarmReady = false
    var hasPendingUge = false
    var pendingUgeUrl = ""
    var pendingUgeAuto = false
    var hasPendingHelp = false
    var pendingHelpTopic = ""
    var pendingPrefs = false
    var pendingHistory = false
    var closingForDestroy = false

    init(
      windowId: String,
      sessionId: String,
      type: String,
      title: String,
      width: Double,
      height: Double,
      fullSize: Bool,
      controller: FlutterViewController,
      bridge: FlutterMethodChannel
    ) {
      self.windowId = windowId
      self.sessionId = sessionId
      self.type = type
      self.title = title
      self.width = width
      self.height = height
      self.fullSize = fullSize
      self.controller = controller
      self.bridge = bridge
    }
  }

  private var mainBridge: FlutterMethodChannel?
  private var entries: [String: Entry] = [:]
  private var prewarmedUge: Entry?
  private var prewarmedHelp: Entry?
  private var prewarmedPreferences: Entry?
  private var prewarmedHistory: Entry?

  func attach(mainMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "downie6/windows",
      binaryMessenger: mainMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMain(call, result: result)
    }
    mainBridge = channel
  }

  /// 提前把帮助/自定义提取的引擎在后台起好。
  /// 预热时不创建 NSWindow，避免隐藏窗口让主窗口关闭后进程不退出。
  func prewarm() {
    let helpVisible = entries.values.contains { $0.type == "help" && $0.window != nil }
    let ugeVisible = entries.values.contains { $0.type == "uge" && $0.window != nil }
    if prewarmedHelp == nil && !helpVisible {
      prewarmedHelp = createEntry(
        type: "help",
        payload: "{\"type\":\"help\"}",
        sessionId: "help",
        title: "帮助",
        width: 920,
        height: 620,
        fullSize: false
      )
    }
    if prewarmedUge == nil && !ugeVisible {
      prewarmedUge = createEntry(
        type: "uge",
        payload: "{\"type\":\"uge\",\"url\":\"\",\"auto\":false}",
        sessionId: "",
        title: "",
        width: 1010,
        height: 584,
        fullSize: true
      )
    }
  }

  func prewarmPreferences() {
    let prefsVisible = entries.values.contains { $0.type == "preferences" && $0.window != nil }
    if prewarmedPreferences == nil && !prefsVisible {
      prewarmedPreferences = createEntry(
        type: "preferences",
        payload: "{\"type\":\"preferences\"}",
        sessionId: "",
        title: "偏好设置",
        width: 940,
        height: 630,
        fullSize: false
      )
    }
  }

  func prewarmHistory() {
    let historyVisible = entries.values.contains { $0.type == "history" && $0.window != nil }
    if prewarmedHistory == nil && !historyVisible {
      prewarmedHistory = createEntry(
        type: "history",
        payload: "{\"type\":\"history\"}",
        sessionId: "",
        title: "历史记录",
        width: 940,
        height: 600,
        fullSize: false
      )
    }
  }

  private func sendOpenHistory(_ entry: Entry) {
    if entry.prewarmReady {
      entry.bridge.invokeMethod("openHistory", arguments: nil)
    } else {
      entry.pendingHistory = true
    }
  }

  private func sendOpenUge(_ entry: Entry, url: String, auto: Bool) {
    if entry.prewarmReady {
      entry.bridge.invokeMethod("openUge", arguments: ["url": url, "auto": auto])
    } else {
      entry.hasPendingUge = true
      entry.pendingUgeUrl = url
      entry.pendingUgeAuto = auto
    }
  }

  private func sendOpenHelp(_ entry: Entry, topic: String) {
    if entry.prewarmReady {
      entry.bridge.invokeMethod("openHelp", arguments: topic)
    } else {
      entry.hasPendingHelp = true
      entry.pendingHelpTopic = topic
    }
  }

  private func sendOpenPrefs(_ entry: Entry) {
    if entry.prewarmReady {
      entry.bridge.invokeMethod("openPrefs", arguments: nil)
    } else {
      entry.pendingPrefs = true
    }
  }

  private func payloadInfo(_ payload: String) -> (type: String, url: String, topic: String) {
    guard let data = payload.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return ("", "", "")
    }
    return (
      (json["type"] as? String) ?? "",
      (json["url"] as? String) ?? "",
      (json["topic"] as? String) ?? ""
    )
  }

  private func buildWindow(_ entry: Entry) -> NSWindow {
    var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    if entry.fullSize { style.insert(.fullSizeContentView) }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: entry.width, height: entry.height),
      styleMask: style,
      backing: .buffered,
      defer: false
    )
    window.title = entry.title
    window.titleVisibility = entry.fullSize ? .hidden : .visible
    window.titlebarAppearsTransparent = entry.fullSize
    window.isReleasedWhenClosed = false
    window.backgroundColor = NSColor.windowBackgroundColor
    window.contentViewController = entry.controller
    // FlutterViewController 挂到窗口时会按自身初始尺寸收缩窗口，必须在
    // 之后再设回目标大小，否则子窗口会变成 1×1。
    window.setFrame(
      NSRect(x: 0, y: 0, width: entry.width, height: entry.height),
      display: true
    )
    window.delegate = self
    entry.window = window
    return window
  }

  private func present(_ entry: Entry) {
    let isNew = entry.window == nil
    let window = entry.window ?? buildWindow(entry)
    if window.isMiniaturized {
      window.deminiaturize(nil)
    }
    if isNew {
      window.center()
    }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  private func handleMain(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "focusWindow" {
      let arguments = call.arguments as? [String: Any]
      let sessionId = (arguments?["sessionId"] as? String) ?? ""
      let topic = (arguments?["topic"] as? String) ?? ""
      if let entry = entries.values.first(where: {
        $0.sessionId == sessionId && $0.window != nil
      }) {
        present(entry)
        if !topic.isEmpty {
          if entry.prewarmReady {
            entry.bridge.invokeMethod("selectTopic", arguments: topic)
          } else {
            entry.hasPendingHelp = true
            entry.pendingHelpTopic = topic
          }
        }
        result(true)
      } else {
        result(false)
      }
      return
    }
    guard call.method == "createWindow",
          let arguments = call.arguments as? [String: Any],
          let payload = arguments["payload"] as? String else {
      result(FlutterMethodNotImplemented)
      return
    }
    let sessionId = (arguments["sessionId"] as? String) ?? ""
    let width = (arguments["width"] as? Double) ?? 1010
    let height = (arguments["height"] as? Double) ?? 584
    let title = (arguments["title"] as? String) ?? ""
    let fullSize = (arguments["fullSize"] as? Bool) ?? true
    let info = payloadInfo(payload)

    let urlArg = (arguments["url"] as? String) ?? info.url
    let autoArg = (arguments["auto"] as? Bool) ?? false
    let topicArg = (arguments["topic"] as? String) ?? info.topic

    // 已预热/已回收的同类引擎直接复用；隐藏期间也保留引擎，
    // 关闭只是隐藏窗口，下一次打开无需重新创建 Flutter 引擎。
    if info.type == "uge", let entry = prewarmedUge {
      prewarmedUge = nil
      entry.sessionId = sessionId
      entry.allowClose = false
      present(entry)
      sendOpenUge(entry, url: urlArg, auto: autoArg)
      result(entry.windowId)
      return
    }
    if info.type == "help", let entry = prewarmedHelp {
      prewarmedHelp = nil
      entry.sessionId = sessionId
      entry.allowClose = false
      present(entry)
      sendOpenHelp(entry, topic: topicArg)
      result(entry.windowId)
      return
    }
    if info.type == "preferences", let entry = prewarmedPreferences {
      prewarmedPreferences = nil
      entry.sessionId = sessionId
      entry.allowClose = false
      present(entry)
      sendOpenPrefs(entry)
      result(entry.windowId)
      return
    }
    if info.type == "history", let entry = prewarmedHistory {
      prewarmedHistory = nil
      entry.sessionId = sessionId
      entry.allowClose = false
      present(entry)
      sendOpenHistory(entry)
      result(entry.windowId)
      return
    }

    let entry = createEntry(
      type: info.type,
      payload: payload,
      sessionId: sessionId,
      title: title,
      width: width,
      height: height,
      fullSize: fullSize
    )
    present(entry)
    result(entry.windowId)
  }

  private func createEntry(
    type: String,
    payload: String,
    sessionId: String,
    title: String,
    width: Double,
    height: Double,
    fullSize: Bool
  ) -> Entry {
    let windowId = UUID().uuidString
    let project = FlutterDartProject()
    project.dartEntrypointArguments = ["multi_window", windowId, payload]
    let controller = FlutterViewController(project: project)
    controller.backgroundColor = NSColor.windowBackgroundColor

    // 自定义提取需要 WebView；偏好设置需要文件/目录选择插件。
    if type == "uge" {
      InAppWebViewFlutterPlugin.register(
        with: controller.registrar(forPlugin: "InAppWebViewFlutterPlugin")
      )
    }
    if type == "preferences" {
      FilePickerPlugin.register(
        with: controller.registrar(forPlugin: "FilePickerPlugin")
      )
    }

    let bridge = FlutterMethodChannel(
      name: "downie6/window_bridge",
      binaryMessenger: controller.engine.binaryMessenger
    )
    let entry = Entry(
      windowId: windowId,
      sessionId: sessionId,
      type: type,
      title: title,
      width: width,
      height: height,
      fullSize: fullSize,
      controller: controller,
      bridge: bridge
    )
    entries[windowId] = entry
    bridge.setMethodCallHandler { [weak self] childCall, childResult in
      self?.handleChild(windowId: windowId, call: childCall, result: childResult)
    }
    return entry
  }

  private func handleChild(
    windowId: String,
    call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard let entry = entries[windowId] else {
      result(FlutterError(code: "NO_WINDOW", message: "窗口已关闭", details: nil))
      return
    }
    switch call.method {
    case "ugeReady", "helpReady", "prefsReady", "historyReady":
      entry.prewarmReady = true
      result(nil)
      if entry.hasPendingUge {
        entry.hasPendingUge = false
        entry.bridge.invokeMethod("openUge", arguments: [
          "url": entry.pendingUgeUrl,
          "auto": entry.pendingUgeAuto,
        ])
      }
      if entry.hasPendingHelp {
        entry.hasPendingHelp = false
        entry.bridge.invokeMethod("openHelp", arguments: entry.pendingHelpTopic)
      }
      if entry.pendingPrefs {
        entry.pendingPrefs = false
        entry.bridge.invokeMethod("openPrefs", arguments: nil)
      }
      if entry.pendingHistory {
        entry.pendingHistory = false
        entry.bridge.invokeMethod("openHistory", arguments: nil)
      }
    case "closeSelf":
      entry.allowClose = true
      recycleEntry(entry)
      result(nil)
    case "callMain":
      guard let arguments = call.arguments as? [String: Any],
            let method = arguments["method"] as? String else {
        result(FlutterError(code: "BAD_CALL", message: "无效调用", details: nil))
        return
      }
      forwardToMain(
        sessionId: entry.sessionId,
        method: method,
        payload: arguments["payload"],
        result: result
      )
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 供子窗口（以及菜单栏浮层）调用主引擎里的 Dart 处理器。
  func forwardToMain(
    sessionId: String?,
    method: String,
    payload: Any?,
    result: @escaping FlutterResult
  ) {
    guard let mainBridge = mainBridge else {
      result(FlutterError(code: "NO_BRIDGE", message: "主窗口不可用", details: nil))
      return
    }
    mainBridge.invokeMethod(
      "windowCall",
      arguments: [
        "sessionId": sessionId ?? "",
        "method": method,
        "payload": payload ?? NSNull(),
      ]
    ) { response in
      if let error = response as? FlutterError {
        result(FlutterError(code: error.code, message: error.message, details: error.details))
      } else {
        result(response)
      }
    }
  }

  private func recycleEntry(_ entry: Entry) {
    guard let window = entry.window else {
      entries.removeValue(forKey: entry.windowId)
      return
    }
    let oldSession = entry.sessionId
    entry.sessionId = ""
    entry.allowClose = false
    entry.closingForDestroy = false
    entry.hasPendingUge = false
    entry.hasPendingHelp = false
    entry.pendingPrefs = false
    entry.pendingHistory = false
    window.orderOut(nil)
    var kept = false
    switch entry.type {
    case "uge":
      if prewarmedUge == nil || prewarmedUge?.windowId == entry.windowId {
        prewarmedUge = entry
        kept = true
      }
    case "help":
      if prewarmedHelp == nil || prewarmedHelp?.windowId == entry.windowId {
        prewarmedHelp = entry
        kept = true
      }
    case "preferences":
      if prewarmedPreferences == nil || prewarmedPreferences?.windowId == entry.windowId {
        prewarmedPreferences = entry
        kept = true
      }
    case "history":
      if prewarmedHistory == nil || prewarmedHistory?.windowId == entry.windowId {
        prewarmedHistory = entry
        kept = true
      }
    default:
      break
    }
    if !kept {
      entry.closingForDestroy = true
      entries.removeValue(forKey: entry.windowId)
      window.delegate = nil
      window.close()
    }
    mainBridge?.invokeMethod("onWindowClosed", arguments: [
      "windowId": entry.windowId,
      "sessionId": oldSession,
    ])
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard let entry = entries.values.first(where: { $0.window === sender }) else {
      return true
    }
    if entry.closingForDestroy { return true }
    // 自定义提取窗口由 Dart 侧确认是否关闭（未添加结果提醒），确认后走 closeSelf。
    if entry.type == "uge" && !entry.allowClose {
      entry.bridge.invokeMethod("requestClose", arguments: nil)
      return false
    }
    recycleEntry(entry)
    return false
  }

  func windowWillClose(_ notification: Notification) {
    guard let window = notification.object as? NSWindow else { return }
    guard let entry = entries.values.first(where: { $0.window === window }) else { return }
    entries.removeValue(forKey: entry.windowId)
    if prewarmedUge?.windowId == entry.windowId { prewarmedUge = nil }
    if prewarmedHelp?.windowId == entry.windowId { prewarmedHelp = nil }
    if prewarmedPreferences?.windowId == entry.windowId { prewarmedPreferences = nil }
    if prewarmedHistory?.windowId == entry.windowId { prewarmedHistory = nil }
    mainBridge?.invokeMethod("onWindowClosed", arguments: [
      "windowId": entry.windowId,
      "sessionId": entry.sessionId,
    ])
  }
}

/// 菜单栏图标 + 下载记录浮层（Downie 式 NSPopover）。
final class MenuBarPopoverController: NSObject {
  static let shared = MenuBarPopoverController()

  private var channel: FlutterMethodChannel?
  private var statusItem: NSStatusItem?
  private var panel: PopoverPanel?
  private var effectView: NSVisualEffectView?
  private var flutterController: FlutterViewController?
  private var bridge: FlutterMethodChannel?
  private var globalClickMonitor: Any?
  private var localClickMonitor: Any?

  func attach(mainMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "downie6/menubar",
      binaryMessenger: mainMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "closePopover" {
        self?.closePopover()
        result(nil)
        return
      }
      guard call.method == "setVisible",
            let args = call.arguments as? [String: Any],
            let visible = args["visible"] as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.setVisible(visible)
      result(nil)
    }
    self.channel = channel
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      if self?.panel == nil { self?.createPopover() }
    }
  }

  private func statusIcon() -> NSImage? {
    let candidates = [
      Bundle.main.bundleURL.appendingPathComponent(
        "Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/assets/logo.png"),
      Bundle.main.resourceURL?.appendingPathComponent("flutter_assets/assets/logo.png"),
    ].compactMap { $0 }
    for url in candidates {
      if let image = NSImage(contentsOf: url), let copy = image.copy() as? NSImage {
        copy.size = NSSize(width: 18, height: 18)
        return copy
      }
    }
    let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
      .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.systemPurple]))
    return NSImage(systemSymbolName: "arrow.down.square.fill", accessibilityDescription: "Downie")?
      .withSymbolConfiguration(config)
  }

  func setVisible(_ visible: Bool) {
    if visible {
      guard statusItem == nil else { return }
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      if let button = item.button {
        button.image = statusIcon()
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePopover(_:))
      }
      statusItem = item
    } else {
      closePopover()
      if let item = statusItem {
        NSStatusBar.system.removeStatusItem(item)
      }
      statusItem = nil
    }
  }

  @objc private func togglePopover(_ sender: Any?) {
    if let panel = panel, panel.isVisible {
      closePopover()
      return
    }
    if panel == nil { createPopover() }
    showPanel()
  }

  private func showPanel() {
    guard let button = statusItem?.button,
          let buttonWindow = button.window,
          let panel = panel else { return }
    let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
    let size = panel.frame.size
    let screen = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
    var x = buttonRect.midX - size.width / 2
    x = max(screen.minX + 8, min(x, screen.maxX - size.width - 8))
    let y = buttonRect.minY - size.height - 6
    panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
  }

  private func installOutsideMonitors() {
    removeOutsideMonitors()
    globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown]
    ) { [weak self] _ in
      guard let self = self, let panel = self.panel else { return }
      // 非激活面板里的点击也可能进全局监听，点在面板内不要关。
      if panel.frame.contains(NSEvent.mouseLocation) { return }
      self.closePopover()
    }
    localClickMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown]
    ) { [weak self] event in
      guard let self = self, let panel = self.panel else { return event }
      // 点菜单栏图标本身不在这里关，交给按钮的 toggle 逻辑处理，
      // 否则会先关再被 toggle 重新打开，变成点多少次都关不掉。
      let statusWindow = self.statusItem?.button?.window
      if event.window !== panel && event.window !== statusWindow {
        self.closePopover()
      }
      return event
    }
  }

  private func removeOutsideMonitors() {
    if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
    if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
  }

  private func createPopover() {
    let project = FlutterDartProject()
    project.dartEntrypointArguments = ["multi_window", "menubar", "{\"type\":\"menubar\"}"]
    let controller = FlutterViewController(project: project)
    controller.backgroundColor = .clear
    controller.view.frame = NSRect(x: 0, y: 0, width: 560, height: 210)

    let panel = PopoverPanel(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 210),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .statusBar
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

    let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 560, height: 210))
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 11
    effect.layer?.masksToBounds = true
    effect.addSubview(controller.view)
    panel.contentView = effect

    let bridge = FlutterMethodChannel(
      name: "downie6/window_bridge",
      binaryMessenger: controller.engine.binaryMessenger
    )
    bridge.setMethodCallHandler { [weak self] call, result in
      if call.method == "callMain",
         let args = call.arguments as? [String: Any],
         let method = args["method"] as? String {
        ChildWindowManager.shared.forwardToMain(
          sessionId: "menubar",
          method: method,
          payload: args["payload"],
          result: result
        )
      } else if call.method == "resizePopover" {
        if let args = call.arguments as? [String: Any],
           let height = args["height"] as? Double {
          self?.resizePopover(to: CGFloat(height))
        }
        result(nil)
      } else if call.method == "closeSelf" {
        self?.closePopover()
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    self.panel = panel
    self.effectView = effect
    self.flutterController = controller
    self.bridge = bridge
  }

  private func resizePopover(to height: CGFloat) {
    guard let panel = panel else { return }
    let top = panel.frame.maxY
    panel.setFrame(
      NSRect(x: panel.frame.minX, y: top - height, width: 560, height: height),
      display: true
    )
    effectView?.frame = NSRect(x: 0, y: 0, width: 560, height: height)
    flutterController?.view.frame = NSRect(x: 0, y: 0, width: 560, height: height)
    if let overlay = flutterController?.view.subviews.first(where: { $0 is PassthroughHitView }),
       let more = overlay.viewWithTag(7) {
      more.frame = NSRect(x: 534, y: height - 24, width: 18, height: 18)
    }
  }

  /// 浮层由 Flutter 绘制，但点击由原生透明按钮接管，避免子引擎收不到
  /// NSPopover 里的鼠标事件。
  private func addNativeHitTargets(to view: NSView) {
    // FlutterView 可能是翻转坐标系，直接加按钮会上下颠倒；
    // 用一个普通 NSView 做透明覆盖层，坐标固定左下角。
    let overlay = PassthroughHitView(frame: view.bounds)
    overlay.autoresizingMask = [.width, .height]
    overlay.wantsLayer = true
    overlay.layer?.backgroundColor = NSColor.clear.cgColor
    view.addSubview(overlay)

    let specs: [(Int, CGFloat, CGFloat, CGFloat, CGFloat, String)] = [
      (1, 16, 10, 26, 28, "添加链接"),
      (2, 42, 10, 26, 28, "用户自定义提取"),
      (3, 180, 10, 200, 28, "显示主窗口"),
      (4, 466, 10, 26, 28, "清空已结束"),
      (5, 492, 10, 26, 28, "下载记录"),
      (6, 518, 10, 26, 28, "帮助"),
      (7, 534, 186, 18, 18, "菜单"),
    ]
    for (tag, x, y, w, h, tip) in specs {
      let button = NSButton(frame: NSRect(x: x, y: y, width: w, height: h))
      button.tag = tag
      button.isBordered = false
      button.title = ""
      button.image = nil
      button.bezelStyle = .regularSquare
      button.focusRingType = .none
      button.target = self
      button.action = #selector(popoverButton(_:))
      button.toolTip = tip
      button.wantsLayer = true
      button.layer?.backgroundColor = NSColor.clear.cgColor
      overlay.addSubview(button)
    }
  }

  @objc private func popoverButton(_ sender: NSButton) {
    NSLog("[menubar] click tag=%d", sender.tag)
    switch sender.tag {
    case 1:
      // 在浮层里直接读取剪贴板入队，保持浮层打开以显示新增的加载行。
      forward("menubar.add")
    case 2:
      forward("menubar.uge")
      closePopover()
    case 3:
      forward("menubar.show")
      closePopover()
    case 4:
      forward("menubar.clear")
    case 5:
      forward("menubar.history")
      closePopover()
    case 6:
      forward("menubar.help")
      closePopover()
    case 7:
      showMoreMenu(from: sender)
    default:
      break
    }
  }

  private func forward(_ method: String) {
    ChildWindowManager.shared.forwardToMain(
      sessionId: "menubar",
      method: method,
      payload: nil
    ) { _ in }
  }

  private func closePopover() {
    removeOutsideMonitors()
    panel?.orderOut(nil)
  }

  private func showMoreMenu(from sender: NSButton) {
    let menu = NSMenu()
    menu.appearance = NSAppearance(named: .darkAqua)
    let settings = menu.addItem(
      withTitle: "设置…",
      action: #selector(menuSettings),
      keyEquivalent: ""
    )
    settings.target = self
    let about = menu.addItem(
      withTitle: "关于 Downie…",
      action: #selector(menuAbout),
      keyEquivalent: ""
    )
    about.target = self
    let help = menu.addItem(
      withTitle: "帮助…",
      action: #selector(menuHelp),
      keyEquivalent: ""
    )
    help.target = self
    menu.addItem(.separator())
    let quit = menu.addItem(
      withTitle: "退出 Downie",
      action: #selector(menuQuit),
      keyEquivalent: ""
    )
    quit.target = self
    menu.popUp(
      positioning: nil,
      at: NSPoint(x: sender.bounds.maxX, y: sender.bounds.minY),
      in: sender
    )
  }

  @objc private func menuSettings() {
    forward("menubar.settings")
    closePopover()
  }

  @objc private func menuAbout() {
    forward("menubar.about")
    closePopover()
  }

  @objc private func menuHelp() {
    forward("menubar.help")
    closePopover()
  }

  @objc private func menuQuit() {
    forward("menubar.quit")
    closePopover()
  }
}


/// 只让子按钮接收点击，空白区域交还给下面的 Flutter 列表。
final class PassthroughHitView: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    return hit === self ? nil : hit
  }
}


/// 无边框、可成为 key window 的菜单栏浮层面板。
final class PopoverPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}
