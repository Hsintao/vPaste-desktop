import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const source = readFileSync(join(process.cwd(), "src-tauri/build.rs"), "utf8");
const main = readFileSync(join(process.cwd(), "src-tauri/src/main.rs"), "utf8");
const gate = source.slice(source.indexOf("fn build_swift_macos()"), source.indexOf("fn build_winui_panel()"));

describe("macOS Swift build", () => {
    it("compiles the production tray and native panel on every macOS profile", () => {
        expect(gate).toContain('env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos")');
        const debugGate = gate.indexOf('if env::var("PROFILE").as_deref() == Ok("debug") {');
        expect(debugGate).toBeGreaterThan(gate.indexOf("return;"));
        expect(gate.slice(0, debugGate)).toContain('vec!["native-panel/MacOSTrayMenu.swift"]');
        expect(gate.slice(0, debugGate)).toContain("generate_onboarding_art();");
        expect(gate.slice(0, debugGate)).toContain("sources.extend_from_slice(PANEL_SOURCES);");
        expect(gate.slice(debugGate, gate.indexOf("    }", debugGate))).toContain("VPASTE_NATIVE_DEBUG");
        expect(gate.indexOf("return;")).toBeLessThan(gate.indexOf('Command::new("xcrun")'));
        expect(gate).toContain(".args(sources)");
        expect(main).toContain('#[cfg(target_os = "macos")]\nmod native_panel;');
    });
    it("imports its own bridge and links every real panel source", () => {
        expect(gate).toContain('"native-panel/NativePanelBridge.h"');
        expect(gate).toContain('"native-panel/NativePanelDeveloperToolbar.swift"');
        expect(gate).toContain('"native-panel/NativePanelOnboarding.swift"');
        expect(gate).toContain('"native-panel/NativePanelController.swift"');
        expect(gate).toContain('"cargo:rustc-link-lib=static=VPasteNative"');
        expect(source).not.toContain("NativeDemo");
    });
    it("enables incremental parallel Swift compilation with config-change invalidation", () => {
        expect(gate).toContain('"-incremental"');
        expect(gate).toContain('"-output-file-map"');
        expect(gate).toContain('"-j"');
        expect(gate).toContain("prepare_swift_incremental_build(");
        expect(source).toContain("build-config.txt");
        expect(source).toContain("output-file-map.json");
    });
    it("routes the macOS status item to the Swift bridge and excludes its WebView opener", () => {
        expect(main).toContain(".on_tray_icon_event(macos_tray::handle_event)");
        expect(main).toContain('#[cfg(not(target_os = "macos"))]\nasync fn show_vpaste_tray_menu(');
    });
});

describe("macOS local package script", () => {
    const localScript = readFileSync(join(process.cwd(), "scripts/build-macos-local.sh"), "utf8");

    it("pins and verifies the local signing identity before returning an app or building its DMG", () => {
        const pin = localScript.indexOf("vPaste-LocalSigning");
        const build = localScript.indexOf('npx "${build_args[@]}"');
        const sign = localScript.indexOf('codesign --force --timestamp=none --sign "$identity"');
        const verify = localScript.indexOf("codesign --verify --deep --strict");
        expect(pin).toBeGreaterThan(0);
        expect(localScript.slice(pin, build)).toContain("identity.sha1");
        expect(localScript.slice(pin, build)).toContain("^[[:xdigit:]]{40}$");
        expect(sign).toBeGreaterThan(build);
        expect(verify).toBeGreaterThan(sign);
        expect(localScript.slice(verify)).toContain("certificate leaf");
        expect(localScript.indexOf("SKIP_DMG")).toBeGreaterThan(verify);
        expect(localScript.indexOf("package-macos-dmg.sh")).toBeGreaterThan(verify);
    });

    it("defaults local Release packaging to fast incremental multi-unit builds while staying overridable", () => {
        expect(localScript).toContain('export CARGO_PROFILE_RELEASE_LTO="${MACOS_LOCAL_LTO:-${CARGO_PROFILE_RELEASE_LTO:-false}}"');
        expect(localScript).toContain('export CARGO_PROFILE_RELEASE_CODEGEN_UNITS="${MACOS_LOCAL_CODEGEN_UNITS:-${CARGO_PROFILE_RELEASE_CODEGEN_UNITS:-16}}"');
        expect(localScript).toContain('export CARGO_PROFILE_RELEASE_INCREMENTAL="${MACOS_LOCAL_INCREMENTAL:-${CARGO_PROFILE_RELEASE_INCREMENTAL:-true}}"');
        expect(localScript).toContain("SKIP_FRONTEND");
        expect(localScript).toContain("SKIP_DMG");
    });
});

it("presents the Swift tray as the status item's system pull-down", () => {
    const swift = readFileSync(join(process.cwd(), "src-tauri/native-panel/MacOSTrayMenu.swift"), "utf8");
    expect(swift).toMatch(
        /item\.menu = content\.makeMenu\(selection: selection\)\s*defer \{ item\.menu = nil \}\s*button\.performClick\(nil\)\s*return selection\.action/,
    );
    expect(swift).not.toContain("menu.popUp(");
});

it("wires card pin badges, context menu actions, and P shortcut across macOS Swift sources", () => {
    const models = readFileSync(join(process.cwd(), "src-tauri/native-panel/NativePanelModels.swift"), "utf8");
    const style = readFileSync(join(process.cwd(), "src-tauri/native-panel/NativePanelStyle.swift"), "utf8");
    const cards = readFileSync(join(process.cwd(), "src-tauri/native-panel/NativePanelCards.swift"), "utf8");
    const menu = readFileSync(join(process.cwd(), "src-tauri/native-panel/NativePanelContextMenu.swift"), "utf8");
    const controller = readFileSync(join(process.cwd(), "src-tauri/native-panel/NativePanelController.swift"), "utf8");

    expect(models).toContain("var pinned: Bool? = nil");
    expect(models).toContain("var pinnedAt: UInt64? = nil");
    expect(style).toContain("final class PanelPinBadge: NSView");
    expect(style).toContain('PanelSymbol.image("pin.fill"');
    expect(cards).toContain("private let pinMark = PanelPinBadge()");
    expect(cards).toContain("trailingX - (showFavorite ? 20 * scale : 0)");
    expect(menu).toContain("case preview, editText, viewImageText, pin(Bool), favorite(Bool)");
    expect(menu).toContain('case .pin: return PanelMenuShortcut(key: "p")');
    expect(controller).toContain('event.charactersIgnoringModifiers?.lowercased() == "p"');
    expect(controller).toContain('menuRun("pin", ["hash": hash, "pinned": pinned]');
});
