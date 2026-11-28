import { convertFileSrc } from "@tauri-apps/api/core";
import { useSyncExternalStore, type SyntheticEvent } from "react";
import { getResolvedTheme, subscribeResolvedTheme, type ResolvedTheme } from "../theme";

const APPEARANCE_MARKER = "-macos-appearance.png";

export function resolveMacosSourceIconPath(path: string, theme: ResolvedTheme): string {
    return path.includes(APPEARANCE_MARKER)
        ? path.replace(APPEARANCE_MARKER, `-macos-${theme}.png`)
        : path;
}

export function useResolvedTheme(): ResolvedTheme {
    return useSyncExternalStore(subscribeResolvedTheme, getResolvedTheme);
}

export function useMacosSourceIconPath(path: string): string {
    const theme = useResolvedTheme();
    return resolveMacosSourceIconPath(path, theme);
}

export function MacosSourceIcon({ path, alt, className, onLoad }: {
    path: string;
    alt: string;
    className: string;
    onLoad: (event: SyntheticEvent<HTMLImageElement>) => void;
}) {
    const resolved = useMacosSourceIconPath(path);
    return <img className={className} src={convertFileSrc(resolved)} alt={alt} onLoad={onLoad} />;
}
