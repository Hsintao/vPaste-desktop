import { cleanup, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Item, ItemType } from "../../../src/clipboard/Item";
import ClipboardCardPreview, { releaseHistoryMediaResources } from "../../../src/clipboard/ClipboardCardPreview";

const { invokeMock } = vi.hoisted(() => ({
    invokeMock: vi.fn(),
}));

vi.mock("@tauri-apps/api/core", () => ({
    convertFileSrc: (path: string) => `asset://${path}`,
    invoke: invokeMock,
}));

describe("ClipboardCardPreview link cards", () => {
    beforeEach(() => {
        invokeMock.mockReset();
        releaseHistoryMediaResources();
        invokeMock.mockImplementation(async (command: string) => {
            if (command === "resolve_history_media") {
                return {
                    assetPath: "/cache/link-thumb.png",
                    metadata: {
                        width: 640,
                        height: 360,
                        isGif: false,
                        sourceBytes: 2048,
                        previewLimited: false,
                        animationLimited: false,
                    },
                };
            }
            return null;
        });
    });

    afterEach(() => {
        cleanup();
    });

    it("renders the media placeholder when link auto preview is enabled", () => {
        const item = new Item(
            1,
            "link-enabled",
            ItemType.Link,
            "http://81.70.236.116:5174",
            Date.now(),
        );
        const { container } = render(
            <ClipboardCardPreview
                item={item}
                active={false}
                refreshKey={0}
                searchQuery=""
                mediaPlaybackReady={false}
                linkAutoPreview={true}
                t={key => key}
                onGifFormatChange={vi.fn()}
            />,
        );

        expect(container.querySelector('[class*="link-preview-media"]')).not.toBeNull();
        expect(screen.getByText("81.70.236.116:5174")).toBeInTheDocument();
        expect(screen.getByText("http://81.70.236.116:5174")).toBeInTheDocument();
    });

    it("removes the media block and skips loading cached link thumbnails when link auto preview is disabled", async () => {
        const item = new Item(
            2,
            "link-disabled",
            ItemType.Link,
            "http://81.70.236.116:5174|||/tmp/cached-preview.png|||81.70.236.116",
            Date.now(),
        );
        const { container, rerender } = render(
            <ClipboardCardPreview
                item={item}
                active={false}
                refreshKey={0}
                searchQuery=""
                mediaPlaybackReady={false}
                linkAutoPreview={false}
                t={key => key}
                onGifFormatChange={vi.fn()}
            />,
        );

        expect(container.querySelector('[class*="link-preview-media"]')).toBeNull();
        expect(container.querySelector('[class*="compact"]')).not.toBeNull();
        expect(screen.getByText("81.70.236.116")).toBeInTheDocument();
        expect(screen.getByText("http://81.70.236.116:5174")).toBeInTheDocument();
        expect(invokeMock).not.toHaveBeenCalled();

        rerender(
            <ClipboardCardPreview
                item={item}
                active={false}
                refreshKey={0}
                searchQuery=""
                mediaPlaybackReady={false}
                linkAutoPreview={true}
                t={key => key}
                onGifFormatChange={vi.fn()}
            />,
        );

        expect(container.querySelector('[class*="link-preview-media"]')).not.toBeNull();
        await waitFor(() => {
            expect(invokeMock).toHaveBeenCalledWith("resolve_history_media", expect.objectContaining({
                path: "/tmp/cached-preview.png",
            }));
        });
    });
});
