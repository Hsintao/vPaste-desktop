import { act, cleanup, render } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import ClipboardCardPreview from "../../../src/clipboard/ClipboardCardPreview";
import { Item, ItemType } from "../../../src/clipboard/Item";

describe("card text preview stays stationary", () => {
    beforeEach(() => {
        vi.useFakeTimers();
        vi.spyOn(HTMLElement.prototype, "scrollHeight", "get").mockReturnValue(500);
        vi.spyOn(HTMLElement.prototype, "clientHeight", "get").mockReturnValue(100);
    });
    afterEach(() => {
        cleanup(); vi.useRealTimers(); vi.restoreAllMocks();
    });

    const item = new Item(1, "long-text", ItemType.Text, "long text\n".repeat(60), 1);
    const preview = (active: boolean) => <ClipboardCardPreview item={item} active={active} refreshKey={0}
        searchQuery="" mediaPlaybackReady={true} t={((key: string) => key) as never} onGifFormatChange={() => {}} />;

    it("does not auto-scroll overflowing text while active or inactive", () => {
        const view = render(preview(true));
        const element = view.getByText(/long text/);
        act(() => vi.advanceTimersByTime(10_000));
        expect(element.scrollTop).toBe(0);
        view.rerender(preview(false));
        act(() => vi.advanceTimersByTime(10_000));
        expect(element.scrollTop).toBe(0);
    });

    it("keeps overflowing rich-text previews inert and pinned to the top", () => {
        const richItem = new Item(2, "long-rich", ItemType.Text, "rich text", 1, "", "", "", 0, "", "", "<p>rich text</p>");
        const view = render(
            <ClipboardCardPreview item={richItem} active={true} refreshKey={0}
                searchQuery="" mediaPlaybackReady={true} t={((key: string) => key) as never} onGifFormatChange={() => {}} />,
        );
        const element = view.container.querySelector("[inert]") as HTMLElement | null;
        expect(element).not.toBeNull();
        act(() => vi.advanceTimersByTime(10_000));
        expect(element?.scrollTop).toBe(0);
    });
});
