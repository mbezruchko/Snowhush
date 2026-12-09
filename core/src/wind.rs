//! The wind set from the menu, or left to wander, as the Mac's `Wind` has it.

use std::collections::hash_map::RandomState;
use std::hash::{BuildHasher, Hasher};
use std::sync::OnceLock;
use std::time::Instant;

use crate::geometry::V2;
use crate::text::tr;

const PERIOD: f64 = 45.0;

/// The eight ways it can blow, clockwise from straight up, as arrows: a menu with no pad offers these.
pub const ARROWS: [&str; 8] = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"];
/// The strengths a menu with no pad offers, in percent.
pub const STOPS: [u32; 5] = [0, 25, 50, 75, 100];

/// The wind set from the menu, which blows over the breeze, in whole numbers as Windows and Linux keep it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Wind {
    /// In percent, from 0, still, to 100, in steps of 5.
    pub strength: u32,
    /// Which way it blows, in degrees clockwise from straight up, below 360.
    pub direction: u32,
}

impl Wind {
    pub const CALM: Wind = Wind { strength: 0, direction: 90 };

    pub fn new(strength: u32, direction: u32) -> Wind {
        Wind { strength: (strength.min(100) + 2) / 5 * 5, direction: direction % 360 }
    }

    /// x to the right, y up, at most 1 long.
    pub fn vector(self) -> V2 {
        let angle = (self.direction as f32).to_radians();
        V2::new(angle.sin(), angle.cos()) * (self.strength as f32 / 100.0)
    }

    /// The strength and an arrow the way it blows, or calm.
    pub fn summary(self) -> String {
        if self.strength == 0 {
            return tr("calm").to_string();
        }
        format!("{}% {}", self.strength, ARROWS[((self.direction as f32 + 22.5) / 45.0) as usize % 8])
    }

    /// Which of the eight `ARROWS` it blows along, if any.
    pub fn compass(self) -> Option<usize> {
        (self.direction % 45 == 0).then_some(self.direction as usize / 45)
    }

    /// The wind a pad sets with its handle dragged to `at` from its middle, x to the right and y up, where full
    /// strength reaches `reach` across and up and down: strength in steps of 5%, calm near the middle keeping
    /// `direction`, and the direction caught on the eight compass points within a few degrees of one.
    pub fn dragged(at: V2, reach: V2, direction: u32) -> Wind {
        let share = (at.x.abs() / reach.x).max(at.y.abs() / reach.y).min(1.0);
        let strength = (share * 20.0).round() as u32 * 5;
        if strength < 10 {
            return Wind::new(0, direction);
        }
        let degrees = at.x.atan2(at.y).to_degrees();
        let compass = (degrees / 45.0).round() * 45.0;
        let degrees = if (degrees - compass).abs() < 5.0 { compass } else { degrees.round() };
        Wind::new(strength, (degrees as i32).rem_euclid(360) as u32)
    }
}

/// Where a pad draws the handle for `wind` from its middle, x to the right and y up, in the units of `reach`: out
/// along the wind's own way, as far as its strength goes where full strength reaches `reach` across and up and down.
pub fn handle(wind: V2, reach: V2) -> V2 {
    let strength = wind.length();
    let share = (wind.x.abs() / reach.x).max(wind.y.abs() / reach.y);
    if share > 0.0 { wind * (strength / share) } else { V2::ZERO }
}

/// The wind left to wander now: one seed for this launch and one clock, so it blows alike on every display and the
/// menu shows it as it blows.
pub fn wandering_now() -> V2 {
    static LAUNCH: OnceLock<(Instant, u64)> = OnceLock::new();
    let &(started, seed) = LAUNCH.get_or_init(|| (Instant::now(), RandomState::new().build_hasher().finish().max(1)));
    wandering(started.elapsed().as_secs_f64(), seed)
}

/// The wind left to wander, x to the right and y up, at most 1 long: read off a clock every display shares, with one
/// `seed` for them all, it blows alike on each. Every 45 seconds a new one eases in over the last, mostly sideways:
/// now a lull, mostly a steady wind, now and then a gale. It keeps to one side for three in a row, and comes and goes
/// a little in gusts all along.
pub fn wandering(seconds: f64, seed: u64) -> V2 {
    let k = (seconds / PERIOD).floor() as i64;
    let into = seconds - k as f64 * PERIOD;
    let (from, to) = (target(k - 1, seed), target(k, seed));
    let t = (into / (12.0 + 8.0 * unit(k, 5, seed))).min(1.0);
    let ease = t * t * t * (t * (6.0 * t - 15.0) + 10.0);
    let gusts = 1.0 + 0.12 * (seconds * 0.83).sin() * (seconds * 0.29 + 1.3).sin();
    let x = (from.0 + (to.0 - from.0) * ease) * gusts;
    let y = (from.1 + (to.1 - from.1) * ease) * gusts;
    let length = x.hypot(y);
    let scale = if length > 1.0 { 1.0 / length } else { 1.0 };
    V2::new((x * scale) as f32, (y * scale) as f32)
}

fn target(k: i64, seed: u64) -> (f64, f64) {
    let roll = unit(k, 0, seed);
    let spread = unit(k, 1, seed);
    let strength = if roll < 0.2 {
        0.03 + 0.12 * spread
    } else if roll < 0.75 {
        0.2 + 0.3 * spread
    } else {
        0.55 + 0.3 * spread
    };
    let side = if unit(k.div_euclid(3), 2, seed) < 0.5 { 1.0 } else { -1.0 };
    // Degrees below level, or above for less than zero; steep only now and then.
    let tilt = (if unit(k, 3, seed) < 0.8 { 30.0 } else { 70.0 }) * (2.0 * unit(k, 4, seed) - 1.0);
    let angle = (90.0_f64 + tilt).to_radians();
    (side * strength * angle.sin(), strength * angle.cos())
}

/// A number from 0 to 1 for `k` and `salt`, the same for every display.
fn unit(k: i64, salt: u64, seed: u64) -> f64 {
    let mut z = seed.wrapping_add((k as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15)).wrapping_add(salt.wrapping_mul(0xD1B5_4A32_D192_ED03));
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^= z >> 31;
    (z >> 11) as f64 / (1u64 << 53) as f64
}
