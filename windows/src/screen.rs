use std::cell::{Cell, RefCell};
use std::collections::HashSet;
use std::ffi::c_void;
use std::mem::size_of;
use std::sync::Once;
use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::time::{Duration, Instant};
use windows::Win32::System::Registry::{HKEY, HKEY_CURRENT_USER, KEY_NOTIFY, REG_NOTIFY_CHANGE_LAST_SET, RegNotifyChangeKeyValue, RegOpenKeyExW};

use windows::Win32::Foundation::{COLORREF, HANDLE, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Dwm::{DWM_TIMING_INFO, DwmGetCompositionTimingInfo};
use windows::Win32::Graphics::Gdi::{
    DEVMODEW, ENUM_CURRENT_SETTINGS, EnumDisplayMonitors, EnumDisplaySettingsW, GetMonitorInfoW, HDC, HMONITOR, MONITOR_DEFAULTTONEAREST,
    MONITORINFO, MONITORINFOEXW, MonitorFromWindow, ScreenToClient,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};
use windows::Win32::System::Threading::SetEvent;
use windows::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook};
use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, Error, PCWSTR, Result, w};

use snowhush_core::geometry::V2;
use snowhush_core::halloween::moonlit;
use snowhush_core::simulation::{Pace, SnowSimulation, WindowId, WindowSurface};

use crate::desktop::DesktopLayer;
use crate::light::{Backdrop, Sky, Wallpapers};
use crate::log;
use crate::picture::PictureSnow;
use crate::prefs::{self, Settings};
use crate::render::{Ambient, Gpu, LANTERN_REACH, Surface};
use crate::tracker::{COVER_ONLY, Tracker, class_name, cloaked, local_frame, process_name};

const CLASS: PCWSTR = w!("SnowhushOverlay");
/// Seconds the snow takes to fade out of a full-screen app's way, and back in once it goes.
const FADE_OUT: f32 = 0.25;
const FADE_IN: f32 = 0.35;

thread_local! {
    /// Set by an overlay window when the displays change under it.
    pub static DISPLAYS_CHANGED: Cell<bool> = const { Cell::new(false) };
    /// Set by an overlay window when the desktop picture or colour changes.
    pub static BACKDROP_CHANGED: Cell<bool> = const { Cell::new(false) };
    /// The windows at the top last logged by `lowest_open_popup`.
    static TOP_LOGGED: RefCell<String> = const { RefCell::new(String::new()) };
}

/// How much the snow may spend on drawing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PowerBudget {
    Full,
    /// On battery: frame rates of about 60 at most, at a whole fraction of the display's rate; faster ones are hard
    /// to tell apart in snow anyway.
    Battery,
    /// Energy saver: a little less snow, drawn a little less often.
    Saver,
}

#[derive(Clone, PartialEq, Debug)]
pub struct Monitor {
    pub name: String,
    /// The work area in physical pixels: the taskbar is the ground the snow settles on, so it is left out,
    /// unless the snow goes behind the taskbar, or rain runs down it, which it then reaches down past to the bottom of
    /// the display; the whole display while a full-screen app the snow shows over has put the taskbar away.
    pub rect: RECT,
    /// The whole display in physical pixels.
    pub bounds: RECT,
    pub dpi: u32,
    pub refresh: u32,
}

pub fn monitors(over_taskbar: bool, full_screen: &HashSet<String>) -> Vec<Monitor> {
    unsafe extern "system" fn collect(monitor: HMONITOR, _: HDC, _: *mut RECT, list: LPARAM) -> BOOL {
        let list = unsafe { &mut *(list.0 as *mut Vec<HMONITOR>) };
        list.push(monitor);
        true.into()
    }
    let mut handles: Vec<HMONITOR> = Vec::new();
    unsafe {
        let _ = EnumDisplayMonitors(None, None, Some(collect), LPARAM(&raw mut handles as isize));
    }
    handles
        .into_iter()
        .filter_map(|handle| unsafe {
            let mut info = MONITORINFOEXW::default();
            info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
            if !GetMonitorInfoW(handle, (&raw mut info).cast::<MONITORINFO>()).as_bool() {
                return None;
            }
            let (mut dpi, mut _y) = (96, 96);
            let _ = GetDpiForMonitor(handle, MDT_EFFECTIVE_DPI, &mut dpi, &mut _y);
            let mut mode = DEVMODEW { dmSize: size_of::<DEVMODEW>() as u16, ..Default::default() };
            let refresh = if EnumDisplaySettingsW(PCWSTR(info.szDevice.as_ptr()), ENUM_CURRENT_SETTINGS, &mut mode).as_bool() {
                mode.dmDisplayFrequency
            } else {
                60
            };
            let length = info.szDevice.iter().position(|&c| c == 0).unwrap_or(info.szDevice.len());
            let (work, bounds) = (info.monitorInfo.rcWork, info.monitorInfo.rcMonitor);
            let name = String::from_utf16_lossy(&info.szDevice[..length]);
            let rect = if full_screen.contains(&name) {
                bounds
            } else if over_taskbar {
                RECT { bottom: bounds.bottom, ..work }
            } else {
                work
            };
            Some(Monitor { name, rect, bounds: info.monitorInfo.rcMonitor, dpi, refresh })
        })
        .collect()
}

/// Which side edges of a display's work area, left and right, have no display past them, so snow heaps up against them.
pub fn walls(monitor: &Monitor, displays: &[Monitor]) -> (bool, bool) {
    let (area, bounds) = (monitor.rect, monitor.bounds);
    let beside = |edge: fn(&RECT) -> i32, x: i32| {
        displays
            .iter()
            .any(|other| other.bounds != bounds && other.bounds.top < bounds.bottom && other.bounds.bottom > bounds.top && edge(&other.bounds) == x)
    };
    // A taskbar along a side stands between the snow and any display past it.
    (area.left != bounds.left || !beside(|r| r.right, bounds.left), area.right != bounds.right || !beside(|r| r.left, bounds.right))
}

/// The display's vertical blanks on the performance counter: frames are started just after one, so they keep pace with it.
pub struct Clock {
    pub frequency: i64,
    period: i64,
    phase: i64,
    hz: f64,
}

impl Clock {
    pub fn new() -> Clock {
        let mut frequency = 0;
        unsafe {
            let _ = QueryPerformanceFrequency(&mut frequency);
        }
        let mut clock = Clock { frequency, period: frequency / 60, phase: 0, hz: 60.0 };
        clock.refresh();
        clock
    }

    pub fn now() -> i64 {
        let mut now = 0;
        unsafe {
            let _ = QueryPerformanceCounter(&mut now);
        }
        now
    }

    pub fn refresh(&mut self) {
        let mut info = DWM_TIMING_INFO { cbSize: size_of::<DWM_TIMING_INFO>() as u32, ..Default::default() };
        if unsafe { DwmGetCompositionTimingInfo(HWND::default(), &mut info) }.is_err() || info.qpcRefreshPeriod == 0 {
            return;
        }
        self.period = info.qpcRefreshPeriod as i64;
        self.phase = info.qpcVBlank as i64;
        let ratio = info.rateRefresh;
        self.hz = if ratio.uiDenominator > 0 { ratio.uiNumerator as f64 / ratio.uiDenominator as f64 } else { 60.0 };
    }

    /// When to start the frame after one started at `now`, at `rate` frames per second.
    fn schedule(&self, now: i64, rate: u32) -> i64 {
        let divisor = (self.hz / rate as f64).round().max(1.0) as i64;
        let earliest = now + divisor * self.period - self.period / 2;
        let vblanks = (earliest - self.phase + self.period - 1).div_euclid(self.period);
        self.phase + vblanks * self.period + self.frequency / 2000
    }

    pub fn seconds(&self, ticks: i64) -> f64 {
        ticks as f64 / self.frequency as f64
    }

    pub fn tolerance(&self) -> i64 {
        self.period / 4
    }
}

struct Overlay(HWND);

/// A hidden top-level window for the system's broadcasts about displays and the wallpaper,
/// which overlays behind windows, as child windows, never get.
pub struct Listener {
    _window: Overlay,
}

pub fn listen() -> Result<Listener> {
    register_class()?;
    unsafe {
        let window = CreateWindowExW(
            WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            CLASS,
            w!("Snowhush"),
            WS_POPUP,
            0,
            0,
            0,
            0,
            None,
            None,
            Some(GetModuleHandleW(None)?.into()),
            None,
        )?;
        Ok(Listener { _window: Overlay(window) })
    }
}

impl Drop for Overlay {
    fn drop(&mut self) {
        unsafe {
            let _ = DestroyWindow(self.0);
        }
    }
}

/// The snow on one display: its overlay window, drawing surface and simulation.
pub struct Screen {
    pub monitor: Monitor,
    pub simulation: SnowSimulation,
    pub next_due: i64,
    surface: Surface,
    overlay: Overlay,
    size: (u32, u32),
    last_step: i64,
    idle_frames: u32,
    interactive_rate: u32,
    /// Every frame at `interactive_rate`, whatever the snow is doing and whatever the power.
    pub max_rate: bool,
    surfaces: Vec<WindowSurface>,
    /// The taskbar's ledge while it rains, as last seen: one that hides itself slides in and out with no window
    /// changing, so it is looked at every frame.
    taskbar: Option<WindowSurface>,
    /// This display's taskbar as last found, and when it was last looked for: finding it goes through every
    /// top-level window, too slow to do every frame.
    taskbar_window: Cell<(Option<HWND>, Option<Instant>)>,
    /// Whether the simulation has had this overlay's windows at least once: one made anew for a change of settings
    /// carries on a simulation with the old overlay's, which might be gone, as the taskbar's are behind it.
    synced: bool,
    windows_seen: u64,
    windows_changed_at: i64,
    covered: bool,
    /// How much of the snow shows, from 0 to 1.
    opacity: f32,
    backdrop: Option<Backdrop>,
    shadow_tint: [f32; 4],
    layer: Option<DesktopLayer>,
    behind_taskbar: bool,
    /// Where the cursor's candlelight was last drawn.
    lantern_at: V2,
    /// The snow lying in the display's wallpaper, while it is read for that or for its depth.
    pub picture: Option<PictureSnow>,
}

impl Screen {
    /// `layer` puts the snow behind windows, in the desktop's wallpaper layer; without it the snow is on top of everything.
    /// On failure the simulation comes back, so its snow can go elsewhere.
    pub fn new(
        gpu: &Gpu,
        monitor: Monitor,
        simulation: SnowSimulation,
        settings: &Settings,
        layer: Option<DesktopLayer>,
    ) -> std::result::Result<Screen, (Error, SnowSimulation)> {
        let size = dip_size(&monitor);
        let (overlay, surface) = match Self::overlay(gpu, &monitor, size, settings.show_in_screenshots, layer) {
            Ok(parts) => parts,
            Err(error) => return Err((error, simulation)),
        };
        Ok(Screen {
            interactive_rate: monitor.refresh.clamp(60, 120),
            max_rate: settings.max_performance,
            monitor,
            simulation,
            next_due: 0,
            surface,
            overlay,
            size,
            last_step: 0,
            idle_frames: 0,
            surfaces: Vec::new(),
            taskbar: None,
            taskbar_window: Cell::new((None, None)),
            synced: false,
            windows_seen: 0,
            windows_changed_at: 0,
            covered: false,
            opacity: 1.0,
            backdrop: None,
            shadow_tint: [0.0; 4],
            layer,
            behind_taskbar: settings.behind_taskbar,
            lantern_at: V2::new(-10_000.0, -10_000.0),
            picture: None,
        })
    }

    fn overlay(
        gpu: &Gpu,
        monitor: &Monitor,
        size: (u32, u32),
        shown_in_screenshots: bool,
        layer: Option<DesktopLayer>,
    ) -> Result<(Overlay, Surface)> {
        let overlay = Overlay(match layer {
            Some(layer) => create_behind(&monitor.rect, &layer)?,
            None => create_overlay(&monitor.rect, shown_in_screenshots)?,
        });
        let (physical_width, physical_height) = physical_size(monitor);
        let scale = (physical_width as f32 / size.0 as f32, physical_height as f32 / size.1 as f32);
        let surface = Surface::new(gpu, overlay.0, size.0, size.1, scale)?;
        Ok((overlay, surface))
    }

    /// Steps the snow and draws it if anything visible changed; returns whether it drew.
    /// `windows` is left out while snow on windows is off.
    pub fn frame(&mut self, gpu: &Gpu, clock: &Clock, now: i64, budget: PowerBudget, sky: Sky, time: f32, windows: Option<&Tracker>) -> Result<bool> {
        let dt = if self.last_step == 0 { 1.0 / 60.0 } else { clock.seconds(now - self.last_step).min(0.05) as f32 };
        self.last_step = now;
        if let Some(tracker) = windows {
            self.follow(tracker, clock, now);
        }
        let cursor = self.cursor();
        let changed = self.simulation.step(dt, cursor);
        if self.simulation.take_auto_clear_requested() {
            let direction = self.simulation.breeze_direction();
            let calm = !prefs::animations_enabled();
            self.simulation.clear_snow(direction, calm);
        }
        // Nothing to draw and nothing on its way: the frame shown last stays up, as it would, till the snow is stirred.
        if !changed && self.simulation.is_empty() {
            self.fade(gpu, dt, true);
            self.last_step = 0;
            self.next_due = now + clock.frequency;
            return Ok(false);
        }
        // The lantern follows the cursor even over snow that lies still, on the display it lights.
        let lantern_moved = sky.night > 0.0 && (cursor - self.lantern_at).length() > 0.5 && (self.lit_by(cursor) || self.lit_by(self.lantern_at));
        self.lantern_at = cursor;
        let fading = self.fade(gpu, dt, false);
        if self.hidden() {
            return Ok(false);
        }

        let fastest = if budget == PowerBudget::Full { self.interactive_rate } else { self.interactive_rate.min(60) };
        // 24 only where it divides the display's rate evenly; elsewhere it would judder.
        let calm = if budget == PowerBudget::Saver && self.interactive_rate % 24 == 0 { 24 } else { 30 };
        let rate = match self.simulation.pace() {
            Pace::Calm => calm,
            Pace::Lively => fastest.min(60),
            Pace::Interactive => fastest,
        };
        let rate = if self.max_rate {
            self.interactive_rate
        } else if lantern_moved || fading {
            rate.max(fastest.min(60))
        } else {
            rate
        };
        self.next_due = clock.schedule(now, rate);
        self.idle_frames = if changed || lantern_moved { 0 } else { self.idle_frames + 1 };
        // A still pile only needs a slow refresh for its glints.
        if !(changed
            || lantern_moved
            || fading
            || ((self.simulation.has_snow() || !self.simulation.pumpkins().is_empty()) && self.idle_frames % 2 == 0))
        {
            return Ok(false);
        }
        // Halloween night: cold moonlight, violet shadows and a candle's glow along the drifts' edges.
        let (light, shadow_tint) = moonlit(sky.daylight, self.shadow_tint, sky.night);
        let ambient = Ambient { light, shadow_tint, rim: [1.0, 0.56, 0.2, 0.3 * sky.night], lantern: (cursor, sky.night) };
        self.surface.draw(gpu, &self.simulation, ambient, time)?;
        Ok(true)
    }

    /// Whether a candle at this point, in overlay coordinates, lights anything on this display.
    fn lit_by(&self, at: V2) -> bool {
        let reach = LANTERN_REACH * 3.0;
        at.x > -reach && at.y > -reach && at.x < self.simulation.width() + reach && at.y < self.simulation.height() + reach
    }

    /// Hands the simulation the windows on this display when they changed.
    fn follow(&mut self, tracker: &Tracker, clock: &Clock, now: i64) {
        let taskbar = self.taskbar_surface();
        let changed = tracker.generation != self.windows_seen || taskbar != self.taskbar;
        if !changed && !tracker.animating() {
            return;
        }
        let since = clock.seconds(now - self.windows_changed_at) as f32;
        // A window that moves outside a drag, as when it is maximized or snapped, jumps there in one go:
        // its snow is left behind instead of being carried along.
        let interval = if tracker.moving() || tracker.animating() || since < 0.1 { since.clamp(1.0 / 120.0, 0.25) } else { 1.0 / 60.0 };
        if changed {
            self.windows_seen = tracker.generation;
            self.taskbar = taskbar;
            self.simulation.covers = tracker.covers(&self.monitor.rect, self.size);
            self.simulation.forget_closed(|id| tracker.exists(id));
            let mut surfaces = tracker.surfaces(&self.monitor.name, &self.monitor.rect, self.size);
            surfaces.extend(self.taskbar.clone());
            if !(self.synced && surfaces == self.surfaces) {
                self.synced = true;
                // Snow waits for a window gone to another desktop, or maximized or full screen and so without room for it.
                let elsewhere: HashSet<WindowId> = self
                    .surfaces
                    .iter()
                    .map(|surface| surface.id)
                    .filter(|&id| {
                        !surfaces.iter().any(|surface| surface.id == id) && (tracker.elsewhere(id) || tracker.fills(id, &self.monitor.rect))
                    })
                    .collect();
                self.simulation.update_windows(&surfaces, interval, &HashSet::new(), &elsewhere, false);
                self.surfaces = surfaces;
                self.windows_changed_at = now;
            }
        }
        // A toast sliding in only sweeps the snow: the windows' ledges aren't rewritten every frame for it.
        if tracker.animating() {
            self.simulation.sweep_toasts(&tracker.toast_sweeps(&self.monitor.rect, self.size), interval);
            self.windows_changed_at = now;
        }
    }

    /// While it rains over a taskbar along the bottom of the display, the taskbar is a ledge, as the Dock is on the Mac:
    /// rain bursts on its top edge and runs down over its icons.
    fn taskbar_surface(&self) -> Option<WindowSurface> {
        let bounds = &self.monitor.bounds;
        if self.behind_taskbar || !self.simulation.raining() || self.monitor.rect.bottom != bounds.bottom {
            return None;
        }
        let mut rect = RECT::default();
        unsafe { GetWindowRect(self.taskbar_window()?, &mut rect) }.ok()?;
        // Only one along the bottom, and only while it shows: a hidden one leaves a sliver on the screen.
        let showing = rect.bottom.min(bounds.bottom) - rect.top.max(bounds.top);
        if rect.bottom < bounds.bottom || rect.right - rect.left < (bounds.right - bounds.left) / 2 || showing < 16 {
            return None;
        }
        Some(WindowSurface {
            id: TASKBAR,
            frame: local_frame(&rect, &self.monitor.rect, self.size)?,
            blockers: Vec::new(),
            cover: Vec::new(),
            corner_radius: 0.0,
            corner_exponent: 2.0,
        })
    }

    pub fn drop_window_snow(&mut self) {
        self.simulation.update_windows(&[], 0.1, &HashSet::new(), &HashSet::new(), false);
        self.simulation.covers.clear();
        self.surfaces.clear();
        self.windows_seen = 0;
    }

    /// Fades the snow out while a full-screen app covers the display, still falling, then hides and stops it, as over
    /// a full-screen app on a Mac; once the app goes, the snow fades back in from where it stopped.
    pub fn set_covered(&mut self, gpu: &Gpu, covered: bool) {
        if covered == self.covered {
            return;
        }
        self.covered = covered;
        if !covered && self.opacity <= 0.0 {
            let _ = self.surface.set_opacity(gpu, 0.0);
            unsafe {
                let _ = ShowWindow(self.overlay.0, SW_SHOWNOACTIVATE);
            }
        }
        self.resume();
    }

    pub fn covered(&self) -> bool {
        self.covered
    }

    /// Faded all the way out under a full-screen app: nothing to draw until it goes.
    pub fn hidden(&self) -> bool {
        self.covered && self.opacity <= 0.0
    }

    /// Takes the fade a step toward shown, or gone under a full-screen app; true while it lasts.
    fn fade(&mut self, gpu: &Gpu, dt: f32, at_once: bool) -> bool {
        let target = if self.covered { 0.0 } else { 1.0 };
        if self.opacity == target {
            return false;
        }
        let step = if at_once { 1.0 } else { dt / if self.covered { FADE_OUT } else { FADE_IN } };
        self.opacity = if target > self.opacity { (self.opacity + step).min(1.0) } else { (self.opacity - step).max(0.0) };
        let _ = self.surface.set_opacity(gpu, self.opacity);
        if self.hidden() {
            unsafe {
                let _ = ShowWindow(self.overlay.0, SW_HIDE);
            }
        }
        true
    }

    /// Picks up the shadow colour again if the desktop picture changed, and the picture's snow its wallpaper.
    pub fn update_backdrop(&mut self, wallpapers: &Wallpapers, gpu: &Gpu) {
        if let Some(picture) = &mut self.picture {
            picture.show(wallpapers.wallpaper(&self.monitor.bounds), gpu, &mut self.simulation);
        }
        let backdrop = wallpapers.backdrop(&self.monitor.bounds);
        if backdrop == self.backdrop {
            return;
        }
        self.shadow_tint = backdrop.as_ref().and_then(|backdrop| wallpapers.tint(backdrop)).unwrap_or([0.0; 4]);
        let unreachable = if matches!(backdrop, Some(Backdrop::Picture(_, None))) { "; its picture can't be opened" } else { "" };
        let described = backdrop.as_ref().map(|backdrop| wallpapers.described(backdrop)).unwrap_or_default();
        log!("backdrop of {}: {backdrop:?}, shadow {:?}{unreachable}; {described}", self.monitor.name, self.shadow_tint);
        self.backdrop = backdrop;
    }

    /// Looks after the snow in the wallpaper's picture, `now` in seconds: `frost` draws it, and `fighting` has snowmen
    /// walk it.
    pub fn tick_picture(&mut self, gpu: &Gpu, frost: bool, fighting: bool, room: &mut snowhush_core::snowman::room::Room, hint: &str, now: f64) {
        let area = dip_rect(&self.monitor, &self.monitor.rect);
        let covered = self.covered;
        // The friends show on the main display alone, so that each throws once.
        let main = self.monitor.bounds.left == 0 && self.monitor.bounds.top == 0;
        if let Some(picture) = &mut self.picture {
            picture.visible = !covered;
            picture.tick(gpu, &mut self.simulation, [area[0], area[1]], frost && !covered, fighting, room, main, hint, now);
        }
    }

    /// A Ctrl-click at `point` in physical pixels on the shared desktop: a snowball into the picture there, if it is on
    /// this display and a fight is on. Returns whether it was taken.
    pub fn click_picture(&mut self, point: (i32, i32), now: f64) -> bool {
        let bounds = self.monitor.bounds;
        if point.0 < bounds.left || point.0 >= bounds.right || point.1 < bounds.top || point.1 >= bounds.bottom {
            return false;
        }
        let at = RECT { left: point.0, top: point.1, right: point.0, bottom: point.1 };
        let place = dip_rect(&self.monitor, &at);
        match &mut self.picture {
            Some(picture) => picture.click([place[0], place[1]], &mut self.simulation, now),
            None => false,
        }
    }

    /// Someone in the room hit someone: the snowmen in this display's wallpaper show it, on the main display alone.
    pub fn thrown(&mut self, from: &str, at: &str, me: &str) {
        if self.monitor.bounds.left == 0
            && self.monitor.bounds.top == 0
            && let Some(picture) = &mut self.picture
        {
            picture.thrown(from, at, me, &mut self.simulation);
        }
    }

    /// The friends this player hit in this display's wallpaper since this was last asked.
    pub fn take_hits(&mut self) -> Vec<String> {
        self.picture.as_mut().map(PictureSnow::take_hits).unwrap_or_default()
    }

    /// Whether snowmen walk this display's wallpaper.
    pub fn fighting(&self) -> bool {
        self.picture.as_ref().is_some_and(PictureSnow::fighting)
    }

    /// Puts the wallpaper's snow back under the icons, or under the overlay when that is in the wallpaper layer too,
    /// should something have come over it: Explorer lays a newly chosen wallpaper's window on top.
    pub fn raise_picture(&self, layer: &DesktopLayer) {
        let Some(picture) = &self.picture else { return };
        if !behind_needs_raise(picture.window(), layer.icons) {
            return;
        }
        log!("{}: the wallpaper's snow raised again", self.monitor.name);
        let above = self.overlay_behind().or(layer.icons).unwrap_or(HWND_TOP);
        unsafe {
            let _ = SetWindowPos(picture.window(), Some(above), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
        }
    }

    /// The overlay, when it is in the desktop's wallpaper layer too: the picture's snow goes under it.
    pub fn overlay_behind(&self) -> Option<HWND> {
        self.layer.map(|_| self.overlay.0)
    }

    /// Reads the windows again at the next frame, as after another display handed over a window's snow.
    pub fn rewatch(&mut self) {
        self.windows_seen = 0;
    }

    /// The overlay's size in DIPs.
    pub fn size(&self) -> (u32, u32) {
        self.size
    }

    /// Physical pixels to a DIP across the overlay.
    pub fn pixels_per_point(&self) -> f32 {
        physical_size(&self.monitor).0 as f32 / self.size.0.max(1) as f32
    }

    pub fn wake(&mut self, now: i64) {
        self.next_due = self.next_due.min(now);
    }

    /// Wakes the display only if it rests, so one already drawing keeps its pace.
    pub fn stir(&mut self, now: i64) {
        if self.last_step == 0 {
            self.wake(now);
        }
    }

    pub fn resume(&mut self) {
        self.last_step = 0;
        self.next_due = 0;
    }

    pub fn show_in_screenshots(&self, shown: bool) {
        set_capture(self.overlay.0, shown);
    }

    /// Topmost windows opened later stack above; this puts the snow back on top of them, though still under open menus,
    /// tooltips and the shell's flyouts, as menus stay in front of the snow on a Mac.
    /// Behind windows, the snow is kept just under the desktop icons instead, and above live wallpapers
    /// like Lively's, which go into the same layer and land on top when they start later.
    /// Behind the taskbar, it is kept just under the display's taskbar, whose icons stay in front of the drift.
    pub fn raise(&self) {
        // A taskbar out of the topmost band, as under a full-screen app, would take the snow down with it.
        let topmost = |window: &HWND| unsafe { GetWindowLongPtrW(*window, GWL_EXSTYLE) } as u32 & WS_EX_TOPMOST.0 != 0;
        let taskbar = if self.behind_taskbar { self.taskbar_window().filter(topmost) } else { None };
        let above = match (self.layer, taskbar) {
            (Some(layer), _) => layer.icons.unwrap_or(HWND_TOP),
            (None, Some(taskbar)) => taskbar,
            (None, None) => lowest_open_popup().unwrap_or(HWND_TOPMOST),
        };
        // Several monitors share Progman: only one overlay can sit immediately under the icons. Raising every
        // overlay to that slot each second makes them shove each other and the snow blinks on one display or
        // another. Skip when we already hang under the icons with only our own overlays in between.
        if let Some(layer) = self.layer
            && !behind_needs_raise(self.overlay.0, layer.icons)
        {
            return;
        }
        unsafe {
            let _ = SetWindowPos(self.overlay.0, Some(above), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
        }
    }

    /// Whether this display's taskbar, hiding itself where the snow lies, has come over the overlay, as it does when clicked.
    pub fn under_taskbar(&self) -> bool {
        self.layer.is_none()
            && !self.behind_taskbar
            && self.monitor.rect == self.monitor.bounds
            && taskbar_above(self.overlay.0, self.taskbar_window())
    }

    /// This display's taskbar, looked for again once the one found is gone or elsewhere, and at most once a second
    /// while there is none.
    fn taskbar_window(&self) -> Option<HWND> {
        let bounds = &self.monitor.bounds;
        match self.taskbar_window.get() {
            (Some(window), _) if unsafe { IsWindow(Some(window)) }.as_bool() && on_display(window, bounds) => return Some(window),
            (None, Some(looked)) if looked.elapsed() < Duration::from_secs(1) => return None,
            _ => {}
        }
        let window = taskbar(bounds);
        self.taskbar_window.set((window, Some(Instant::now())));
        window
    }

    /// An overlay inside Explorer's wallpaper layer goes away with it when Explorer restarts.
    pub fn alive(&self) -> bool {
        unsafe { IsWindow(Some(self.overlay.0)).as_bool() }
    }

    pub fn behind_windows(&self) -> bool {
        self.layer.is_some()
    }

    /// The pointer in overlay coordinates.
    fn cursor(&self) -> V2 {
        let mut point = POINT::default();
        if unsafe { GetCursorPos(&mut point) }.is_err() {
            return V2::new(-10_000.0, -10_000.0);
        }
        self.local(point.x as f32, point.y as f32)
    }

    /// A point in physical screen pixels in overlay coordinates: DIPs up from the bottom left of this display's work area.
    pub fn local(&self, x: f32, y: f32) -> V2 {
        let rect = &self.monitor.rect;
        let (width, height) = physical_size(&self.monitor);
        V2::new((x - rect.left as f32) * self.size.0 as f32 / width as f32, (rect.bottom as f32 - y) * self.size.1 as f32 / height as f32)
    }

    pub fn contains(&self, x: f32, y: f32) -> bool {
        let bounds = &self.monitor.bounds;
        x >= bounds.left as f32 && x < bounds.right as f32 && y >= bounds.top as f32 && y < bounds.bottom as f32
    }
}

/// Where `rect`, in physical pixels, lies on the display, in DIPs from its top left: left, top, right and bottom.
pub fn dip_rect(monitor: &Monitor, rect: &RECT) -> [f32; 4] {
    let scale = monitor.dpi.max(96) as f32 / 96.0;
    let (x, y) = (monitor.bounds.left, monitor.bounds.top);
    [(rect.left - x) as f32 / scale, (rect.top - y) as f32 / scale, (rect.right - x) as f32 / scale, (rect.bottom - y) as f32 / scale]
}

pub fn dip_size(monitor: &Monitor) -> (u32, u32) {
    let (width, height) = physical_size(monitor);
    let scale = monitor.dpi.max(96) as f32 / 96.0;
    ((width as f32 / scale).ceil() as u32, (height as f32 / scale).ceil() as u32)
}

fn physical_size(monitor: &Monitor) -> (i32, i32) {
    let rect = &monitor.rect;
    ((rect.right - rect.left).max(1), (rect.bottom - rect.top).max(1))
}

/// Wakes the snow loop through `wake` the moment a taskbar that hides itself comes over an overlay, as it does when
/// clicked. The loop doesn't read its messages between frames and would only raise the overlay at the next one, long
/// enough for the drift to blink out under the taskbar, so the windows' stacking is watched from a thread of its own.
/// Set when Windows has written another wallpaper's name: Settings changes it without telling the windows that listen
/// for SPI_SETDESKWALLPAPER, so its key is watched.
pub static WALLPAPER_SET: AtomicBool = AtomicBool::new(false);

pub fn watch_wallpaper(wake: isize) {
    let _ = std::thread::Builder::new().name("wallpaper key".into()).spawn(move || unsafe {
        let mut key = HKEY::default();
        if RegOpenKeyExW(HKEY_CURRENT_USER, w!("Control Panel\\Desktop"), None, KEY_NOTIFY, &mut key).is_err() {
            return;
        }
        while RegNotifyChangeKeyValue(key, true, REG_NOTIFY_CHANGE_LAST_SET, None, false).is_ok() {
            WALLPAPER_SET.store(true, Ordering::Relaxed);
            let _ = SetEvent(HANDLE(wake as _));
        }
    });
}

pub fn watch_taskbar(wake: isize) {
    static WAKE: AtomicIsize = AtomicIsize::new(0);
    unsafe extern "system" fn on_restack(_: HWINEVENTHOOK, _: u32, _: HWND, _: i32, _: i32, _: u32, _: u32) {
        if overlays_over_hiding_taskbars().any(|(overlay, bounds)| taskbar_above(overlay, taskbar(&bounds))) {
            let _ = unsafe { SetEvent(HANDLE(WAKE.load(Ordering::Relaxed) as _)) };
        }
    }
    WAKE.store(wake, Ordering::Relaxed);
    let _ = std::thread::Builder::new().name("taskbar".into()).spawn(|| unsafe {
        let flags = WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS;
        let hooks = [EVENT_SYSTEM_FOREGROUND, EVENT_OBJECT_REORDER].map(|event| SetWinEventHook(event, event, None, Some(on_restack), 0, 0, flags));
        if hooks.iter().all(|hook| hook.is_invalid()) {
            return;
        }
        let mut message = MSG::default();
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            DispatchMessageW(&message);
        }
    });
}

/// The overlays above windows that reach over their display's taskbar, as on displays whose taskbar hides itself and
/// while it rains, with each display's bounds. The hidden listener has the same class, but it isn't click-through.
fn overlays_over_hiding_taskbars() -> impl Iterator<Item = (HWND, RECT)> {
    let next = |previous: Option<HWND>| unsafe { FindWindowExW(None, previous, CLASS, None) }.ok();
    std::iter::successors(next(None), move |&window| next(Some(window))).filter_map(|window| unsafe {
        if GetWindowLongPtrW(window, GWL_EXSTYLE) as u32 & WS_EX_TRANSPARENT.0 == 0 {
            return None;
        }
        let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let found = GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &mut info).as_bool();
        let mut rect = RECT::default();
        let reaches = GetWindowRect(window, &mut rect).is_ok() && rect.bottom >= info.rcMonitor.bottom;
        (found && (info.rcWork == info.rcMonitor || reaches)).then_some((window, info.rcMonitor))
    })
}

/// The lowest of the menus, tooltips and shell flyouts open at the very top, which the snow goes just under:
/// menus and tooltips of any app, and any window of the shell's but its taskbars, since the shell's menus
/// come in classes that change between versions of Windows.
/// Only those above every other window count: some of the shell's stay showing further down, under the taskbar
/// among others, and going under one of those would leave the snow under the taskbar too. Click-through windows
/// are looked past: they are overlays like this one, such as AMD's, which keeps itself above everything.
fn lowest_open_popup() -> Option<HWND> {
    let shell = unsafe { FindWindowW(w!("Shell_TrayWnd"), None) }.map_or(0, |taskbar| {
        let mut process = 0;
        unsafe { GetWindowThreadProcessId(taskbar, Some(&mut process)) };
        process
    });
    let mut lowest = None;
    let mut top = Vec::new();
    let mut next = unsafe { GetTopWindow(None) }.ok();
    while let Some(window) = next {
        let extended = unsafe { GetWindowLongPtrW(window, GWL_EXSTYLE) } as u32;
        if extended & WS_EX_TOPMOST.0 == 0 {
            break;
        }
        if extended & WS_EX_TRANSPARENT.0 == 0 && unsafe { IsWindowVisible(window) }.as_bool() && !cloaked(window) {
            let class = class_name(window);
            let mut process = 0;
            unsafe { GetWindowThreadProcessId(window, Some(&mut process)) };
            let popup = class == "#32768"
                || class == "tooltips_class32"
                || class == "SnowhushMenu"
                || COVER_ONLY.contains(&class.as_str())
                || (process == shell && class != "Shell_TrayWnd" && class != "Shell_SecondaryTrayWnd");
            top.push((class, process));
            if !popup {
                break;
            }
            lowest = Some(window);
        }
        next = unsafe { GetWindow(window, GW_HWNDNEXT) }.ok();
    }
    TOP_LOGGED.with_borrow_mut(|logged| {
        let seen = format!("{top:?} {}", lowest.is_some());
        if *logged != seen {
            let names: Vec<String> = top.iter().map(|(class, process)| format!("{class} of {}", process_name(*process))).collect();
            log!("top windows: {}; snow {}", names.join(", "), if lowest.is_some() { "goes under the last menu" } else { "goes on top" });
            *logged = seen;
        }
    });
    lowest
}

/// Whether a behind-windows overlay must move: something other than our own overlays sits above it
/// before the desktop icons (a live wallpaper, a stray WorkerW, …), or the icons are not above it at all.
pub fn behind_needs_raise(overlay: HWND, icons: Option<HWND>) -> bool {
    unsafe {
        match icons {
            Some(icons) => {
                let mut window = overlay;
                while let Ok(above) = GetWindow(window, GW_HWNDPREV) {
                    if above == icons {
                        return false;
                    }
                    if !class_name(above).encode_utf16().eq(CLASS.as_wide().iter().copied()) {
                        return true;
                    }
                    window = above;
                }
                true
            }
            None => GetWindow(overlay, GW_HWNDPREV).is_ok(),
        }
    }
}

/// Whether the display's taskbar stands above the overlay.
fn taskbar_above(overlay: HWND, taskbar: Option<HWND>) -> bool {
    let Some(taskbar) = taskbar else {
        return false;
    };
    let mut window = overlay;
    unsafe {
        while let Ok(above) = GetWindow(window, GW_HWNDPREV) {
            if above == taskbar {
                return true;
            }
            window = above;
        }
    }
    false
}

/// The taskbar's ledge while it rains, apart from any window's.
const TASKBAR: WindowId = -2;

/// The taskbar on the display with these bounds, if it has one.
fn taskbar(bounds: &RECT) -> Option<HWND> {
    unsafe {
        let primary = FindWindowW(w!("Shell_TrayWnd"), None).ok();
        let secondary = std::iter::successors(FindWindowExW(None, None, w!("Shell_SecondaryTrayWnd"), None).ok(), |&previous| {
            FindWindowExW(None, Some(previous), w!("Shell_SecondaryTrayWnd"), None).ok()
        });
        primary.into_iter().chain(secondary).find(|&window| on_display(window, bounds))
    }
}

/// Whether the window is on the display with these bounds.
fn on_display(window: HWND, bounds: &RECT) -> bool {
    let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    unsafe { GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &mut info) }.as_bool() && info.rcMonitor == *bounds
}

fn create_overlay(rect: &RECT, shown_in_screenshots: bool) -> Result<HWND> {
    register_class()?;
    unsafe {
        let instance = GetModuleHandleW(None)?;
        let window = CreateWindowExW(
            WS_EX_NOREDIRECTIONBITMAP | WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            CLASS,
            w!("Snowhush"),
            WS_POPUP,
            rect.left,
            rect.top,
            rect.right - rect.left,
            rect.bottom - rect.top,
            None,
            None,
            Some(instance.into()),
            None,
        )?;
        // A layered window stays invisible until it is given an opacity; WS_EX_TRANSPARENT then lets clicks through.
        SetLayeredWindowAttributes(window, COLORREF(0), 255, LWA_ALPHA)?;
        set_capture(window, shown_in_screenshots);
        // With the taskbar set to hide itself, the overlay fills the whole display, and the shell would take it for a
        // full-screen app: notifications go quiet, and a maximized window in front reads as full screen and covers it.
        let _ = SetPropW(window, w!("NonRudeHWND"), Some(HANDLE(1 as *mut c_void)));
        let _ = ShowWindow(window, SW_SHOWNOACTIVATE);
        Ok(window)
    }
}

/// A child of the wallpaper layer, under the icons, so it needs neither click-through nor a place above other windows.
/// Screenshots can't leave it out: only top-level windows can be kept from capture.
pub fn create_behind(rect: &RECT, layer: &DesktopLayer) -> Result<HWND> {
    register_class()?;
    unsafe {
        let mut origin = POINT { x: rect.left, y: rect.top };
        let _ = ScreenToClient(layer.parent, &mut origin);
        let window = CreateWindowExW(
            WS_EX_NOREDIRECTIONBITMAP | WS_EX_LAYERED | WS_EX_NOACTIVATE,
            CLASS,
            w!("Snowhush"),
            WS_CHILD | WS_VISIBLE | WS_DISABLED,
            origin.x,
            origin.y,
            rect.right - rect.left,
            rect.bottom - rect.top,
            Some(layer.parent),
            None,
            Some(GetModuleHandleW(None)?.into()),
            None,
        )?;
        // Unlayered, a child counts as opaque, and siblings under it stop drawing: Lively's wallpaper among them.
        SetLayeredWindowAttributes(window, COLORREF(0), 255, LWA_ALPHA)?;
        if let Some(icons) = layer.icons {
            let _ = SetWindowPos(window, Some(icons), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }
        Ok(window)
    }
}

fn register_class() -> Result<()> {
    static REGISTER: Once = Once::new();
    let instance = unsafe { GetModuleHandleW(None)? };
    REGISTER.call_once(|| {
        let class = WNDCLASSEXW {
            cbSize: size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(overlay_procedure),
            hInstance: instance.into(),
            lpszClassName: CLASS,
            ..Default::default()
        };
        unsafe { RegisterClassExW(&class) };
    });
    Ok(())
}

fn set_capture(window: HWND, shown: bool) {
    unsafe {
        let _ = SetWindowDisplayAffinity(window, if shown { WDA_NONE } else { WDA_EXCLUDEFROMCAPTURE });
    }
}

unsafe extern "system" fn overlay_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_NCHITTEST => LRESULT(HTTRANSPARENT as isize),
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        WM_DISPLAYCHANGE | WM_DPICHANGED => {
            DISPLAYS_CHANGED.set(true);
            LRESULT(0)
        }
        WM_SETTINGCHANGE if wparam.0 as u32 == SPI_SETWORKAREA.0 => {
            DISPLAYS_CHANGED.set(true);
            LRESULT(0)
        }
        WM_SETTINGCHANGE if wparam.0 as u32 == SPI_SETDESKWALLPAPER.0 => {
            BACKDROP_CHANGED.set(true);
            LRESULT(0)
        }
        WM_SYSCOLORCHANGE => {
            BACKDROP_CHANGED.set(true);
            LRESULT(0)
        }
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}
