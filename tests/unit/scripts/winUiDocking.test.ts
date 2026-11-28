import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

const source = (path: string) => readFileSync(resolve(path), "utf8");

describe("WinUI shipping-layout parity", () => {
    it("uses a borderless tool window and a scaled single-header carousel", () => {
        const native = source("src-tauri/native-demo/windows/winui/WinUiPanel.cpp");
        expect(native.includes("WS_EX_TOOLWINDOW | WS_EX_TOPMOST")).toBe(true);
        expect(native.includes("g_panel.viewport = Viewbox()")).toBe(true);
        expect(native.includes("constexpr double kPanelHeight = 324")).toBe(true);
        expect(native.includes("constexpr double kHeaderHeight = 44")).toBe(true);
        expect(native.includes("constexpr double kCardWidth = 260")).toBe(true);
        expect(native.includes("constexpr double kCardHeight = 262")).toBe(true);
        expect(native.includes("constexpr double kCardGap = 10")).toBe(true);
        expect(native.includes("constexpr double kCardInset = 10")).toBe(true);
        expect(native.includes("constexpr double kCardVerticalPadding = 9")).toBe(true);
        expect(native.includes("g_panel.history.Footer(g_panel.more)")).toBe(true);
    });

    it("aligns panel, header, and card geometry across Rust, WebView, macOS native, and WinUI", () => {
        const rustMain = source("src-tauri/src/main.rs");
        const webviewCss = source("src/clipboard/Clipboard.module.css");
        const macosStyle = source("src-tauri/native-panel/NativePanelStyle.swift");
        const winui = source("src-tauri/native-demo/windows/winui/WinUiPanel.cpp");

        expect(rustMain).toContain("const CLIPBOARD_WINDOW_HEIGHT: f64 = 324.0;");

        expect(webviewCss).toContain("height: 44px;");
        expect(webviewCss).toContain("padding: 9px 10px;");
        expect(webviewCss).toContain("--clipboard-card-width: 260px;");
        expect(webviewCss).toContain("--clipboard-card-gap: 10px;");
        expect(webviewCss).toContain("height: 262px;");

        expect(macosStyle).toContain("static let headerHeight: CGFloat = 44");
        expect(macosStyle).toContain("static let cardWidth: CGFloat = 260");
        expect(macosStyle).toContain("static let cardHeight: CGFloat = 262");
        expect(macosStyle).toContain("static let cardGap: CGFloat = 10");
        expect(macosStyle).toContain("static let cardInset: CGFloat = 10");
        expect(macosStyle).toContain("static let cardPadding: CGFloat = 9");

        expect(winui).toContain("constexpr double kPanelHeight = 324;");
        expect(winui).toContain("constexpr double kHeaderHeight = 44;");
        expect(winui).toContain("constexpr double kCardWidth = 260;");
        expect(winui).toContain("constexpr double kCardHeight = 262;");
        expect(winui).toContain("constexpr double kCardGap = 10;");
        expect(winui).toContain("constexpr double kCardInset = 10;");
        expect(winui).toContain("constexpr double kCardVerticalPadding = 9;");
    });

    it("keeps queue and settings on the right with the existing settings command", () => {
        const native = source("src-tauri/native-demo/windows/winui/WinUiPanel.cpp");
        const bridge = source("src-tauri/src/winui_panel.rs");
        expect(native.includes("g_panel.commands.Children().Append(g_panel.queueOpen)")).toBe(true);
        expect(native.includes("g_panel.commands.Children().Append(g_panel.settings)")).toBe(true);
        expect(bridge.includes('"settings" => crate::open_config_window_from_source')).toBe(true);
    });

    it("calibrates the hidden native window DPI before its first visible show", () => {
        const layout = source("src-tauri/src/winui_panel/layout.rs");
        const beforeShow = layout.slice(layout.indexOf("pub(super) fn before_show"), layout.indexOf('#[link(name = "user32")]'));
        expect(beforeShow.indexOf("apply(bounds, panel_scale)?;")).toBeGreaterThanOrEqual(0);
        expect(beforeShow.indexOf("refresh(app)")).toBeGreaterThan(beforeShow.indexOf("apply(bounds, panel_scale)?;"));
        expect(layout.includes("GetDpiForWindow(window)")).toBe(true);
    });
});
