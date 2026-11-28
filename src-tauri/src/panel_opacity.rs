use std::sync::atomic::{AtomicBool, AtomicU64, AtomicU8, Ordering};
use std::sync::Mutex;

use tauri::{Emitter, Manager};

use crate::{auxiliary_windows, config, panel_size};

pub const DEFAULT_PANEL_OPACITY: u8 = 35;

static PREVIEW_OPACITY: AtomicU8 = AtomicU8::new(DEFAULT_PANEL_OPACITY);
static PREVIEWING: AtomicBool = AtomicBool::new(false);
static NEXT_SESSION: AtomicU64 = AtomicU64::new(0);
static SESSION: Mutex<Option<u64>> = Mutex::new(None);

pub fn clamp(opacity: u8) -> u8 {
    opacity.min(100)
}

pub fn current() -> u8 {
    if is_previewing() {
        clamp(PREVIEW_OPACITY.load(Ordering::SeqCst))
    } else {
        clamp(config::get().clipboard_panel_opacity)
    }
}

pub fn fraction() -> f64 {
    f64::from(current()) / 100.0
}

pub fn is_previewing() -> bool {
    PREVIEWING.load(Ordering::SeqCst)
}

fn apply_opacity_begin(
    app: &tauri::AppHandle,
    source: &tauri::WebviewWindow,
    opacity: u8,
) -> Result<Option<tauri::WebviewWindow>, String> {
    let opacity = clamp(opacity);
    PREVIEW_OPACITY.store(opacity, Ordering::SeqCst);

    #[cfg(all(target_os = "windows", feature = "winui"))]
    if crate::main_panel_mode::winui() {
        let monitor = crate::source_window_monitor(source)
            .or_else(|| source.current_monitor().ok().flatten());
        let scale = panel_size::use_configured_size(monitor.as_ref()).scale();
        crate::winui_panel::apply_behavior()?;
        crate::winui_panel::show_size_preview(source, scale)?;
        return Ok(None);
    }

    #[cfg(target_os = "macos")]
    if crate::main_panel_mode::native() {
        crate::native_panel::show_default(app.clone())?;
        return Ok(None);
    }

    let window = app
        .get_webview_window("clipboard")
        .ok_or("Main panel is unavailable")?;
    let monitor = crate::source_window_monitor(source)
        .or_else(|| source.current_monitor().ok().flatten());
    let scale = panel_size::use_configured_size(monitor.as_ref()).scale();
    let bounds = monitor
        .as_ref()
        .map(crate::screen_bounds_from_monitor)
        .unwrap_or_else(|| crate::screen_bounds(source));
    let layout = crate::clipboard_window_layout(bounds, scale);
    #[cfg(target_os = "macos")]
    crate::panel_animation::macos::set_fraction(&window, 0.0)?;
    window.set_focusable(false).map_err(|err| err.to_string())?;
    window
        .set_ignore_cursor_events(true)
        .map_err(|err| err.to_string())?;
    window.set_zoom(scale).map_err(|err| err.to_string())?;
    crate::set_window_size_for_scale(&window, layout.width, layout.height, layout.scale_factor)?;
    crate::set_window_position_for_scale(&window, layout.x, layout.target_y, layout.scale_factor)?;
    crate::ui_text_scale::remember(&window, layout.content_scale);
    let _ = window.emit("clipboard-panel-opacity-changed", opacity);
    panel_size::show_without_activation(&window, source)?;
    Ok(Some(window))
}

fn apply_opacity_update(app: &tauri::AppHandle, opacity: u8) -> Result<(), String> {
    let opacity = clamp(opacity);
    PREVIEW_OPACITY.store(opacity, Ordering::SeqCst);

    #[cfg(all(target_os = "windows", feature = "winui"))]
    if crate::main_panel_mode::winui() {
        return crate::winui_panel::apply_behavior();
    }

    #[cfg(target_os = "macos")]
    if crate::main_panel_mode::native() {
        return crate::native_panel::set_background_opacity(app, f64::from(opacity) / 100.0);
    }

    if let Some(window) = app.get_webview_window("clipboard") {
        let _ = window.emit("clipboard-panel-opacity-changed", opacity);
    }
    Ok(())
}

fn finish(
    app: &tauri::AppHandle,
    expected_session: Option<u64>,
    commit: Option<u8>,
) -> Result<u8, String> {
    let _transition = crate::CLIPBOARD_WINDOW_TRANSITION_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let mut session = SESSION
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    if session.is_none() {
        return Ok(clamp(config::get().clipboard_panel_opacity));
    }
    if expected_session.is_some_and(|expected| Some(expected) != *session) {
        return Err("Panel opacity preview was superseded".into());
    }
    *session = None;
    PREVIEWING.store(false, Ordering::SeqCst);
    drop(session);

    #[cfg(target_os = "macos")]
    if crate::main_panel_mode::native() {
        crate::native_panel::close_preview(app)?;
        crate::CLIPBOARD_VISIBLE.store(false, Ordering::SeqCst);
        crate::background_resources::set_visible(app, false);
    }
    #[cfg(all(target_os = "windows", feature = "winui"))]
    let hidden = if crate::main_panel_mode::winui() {
        crate::winui_panel::finish_size_preview().map(|was_visible| {
            crate::CLIPBOARD_VISIBLE.store(was_visible, Ordering::SeqCst);
            crate::background_resources::set_visible(app, was_visible);
        })
    } else {
        panel_size::finish_webview_preview(app)
    };
    #[cfg(not(all(target_os = "windows", feature = "winui")))]
    let hidden = panel_size::finish_webview_preview(app);

    let saved = match commit.map(clamp) {
        Some(opacity) if hidden.is_ok() => config::try_update(|cfg| {
            cfg.clipboard_panel_opacity = opacity;
        })
        .map(Some),
        _ => Ok(None),
    };

    let effective = clamp(config::get().clipboard_panel_opacity);
    PREVIEW_OPACITY.store(effective, Ordering::SeqCst);
    if let Some(window) = app.get_webview_window("clipboard") {
        let _ = window.emit("clipboard-panel-opacity-changed", effective);
    }
    #[cfg(all(target_os = "windows", feature = "winui"))]
    if crate::main_panel_mode::winui() {
        if let Err(err) = crate::winui_panel::apply_behavior() {
            log::error!("Failed to restore WinUI panel opacity: {err}");
        }
    }

    hidden?;
    if let Some(saved) = saved? {
        let _ = app.emit("clipboard-behavior-config-changed", saved);
    }
    Ok(effective)
}

pub fn cancel(app: &tauri::AppHandle) {
    if is_previewing() {
        if let Err(err) = finish(app, None, None) {
            log::error!("Failed to cancel panel opacity preview: {err}");
        }
    }
}

#[tauri::command]
pub async fn begin_clipboard_opacity_preview(
    source_window: tauri::WebviewWindow,
    opacity: u8,
) -> Result<u64, String> {
    panel_size::validate_source(&source_window)?;
    let app = source_window.app_handle().clone();
    auxiliary_windows::on_main_thread(app.clone(), move || {
        panel_size::validate_source(&source_window)?;
        if crate::ONBOARDING_ACTIVE.load(Ordering::SeqCst) {
            return Err("Finish onboarding before previewing panel opacity".into());
        }
        if !source_window.is_focused().unwrap_or(false) {
            return Err("Focus the settings window before previewing panel opacity".into());
        }
        if panel_size::is_previewing() {
            return Err("A panel size preview is already active".into());
        }
        let _transition = crate::CLIPBOARD_WINDOW_TRANSITION_LOCK
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let mut session = SESSION
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if session.is_some() {
            return Err("A panel opacity preview is already active".into());
        }
        let id = NEXT_SESSION.fetch_add(1, Ordering::SeqCst) + 1;
        *session = Some(id);
        PREVIEWING.store(true, Ordering::SeqCst);
        crate::CLIPBOARD_WINDOW_GENERATION.fetch_add(1, Ordering::SeqCst);
        crate::CLIPBOARD_HIDING.store(false, Ordering::SeqCst);
        drop(session);

        match apply_opacity_begin(&app, &source_window, opacity) {
            Ok(window) => {
                crate::CLIPBOARD_VISIBLE.store(true, Ordering::SeqCst);
                crate::background_resources::set_visible(&app, true);
                if let Some(window) = window {
                    let _ = window.emit("window-show", Option::<serde_json::Value>::None);
                    let _ = window.emit("window-show-complete", ());
                }
                Ok(id)
            }
            Err(err) => {
                drop(_transition);
                cancel(&app);
                Err(err)
            }
        }
    })
    .await
}

#[tauri::command]
pub async fn update_clipboard_opacity_preview(
    source_window: tauri::WebviewWindow,
    session_id: u64,
    opacity: u8,
) -> Result<(), String> {
    panel_size::validate_source(&source_window)?;
    let app = source_window.app_handle().clone();
    auxiliary_windows::on_main_thread(app.clone(), move || {
        panel_size::validate_source(&source_window)?;
        let _transition = crate::CLIPBOARD_WINDOW_TRANSITION_LOCK
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let session = SESSION
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if *session != Some(session_id) {
            return Err("Panel opacity preview is no longer active".into());
        }
        drop(session);
        apply_opacity_update(&app, opacity)
    })
    .await
}

#[tauri::command]
pub async fn finish_clipboard_opacity_preview(
    source_window: tauri::WebviewWindow,
    session_id: u64,
    opacity: Option<u8>,
) -> Result<u8, String> {
    let app = source_window.app_handle().clone();
    auxiliary_windows::on_main_thread(app.clone(), move || {
        finish(&app, Some(session_id), opacity)
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clamps_panel_opacity_to_valid_percentage_range() {
        assert_eq!(clamp(0), 0);
        assert_eq!(clamp(35), 35);
        assert_eq!(clamp(100), 100);
        assert_eq!(clamp(180), 100);
        assert_eq!(clamp(u8::MAX), 100);
    }

    #[test]
    fn default_opacity_matches_existing_backdrop_baseline() {
        assert_eq!(DEFAULT_PANEL_OPACITY, 35);
        assert_eq!(config::Config::default().clipboard_panel_opacity, 35);
    }
}
