//! The windows KWin reported, turned into what the snow on one display needs, as the Windows tracker does.

use std::collections::hash_map::DefaultHasher;
use std::hash::{Hash, Hasher};

use snowhush_core::geometry::Rect;
use snowhush_core::simulation::{WindowId, WindowSurface};

use crate::source::{Display, Fixture, Report, Window};

/// Breeze and its kin round a window's top corners by a few pixels; the exact radius belongs to the
/// decoration theme and isn't reported, so this is a close guess. Maximized windows stay square.
const CORNER_RADIUS: f32 = 6.0;

/// A rectangle in logical pixels on the shared desktop, y down.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Area {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Area {
    pub fn right(&self) -> f64 {
        self.x + self.w
    }

    pub fn bottom(&self) -> f64 {
        self.y + self.h
    }

    pub fn bounds(display: &Display) -> Area {
        Area { x: display.x, y: display.y, w: display.w, h: display.h }
    }

    pub fn work(display: &Display) -> Area {
        Area { x: display.ax, y: display.ay, w: display.aw, h: display.ah }
    }
}

/// The visible part of the panel along a display's bottom edge, which snow settles on like a window's top.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shelf {
    pub id: WindowId,
    pub rect: Area,
    /// Of its top corners, left and right.
    pub radius: [f32; 2],
}

/// The bottom panel's shelf. A floating panel's window takes in the gap around it, the same on every side,
/// while the work area leaves out only the panel's thickness: the gap is half the difference. The panel's
/// top is a gap above the work area's bottom, so the work area alone would bury the snow's foot in the panel.
/// Plasma lets a floating panel down to the edge while a window touches it, as a maximized one does; it then
/// fills the room the work area leaves.
pub fn shelf(report: &Report, display: &Display) -> Option<Shelf> {
    let (bounds, work) = (Area::bounds(display), Area::work(display));
    // A dock the shell tells of is drawn exactly where it says, whether or not it keeps any room.
    if let Some(dock) = report.fixtures.iter().find(|fixture| fixture.dock && on(fixture, &bounds)) {
        return Some(Shelf { id: window_id(&dock.id), rect: fixture_rect(dock), radius: dock.radius });
    }
    let room = bounds.bottom() - work.bottom();
    if room < 4.0 {
        return None;
    }
    let panel = report.panels.iter().find(|panel| {
        (panel.y + panel.h - bounds.bottom()).abs() < 1.0
            && panel.w > panel.h
            && panel.x >= bounds.x - 1.0
            && panel.x + panel.w <= bounds.right() + 1.0
    })?;
    let gap = ((panel.h - room) / 2.0).max(0.0);
    let touched = report
        .windows
        .iter()
        .any(|window| window.solid && window.y + window.h >= work.bottom() - 1.0 && window.x < panel.x + panel.w && window.x + window.w > panel.x);
    let rect = if gap >= 1.0 && !touched {
        Area { x: panel.x + gap, y: panel.y + gap, w: panel.w - 2.0 * gap, h: panel.h - 2.0 * gap }
    } else {
        Area { x: panel.x, y: work.bottom(), w: panel.w, h: room }
    };
    // A floating panel's corners are about as round as its gap is wide; one down at the edge is square.
    let radius = if gap >= 1.0 && !touched { gap as f32 } else { 0.0 };
    Some(Shelf { id: window_id(&panel.id), rect, radius: [radius; 2] })
}

/// The least gap between a bar and a window under it for snow to lie on the window, standing up in front of the bar.
const GAP_UNDER_BAR: f64 = 3.0;

/// Where the snow shows on a display: its work area, and as much of a bar along the top as the shell lets it cover.
pub fn open(report: &Report, display: &Display) -> Area {
    let work = Area::work(display);
    let up = report.headroom.min(work.y - Area::bounds(display).y).max(0.0);
    Area { y: work.y - up, h: work.h + up, ..work }
}

fn fixture_rect(fixture: &Fixture) -> Area {
    Area { x: fixture.x, y: fixture.y, w: fixture.w, h: fixture.h }
}

/// Whether the middle of a fixture lies in this area.
fn on(fixture: &Fixture, area: &Area) -> bool {
    let (x, y) = (fixture.x + fixture.w / 2.0, fixture.y + fixture.h / 2.0);
    x >= area.x && x < area.right() && y >= area.y && y < area.bottom()
}

/// KWin names windows by UUID; the simulation by number.
pub fn window_id(id: &str) -> WindowId {
    let mut hasher = DefaultHasher::new();
    id.hash(&mut hasher);
    hasher.finish() as WindowId
}

/// The display whose snow a window's top edge belongs to: the one holding most of it. Each display has a
/// simulation of its own, and a window's snow lies in one of them, handed over as the window is dragged across.
pub fn owner<'a>(report: &'a Report, window: &Window) -> Option<&'a str> {
    let share = |display: &Display| {
        let area = Area::work(display);
        if window.y < area.y || window.y >= area.bottom() {
            return 0.0;
        }
        ((window.x + window.w).min(area.right()) - window.x.max(area.x)).max(0.0)
    };
    report
        .screens
        .iter()
        .map(|display| (display, share(display)))
        .filter(|(_, share)| *share > 0.0)
        .max_by(|a, b| a.1.total_cmp(&b.1))
        .map(|(display, _)| display.name.as_str())
}

/// Whether the window's top edge lies along the top of display `name`, right under another display, where its
/// snow has room to stand.
fn below_display(report: &Report, name: &str, window: &Window) -> bool {
    let Some(display) = report.screens.iter().find(|display| display.name == name) else { return false };
    let (area, bounds) = (Area::work(display), Area::bounds(display));
    area.y == bounds.y
        && window.y >= area.y
        && window.y < area.y + 6.0
        && report
            .screens
            .iter()
            .any(|other| other.name != name && other.y + other.h == bounds.y && other.x < window.x + window.w && other.x + other.w > window.x)
}

/// The windows on the display named `display` that snow can settle on, in its overlay coordinates: y up from
/// the bottom of `area`, which the overlay covers one logical pixel to one. Windows whose snow belongs to
/// another display only hide snow here. The shelf comes first: the panel is in front. What the shell has on the
/// desktop comes last, behind the windows, which hide its snow even while they collect none themselves.
pub fn surfaces(report: &Report, area: &Area, shelf: Option<&Shelf>, display: &str, on_windows: bool, on_fixtures: bool) -> Vec<WindowSurface> {
    let (width, height) = (area.w as f32, area.h as f32);
    let mut blockers: Vec<Rect> = Vec::new();
    let mut surfaces = Vec::new();
    // Where a bar the snow may stand in front of ends.
    let under_bar = report.screens.iter().find(|screen| screen.name == display).map(|screen| screen.ay).filter(|&y| y > area.y);
    if let Some(shelf) = shelf {
        let frame = local_rect(&shelf.rect, area);
        surfaces.push(WindowSurface {
            id: shelf.id,
            frame,
            blockers: Vec::new(),
            cover: Vec::new(),
            corner_radius: shelf.radius[0],
            corner_radius_right: shelf.radius[1],
            corner_exponent: 2.0,
        });
        blockers.push(frame);
    }
    for window in &report.windows {
        let frame = Rect {
            x: (window.x - area.x) as f32,
            y: (area.bottom() - (window.y + window.h)) as f32,
            width: window.w as f32,
            height: window.h as f32,
        };
        // One on a neighbouring display still hides the snow of a window here reaching over there.
        if window.x + window.w <= area.x || window.x >= area.right() || window.y + window.h <= area.y || window.y >= area.bottom() {
            blockers.push(frame);
            continue;
        }
        let room_above = ((window.y - area.y) as f32 >= 6.0 && frame.max_y() < height) || below_display(report, display, window);
        let on_screen = frame.max_x() > 0.0 && frame.min_x() < width && frame.max_y() > 0.0;
        // Tiled right under a bar with a gap between, even one filling the rest of the display has room for its snow, in
        // front of the bar; one against the bar, as with no gaps, would only bury it.
        let (room_above, fills_screen) = match under_bar {
            Some(y) => (room_above && window.y - y >= GAP_UNDER_BAR, window.full),
            None => (room_above, frame.width * frame.height >= width * height * 0.9),
        };
        let here = owner(report, window).is_none_or(|owner| owner == display);
        if on_windows && here && room_above && on_screen && !fills_screen && window.solid && frame.width >= 80.0 && frame.height >= 40.0 {
            let rounded = window.decorated && !window.maximized;
            let radius = window.radius.unwrap_or(if rounded { CORNER_RADIUS } else { 0.0 }).min(frame.width / 2.0).min(frame.height / 2.0);
            let region = Rect { x: frame.x, y: frame.max_y() - radius, width: frame.width, height: 40.0 + radius };
            surfaces.push(WindowSurface {
                id: window_id(&window.id),
                frame,
                blockers: blockers.iter().filter(|b| intersects(b, &region)).copied().collect(),
                cover: blockers.iter().filter(|b| intersects(b, &frame)).copied().collect(),
                corner_radius: radius,
                corner_radius_right: radius,
                corner_exponent: 2.0,
            });
        }
        blockers.push(frame);
    }
    for fixture in report.fixtures.iter().filter(|fixture| on_fixtures && !fixture.dock && on(fixture, area)) {
        let frame = local_rect(&fixture_rect(fixture), area);
        if fixture.y - area.y < 6.0 || frame.width < 40.0 || frame.height < 20.0 {
            continue;
        }
        let [left, right] = fixture.radius.map(|radius| radius.clamp(0.0, frame.width.min(frame.height) / 2.0));
        let radius = left.max(right);
        let region = Rect { x: frame.x, y: frame.max_y() - radius, width: frame.width, height: 40.0 + radius };
        surfaces.push(WindowSurface {
            id: window_id(&fixture.id),
            frame,
            blockers: blockers.iter().filter(|b| intersects(b, &region)).copied().collect(),
            cover: blockers.iter().filter(|b| intersects(b, &frame)).copied().collect(),
            corner_radius: left,
            corner_radius_right: right,
            corner_exponent: 2.0,
        });
    }
    surfaces
}

/// Every app window on one display, maximized and full-screen ones too, in its overlay coordinates as left, bottom,
/// right, top: a pumpkin hides from any over it.
pub fn covers(report: &Report, area: &Area) -> Vec<[f32; 4]> {
    report
        .windows
        .iter()
        .filter(|window| window.solid)
        .map(|window| Area { x: window.x, y: window.y, w: window.w, h: window.h })
        .filter(|rect| rect.right() > area.x && rect.x < area.right() && rect.bottom() > area.y && rect.y < area.bottom())
        .map(|rect| {
            let frame = local_rect(&rect, area);
            [frame.min_x(), frame.min_y(), frame.max_x(), frame.max_y()]
        })
        .collect()
}

/// The full-screen window covering the display with these bounds, if any: the frontmost window on it, looking past
/// ones kept above the rest, is full screen and fills it.
pub fn covering<'a>(report: &'a Report, bounds: &Area) -> Option<&'a str> {
    if report.hidden {
        return Some("the compositor");
    }
    for window in &report.windows {
        if window.x + window.w <= bounds.x || window.x >= bounds.right() || window.y + window.h <= bounds.y || window.y >= bounds.bottom() {
            continue;
        }
        // With fractional scaling a window's frame comes in fractional pixels while the display's is rounded: a
        // full-screen one falls short of it by a fraction.
        let fills = window.x <= bounds.x + 1.0
            && window.y <= bounds.y + 1.0
            && window.x + window.w >= bounds.right() - 1.0
            && window.y + window.h >= bounds.bottom() - 1.0;
        if fills && window.full {
            return Some(&window.class);
        }
        if !window.above {
            return None;
        }
    }
    None
}

/// Whether a listed window covers most of this work area, as when maximized or full screen.
pub fn fills(report: &Report, id: WindowId, area: &Area) -> bool {
    report.windows.iter().any(|window| {
        let width = ((window.x + window.w).min(area.right()) - window.x.max(area.x)).max(0.0);
        let height = ((window.y + window.h).min(area.bottom()) - window.y.max(area.y)).max(0.0);
        window_id(&window.id) == id && width * height * 10.0 >= area.w * area.h * 9.0
    })
}

/// Whether a window is still open, on this desktop or another.
pub fn exists(report: &Report, id: WindowId) -> bool {
    report.windows.iter().any(|window| window_id(&window.id) == id) || elsewhere(report, id)
}

/// Whether a window that left the list went to another desktop or activity, rather than closing or minimizing.
pub fn elsewhere(report: &Report, id: WindowId) -> bool {
    report.elsewhere.iter().any(|other| window_id(other) == id)
}

/// Which side edges of a display, left and right, have no display past them, so snow heaps up against them.
pub fn walls(display: &Display, displays: &[Display]) -> (bool, bool) {
    let (area, bounds) = (Area::work(display), Area::bounds(display));
    let beside = |x: f64, left_edge: bool| {
        displays.iter().any(|other| {
            other.name != display.name
                && other.y < bounds.bottom()
                && other.y + other.h > bounds.y
                && if left_edge { other.x + other.w == x } else { other.x == x }
        })
    };
    // A panel along a side stands between the snow and any display past it.
    (area.x != bounds.x || !beside(bounds.x, true), area.right() != bounds.right() || !beside(bounds.right(), false))
}

/// A rectangle on the shared desktop in the overlay coordinates of `area`.
pub fn local_rect(rect: &Area, area: &Area) -> Rect {
    Rect { x: (rect.x - area.x) as f32, y: (area.bottom() - rect.bottom()) as f32, width: rect.w as f32, height: rect.h as f32 }
}

fn intersects(a: &Rect, b: &Rect) -> bool {
    a.min_x() < b.max_x() && b.min_x() < a.max_x() && a.min_y() < b.max_y() && b.min_y() < a.max_y()
}

#[cfg(test)]
mod tests {
    use super::*;

    const AREA: Area = Area { x: 1920.0, y: 52.0, w: 1920.0, h: 1148.0 };

    fn fixture(id: &str, dock: bool, x: f64, y: f64, w: f64, h: f64) -> Fixture {
        Fixture { id: id.into(), layer: "shell".into(), dock, x, y, w, h, radius: [6.0, 20.0] }
    }

    fn report(windows: Vec<Window>) -> Report {
        let display = Display { name: "eDP-1".into(), x: 1920.0, y: 0.0, w: 1920.0, h: 1200.0, ax: 1920.0, ay: 52.0, aw: 1920.0, ah: 1148.0 };
        let fixtures = vec![fixture("clock", false, 3444.0, 72.0, 372.0, 156.0), fixture("dock", true, 2600.0, 1116.0, 560.0, 72.0)];
        Report { screens: vec![display], windows, fixtures, ..Report::default() }
    }

    fn window(x: f64, y: f64, w: f64, h: f64) -> Window {
        Window {
            id: "window".into(),
            class: "kitty".into(),
            x,
            y,
            w,
            h,
            solid: true,
            full: false,
            above: false,
            decorated: true,
            maximized: false,
            radius: Some(8.0),
        }
    }

    #[test]
    fn a_dock_that_keeps_no_room_is_a_shelf() {
        let report = report(Vec::new());
        let shelf = shelf(&report, &report.screens[0]).expect("a shelf");
        assert_eq!(shelf.rect, Area { x: 2600.0, y: 1116.0, w: 560.0, h: 72.0 });
        assert_eq!(shelf.radius, [6.0, 20.0]);
    }

    #[test]
    fn a_window_tiled_under_a_bar_has_room_in_front_of_it() {
        let found = |y: f64, headroom: f64| {
            let report = Report { headroom, ..report(vec![window(1925.0, y, 1910.0, 1138.0)]) };
            surfaces(&report, &open(&report, &report.screens[0]), None, "eDP-1", true, false).len()
        };
        assert_eq!(found(57.0, 0.0), 0);
        assert_eq!(found(57.0, 16.0), 1);
        // With no gap, or with no bar, as its shell went, nothing changes.
        assert_eq!(found(52.0, 16.0), 0);
        let mut bare = Report { headroom: 16.0, ..report(Vec::new()) };
        (bare.screens[0].ay, bare.screens[0].ah) = (0.0, 1200.0);
        assert_eq!(open(&bare, &bare.screens[0]), Area::bounds(&bare.screens[0]));
    }

    #[test]
    fn widgets_lie_behind_the_windows() {
        let over = report(vec![window(3300.0, 60.0, 400.0, 400.0)]);
        let found = surfaces(&over, &AREA, None, "eDP-1", true, true);
        assert_eq!(found.iter().map(|surface| surface.id).collect::<Vec<_>>(), [window_id("window"), window_id("clock")]);
        assert_eq!(found[1].blockers, [found[0].frame]);
        assert_eq!((found[1].frame.x, found[1].frame.max_y()), (1524.0, 1128.0));
        assert_eq!((found[1].corner_radius, found[1].corner_radius_right), (6.0, 20.0));
    }

    #[test]
    fn a_window_collecting_no_snow_still_hides_a_widgets() {
        let found = surfaces(&report(vec![window(3300.0, 60.0, 400.0, 400.0)]), &AREA, None, "eDP-1", false, true);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].blockers.len(), 1);
        assert!(surfaces(&report(Vec::new()), &AREA, None, "eDP-1", true, false).is_empty());
    }
}
