import AppKit
import XCTest

@MainActor
final class NativePanelBackdropOpacityTests: XCTestCase {
  func testPanelConfigurationDefaultsBackgroundOpacityWhenOmitted() throws {
    let config = try JSONDecoder().decode(PanelConfiguration.self, from: Data("""
      {"session":1,"sizePreview":false,"language":"Chinese","theme":"light","scale":1,
       "mousePasteMode":"double","hoverPreviewEnabled":false,"tabQuickSelectEnabled":true,
       "panelHeight":302,"horizontalBleed":0,"showDuration":150,"hideDuration":200,
       "showCurve":[0.2,0.9,0.2,1],"hideCurve":[0.4,0,0.8,0.6]}
      """.utf8))
    XCTAssertEqual(config.resolvedBackgroundOpacity, 0.35, accuracy: 0.0001)
  }

  func testBackdropTintAlphaMapsOpacitySmoothlyWhilePreservingOnboarding() {
    XCTAssertEqual(PanelBackdrop.tintAlpha(opacity: 0, dark: true, onboarding: false), 0.04, accuracy: 0.0001)
    XCTAssertEqual(PanelBackdrop.tintAlpha(opacity: 0.35, dark: true, onboarding: false), 0.35, accuracy: 0.0001)
    XCTAssertEqual(PanelBackdrop.tintAlpha(opacity: 1, dark: true, onboarding: false), 0.98, accuracy: 0.0001)
    XCTAssertEqual(PanelBackdrop.tintAlpha(opacity: 1, dark: false, onboarding: false), 0.92, accuracy: 0.0001)
    XCTAssertEqual(PanelBackdrop.tintAlpha(opacity: 0, dark: true, onboarding: true), 0.90, accuracy: 0.0001)
    XCTAssertEqual(PanelBackdrop.tintAlpha(opacity: 0, dark: false, onboarding: true), 0.88, accuracy: 0.0001)
  }
}
