import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { clampPanelOpacity, createPanelOpacityPreview } from "../../../src/config/panelOpacityPreview";
import PanelOpacitySetting from "../../../src/config/sections/PanelOpacitySetting";
import type { SettingsBridge } from "../../../src/config/SettingsBridge";
import AppThemeProvider from "../../../src/ui/AppThemeProvider";

afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
});

describe("panel opacity preview", () => {
    it("clamps opacity percentages and defaults invalid values to 35", () => {
        expect(clampPanelOpacity(undefined)).toBe(35);
        expect(clampPanelOpacity(Number.NaN)).toBe(35);
        expect(clampPanelOpacity(-10)).toBe(0);
        expect(clampPanelOpacity(35)).toBe(35);
        expect(clampPanelOpacity(150)).toBe(100);
    });

    it("serializes live opacity preview updates and commits final value", async () => {
        const invoke = vi.fn(async (command: string, args?: Record<string, unknown>) => {
            if (command === "begin_clipboard_opacity_preview") return 7;
            if (command === "finish_clipboard_opacity_preview") return args?.opacity ?? 35;
            return null;
        });
        const onError = vi.fn();
        const preview = createPanelOpacityPreview({ invoke: invoke as SettingsBridge["invoke"] }, 35, onError);
        preview.update(55);
        preview.update(80);
        await waitFor(() => expect(invoke).toHaveBeenCalledWith("update_clipboard_opacity_preview", {
            sessionId: 7,
            opacity: 80,
        }));
        const saved = await preview.finish(true);

        expect(saved).toBe(80);
        expect(onError).not.toHaveBeenCalled();
        expect(invoke).toHaveBeenCalledWith("begin_clipboard_opacity_preview", { opacity: 35 });
        expect(invoke).toHaveBeenCalledWith("finish_clipboard_opacity_preview", { sessionId: 7, opacity: 80 });
    });

    it("cancels opacity preview on Escape and restores previous value", async () => {
        const invoke = vi.fn(async (command: string) => {
            if (command === "begin_clipboard_opacity_preview") return 11;
            if (command === "finish_clipboard_opacity_preview") return 35;
            return null;
        });
        const bridge: SettingsBridge = {
            invoke: invoke as SettingsBridge["invoke"],
            listen: vi.fn(async () => () => undefined) as SettingsBridge["listen"],
            open: vi.fn(),
            save: vi.fn(),
            convertFileSrc: vi.fn(path => path),
            startWindowDragging: vi.fn(),
            hideWindow: vi.fn(),
        };
        const onSaved = vi.fn();
        render(
            <AppThemeProvider>
                <PanelOpacitySetting bridge={bridge} value={35} onSaved={onSaved} t={key => key} />
            </AppThemeProvider>,
        );

        const slider = screen.getByRole("slider", { name: "settings.panelOpacity" });
        fireEvent.keyDown(slider, { key: "ArrowRight" });
        fireEvent.change(slider, { target: { value: "75" } });
        expect(screen.getByText("75%")).toBeInTheDocument();

        fireEvent.keyDown(window, { key: "Escape" });
        await waitFor(() => expect(invoke).toHaveBeenCalledWith("finish_clipboard_opacity_preview", {
            sessionId: 11,
            opacity: null,
        }));
        await waitFor(() => expect(screen.getByText("35%")).toBeInTheDocument());
    });
});
