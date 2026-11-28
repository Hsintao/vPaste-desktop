import { describe, expect, it } from "vitest";
import { formatShortcutLabel, getModifierDisplayLabel } from "../../src/shortcutDisplay";

describe("shortcut display labels", () => {
    it("shows the Windows key as Win on Windows", () => {
        expect(formatShortcutLabel("Command+Shift+V", false)).toBe("Win + Shift + V");
        expect(formatShortcutLabel("Meta+V", false)).toBe("Win + V");
        expect(formatShortcutLabel("Super+V", false)).toBe("Win + V");
        expect(getModifierDisplayLabel("cmd", false)).toBe("Win");
    });

    it("keeps Command on macOS", () => {
        expect(formatShortcutLabel("Command+Shift+V", true)).toBe("Command + Shift + V");
        expect(formatShortcutLabel("Super+V", true)).toBe("Command + V");
    });
});

describe("Windows-key shortcut labels", () => {
    it.each(["Command", "Meta", "Cmd", "Super", "Win", "Windows"])("shows the persisted %s alias as Win on Windows", modifier => {
        expect(formatShortcutLabel(`${modifier}+V`, false)).toBe("Win + V");
        expect(formatShortcutLabel(`${modifier}+V`, true)).toBe("Command + V");
    });
});

describe("macOS double-Command shortcut labels", () => {
    it("formats Left and Right double-Command with English defaults", () => {
        expect(formatShortcutLabel("DoubleCommandLeft", true)).toBe("Left ⌘ ×2");
        expect(formatShortcutLabel("DoubleCommandRight", true)).toBe("Right ⌘ ×2");
    });

    it("formats Left and Right double-Command using locale translations", () => {
        const zh: Record<string, string> = {
            "settings.shortcuts.key.doubleCommandLeft": "左 ⌘ ×2",
            "settings.shortcuts.key.doubleCommandRight": "右 ⌘ ×2",
        };
        const tZh = (key: string) => zh[key] ?? key;
        expect(formatShortcutLabel("DoubleCommandLeft", true, tZh)).toBe("左 ⌘ ×2");
        expect(formatShortcutLabel("DoubleCommandRight", true, tZh)).toBe("右 ⌘ ×2");
        // Falls back cleanly when translator echoes the key verbatim.
        expect(formatShortcutLabel("DoubleCommandLeft", true, key => key)).toBe("Left ⌘ ×2");
    });
});
