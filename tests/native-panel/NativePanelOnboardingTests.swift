import AppKit
import XCTest

@MainActor
final class NativePanelOnboardingTests: XCTestCase {
  func testOlderSessionUpdatesCannotRestartAnAdvancedStep() {
    let model = PanelOnboardingModel(state: state(step: 2, revision: 4), chinese: false, scale: 1)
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
    let model = PanelOnboardingModel(state: state(step: 0), chinese: true, scale: 1)
    var requests = 0
    model.onAction = { _, _ in requests += 1 }
    model.play(reduced: false)
    model.close()
    XCTAssertEqual(model.scheduledCount, 0)
    model.perform("next")
    XCTAssertEqual(requests, 0)
  }

  func testPausingForWindowHidingKeepsActionsAvailableOnReturn() {
    let model = PanelOnboardingModel(state: state(step: 2), chinese: false, scale: 1)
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
    let model = PanelOnboardingModel(state: state(step: 3), chinese: false, scale: 1)
    model.play(reduced: true)
    XCTAssertTrue(model.entered)
    XCTAssertEqual(model.keyScale, 1)
    XCTAssertEqual(model.pulseOpacity, 0)
    XCTAssertEqual(model.scheduledCount, 0)
    model.close()
  }

  func testFormatsLocalizedDoubleCommandShortcuts() {
    let leftZh = PanelOnboardingModel(state: state(step: 3, shortcut: "DoubleCommandLeft"), chinese: true, scale: 1)
    let rightZh = PanelOnboardingModel(state: state(step: 3, shortcut: "DoubleCommandRight"), chinese: true, scale: 1)
    let leftEn = PanelOnboardingModel(state: state(step: 3, shortcut: "DoubleCommandLeft"), chinese: false, scale: 1)
    let rightEn = PanelOnboardingModel(state: state(step: 3, shortcut: "DoubleCommandRight"), chinese: false, scale: 1)
    XCTAssertEqual(leftZh.shortcut, "左 ⌘ ×2")
    XCTAssertEqual(rightZh.shortcut, "右 ⌘ ×2")
    XCTAssertEqual(leftEn.shortcut, "Left ⌘ ×2")
    XCTAssertEqual(rightEn.shortcut, "Right ⌘ ×2")
  }

  func testFilterLabelsAndLucideIconsStayClean() {
    let zh = PanelOnboardingModel(state: state(step: 2), chinese: true, scale: 1)
    let en = PanelOnboardingModel(state: state(step: 2), chinese: false, scale: 1)
    XCTAssertEqual((0..<5).map(zh.filterTitle), ["文本", "图片", "链接", "文件", "颜色"])
    XCTAssertEqual((0..<5).map(en.filterTitle), ["Text", "Image", "Link", "File", "Color"])
    XCTAssertEqual((0..<5).map(zh.filterIcon), [.text, .image, .link, .file, .color])
  }

  private func state(step: Int, revision: UInt64 = 1, shortcut: String = "Alt+V") -> PanelOnboardingState {
    PanelOnboardingState(id: 7, revision: revision, step: step,
      filters: [true, true, true, true, false], shortcut: shortcut, assets: [:],
      permissions: PanelOnboardingPermissions(background: .init(done: false), paste: .init(done: false)),
      motion: .standard)
  }
}
