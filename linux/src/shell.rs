//! The desktop shell's docks and widgets, which snow settles on as it does on windows. A shell draws them on layer
//! surfaces, and a compositor tells only how big those are, which is often far more than what is drawn: a dock's may
//! be as wide as the display, and one may hold a dozen widgets. So the shell itself says where they are, in
//! `$XDG_RUNTIME_DIR/snowhush-surfaces.json`, written whole whenever something in it changes:
//!
//! ```json
//! { "surfaces": [{ "id": "dock", "layer": "my-dock", "dock": true, "x": 700, "y": 1000, "w": 500, "h": 60, "radius": [8, 8] }] }
//! ```
//!
//! Places are in logical pixels on the shared desktop, y down. A `dock` stands along the bottom in front of the
//! windows; anything else lies on the desktop behind them. What it lists counts only while a layer surface with the
//! namespace `layer` shows, so a shell that crashed leaves no snow hanging in the air.
//!
//! Beside `surfaces`, a `headroom` lets the snow start that far up in front of a bar along the top whose lower edge is
//! clear: windows tiled right under the bar, with hardly a gap, then have room for snow too.

use std::collections::HashSet;
use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime};

use serde::Deserialize;

use crate::log;
use crate::source::Fixture;

/// Past this many bytes the file isn't read: no desktop has that much on it.
const LIMIT: u64 = 256 << 10;
/// A window's snow never stands higher than this.
const MOST_HEADROOM: f64 = 40.0;
/// How long after a layer came or went they are asked for once more: one fading out may still be listed at first.
const AGAIN: Duration = Duration::from_secs(1);

#[derive(Deserialize)]
struct Told {
    surfaces: Vec<Fixture>,
    #[serde(default)]
    headroom: f64,
}

pub struct Shell {
    path: Option<PathBuf>,
    /// When the file was last written and how long it was, as last read.
    stamp: Option<(SystemTime, u64)>,
    told: Vec<Fixture>,
    headroom: f64,
    layers: HashSet<String>,
    /// When to ask for the layers again.
    ask_at: Option<Instant>,
    /// Whether to ask once more after that.
    again: bool,
}

impl Shell {
    pub fn new() -> Shell {
        Shell::reading(std::env::var_os("XDG_RUNTIME_DIR").map(|folder| PathBuf::from(folder).join("snowhush-surfaces.json")))
    }

    fn reading(path: Option<PathBuf>) -> Shell {
        Shell { path, stamp: None, told: Vec::new(), headroom: 0.0, layers: HashSet::new(), ask_at: None, again: false }
    }

    /// A layer surface came or went.
    pub fn layers_changed(&mut self, now: Instant) {
        self.ask_at = Some(now);
        self.again = true;
    }

    /// What the shell has on the displays now. Cheap enough to ask for as often as the windows: the file is read only
    /// once it changed, and `layers`, the namespaces showing, asked for only when some came or went.
    pub fn fixtures(&mut self, now: Instant, layers: impl FnOnce() -> Result<HashSet<String>, String>) -> Vec<Fixture> {
        if self.read() {
            self.layers_changed(now);
        }
        if self.told.is_empty() {
            return Vec::new();
        }
        if self.ask_at.is_some_and(|at| now >= at) {
            self.ask_at = std::mem::take(&mut self.again).then(|| now + AGAIN);
            match layers() {
                Ok(layers) => self.layers = layers,
                Err(error) => log!("shell: {error}"),
            }
        }
        self.told.iter().filter(|fixture| self.layers.contains(&fixture.layer)).cloned().collect()
    }

    /// How far snow may stand up in front of a bar along the top, as last read by `fixtures`.
    pub fn headroom(&self) -> f64 {
        self.headroom
    }

    /// Reads the file if it changed; returns whether it did.
    fn read(&mut self) -> bool {
        let Some(path) = &self.path else { return false };
        let stamp = std::fs::metadata(path).ok().and_then(|file| Some((file.modified().ok()?, file.len())));
        if stamp == self.stamp {
            return false;
        }
        self.stamp = stamp;
        if stamp.is_none_or(|(_, length)| length > LIMIT) {
            self.told.clear();
            self.headroom = 0.0;
            return true;
        }
        let told = std::fs::read(path).map_err(|error| error.to_string());
        match told.and_then(|text| serde_json::from_slice::<Told>(&text).map_err(|error| error.to_string())) {
            Ok(told) => {
                let sound = |f: &Fixture| [f.x, f.y, f.w, f.h].iter().all(|v| v.is_finite()) && f.radius.iter().all(|v| v.is_finite());
                self.headroom = if told.headroom.is_finite() { told.headroom.clamp(0.0, MOST_HEADROOM) } else { 0.0 };
                self.told = told.surfaces.into_iter().filter(sound).collect();
            }
            // Keeps what it told last: caught half written, it is read again once it is whole.
            Err(error) => log!("shell: {}: {error}", path.display()),
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn follows_the_file_and_the_layers() {
        let path = std::env::temp_dir().join(format!("snowhush-surfaces-{}.json", std::process::id()));
        let write = |text: &str| std::fs::write(&path, text).expect("written");
        let showing = || Ok(HashSet::from(["hud-dock".to_string()]));
        let mut shell = Shell::reading(Some(path.clone()));
        let now = Instant::now();
        assert!(shell.fixtures(now, || unreachable!()).is_empty());

        write(
            r#"{"surfaces": [{"id": "dock", "layer": "hud-dock", "dock": true, "x": 1, "y": 2, "w": 300, "h": 40},
            {"id": "clock", "layer": "hud-widgets", "x": 1, "y": 2, "w": 300, "h": 40, "radius": [6, 20]}], "headroom": 16}"#,
        );
        let found = shell.fixtures(now, showing);
        assert_eq!(found.iter().map(|fixture| fixture.id.as_str()).collect::<Vec<_>>(), ["dock"]);
        assert!(found[0].dock);
        assert_eq!(shell.headroom(), 16.0);
        // Nothing changed: the layers aren't asked for.
        assert_eq!(shell.fixtures(now, || unreachable!()).len(), 1);

        // Its layer closed: still listed while it fades out, it is asked for once more.
        shell.layers_changed(now);
        assert_eq!(shell.fixtures(now, showing).len(), 1);
        assert!(shell.fixtures(now + AGAIN, || Ok(HashSet::new())).is_empty());
        assert!(shell.fixtures(now + AGAIN * 3, || unreachable!()).is_empty());

        // Half written, what it told last holds.
        write("{");
        assert_eq!(shell.fixtures(now, showing).len(), 1);
        std::fs::remove_file(&path).expect("removed");
        assert!(shell.fixtures(now, showing).is_empty());
        assert_eq!(shell.headroom(), 0.0);
    }
}
