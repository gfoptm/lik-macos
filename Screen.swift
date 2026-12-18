import Cocoa

final class Cover: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  init(_ screen: NSScreen) {
    super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    level = .screenSaver
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    backgroundColor = .black
    appearance = NSAppearance(named: .darkAqua)
    contentView = Sky(frame: NSRect(origin: .zero, size: screen.frame.size))
    setFrame(screen.frame, display: true)
  }
}
final class Sky: NSView {
  override func draw(_ rect: NSRect) {
    let colors = [0x080e20, 0x142848, 0x215066, 0x152c45, 0x080f21].map { n in
      NSColor(
        srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
        blue: CGFloat(n & 255) / 255, alpha: 1)
    }
    NSGradient(colors: colors)!.draw(in: bounds, angle: -77)
    let w = bounds.width
    let h = bounds.height
    for i in 0..<6 {
      let t = CGFloat(i)
      let p = NSBezierPath()
      p.move(to: .zero)
      p.line(to: CGPoint(x: 0, y: h * (0.45 - t * 0.052)))
      p.curve(
        to: CGPoint(x: w, y: h * (0.54 - t * 0.067)),
        controlPoint1: CGPoint(x: w * 0.41, y: h * (0.06 - t * 0.028)),
        controlPoint2: CGPoint(x: w * 0.68, y: h * (0.63 - t * 0.09)))
      p.line(to: CGPoint(x: w, y: 0))
      p.close()
      NSColor(srgbRed: 0.02, green: 0.055, blue: 0.135, alpha: 0.24).setFill()
      p.fill()
      NSColor.white.withAlphaComponent(0.06).setStroke()
      p.stroke()
    }
  }
}
final class Content: NSStackView {
  let icon = NSImageView(), dateLabel = NSTextField(labelWithString: ""),
    clock = NSTextField(labelWithString: "")
  let heading = NSTextField(labelWithString: ""), caption = NSTextField(wrappingLabelWithString: "")
  let first = NSSecureTextField(), second = NSSecureTextField()
  let primary = NSButton(), secondary = NSButton(),
    login = NSButton(checkboxWithTitle: "Запускать при входе в macOS", target: nil, action: nil)
  let brand = NSTextField(labelWithString: "Л И К    /    Л О К А Л Ь Н А Я   П Р О В Е Р К А")
  var tick: Timer?
  init(full: Bool) {
    super.init(frame: .zero)
    orientation = .vertical
    alignment = .centerX
    spacing = 13
    translatesAutoresizingMaskIntoConstraints = false
    brand.font = .systemFont(ofSize: 10, weight: .medium)
    brand.textColor = .secondaryLabelColor
    if full {
      dateLabel.font = .systemFont(ofSize: 18, weight: .medium)
      clock.font = .monospacedDigitSystemFont(ofSize: 76, weight: .thin)
      addArrangedSubview(dateLabel)
      addArrangedSubview(clock)
      setCustomSpacing(0, after: dateLabel)
      setCustomSpacing(32, after: clock)
      updateTime()
      tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        self?.updateTime()
      }
    }
    icon.wantsLayer = true
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
    icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
    heading.font = .systemFont(ofSize: 23, weight: .semibold)
    caption.font = .systemFont(ofSize: 14)
    caption.textColor = NSColor.white.withAlphaComponent(0.8)
    caption.alignment = .center
    caption.preferredMaxLayoutWidth = 355
    caption.widthAnchor.constraint(equalToConstant: 355).isActive = true
    for f in [first, second] {
      f.placeholderString = f === first ? "PIN Лика · 6 цифр" : "Повторите PIN Лика"
      f.bezelStyle = .roundedBezel
      f.alignment = .center
      f.font = .systemFont(ofSize: 17)
      f.widthAnchor.constraint(equalToConstant: 225).isActive = true
      f.heightAnchor.constraint(equalToConstant: 30).isActive = true
      f.isHidden = true
    }
    for b in [primary, secondary] {
      b.bezelStyle = .rounded
      b.controlSize = .large
      b.isHidden = true
    }
    primary.bezelColor = .systemBlue
    login.isHidden = true
    for v in [icon, heading, caption, first, second, primary, secondary, login, brand] as [NSView] {
      addArrangedSubview(v)
    }
    showIcon("faceid", .systemCyan)
  }
  required init?(coder: NSCoder) { fatalError() }
  deinit { tick?.invalidate() }
  func updateTime() {
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = "EEEE, d MMMM"
    dateLabel.stringValue = f.string(from: Date()).capitalized
    f.dateFormat = "HH:mm"
    clock.stringValue = f.string(from: Date())
  }
  func attach(_ window: NSWindow) {
    let host = window.contentView!
    host.addSubview(self)
    NSLayoutConstraint.activate([
      centerXAnchor.constraint(equalTo: host.centerXAnchor),
      centerYAnchor.constraint(equalTo: host.centerYAnchor),
    ])
  }
  func showIcon(_ name: String, _ color: NSColor, pulse: Bool = false) {
    icon.layer?.removeAllAnimations()
    icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 62, weight: .medium))
    icon.contentTintColor = color
    if pulse {
      let a = CABasicAnimation(keyPath: "opacity")
      a.fromValue = 1
      a.toValue = 0.35
      a.duration = 0.65
      a.autoreverses = true
      a.repeatCount = .infinity
      icon.layer?.add(a, forKey: "pulse")
    }
  }
  func button(_ b: NSButton, _ title: String, _ target: AnyObject, _ action: Selector) {
    b.title = title
    b.target = target
    b.action = action
    b.isHidden = false
    b.sizeToFit()
  }
}
