//! The tray icon and its menu, the same as on Windows. The tray runs on a thread of its own and sends
//! what was chosen to the snow loop.

use calloop::channel::Sender;
use ksni::menu::{CheckmarkItem, MenuItem, RadioGroup, RadioItem, StandardItem, SubMenu};

use snowhush_core::halloween::Today;
use snowhush_core::new_year::{self, Holiday};
use snowhush_core::simulation::Mode;
use snowhush_core::text::{self, tr};
use snowhush_core::wind::{self, Wind};

use crate::log;
use crate::prefs::{self, Settings};
use crate::snow::Command;

/// A glyph drawn like the Mac's menu bar ones, at the sizes a tray picks from.
macro_rules! glyph {
    ($name:literal) => {
        [
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-16.png")).as_slice(),
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-20.png")).as_slice(),
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-24.png")).as_slice(),
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-32.png")).as_slice(),
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-40.png")).as_slice(),
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-48.png")).as_slice(),
            include_bytes!(concat!("../../windows/assets/tray/", $name, "-64.png")).as_slice(),
        ]
    };
}

/// The snowflake, the leaf while leaves fall, the jack-o'-lantern while Halloween is on, the rain cloud, the cherry
/// blossom and the fir while the New Year is on, each white then black.
const GLYPHS: [[[&[u8]; 7]; 2]; 6] = [
    [glyph!("snowflake-white"), glyph!("snowflake-black")],
    [glyph!("leaf-white"), glyph!("leaf-black")],
    [glyph!("pumpkin-white"), glyph!("pumpkin-black")],
    [glyph!("rain-white"), glyph!("rain-black")],
    [glyph!("blossom-white"), glyph!("blossom-black")],
    [glyph!("fir-white"), glyph!("fir-black")],
];
/// The panel's menu can't hold a slider: Intensity and Opacity offer these, in percent.
const INTENSITY_STOPS: [u32; 5] = [0, 25, 50, 75, 100];
const OPACITY_STOPS: [u32; 5] = [100, 80, 60, 40, 20];
/// How big snowflakes, leaves and petals are drawn, in percent.
const FLAKE_SIZE_STOPS: [u32; 6] = [75, 100, 125, 150, 200, 250];
const SPONSORS: &str = "https://github.com/sponsors/mbezruchko";

pub struct Tray {
    settings: Settings,
    commands: Sender<Command>,
    glyphs: [[Vec<ksni::Icon>; 2]; 6],
    /// The year and whether it is Halloween, and the same for the New Year: the snow loop keeps them up to date.
    pub today: Today,
    pub new_year_today: Today,
    /// Whether the desktop is light, so the panel wants a black glyph: the snow loop keeps it up to date.
    pub light: bool,
    /// The snowball fight's room as the menu shows it: what is going on, whether hosting it, and whether in one at all.
    pub fight: (Option<String>, bool, bool),
}

impl Tray {
    pub fn new(settings: Settings, commands: Sender<Command>) -> Tray {
        let glyphs = GLYPHS.map(|colors| colors.map(|pictures| icons(&pictures)));
        Tray { settings, commands, glyphs, today: Today::default(), new_year_today: Today::default(), light: false, fight: (None, false, false) }
    }

    fn holiday(&self) -> Option<Holiday> {
        let settings = &self.settings;
        new_year::holiday(settings.picked.modes() == [Mode::Snow], settings.new_year, self.new_year_today, settings.halloween, self.today)
    }

    fn change(&mut self, change: impl FnOnce(&mut Settings) -> Command) {
        let command = change(&mut self.settings);
        self.settings.save();
        let _ = self.commands.send(command);
    }

    fn pick(&mut self, mode: Mode) {
        if self.settings.picked.pick(mode) {
            self.switch_modes();
        }
    }

    fn switch_modes(&mut self) {
        self.settings.save();
        let calm = !prefs::animations_enabled();
        let _ = self.commands.send(Command::Mode { picked: self.settings.picked, calm });
    }
}

impl ksni::Tray for Tray {
    const MENU_ON_ACTIVATE: bool = true;

    fn id(&self) -> String {
        "snowhush".into()
    }

    fn title(&self) -> String {
        "Snowhush".into()
    }

    fn category(&self) -> ksni::Category {
        ksni::Category::ApplicationStatus
    }

    fn icon_pixmap(&self) -> Vec<ksni::Icon> {
        let glyph = if let Some(holiday) = self.holiday() {
            if holiday == Holiday::Halloween { 2 } else { 5 }
        } else {
            match self.settings.picked.mode {
                Mode::Snow => 0,
                Mode::Autumn => 1,
                Mode::Rain => 3,
                Mode::Blossom => 4,
            }
        };
        self.glyphs[glyph][usize::from(self.light)].clone()
    }

    fn watcher_online(&self) {
        log!("tray: the panel's tray is back");
    }

    /// Waits for a panel's tray to come, as when Snowhush starts before the panel.
    fn watcher_offline(&self, reason: ksni::OfflineReason) -> bool {
        log!("tray: no panel's tray yet ({reason:?})");
        true
    }

    fn tool_tip(&self) -> ksni::ToolTip {
        ksni::ToolTip { title: "Snowhush".into(), ..Default::default() }
    }

    fn menu(&self) -> Vec<MenuItem<Self>> {
        let settings = self.settings;
        let picked = settings.picked.modes();
        let falling: Vec<Mode> = Mode::ALL.iter().copied().filter(|mode| picked.contains(mode)).collect();
        // Rain doesn't lie anywhere: nothing to keep, melt or clear.
        let heaps: Vec<Mode> = falling.iter().copied().filter(|&mode| mode != Mode::Rain).collect();
        let lies = !heaps.is_empty();
        let melt = tr(if heaps.contains(&Mode::Snow) {
            "melt.snow"
        } else if heaps == [Mode::Blossom] {
            "melt.blossom"
        } else {
            "melt.autumn"
        });
        let mut kinds: Vec<MenuItem<Self>> = vec![
            CheckmarkItem {
                label: tr("mixed").into(),
                checked: settings.picked.mixed,
                activate: Box::new(|tray: &mut Tray| {
                    tray.settings.picked.toggle_mixed();
                    tray.switch_modes();
                }),
                ..Default::default()
            }
            .into(),
            MenuItem::Separator,
        ];
        let labels = [tr("snow"), tr("autumn"), tr("rain"), tr("blossom")];
        if settings.picked.mixed {
            // Mixed, the kinds are checkboxes: a third picked takes the place of the one picked before the other.
            for (&mode, &label) in Mode::ALL.iter().zip(&labels) {
                kinds.push(
                    CheckmarkItem {
                        label: label.into(),
                        checked: picked.contains(&mode),
                        activate: Box::new(move |tray: &mut Tray| tray.pick(mode)),
                        ..Default::default()
                    }
                    .into(),
                );
            }
        } else {
            kinds.push(
                RadioGroup {
                    selected: Mode::ALL.iter().position(|&m| m == settings.picked.mode).unwrap_or(0),
                    select: Box::new(|tray: &mut Tray, index| {
                        if let Some(&mode) = Mode::ALL.get(index) {
                            tray.pick(mode);
                        }
                    }),
                    options: labels.iter().map(|&label| RadioItem { label: label.into(), ..Default::default() }).collect(),
                }
                .into(),
            );
        }
        kinds.extend([
            MenuItem::Separator,
            CheckmarkItem {
                label: tr("halloween").into(),
                checked: settings.halloween.wanted(self.today),
                enabled: falling == [Mode::Snow],
                activate: Box::new(|tray: &mut Tray| {
                    let (today, new_year_today) = (tray.today, tray.new_year_today);
                    tray.change(|settings| {
                        settings.halloween = settings.halloween.toggled(today);
                        if settings.halloween.wanted(today) {
                            settings.new_year = settings.new_year.turned_off(new_year_today);
                        }
                        Command::Holidays { halloween: settings.halloween, new_year: settings.new_year }
                    })
                }),
                ..Default::default()
            }
            .into(),
            CheckmarkItem {
                label: tr("newyear").into(),
                checked: settings.new_year.wanted(self.new_year_today),
                enabled: falling == [Mode::Snow],
                activate: Box::new(|tray: &mut Tray| {
                    let (today, new_year_today) = (tray.today, tray.new_year_today);
                    tray.change(|settings| {
                        settings.new_year = settings.new_year.toggled(new_year_today);
                        if settings.new_year.wanted(new_year_today) {
                            settings.halloween = settings.halloween.turned_off(today);
                        }
                        Command::Holidays { halloween: settings.halloween, new_year: settings.new_year }
                    })
                }),
                ..Default::default()
            }
            .into(),
        ]);
        // Top to bottom, as they lie on the screen. Rain splashes on the ground whatever Ground says, so with only rain
        // falling it isn't offered.
        let surfaces = vec![
            CheckmarkItem {
                label: tr("surface.windows").into(),
                checked: settings.snow_on_windows,
                activate: Box::new(|tray: &mut Tray| {
                    tray.change(|settings| {
                        settings.snow_on_windows = !settings.snow_on_windows;
                        Command::SnowOnWindows(settings.snow_on_windows)
                    })
                }),
                ..Default::default()
            }
            .into(),
            CheckmarkItem {
                label: tr("surface.panel").into(),
                checked: settings.panel,
                activate: Box::new(|tray: &mut Tray| {
                    tray.change(|settings| {
                        settings.panel = !settings.panel;
                        Command::Panel(settings.panel)
                    })
                }),
                ..Default::default()
            }
            .into(),
            CheckmarkItem {
                label: tr("surface.ground").into(),
                checked: settings.ground,
                visible: lies,
                activate: Box::new(|tray: &mut Tray| {
                    tray.change(|settings| {
                        settings.ground = !settings.ground;
                        Command::Ground(settings.ground)
                    })
                }),
                ..Default::default()
            }
            .into(),
            CheckmarkItem {
                label: tr("surface.wallpaper").into(),
                checked: settings.wallpaper,
                activate: Box::new(|tray: &mut Tray| {
                    tray.change(|settings| {
                        settings.wallpaper = !settings.wallpaper;
                        Command::Wallpaper(settings.wallpaper)
                    })
                }),
                ..Default::default()
            }
            .into(),
        ];
        // The panel's menu can't hold the Mac's pad either: Wind offers its strengths and eight ways, none chosen while
        // the wind wanders; choosing one has it blow as set again.
        let (blowing, set) = (settings.wind, !settings.wind_random);
        let set_wind = |change: fn(Wind, u32) -> Wind| {
            move |tray: &mut Tray, index: usize| {
                tray.change(|settings| {
                    settings.wind = change(settings.wind, index as u32);
                    settings.wind_random = false;
                    Command::Wind { wind: settings.wind, random: false }
                })
            }
        };
        let winds = vec![
            RadioGroup {
                selected: if set { wind::STOPS.iter().position(|&stop| stop == blowing.strength).unwrap_or(usize::MAX) } else { usize::MAX },
                select: Box::new(set_wind(|wind, index| Wind::new(wind::STOPS.get(index as usize).copied().unwrap_or(0), wind.direction))),
                options: wind::STOPS
                    .iter()
                    .map(|&stop| RadioItem { label: if stop == 0 { tr("calm").into() } else { format!("{stop}%") }, ..Default::default() })
                    .collect(),
            }
            .into(),
            MenuItem::Separator,
            RadioGroup {
                selected: if set && blowing.strength > 0 { blowing.compass().unwrap_or(usize::MAX) } else { usize::MAX },
                select: Box::new(set_wind(|wind, index| Wind::new(wind.strength, index * 45))),
                options: wind::ARROWS
                    .iter()
                    .map(|&arrow| RadioItem { label: arrow.into(), enabled: set && blowing.strength > 0, ..Default::default() })
                    .collect(),
            }
            .into(),
            MenuItem::Separator,
            CheckmarkItem {
                label: tr("random").into(),
                checked: settings.wind_random,
                activate: Box::new(|tray: &mut Tray| {
                    tray.change(|settings| {
                        settings.wind_random = !settings.wind_random;
                        Command::Wind { wind: settings.wind, random: settings.wind_random }
                    })
                }),
                ..Default::default()
            }
            .into(),
            StandardItem {
                label: tr("reset").into(),
                // Only while the wind is off its default: calm, set by hand.
                enabled: settings.wind_random || blowing.strength > 0,
                activate: Box::new(|tray: &mut Tray| {
                    tray.change(|settings| {
                        settings.wind = Wind::CALM;
                        settings.wind_random = false;
                        Command::Wind { wind: Wind::CALM, random: false }
                    })
                }),
                ..Default::default()
            }
            .into(),
        ];
        vec![
            SubMenu {
                label: tr("intensity").into(),
                submenu: vec![
                    RadioGroup {
                        selected: INTENSITY_STOPS.iter().position(|&stop| stop == settings.intensity).unwrap_or(usize::MAX),
                        select: Box::new(|tray: &mut Tray, index| {
                            let Some(&intensity) = INTENSITY_STOPS.get(index) else { return };
                            tray.change(|settings| {
                                settings.intensity = intensity;
                                Command::Intensity(intensity as f32 / 100.0)
                            });
                        }),
                        options: INTENSITY_STOPS
                            .iter()
                            .map(|&stop| RadioItem { label: if stop == 0 { tr("off").into() } else { format!("{stop}%") }, ..Default::default() })
                            .collect(),
                    }
                    .into(),
                ],
                ..Default::default()
            }
            .into(),
            SubMenu {
                label: tr("opacity").into(),
                submenu: vec![
                    RadioGroup {
                        selected: OPACITY_STOPS.iter().position(|&stop| stop == settings.opacity).unwrap_or(usize::MAX),
                        select: Box::new(|tray: &mut Tray, index| {
                            let Some(&opacity) = OPACITY_STOPS.get(index) else { return };
                            tray.change(|settings| {
                                settings.opacity = opacity;
                                Command::FallingOpacity(opacity as f32 / 100.0)
                            });
                        }),
                        options: OPACITY_STOPS.iter().map(|stop| RadioItem { label: format!("{stop}%"), ..Default::default() }).collect(),
                    }
                    .into(),
                ],
                ..Default::default()
            }
            .into(),
            SubMenu {
                label: tr("flake_size").into(),
                visible: lies,
                submenu: vec![
                    RadioGroup {
                        selected: FLAKE_SIZE_STOPS.iter().position(|&stop| stop == settings.flake_size).unwrap_or(usize::MAX),
                        select: Box::new(|tray: &mut Tray, index| {
                            let Some(&size) = FLAKE_SIZE_STOPS.get(index) else { return };
                            tray.change(|settings| {
                                settings.flake_size = size;
                                Command::FlakeSize(size)
                            });
                        }),
                        options: FLAKE_SIZE_STOPS.iter().map(|stop| RadioItem { label: format!("{stop}%"), ..Default::default() }).collect(),
                    }
                    .into(),
                ],
                ..Default::default()
            }
            .into(),
            SubMenu { label: tr("accumulate").into(), submenu: surfaces, ..Default::default() }.into(),
            SubMenu { label: tr("wind").into(), submenu: winds, ..Default::default() }.into(),
            SubMenu { label: tr("mode").into(), submenu: kinds, ..Default::default() }.into(),
            SubMenu {
                label: tr("fight").into(),
                visible: settings.fights(),
                submenu: vec![
                    StandardItem {
                        // Out of a room, how to throw.
                        label: self.fight.0.clone().unwrap_or_else(|| tr("fight.hint.snowman").to_string()),
                        enabled: false,
                        ..Default::default()
                    }
                    .into(),
                    StandardItem {
                        label: tr(if self.fight.1 { "fight.copy" } else { "fight.invite" }).into(),
                        activate: Box::new(|tray: &mut Tray| {
                            let _ = tray.commands.send(Command::FightInvite);
                        }),
                        ..Default::default()
                    }
                    .into(),
                    StandardItem {
                        label: tr("fight.join").into(),
                        activate: Box::new(|tray: &mut Tray| {
                            let _ = tray.commands.send(Command::FightJoin);
                        }),
                        ..Default::default()
                    }
                    .into(),
                    StandardItem {
                        label: tr("fight.leave").into(),
                        visible: self.fight.2,
                        activate: Box::new(|tray: &mut Tray| {
                            let _ = tray.commands.send(Command::FightLeave);
                        }),
                        ..Default::default()
                    }
                    .into(),
                ],
                ..Default::default()
            }
            .into(),
            StandardItem {
                label: text::kinds("clear", &heaps).into(),
                visible: lies,
                activate: Box::new(|tray: &mut Tray| {
                    let _ = tray.commands.send(Command::ClearSnow(!prefs::animations_enabled()));
                }),
                ..Default::default()
            }
            .into(),
            MenuItem::Separator,
            SubMenu {
                label: tr("settings").into(),
                submenu: vec![
                    StandardItem { label: tr("behavior").into(), enabled: false, ..Default::default() }.into(),
                    CheckmarkItem {
                        label: melt.into(),
                        checked: settings.melt,
                        enabled: settings.accumulates(),
                        visible: lies,
                        activate: Box::new(|tray: &mut Tray| {
                            tray.change(|settings| {
                                settings.melt = !settings.melt;
                                Command::Melt(settings.melt)
                            })
                        }),
                        ..Default::default()
                    }
                    .into(),
                    CheckmarkItem {
                        label: tr("deep").into(),
                        checked: settings.depth,
                        activate: Box::new(|tray: &mut Tray| {
                            tray.change(|settings| {
                                settings.depth = !settings.depth;
                                Command::Depth(settings.depth)
                            })
                        }),
                        ..Default::default()
                    }
                    .into(),
                    MenuItem::Separator,
                    StandardItem { label: tr("display").into(), enabled: false, ..Default::default() }.into(),
                    CheckmarkItem {
                        label: tr("behind").into(),
                        checked: settings.behind_windows,
                        activate: Box::new(|tray: &mut Tray| {
                            tray.change(|settings| {
                                settings.behind_windows = !settings.behind_windows;
                                Command::BehindWindows(settings.behind_windows)
                            })
                        }),
                        ..Default::default()
                    }
                    .into(),
                    CheckmarkItem {
                        label: tr("full_screen").into(),
                        checked: settings.over_full_screen,
                        enabled: !settings.behind_windows,
                        activate: Box::new(|tray: &mut Tray| {
                            tray.change(|settings| {
                                settings.over_full_screen = !settings.over_full_screen;
                                Command::OverFullScreen(settings.over_full_screen)
                            })
                        }),
                        ..Default::default()
                    }
                    .into(),
                    CheckmarkItem {
                        label: tr("screenshots").into(),
                        checked: settings.show_in_screenshots,
                        activate: Box::new(|tray: &mut Tray| {
                            tray.change(|settings| {
                                settings.show_in_screenshots = !settings.show_in_screenshots;
                                Command::ShowInScreenshots(settings.show_in_screenshots)
                            })
                        }),
                        ..Default::default()
                    }
                    .into(),
                    CheckmarkItem {
                        label: tr("performance").into(),
                        checked: settings.max_performance,
                        activate: Box::new(|tray: &mut Tray| {
                            tray.change(|settings| {
                                settings.max_performance = !settings.max_performance;
                                Command::Performance(settings.max_performance)
                            })
                        }),
                        ..Default::default()
                    }
                    .into(),
                    MenuItem::Separator,
                    StandardItem { label: tr("general").into(), enabled: false, ..Default::default() }.into(),
                    CheckmarkItem {
                        label: tr("login").into(),
                        checked: prefs::opens_at_login(),
                        activate: Box::new(|_: &mut Tray| {
                            let on = !prefs::opens_at_login();
                            let status = prefs::set_opens_at_login(on);
                            log!("open at login {on}: {status:?}");
                        }),
                        ..Default::default()
                    }
                    .into(),
                ],
                ..Default::default()
            }
            .into(),
            StandardItem { label: tr("support").into(), activate: Box::new(|_: &mut Tray| open(SPONSORS)), ..Default::default() }.into(),
            StandardItem {
                label: tr("quit").into(),
                icon_name: "application-exit".into(),
                activate: Box::new(|tray: &mut Tray| {
                    let _ = tray.commands.send(Command::Quit);
                }),
                ..Default::default()
            }
            .into(),
        ]
    }
}

fn open(url: &str) {
    match std::process::Command::new("xdg-open").arg(url).spawn() {
        Ok(mut child) => {
            std::thread::spawn(move || child.wait());
        }
        Err(error) => log!("xdg-open {url}: {error}"),
    }
}

/// An icon in the sizes a tray picks from, as ARGB in network byte order.
fn icons(pictures: &[&[u8]]) -> Vec<ksni::Icon> {
    pictures
        .iter()
        .filter_map(|png| {
            let picture = image::load_from_memory(png).ok()?.to_rgba8();
            let data = picture.pixels().flat_map(|pixel| [pixel[3], pixel[0], pixel[1], pixel[2]]).collect();
            Some(ksni::Icon { width: picture.width() as i32, height: picture.height() as i32, data })
        })
        .collect()
}
