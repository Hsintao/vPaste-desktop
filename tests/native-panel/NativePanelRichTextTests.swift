import AppKit
import XCTest

@MainActor
final class NativePanelRichTextTests: XCTestCase {
  private func makePlainTextCard(_ text: String = "Plain body text", hash: String = "plain-test") -> PanelCard {
    PanelCard(
      hash: hash, itemType: "Text", text: text, source: "Antigravity",
      sourceIcon: "", remote: false, time: 0, color: "", favorite: false, tags: [], assetPath: "",
      animationPath: "", dimensions: "", mediaWidth: 0, mediaHeight: 0, displayTitle: "",
      displaySubtitle: "", displaySymbol: "", fileFormat: "", isGif: false,
      rich: [])
  }

  private func makeRichCard(_ runs: [PanelRun], hash: String = "rich-test") -> PanelCard {
    PanelCard(
      hash: hash, itemType: "Text", text: runs.map(\.text).joined(), source: "Antigravity",
      sourceIcon: "", remote: false, time: 0, color: "", favorite: false, tags: [], assetPath: "",
      animationPath: "", dimensions: "", mediaWidth: 0, mediaHeight: 0, displayTitle: "",
      displaySubtitle: "", displaySymbol: "", fileFormat: "", isGif: false,
      rich: [PanelBlock(runs: runs, rows: [])])
  }

  private func makeRun(
    _ text: String, color: String = "", background: String = "", mono: Bool = false
  ) -> PanelRun {
    PanelRun(
      text: text, bold: false, italic: false, underline: false, mono: mono,
      color: color, background: background, size: 13, image: "")
  }

  private func descendants(of root: NSView) -> [NSView] {
    root.subviews + root.subviews.flatMap(descendants(of:))
  }

  private func renderCard(
    _ runs: [PanelRun], darkAppearance: Bool
  ) throws -> (PanelCardView, NSScrollView, NSTextView) {
    _ = NSApplication.shared
    let view = PanelCardView(frame: NSRect(x: 0, y: 0, width: 260, height: 262))
    view.appearance = NSAppearance(named: darkAppearance ? .darkAqua : .aqua)
    view.configure(
      makeRichCard(runs), placeholder: "", media: PanelMedia(), scale: 1, chinese: true,
      query: "", selected: false)
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    let scroll = try XCTUnwrap(descendants(of: view).first { $0 is NSScrollView } as? NSScrollView)
    let textView = try XCTUnwrap(scroll.documentView as? NSTextView)
    return (view, scroll, textView)
  }

  private func color(of textView: NSTextView, _ key: NSAttributedString.Key, at index: Int = 0) throws -> NSColor? {
    try textView.textStorage?.attribute(key, at: index, effectiveRange: nil) as? NSColor
  }

  private func luminance(of textView: NSTextView, _ key: NSAttributedString.Key, at index: Int = 0) throws -> CGFloat {
    PanelStyle.luminance(try XCTUnwrap(color(of: textView, key, at: index)))
  }

  private func assertCanvas(_ scroll: NSScrollView, dark: Bool) throws {
    let actual = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(scroll.layer?.backgroundColor))?.usingColorSpace(.sRGB))
    let expected = try XCTUnwrap(PanelStyle.previewCanvas(dark).usingColorSpace(.sRGB))
    XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.001)
    XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.001)
    XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.001)
    XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.001)
  }

  private func composite(_ overlay: NSColor, over background: NSColor) -> NSColor {
    let overlay = overlay.usingColorSpace(.sRGB)!
    let background = background.usingColorSpace(.sRGB)!
    let alpha = overlay.alphaComponent
    return NSColor(
      srgbRed: overlay.redComponent * alpha + background.redComponent * (1 - alpha),
      green: overlay.greenComponent * alpha + background.greenComponent * (1 - alpha),
      blue: overlay.blueComponent * alpha + background.blueComponent * (1 - alpha), alpha: 1)
  }

  private func assertReadableText(
    _ textView: NSTextView, dark: Bool, at index: Int = 0,
    file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let foreground = try XCTUnwrap(color(of: textView, .foregroundColor, at: index)?.usingColorSpace(.sRGB))
    let viewport = PanelStyle.effectiveRichCanvas(dark)
    let background =
      try color(of: textView, .backgroundColor, at: index)
      .map { PanelStyle.composite($0, over: viewport) }
      ?? viewport
    let foregroundLuminance = PanelStyle.luminance(foreground)
    let backgroundLuminance = PanelStyle.luminance(background)
    let contrast = (max(foregroundLuminance, backgroundLuminance) + 0.05)
      / (min(foregroundLuminance, backgroundLuminance) + 0.05)
    XCTAssertGreaterThanOrEqual(contrast, 4.5, file: file, line: line)
  }

  func testCopiedBlackTextUsesFixedDarkViewportAndLightInkInDarkMode() throws {
    let (view, scroll, textView) = try renderCard(
      [makeRun("81.70.236.116", color: "#111111")], darkAppearance: true)
    defer { view.releaseContent() }

    try assertCanvas(scroll, dark: true)
    XCTAssertGreaterThan(try luminance(of: textView, .foregroundColor), 0.7)
    try assertReadableText(textView, dark: true)
  }

  func testCopiedLightTextUsesFixedLightViewportAndDarkInkInLightMode() throws {
    let (view, scroll, textView) = try renderCard(
      [makeRun("81.70.236.116", color: "#eeeeee")], darkAppearance: false)
    defer { view.releaseContent() }

    try assertCanvas(scroll, dark: false)
    XCTAssertLessThan(try luminance(of: textView, .foregroundColor), 0.2)
    try assertReadableText(textView, dark: false)
  }

  func testCopiedColorsAndTransparentBackgroundNeverVoteOnViewportColor() throws {
    let (view, scroll, textView) = try renderCard(
      [
        makeRun("Black ", color: "#111111", background: "rgba(0, 0, 0, 0)"),
        makeRun("White", color: "#ffffff"),
      ], darkAppearance: true)
    defer { view.releaseContent() }

    try assertCanvas(scroll, dark: true)
    try assertReadableText(textView, dark: true)
    try assertReadableText(textView, dark: true, at: 6)
    XCTAssertNil(try color(of: textView, .backgroundColor))
  }

  func testExplicitBackgroundIsRetainedAndChoosesContrastingInk() throws {
    let (view, scroll, textView) = try renderCard(
      [
        makeRun("Dark ", color: "#111111", background: "#f8fafc"),
        makeRun("Light", color: "#eeeeee", background: "#1e1e1e"),
      ], darkAppearance: true)
    defer { view.releaseContent() }

    try assertCanvas(scroll, dark: true)
    XCTAssertLessThan(try luminance(of: textView, .foregroundColor), 0.2)
    XCTAssertGreaterThan(try luminance(of: textView, .foregroundColor, at: 5), 0.7)
    XCTAssertGreaterThan(try luminance(of: textView, .backgroundColor), 0.7)
    XCTAssertLessThan(try luminance(of: textView, .backgroundColor, at: 5), 0.2)
    try assertReadableText(textView, dark: true)
    try assertReadableText(textView, dark: true, at: 5)
  }

  func testViewportAndInkFollowAppearanceWithoutChangingHeaderTint() throws {
    let (view, scroll, textView) = try renderCard(
      [makeRun("81.70.236.116", color: "#111111")], darkAppearance: true)
    defer { view.releaseContent() }
    let expectedTint = PanelStyle.headerContrast(PanelStyle.categoryCardColor(.text))

    XCTAssertEqual(view.headerTintColor, expectedTint)
    try assertCanvas(scroll, dark: true)
    XCTAssertGreaterThan(try luminance(of: textView, .foregroundColor), 0.7)

    view.appearance = NSAppearance(named: .aqua)
    view.viewDidChangeEffectiveAppearance()
    XCTAssertEqual(view.headerTintColor, expectedTint)
    try assertCanvas(scroll, dark: false)
    XCTAssertLessThan(try luminance(of: textView, .foregroundColor), 0.2)
    try assertReadableText(textView, dark: false)
  }

  func testPlainTextCardHasNoRichViewportBorderOrOverlay() throws {
    _ = NSApplication.shared
    let media = PanelMedia()
    let view = PanelCardView(frame: NSRect(x: 0, y: 0, width: 260, height: 262))
    defer { view.releaseContent() }
    for dark in [false, true] {
      view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      view.configure(
        makePlainTextCard(), placeholder: "", media: media, scale: 1, chinese: true,
        query: "", selected: false)
      view.layoutSubtreeIfNeeded()
      let scroll = try XCTUnwrap(descendants(of: view).first { $0 is NSScrollView } as? NSScrollView)
      XCTAssertEqual(scroll.layer?.borderWidth, 0)
      XCTAssertEqual(scroll.layer?.backgroundColor?.alpha ?? 0, 0, accuracy: 0.001)
      view.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
      view.viewDidChangeEffectiveAppearance()
      XCTAssertEqual(scroll.layer?.borderWidth, 0)
      XCTAssertEqual(scroll.layer?.backgroundColor?.alpha ?? 0, 0, accuracy: 0.001)
    }

    view.configure(
      makeRichCard([makeRun("Rich text")]), placeholder: "", media: media, scale: 1, chinese: true,
      query: "", selected: false)
    let scroll = try XCTUnwrap(descendants(of: view).first { $0 is NSScrollView } as? NSScrollView)
    XCTAssertEqual(scroll.layer?.borderWidth, 1)

    view.configure(
      makePlainTextCard(hash: "plain-after-rich"), placeholder: "", media: media, scale: 1,
      chinese: true, query: "", selected: false)
    XCTAssertEqual(scroll.layer?.borderWidth, 0)
    XCTAssertEqual(scroll.layer?.backgroundColor?.alpha ?? 0, 0, accuracy: 0.001)
  }

  func testSemiTransparentDarkHighlightOnLightCardKeepsDarkInk() throws {
    let (view, _, textView) = try renderCard(
      [makeRun("inline code", color: "", background: "rgba(0, 0, 0, 0.06)", mono: true)],
      darkAppearance: false)
    defer { view.releaseContent() }

    XCTAssertLessThan(try luminance(of: textView, .foregroundColor), 0.2)
    try assertReadableText(textView, dark: false)
  }

  func testSemiTransparentLightHighlightOnDarkCardKeepsLightInk() throws {
    let (view, _, textView) = try renderCard(
      [makeRun("inline code", color: "", background: "rgba(255, 255, 255, 0.08)", mono: true)],
      darkAppearance: true)
    defer { view.releaseContent() }

    XCTAssertGreaterThan(try luminance(of: textView, .foregroundColor), 0.7)
    try assertReadableText(textView, dark: true)
  }

  func testViewportRetainsCardSurfaceThroughThemeOverlay() throws {
    for dark in [false, true] {
      let (view, scroll, _) = try renderCard(
        [makeRun("81.70.236.116", color: dark ? "#eeeeee" : "#111111")],
        darkAppearance: dark)
      defer { view.releaseContent() }
      let overlay = try XCTUnwrap(
        NSColor(cgColor: try XCTUnwrap(scroll.layer?.backgroundColor))?.usingColorSpace(.sRGB))

      XCTAssertLessThan(overlay.alphaComponent, 0.5, "The viewport must not replace the card surface")
      let original = PanelStyle.cardSurface(dark)
      let composited = composite(overlay, over: original)
      let foreground = PanelStyle.luminance(PanelStyle.rgb(dark ? 0xf2f3f5 : 0x222222))
      let background = PanelStyle.luminance(composited)
      let contrast = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
      XCTAssertGreaterThanOrEqual(contrast, 4.5)
      XCTAssertNotEqual(composited, PanelStyle.previewCanvas(dark))
    }
  }

  func testPanelColorParsesModernSyntaxAndRejectsTransparent() throws {
    XCTAssertNil(panelColor("transparent"))
    let semi = try XCTUnwrap(panelColor("rgba(0, 0, 0, 50%)")?.usingColorSpace(.sRGB))
    XCTAssertEqual(semi.alphaComponent, 0.5, accuracy: 0.01)
    let hex8 = try XCTUnwrap(panelColor("#1e1e1e80")?.usingColorSpace(.sRGB))
    XCTAssertEqual(hex8.alphaComponent, 128.0 / 255.0, accuracy: 0.01)
    let hsl = try XCTUnwrap(panelColor("hsl(0, 0%, 100%)")?.usingColorSpace(.sRGB))
    XCTAssertGreaterThan(PanelStyle.luminance(hsl), 0.99)
  }
}
