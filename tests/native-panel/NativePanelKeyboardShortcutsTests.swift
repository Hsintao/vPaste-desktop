import AppKit
import XCTest

@MainActor
final class NativePanelKeyboardShortcutsTests: XCTestCase {
  private func keyEvent(
    keyCode: UInt16,
    characters: String = "",
    charactersIgnoringModifiers: String? = nil,
    modifiers: NSEvent.ModifierFlags = []
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: 0,
      windowNumber: 0,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters,
      isARepeat: false,
      keyCode: keyCode
    )!
  }

  func testQuickInputResolvesOptionAOptionFAndOptionDigitsByPhysicalKeyCode() {
    XCTAssertEqual(
      PanelKeyboardShortcuts.quickInputAction(for: keyEvent(keyCode: 0, characters: "å", charactersIgnoringModifiers: "a", modifiers: [.option])),
      .tab(0)
    )
    XCTAssertEqual(
      PanelKeyboardShortcuts.quickInputAction(for: keyEvent(keyCode: 3, characters: "ƒ", charactersIgnoringModifiers: "f", modifiers: [.option])),
      .tab(1)
    )
    XCTAssertEqual(
      PanelKeyboardShortcuts.quickInputAction(for: keyEvent(keyCode: 18, characters: "¡", charactersIgnoringModifiers: "1", modifiers: [.option])),
      .item(0)
    )
    XCTAssertEqual(
      PanelKeyboardShortcuts.quickInputAction(for: keyEvent(keyCode: 25, characters: "ª", charactersIgnoringModifiers: "9", modifiers: [.option])),
      .item(8)
    )
    XCTAssertNil(
      PanelKeyboardShortcuts.quickInputAction(for: keyEvent(keyCode: 18, characters: "1", modifiers: [.option, .command]))
    )
    XCTAssertNil(
      PanelKeyboardShortcuts.quickInputAction(for: keyEvent(keyCode: 0, characters: "a", modifiers: [.option, .control]))
    )
  }

  func testSearchShortcutAcceptsBothCommandFAndControlF() {
    XCTAssertTrue(
      PanelKeyboardShortcuts.matchesSearchShortcut(keyEvent(keyCode: 3, characters: "f", modifiers: [.command]))
    )
    XCTAssertTrue(
      PanelKeyboardShortcuts.matchesSearchShortcut(keyEvent(keyCode: 3, characters: "f", modifiers: [.control]))
    )
    XCTAssertFalse(
      PanelKeyboardShortcuts.matchesSearchShortcut(keyEvent(keyCode: 3, characters: "f", modifiers: [.command, .shift]))
    )
    XCTAssertFalse(
      PanelKeyboardShortcuts.matchesSearchShortcut(keyEvent(keyCode: 3, characters: "ƒ", charactersIgnoringModifiers: "f", modifiers: [.option]))
    )
  }

  func testPasteAsTextShortcutMatchesDefaultAndCustomBindings() {
    XCTAssertTrue(
      PanelKeyboardShortcuts.matches(keyEvent(keyCode: 36, characters: "\r", modifiers: [.shift]), shortcut: "Shift+Enter")
    )
    XCTAssertTrue(
      PanelKeyboardShortcuts.matches(keyEvent(keyCode: 76, characters: "\r", modifiers: [.shift]), shortcut: "Shift+Enter")
    )
    XCTAssertFalse(
      PanelKeyboardShortcuts.matches(keyEvent(keyCode: 36, characters: "\r", modifiers: []), shortcut: "Shift+Enter")
    )
    XCTAssertTrue(
      PanelKeyboardShortcuts.matches(keyEvent(keyCode: 9, characters: "v", modifiers: [.command, .shift]), shortcut: "Command+Shift+V")
    )
    XCTAssertTrue(
      PanelKeyboardShortcuts.matches(keyEvent(keyCode: 35, characters: "π", charactersIgnoringModifiers: "p", modifiers: [.option]), shortcut: "Alt+P")
    )
    XCTAssertTrue(
      PanelKeyboardShortcuts.matches(keyEvent(keyCode: 99, characters: "", modifiers: []), shortcut: "F3")
    )
  }

  func testPanelConfigurationProvidesSafeDefaultsWhenNewFieldsAreOmitted() throws {
    let config = try JSONDecoder().decode(PanelConfiguration.self, from: Data("""
      {"session":1,"sizePreview":false,"language":"Chinese","theme":"light","scale":1,
       "mousePasteMode":"double","hoverPreviewEnabled":false,"tabQuickSelectEnabled":true,
       "panelHeight":302,"horizontalBleed":0,"showDuration":150,"hideDuration":200,
       "showCurve":[0.2,0.9,0.2,1],"hideCurve":[0.4,0,0.8,0.6]}
      """.utf8))
    XCTAssertTrue(config.isQuickInputEnabled)
    XCTAssertEqual(config.resolvedPasteAsTextShortcut, "Shift+Enter")
  }
}
