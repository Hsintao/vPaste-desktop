import AppKit

// One system glass surface for the panel. Cards and controls stay in contentView,
// the documented embedding point for NSGlassEffectView (not arbitrary subviews).
@MainActor
final class PanelBackdrop: NSView {
  let contentView: NSView
  private let tintContent: PanelBackdropContent
  private weak var effectView: NSView?
  private(set) var backgroundOpacity: CGFloat
  private(set) var materialName = "frosted-glass"

  static func tintAlpha(opacity: CGFloat, dark: Bool, onboarding: Bool) -> CGFloat {
    if onboarding { return dark ? 0.90 : 0.88 }
    let clamped = min(1, max(0, opacity))
    if dark {
      return min(0.98, max(0.04, clamped))
    }
    return min(0.96, max(0.04, clamped * 0.92))
  }

  init(scale: CGFloat, onboarding: Bool = false, backgroundOpacity: Double = 0.35) {
    let clamped = CGFloat(min(1, max(0, backgroundOpacity)))
    self.backgroundOpacity = clamped
    let content = PanelBackdropContent(onboarding: onboarding, backgroundOpacity: clamped)
    tintContent = content
    contentView = content
    super.init(frame: .zero)
    contentView.autoresizingMask = [.width, .height]
    let effect = makeEffect(scale: scale)
    effectView = effect
    effect.frame = bounds
    effect.autoresizingMask = [.width, .height]
    addSubview(effect)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setBackgroundOpacity(_ opacity: Double) {
    let clamped = CGFloat(min(1, max(0, opacity)))
    backgroundOpacity = clamped
    tintContent.backgroundOpacity = clamped
    #if VPASTE_LIQUID_GLASS_SDK
      if #available(macOS 26.0, *), let glass = effectView as? NSGlassEffectView {
        glass.style = clamped >= 0.75 ? .regular : .clear
      }
    #endif
    tintContent.needsDisplay = true
  }

  override func accessibilityChildren() -> [Any]? {
    // Navigation is above the window material and should be read before history.
    NSAccessibility.unignoredChildren(from: Array(subviews.reversed()))
  }

  private func makeEffect(scale: CGFloat) -> NSView {
    // The build flag checks the selected SDK as well as this runtime guard, so
    // development with pre-26 Xcode/SDKs retains the existing frosted fallback.
    #if VPASTE_LIQUID_GLASS_SDK
      if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView()
        glass.style = backgroundOpacity >= 0.75 ? .regular : .clear
        glass.cornerRadius = 18 * scale
        glass.contentView = contentView
        materialName = "liquid-glass (NSGlassEffectView)"
        return glass
      }
    #endif
    let glass = NSVisualEffectView()
    glass.material = .hudWindow
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.addSubview(contentView)
    return glass
  }
}

// Tint above the system glass, below cards and toolbar. Outside onboarding,
// keep the page more translucent than the toolbar while honoring the user's
// background opacity setting.
@MainActor
private final class PanelBackdropContent: NSView {
  private let onboarding: Bool
  var backgroundOpacity: CGFloat

  init(onboarding: Bool, backgroundOpacity: CGFloat) {
    self.onboarding = onboarding
    self.backgroundOpacity = backgroundOpacity
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let dark = PanelStyle.dark(self)
    let alpha = PanelBackdrop.tintAlpha(opacity: backgroundOpacity, dark: dark, onboarding: onboarding)
    let tint = dark ? PanelStyle.rgb(0x161b22, alpha) : PanelStyle.rgb(0xf2f5f2, alpha)
    tint.setFill()
    bounds.fill(using: .sourceOver)
  }
}
