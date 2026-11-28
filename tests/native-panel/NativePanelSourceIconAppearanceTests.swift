import XCTest
import AppKit

#if VPASTE_NATIVE_DEBUG
  extension PanelCardView {
    var sourceIconTestColor: NSColor? {
      var bytes = [UInt8](repeating: 0, count: 4)
      guard let image = sourceIconTestImage?.cgImage(forProposedRect: nil, context: nil, hints: nil),
        let context = CGContext(
          data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return nil }
      context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return NSColor(
        srgbRed: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255,
        blue: CGFloat(bytes[2]) / 255, alpha: CGFloat(bytes[3]) / 255)
    }
  }
#endif

@MainActor
final class NativePanelSourceIconAppearanceTests: XCTestCase {
  func testTemplateSelectsTheCurrentAppearanceWithoutReplacingLegacyIcons() {
    let template = "/cache/source-macos-appearance.png"
    XCTAssertEqual(PanelMedia.sourceIconPath(template, dark: false), "/cache/source-macos-light.png")
    XCTAssertEqual(PanelMedia.sourceIconPath(template, dark: true), "/cache/source-macos-dark.png")
    XCTAssertEqual(PanelMedia.sourceIconPath("/cache/source-macos.png", dark: true), "/cache/source-macos.png")
  }

  func testAppearanceChangeLoadsTheOtherSourceIcon() throws {
    let (directory, template) = try makeAppearanceIcons()
    defer { try? FileManager.default.removeItem(at: directory) }
    let card = try JSONDecoder().decode(PanelCard.self, from: Data("""
      {"hash":"appearance","itemType":"Text","text":"body","source":"Fixture",
       "sourceIcon":"\(template)","remote":false,"time":0,"color":"","favorite":false,
       "tags":[],"assetPath":"","animationPath":"","dimensions":"","mediaWidth":0,
       "mediaHeight":0,"displayTitle":"","displaySubtitle":"","displaySymbol":"",
       "fileFormat":"","isGif":false,"rich":[]}
      """.utf8))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 262),
      styleMask: [.borderless], backing: .buffered, defer: false)
    let view = PanelCardView(frame: window.contentView!.bounds)
    window.contentView!.addSubview(view)
    window.appearance = NSAppearance(named: .aqua)
    view.configure(card, placeholder: "", media: PanelMedia(), scale: 1, chinese: false,
      query: "", selected: false)
    view.refreshSourceIconForAppearance()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(view.sourceIconTestColor, .red)
    window.appearance = NSAppearance(named: .darkAqua)
    view.viewDidChangeEffectiveAppearance()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(view.sourceIconTestColor, .blue)
    XCTAssertEqual(view.sourceIconImageFrame, NSRect(x: 0, y: 0, width: 32, height: 32))
  }

  func testRapidAppearanceSwitchRetainsLatestSourceIcon() throws {
    let (directory, template) = try makeAppearanceIcons()
    defer { try? FileManager.default.removeItem(at: directory) }
    let card = try JSONDecoder().decode(PanelCard.self, from: Data("""
      {"hash":"rapid-appearance","itemType":"Text","text":"body","source":"Fixture",
       "sourceIcon":"\(template)","remote":false,"time":0,"color":"","favorite":false,
       "tags":[],"assetPath":"","animationPath":"","dimensions":"","mediaWidth":0,
       "mediaHeight":0,"displayTitle":"","displaySubtitle":"","displaySymbol":"",
       "fileFormat":"","isGif":false,"rich":[]}
      """.utf8))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 262),
      styleMask: [.borderless], backing: .buffered, defer: false)
    let view = PanelCardView(frame: window.contentView!.bounds)
    window.contentView!.addSubview(view)
    window.appearance = NSAppearance(named: .aqua)
    view.configure(card, placeholder: "", media: PanelMedia(), scale: 1, chinese: false,
      query: "", selected: false)
    window.appearance = NSAppearance(named: .darkAqua)
    view.viewDidChangeEffectiveAppearance()
    window.appearance = NSAppearance(named: .aqua)
    view.viewDidChangeEffectiveAppearance()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    XCTAssertEqual(view.sourceIconTestColor, .red)
  }

  func testTabEditorAndSourcePickerResolveAppearanceTemplateIcons() throws {
    _ = NSApplication.shared
    let (directory, template) = try makeAppearanceIcons()
    defer { try? FileManager.default.removeItem(at: directory) }
    let parent = NSWindow(contentRect: NSRect(x: 40, y: 80, width: 300, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false)
    parent.isReleasedWhenClosed = false
    parent.appearance = NSAppearance(named: .aqua)
    defer { parent.close() }
    let filter = PanelTabEditorData.Filter(itemType: "", appSources: ["Fixture"],
      favorite: "any", relativeAmount: "", relativeUnit: "day")
    let data = PanelTabEditorData(kind: .filter, name: "Apps", filter: filter,
      sources: [.init(source: "Fixture", icon_path: template)], emojis: nil, sourcesUnavailable: nil)
    let editor = PanelTabEditor(data: data, chinese: false, onSave: { _ in }, onCancel: {})
    editor.sourcePopover.animates = false
    defer { editor.close() }
    editor.show(parent: parent, anchor: NSPoint(x: 200, y: 400))
    let child = try XCTUnwrap(parent.childWindows?.first)
    func descendants(_ root: NSView) -> [NSView] {
      [root] + root.subviews.flatMap(descendants)
    }
    func iconImages(_ button: NSButton) -> [NSImage] {
      button.subviews.compactMap { $0 as? PanelSourceIconLabel }
        .flatMap { $0.arrangedSubviews.compactMap { ($0 as? NSImageView)?.image } }
    }
    let trigger = try XCTUnwrap(descendants(try XCTUnwrap(child.contentView)).compactMap { $0 as? NSButton }
      .first { $0.accessibilityLabel() == "Source app" })
    trigger.performClick(nil)
    let pickerView = try XCTUnwrap(editor.sourcePopover.contentViewController).view
    let row = try XCTUnwrap(descendants(pickerView).compactMap { $0 as? NSButton }
      .first { $0.accessibilityLabel() == "Fixture" })
    let deadline = Date().addingTimeInterval(2)
    while (iconImages(trigger).isEmpty || iconImages(row).isEmpty) && Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    XCTAssertEqual(iconImages(trigger).count, 1)
    XCTAssertEqual(iconImages(row).count, 1)
    XCTAssertEqual(sampleColor(of: iconImages(trigger).first), .red)
    XCTAssertEqual(sampleColor(of: iconImages(row).first), .red)

    child.appearance = NSAppearance(named: .darkAqua)
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(sampleColor(of: iconImages(trigger).first), .blue)
    XCTAssertEqual(sampleColor(of: iconImages(row).first), .blue)
    let rowLabel = row.subviews.compactMap { $0 as? PanelSourceIconLabel }
      .flatMap { $0.arrangedSubviews.compactMap { $0 as? NSTextField } }.first
    XCTAssertEqual(rowLabel?.stringValue, "Fixture")
  }

  private func sampleColor(of image: NSImage?) -> NSColor? {
    var bytes = [UInt8](repeating: 0, count: 4)
    guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let context = CGContext(
        data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return NSColor(
      srgbRed: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255,
      blue: CGFloat(bytes[2]) / 255, alpha: CGFloat(bytes[3]) / 255)
  }

  private func makeAppearanceIcons() throws -> (URL, String) {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("vpaste-source-icon-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var template = ""
    for (suffix, color) in [("light", NSColor.red), ("dark", NSColor.blue)] {
      let image = NSImage(size: NSSize(width: 16, height: 16))
      image.lockFocus()
      color.setFill()
      NSRect(x: 0, y: 0, width: 16, height: 16).fill()
      image.unlockFocus()
      let path = directory.appendingPathComponent("vpaste-source-icon-test-macos-\(suffix).png").path
      try NSBitmapImageRep(data: image.tiffRepresentation!)!
        .representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
      template = path.replacingOccurrences(of: "-macos-\(suffix).png", with: "-macos-appearance.png")
    }
    return (directory, template)
  }
}
