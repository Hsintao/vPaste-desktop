import type { SettingsBridge } from "./SettingsBridge";

export const DEFAULT_PANEL_OPACITY = 35;
export const PANEL_OPACITY_MIN = 0;
export const PANEL_OPACITY_MAX = 100;
export const PANEL_OPACITY_STEP = 5;

export function clampPanelOpacity(value: unknown): number {
    if (typeof value !== "number" || !Number.isFinite(value)) {
        return DEFAULT_PANEL_OPACITY;
    }
    return Math.round(Math.max(PANEL_OPACITY_MIN, Math.min(PANEL_OPACITY_MAX, value)));
}

/** One gesture owns one native preview session. Finishing closes pending updates. */
export function createPanelOpacityPreview(
    bridge: Pick<SettingsBridge, "invoke">,
    initial: number,
    onError: (cause: unknown) => void,
) {
    let desired = clampPanelOpacity(initial);
    let applied = desired;
    let closed = false;
    let failed = false;
    let finishing: Promise<number | undefined> | undefined;
    const session = bridge.invoke<number>("begin_clipboard_opacity_preview", { opacity: desired });
    const fail = (cause: unknown) => {
        failed = true;
        if (!closed) onError(cause);
    };
    let pending = session.then(() => undefined).catch(fail);
    return {
        update(opacity: number) {
            if (closed || failed) return;
            desired = clampPanelOpacity(opacity);
            pending = pending.then(async () => {
                if (closed || failed || desired === applied) return;
                const nextOpacity = desired;
                const sessionId = await session;
                if (closed) return;
                await bridge.invoke("update_clipboard_opacity_preview", { sessionId, opacity: nextOpacity });
                applied = nextOpacity;
            }).catch(fail);
        },
        finish(commit: boolean): Promise<number | undefined> {
            if (finishing) return finishing;
            closed = true;
            finishing = pending.then(async () => {
                const sessionId = await session.catch(() => undefined);
                if (sessionId === undefined) return undefined;
                const result = await bridge.invoke<number>("finish_clipboard_opacity_preview", {
                    sessionId,
                    opacity: commit && !failed ? desired : null,
                });
                if (typeof result !== "number" || !Number.isFinite(result)) {
                    throw new Error("Invalid panel opacity preview result");
                }
                return clampPanelOpacity(result);
            });
            return finishing;
        },
    };
}
