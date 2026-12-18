import AVFoundation
import Cocoa
import Security
import ServiceManagement

@_silgen_name("analyze")
func analyze(
  _ path: UnsafePointer<CChar>, _ pixels: UnsafeMutableRawPointer, _ w: Int32, _ h: Int32,
  _ stride: Int32, _ output: UnsafeMutablePointer<Float>
) -> Int32
let resources = Bundle.main.resourcePath!
func similarity(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
if CommandLine.arguments.contains("--test") {
  var buf = [UInt8](repeating: 0, count: 320 * 320 * 4)
  var v = [Float](repeating: 0, count: 128)
  precondition(analyze(resources, &buf, 320, 320, 1280, &v) == 0)
  precondition(analyze(resources, &buf, 32, 32, 128, &v) == 1 && abs(similarity(v, v) - 1) < 0.001)
  checkLogic()
  print("Detector and embedding OK")
  exit(0)
}

let query =
  [
    kSecClass: kSecClassGenericPassword, kSecAttrService: "local.gleb.Lik",
    kSecAttrAccount: "profile",
  ] as [CFString: Any]
func loadProfile() -> [Float]? {
  var q = query
  var result: CFTypeRef?
  q[kSecReturnData] = true
  guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
    let data = result as? Data, data.count == 512
  else { return nil }
  var v = [Float](repeating: 0, count: 128)
  _ = v.withUnsafeMutableBytes { data.copyBytes(to: $0) }
  return v
}
func saveProfile(_ v: [Float]) -> Bool {
  var q = query
  q[kSecValueData] = v.withUnsafeBytes { Data($0) }
  q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
  return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
}

final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  let queue = DispatchQueue(label: "Lik.camera")
  let session = AVCaptureSession()
  var last = 0.0
  var callback: ((Int32, [Float], Eyes?) -> Void)?
  func start(_ cb: @escaping (Int32, [Float], Eyes?) -> Void) {
    queue.async {
      self.callback = cb
      let s = self.session
      if s.inputs.isEmpty {
        guard
          let device = AVCaptureDevice.default(
            .builtInWideAngleCamera, for: .video, position: .unspecified),
          let input = try? AVCaptureDeviceInput(device: device), s.canAddInput(input)
        else {
          cb(-2, [], nil)
          return
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: self.queue)
        s.addInput(input)
        guard s.canAddOutput(output) else {
          s.removeInput(input)
          cb(-2, [], nil)
          return
        }
        s.addOutput(output)
        if s.canSetSessionPreset(.hd1280x720) { s.sessionPreset = .hd1280x720 }
      }
      s.startRunning()
      if !s.isRunning { cb(-2, [], nil) }
    }
  }
  func stop() {
    queue.async {
      self.callback = nil
      self.session.stopRunning()
    }
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let now = CACurrentMediaTime()
    guard now - last > 0.045, let cb = callback, let b = CMSampleBufferGetImageBuffer(sampleBuffer),
      CVPixelBufferGetWidth(b) > 32
    else { return }
    last = now
    CVPixelBufferLockBaseAddress(b, .readOnly)

    guard let p = CVPixelBufferGetBaseAddress(b) else {
      CVPixelBufferUnlockBaseAddress(b, .readOnly)
      return
    }
    var v = [Float](repeating: 0, count: 128)
    let code = analyze(
      resources, p, Int32(CVPixelBufferGetWidth(b)), Int32(CVPixelBufferGetHeight(b)),
      Int32(CVPixelBufferGetBytesPerRow(b)), &v)
    CVPixelBufferUnlockBaseAddress(b, .readOnly)
    cb(code, v, code == 1 ? Eyes.read(b) : nil)
  }
}

final class Lik: NSObject, NSApplicationDelegate {
  let camera = Camera()
  var profile: [Float]?, pin: PIN?
  var item: NSStatusItem!, panel: NSWindow!, form: Content!
  var covers = [Cover](), gate: Content?
  var blink = Blink(), samples = [[Float]](), serial = 0
  var sleeping = false, systemLocked = false, active = false, testing = false
  var failures = 0, delay = Date.distantPast
  var ready: Bool { profile != nil && pin != nil }
  var defaults: UserDefaults { .standard }
  var armed: Bool { ready && defaults.bool(forKey: "enabled") }
  func applicationDidFinishLaunching(_ n: Notification) {
    if CommandLine.arguments.contains("--layout") {
      layoutTest()
      return
    }
    profile = loadProfile()
    pin = PIN.load()
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "faceid", accessibilityDescription: "Лик")
    let menu = NSMenu()
    for (name, sel) in [
      ("Настроить Лик", #selector(show)), ("Закрыть экран сейчас", #selector(manual)),
      ("Экран блокировки macOS…", #selector(settings)), ("Удалить лицо и PIN…", #selector(reset)),
      ("Завершить Лик", #selector(quit)),
    ] {
      menu.addItem(withTitle: name, action: sel, keyEquivalent: "").target = self
    }
    item.menu = menu
    panel = NSWindow(
      contentRect: NSMakeRect(0, 0, 450, 480),
      styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.backgroundColor = NSColor(srgbRed: 0.06, green: 0.10, blue: 0.16, alpha: 1)
    panel.standardWindowButton(.closeButton)?.target = self
    panel.standardWindowButton(.closeButton)?.action = #selector(hideForm)
    panel.center()
    let ws = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
      ws.addObserver(self, selector: #selector(sleep), name: name, object: nil)
    }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
      ws.addObserver(self, selector: #selector(wake), name: name, object: nil)
    }
    let dc = DistributedNotificationCenter.default()
    dc.addObserver(
      self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil)
    dc.addObserver(
      self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(screens), name: NSApplication.didChangeScreenParametersNotification,
      object: nil)
    if !armed || CommandLine.arguments.contains("--setup") { show() }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func stop() {
    serial += 1
    camera.stop()
    blink = Blink()
    samples = []
    active = false
  }
  @objc func hideForm() {
    guard gate == nil else { return }
    stop()
    panel.orderOut(nil)
    form?.first.stringValue = ""
    form?.second.stringValue = ""
  }
  @objc func show() {
    guard gate == nil else { return }
    stop()
    panel.contentView = NSView(frame: NSMakeRect(0, 0, 450, 480))
    form = Content(full: false)
    form.attach(panel)
    let f = form!
    f.login.isHidden = !armed
    f.login.target = self
    f.login.action = #selector(login)
    f.login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    if pin == nil {
      f.heading.stringValue = "Создайте запасной PIN"
      f.caption.stringValue =
        "Придумайте 6 цифр для Лика. Не используйте пароль Mac. PIN откроет экран Лика, если камера недоступна."
      f.first.isHidden = false
      f.second.isHidden = false
      f.first.nextKeyView = f.second
      f.first.target = self
      f.first.action = #selector(nextField)
      f.second.target = self
      f.second.action = #selector(setPIN)
      f.button(f.primary, "Сохранить PIN", self, #selector(setPIN))
    } else if profile == nil {
      f.heading.stringValue = "Добавьте лицо"
      f.caption.stringValue =
        "Сядьте перед камерой при хорошем освещении. Лик сохранит только образец в Связке ключей."
      f.button(f.primary, "Добавить лицо", self, #selector(enroll))
    } else {
      f.heading.stringValue = armed ? "Экран Лика включён" : "Проверьте моргание"
      f.caption.stringValue =
        armed
        ? "Лик закрывает рабочий стол при выходе из сна. При сбое или завершении приложения экран исчезнет. Системная блокировка настраивается отдельно."
        : "Посмотрите в камеру и медленно моргните. После проверки Лик включит автозапуск и откроет настройки блокировки macOS."
      f.button(
        f.primary, armed ? "Закрыть экран сейчас" : "Проверить и включить", self, #selector(manual))
      if armed { f.button(f.secondary, "Настройки блокировки macOS…", self, #selector(settings)) }
    }
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    if pin == nil { panel.makeFirstResponder(f.first) }
  }
  @objc func nextField() { panel.makeFirstResponder(form.second) }
  @objc func setPIN() {
    guard gate == nil, pin == nil else { return }
    let a = form.first.stringValue
    let b = form.second.stringValue
    form.first.stringValue = ""
    form.second.stringValue = ""
    panel.makeFirstResponder(form.first)
    guard a == b else {
      form.caption.stringValue = "PIN не совпадает. Введите его ещё раз."
      return
    }
    guard let new = PIN(a), new.accepts(b) else {
      form.caption.stringValue = "Нужно ровно 6 цифр от 0 до 9."
      return
    }
    guard new.save(), let saved = PIN.load(), saved.accepts(b) else {
      form.caption.stringValue = "Не удалось проверить PIN в Связке ключей."
      return
    }
    pin = saved
    show()
  }
  @objc func login() {
    guard gate == nil else { return }
    do {
      if form.login.state == .on {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch { form.caption.stringValue = error.localizedDescription }
    form.login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    if SMAppService.mainApp.status == .requiresApproval {
      SMAppService.openSystemSettingsLoginItems()
    }
  }
  @objc func settings() {
    guard gate == nil else { return }
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")!)
  }
  @objc func reset() {
    guard gate == nil else { return }
    let a = NSAlert()
    a.messageText = "Удалить PIN и образец лица?"
    a.informativeText =
      "Лик перестанет закрывать экран. Сначала убедитесь, что macOS запрашивает пароль после сна."
    a.addButton(withTitle: "Отмена")
    a.addButton(withTitle: "Удалить")
    guard a.runModal() == .alertSecondButtonReturn, gate == nil else { return }
    defaults.set(false, forKey: "enabled")
    for k in [query, PIN.key] {
      let status = SecItemDelete(k as CFDictionary)
      if status != errSecSuccess && status != errSecItemNotFound {
        profile = loadProfile()
        pin = PIN.load()
        show()
        form.caption.stringValue = "Ошибка Связки ключей"
        return
      }
    }
    profile = nil
    pin = nil
    show()
  }
  @objc func quit() { if gate == nil { NSApp.terminate(nil) } }
  @objc func lock() {
    systemLocked = true
    prepare()
  }
  @objc func unlock() {
    systemLocked = false
    wake()
  }
  @objc func sleep() {
    sleeping = true
    prepare()
  }
  func prepare() {
    if gate == nil { hideForm() } else { stop() }
    if armed || gate != nil {
      cover()
      gate?.first.stringValue = ""
    }
  }
  @objc func wake() {
    sleeping = false
    guard armed || gate != nil else { return }
    if gate == nil {
      hideForm()
      cover()
    }
    let id = serial
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
      if self.serial == id && !self.systemLocked && !self.sleeping && !self.active
        && self.gate != nil
      {
        self.focus()
        self.scan()
      }
    }
  }
  @objc func screens() {
    guard gate != nil else { return }
    let old = covers
    covers = []
    gate?.removeFromSuperview()
    place()
    old.forEach { $0.orderOut(nil) }
  }
  func place() {
    for screen in NSScreen.screens {
      let w = Cover(screen)
      covers.append(w)
      w.orderFrontRegardless()
    }
    if let first = covers.first {
      gate?.attach(first)
      focus()
    }
  }
  func focus() {
    guard !systemLocked && !sleeping, let f = gate, let w = covers.first else { return }
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    if !f.first.isHidden { w.makeFirstResponder(f.first) }
  }
  @objc func manual() {
    guard gate == nil else { return }
    guard ready else {
      show()
      return
    }
    hideForm()
    testing = !armed
    cover()
    scan()
  }
  func cover() {
    guard gate == nil else { return }
    let f = Content(full: true)
    gate = f
    f.heading.stringValue = "Экран Лика"
    f.caption.stringValue = "Посмотрите в камеру"
    f.first.isHidden = testing
    f.first.target = self
    f.first.action = #selector(enterPIN)
    if testing {
      f.button(f.secondary, "Отменить проверку", self, #selector(cancelTrial))
    } else {
      f.button(f.primary, "Войти по PIN", self, #selector(enterPIN))
    }
    place()
  }
  func dismiss() {
    stop()
    gate?.first.stringValue = ""
    gate = nil
    covers.forEach { $0.orderOut(nil) }
    covers = []
    testing = false
  }
  @objc func cancelTrial() {
    guard testing else { return }
    dismiss()
    show()
  }
  @objc func enterPIN() {
    guard let f = gate, !testing, !sleeping, !systemLocked, let pin else { return }
    let value = f.first.stringValue
    f.first.stringValue = ""
    guard delay <= Date() else {
      f.caption.stringValue = "Повторите через \(Int(ceil(delay.timeIntervalSinceNow))) с"
      return
    }
    if pin.accepts(value) {
      success()
      return
    }
    stop()
    failures += 1
    if failures % 5 == 0 { delay = Date().addingTimeInterval(30) }
    failed(failures % 5 == 0 ? "Подождите 30 секунд" : "Неверный PIN. Повторите ввод.")
    focus()
  }
  @objc func enroll() {
    guard gate == nil, profile == nil, pin != nil else { return }
    scan()
  }
  @objc func scan() {
    guard !sleeping && !systemLocked else { return }
    stop()
    active = true
    let id = serial
    let f = gate ?? form!
    if gate == nil { f.primary.isHidden = true } else if !testing { f.secondary.isHidden = true }
    f.heading.stringValue = profile == nil ? "Запоминаю лицо" : "Проверяю лицо"
    f.caption.stringValue = "Посмотрите прямо в камеру"
    f.showIcon("faceid", .systemCyan, pulse: true)
    AVCaptureDevice.requestAccess(for: .video) { allowed in
      DispatchQueue.main.async {
        guard id == self.serial else { return }
        guard allowed else {
          self.failed("Разрешите Лику доступ к камере в настройках конфиденциальности.")
          return
        }
        self.camera.start { code, v, eyes in
          DispatchQueue.main.async {
            if self.serial == id { self.frame(code, v, eyes) }
          }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) {
          if id == self.serial { self.failed("Время проверки истекло") }
        }
      }
    }
  }
  func failed(_ message: String) {
    stop()
    if let f = gate {
      f.showIcon("lock", .white)
      f.heading.stringValue = "Экран Лика"
      f.caption.stringValue = message
      if testing {
        f.button(f.primary, "Повторить", self, #selector(scan))
      } else {
        f.button(f.secondary, "Повторить распознавание", self, #selector(scan))
      }
    } else {
      show()
      form.caption.stringValue = message
    }
  }
  func frame(_ code: Int32, _ v: [Float], _ eyes: Eyes?) {
    let f = gate ?? form!
    guard code >= 0 else {
      failed(code == -2 ? "Камера недоступна" : "Ошибка модели")
      return
    }
    guard code == 1, let eyes else {
      blink = Blink()
      samples = []
      f.caption.stringValue =
        code == 2
        ? "В кадре должно быть одно лицо"
        : code == 3 ? "Подойдите ближе" : "Смотрите прямо при хорошем освещении"
      return
    }
    if let ref = profile {
      guard similarity(ref, v) >= 0.49 else {
        blink = Blink()
        f.caption.stringValue = "Лицо не совпадает"
        return
      }
      if blink.observe(eyes, at: CACurrentMediaTime()) {
        success()
        return
      }
      f.caption.stringValue =
        blink.count < 4
        ? "Откройте глаза и смотрите прямо"
        : blink.closed == nil ? "Медленно моргните обоими глазами" : "Откройте глаза"
    } else {
      if let first = samples.first, similarity(first, v) < 0.55 { samples = [] }
      samples.append(v)
      f.caption.stringValue = "Смотрите прямо · \(samples.count) из 12"
      if samples.count == 12 {
        var avg = [Float](repeating: 0, count: 128)
        for s in samples { for i in avg.indices { avg[i] += s[i] } }
        let norm = sqrt(similarity(avg, avg))
        guard norm > 0, saveProfile(avg.map { $0 / norm }), let ref = loadProfile() else {
          failed("Ошибка Связки ключей")
          return
        }
        profile = ref
        show()
      }
    }
  }
  func success() {
    guard let f = gate else { return }
    stop()
    failures = 0
    delay = .distantPast
    let id = serial
    f.showIcon("checkmark.circle.fill", .systemMint)
    f.heading.stringValue = "С возвращением!"
    f.caption.stringValue = "Проверка пройдена"
    f.first.stringValue = ""
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
      guard id == self.serial else { return }
      let trial = self.testing
      self.dismiss()
      if trial {
        self.defaults.set(true, forKey: "enabled")
        self.show()
        if self.form.login.state != .on {
          self.form.login.state = .on
          self.login()
        }
        if SMAppService.mainApp.status == .enabled { self.settings() }
      }
    }
  }
  func layoutTest() {
    for full in [false, true] {
      let w = NSWindow(
        contentRect: NSMakeRect(0, 0, full ? 1280 : 450, full ? 720 : 480), styleMask: .borderless,
        backing: .buffered, defer: false)
      let f = Content(full: full)
      f.attach(w)
      f.first.isHidden = false
      f.second.isHidden = full
      f.login.isHidden = full
      f.heading.stringValue = "Создайте запасной PIN"
      f.caption.stringValue =
        "Придумайте 6 цифр для Лика. Не используйте пароль Mac. PIN откроет экран Лика, если камера недоступна."
      f.button(f.primary, "Сохранить PIN", self, #selector(setPIN))
      if full { f.button(f.secondary, "Повторить распознавание", self, #selector(scan)) }
      w.contentView!.layoutSubtreeIfNeeded()
      print("UI", f.frame, f.first.frame, f.primary.frame)
      precondition(
        w.contentView!.bounds.contains(f.frame) && f.first.frame.height > 0
          && f.primary.frame.height > 0)
    }
    exit(0)
  }
}
let app = NSApplication.shared
let delegate = Lik()
app.delegate = delegate
app.run()
