import { describe, expect, it, vi } from "vitest";
import {
    buildClipboardContextMenuOptions,
    type ClipboardContextMenuActions,
} from "../../../src/clipboard/clipboardContextMenu";
import { Item, ItemType, type ItemTag } from "../../../src/clipboard/Item";

function item(
    type: ItemType,
    {
        content = "content",
        favorite = false,
        pinned = false,
        pinnedAt = 0,
        previewContent = "",
        tags = [],
    }: {
        content?: string;
        favorite?: boolean;
        pinned?: boolean;
        pinnedAt?: number;
        previewContent?: string;
        tags?: ItemTag[];
    } = {},
) {
    return new Item(
        1,
        `hash-${type}`,
        type,
        content,
        0,
        undefined,
        previewContent,
        "",
        favorite ? 1 : 0,
        "",
        "",
        "",
        tags,
        undefined,
        false,
        undefined,
        pinned,
        pinnedAt,
    );
}

function actions(): ClipboardContextMenuActions {
    return {
        onAssignTag: vi.fn(),
        onCopyOnly: vi.fn(),
        onCopyColor: vi.fn(),
        onCopyContainingFolder: vi.fn(),
        onCreateRecordTag: vi.fn(),
        onDelete: vi.fn(),
        onEditText: vi.fn(),
        onViewImageText: vi.fn(),
        onExportImage: vi.fn(),
        onOpenContainingFolder: vi.fn(),
        onPastePlainText: vi.fn(),
        onPreview: vi.fn(),
        onRemoveAllTags: vi.fn(),
        onRemoveTag: vi.fn(),
        onToggleFavorite: vi.fn(),
        onTogglePin: vi.fn(),
    };
}

const t = (key: string) => key;

describe("favorite note menu entry", () => {
    const noted = (favorite: boolean, note: string) => new Item(
        1, "h", ItemType.Text, "c", 0, undefined, "", "", favorite ? 1 : 0,
        "", "", "", [], undefined, false, undefined, false, 0, note,
    );
    const labels = (target: Item, withHandler = true) => buildClipboardContextMenuOptions({
        actions: { ...actions(), ...(withHandler ? { onEditNote: vi.fn() } : {}) },
        colorOptions: [], currentItemTags: [], item: target, t,
    }).map(option => option.label);

    it("offers add/edit note only for favorites", () => {
        expect(labels(noted(false, ""))).not.toContain("menu.addNote");
        expect(labels(noted(true, ""))).toContain("menu.addNote");
        expect(labels(noted(true, "work"))).toContain("menu.editNote");
    });

    it("hides the note from the header once the item is no longer a favorite", () => {
        expect(noted(true, " work ").getDisplayNote()).toBe("work");
        expect(noted(false, "work").getDisplayNote()).toBe("");
        expect(noted(false, "work").getNote()).toBe("work");
    });
});

describe("buildClipboardContextMenuOptions", () => {
    it.each(Object.values(ItemType))("offers image text only for saved Image items, not %s", type => {
        const callbacks = actions();
        const target = item(type);
        const options = buildClipboardContextMenuOptions({ actions: callbacks, colorOptions: [], currentItemTags: [], item: target, t });
        const option = options.find(option => option.label === "ocr.title");
        expect(Boolean(option)).toBe(type === ItemType.Image);
        if (option) {
            expect(options[1]).toBe(option);
            void option.action?.();
            expect(callbacks.onViewImageText).toHaveBeenCalledWith(target);
            expect(option).not.toHaveProperty("shortcut");
        }
    });

    it("keeps base, favorite, text, and delete actions in their established order", () => {
        const callbacks = actions();
        const target = item(ItemType.Text, { favorite: true });
        const options = buildClipboardContextMenuOptions({
            actions: callbacks,
            colorOptions: [],
            currentItemTags: [],
            item: target,
            t,
        });

        expect(options.map(option => option.label)).toEqual([
            "menu.preview",
            "menu.editText",
            "menu.pinCard",
            "menu.removeFavorite",
            "menu.addRecordTag",
            "menu.pastePlainText",
            "menu.copyOnly",
            "menu.deleteRecord",
        ]);

        options.forEach(option => { void option.action?.(); });
        expect(callbacks.onPreview).toHaveBeenCalledWith(target);
        expect(callbacks.onEditText).toHaveBeenCalledWith(target);
        expect(options.find(option => option.label === "menu.editText")).not.toHaveProperty("shortcut");
        expect(options.find(option => option.label === "menu.pinCard")?.shortcut).toBe("P");
        expect(callbacks.onTogglePin).toHaveBeenCalledWith(target);
        expect(callbacks.onToggleFavorite).toHaveBeenCalledWith(target);
        expect(callbacks.onCreateRecordTag).toHaveBeenCalledWith(target);
        expect(callbacks.onPastePlainText).toHaveBeenCalledWith(target);
        expect(callbacks.onCopyOnly).toHaveBeenCalledWith(target);
        expect(callbacks.onDelete).toHaveBeenCalledWith(target);
    });

    it.each(Object.values(ItemType))("offers editing only for text-backed %s items", type => {
        const options = buildClipboardContextMenuOptions({ actions: actions(), colorOptions: [], currentItemTags: [], item: item(type), t });
        expect(options.some(option => option.label === "menu.editText"))
            .toBe([ItemType.Text, ItemType.TextFile, ItemType.Link, ItemType.Color].includes(type));
    });

    it("shows only assignable and currently valid assigned tags", () => {
        const callbacks = actions();
        const assigned: ItemTag = { id: 1, name: "Assigned" };
        const stale: ItemTag = { id: 99, name: "Stale" };
        const available: ItemTag = { id: 2, name: "Available" };
        const target = item(ItemType.Text, { tags: [assigned, stale] });
        const options = buildClipboardContextMenuOptions({
            actions: callbacks,
            colorOptions: [],
            currentItemTags: [assigned, available],
            item: target,
            t,
        });

        const addTags = options.find(option => option.label === "menu.addRecordTag")?.children;
        const removeTags = options.find(option => option.label === "menu.removeRecordTag")?.children;
        expect(addTags?.map(option => option.label)).toEqual(["tags.createRecord", "Available"]);
        expect(removeTags?.map(option => option.label)).toEqual(["menu.removeAllTags", "Assigned"]);
        expect(removeTags?.[0].danger).toBe(true);

        void addTags?.[1].action?.();
        void removeTags?.[1].action?.();
        expect(callbacks.onAssignTag).toHaveBeenCalledWith(target, available);
        expect(callbacks.onRemoveTag).toHaveBeenCalledWith(target, assigned);
    });

    it("adds export and folder actions for a single image file", () => {
        const callbacks = actions();
        const target = item(ItemType.File, {
            content: JSON.stringify(["C:\\Temp\\image.png"]),
        });
        const options = buildClipboardContextMenuOptions({
            actions: callbacks,
            colorOptions: [],
            currentItemTags: [],
            item: target,
            t,
        });

        expect(options.map(option => option.label)).toEqual([
            "menu.preview",
            "menu.pinCard",
            "menu.addFavorite",
            "menu.addRecordTag",
            "menu.exportImage",
            "menu.openContainingFolder",
            "menu.copyContainingFolder",
            "menu.copyOnly",
            "menu.deleteRecord",
        ]);
    });

    it("builds color conversion children and forwards only the selected value", () => {
        const callbacks = actions();
        const target = item(ItemType.Color);
        const options = buildClipboardContextMenuOptions({
            actions: callbacks,
            colorOptions: [
                { format: "HEX", value: "#3366FF" },
                { format: "RGB", value: "rgb(51, 102, 255)" },
            ],
            currentItemTags: [],
            item: target,
            t,
        });

        const conversions = options.find(option => option.label === "menu.convertColor")?.children;
        expect(conversions?.map(option => option.label)).toEqual([
            "HEX #3366FF",
            "RGB rgb(51, 102, 255)",
        ]);

        void conversions?.[1].action?.();
        expect(callbacks.onCopyColor).toHaveBeenCalledWith("rgb(51, 102, 255)");
    });

    it("shows the existing unsupported color entry when conversions are unavailable", () => {
        const options = buildClipboardContextMenuOptions({
            actions: actions(),
            colorOptions: [],
            currentItemTags: [],
            item: item(ItemType.Color),
            t,
        });

        expect(options.find(option => option.label === "menu.convertColor")?.children)
            .toEqual([expect.objectContaining({ label: "clipboard.colorUnsupported" })]);
    });

    it("renders unpin right above favorite when item is pinned", () => {
        const callbacks = actions();
        const pinnedTarget = item(ItemType.Text, { pinned: true, pinnedAt: 1234 });
        const options = buildClipboardContextMenuOptions({
            actions: callbacks,
            colorOptions: [],
            currentItemTags: [],
            item: pinnedTarget,
            t,
        });

        const unpinIndex = options.findIndex(option => option.label === "menu.unpinCard");
        const favIndex = options.findIndex(option => option.label === "menu.addFavorite");
        expect(unpinIndex).toBeGreaterThan(0);
        expect(favIndex).toBe(unpinIndex + 1);
        expect(options[unpinIndex].shortcut).toBe("P");
        void options[unpinIndex].action?.();
        expect(callbacks.onTogglePin).toHaveBeenCalledWith(pinnedTarget);
    });
});
