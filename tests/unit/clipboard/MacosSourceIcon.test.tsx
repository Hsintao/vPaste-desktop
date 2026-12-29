import { describe, expect, it, afterEach, vi } from "vitest";
import { render, act, cleanup, screen } from "@testing-library/react";
import { MacosSourceIcon, resolveMacosSourceIconPath, useResolvedTheme } from "../../../src/clipboard/macosSourceIcon";
import TabEditor from "../../../src/clipboard/TabEditor";
import { MotionTestProvider } from "../../../src/ui/motion/MotionTestProvider";
import { applyThemeMode } from "../../../src/theme";

const tauriMocks = vi.hoisted(() => ({
    invoke: vi.fn(async (command: string) => {
        if (command === "list_recent_app_source_options") {
            return [{ source: "Safari", icon_path: "/cache/safari-macos-appearance.png" }];
        }
        return [];
    }),
}));

vi.mock("@tauri-apps/api/core", () => ({
    convertFileSrc: (path: string) => path,
    invoke: tauriMocks.invoke,
}));
vi.mock("@tauri-apps/api/event", () => ({
    emit: vi.fn(async () => undefined),
    emitTo: vi.fn(async () => undefined),
    listen: vi.fn(async () => () => undefined),
}));
vi.mock("@tauri-apps/plugin-log", () => ({ error: vi.fn() }));
vi.mock("../../../src/auxiliaryWindowReady", () => ({
    notifyAuxiliaryWindowReady: () => () => undefined,
}));

afterEach(() => {
    cleanup();
    localStorage.clear();
    applyThemeMode("system");
});

describe("macOS source icon appearance", () => {
    it("switches the cached app icon with the resolved panel appearance", () => {
        const template = "/cache/source-macos-appearance.png";
        expect(resolveMacosSourceIconPath(template, "light"))
            .toBe("/cache/source-macos-light.png");
        expect(resolveMacosSourceIconPath(template, "dark"))
            .toBe("/cache/source-macos-dark.png");
    });

    it("updates only the source image when the resolved theme changes", () => {
        applyThemeMode("light");
        const view = render(<MacosSourceIcon path="/cache/source-macos-appearance.png" alt=""
            className="source-icon" onLoad={() => {}} />);
        expect(view.container.querySelector("img")).toHaveAttribute("src", "/cache/source-macos-light.png");
        act(() => applyThemeMode("dark"));
        expect(view.container.querySelector("img")).toHaveAttribute("src", "/cache/source-macos-dark.png");
    });

    it("tracks the resolved theme via useResolvedTheme", () => {
        applyThemeMode("light");
        function Probe() {
            return <span data-testid="resolved-theme">{useResolvedTheme()}</span>;
        }
        render(<Probe />);
        expect(screen.getByTestId("resolved-theme")).toHaveTextContent("light");
        act(() => applyThemeMode("dark"));
        expect(screen.getByTestId("resolved-theme")).toHaveTextContent("dark");
    });

    it("resolves appearance source icon templates inside TabEditor", async () => {
        applyThemeMode("light");
        localStorage.setItem("vpaste.pendingTabEditorPayload", JSON.stringify({
            mode: "edit",
            kind: "filter",
            tabs: [],
            tab: {
                id: "tab-1",
                name: "Safari",
                filter: { itemType: "", appSources: ["Safari"], favorite: "any", relativeAmount: "", relativeUnit: "day" },
            },
        }));
        const view = render(<MotionTestProvider><TabEditor /></MotionTestProvider>);
        await act(async () => {});
        expect(view.container.querySelector('img[src="/cache/safari-macos-light.png"]')).toBeInTheDocument();
        act(() => applyThemeMode("dark"));
        expect(view.container.querySelector('img[src="/cache/safari-macos-dark.png"]')).toBeInTheDocument();
    });

    it("preserves legacy, bundled, and non-macOS icon paths", () => {
        expect(resolveMacosSourceIconPath("/cache/source-macos.png", "dark"))
            .toBe("/cache/source-macos.png");
        expect(resolveMacosSourceIconPath("C:\\cache\\source.png", "light"))
            .toBe("C:\\cache\\source.png");
    });
});
