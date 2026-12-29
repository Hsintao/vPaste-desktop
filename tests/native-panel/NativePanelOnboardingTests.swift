import AppKit
import XCTest

@MainActor
final class NativePanelOnboardingTests: XCTestCase {
  func testOlderSessionUpdatesCannotRestartAnAdvancedStep() {
    let model = PanelOnboardingModel(state: state(step: 2, revision: 4), scale: 1)
    model.apply(state(step: 1, revision: 3))
    XCTAssertEqual(model.state.step, 2)
    XCTAssertEqual(model.state.revision, 4)
    model.apply(state(step: 3, revision: 5))
    XCTAssertEqual(model.state.step, 3)
    model.close()
    model.apply(state(step: 1, revision: 6))
    XCTAssertEqual(model.state.step, 3)
  }

  func testClosingCancelsScheduledAnimationAndRequestCallbacks() {
    let model = PanelOnboardingModel(state: state(step: 0), scale: 1)
    var requests = 0
    model.onAction = { _, _ in requests += 1 }
    model.play(reduced: false)
    model.close()
    XCTAssertEqual(model.scheduledCount, 0)
    model.perform("next")
    XCTAssertEqual(requests, 0)
  }

  func testPausingForWindowHidingKeepsActionsAvailableOnReturn() {
    let model = PanelOnboardingModel(state: state(step: 2), scale: 1)
    var requests = 0
    model.onAction = { _, _ in requests += 1 }
    model.play(reduced: false)
    model.pause()
    XCTAssertEqual(model.scheduledCount, 0)
    model.perform("toggle", ["start": 4, "enabled": true])
    XCTAssertEqual(requests, 1)
    model.close()
  }

  func testShortcutPressTimingAndReducedMotionPreserveTheFiniteSequence() {
    let motion = PanelOnboardingMotion.standard
    XCTAssertEqual(motion.welcomeDuration, 1.5, accuracy: 0.0001)
    XCTAssertEqual(motion.shortcutDuration, 1.14, accuracy: 0.0001)
    let model = PanelOnboardingModel(state: state(step: 3), scale: 1)
    model.play(reduced: true)
    XCTAssertTrue(model.entered)
    XCTAssertEqual(model.keyScale, 1)
    XCTAssertEqual(model.pulseOpacity, 0)
    XCTAssertEqual(model.scheduledCount, 0)
    model.close()
  }

  func testToolbarTabsPreferProductionCustomTabsAndKeepPreviewIsolated() {
    let previewModel = PanelOnboardingModel(state: state(step: 2), scale: 1)
    XCTAssertEqual(previewModel.toolbarTabs.map(\.id), [
      "tutorial-preview-0", "tutorial-preview-1", "tutorial-preview-2", "tutorial-preview-3",
    ])
    for (index, tab) in previewModel.toolbarTabs.enumerated() {
      let presentation = PanelLucideIcon.resolve(tabID: tab.id, name: tab.name)
      XCTAssertEqual(presentation.icon, previewModel.filterIcon(index))
      XCTAssertEqual(presentation.title, previewModel.filterTitle(index))
    }
    previewModel.close()

    let realTabs = [
      PanelTab(id: "custom-work", name: "Work", label: "", record: false),
      PanelTab(id: "tutorial-filter-text", name: "📝 Text", label: "", record: false),
      PanelTab(id: "record:7", name: "Pinned", label: "", record: true),
    ]
    let productionModel = PanelOnboardingModel(
      state: state(step: 2, tabs: realTabs), scale: 1)
    XCTAssertEqual(productionModel.toolbarTabs, realTabs)
    productionModel.close()
  }

  func testFormatsLocalizedDoubleCommandShortcuts() throws {
    let left = PanelOnboardingModel(state: state(step: 3, shortcut: "DoubleCommandLeft"), scale: 1)
    let right = PanelOnboardingModel(state: state(step: 3, shortcut: "DoubleCommandRight"), scale: 1)
    XCTAssertEqual(left.shortcut, "Left ⌘ ×2")
    XCTAssertEqual(right.shortcut, "Right ⌘ ×2")
    try withLanguage("Chinese") {
      XCTAssertEqual(left.shortcut, "左 ⌘ ×2")
      XCTAssertEqual(right.shortcut, "右 ⌘ ×2")
    }
  }

  func testFilterLabelsAndLucideIconsStayClean() throws {
    let model = PanelOnboardingModel(state: state(step: 2), scale: 1)
    XCTAssertEqual((0..<5).map(model.filterTitle), ["Text", "Image", "Link", "File", "Color"])
    try withLanguage("Chinese") {
      XCTAssertEqual((0..<5).map(model.filterTitle), ["文本", "图片", "链接", "文件", "颜色"])
      XCTAssertEqual((0..<5).map(model.filterIcon), [.text, .image, .link, .file, .color])
    }
  }

  private func state(step: Int, revision: UInt64 = 1, tabs: [PanelTab]? = nil, shortcut: String = "Alt+V") -> PanelOnboardingState {
    PanelOnboardingState(id: 7, revision: revision, step: step,
      filters: [true, true, true, true, false], shortcut: shortcut, assets: [:],
      permissions: PanelOnboardingPermissions(background: .init(done: false), paste: .init(done: false)),
      motion: .standard, tabs: tabs)
  }
}
