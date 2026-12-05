use std::ffi::c_void;
use std::time::{SystemTime, UNIX_EPOCH};

use windows::Win32::Foundation::{ERROR_SUCCESS, WIN32_ERROR};
use windows::Win32::System::Registry::{
    HKEY_CURRENT_USER, REG_DWORD, REG_SZ, RRF_RT_REG_BINARY, RRF_RT_REG_DWORD, RRF_RT_REG_SZ, RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW,
};
use windows::Win32::UI::WindowsAndMessaging::{SPI_GETCLIENTAREAANIMATION, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SystemParametersInfoW};
use windows::core::{BOOL, PCWSTR, w};

use snowhush_core::halloween::Choice;
use snowhush_core::modes::{self, Picked};
use snowhush_core::simulation::Mode;
use snowhush_core::wind::Wind;

const KEY: PCWSTR = w!("Software\\Snowhush");
const RUN: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const RUN_VALUE: PCWSTR = w!("Snowhush");
const STARTUP_APPROVED: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run");

#[derive(Clone, Copy)]
pub struct Settings {
    /// How much falls, in percent: 0 to 100 in steps of 5.
    pub intensity: u32,
    /// Snow and leaves settle along the bottom of the screen.
    pub ground: bool,
    pub melt: bool,
    pub snow_on_windows: bool,
    pub behind_windows: bool,
    /// The snow stays over full-screen apps instead of fading out of their way.
    pub over_full_screen: bool,
    /// The snow settles at the bottom of the screen, under the taskbar, for a taskbar made see-through, as by TranslucentTB.
    pub behind_taskbar: bool,
    pub show_in_screenshots: bool,
    /// The snow also settles on what the desktop draws without a window of its own: a selection dragged across it.
    pub selection: bool,
    /// Snow lies in the wallpaper's picture: Accumulate's Wallpaper.
    pub wallpaper: bool,
    /// Deep Interaction: the snow falls into the wallpaper's depth, behind what is nearer in it.
    pub depth: bool,
    /// How much snow lies in the wallpaper's picture, in thousandths, kept from one run to the next.
    pub picture_level: u32,
    /// Snowballs thrown, counted to three: until then the round tells how to throw.
    pub fight_throws: u32,
    pub welcomed: bool,
    /// Unix seconds of the first run, or 0 for an install older than the stamp.
    pub installed_at: u32,
    pub halloween: Choice,
    pub new_year: Choice,
    /// What falls: the kind picked last, or two mixed.
    pub picked: Picked,
    /// Drawn at the display's highest rate all the time, instead of only while something is pushed around.
    pub max_performance: bool,
    /// How opaque what falls is drawn, in percent: 10 to 100 in steps of 5.
    pub opacity: u32,
    /// The wind set from the menu, over the breeze.
    pub wind: Wind,
    /// The wind wanders on its own instead of blowing as set.
    pub wind_random: bool,
}

impl Settings {
    /// Whether snow settles anywhere.
    pub fn accumulates(&self) -> bool {
        self.ground || self.snow_on_windows || self.wallpaper
    }

    /// Whether the wallpaper is read at all: for the snow lying in it, its depth or both.
    pub fn reads_wallpaper(&self) -> bool {
        self.wallpaper || self.depth
    }

    /// Whether snowmen live in the wallpaper's picture for a snowball fight: only with its depth.
    pub fn fights(&self) -> bool {
        self.depth
    }

    pub fn load() -> Settings {
        let calm = !animations_enabled();
        // Before the slider, the intensity was one of Off, Light, Steady, Heavy and Variable.
        let stop = read(w!("snowfall")).map(|i| i.min(4) as usize);
        let welcomed = read(w!("welcomed")).is_some_and(|v| v != 0);
        let installed_at = read(w!("installedAt")).unwrap_or_else(|| {
            let stamp = if welcomed { 0 } else { now() };
            write(w!("installedAt"), stamp);
            stamp
        });
        // Before Accumulate picked where snow settles, it turned settling off everywhere at once.
        let settled = read(w!("accumulate")).is_none_or(|v| v != 0) || read(w!("settleGround")).is_some();
        Settings {
            intensity: read(w!("intensity")).map(|v| v.clamp(0, 100)).or(stop.map(|i| [0, 25, 50, 75, 50][i])).unwrap_or(if calm { 25 } else { 50 }),
            ground: read(w!("settleGround")).map_or(settled, |v| v != 0),
            melt: read(w!("meltSnow")).is_none_or(|v| v != 0),
            snow_on_windows: settled && read(w!("snowOnWindows")).is_none_or(|v| v != 0),
            behind_windows: read(w!("behindWindows")).is_some_and(|v| v != 0),
            over_full_screen: read(w!("showOverFullScreen")).is_some_and(|v| v != 0),
            behind_taskbar: read(w!("behindTaskbar")).is_some_and(|v| v != 0),
            show_in_screenshots: read(w!("showInScreenshots")).is_some_and(|v| v != 0),
            // Before Deep Interaction meant the wallpaper's depth, it meant snow settling on a selection on the desktop.
            selection: read(w!("settleSelection")).or(read(w!("deepInteraction"))).is_some_and(|v| v != 0),
            wallpaper: read(w!("settleWallpaper")).is_some_and(|v| v != 0),
            depth: read(w!("wallpaperDepth")).is_none_or(|v| v != 0),
            picture_level: read(w!("pictureLevel")).map_or(0, |v| v.min(2000)),
            fight_throws: read(w!("fightThrows")).map_or(0, |v| v.min(3)),
            welcomed,
            installed_at,
            halloween: Choice { on: read(w!("halloweenOn")).is_some_and(|v| v != 0), skipped: read(w!("halloweenSkipped")).unwrap_or(0) },
            new_year: Choice { on: read(w!("newYearOn")).is_some_and(|v| v != 0), skipped: read(w!("newYearSkipped")).unwrap_or(0) },
            max_performance: read(w!("performance")).is_some_and(|v| v == 1),
            opacity: read(w!("fallingOpacity")).map_or(100, |v| v.clamp(10, 100)),
            wind: Wind::new(read(w!("wind")).unwrap_or(0), read(w!("windDirection")).unwrap_or(Wind::CALM.direction)),
            wind_random: read(w!("windRandom")).is_some_and(|v| v != 0),
            picked: Picked::load(read(w!("mode")), read(w!("autumn")), read(w!("mixed")), [read(w!("mix0")), read(w!("mix1"))]),
        }
    }

    pub fn save(&self) {
        write(w!("intensity"), self.intensity);
        write(w!("settleGround"), self.ground as u32);
        write(w!("meltSnow"), self.melt as u32);
        write(w!("snowOnWindows"), self.snow_on_windows as u32);
        write(w!("behindWindows"), self.behind_windows as u32);
        write(w!("showOverFullScreen"), self.over_full_screen as u32);
        write(w!("behindTaskbar"), self.behind_taskbar as u32);
        write(w!("showInScreenshots"), self.show_in_screenshots as u32);
        write(w!("settleSelection"), self.selection as u32);
        write(w!("settleWallpaper"), self.wallpaper as u32);
        write(w!("wallpaperDepth"), self.depth as u32);
        write(w!("pictureLevel"), self.picture_level);
        write(w!("welcomed"), self.welcomed as u32);
        write(w!("installedAt"), self.installed_at);
        write(w!("halloweenOn"), self.halloween.on as u32);
        write(w!("halloweenSkipped"), self.halloween.skipped);
        write(w!("newYearOn"), self.new_year.on as u32);
        write(w!("newYearSkipped"), self.new_year.skipped);
        write(w!("mode"), modes::number(self.picked.mode));
        write(w!("mixed"), self.picked.mixed as u32);
        write(w!("mix0"), modes::number(self.picked.mix[0]));
        write(w!("mix1"), modes::number(self.picked.mix[1]));
        write(w!("autumn"), (self.picked.mode == Mode::Autumn) as u32);
        write(w!("performance"), self.max_performance as u32);
        write(w!("fallingOpacity"), self.opacity);
        write(w!("wind"), self.wind.strength);
        write(w!("windDirection"), self.wind.direction);
        write(w!("windRandom"), self.wind_random as u32);
    }
}

/// Keeps the snowballs thrown on their own: the menu's copy of the settings, saved whole, never hears of them.
pub fn keep_fight_throws(count: u32) {
    write(w!("fightThrows"), count);
}

pub fn opens_at_login() -> bool {
    if crate::store::packaged() {
        return crate::store::opens_at_login();
    }
    let mut buffer = [0u16; 1024];
    let mut size = (buffer.len() * 2) as u32;
    let status =
        unsafe { RegGetValueW(HKEY_CURRENT_USER, RUN, RUN_VALUE, RRF_RT_REG_SZ, None, Some(buffer.as_mut_ptr().cast::<c_void>()), Some(&mut size)) };
    if status != ERROR_SUCCESS {
        return false;
    }
    let length = buffer.iter().position(|&c| c == 0).unwrap_or(0);
    command().is_some_and(|command| command[..command.len() - 1] == buffer[..length]) && !startup_disabled()
}

/// Whether the system's startup list has Snowhush switched off: its record's first byte is odd then.
fn startup_disabled() -> bool {
    let mut record = [0u8; 64];
    let mut size = record.len() as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            STARTUP_APPROVED,
            RUN_VALUE,
            RRF_RT_REG_BINARY,
            None,
            Some(record.as_mut_ptr().cast::<c_void>()),
            Some(&mut size),
        )
    };
    status == ERROR_SUCCESS && size > 0 && record[0] & 1 == 1
}

pub fn set_opens_at_login(on: bool) -> WIN32_ERROR {
    if crate::store::packaged() {
        return crate::store::set_opens_at_login(on);
    }
    unsafe {
        if !on {
            return RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN, RUN_VALUE);
        }
        let Some(command) = command() else { return WIN32_ERROR(1) };
        let _ = RegDeleteKeyValueW(HKEY_CURRENT_USER, STARTUP_APPROVED, RUN_VALUE);
        RegSetKeyValueW(HKEY_CURRENT_USER, RUN, RUN_VALUE, REG_SZ.0, Some(command.as_ptr().cast()), (command.len() * 2) as u32)
    }
}

/// The quoted path of this executable, NUL-terminated.
fn command() -> Option<Vec<u16>> {
    let path = std::env::current_exe().ok()?;
    Some(format!("\"{}\"", path.display()).encode_utf16().chain([0]).collect())
}

fn read(name: PCWSTR) -> Option<u32> {
    let mut value = 0u32;
    let mut size = 4u32;
    let status =
        unsafe { RegGetValueW(HKEY_CURRENT_USER, KEY, name, RRF_RT_REG_DWORD, None, Some((&raw mut value).cast::<c_void>()), Some(&mut size)) };
    (status == ERROR_SUCCESS).then_some(value)
}

fn now() -> u32 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs() as u32)
}

fn write(name: PCWSTR, value: u32) {
    unsafe {
        let _ = RegSetKeyValueW(HKEY_CURRENT_USER, KEY, name, REG_DWORD.0, Some((&raw const value).cast::<c_void>()), 4);
    }
}

/// The "Animation effects" setting: off means the person prefers less motion.
pub fn animations_enabled() -> bool {
    let mut enabled = BOOL(1);
    let result = unsafe {
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some((&raw mut enabled).cast::<c_void>()), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0))
    };
    result.is_err() || enabled.as_bool()
}
