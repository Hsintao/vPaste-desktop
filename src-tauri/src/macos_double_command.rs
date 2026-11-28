//! macOS double-tap Left/Right Command global shortcut detection.
//!
//! Strictly requires macOS Accessibility permission and uses a listen-only
//! `CGEventTap` observing `flagsChanged`, `keyDown`, and mouse down events so
//! everyday `Cmd+C`/`Cmd+V`/`Cmd+Click` sequences never trigger false positives.

use std::sync::{Condvar, Mutex};
#[cfg(target_os = "macos")]
use std::time::Duration;

pub const MAX_TAP_HOLD_MS: u64 = 250;
pub const MAX_DOUBLE_TAP_GAP_MS: u64 = 350;
pub const TRIGGER_COOLDOWN_MS: u64 = 200;

pub const VK_LEFT_COMMAND: u16 = 55; // 0x37 (kVK_Command)
pub const VK_RIGHT_COMMAND: u16 = 54; // 0x36 (kVK_RightCommand)

// IOKit / CoreGraphics modifier flags.
pub const NX_DEVICELCMDKEYMASK: u64 = 0x0000_0008;
pub const NX_DEVICERCMDKEYMASK: u64 = 0x0000_0010;
pub const FLAG_SHIFT: u64 = 0x0002_0000;
pub const FLAG_CONTROL: u64 = 0x0004_0000;
pub const FLAG_ALTERNATE: u64 = 0x0008_0000;
pub const FLAG_COMMAND: u64 = 0x0010_0000;
pub const FLAG_SECONDARY_FN: u64 = 0x0080_0000;
const OTHER_MODIFIERS_MASK: u64 = FLAG_SHIFT | FLAG_CONTROL | FLAG_ALTERNATE | FLAG_SECONDARY_FN;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CommandSide {
    Left,
    Right,
}

impl CommandSide {
    pub fn policy_key(self) -> &'static str {
        match self {
            Self::Left => "double_command_left",
            Self::Right => "double_command_right",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ShortcutSlot {
    MainWindow,
    PasteQueue,
}

pub fn parse_double_command_shortcut(value: &str) -> Option<CommandSide> {
    match value.trim().to_ascii_lowercase().as_str() {
        "doublecommandleft" | "double_command_left" => Some(CommandSide::Left),
        "doublecommandright" | "double_command_right" => Some(CommandSide::Right),
        _ => None,
    }
}

/// Decodes raw macOS `CGEventFlags` into left/right Command pressed states and
/// whether any non-Command modifier is held.
pub fn decode_modifier_flags(flags: u64, key_code: Option<u16>) -> (bool, bool, bool) {
    let other_modifiers_down = (flags & OTHER_MODIFIERS_MASK) != 0;
    let command_active = (flags & FLAG_COMMAND) != 0;
    if !command_active {
        return (false, false, other_modifiers_down);
    }

    let device_bits = flags & (NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK);
    if device_bits != 0 {
        return (
            (flags & NX_DEVICELCMDKEYMASK) != 0,
            (flags & NX_DEVICERCMDKEYMASK) != 0,
            other_modifiers_down,
        );
    }

    match key_code {
        Some(VK_LEFT_COMMAND) => (true, false, other_modifiers_down),
        Some(VK_RIGHT_COMMAND) => (false, true, other_modifiers_down),
        _ => (false, false, other_modifiers_down),
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum DetectorPhase {
    Idle,
    FirstDown { side: CommandSide, down_ms: u64 },
    FirstUp { side: CommandSide, up_ms: u64 },
    SecondDown { side: CommandSide, down_ms: u64 },
    Invalidated,
}

#[derive(Debug)]
pub struct DoubleCommandDetector {
    phase: DetectorPhase,
    prev_left_down: bool,
    prev_right_down: bool,
    last_trigger_ms: Option<u64>,
}

impl Default for DoubleCommandDetector {
    fn default() -> Self {
        Self::new()
    }
}

impl DoubleCommandDetector {
    pub const fn new() -> Self {
        Self {
            phase: DetectorPhase::Idle,
            prev_left_down: false,
            prev_right_down: false,
            last_trigger_ms: None,
        }
    }

    pub fn reset(&mut self) {
        self.phase = DetectorPhase::Idle;
        self.prev_left_down = false;
        self.prev_right_down = false;
        self.last_trigger_ms = None;
    }

    pub fn on_flags_changed(
        &mut self,
        left_down: bool,
        right_down: bool,
        other_modifiers_down: bool,
        now_ms: u64,
    ) -> Option<CommandSide> {
        let prev_left = self.prev_left_down;
        let prev_right = self.prev_right_down;
        self.prev_left_down = left_down;
        self.prev_right_down = right_down;

        if other_modifiers_down || (left_down && right_down) {
            self.phase = DetectorPhase::Invalidated;
            return None;
        }

        if !left_down && !right_down {
            // Ignore non-Command flag changes (e.g. CapsLock) while idle or waiting.
            if !prev_left && !prev_right {
                if self.phase == DetectorPhase::Invalidated {
                    self.phase = DetectorPhase::Idle;
                }
                return None;
            }

            if self.phase == DetectorPhase::Invalidated {
                self.phase = DetectorPhase::Idle;
                return None;
            }

            let released_side = match (prev_left, prev_right) {
                (true, false) => CommandSide::Left,
                (false, true) => CommandSide::Right,
                _ => {
                    self.phase = DetectorPhase::Idle;
                    return None;
                }
            };

            return self.handle_release(released_side, now_ms);
        }

        // Exactly one Command key is now held and no other modifier is held.
        let active_side = if left_down {
            CommandSide::Left
        } else {
            CommandSide::Right
        };

        // Ignore duplicate flagsChanged events where the same Command side stayed down.
        if (prev_left, prev_right) == (left_down, right_down) {
            return None;
        }

        // Transitioning from both down to one down, or directly switching sides
        // without releasing first, is not a clean tap.
        if prev_left || prev_right || self.phase == DetectorPhase::Invalidated {
            self.phase = DetectorPhase::Invalidated;
            return None;
        }

        self.handle_press(active_side, now_ms);
        None
    }

    pub fn on_interrupt(&mut self) {
        if self.prev_left_down
            || self.prev_right_down
            || matches!(
                self.phase,
                DetectorPhase::FirstDown { .. } | DetectorPhase::SecondDown { .. }
            )
        {
            self.phase = DetectorPhase::Invalidated;
        } else {
            self.phase = DetectorPhase::Idle;
        }
    }

    fn handle_press(&mut self, side: CommandSide, now_ms: u64) {
        if let Some(last_trigger) = self.last_trigger_ms {
            if now_ms.saturating_sub(last_trigger) < TRIGGER_COOLDOWN_MS {
                self.phase = DetectorPhase::Invalidated;
                return;
            }
        }

        match self.phase {
            DetectorPhase::FirstUp {
                side: prev_side,
                up_ms,
            } if prev_side == side && now_ms.saturating_sub(up_ms) <= MAX_DOUBLE_TAP_GAP_MS => {
                self.phase = DetectorPhase::SecondDown {
                    side,
                    down_ms: now_ms,
                };
            }
            _ => {
                self.phase = DetectorPhase::FirstDown {
                    side,
                    down_ms: now_ms,
                };
            }
        }
    }

    fn handle_release(&mut self, side: CommandSide, now_ms: u64) -> Option<CommandSide> {
        match self.phase {
            DetectorPhase::FirstDown {
                side: down_side,
                down_ms,
            } if down_side == side && now_ms.saturating_sub(down_ms) <= MAX_TAP_HOLD_MS => {
                self.phase = DetectorPhase::FirstUp {
                    side,
                    up_ms: now_ms,
                };
                None
            }
            DetectorPhase::SecondDown {
                side: down_side,
                down_ms,
            } if down_side == side && now_ms.saturating_sub(down_ms) <= MAX_TAP_HOLD_MS => {
                self.phase = DetectorPhase::Idle;
                self.last_trigger_ms = Some(now_ms);
                Some(side)
            }
            _ => {
                self.phase = DetectorPhase::Idle;
                None
            }
        }
    }
}

#[derive(Debug, Default)]
struct Bindings {
    main_window: Option<CommandSide>,
    paste_queue: Option<CommandSide>,
}

impl Bindings {
    fn set(&mut self, slot: ShortcutSlot, side: Option<CommandSide>) {
        match slot {
            ShortcutSlot::MainWindow => self.main_window = side,
            ShortcutSlot::PasteQueue => self.paste_queue = side,
        }
    }

    fn is_any_active(&self) -> bool {
        self.main_window.is_some() || self.paste_queue.is_some()
    }

    fn matched_slot(&self, side: CommandSide) -> Option<ShortcutSlot> {
        if self.main_window == Some(side) {
            Some(ShortcutSlot::MainWindow)
        } else if self.paste_queue == Some(side) {
            Some(ShortcutSlot::PasteQueue)
        } else {
            None
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ActivationState {
    Active,
    PendingPermission,
    Inactive,
}

#[derive(Debug)]
struct SlotActivationController<T> {
    bindings: Bindings,
    detector: DoubleCommandDetector,
    tap: Option<T>,
}

impl<T> SlotActivationController<T> {
    const fn new() -> Self {
        Self {
            bindings: Bindings {
                main_window: None,
                paste_queue: None,
            },
            detector: DoubleCommandDetector::new(),
            tap: None,
        }
    }

    fn status(&self) -> ActivationState {
        if !self.bindings.is_any_active() {
            ActivationState::Inactive
        } else if self.tap.is_some() {
            ActivationState::Active
        } else {
            ActivationState::PendingPermission
        }
    }

    fn prepare_set_slot(
        &mut self,
        slot: ShortcutSlot,
        side: Option<CommandSide>,
    ) -> (bool, Option<T>) {
        self.bindings.set(slot, side);
        self.detector.reset();
        let should_run = self.bindings.is_any_active();
        let existing = if !should_run { self.tap.take() } else { None };
        (should_run, existing)
    }

    fn prepare_startup_slot(&mut self, slot: ShortcutSlot, side: CommandSide) {
        self.bindings.set(slot, Some(side));
        self.detector.reset();
    }

    fn finish_tap_start(&mut self, tap: T) -> Option<T> {
        if self.bindings.is_any_active() && self.tap.is_none() {
            self.tap = Some(tap);
            None
        } else {
            Some(tap)
        }
    }

    fn clear_all(&mut self) -> Option<T> {
        self.bindings = Bindings::default();
        self.detector.reset();
        self.tap.take()
    }
}

#[cfg(any(target_os = "macos", test))]
fn set_slot_with<T>(
    state: &Mutex<SlotActivationController<T>>,
    slot: ShortcutSlot,
    side: Option<CommandSide>,
    has_permission: impl FnOnce() -> bool,
    start_tap: impl FnOnce() -> Result<T, String>,
    stop_tap: impl Fn(T),
) -> Result<ActivationState, String> {
    if side.is_some() && !has_permission() {
        return Err("需要先在系统设置中授予辅助功能权限，才能启用双击 Command 快捷键".to_string());
    }

    let (should_run, existing_tap, already_running) = {
        let mut guard = state.lock().unwrap_or_else(|e| e.into_inner());
        let (should_run, existing) = guard.prepare_set_slot(slot, side);
        let already_running = guard.tap.is_some();
        (should_run, existing, already_running)
    };

    if let Some(tap) = existing_tap {
        stop_tap(tap);
    }

    if !should_run {
        return Ok(ActivationState::Inactive);
    }
    if already_running {
        return Ok(ActivationState::Active);
    }

    let tap = match start_tap() {
        Ok(tap) => tap,
        Err(err) => {
            let mut guard = state.lock().unwrap_or_else(|e| e.into_inner());
            guard.bindings.set(slot, None);
            return Err(err);
        }
    };

    let (stale_tap, status) = {
        let mut guard = state.lock().unwrap_or_else(|e| e.into_inner());
        let stale = guard.finish_tap_start(tap);
        (stale, guard.status())
    };
    if let Some(stale) = stale_tap {
        stop_tap(stale);
    }
    Ok(status)
}

#[cfg(any(target_os = "macos", test))]
fn try_activate_pending_with<T>(
    state: &Mutex<SlotActivationController<T>>,
    has_permission: impl FnOnce() -> bool,
    start_tap: impl FnOnce() -> Result<T, String>,
    stop_tap: impl FnOnce(T),
    on_start_error: impl FnOnce(&str),
) -> ActivationState {
    let initial = {
        let guard = state.lock().unwrap_or_else(|e| e.into_inner());
        guard.status()
    };
    if initial != ActivationState::PendingPermission {
        return initial;
    }

    if !has_permission() {
        return ActivationState::PendingPermission;
    }

    let tap = match start_tap() {
        Ok(tap) => tap,
        Err(err) => {
            on_start_error(&err);
            let guard = state.lock().unwrap_or_else(|e| e.into_inner());
            return guard.status();
        }
    };

    let (stale_tap, status) = {
        let mut guard = state.lock().unwrap_or_else(|e| e.into_inner());
        let stale = guard.finish_tap_start(tap);
        (stale, guard.status())
    };
    if let Some(stale) = stale_tap {
        stop_tap(stale);
    }
    status
}

#[cfg(target_os = "macos")]
type PlatformTap = macos_impl::ActiveEventTap;
#[cfg(not(target_os = "macos"))]
type PlatformTap = ();

static CONTROLLER: Mutex<SlotActivationController<PlatformTap>> =
    Mutex::new(SlotActivationController::new());
static RUNTIME: Mutex<RuntimeHooks> = Mutex::new(RuntimeHooks::new());

struct RuntimeHooks {
    #[cfg(target_os = "macos")]
    app: Option<tauri::AppHandle>,
    #[cfg(target_os = "macos")]
    trigger_handler: Option<fn(&tauri::AppHandle, ShortcutSlot)>,
}

impl RuntimeHooks {
    const fn new() -> Self {
        Self {
            #[cfg(target_os = "macos")]
            app: None,
            #[cfg(target_os = "macos")]
            trigger_handler: None,
        }
    }
}

#[cfg(target_os = "macos")]
struct WatcherState {
    running: bool,
    generation: u64,
}

#[cfg(target_os = "macos")]
static WATCHER_STATE: (Mutex<WatcherState>, Condvar) = (
    Mutex::new(WatcherState {
        running: false,
        generation: 0,
    }),
    Condvar::new(),
);

#[cfg(target_os = "macos")]
fn cancel_permission_watcher() {
    let mut watcher = WATCHER_STATE.0.lock().unwrap_or_else(|e| e.into_inner());
    watcher.generation = watcher.generation.wrapping_add(1);
    watcher.running = false;
    WATCHER_STATE.1.notify_all();
}

#[cfg(target_os = "macos")]
fn ensure_permission_watcher_started() {
    let my_gen = {
        let mut watcher = WATCHER_STATE.0.lock().unwrap_or_else(|e| e.into_inner());
        if watcher.running {
            return;
        }
        watcher.running = true;
        watcher.generation
    };

    if let Err(err) = std::thread::Builder::new()
        .name("macos-double-cmd-perm-watch".to_string())
        .spawn(move || loop {
            if try_activate_pending() {
                let mut watcher = WATCHER_STATE.0.lock().unwrap_or_else(|e| e.into_inner());
                if watcher.generation == my_gen {
                    watcher.running = false;
                }
                break;
            }
            let still_pending = {
                let guard = CONTROLLER.lock().unwrap_or_else(|e| e.into_inner());
                guard.status() == ActivationState::PendingPermission
            };
            let mut watcher = WATCHER_STATE.0.lock().unwrap_or_else(|e| e.into_inner());
            if !still_pending || watcher.generation != my_gen {
                if watcher.generation == my_gen {
                    watcher.running = false;
                }
                break;
            }
            let (guard, _) = WATCHER_STATE
                .1
                .wait_timeout(watcher, Duration::from_secs(1))
                .unwrap_or_else(|e| e.into_inner());
            if guard.generation != my_gen {
                break;
            }
        })
    {
        log::warn!("Failed to start macOS Accessibility permission watcher: {err}");
        let mut watcher = WATCHER_STATE.0.lock().unwrap_or_else(|e| e.into_inner());
        if watcher.generation == my_gen {
            watcher.running = false;
        }
    }
}

#[cfg(target_os = "macos")]
pub fn install_handler(handler: fn(&tauri::AppHandle, ShortcutSlot)) {
    let mut runtime = RUNTIME.lock().unwrap_or_else(|e| e.into_inner());
    runtime.trigger_handler = Some(handler);
}

#[cfg(target_os = "macos")]
pub fn has_accessibility_permission() -> bool {
    macos_impl::has_accessibility_permission()
}

#[cfg(target_os = "macos")]
pub fn set_slot(
    app: &tauri::AppHandle,
    slot: ShortcutSlot,
    side: Option<CommandSide>,
) -> Result<(), String> {
    {
        let mut runtime = RUNTIME.lock().unwrap_or_else(|e| e.into_inner());
        runtime.app = Some(app.clone());
    }

    let status = set_slot_with(
        &CONTROLLER,
        slot,
        side,
        macos_impl::has_accessibility_permission,
        macos_impl::start_event_tap,
        macos_impl::stop_event_tap,
    )?;

    if status != ActivationState::PendingPermission {
        cancel_permission_watcher();
    }
    Ok(())
}

#[cfg(target_os = "macos")]
pub fn register_startup_slot(
    app: &tauri::AppHandle,
    slot: ShortcutSlot,
    side: CommandSide,
) -> Result<bool, String> {
    {
        let mut runtime = RUNTIME.lock().unwrap_or_else(|e| e.into_inner());
        runtime.app = Some(app.clone());
    }
    {
        let mut guard = CONTROLLER.lock().unwrap_or_else(|e| e.into_inner());
        guard.prepare_startup_slot(slot, side);
    }

    if try_activate_pending() {
        return Ok(true);
    }

    log::info!(
        "macOS double-Command shortcut ({:?}) deferred until Accessibility permission is granted",
        side
    );
    ensure_permission_watcher_started();
    Ok(false)
}

#[cfg(target_os = "macos")]
pub fn try_activate_pending() -> bool {
    let status = try_activate_pending_with(
        &CONTROLLER,
        macos_impl::has_accessibility_permission,
        macos_impl::start_event_tap,
        macos_impl::stop_event_tap,
        |err| {
            log::warn!("Deferred macOS double-Command tap start failed; will retry: {err}");
        },
    );
    if status == ActivationState::Active {
        cancel_permission_watcher();
        true
    } else {
        false
    }
}

#[cfg(target_os = "macos")]
pub fn shutdown() {
    cancel_permission_watcher();
    let tap = {
        let mut guard = CONTROLLER.lock().unwrap_or_else(|e| e.into_inner());
        guard.clear_all()
    };
    if let Some(tap) = tap {
        macos_impl::stop_event_tap(tap);
    }
}

#[cfg(target_os = "macos")]
fn dispatch_flags_changed(flags: u64, key_code: Option<u16>, now_ms: u64) {
    let (left_down, right_down, other_modifiers_down) = decode_modifier_flags(flags, key_code);
    let slot = {
        let mut guard = CONTROLLER.lock().unwrap_or_else(|e| e.into_inner());
        guard
            .detector
            .on_flags_changed(left_down, right_down, other_modifiers_down, now_ms)
            .and_then(|side| guard.bindings.matched_slot(side))
    };

    let trigger = slot.and_then(|slot| {
        let runtime = RUNTIME.lock().unwrap_or_else(|e| e.into_inner());
        Some((runtime.app.clone()?, slot, runtime.trigger_handler?))
    });

    if let Some((app, slot, handler)) = trigger {
        // Dispatch off the event tap callback thread so the system never times
        // out the tap while toggling the panel or paste queue.
        tauri::async_runtime::spawn(async move {
            handler(&app, slot);
        });
    }
}

#[cfg(target_os = "macos")]
fn dispatch_interrupt() {
    let mut guard = CONTROLLER.lock().unwrap_or_else(|e| e.into_inner());
    guard.detector.on_interrupt();
}

#[cfg(target_os = "macos")]
mod macos_impl {
    use super::{dispatch_flags_changed, dispatch_interrupt};
    use log::info;
    use std::ffi::c_void;
    use std::sync::{
        atomic::{AtomicPtr, Ordering},
        mpsc, OnceLock,
    };
    use std::time::{Duration, Instant};

    pub struct ActiveEventTap {
        tap: usize,
        run_loop: usize,
    }

    static EPOCH: OnceLock<Instant> = OnceLock::new();
    static ACTIVE_EVENT_TAP: AtomicPtr<c_void> = AtomicPtr::new(std::ptr::null_mut());

    fn now_ms() -> u64 {
        EPOCH.get_or_init(Instant::now).elapsed().as_millis() as u64
    }

    type EventTapCallback = unsafe extern "C" fn(
        proxy: *mut c_void,
        event_type: u32,
        event: *mut c_void,
        user_info: *mut c_void,
    ) -> *mut c_void;

    #[link(name = "ApplicationServices", kind = "framework")]
    extern "C" {
        fn CGEventTapCreate(
            tap: u32,
            place: u32,
            options: u32,
            events_of_interest: u64,
            callback: EventTapCallback,
            user_info: *mut c_void,
        ) -> *mut c_void;
        fn CGEventTapEnable(tap: *mut c_void, enable: bool);
        fn CGEventGetIntegerValueField(event: *mut c_void, field: u32) -> i64;
        fn CGEventGetFlags(event: *mut c_void) -> u64;
        fn AXIsProcessTrusted() -> u8;
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        fn CFMachPortCreateRunLoopSource(
            allocator: *const c_void,
            tap: *mut c_void,
            order: i64,
        ) -> *mut c_void;
        fn CFMachPortInvalidate(port: *mut c_void);
        fn CFRunLoopGetCurrent() -> *mut c_void;
        fn CFRunLoopAddSource(run_loop: *mut c_void, source: *mut c_void, mode: *const c_void);
        fn CFRunLoopRemoveSource(run_loop: *mut c_void, source: *mut c_void, mode: *const c_void);
        fn CFRunLoopRun();
        fn CFRunLoopStop(run_loop: *mut c_void);
        fn CFRunLoopWakeUp(run_loop: *mut c_void);
        fn CFRetain(cf: *const c_void) -> *const c_void;
        fn CFRelease(cf: *const c_void);
        static kCFRunLoopCommonModes: *const c_void;
    }

    const EVENT_LEFT_MOUSE_DOWN: u32 = 1;
    const EVENT_RIGHT_MOUSE_DOWN: u32 = 3;
    const EVENT_KEY_DOWN: u32 = 10;
    const EVENT_FLAGS_CHANGED: u32 = 12;
    const EVENT_OTHER_MOUSE_DOWN: u32 = 25;
    const TAP_DISABLED_BY_TIMEOUT: u32 = 0xFFFF_FFFE;
    const TAP_DISABLED_BY_USER_INPUT: u32 = 0xFFFF_FFFF;
    const KEYBOARD_EVENT_KEYCODE: u32 = 9;

    pub fn has_accessibility_permission() -> bool {
        unsafe { AXIsProcessTrusted() != 0 }
    }

    unsafe extern "C" fn event_tap_callback(
        _proxy: *mut c_void,
        event_type: u32,
        event: *mut c_void,
        _user_info: *mut c_void,
    ) -> *mut c_void {
        if event_type == TAP_DISABLED_BY_TIMEOUT || event_type == TAP_DISABLED_BY_USER_INPUT {
            let tap = ACTIVE_EVENT_TAP.load(Ordering::SeqCst);
            if !tap.is_null() {
                CGEventTapEnable(tap, true);
            }
            return event;
        }

        match event_type {
            EVENT_FLAGS_CHANGED => {
                let flags = CGEventGetFlags(event);
                let raw_key_code = CGEventGetIntegerValueField(event, KEYBOARD_EVENT_KEYCODE);
                let key_code = u16::try_from(raw_key_code).ok();
                dispatch_flags_changed(flags, key_code, now_ms());
            }
            EVENT_KEY_DOWN
            | EVENT_LEFT_MOUSE_DOWN
            | EVENT_RIGHT_MOUSE_DOWN
            | EVENT_OTHER_MOUSE_DOWN => {
                dispatch_interrupt();
            }
            _ => {}
        }

        event
    }

    pub fn start_event_tap() -> Result<ActiveEventTap, String> {
        const SESSION_EVENT_TAP: u32 = 1;
        const HEAD_INSERT_EVENT_TAP: u32 = 0;
        const LISTEN_ONLY_EVENT_TAP: u32 = 1;

        let event_mask = (1_u64 << EVENT_FLAGS_CHANGED)
            | (1_u64 << EVENT_KEY_DOWN)
            | (1_u64 << EVENT_LEFT_MOUSE_DOWN)
            | (1_u64 << EVENT_RIGHT_MOUSE_DOWN)
            | (1_u64 << EVENT_OTHER_MOUSE_DOWN);

        let (tx, rx) = mpsc::sync_channel::<Result<(usize, usize), String>>(1);

        std::thread::Builder::new()
            .name("macos-double-cmd-tap".to_string())
            .spawn(move || unsafe {
                let tap = CGEventTapCreate(
                    SESSION_EVENT_TAP,
                    HEAD_INSERT_EVENT_TAP,
                    LISTEN_ONLY_EVENT_TAP,
                    event_mask,
                    event_tap_callback,
                    std::ptr::null_mut(),
                );
                if tap.is_null() {
                    let _ = tx.send(Err(
                        "无法创建 macOS 键盘事件监听，请确认已授予辅助功能权限".to_string()
                    ));
                    return;
                }

                let source = CFMachPortCreateRunLoopSource(std::ptr::null(), tap, 0);
                if source.is_null() {
                    CFMachPortInvalidate(tap);
                    CFRelease(tap);
                    let _ = tx.send(Err("无法创建 macOS Event Tap RunLoop Source".to_string()));
                    return;
                }

                let run_loop = CFRunLoopGetCurrent();
                CFRetain(run_loop);
                ACTIVE_EVENT_TAP.store(tap, Ordering::SeqCst);
                CFRunLoopAddSource(run_loop, source, kCFRunLoopCommonModes);
                CGEventTapEnable(tap, true);

                let _ = tx.send(Ok((tap as usize, run_loop as usize)));
                CFRunLoopRun();

                ACTIVE_EVENT_TAP
                    .compare_exchange(
                        tap,
                        std::ptr::null_mut(),
                        Ordering::SeqCst,
                        Ordering::SeqCst,
                    )
                    .ok();
                CGEventTapEnable(tap, false);
                CFRunLoopRemoveSource(run_loop, source, kCFRunLoopCommonModes);
                CFMachPortInvalidate(tap);
                CFRelease(source);
                CFRelease(tap);
                CFRelease(run_loop);
            })
            .map_err(|err| format!("启动双击 Command 监听线程失败：{err}"))?;

        let (tap, run_loop) = rx
            .recv_timeout(Duration::from_secs(2))
            .map_err(|err| format!("等待双击 Command 监听线程就绪失败：{err}"))??;

        info!("macOS double-Command listener started using CGEventTap (listen-only)");
        Ok(ActiveEventTap { tap, run_loop })
    }

    pub fn stop_event_tap(active: ActiveEventTap) {
        unsafe {
            let tap_ptr = active.tap as *mut c_void;
            let run_loop_ptr = active.run_loop as *mut c_void;
            ACTIVE_EVENT_TAP
                .compare_exchange(
                    tap_ptr,
                    std::ptr::null_mut(),
                    Ordering::SeqCst,
                    Ordering::SeqCst,
                )
                .ok();
            if !tap_ptr.is_null() {
                CGEventTapEnable(tap_ptr, false);
            }
            if !run_loop_ptr.is_null() {
                CFRunLoopStop(run_loop_ptr);
                CFRunLoopWakeUp(run_loop_ptr);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tap(
        detector: &mut DoubleCommandDetector,
        side: CommandSide,
        down_ms: u64,
        up_ms: u64,
    ) -> Option<CommandSide> {
        let (left, right) = match side {
            CommandSide::Left => (true, false),
            CommandSide::Right => (false, true),
        };
        assert_eq!(detector.on_flags_changed(left, right, false, down_ms), None);
        detector.on_flags_changed(false, false, false, up_ms)
    }

    #[test]
    fn parses_canonical_and_case_insensitive_double_command_tokens() {
        assert_eq!(
            parse_double_command_shortcut("DoubleCommandLeft"),
            Some(CommandSide::Left)
        );
        assert_eq!(
            parse_double_command_shortcut("doublecommandright"),
            Some(CommandSide::Right)
        );
        assert_eq!(parse_double_command_shortcut("Alt+V"), None);
        assert_eq!(parse_double_command_shortcut("Command+V"), None);
    }

    #[test]
    fn decodes_left_and_right_command_flags_separately() {
        assert_eq!(
            decode_modifier_flags(FLAG_COMMAND | NX_DEVICELCMDKEYMASK, Some(VK_LEFT_COMMAND)),
            (true, false, false)
        );
        assert_eq!(
            decode_modifier_flags(FLAG_COMMAND | NX_DEVICERCMDKEYMASK, Some(VK_RIGHT_COMMAND)),
            (false, true, false)
        );
        assert_eq!(
            decode_modifier_flags(
                FLAG_COMMAND | NX_DEVICELCMDKEYMASK | FLAG_SHIFT,
                Some(VK_LEFT_COMMAND)
            ),
            (true, false, true)
        );
        assert_eq!(
            decode_modifier_flags(FLAG_COMMAND, Some(VK_RIGHT_COMMAND)),
            (false, true, false)
        );
        assert_eq!(
            decode_modifier_flags(0, Some(VK_LEFT_COMMAND)),
            (false, false, false)
        );
    }

    #[test]
    fn triggers_only_on_same_side_double_tap() {
        let mut detector = DoubleCommandDetector::new();
        assert_eq!(tap(&mut detector, CommandSide::Left, 100, 180), None);
        assert_eq!(
            tap(&mut detector, CommandSide::Left, 300, 380),
            Some(CommandSide::Left)
        );

        assert_eq!(tap(&mut detector, CommandSide::Right, 800, 860), None);
        assert_eq!(
            tap(&mut detector, CommandSide::Right, 980, 1040),
            Some(CommandSide::Right)
        );
    }

    #[test]
    fn rejects_mixed_left_and_right_command_taps() {
        let mut detector = DoubleCommandDetector::new();
        assert_eq!(tap(&mut detector, CommandSide::Left, 100, 160), None);
        // Pressing Right starts a fresh sequence for Right rather than triggering.
        assert_eq!(tap(&mut detector, CommandSide::Right, 240, 300), None);
        assert_eq!(
            tap(&mut detector, CommandSide::Right, 380, 440),
            Some(CommandSide::Right)
        );
    }

    #[test]
    fn rejects_cmd_c_followed_immediately_by_cmd_v() {
        let mut detector = DoubleCommandDetector::new();
        // Cmd+C
        assert_eq!(detector.on_flags_changed(true, false, false, 100), None);
        detector.on_interrupt();
        assert_eq!(detector.on_flags_changed(false, false, false, 170), None);
        // Cmd+V right after
        assert_eq!(detector.on_flags_changed(true, false, false, 230), None);
        detector.on_interrupt();
        assert_eq!(detector.on_flags_changed(false, false, false, 300), None);
    }

    #[test]
    fn rejects_single_tap_followed_immediately_by_cmd_v() {
        let mut detector = DoubleCommandDetector::new();
        assert_eq!(tap(&mut detector, CommandSide::Left, 100, 160), None);
        assert_eq!(detector.on_flags_changed(true, false, false, 240), None);
        detector.on_interrupt();
        assert_eq!(detector.on_flags_changed(false, false, false, 310), None);
    }

    #[test]
    fn rejects_long_hold_and_slow_gap() {
        let mut detector = DoubleCommandDetector::new();
        // Long hold (> 250ms)
        assert_eq!(tap(&mut detector, CommandSide::Left, 100, 420), None);
        assert_eq!(tap(&mut detector, CommandSide::Left, 500, 560), None);

        // Slow gap (> 350ms)
        assert_eq!(tap(&mut detector, CommandSide::Left, 1000, 1060), None);
        assert_eq!(tap(&mut detector, CommandSide::Left, 1500, 1560), None);
    }

    #[test]
    fn rejects_combined_modifiers_and_simultaneous_both_command_keys() {
        let mut detector = DoubleCommandDetector::new();
        // Left + Shift
        assert_eq!(detector.on_flags_changed(true, false, false, 100), None);
        assert_eq!(detector.on_flags_changed(true, false, true, 120), None);
        assert_eq!(detector.on_flags_changed(false, false, false, 160), None);
        assert_eq!(tap(&mut detector, CommandSide::Left, 220, 280), None);

        // Left + Right pressed together
        assert_eq!(detector.on_flags_changed(true, false, false, 600), None);
        assert_eq!(detector.on_flags_changed(true, true, false, 620), None);
        assert_eq!(detector.on_flags_changed(false, false, false, 680), None);
        assert_eq!(tap(&mut detector, CommandSide::Left, 740, 800), None);
    }

    #[test]
    fn triple_tap_only_triggers_once_within_cooldown() {
        let mut detector = DoubleCommandDetector::new();
        assert_eq!(tap(&mut detector, CommandSide::Left, 100, 150), None);
        assert_eq!(
            tap(&mut detector, CommandSide::Left, 220, 270),
            Some(CommandSide::Left)
        );
        // Third tap right away is absorbed by cooldown.
        assert_eq!(tap(&mut detector, CommandSide::Left, 330, 380), None);
    }

    #[test]
    fn startup_slot_defers_without_permission_and_activates_once_granted() {
        use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

        let controller = Mutex::new(SlotActivationController::<usize>::new());
        let permission = AtomicBool::new(false);
        let starts = AtomicUsize::new(0);
        let stops = AtomicUsize::new(0);

        {
            let mut guard = controller.lock().unwrap();
            guard.prepare_startup_slot(ShortcutSlot::MainWindow, CommandSide::Left);
        }
        assert_eq!(
            try_activate_pending_with(
                &controller,
                || permission.load(Ordering::SeqCst),
                || Ok(starts.fetch_add(1, Ordering::SeqCst) + 1),
                |_| {
                    stops.fetch_add(1, Ordering::SeqCst);
                },
                |_| {},
            ),
            ActivationState::PendingPermission
        );
        assert_eq!(starts.load(Ordering::SeqCst), 0);

        permission.store(true, Ordering::SeqCst);
        assert_eq!(
            try_activate_pending_with(
                &controller,
                || permission.load(Ordering::SeqCst),
                || Ok(starts.fetch_add(1, Ordering::SeqCst) + 1),
                |_| {
                    stops.fetch_add(1, Ordering::SeqCst);
                },
                |_| {},
            ),
            ActivationState::Active
        );
        assert_eq!(starts.load(Ordering::SeqCst), 1);
        assert_eq!(stops.load(Ordering::SeqCst), 0);
        assert_eq!(
            controller
                .lock()
                .unwrap()
                .bindings
                .matched_slot(CommandSide::Left),
            Some(ShortcutSlot::MainWindow)
        );
    }

    #[test]
    fn deferred_activation_retries_after_transient_tap_start_failure() {
        use std::sync::atomic::{AtomicUsize, Ordering};

        let controller = Mutex::new(SlotActivationController::<usize>::new());
        let attempts = AtomicUsize::new(0);
        {
            let mut guard = controller.lock().unwrap();
            guard.prepare_startup_slot(ShortcutSlot::MainWindow, CommandSide::Left);
        }

        let first = try_activate_pending_with(
            &controller,
            || true,
            || {
                if attempts.fetch_add(1, Ordering::SeqCst) == 0 {
                    Err("transient event tap failure".to_string())
                } else {
                    Ok(1)
                }
            },
            |_| {},
            |_| {},
        );
        assert_eq!(first, ActivationState::PendingPermission);

        let second = try_activate_pending_with(
            &controller,
            || true,
            || {
                if attempts.fetch_add(1, Ordering::SeqCst) == 0 {
                    Err("transient event tap failure".to_string())
                } else {
                    Ok(1)
                }
            },
            |_| {},
            |_| {},
        );
        assert_eq!(second, ActivationState::Active);
        assert_eq!(attempts.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn clearing_slot_or_shutdown_cancels_pending_activation() {
        let controller = Mutex::new(SlotActivationController::<usize>::new());
        {
            let mut guard = controller.lock().unwrap();
            guard.prepare_startup_slot(ShortcutSlot::MainWindow, CommandSide::Left);
        }
        assert_eq!(
            set_slot_with(
                &controller,
                ShortcutSlot::MainWindow,
                None,
                || false,
                || Ok(1),
                |_| {},
            )
            .unwrap(),
            ActivationState::Inactive
        );
        assert_eq!(
            try_activate_pending_with(&controller, || true, || Ok(1), |_| {}, |_| {}),
            ActivationState::Inactive
        );

        {
            let mut guard = controller.lock().unwrap();
            guard.prepare_startup_slot(ShortcutSlot::PasteQueue, CommandSide::Right);
            assert!(guard.clear_all().is_none());
        }
        assert_eq!(
            try_activate_pending_with(&controller, || true, || Ok(1), |_| {}, |_| {}),
            ActivationState::Inactive
        );
    }

    #[test]
    fn explicit_set_slot_still_rejects_missing_permission() {
        let controller = Mutex::new(SlotActivationController::<usize>::new());
        let err = set_slot_with(
            &controller,
            ShortcutSlot::MainWindow,
            Some(CommandSide::Left),
            || false,
            || Ok(1),
            |_| {},
        )
        .unwrap_err();
        assert!(err.contains("辅助功能权限"));
        assert_eq!(
            controller.lock().unwrap().status(),
            ActivationState::Inactive
        );
    }
}
