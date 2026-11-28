import * as React from "react";
import Alert from "@mui/material/Alert";
import Slider from "@mui/material/Slider";
import { error } from "@tauri-apps/plugin-log";
import { SettingsRow } from "../../ui/settings/SettingsPrimitives";
import {
    clampPanelOpacity,
    createPanelOpacityPreview,
    PANEL_OPACITY_MAX,
    PANEL_OPACITY_MIN,
    PANEL_OPACITY_STEP,
} from "../panelOpacityPreview";
import type { SettingsBridge } from "../SettingsBridge";
import type { TFunction } from "../settingsTypes";
import styles from "./PanelOpacitySetting.module.css";

type Gesture = ReturnType<typeof createPanelOpacityPreview>;
const navigationKeys = new Set(["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Home", "End", "PageUp", "PageDown"]);

function snapOpacity(ratio: number): number {
    const raw = PANEL_OPACITY_MIN + Math.max(0, Math.min(1, ratio)) * (PANEL_OPACITY_MAX - PANEL_OPACITY_MIN);
    return clampPanelOpacity(Math.round(raw / PANEL_OPACITY_STEP) * PANEL_OPACITY_STEP);
}

export default function PanelOpacitySetting({ bridge, value, onSaved, t }: {
    bridge: SettingsBridge;
    value: number;
    onSaved?: (opacity: number) => void;
    t: TFunction;
}) {
    const committedValue = clampPanelOpacity(value);
    const [draft, setDraft] = React.useState<number>(committedValue);
    const [saving, setSaving] = React.useState(false);
    const [failed, setFailed] = React.useState(false);
    const gesture = React.useRef<Gesture | null>(null);
    const mounted = React.useRef(true);
    const savingRef = React.useRef(false);
    const keyboardGesture = React.useRef(false);
    const current = React.useRef({ committedValue, onSaved });
    current.current = { committedValue, onSaved };

    const finish = React.useCallback((commit: boolean) => {
        const active = gesture.current;
        if (!active) return;
        gesture.current = null;
        keyboardGesture.current = false;
        savingRef.current = true;
        if (mounted.current) setSaving(true);
        void active.finish(commit).then(savedOpacity => {
            if (typeof savedOpacity === "number") {
                current.current.onSaved?.(savedOpacity);
                if (mounted.current) setDraft(savedOpacity);
            } else if (mounted.current) {
                setDraft(current.current.committedValue);
            }
        }).catch(cause => {
            error(`Failed to finish main panel opacity preview: ${cause}`);
            if (mounted.current) {
                setDraft(current.current.committedValue);
                setFailed(true);
            }
        }).finally(() => {
            savingRef.current = false;
            if (mounted.current) setSaving(false);
        });
    }, []);

    const begin = (opacity: number) => {
        if (gesture.current || savingRef.current) return;
        const clamped = clampPanelOpacity(opacity);
        setFailed(false);
        setDraft(clamped);
        gesture.current = createPanelOpacityPreview(bridge, clamped, cause => {
            error(`Failed to preview main panel opacity: ${cause}`);
            if (mounted.current) setFailed(true);
            finish(false);
        });
    };

    React.useEffect(() => {
        if (!gesture.current && !savingRef.current) {
            setDraft(committedValue);
        }
    }, [committedValue]);

    React.useEffect(() => {
        mounted.current = true;
        const release = () => {
            const active = gesture.current;
            window.setTimeout(() => {
                if (gesture.current === active) finish(true);
            }, 0);
        };
        const cancel = () => finish(false);
        const keydown = (event: KeyboardEvent) => {
            if (event.key === "Escape" && gesture.current) {
                event.preventDefault();
                event.stopPropagation();
                cancel();
            }
        };
        const keyup = (event: KeyboardEvent) => {
            if (navigationKeys.has(event.key)) release();
        };
        const visibility = () => {
            if (document.visibilityState !== "visible") cancel();
        };
        window.addEventListener("pointerup", release);
        window.addEventListener("pointercancel", cancel);
        window.addEventListener("blur", cancel);
        window.addEventListener("keydown", keydown, true);
        window.addEventListener("keyup", keyup);
        document.addEventListener("visibilitychange", visibility);
        return () => {
            mounted.current = false;
            cancel();
            window.removeEventListener("pointerup", release);
            window.removeEventListener("pointercancel", cancel);
            window.removeEventListener("blur", cancel);
            window.removeEventListener("keydown", keydown, true);
            window.removeEventListener("keyup", keyup);
            document.removeEventListener("visibilitychange", visibility);
        };
    }, [finish]);

    const handleChange = (_event: Event, next: number | number[]) => {
        if (savingRef.current) return;
        const opacity = clampPanelOpacity(Number(next));
        if (!gesture.current) begin(opacity);
        setDraft(opacity);
        gesture.current?.update(opacity);
    };

    return (
        <SettingsRow
            labelId="settings-panel-opacity-label"
            descriptionId="settings-panel-opacity-description"
            label={t("settings.panelOpacity")}
            description={t("settings.panelOpacity.desc")}
            control={(
                <div className={styles.control}>
                    <div className={styles.sliderRow}>
                        <div className={styles.slider}>
                            <Slider
                                min={PANEL_OPACITY_MIN}
                                max={PANEL_OPACITY_MAX}
                                step={PANEL_OPACITY_STEP}
                                value={draft}
                                disabled={saving}
                                aria-labelledby="settings-panel-opacity-label"
                                slotProps={{
                                    input: {
                                        "aria-describedby": failed
                                            ? "settings-panel-opacity-error"
                                            : "settings-panel-opacity-description",
                                    },
                                }}
                                getAriaValueText={val => `${val}%`}
                                valueLabelDisplay="off"
                                onPointerDownCapture={event => {
                                    if (event.button !== 0 || savingRef.current) return;
                                    keyboardGesture.current = false;
                                    const rect = event.currentTarget.getBoundingClientRect();
                                    const opacity = rect.width > 0
                                        ? snapOpacity((event.clientX - rect.left) / rect.width)
                                        : draft;
                                    begin(opacity);
                                    if (event.target instanceof HTMLElement) {
                                        event.target.setPointerCapture?.(event.pointerId);
                                    }
                                }}
                                onKeyDownCapture={event => {
                                    if (navigationKeys.has(event.key)) {
                                        keyboardGesture.current = true;
                                        begin(draft);
                                    }
                                }}
                                onBlur={() => finish(false)}
                                onChange={handleChange}
                                onChangeCommitted={() => {
                                    if (!keyboardGesture.current) finish(true);
                                }}
                            />
                        </div>
                        <span className={styles.percent} aria-hidden="true">{draft}%</span>
                    </div>
                    {failed && (
                        <Alert id="settings-panel-opacity-error" severity="error">
                            {t("settings.panelOpacity.error")}
                        </Alert>
                    )}
                </div>
            )}
        />
    );
}
