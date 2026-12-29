import AppKit
import CoreText

enum PanelSymbol {
  static func image(_ name: String, fallback: String? = nil, pointSize: CGFloat,
    weight: NSFont.Weight = .regular, scale: NSImage.SymbolScale = .medium) -> NSImage? {
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)
      ?? fallback.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    let configured = symbol?.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight, scale: scale))
    configured?.isTemplate = true
    return configured
  }
}

enum PanelToolbarMaterial {
  static var liquidGlass: Bool {
    #if VPASTE_LIQUID_GLASS_SDK
      if #available(macOS 26.0, *) { return true }
    #endif
    return false
  }
}

// Match Clipboard.module.css typography in logical points, before panel zoom.
// Apply the CSS variable-font weight directly: AppKit's named weights quantize
// intermediate values (for example, 740 can otherwise become the heavy face).
enum PanelToolbarTypography {
  static let tabSize: CGFloat = 14.5
  static let lineHeight: CGFloat = 18

  // The variation axis below picks the exact weight for SF Pro. CJK glyphs
  // fall back to PingFang, which ignores that axis and follows this base
  // weight, so it must match what WebKit selects for the CSS weight.
  static func baseWeight(for cssWeight: Double) -> NSFont.Weight {
    cssWeight >= 700 ? .bold : cssWeight >= 550 ? .medium : .regular
  }

  static func font(size: CGFloat, cssWeight: Double) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: baseWeight(for: cssWeight))
    let descriptor = CTFontDescriptorCreateWithAttributes([
      kCTFontVariationAttribute: [NSNumber(value: 0x77676874): cssWeight]
    ] as CFDictionary)
    return CTFontCreateCopyWithAttributes(base as CTFont, size, nil, descriptor) as NSFont
  }

  static func tabFont(scale: CGFloat, selected: Bool) -> NSFont {
    font(size: tabSize * scale, cssWeight: selected ? 740 : 590)
  }
}

// Let AppKit own cursor entry/exit and teardown rather than keeping a global
// push/pop stack in SwiftUI onHover callbacks. This view never takes the click.
// Because `hitTest` returns nil, AppKit skips this view when resolving cursor
// rectangles and `cursorUpdate` events; the tracking area's mouse entered/exited
// messages are the path that still fires inside the SwiftUI hosting hierarchy.
@MainActor
class PanelCursorRegion: NSView {
  let cursor: NSCursor
  private var cursorTracking: NSTrackingArea?
  var isEnabled = true {
    didSet { if oldValue != isEnabled { window?.invalidateCursorRects(for: self) } }
  }
  init(cursor: NSCursor) {
    self.cursor = cursor
    super.init(frame: .zero)
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override var acceptsFirstResponder: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let cursorTracking { removeTrackingArea(cursorTracking) }
    cursorTracking = nil
    let rect = bounds.intersection(visibleRect)
    guard !rect.isNull, !rect.isEmpty else { return }
    let tracking = NSTrackingArea(
      rect: rect,
      options: [.cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow],
      owner: self)
    addTrackingArea(tracking)
    cursorTracking = tracking
  }
  override func mouseEntered(with event: NSEvent) {
    guard isEnabled else { return }
    cursor.set()
  }
  override func mouseExited(with event: NSEvent) {
    // Restore the default cursor even if the region was disabled while hovered.
    NSCursor.arrow.set()
  }
  override func cursorUpdate(with event: NSEvent) {
    guard isEnabled else { return }
    cursor.set()
  }
  override func resetCursorRects() {
    super.resetCursorRects()
    let rect = bounds.intersection(visibleRect)
    if isEnabled, !rect.isNull, !rect.isEmpty { addCursorRect(rect, cursor: cursor) }
  }
}

enum PanelCategory: String, Equatable, CaseIterable {
  case all
  case favorite
  case text
  case image
  case link
  case file
  case color
}

// Native counterparts of Clipboard.module.css / src/ui/tokens.css. The page's
// PanelBackdrop tints Clear Liquid Glass; the toolbar uses a denser fill.
@MainActor
enum PanelStyle {
  static let headerHeight: CGFloat = 44
  static let cardWidth: CGFloat = 260
  static let cardHeight: CGFloat = 262
  static let cardGap: CGFloat = 10
  static let cardInset: CGFloat = 10
  static let cardPadding: CGFloat = 9
  static let cardRadius: CGFloat = 14

  static func dark(_ view: NSView) -> Bool {
    view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
  }
  static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
      srgbRed: CGFloat((hex >> 16) & 255) / 255,
      green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
  }
  static func accent(_ view: NSView) -> NSColor { dark(view) ? rgb(0x8ab7ff) : rgb(0x2466d8) }
  static func text(_ view: NSView) -> NSColor { dark(view) ? rgb(0xe5e8ee) : rgb(0x333333) }
  static func secondary(_ view: NSView) -> NSColor {
    dark(view) ? rgb(0xdde2eb, 0.68) : rgb(0x2a3230, 0.62)
  }
  static func control(_ view: NSView, hover: Bool = false) -> NSColor {
    dark(view)
      ? rgb(hover ? 0x2d333c : 0x21262d, hover ? 0.82 : 0.64)
      : rgb(0xffffff, hover ? 0.92 : 0.72)
  }
  static let richLuminanceMidpoint: CGFloat = 0.179
  static func previewCanvas(_ dark: Bool) -> NSColor {
    dark ? rgb(0x090c12, 0.30) : rgb(0xffffff, 0.24)
  }
  // Match the muted light canvas sampled from the reference UI. Keep the card
  // opaque over variable Liquid Glass; do not apply this to explicit rich ink.
  static func cardSurface(_ dark: Bool) -> NSColor {
    dark
      ? NSColor(calibratedWhite: 0.13, alpha: 0.99)
      : rgb(0xd3d4d3)
  }
  static func composite(_ overlay: NSColor, over background: NSColor) -> NSColor {
    guard let fg = overlay.usingColorSpace(.sRGB), let bg = background.usingColorSpace(.sRGB) else {
      return overlay
    }
    let alpha = max(0, min(1, fg.alphaComponent))
    return NSColor(
      srgbRed: fg.redComponent * alpha + bg.redComponent * (1 - alpha),
      green: fg.greenComponent * alpha + bg.greenComponent * (1 - alpha),
      blue: fg.blueComponent * alpha + bg.blueComponent * (1 - alpha),
      alpha: 1)
  }
  static func effectiveRichCanvas(_ dark: Bool) -> NSColor {
    composite(previewCanvas(dark), over: cardSurface(dark))
  }
  static func luminance(_ color: NSColor) -> CGFloat {
    guard let color = color.usingColorSpace(.sRGB) else { return 0.5 }
    func linear(_ v: CGFloat) -> CGFloat {
      v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return linear(color.redComponent) * 0.2126 + linear(color.greenComponent) * 0.7152 + linear(
      color.blueComponent) * 0.0722
  }
  static func headerContrast(_ color: NSColor) -> NSColor {
    guard let color = color.usingColorSpace(.sRGB), (1.05 / (luminance(color) + 0.05)) < 1.4 else {
      return color
    }
    var low: CGFloat = 0
    var high: CGFloat = 1
    for _ in 0..<16 {
      let factor = (low + high) / 2
      let candidate = NSColor(
        srgbRed: color.redComponent * factor,
        green: color.greenComponent * factor, blue: color.blueComponent * factor, alpha: 1)
      if 1.05 / (luminance(candidate) + 0.05) >= 1.4 { low = factor } else { high = factor }
    }
    return NSColor(
      srgbRed: color.redComponent * low, green: color.greenComponent * low,
      blue: color.blueComponent * low, alpha: 1)
  }

  static func category(forItemType itemType: String) -> PanelCategory {
    switch itemType {
    case "Image": return .image
    case "Link": return .link
    case "File": return .file
    case "Color": return .color
    default: return .text
    }
  }

  static func category(forLucide icon: PanelLucideIcon) -> PanelCategory {
    switch icon {
    case .text: return .text
    case .image: return .image
    case .link: return .link
    case .file: return .file
    case .color: return .color
    }
  }

  static func category(forFilterLabel label: String) -> PanelCategory? {
    guard label.hasPrefix("__filter:"),
      let data = String(label.dropFirst("__filter:".count)).data(using: .utf8),
      let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let itemType = payload["item_type"] as? String, !itemType.isEmpty
    else { return nil }
    return category(forItemType: itemType)
  }

  static func categoryCardColor(_ category: PanelCategory) -> NSColor {
    switch category {
    case .all: return rgb(0x2466d8)
    case .favorite: return rgb(0x8b5cf6)
    case .text: return rgb(0x4caf50)
    case .image: return rgb(0xff9800)
    case .link: return rgb(0x2f6fed)
    case .file: return rgb(0x00bcd4)
    case .color: return rgb(0xec4899)
    }
  }

  static func categoryTabColor(_ category: PanelCategory, dark: Bool) -> NSColor {
    switch category {
    case .all: return rgb(dark ? 0x8ab7ff : 0x2466d8)
    case .favorite: return rgb(dark ? 0xa78bfa : 0x8b5cf6)
    case .text: return rgb(dark ? 0x66d47a : 0x3d9a41)
    case .image: return rgb(dark ? 0xffb74d : 0xe68900)
    case .link: return rgb(dark ? 0x6ba1ff : 0x2f6fed)
    case .file: return rgb(dark ? 0x4dd0e1 : 0x0097a7)
    case .color: return rgb(dark ? 0xf472b6 : 0xec4899)
    }
  }

  static func categoryBezelColor(_ category: PanelCategory, dark: Bool) -> NSColor {
    let base: NSColor = category == .all
      ? rgb(dark ? 0x3b82f6 : 0x2466d8)
      : headerContrast(categoryCardColor(category))
    return base.withAlphaComponent(dark ? 0.90 : 0.92)
  }
}

// The WebView `.favorite-icon` supplies the 18 pt circle, inset ring and shadow. Light values
// follow --ui-clipboard-favorite-*; dark values follow the dark pill tokens.
@MainActor
final class PanelFavoriteBadge: NSView {
  private let star = NSImageView()
  var scale: CGFloat = 1 {
    didSet { if oldValue != scale { updateStar() } }
  }
  private func updateStar() {
    star.image = PanelSymbol.image("star.fill", pointSize: 9.5 * scale, weight: .semibold)
    needsLayout = true
  }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    layer?.masksToBounds = false
    star.imageScaling = .scaleNone
    star.setAccessibilityElement(false)
    addSubview(star)
    updateStar()
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  var starColor: NSColor {
    PanelStyle.dark(self) ? PanelStyle.rgb(0xf7f8fa) : PanelStyle.rgb(0x7b5400)
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsLayout = true
    needsDisplay = true
  }
  override func layout() {
    super.layout()
    guard let layer else { return }
    // AppKit re-enables masking for clipping views (macOS 14+), which would
    // cut off the drop shadow.
    if #available(macOS 14.0, *) { clipsToBounds = false }
    layer.masksToBounds = false
    let dark = PanelStyle.dark(self)
    layer.cornerRadius = bounds.height / 2
    layer.backgroundColor =
      (dark ? PanelStyle.rgb(0x0c0e12, 0.72) : PanelStyle.rgb(0xffffff, 0.88)).cgColor
    layer.borderWidth = scale
    layer.borderColor =
      (dark ? PanelStyle.rgb(0xffffff, 0.14) : PanelStyle.rgb(0xffcd4b, 0.38)).cgColor
    // CSS blur radius is twice the Core Animation shadow radius; negative
    // height moves the shadow down, matching the CSS y offset.
    layer.shadowColor = NSColor.black.cgColor
    layer.shadowOpacity = dark ? 0.36 : 0.16
    layer.shadowRadius = (dark ? 11 : 3.5) * scale
    layer.shadowOffset = NSSize(width: 0, height: -(dark ? 8 : 2) * scale)
    layer.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
    let size = star.image?.size ?? .zero
    star.frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
      width: size.width, height: size.height)
    star.contentTintColor = starColor
  }
}

// 与 WebView `.pin-icon` 对等：18pt 圆形徽章，采用主题强调色系以区分收藏星标并适配 Liquid Glass / 高对比度。
@MainActor
final class PanelPinBadge: NSView {
  let pin = NSButton()
  private var pinned = false
  func configure(pinned: Bool) {
    let label = PanelLanguage.text(pinned ? "Unpin" : "Pin")
    pin.toolTip = label
    pin.setAccessibilityLabel(label)
    if self.pinned != pinned {
      self.pinned = pinned
      updatePin()
    }
  }
  var scale: CGFloat = 1 {
    didSet { if oldValue != scale { updatePin() } }
  }
  private func updatePin() {
    pin.image = pinned
      ? PanelSymbol.image("pin.fill", fallback: "pin", pointSize: 9.5 * scale, weight: .semibold)
      : PanelSymbol.image("pin", pointSize: 9.5 * scale, weight: .semibold)
    needsLayout = true
  }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    layer?.masksToBounds = false
    pin.imageScaling = .scaleNone
    pin.isBordered = false
    pin.imagePosition = .imageOnly
    pin.refusesFirstResponder = true
    addSubview(pin)
    updatePin()
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override var isFlipped: Bool { true }

  var pinColor: NSColor {
    if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
      return PanelStyle.text(self)
    }
    return pinned ? PanelStyle.accent(self) : .secondaryLabelColor
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsLayout = true
    needsDisplay = true
  }
  override func layout() {
    super.layout()
    guard let layer else { return }
    if #available(macOS 14.0, *) { clipsToBounds = false }
    layer.masksToBounds = false
    let dark = PanelStyle.dark(self)
    let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    let accent = PanelStyle.accent(self)
    layer.cornerRadius = bounds.height / 2
    layer.backgroundColor = contrast
      ? PanelStyle.control(self, hover: false).cgColor
      : (dark ? PanelStyle.rgb(0x0c0e12, 0.72) : PanelStyle.rgb(0xffffff, 0.88)).cgColor
    layer.borderWidth = scale
    layer.borderColor = contrast
      ? PanelStyle.text(self).withAlphaComponent(0.6).cgColor
      : accent.withAlphaComponent(dark ? 0.56 : 0.42).cgColor
    layer.shadowColor = NSColor.black.cgColor
    layer.shadowOpacity = contrast ? 0 : (dark ? 0.36 : 0.16)
    layer.shadowRadius = (dark ? 11 : 3.5) * scale
    layer.shadowOffset = NSSize(width: 0, height: -(dark ? 8 : 2) * scale)
    layer.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
    pin.frame = bounds
    pin.contentTintColor = pinColor
  }
}

@MainActor
final class PanelInfoBar: NSView {
  let label = NSTextField(labelWithString: "")
  var scale: CGFloat = 1
  override init(frame: NSRect) {
    super.init(frame: frame)
    label.font = .systemFont(ofSize: 10)
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func layout() {
    super.layout()
    label.frame = NSRect(
      x: 24 * scale, y: 5 * scale,
      width: max(0, bounds.width - 48 * scale), height: max(0, bounds.height - 10 * scale))
    label.textColor = PanelStyle.secondary(self)
  }
  override func draw(_ dirtyRect: NSRect) {
    (PanelStyle.dark(self) ? PanelStyle.rgb(0x161b22, 0.90) : PanelStyle.rgb(0xf5f7f6, 0.88))
      .setFill()
    bounds.fill()
  }
}

@MainActor
final class PanelEmptyState: NSView {
  enum Symbol: String {
    case history = "clipboard"
    case search = "magnifyingglass"
    case favorites = "star"
    case failure = "exclamationmark.triangle"

    func image(scale: CGFloat) -> NSImage? {
      PanelSymbol.image(rawValue, fallback: self == .history ? "tray" : nil,
        pointSize: 28 * scale, weight: .light, scale: .large)
    }
  }

  private let symbolView = NSImageView()
  private var displayedSymbol: Symbol?

  private let title = NSTextField(labelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let progress = NSProgressIndicator()
  private let actionButton = NSButton()
  private var action: (() -> Void)?
  var scale: CGFloat = 1 {
    didSet {
      if oldValue != scale {
        symbolView.image = displayedSymbol?.image(scale: scale)
        needsLayout = true
      }
    }
  }
  override init(frame: NSRect) {
    super.init(frame: frame)
    symbolView.imageScaling = .scaleNone
    symbolView.setAccessibilityElement(false)
    title.alignment = .center
    detail.alignment = .center
    progress.style = .spinning
    progress.controlSize = .small
    actionButton.bezelStyle = .rounded
    actionButton.target = self
    actionButton.action = #selector(activateAction)
    actionButton.isHidden = true
    for view in [symbolView, title, detail, progress, actionButton] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  func show(title: String, detail: String, symbol: Symbol = .history, loading: Bool = false,
    actionTitle: String? = nil,
    action: (() -> Void)? = nil) {
    isHidden = false
    self.action = action
    actionButton.title = actionTitle ?? ""
    actionButton.isHidden = actionTitle == nil
    setAccessibilityRole(actionTitle == nil ? .staticText : .group)
    self.title.stringValue = title
    self.detail.stringValue = detail
    if !loading && displayedSymbol != symbol {
      displayedSymbol = symbol
      symbolView.image = symbol.image(scale: scale)
    }
    symbolView.isHidden = loading
    progress.isHidden = !loading
    if loading { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    setAccessibilityLabel(title + ". " + detail)
    needsLayout = true
  }
  func hide() {
    isHidden = true
    action = nil
    progress.stopAnimation(nil)
  }
  @objc private func activateAction() { action?() }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, !actionButton.isHidden,
      actionButton.frame.contains(convert(point, from: superview)) else { return nil }
    return actionButton
  }
  override func layout() {
    super.layout()
    let center = bounds.midX
    let top = bounds.midY - 42 * scale
    let size = symbolView.image?.size ?? .zero
    symbolView.frame = NSRect(x: center - size.width / 2, y: top + 18 * scale - size.height / 2,
      width: size.width, height: size.height)
    progress.frame = NSRect(
      x: center - 10 * scale, y: top + 8 * scale, width: 20 * scale, height: 20 * scale)
    title.frame = NSRect(
      x: center - 180 * scale, y: top + 44 * scale, width: 360 * scale, height: 22 * scale)
    detail.frame = NSRect(
      x: center - 220 * scale, y: top + 70 * scale, width: 440 * scale, height: 34 * scale)
    let buttonWidth = actionButton.fittingSize.width
    actionButton.frame = NSRect(x: center - buttonWidth / 2, y: top + 104 * scale,
      width: buttonWidth, height: actionButton.fittingSize.height)
    title.font = .systemFont(ofSize: 14 * scale, weight: .semibold)
    detail.font = .systemFont(ofSize: 12 * scale)
    title.textColor = PanelStyle.text(self)
    detail.textColor = PanelStyle.secondary(self)
    symbolView.contentTintColor = PanelStyle.accent(self)
  }
  override var isFlipped: Bool { true }
}

// Official Lucide Icons (ISC License, https://lucide.dev):
// file-text, image, link-2, folder, palette.
enum PanelLucideIcon: String, Equatable, CaseIterable {
  case text = "file-text"
  case image = "image"
  case link = "link-2"
  case file = "folder"
  case color = "palette"

  private static let tutorialDefinitions: [(tabID: String, icon: PanelLucideIcon, legacyPrefixes: [String])] = [
    ("tutorial-filter-text", .text, ["📝"]),
    ("tutorial-filter-image", .image, ["🖼️", "🖼"]),
    ("tutorial-filter-link", .link, ["🔗"]),
    ("tutorial-filter-file", .file, ["📁"]),
    ("tutorial-filter-color", .color, ["🎨"]),
  ]

  static func resolve(tabID: String, name: String) -> (icon: PanelLucideIcon?, title: String) {
    // Preview IDs are separate from saved filter IDs during onboarding.
    if tabID.hasPrefix("tutorial-preview-"),
      let index = Int(tabID.dropFirst("tutorial-preview-".count)),
      tutorialDefinitions.indices.contains(index) {
      return (tutorialDefinitions[index].icon, name)
    }
    guard let definition = tutorialDefinitions.first(where: { $0.tabID == tabID }) else {
      return (nil, name)
    }
    if let legacy = definition.legacyPrefixes.first(where: { name.hasPrefix($0) }) {
      let stripped = String(name.dropFirst(legacy.count)).drop(while: \.isWhitespace)
      if !stripped.isEmpty {
        return (definition.icon, String(stripped))
      }
      return (nil, name)
    }
    if startsWithCustomEmoji(name) {
      return (nil, name)
    }
    return (definition.icon, name)
  }

  private static func startsWithCustomEmoji(_ value: String) -> Bool {
    guard let first = value.first else { return false }
    return first.unicodeScalars.contains { scalar in
      scalar.properties.isEmojiPresentation || scalar.value == 0xFE0F
    }
  }

  func image(pointSize: CGFloat = 15) -> NSImage {
    let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: true) { rect in
      self.draw(in: rect, color: .black)
      return true
    }
    image.isTemplate = true
    return image
  }

  func draw(in rect: NSRect, color: NSColor) {
    guard let ctx = NSGraphicsContext.current?.cgContext, rect.width > 0, rect.height > 0 else { return }
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.minY)
    ctx.scaleBy(x: rect.width / 24, y: rect.height / 24)
    ctx.setStrokeColor(color.cgColor)
    ctx.setFillColor(color.cgColor)
    ctx.setLineWidth(1.9)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let strokePath = CGMutablePath()
    var filledDots: [CGPoint] = []

    switch self {
    case .text:
      // file-text: document outline with folded corner and 3 text lines.
      strokePath.move(to: CGPoint(x: 15, y: 2))
      strokePath.addArc(tangent1End: CGPoint(x: 4, y: 2), tangent2End: CGPoint(x: 4, y: 22), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 4, y: 22), tangent2End: CGPoint(x: 20, y: 22), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 20, y: 22), tangent2End: CGPoint(x: 20, y: 7), radius: 2)
      strokePath.addLine(to: CGPoint(x: 20, y: 7))
      strokePath.closeSubpath()

      strokePath.move(to: CGPoint(x: 14, y: 2))
      strokePath.addArc(tangent1End: CGPoint(x: 14, y: 8), tangent2End: CGPoint(x: 20, y: 8), radius: 2)
      strokePath.addLine(to: CGPoint(x: 20, y: 8))

      strokePath.move(to: CGPoint(x: 10, y: 9))
      strokePath.addLine(to: CGPoint(x: 8, y: 9))
      strokePath.move(to: CGPoint(x: 16, y: 13))
      strokePath.addLine(to: CGPoint(x: 8, y: 13))
      strokePath.move(to: CGPoint(x: 16, y: 17))
      strokePath.addLine(to: CGPoint(x: 8, y: 17))

    case .image:
      // image: rounded frame, sun dot, and mountain horizon.
      strokePath.addPath(CGPath(
        roundedRect: CGRect(x: 3, y: 3, width: 18, height: 18),
        cornerWidth: 2, cornerHeight: 2, transform: nil))
      strokePath.addEllipse(in: CGRect(x: 7, y: 7, width: 4, height: 4))
      strokePath.move(to: CGPoint(x: 21, y: 15))
      strokePath.addArc(tangent1End: CGPoint(x: 16.5, y: 10.5), tangent2End: CGPoint(x: 6, y: 21), radius: 2)
      strokePath.addLine(to: CGPoint(x: 6, y: 21))

    case .link:
      // link-2: left and right semicircles joined by center bar.
      strokePath.move(to: CGPoint(x: 9, y: 17))
      strokePath.addLine(to: CGPoint(x: 7, y: 17))
      strokePath.addArc(center: CGPoint(x: 7, y: 12), radius: 5,
        startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
      strokePath.addLine(to: CGPoint(x: 9, y: 7))

      strokePath.move(to: CGPoint(x: 15, y: 7))
      strokePath.addLine(to: CGPoint(x: 17, y: 7))
      strokePath.addArc(center: CGPoint(x: 17, y: 12), radius: 5,
        startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
      strokePath.addLine(to: CGPoint(x: 15, y: 17))

      strokePath.move(to: CGPoint(x: 8, y: 12))
      strokePath.addLine(to: CGPoint(x: 16, y: 12))

    case .file:
      // folder: rounded folder outline with angled top tab.
      strokePath.move(to: CGPoint(x: 4, y: 20))
      strokePath.addArc(tangent1End: CGPoint(x: 22, y: 20), tangent2End: CGPoint(x: 22, y: 6), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 22, y: 6), tangent2End: CGPoint(x: 11.02, y: 6), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 11.02, y: 6), tangent2End: CGPoint(x: 9.0, y: 3), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 9.0, y: 3), tangent2End: CGPoint(x: 2, y: 3), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 2, y: 3), tangent2End: CGPoint(x: 2, y: 20), radius: 2)
      strokePath.addArc(tangent1End: CGPoint(x: 2, y: 20), tangent2End: CGPoint(x: 22, y: 20), radius: 2)
      strokePath.closeSubpath()

    case .color:
      // palette: organic contour plus 4 paint dots.
      strokePath.move(to: CGPoint(x: 12, y: 2))
      strokePath.addCurve(to: CGPoint(x: 2, y: 12), control1: CGPoint(x: 6.5, y: 2), control2: CGPoint(x: 2, y: 6.5))
      strokePath.addCurve(to: CGPoint(x: 12, y: 22), control1: CGPoint(x: 2, y: 17.5), control2: CGPoint(x: 6.5, y: 22))
      strokePath.addCurve(to: CGPoint(x: 13.648, y: 20.312),
        control1: CGPoint(x: 12.926, y: 22), control2: CGPoint(x: 13.648, y: 21.254))
      strokePath.addCurve(to: CGPoint(x: 13.211, y: 19.187),
        control1: CGPoint(x: 13.648, y: 19.875), control2: CGPoint(x: 13.468, y: 19.477))
      strokePath.addCurve(to: CGPoint(x: 12.773, y: 18.062),
        control1: CGPoint(x: 12.921, y: 18.898), control2: CGPoint(x: 12.773, y: 18.535))
      strokePath.addArc(center: CGPoint(x: 14.441, y: 18.062), radius: 1.668,
        startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
      strokePath.addLine(to: CGPoint(x: 16.437, y: 16.394))
      strokePath.addCurve(to: CGPoint(x: 21.992, y: 10.84),
        control1: CGPoint(x: 19.488, y: 16.394), control2: CGPoint(x: 21.992, y: 13.891))
      strokePath.addCurve(to: CGPoint(x: 12, y: 2),
        control1: CGPoint(x: 21.65, y: 6.464), control2: CGPoint(x: 17.356, y: 2))
      strokePath.closeSubpath()

      filledDots = [
        CGPoint(x: 13.5, y: 6.5),
        CGPoint(x: 17.5, y: 10.5),
        CGPoint(x: 8.5, y: 7.5),
        CGPoint(x: 6.5, y: 12.5),
      ]
    }

    ctx.addPath(strokePath)
    ctx.strokePath()

    for dot in filledDots {
      ctx.fillEllipse(in: CGRect(x: dot.x - 1.1, y: dot.y - 1.1, width: 2.2, height: 2.2))
    }
    ctx.restoreGState()
  }
}
