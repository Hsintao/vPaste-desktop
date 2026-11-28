import AppKit
import QuartzCore
import XCTest

// Compile alongside the native-panel sources. These cases do not use a WebView
// or the user's clipboard/database. Window focus requires a foreground XCTest host.
@MainActor
final class NativePanelWindowBehaviorTests: XCTestCase {
  func testCardDragUsesClosedHandOnlyAfterThresholdAndRestoresOnRelease() throws {
    _ = NSApplication.shared
    let view = PanelCardView(frame: NSRect(x: 0, y: 0, width: 220, height: 230))
    let card = PanelCard(hash: "cursor", itemType: "Text", text: "Drag fixture", source: "",
      sourceIcon: "", remote: false, time: 0, color: "", favorite: false, tags: [], assetPath: "",
      animationPath: "", dimensions: "", mediaWidth: 0, mediaHeight: 0, displayTitle: "",
      displaySubtitle: "", displaySymbol: "", fileFormat: "", isGif: false, rich: [])
    view.configure(card, placeholder: "", media: PanelMedia(), scale: 1, chinese: false,
      query: "", selected: false)
    var prepared = 0
    var activated = 0
    view.prepareDrag = { _ in prepared += 1 } // Hold preparation; never touches the pasteboard.
    view.activate = { activated += 1 }
    defer { view.releaseContent(); NSCursor.arrow.set() }
    func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
      try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 20),
        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
        clickCount: 1, pressure: 1))
    }
    NSCursor.openHand.set()
    view.mouseDown(with: try mouse(.leftMouseDown, x: 20))
    view.mouseDragged(with: try mouse(.leftMouseDragged, x: 22))
    XCTAssertEqual(prepared, 0)
    XCTAssertTrue(NSCursor.current === NSCursor.openHand)
    view.mouseDragged(with: try mouse(.leftMouseDragged, x: 30))
    XCTAssertEqual(prepared, 1)
    XCTAssertTrue(NSCursor.current === NSCursor.closedHand)
    view.mouseUp(with: try mouse(.leftMouseUp, x: 30))
    XCTAssertTrue(NSCursor.current === NSCursor.openHand)
    XCTAssertEqual(activated, 0, "A drag must not also trigger the paste click")
  }

  func testCardHoverDoesNotAutoScrollTextWhilePreservingHoverCallbacks() throws {
    _ = NSApplication.shared
    let richLines = (1...24).map { "Line \($0) Antigravity Tools.app" }.joined(separator: "\n")
    let richCard = PanelCard(
      hash: "hover-rich", itemType: "Text", text: richLines, source: "Antigravity",
      sourceIcon: "", remote: false, time: 0, color: "", favorite: false, tags: [], assetPath: "",
      animationPath: "", dimensions: "", mediaWidth: 0, mediaHeight: 0, displayTitle: "",
      displaySubtitle: "", displaySymbol: "", fileFormat: "", isGif: false,
      rich: [
        PanelBlock(
          runs: [
            PanelRun(
              text: richLines, bold: false, italic: false, underline: false, mono: true,
              color: "", background: "", size: 13, image: "")
          ],
          rows: [])
      ])
    let plainCard = PanelCard(
      hash: "hover-plain", itemType: "Text", text: richLines, source: "Notes",
      sourceIcon: "", remote: false, time: 0, color: "", favorite: false, tags: [], assetPath: "",
      animationPath: "", dimensions: "", mediaWidth: 0, mediaHeight: 0, displayTitle: "",
      displaySubtitle: "", displaySymbol: "", fileFormat: "", isGif: false, rich: [])

    let enter = try XCTUnwrap(NSEvent.enterExitEvent(
      with: .mouseEntered, location: NSPoint(x: 40, y: 80), modifierFlags: [], timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 1, trackingNumber: 1, userData: nil))
    let exit = try XCTUnwrap(NSEvent.enterExitEvent(
      with: .mouseExited, location: NSPoint(x: 40, y: 80), modifierFlags: [], timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 2, trackingNumber: 1, userData: nil))

    for card in [richCard, plainCard] {
      let view = PanelCardView(frame: NSRect(x: 0, y: 0, width: 220, height: 230))
      view.configure(card, placeholder: "", media: PanelMedia(), scale: 1, chinese: false,
        query: "", selected: false)
      view.needsLayout = true
      view.layoutSubtreeIfNeeded()
      defer { view.releaseContent() }

      let textScroll = try XCTUnwrap(descendants(of: view).first { $0 is NSScrollView } as? NSScrollView)
      var entered = 0
      var left = 0
      view.hoverEntered = { entered += 1 }
      view.hoverLeft = { left += 1 }

      view.mouseEntered(with: enter)
      RunLoop.main.run(until: Date().addingTimeInterval(0.2))

      XCTAssertEqual(entered, 1, "Hovering a card must still notify hoverEntered")
      XCTAssertEqual(textScroll.contentView.bounds.origin.y, 0, accuracy: 0.01,
        "Hovering overflowing text must not auto-scroll the card viewport")

      view.mouseExited(with: exit)
      XCTAssertEqual(left, 1, "Leaving a card must still notify hoverLeft")
      XCTAssertEqual(textScroll.contentView.bounds.origin.y, 0, accuracy: 0.01)

      view.queueSelectionMode = true
      view.mouseEntered(with: enter)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      XCTAssertEqual(entered, 1, "Queue selection mode must still suppress hoverEntered")
      XCTAssertEqual(textScroll.contentView.bounds.origin.y, 0, accuracy: 0.01)
    }
  }

  func testFilterEntryMotionUsesWebViewSpringAndStagger() throws {
    try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    let view = PanelCardView(frame: NSRect(x: 0, y: 0, width: 220, height: 230))
    view.configure(nil, placeholder: "Loading…", media: PanelMedia(), scale: 1,
      chinese: false, query: "", selected: false)
    defer { view.releaseContent() }
    let start = CACurrentMediaTime()
    view.playFilterEntry(sequence: 1, hash: "entry", index: 13)
    let slide = try XCTUnwrap(
      view.layer?.animation(forKey: "filterEntry.slide") as? CASpringAnimation)
    let fade = try XCTUnwrap(
      view.layer?.animation(forKey: "filterEntry.fade") as? CABasicAnimation)
    XCTAssertEqual(slide.fromValue as? CGFloat, 16)
    XCTAssertEqual(slide.toValue as? CGFloat, 0)
    XCTAssertEqual(slide.mass, 1)
    XCTAssertEqual(slide.stiffness, 220)
    XCTAssertEqual(slide.damping, 28)
    XCTAssertEqual(slide.beginTime - start, 0.018, accuracy: 0.002)
    XCTAssertEqual(fade.duration, 0.18, accuracy: 0.001)
    XCTAssertEqual(fade.fromValue as? CGFloat, 0)
    XCTAssertEqual(fade.toValue as? CGFloat, 1)

    let begin = slide.beginTime
    view.playFilterEntry(sequence: 1, hash: "entry", index: 13)
    XCTAssertEqual(
      (view.layer?.animation(forKey: "filterEntry.slide") as? CASpringAnimation)?.beginTime,
      begin, "The same card must not restart its entry")
  }

  func testDragPreviewIsTheWholeCardScaledToSixtyPercent() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false)
    let view = PanelCardView(frame: NSRect(x: 60, y: 30, width: 220, height: 230))
    window.contentView?.addSubview(view)
    view.configure(nil, placeholder: "Loading…", media: PanelMedia(), scale: 1,
      chinese: false, query: "", selected: true)
    view.layoutSubtreeIfNeeded()
    let preview = try XCTUnwrap(view.dragPreviewImage())
    XCTAssertEqual(preview.size.width, 132, accuracy: 0.01)
    XCTAssertEqual(preview.size.height, 138, accuracy: 0.01)
    window.orderOut(nil)
  }

  func testCardSurfaceUsesSoftGreyLightCanvasAndPreservesDarkCanvas() throws {
    let light = try XCTUnwrap(PanelStyle.cardSurface(false).usingColorSpace(.sRGB))
    XCTAssertEqual(light.redComponent, 211.0 / 255.0, accuracy: 0.001)
    XCTAssertEqual(light.greenComponent, 212.0 / 255.0, accuracy: 0.001)
    XCTAssertEqual(light.blueComponent, 211.0 / 255.0, accuracy: 0.001)
    XCTAssertEqual(light.alphaComponent, 1, accuracy: 0.001)
    let dark = PanelStyle.cardSurface(true)
    XCTAssertGreaterThanOrEqual(dark.alphaComponent, 0.99)
  }

  func testVerticalWheelWithHorizontalNoiseBrowsesTheRow() {
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 100, maximum: 500, deltaX: -0.4, deltaY: -20, precise: true),
      120)
  }

  func testHorizontalTrackpadAndMouseWheelKeepTheirDirectionAndUnits() {
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 100, maximum: 500, deltaX: -30, deltaY: -2, precise: true),
      130)
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 100, maximum: 500, deltaX: 0, deltaY: -3, precise: false),
      136)
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 100, maximum: 500, deltaX: 0, deltaY: 3, precise: false),
      64)
  }

  func testWheelStopsAtBothEdgesAndShortContentStaysAtZero() {
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 5, maximum: 500, deltaX: 0, deltaY: 20, precise: true), 0)
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 490, maximum: 500, deltaX: -20, deltaY: 0, precise: true),
      500)
    XCTAssertEqual(
      PanelScroll.targetOffset(current: 0, maximum: 0, deltaX: 0, deltaY: -20, precise: true), 0)
  }

  func testPanelHasNoScrollbarsButRetainsItsScrollDocument() {
    let scroll = PanelScroll(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    let document = PanelList(frame: NSRect(x: 0, y: 0, width: 2000, height: 200))
    document.collectionViewLayout = PanelListLayout()
    scroll.documentView = document
    // Collection layout can request a scroller again after attachment.
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    XCTAssertFalse(scroll.hasHorizontalScroller)
    XCTAssertFalse(scroll.hasVerticalScroller)
    XCTAssertTrue(scroll.documentView === document)
  }

  func testCardContentKeepsWebViewCornersWithoutClippingItsOutlineOrShadow() throws {
    _ = NSApplication.shared
    for scale: CGFloat in [0.8, 0.9, 1] {
      let card = PanelCardView(frame: NSRect(x: 0, y: 0, width: 220 * scale, height: 230 * scale))
      card.configure(nil, placeholder: "Loading", media: PanelMedia(), scale: scale,
        chinese: false, query: "", selected: true)
      card.needsLayout = true
      card.layoutSubtreeIfNeeded()
      XCTAssertFalse(card.layer?.masksToBounds ?? true, "The outer outline and shadow must remain visible")
      XCTAssertNotNil(card.layer?.shadowPath)
      let queueBadge = try XCTUnwrap(card.subviews.first { $0 is NSImageView })
      XCTAssertTrue(queueBadge.isHidden)
      card.queueSelectionMode = true
      XCTAssertFalse(queueBadge.isHidden)
      XCTAssertTrue(card.bounds.contains(queueBadge.frame))

      let content = descendants(of: card).filter {
        ($0 is NSImageView && $0 !== queueBadge) || $0 is NSTextField
      }
      XCTAssertFalse(content.isEmpty)
      for view in content {
        var ancestor = view.superview
        var clippedAtCardBounds = false
        while let parent = ancestor, parent !== card {
          if parent.frame == card.bounds, parent.layer?.masksToBounds == true,
            parent.layer?.cornerRadius == 14 * scale, parent.isFlipped == card.isFlipped {
            clippedAtCardBounds = true
            break
          }
          ancestor = parent.superview
        }
        XCTAssertTrue(clippedAtCardBounds, "Images and labels must share the card's rounded clipping")
      }
      card.releaseContent()
    }
  }

  private func descendants(of view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
  }

  func testDockedWindowRetainsExactFrameAndCannotBeMoved() {
    _ = NSApplication.shared
    let frame = NSRect(x: -1932, y: -900, width: 1944, height: 272)
    let panel = NativeHistoryPanel(dockedFrame: frame)
    defer { panel.close() }
    XCTAssertEqual(panel.frame, frame)
    XCTAssertEqual(panel.constrainFrameRect(frame, to: NSScreen.main), frame)
    XCTAssertFalse(panel.isMovable)
    XCTAssertFalse(panel.isMovableByWindowBackground)
    XCTAssertFalse(panel.styleMask.contains(.titled))
    XCTAssertTrue(panel.canBecomeKey)
  }

  func testDockedWindowIsNonActivatingFullscreenOverlay() {
    _ = NSApplication.shared
    let panel = NativeHistoryPanel(dockedFrame: NSRect(x: 0, y: 0, width: 1200, height: 302))
    defer { panel.close() }
    XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    XCTAssertTrue(panel.isFloatingPanel)
    XCTAssertFalse(panel.becomesKeyOnlyIfNeeded)
    XCTAssertFalse(panel.hidesOnDeactivate)
    XCTAssertEqual(panel.level, NSWindow.Level(rawValue: 103))
    XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
    XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    XCTAssertTrue(panel.collectionBehavior.contains(.ignoresCycle))
  }

  func testToolbarHostingViewAcceptsFirstMouseForInactiveAppClicks() {
    _ = NSApplication.shared
    if #available(macOS 12.0, *) {
      let host = PanelSwiftUIToolbarHost(scale: 1, chinese: false, search: NSSearchField(), developerTools: false)
      XCTAssertTrue(host.acceptsFirstMouse(for: nil))
    }
  }

  func testNonActivatingPanelForwardsStandardTextEditingShortcuts() throws {
    _ = NSApplication.shared
    let panel = NativeHistoryPanel(dockedFrame: NSRect(x: 0, y: 0, width: 800, height: 302))
    defer { panel.close() }
    let field = NSSearchField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
    field.stringValue = "hello world"
    panel.contentView?.addSubview(field)
    panel.makeFirstResponder(field)
    let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
    editor.selectedRange = NSRange(location: 0, length: 0)
    let selectAll = try XCTUnwrap(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.command],
      timestamp: 0, windowNumber: panel.windowNumber, context: nil,
      characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0
    ))
    XCTAssertTrue(panel.performKeyEquivalent(with: selectAll))
    XCTAssertEqual(editor.selectedRange.length, 11)
  }

  func testSizePreviewCannotTakeKeyboardOrMainWindowFocus() {
    _ = NSApplication.shared
    let panel = NativeHistoryPanel(dockedFrame: NSRect(x: -12, y: 0, width: 1944, height: 302))
    defer { panel.close() }
    panel.sizePreview = true
    XCTAssertFalse(panel.canBecomeKey)
    XCTAssertFalse(panel.canBecomeMain)
    XCTAssertFalse(panel.isMovable)
  }

  func testPreviewCanKeepKeyboardFocusWhileNativePanelRetainsMainAppearance() throws {
    try XCTSkipUnless(NSApplication.shared.isActive, "Window focus needs a foreground XCTest host")
    let panel = NativeHistoryPanel(dockedFrame: NSRect(x: 0, y: 0, width: 800, height: 302))
    let preview = NSWindow(contentRect: NSRect(x: 100, y: 320, width: 400, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false)
    preview.isReleasedWhenClosed = false
    defer { preview.close(); panel.close() }
    panel.makeKeyAndOrderFront(nil)
    panel.makeMain()
    preview.makeKeyAndOrderFront(nil)
    preview.makeMain()
    XCTAssertTrue(preview.isKeyWindow)
    XCTAssertFalse(panel.isMainWindow)
    let panelFrame = panel.frame
    let panelAlpha = panel.alphaValue

    panel.retainMainAppearanceForPreview()

    XCTAssertTrue(panel.isMainWindow, "The glass must retain the main-window appearance")
    XCTAssertTrue(preview.isKeyWindow, "The preview must still receive typing and shortcuts")
    XCTAssertTrue(NSApp.keyWindow === preview)
    XCTAssertEqual(panel.alphaValue, panelAlpha)
    XCTAssertEqual(panel.frame, panelFrame)
    XCTAssertFalse(panel.isMovable)

    preview.makeMain()
    panel.orderOut(nil)
    panel.retainMainAppearanceForPreview()
    XCTAssertTrue(preview.isMainWindow, "A hidden native panel must not retake the main role")
    panel.sizePreview = true
    panel.orderFrontRegardless()
    panel.retainMainAppearanceForPreview()
    XCTAssertTrue(preview.isMainWindow, "Settings size previews must remain noninteractive")
  }

  func testLiquidGlassKeepsActiveAppearanceAfterResigningKeyAndMain() throws {
    #if VPASTE_LIQUID_GLASS_SDK
      guard #available(macOS 26.0, *) else { return }
      _ = NSApplication.shared
      let panel = NativeHistoryPanel(dockedFrame: NSRect(x: 0, y: 0, width: 800, height: 302))
      panel.contentView = PanelBackdrop(scale: 1)
      defer { panel.close() }
      let selector = NSSelectorFromString("_hasMainAppearance")
      let method = try XCTUnwrap(class_getInstanceMethod(NSWindow.self, selector))
      typealias Appearance = @convention(c) (AnyObject, Selector) -> Bool
      let appearance = unsafeBitCast(method_getImplementation(method), to: Appearance.self)
      panel.makeKeyAndOrderFront(nil)
      panel.makeMain()
      let frame = panel.frame
      let alpha = panel.alphaValue

      // Paste and outside clicks can transfer focus before the 200 ms exit ends.
      panel.resignKey()
      panel.resignMain()
      XCTAssertFalse(panel.isKeyWindow)
      XCTAssertFalse(panel.isMainWindow)
      XCTAssertTrue(appearance(panel, selector), "Glass must remain active during the closing slide")
      XCTAssertEqual(panel.frame, frame)
      XCTAssertEqual(panel.alphaValue, alpha)

      panel.sizePreview = true
      XCTAssertFalse(appearance(panel, selector), "Settings size previews must keep their existing appearance")
      panel.orderOut(nil)
      XCTAssertFalse(panel.isVisible)
    #endif
  }

  func testReducedMotionUpdatesContentWithoutMovingTheHost() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 1944, height: 302))
    let surface = NSView(frame: root.bounds)
    surface.wantsLayer = true
    root.addSubview(surface)
    PanelSlide.prepare(surface, hidden: true)
    XCTAssertEqual(surface.frame.origin.y, -302)
    var completed = false
    PanelSlide.animate(surface, show: true, duration: 0.15, curve: [0.2, 0.8, 0.2, 1], reduced: true) {
      completed = true
    }
    XCTAssertTrue(completed)
    XCTAssertEqual(surface.frame, root.bounds)
    XCTAssertNil(surface.layer?.animation(forKey: "position"))
    PanelSlide.animate(surface, show: false, duration: 0.2, curve: [0.42, 0, 0.58, 1], reduced: true) {}
    XCTAssertEqual(surface.frame.origin.y, -302)
    XCTAssertEqual(root.frame.origin, .zero)
  }

  func testNormalSlideAnimatesOnlyTheContentPosition() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 1944, height: 302))
    let surface = NSView(frame: root.bounds)
    surface.wantsLayer = true
    root.addSubview(surface)
    PanelSlide.prepare(surface, hidden: true)
    PanelSlide.animate(surface, show: true, duration: 0.15, curve: [0.2, 0.8, 0.2, 1], reduced: false) {}
    let animation = surface.layer?.animation(forKey: "position") as? CABasicAnimation
    XCTAssertEqual(animation?.keyPath, "position")
    XCTAssertEqual(animation?.duration, 0.15)
    XCTAssertEqual(surface.frame, root.bounds)
    XCTAssertEqual(root.frame.origin, .zero)
    surface.layer?.removeAllAnimations()
  }

  func testPanelGeometryMatchesAlignedCardAndHeaderProportions() {
    XCTAssertEqual(PanelStyle.headerHeight, 44)
    XCTAssertEqual(PanelStyle.cardWidth, 260)
    XCTAssertEqual(PanelStyle.cardHeight, 262)
    XCTAssertEqual(PanelStyle.cardGap, 10)
    XCTAssertEqual(PanelStyle.cardInset, 10)
    XCTAssertEqual(PanelStyle.cardPadding, 9)
    XCTAssertEqual(
      PanelStyle.headerHeight + PanelStyle.cardPadding * 2 + PanelStyle.cardHeight,
      324)

    for scale: CGFloat in [0.8, 0.9, 1.0] {
      let layout = PanelListLayout()
      layout.cardWidth = PanelStyle.cardWidth * scale
      layout.gap = PanelStyle.cardGap * scale
      layout.inset = PanelStyle.cardInset * scale
      layout.verticalInset = PanelStyle.cardPadding * scale
      layout.maximumCardHeight = PanelStyle.cardHeight * scale
      layout.viewportSize = NSSize(
        width: 1440,
        height: (324 - PanelStyle.headerHeight) * scale)
      XCTAssertEqual(layout.cardHeight, PanelStyle.cardHeight * scale, accuracy: 0.001)
    }
  }

  func testLinkCardRemovesMediaAreaWhenLinkAutoPreviewIsDisabled() {
    _ = NSApplication.shared
    let view = PanelCardView(frame: NSRect(x: 0, y: 0, width: 260, height: 262))
    defer { view.releaseContent() }
    let card = PanelCard(
      hash: "link-compact", itemType: "Link", text: "http://81.70.236.116:5174",
      source: "UU远程", sourceIcon: "", remote: false, time: 0, color: "", favorite: false,
      tags: [], assetPath: "", animationPath: "", dimensions: "", mediaWidth: 0, mediaHeight: 0,
      displayTitle: "81.70.236.116", displaySubtitle: "http://81.70.236.116:5174",
      displaySymbol: "link", fileFormat: "", isGif: false, rich: [])

    view.configure(card, placeholder: "", media: PanelMedia(), scale: 1, chinese: true,
      query: "", selected: false, linkAutoPreview: true)
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(view.linkMediaVisible)
    XCTAssertFalse(view.linkKindIconHidden)
    XCTAssertGreaterThan(view.linkTitleFrame.minY, 150)

    let cachedCard = PanelCard(
      hash: "link-compact-cached", itemType: "Link", text: "http://81.70.236.116:5174",
      source: "UU远程", sourceIcon: "", remote: false, time: 0, color: "", favorite: false,
      tags: [], assetPath: "/tmp/stale-link-preview.png", animationPath: "", dimensions: "",
      mediaWidth: 320, mediaHeight: 180, displayTitle: "81.70.236.116",
      displaySubtitle: "http://81.70.236.116:5174", displaySymbol: "link", fileFormat: "",
      isGif: false, rich: [])
    view.configure(cachedCard, placeholder: "", media: PanelMedia(), scale: 1, chinese: true,
      query: "", selected: false, linkAutoPreview: false)
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.linkMediaVisible)
    XCTAssertTrue(view.linkKindIconHidden)
    XCTAssertTrue(view.linkImageHidden)
    XCTAssertLessThan(view.linkTitleFrame.minY, 70)
    XCTAssertGreaterThan(view.linkSubtitleFrame.height, 40)
    XCTAssertGreaterThanOrEqual(view.linkSubtitleFrame.minY, view.linkTitleFrame.maxY)
  }
}
