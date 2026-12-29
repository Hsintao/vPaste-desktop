import { invoke } from "@tauri-apps/api/core";
import { error } from "@tauri-apps/plugin-log";
import type { ConfigData } from "../config/settingsTypes";
import {
    DEFAULT_MAIN_SHORTCUT,
    DEFAULT_PASTE_AS_TEXT_SHORTCUT,
} from "../config/shortcutDefaults";

export type ClipboardBehaviorConfig = Partial<ConfigData>;

/** Native window-parked retains the card layer; window-hidden releases it. */
export async function requestClipboardHide(
    isCurrent: () => boolean,
    setPhase: (phase: "exiting" | "entered") => void,
): Promise<void> {
    setPhase("exiting");
    const generation = await invoke<number>("begin_hide_clipboard_window")
        .catch(reason => {
            error(`Failed to mark clipboard hiding: ${reason}`);
            return 0;
        });
    if (generation === 0) {
        if (isCurrent()) setPhase("entered");
        return;
    }
    await invoke("finish_hide_clipboard_window", { generation })
        .catch(reason => error(`Failed to finish clipboard hiding: ${reason}`));
    // A stale native generation also resolves successfully. It cannot set hidden.
}

export const DEFAULT_CLIPBOARD_PANEL_OPACITY = 35;

export function clampClipboardPanelOpacity(value?: number | null): number {
    if (typeof value !== "number" || !Number.isFinite(value)) {
        return DEFAULT_CLIPBOARD_PANEL_OPACITY;
    }
    return Math.round(Math.max(0, Math.min(100, value)));
}

export function applyClipboardPanelOpacity(opacity: number): void {
    if (typeof document === "undefined") return;
    const clamped = clampClipboardPanelOpacity(opacity);
    const alpha = Math.max(0.04, Math.min(0.98, clamped / 100));
    document.documentElement.style.setProperty("--ui-clipboard-panel-opacity", alpha.toFixed(2));
}

export type ClipboardShowPreferences = {
    activeTab: string;
    linkAutoPreview: boolean;
    panelOpacity: number;
    pasteAsTextShortcut: string;
    quickInputEnabled: boolean;
    retainLastPosition: boolean;
    retainSearchHistory: boolean;
    retainTabPosition: boolean;
    searchWord: string;
    tabQuickSelectEnabled: boolean;
};

export type ClipboardShowPlan = {
    clearSearch: boolean;
    resetPosition: boolean;
    resetTab: boolean;
    restorePosition: boolean;
    selectFirstWithoutScrolling: boolean;
};

export async function loadClipboardBehaviorConfig(): Promise<ClipboardBehaviorConfig> {
    try {
        return JSON.parse(
            await invoke<string>("get_config", { skipAutostartRefresh: true }),
        ) as ClipboardBehaviorConfig;
    } catch (loadError) {
        error(`Failed to load clipboard behavior config: ${loadError}`);
        return {};
    }
}

export function mainShortcutFromConfig(
    config: ClipboardBehaviorConfig,
): string {
    return config.shortcut_keys?.main_window || DEFAULT_MAIN_SHORTCUT;
}

export function resolveClipboardShowPreferences(
    config: ClipboardBehaviorConfig,
    currentSearchWord: string,
    currentActiveTab: string,
): ClipboardShowPreferences {
    const retainSearchHistory = Boolean(config.retain_search_history);
    const retainTabPosition = Boolean(config.retain_tab_position);

    return {
        activeTab: retainTabPosition ? currentActiveTab : "all",
        linkAutoPreview: config.link_auto_preview !== false,
        panelOpacity: clampClipboardPanelOpacity(config.clipboard_panel_opacity),
        pasteAsTextShortcut:
            config.shortcut_keys?.paste_into_plain_text
            || DEFAULT_PASTE_AS_TEXT_SHORTCUT,
        quickInputEnabled: config.quick_input_enabled !== false,
        retainLastPosition: Boolean(config.retain_last_position),
        retainSearchHistory,
        retainTabPosition,
        searchWord: retainSearchHistory ? currentSearchWord : "",
        tabQuickSelectEnabled: config.tab_quick_select_enabled !== false,
    };
}

export function resolveClipboardShowPlan(
    preferences: ClipboardShowPreferences,
    hasSelection: boolean,
): ClipboardShowPlan {
    return {
        clearSearch: !preferences.retainSearchHistory,
        resetPosition: !preferences.retainLastPosition,
        resetTab: !preferences.retainTabPosition,
        restorePosition: preferences.retainLastPosition,
        selectFirstWithoutScrolling:
            preferences.retainLastPosition && !hasSelection,
    };
}

export function clampRetainedScrollLeft(
    scrollLeft: number,
    scrollWidth: number,
    clientWidth: number,
): number {
    const maxScrollLeft = Math.max(0, scrollWidth - clientWidth);
    return Math.max(0, Math.min(scrollLeft, maxScrollLeft));
}
