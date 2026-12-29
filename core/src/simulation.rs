use std::collections::hash_map::RandomState;
use std::collections::{HashMap, HashSet};
use std::f32::consts::{FRAC_1_PI, FRAC_PI_2, PI, TAU};
use std::hash::{BuildHasher, Hasher};
use std::ops::Range;

use crate::geometry::{Rect, V2, smoothstep};
use crate::layer::{Blend, SnowLayer};

mod fight;
mod fireworks;
mod ghosts;
mod neighbours;
mod picture;
mod pumpkins;
mod rain;
mod tree;

pub use fight::Arrival;
pub use fireworks::{Fireworks, Flash, Shell, Spark};
use ghosts::Haunting;
pub use neighbours::{Borrowed, Carried, Caught, Mapping, Stray};
pub use picture::DEEPEST as PICTURE_DEEPEST;
use picture::Picture;
use pumpkins::Pumpkins;
use rain::Rain;
pub use tree::{
    BOUGH_SEGMENTS, Bauble, Bough, Bulb, CELL_COUNT, HandPhase, Present, TREE_EXTENT, TREE_HEIGHT, Tree, TreeBulb, TreeDrawing, TreePiece,
    cell_along, profile, spark_pieces,
};

pub type WindowId = isize;

pub const COLUMN_WIDTH: f32 = 2.0;
const GROUND_DEPTH: f32 = 40.0;
const LEDGE_DEPTH: f32 = 14.0;
const THAW_DEPTH: f32 = 8.0;
const LEDGE_THAW_DEPTH: f32 = 4.0;
const THAW_RATE: f32 = 0.02;
const THAW_TIME: f32 = 30.0;
const THAW_BALANCE: f32 = 184.0;
const THAW_EXPONENT: f32 = 0.74;
const DEPOSITION: f32 = 1.1;
const REPOSE: f32 = 0.8;
const ROUNDING: f32 = 0.15;
const CURSOR_RADIUS: f32 = 10.0;
const CURSOR_OFFSET: V2 = V2::new(4.0, -8.0);
const GRAVITY: f32 = 2500.0;
const GRAIN_DRAG: f32 = 0.8;
const MAX_GRAINS: usize = 12000;
const PHASE_WRAP: f32 = 20.0 * PI;
const LEDGE_INSET: f32 = 0.0;
const GRIP: f32 = 3.0;
const SLIP: f32 = 2.0;
const BREAK_LIFT: f32 = 10.0;
/// Snow sticks to a window: it only lets go when pulled away harder than this, on top of its weight.
const ADHESION: f32 = 3500.0;
const SHAKING: f32 = 4.0;
/// Leaves hold together far less than snow: a heap of them flies apart as soon as it lifts off its window at all,
/// and a shake that would only stir snow throws them off.
const LEAF_BREAK_LIFT: f32 = 2.0;
const LEAF_SHAKING: f32 = 0.8;
/// Leaves hardly stick to a window and slide over it easily: shaken, the window moves out from under them.
const LEAF_ADHESION: f32 = 500.0;
const LEAF_GRIP: f32 = 0.8;
const LEAF_SLIP: f32 = 0.5;
/// The height of the display, in points, the way snow comes off a moving window was tuned on, on the Mac.
const TUNED_HEIGHT: f32 = 1440.0;
/// The pointer speeds up less with a flick of the hand on Windows and under libinput than on the Mac, so a window
/// is jerked up and down slower by the same hand: those jolts count for this much more.
const POINTER_GAIN: f32 = 2.0;
const JUMP_SPEED: f32 = 6000.0;
const TRACK_TIME: f32 = 0.06;
const REGROWTH: f32 = 0.4;
const MAX_MOTES: usize = 1500;
/// However much snow goes up at once, this much dust hangs in the air, and this much joins it in a step.
const MAX_DUST: usize = 900;
const DUST_AT_ONCE: usize = 40;
/// Pieces of dust for each square point of snow thrown up.
const DUST_SHARE: f32 = 0.22;
const GUST_SWEEP: f32 = 0.6;
const CLEAR_SWEEP: f32 = 2.6;
const GUST_TAIL: f32 = 1.6;
const GUST_WIND: f32 = 1000.0;
const AUTO_CLEAR_HEIGHT: f32 = 0.5;
/// The menu's wind at full strength blows across this fast.
const WIND_MAX: f32 = 150.0;
/// The snowfall is caught this long after the drifts, so it trails behind their powder.
const GUST_LAG: f32 = 0.3;
/// Snow a wall scrapes up packs down to this share of its fresh bulk.
const PACKING: f32 = 0.6;
/// A sliding desktop drags the air along: the wind it stirs up is this share of its speed, up to `SLIDE_WIND_MAX`,
/// and dies down over `SLIDE_CALM` seconds once the desktop stops.
const SLIDE_DRAG: f32 = 0.025;
const SLIDE_WIND_MAX: f32 = 160.0;
const SLIDE_CALM: f32 = 0.35;
/// Leaves fall this much sparser than snow, each one being so much bigger.
const LEAF_SHARE: f32 = 0.07;
/// The share of a heap one fallen leaf makes up.
const LEAF_AREA: f32 = 24.0;
/// Leaves lie loosely, with air between them: the bulk a landing leaf adds to its heap, per point of its length.
const LEAF_BULK: f32 = 5.5;
/// How much of a heap's visible bulk each leaf coming off it stands for: a heap is packed with overlapping leaves,
/// so as many fly off as it looked to hold.
const LEAF_SHOWN: f32 = 30.0;
const MAX_LYING: usize = 1500;
/// The top of a heap is the lying leaves themselves: the pile shader draws the mass under them only this far down.
const LEAF_COVER: f32 = 2.5;
/// Rain crosses the screen in a second or so, where a flake takes half a minute: far fewer are in sight at once.
const RAIN_SHARE: f32 = 0.18;

/// What falls: snow, leaves heaping up where snow would, rain bursting on the windows and running down the glass, or
/// cherry blossom petals, which fall and heap up as leaves do.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Snow,
    Autumn,
    Rain,
    Blossom,
}

impl Mode {
    pub const ALL: [Mode; 4] = [Mode::Snow, Mode::Autumn, Mode::Rain, Mode::Blossom];

    /// Falls as leaves and heaps up as they do: autumn's, or cherry blossom petals.
    pub fn leafy(self) -> bool {
        self == Mode::Autumn || self == Mode::Blossom
    }

    /// What it heaps up as.
    pub fn blend(self) -> Blend {
        match self {
            Mode::Autumn => Blend::AUTUMN,
            Mode::Blossom => Blend::BLOSSOM,
            _ => Blend::SNOW,
        }
    }

    fn index(self) -> usize {
        Mode::ALL.iter().position(|&mode| mode == self).unwrap_or(0)
    }
}

/// One of each kind, or none, in the order they were picked; nothing at all means snow.
fn normalized(modes: &[Mode]) -> Vec<Mode> {
    let mut kinds: Vec<Mode> = Vec::new();
    for &mode in modes {
        if !kinds.contains(&mode) {
            kinds.push(mode);
        }
    }
    if kinds.is_empty() {
        kinds.push(Mode::Snow);
    }
    kinds
}

/// The flakes a megapoint of screen holds at an intensity from 0 to 1: a quarter of the way up is a light fall, halfway
/// a steady one, three quarters a heavy one, and the top nearly twice that.
fn flakes_per_megapoint(intensity: f32) -> f32 {
    const STOPS: [f32; 5] = [0.0, 150.0, 380.0, 800.0, 1500.0];
    let along = intensity.clamp(0.0, 1.0) * 4.0;
    let i = (along as usize).min(3);
    STOPS[i] + (STOPS[i + 1] - STOPS[i]) * (along - i as f32)
}

/// How briskly the scene changes, which sets how often it is drawn.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pace {
    /// Only snowfall and slow drifts: a low frame rate is indistinguishable.
    Calm,
    /// Loose snow in flight.
    Lively,
    /// The cursor or a window is pushing snow around: drawn as often as the display allows.
    Interactive,
}

#[derive(Clone, Copy, Debug)]
#[repr(C)]
pub struct Sprite {
    pub position: V2,
    /// Smears fast snow into a short streak, as a camera would.
    pub velocity: V2,
    pub size: f32,
    pub alpha: f32,
    pub soft: f32,
    /// How much of the tint shows instead of snow white.
    pub tint_amount: f32,
    pub tint: [f32; 3],
    /// Gives a lump of snow its ragged outline and tumble; zero for a round flake.
    pub lump: f32,
    /// Draws a Halloween ghost instead, when the first is above zero: its seed (one and up), the height of the drift's
    /// surface it rises out of (in the same points as `position`), how far its eyes are open, and how far it has taken
    /// shape out of a heap of snow. Packed four to a vector for the graphics card, as are `pose` and `mood`.
    pub ghost: [f32; 4],
    /// A ghost's paws: how far up saying boo, how far its right one is held out at the angle that follows (radians,
    /// zero pointing right, up positive), and how far both are spread for a wave.
    pub pose: [f32; 4],
    /// How far a ghost is into a dab, and how cross it is.
    pub mood: [f32; 2],
    /// Draws a leaf instead, when the first is above zero: its seed, which picks its shape and colour, which way it
    /// points (radians), and how much of its face shows, and which side: one is its front face on, below zero its back.
    pub leaf: [f32; 3],
    /// How fast a leaf turns and tumbles, a second: it blurs over the exposure, as it moves.
    pub spin: [f32; 2],
    /// Draws rain instead, when the first is above zero: one for a raindrop's streak or a droplet it throws up, two
    /// for a drop running down the glass or a bead it left, three for one hanging under a window's edge, the second
    /// then how far along it is, four for spray on the glass and five for a piece of the film a running drop leaves.
    /// A drop's `soft` is one when it is on a panel's shelf, which it shows in front of.
    pub rain: [f32; 2],
    /// A drop running down the glass or a bead: the seed of its outline, how its outline has turned as it ran, how far
    /// it bulges forward, held back, and how far it is squashed or stretched after a jolt.
    pub drop: [f32; 4],
    /// One for a cherry blossom petal or flower instead of a leaf.
    pub petal: f32,
    /// For a flake falling in the wallpaper's picture, how near it is there: it shows only in front of what the picture
    /// has at that spot. Below zero for anything else.
    pub scene: f32,
    /// How much of the picture's light at that spot the flake takes: all of it far off, none right in front.
    pub scene_light: f32,
}

impl Default for Sprite {
    fn default() -> Sprite {
        Sprite {
            position: V2::ZERO,
            velocity: V2::ZERO,
            size: 0.0,
            alpha: 0.0,
            soft: 0.0,
            tint_amount: 0.0,
            tint: [0.0; 3],
            lump: 0.0,
            ghost: [0.0; 4],
            pose: [0.0; 4],
            mood: [0.0; 2],
            leaf: [0.0; 3],
            spin: [0.0; 2],
            rain: [0.0; 2],
            drop: [0.0; 4],
            petal: 0.0,
            scene: -1.0,
            scene_light: 0.0,
        }
    }
}

/// A Halloween sign a ghost holds up, or lets fall: the picture of `SIGN_CAPTIONS[caption]`, its stick's foot at
/// `anchor`, turned `angle` radians counterclockwise about it, nothing of it showing below `ground`.
#[derive(Clone, Copy, Debug)]
pub struct SignSprite {
    pub caption: usize,
    pub anchor: V2,
    pub angle: f32,
    pub ground: f32,
}

/// A Halloween jack-o'-lantern sitting in the snow at the bottom of the screen: the middle of its bottom at `anchor`,
/// `width` points wide, its candle's flicker set apart from the other's by `seed`.
#[derive(Clone, Copy, Debug)]
pub struct PumpkinSprite {
    pub anchor: V2,
    pub width: f32,
    pub seed: f32,
}

/// A bit of something that crumbles into snow, such as a window: it keeps its colour for a moment while it falls.
#[derive(Clone, Copy, Debug)]
pub struct ScatterPiece {
    pub position: V2,
    pub velocity: V2,
    pub color: [f32; 3],
}

pub struct PileLayer<'a> {
    pub offset: usize,
    pub count: usize,
    pub origin: V2,
    pub top: f32,
    pub bottom: f32,
    pub occluders: &'a [[f32; 4]],
    /// How far along its window the snow has moved since it came; what is drawn in it moves along.
    pub drift: f32,
    /// The drift along the very bottom of the display, which looks as if it lay behind the glass.
    pub behind_glass: bool,
}

#[derive(Clone, PartialEq)]
pub struct WindowSurface {
    pub id: WindowId,
    pub frame: Rect,
    /// Frames of windows in front of this one, near its top edge.
    pub blockers: Vec<Rect>,
    /// Frames of windows in front of any part of this one: what hides a drop running down it.
    pub cover: Vec<Rect>,
    pub corner_radius: f32,
    pub corner_exponent: f32,
}

#[derive(Clone, Copy)]
struct Flake {
    position: V2,
    velocity: V2,
    fall_speed: f32,
    size: f32,
    depth: f32,
    alpha: f32,
    soft: f32,
    phase: f32,
    sway_rate: f32,
    sway_amount: f32,
    settles: bool,
    /// Scales the snow it leaves where it lands.
    mass: f32,
    tint: [f32; 3],
    tint_amount: f32,
    /// The direction of the gust that caught the flake and carries it off the screen; zero until then.
    blown: f32,
    /// A leaf instead of a snowflake: its seed, which picks its shape and colour; zero for snow.
    leaf: f32,
    kind: Mode,
    /// A drop come off the glass: how big the water it carries is, to run on down whatever window it lands on; zero
    /// for rain from the sky.
    water: f32,
}

impl Flake {
    fn rain(&self) -> bool {
        self.kind == Mode::Rain
    }

    fn petal(&self) -> bool {
        self.kind == Mode::Blossom
    }
}

#[derive(Clone, Copy)]
struct Grain {
    position: V2,
    velocity: V2,
    area: f32,
    size: f32,
    /// A lump holds together in flight and bursts into powder where it lands; zero for loose snow.
    lump: f32,
    /// Powder carried off by a gust: it rides the wind off the screen instead of settling.
    blown: bool,
    /// For a leaf, picks its shape and colour.
    seed: f32,
    /// Only the bulk under fallen leaves, with no leaf of its own: unseen, it falls and adds to the heap it lands on.
    bulk: bool,
    /// Snow, or a leaf or petal: autumn's or cherry blossom's.
    kind: Mode,
}

/// A fallen leaf lying flat on a heap, on the ground or on a window.
#[derive(Clone, Copy)]
struct LyingLeaf {
    /// The window it lies on, or zero for the ground.
    layer: WindowId,
    /// From the layer's base along it, and up from the base to where the leaf rests and to the top of its own bulk.
    x: f32,
    rest: f32,
    top: f32,
    size: f32,
    seed: f32,
    petal: bool,
    tilt: f32,
    /// Half a turn when it came down pointing the other way.
    around: f32,
    /// How it was turned and tumbled in the air, and how far along the surface it slides, while it settles.
    from_turn: f32,
    from_flip: f32,
    slide: f32,
    settling: f32,
    settled: f32,
    life: f32,
    age: f32,
    fade: f32,
}

/// Powder thrown up by a lump bursting: it billows, slows in the air and fades without settling.
#[derive(Clone, Copy, Default)]
struct Mote {
    position: V2,
    velocity: V2,
    size: f32,
    alpha: f32,
    age: f32,
    life: f32,
    /// In the wallpaper's picture: how near it is there, and how much of the picture's light it takes.
    scene: Option<(f32, f32)>,
    /// A flake come to rest in the picture, fading into the frost it leaves, and how soft it is: it neither moves nor
    /// spreads.
    still: Option<f32>,
    /// A chunk of packed snow rather than powder, and the ground it stops on: it falls hard and keeps its size.
    chunk: Option<f32>,
}

/// Fine snow thrown up as a drift is swept, shaken or falls apart: it soon loses its speed, hangs and drifts down,
/// melting into the air. It is only looked at: it weighs nothing and lands on nothing.
#[derive(Clone, Copy)]
struct Dust {
    position: V2,
    velocity: V2,
    size: f32,
    alpha: f32,
    soft: f32,
    age: f32,
    life: f32,
    phase: f32,
}

/// Between which heights a layer's snow can catch something falling this step, to pass by the layers it can't land on
/// at a glance.
struct Span {
    left: f32,
    right: f32,
    low: f32,
    high: f32,
}

/// Snow, leaves and petals gathered from here and there, to come off as one.
#[derive(Clone, Copy, Default)]
struct Gathered {
    area: f32,
    leaves: f32,
    petals: f32,
}

impl Gathered {
    fn add(&mut self, amount: f32, blend: Blend) {
        self.area += amount;
        self.leaves += amount * blend.leaves;
        self.petals += amount * blend.petals;
    }

    fn blend(&self) -> Blend {
        if self.area > 0.0 { Blend { leaves: (self.leaves / self.area).min(1.0), petals: (self.petals / self.area).min(1.0) } } else { Blend::SNOW }
    }
}

struct Random(u64);

impl Random {
    fn new() -> Random {
        Random(RandomState::new().build_hasher().finish().max(1))
    }

    fn next(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 40) as f32 / (1u32 << 24) as f32
    }

    fn range(&mut self, lower: f32, upper: f32) -> f32 {
        lower + (upper - lower) * self.next()
    }
}

/// A gust clearing the snow: its front sweeps across from the windward side, lifting the drifts behind it.
#[derive(Clone, Copy)]
struct Gust {
    start: f64,
    direction: f32,
    sweep: f32,
    /// Melts the snow in place instead, for Reduce Motion.
    calm: bool,
}

/// Everything but the layers, so a layer can be borrowed alongside it.
struct Air {
    flakes: Vec<Flake>,
    grains: Vec<Grain>,
    motes: Vec<Mote>,
    dust: Vec<Dust>,
    /// How much more dust may go up this step.
    dust_left: usize,
    random: Random,
    /// The dust's own, so that it leaves everything else falling just as it would without it.
    dust_random: Random,
    clock: f64,
    cursor: Option<V2>,
    cursor_velocity: V2,
    held_layers: Vec<usize>,
    heights_changed: bool,
    windows_changed: bool,
    last_window_motion: f64,
    last_cursor_push: f64,
    /// Snow, or leaves, released while the air is full, laid straight onto the ground at the end of the step.
    overflow: Vec<(f32, f32, Blend)>,
    gust: Option<Gust>,
    slide_wind: f32,
    /// The wind set from the menu, over the breeze: x to the right, y up, at most 1 long.
    wind: V2,
    /// What falls, one kind or two mixed: leaves heap up where snow would, rain bursts on the windows and runs down
    /// the glass. Mixed, each falls half as thick, and what heaps up is a mixture.
    modes: Vec<Mode>,
    /// How many of each kind should be falling, and how many are, by its place in `Mode::ALL`.
    targets: [usize; 4],
    airborne: [usize; 4],
    /// How many more leaves the heaps can show coming off them, as `spare_leaves` found it, less those shown since.
    leaf_budget: f32,
    /// How much more a window's jolts up and down count than on the Mac the snow was tuned on: across a smaller
    /// display, or by a gentler pointer, the same jerk of the hand moves it fewer points a second, and its snow should
    /// come off as easily. Side to side the snow slides on the window, which shows any such boost as sliding too far.
    jolt_scale: f32,
}

pub struct SnowSimulation {
    width: f32,
    height: f32,
    pace: Pace,
    /// How much falls, from 0 to 1.
    intensity: f32,
    density: f32,
    pub thaws: bool,
    pub accumulates: bool,
    /// Whether snow and leaves settle along the bottom of the screen; rain splashes there either way.
    pub ground_settles: bool,
    /// Whether the ground is the very bottom of the display, rather than the top of a taskbar or panel along it.
    pub ground_at_edge: bool,
    /// How opaque snow, leaves and rain are while they fall, from the sky or off a window; once settled they show in full.
    pub falling_opacity: f32,
    /// Side edges, left and right, with no display past them: a window slid past one leaves its snow heaped against the edge.
    pub walls: (bool, bool),
    /// Side edges, left and right, past which lies a display with a simulation of its own: snow on a window reaching
    /// over there is seen there, and snow thrown across goes on there, through `take_strays`.
    pub neighbours: (bool, bool),
    /// Keeps the snowfall from starting until a scattered window's snow first reaches the bottom of the screen.
    snowfall_held: bool,
    /// Set when the held snowfall starts by itself, so the other displays can start theirs.
    snowfall_released: bool,
    scattered_until: f64,
    /// The ground first, then one ledge per window, with `ids` alongside.
    layers: Vec<SnowLayer>,
    /// Where each of the layers can catch something falling this step.
    spans: Vec<Span>,
    /// How high each flake was before this step moved it on.
    flakes_from: Vec<f32>,
    ids: Vec<WindowId>,
    /// Snow on windows that left the screen for another desktop, kept until the window shows up again, with when it left.
    dormant: HashMap<WindowId, (SnowLayer, f64)>,
    /// Windows that went off screen without a word yet on why; a desktop switch keeps their snow, anything else drops it.
    parking: Vec<(WindowId, SnowLayer, f64)>,
    space_changed_at: f64,
    target_flakes: usize,
    /// Every app window on the screen, maximized and full-screen ones too, left, bottom, right, top in points:
    /// a pumpkin hides from any that covers it.
    pub covers: Vec<[f32; 4]>,
    /// Where the left edge of each notification sliding in was at the last step.
    sweep_edges: HashMap<WindowId, f32>,
    /// The window that is a panel's shelf along the bottom of the screen, if any: pumpkins over it sit in its snow.
    pub shelf: Option<WindowId>,
    /// A window about to come back over the ground, as a panel a full-screen app gave back: the drift under it rides up
    /// on it as it comes.
    lift_onto: Option<WindowId>,
    haunting: Haunting,
    lanterns: Pumpkins,
    /// Snow on windows that reach over here from a neighbouring display, which keeps it.
    borrowed: Vec<Borrowed>,
    borrowed_changed: bool,
    caught: Vec<Caught>,
    strays: Vec<Stray>,
    lying: Vec<LyingLeaf>,
    /// The modes waiting for the gust to clear the screen, so one kind never turns into the other in sight.
    next_mode: Option<Vec<Mode>>,
    rain: Rain,
    switched_at: f64,
    restyled: bool,
    air: Air,
    /// The New Year's fir, standing in the snow while it is the New Year.
    tree: Option<Tree>,
    /// Seconds past the New Year's midnight while it is celebrated, from the countdown on; none otherwise.
    pub celebration: Option<f64>,
    celebrated_at: Option<f64>,
    /// How many rockets go up a minute now, on average.
    pub fireworks_per_minute: f32,
    fireworks: Option<Fireworks>,
    /// Snow in the wallpaper's picture, while one is shown.
    picture: Picture,
    /// Snow lies in the wallpaper's picture: Accumulate's Wallpaper.
    pub picture_frost: bool,
    /// The flakes fall into the wallpaper's depth, hidden behind what is nearer: Deep Interaction.
    pub picture_depth: bool,
    /// A gust has cleared the snow since this was last asked, the picture's too.
    picture_cleared: bool,
    /// The ground drift reached the automatic clearing threshold since this was last asked.
    auto_clear_requested: bool,
    /// Snowballs thrown into the wallpaper's picture, and whether a snowman in it keeps the snow going.
    fight: fight::Fight,
}

/// Where the New Year's tree stands, its trunk this far from the left edge of the screen.
pub const TREE_X: f32 = 124.0;

impl SnowSimulation {
    pub fn new(width: f32, height: f32, intensity: f32) -> SnowSimulation {
        let mut seed = Random::new();
        let ground = SnowLayer::new(V2::ZERO, column_count(width), COLUMN_WIDTH, GROUND_DEPTH, false, (seed.range(0.0, TAU), seed.range(0.0, TAU)));
        let mut simulation = SnowSimulation {
            width,
            height,
            pace: Pace::Calm,
            intensity: intensity.clamp(0.0, 1.0),
            density: 1.0,
            thaws: false,
            accumulates: true,
            ground_settles: true,
            ground_at_edge: true,
            falling_opacity: 1.0,
            walls: (false, false),
            neighbours: (false, false),
            snowfall_held: false,
            snowfall_released: false,
            scattered_until: -10.0,
            layers: vec![ground],
            spans: Vec::new(),
            flakes_from: Vec::new(),
            ids: vec![0],
            dormant: HashMap::new(),
            parking: Vec::new(),
            space_changed_at: -10.0,
            target_flakes: 0,
            covers: Vec::new(),
            sweep_edges: HashMap::new(),
            shelf: None,
            lift_onto: None,
            haunting: Haunting::new(),
            lanterns: Pumpkins::default(),
            borrowed: Vec::new(),
            borrowed_changed: false,
            caught: Vec::new(),
            strays: Vec::new(),
            lying: Vec::new(),
            next_mode: None,
            rain: Rain::default(),
            switched_at: 0.0,
            restyled: false,
            tree: None,
            celebration: None,
            celebrated_at: None,
            fireworks_per_minute: 0.0,
            fireworks: None,
            picture: Picture::new(),
            picture_frost: true,
            picture_depth: true,
            picture_cleared: false,
            auto_clear_requested: false,
            fight: fight::Fight::default(),
            air: Air {
                flakes: Vec::new(),
                grains: Vec::new(),
                motes: Vec::new(),
                dust: Vec::new(),
                dust_left: DUST_AT_ONCE,
                random: Random::new(),
                dust_random: Random::new(),
                clock: 0.0,
                cursor: None,
                cursor_velocity: V2::ZERO,
                held_layers: Vec::new(),
                heights_changed: false,
                windows_changed: false,
                last_window_motion: -10.0,
                last_cursor_push: -10.0,
                overflow: Vec::new(),
                gust: None,
                slide_wind: 0.0,
                wind: V2::ZERO,
                modes: vec![Mode::Snow],
                targets: [0; 4],
                airborne: [0; 4],
                leaf_budget: 0.0,
                jolt_scale: jolt_scale(height),
            },
        };
        simulation.update_target();
        simulation
    }

    pub fn width(&self) -> f32 {
        self.width
    }

    pub fn height(&self) -> f32 {
        self.height
    }

    pub fn pace(&self) -> Pace {
        self.pace
    }

    pub fn set_intensity(&mut self, intensity: f32) {
        self.intensity = intensity.clamp(0.0, 1.0);
        self.update_target();
        self.thin_above();
    }

    /// Flakes still above the screen, waiting to come in, outnumber a lighter snowfall's target as the ones on screen
    /// do: thinned in the same proportion, they come in at the new rate at once.
    fn thin_above(&mut self) {
        let counts = self.kind_counts();
        let targets = self.air.targets;
        let keep: Vec<f32> = (0..4).map(|k| if counts[k] > targets[k] { targets[k] as f32 / counts[k] as f32 } else { 1.0 }).collect();
        if keep.iter().all(|&k| k >= 1.0) {
            return;
        }
        let height = self.height;
        let random = &mut self.air.random;
        self.air.flakes.retain(|flake| flake.position.y <= height || random.next() < keep[flake.kind.index()]);
    }

    pub fn set_snowfall_held(&mut self, held: bool) {
        self.snowfall_held = held;
        self.update_target();
    }

    /// Whether the held snowfall started by itself since the last call.
    pub fn take_snowfall_released(&mut self) -> bool {
        std::mem::take(&mut self.snowfall_released)
    }

    /// Whether the ground drift reached half the display height since this was last checked.
    pub fn take_auto_clear_requested(&mut self) -> bool {
        std::mem::take(&mut self.auto_clear_requested)
    }

    #[cfg(test)]
    pub fn set_ground_height_for_test(&mut self, height: f32) {
        for column in &mut self.layers[0].heights {
            *column = height;
        }
        self.layers[0].refresh_top();
    }

    /// Scales the snowfall; flakes come and go through the usual cycle, so a change shows gradually.
    pub fn set_density(&mut self, density: f32) {
        self.density = density;
        self.update_target();
    }

    pub fn has_snow(&self) -> bool {
        !self.lying.is_empty() || self.layers.iter().any(|layer| layer.top > 0.5)
    }

    /// All that heaps up is leaves: autumn's, cherry blossom petals or both.
    pub fn leafy(&self) -> bool {
        self.air.leafy()
    }

    /// All that heaps up is leaves, cherry blossom petals among them.
    pub fn blossom(&self) -> bool {
        self.air.leafy() && self.air.modes.contains(&Mode::Blossom)
    }

    pub fn raining(&self) -> bool {
        self.air.raining()
    }

    /// Fallen leaves wither away.
    pub fn wilts(&self) -> bool {
        self.thaws && self.accumulates
    }

    /// The kinds falling, in the order they were picked.
    pub fn modes(&self) -> &[Mode] {
        &self.air.modes
    }

    /// The first of the kinds falling.
    pub fn mode(&self) -> Mode {
        self.air.modes[0]
    }

    /// Another kind falls, starting at once: what falls now turns into the other kind where it is.
    pub fn set_mode(&mut self, mode: Mode) {
        self.set_modes(&[mode]);
    }

    /// These kinds fall, starting at once. A kind only joining what falls already leaves the rest be; otherwise what
    /// falls now turns into the new kinds where it is.
    pub fn set_modes(&mut self, modes: &[Mode]) {
        let modes = normalized(modes);
        if modes == self.air.modes {
            return;
        }
        let old = std::mem::replace(&mut self.air.modes, modes);
        self.update_target();
        if !old.iter().all(|mode| self.air.modes.contains(mode)) {
            self.lying.clear();
            let width = self.width;
            let heights: Vec<f32> = self.air.flakes.iter().take(self.target_flakes).map(|flake| flake.position.y).collect();
            self.air.flakes = Vec::with_capacity(heights.len());
            for y in heights {
                let kind = self.pick_kind();
                let flake = self.air.make_flake(kind, width, y);
                self.air.flakes.push(flake);
            }
        }
        self.restyled = true;
    }

    /// Clears the screen first, with a gust in `direction` (or, `calm`, melting it in place), and lets the other kind
    /// fall only after, from the top.
    pub fn switch_mode(&mut self, mode: Mode, direction: f32, calm: bool) {
        self.switch_modes(&[mode], direction, calm);
    }

    /// Clears the screen first and lets the other kinds fall only after, from the top. Another kind only joining what
    /// falls already starts falling at once, with nothing to clear.
    pub fn switch_modes(&mut self, modes: &[Mode], direction: f32, calm: bool) {
        let modes = normalized(modes);
        if modes == self.air.modes {
            self.next_mode = None;
            return;
        }
        // Already clearing for another mode: the gust under way clears it for this one.
        if self.next_mode.is_some() {
            self.next_mode = Some(modes);
            return;
        }
        if self.air.modes.iter().all(|mode| modes.contains(mode)) {
            self.set_modes(&modes);
            return;
        }
        self.next_mode = Some(modes);
        self.switched_at = self.air.clock;
        self.blow_away(direction, calm);
    }

    /// Nothing falls, lies, waits for its window or haunts, and nothing will until the snowfall or Halloween is
    /// turned on: the screen can rest.
    pub fn is_empty(&self) -> bool {
        self.intensity <= 0.0
            && !self.haunting.on
            && self.tree.is_none()
            && self.sprite_count() == 0
            && !self.haunting.moving()
            && self.air.gust.is_none()
            && self.air.overflow.is_empty()
            && self.dormant.values().all(|(ledge, _)| ledge.top <= 0.0)
            && self.parking.is_empty()
            && self.next_mode.is_none()
            && self.layers.iter().all(|layer| layer.top <= 0.0)
            && !self.picture_thaws()
            && !self.fight.busy()
    }

    pub fn sprite_count(&self) -> usize {
        self.lying.len()
            + self.air.flakes.len()
            + self.air.grains.len()
            + self.air.motes.len()
            + self.air.dust.len()
            + self.haunting.sprite_count()
            + self.rain.sprite_count()
            + self.fight.sprite_count()
            + self.layers.iter().map(|layer| layer.spray.len() + layer.film.len()).sum::<usize>()
    }

    /// Anything drawn that moves: a leaf lying still is redrawn only as it settles, sinks or fades.
    fn moving(&self) -> bool {
        self.sprite_count() > self.lying.len()
    }

    /// Floats the renderer needs per frame: each layer's surface, bed and what it is made of.
    pub fn column_count(&self) -> usize {
        self.layers.iter().map(|layer| SnowLayer::ROWS * layer.count()).sum::<usize>() + self.borrowed.iter().map(Borrowed::span).sum::<usize>()
    }

    pub fn resize(&mut self, width: f32, height: f32) {
        if width == self.width && height == self.height {
            return;
        }
        self.layers[0].resize(column_count(width));
        self.width = width;
        self.height = height;
        self.air.jolt_scale = jolt_scale(height);
        self.update_target();
    }

    /// The ground drops `by` points as the snow comes to reach further down, as when a full-screen app puts the taskbar
    /// away: what lay on the ground falls from where it lay, as off a window closing, onto the new ground below.
    /// Everything else stays where it is on the screen, `by` points further up from the new ground.
    pub fn lower_ground(&mut self, width: f32, height: f32, by: f32) {
        let up = V2::new(0.0, by);
        self.air.flakes.iter_mut().for_each(|flake| flake.position += up);
        self.air.grains.iter_mut().for_each(|grain| grain.position += up);
        self.air.motes.iter_mut().for_each(|mote| mote.position += up);
        self.air.dust.iter_mut().for_each(|dust| dust.position += up);
        self.layers.iter_mut().skip(1).for_each(|ledge| ledge.raise(by));
        self.dormant.values_mut().for_each(|(ledge, _)| ledge.raise(by));
        self.parking.iter_mut().for_each(|(_, ledge, _)| ledge.raise(by));
        let ground = &mut self.layers[0];
        let count = ground.count();
        let mut fallen = SnowLayer::new(V2::new(0.0, by), count, COLUMN_WIDTH, GROUND_DEPTH, true, (0.0, 0.0));
        fallen.replace(
            std::mem::replace(&mut ground.heights, vec![0.0; count]),
            std::mem::replace(&mut ground.leaves, vec![0.0; count]),
            std::mem::replace(&mut ground.petals, vec![0.0; count]),
        );
        ground.replace(vec![0.0; count], vec![0.0; count], vec![0.0; count]);
        ground.refresh_top();
        self.resize(width, height);
        // As off a window closing: the leaves lying on top fall as themselves, the heap under them unseen.
        self.drop_leaves(0, V2::new(0.0, by));
        self.air.shed(&mut fallen, 1.0, V2::ZERO, false);
    }

    /// The ground rises `by` points as the snow stops short of where it reached, as when the taskbar comes back over the
    /// bottom of the display: the drift comes up with it onto the taskbar, what was falling below the new ground is out
    /// of view under the taskbar, and everything else stays where it is on the screen, `by` points nearer the ground.
    pub fn raise_ground(&mut self, width: f32, height: f32, by: f32) {
        let down = V2::new(0.0, -by);
        self.air.flakes.iter_mut().for_each(|flake| flake.position += down);
        self.air.grains.iter_mut().for_each(|grain| grain.position += down);
        self.air.motes.iter_mut().for_each(|mote| mote.position += down);
        self.air.dust.iter_mut().for_each(|dust| dust.position += down);
        self.air.flakes.retain(|flake| flake.position.y >= 0.0);
        self.air.grains.retain(|grain| grain.position.y >= 0.0);
        self.air.motes.retain(|mote| mote.position.y >= 0.0);
        self.air.dust.retain(|dust| dust.position.y >= 0.0);
        self.layers.iter_mut().skip(1).for_each(|ledge| ledge.raise(-by));
        self.dormant.values_mut().for_each(|(ledge, _)| ledge.raise(-by));
        self.parking.iter_mut().for_each(|(_, ledge, _)| ledge.raise(-by));
        self.air.heights_changed = true;
        self.resize(width, height);
    }

    /// The window with this id, when it next comes, comes back over the ground and takes up the drift lying under it, as
    /// a panel does that a full-screen app gave back, instead of hiding it.
    pub fn lift_onto(&mut self, id: WindowId) {
        self.lift_onto = Some(id);
    }

    /// Returns whether anything visible changed.
    pub fn step(&mut self, dt: f32, cursor: V2) -> bool {
        self.air.clock += dt as f64;
        let was_moving = self.moving() || self.haunting.moving();
        self.air.heights_changed = false;

        self.release_scattered();
        let wind = self.air.slide_wind;
        self.air.slide_wind = if wind.abs() < 1.0 { 0.0 } else { wind * (-dt / SLIDE_CALM).exp() };
        self.air.leaf_budget = self.spare_leaves();
        self.expire_parking();
        for ledge in &mut self.layers[1..] {
            self.air.carry(ledge, dt);
        }
        self.track_cursor(cursor, dt);
        for (li, ledge) in self.layers.iter_mut().enumerate().skip(1) {
            self.air.confine(ledge, li, self.width, self.walls);
        }
        self.blow(dt);
        self.skim(dt);
        self.measure_spans();
        self.advance_flakes(dt);
        self.advance_grains(dt);
        self.air.advance_motes(dt);
        self.air.advance_dust(dt);
        self.advance_splashes(dt);
        self.run_glass_drops(dt);
        self.tend_glass(dt);
        self.haunt(dt);
        self.fly_picture_balls(dt);
        self.settle(dt);
        self.tend_picture(dt);
        self.tend_leaves(dt);
        if self.next_mode.is_some()
            && self.air.gust.is_none()
            && (self.air.grains.is_empty() || self.air.clock - self.switched_at > 6.0)
            && let Some(next) = self.next_mode.take()
        {
            self.set_modes(&next);
        }
        self.spawn_flakes();
        if self.haunting.on {
            self.settle_pumpkins(dt);
        }
        if self.tree.is_some() {
            self.tend_tree(dt);
            self.celebrate(dt);
        }
        for (area, x, blend) in self.air.overflow.drain(..) {
            if self.ground_settles {
                self.layers[0].deposit(area, x, true, blend);
            }
        }

        for layer in &mut self.layers {
            layer.refresh_top();
            layer.previous_base_y = layer.base().y;
        }
        if self.air.gust.is_none()
            && self.ground_settles
            && self.air.modes.as_slice() != [Mode::Rain]
            && self.layers[0].top >= self.height * AUTO_CLEAR_HEIGHT
            && !self.auto_clear_requested
        {
            self.auto_clear_requested = true;
        }
        let air = &self.air;
        // Only a cursor that actually displaces snow needs the full rate; one passing near it or resting in it changes nothing.
        let pushed = air.clock - air.last_window_motion < 0.6
            || air.clock - air.last_cursor_push < 0.3
            || air.gust.is_some()
            || self.haunting.pushing(air.clock)
            || self.fight.sprite_count() > 0
            || self.fireworks.as_ref().is_some_and(|fireworks| !fireworks.is_empty());
        // Nor does dust hanging in the air: what throws it up asks for the rate it needs.
        // The steady trickle off window corners is a few tiny grains at a time; they read fine at the calm rate.
        let flying = air.grains.len() > 24 || air.clock < self.scattered_until || air.slide_wind.abs() > 20.0;
        self.pace = if pushed {
            Pace::Interactive
        } else if flying {
            Pace::Lively
        } else {
            Pace::Calm
        };
        let changed = was_moving
            || self.moving()
            || self.haunting.moving()
            || self.air.heights_changed
            || self.air.windows_changed
            || self.lanterns.moved
            || self.restyled
            || self.borrowed_changed
            || self.tree.is_some();
        self.restyled = false;
        self.air.windows_changed = false;
        self.borrowed_changed = false;
        self.lanterns.moved = false;
        changed
    }

    pub fn write_sprites(&self, buffer: &mut [Sprite]) -> usize {
        let clock = self.air.clock;
        let shown: HashMap<WindowId, usize> = self.ids.iter().enumerate().map(|(li, &id)| (id, li)).collect();
        let lying = self.lying.iter().filter_map(|leaf| {
            let layer = &self.layers[*shown.get(&leaf.layer)?];
            let ease = 1.0 - (1.0 - leaf.settled).powi(3);
            let x = layer.heap_x() + leaf.x - leaf.slide * (1.0 - ease);
            let i = layer.index(x).filter(|&i| layer.visible[i])?;
            let target = resting_turn(leaf, layer, i);
            // Sliding over to where it comes to rest, it skims the ground until it rides up onto the leaves there.
            let rest = if leaf.settled < 1.0 { (layer.surface(i) - layer.base().y).min(leaf.rest) } else { leaf.rest };
            let flat = if leaf.from_flip < 0.0 { -0.7 } else { 0.7 };
            // The heap's mass shows `LEAF_COVER` below its surface, as much of it as is leaves: the leaf lies on what
            // shows, or on the bare window.
            let sink = (rest - layer.bed[i]).clamp(0.0, LEAF_COVER * layer.blend(i).leaves);
            let petal = leaf.petal;
            Some(Sprite {
                position: V2::new(x, layer.base().y + rest + leaf.size * 0.2 - sink),
                size: drawn_size(petal, leaf.size, leaf.seed),
                alpha: leaf.fade,
                tint_amount: if petal { smoothstep(0.3, 1.0, leaf.age / leaf.life) } else { 0.0 },
                pose: [0.0, if is_flower(petal, leaf.seed) { FRAC_PI_2 } else { 0.0 }, 0.0, 0.0],
                leaf: [leaf.seed, leaf.from_turn + (target - leaf.from_turn) * ease, leaf.from_flip + (flat - leaf.from_flip) * ease],
                petal: if petal { 1.0 } else { 0.0 },
                ..Sprite::default()
            })
        });
        let in_picture = self.picture.top > 0.0 && self.picture_depth;
        let flakes = self.air.flakes.iter().map(|flake| {
            if flake.leaf > 0.0 {
                let petal = flake.petal();
                let tilt = is_flower(petal, flake.leaf).then(|| flower_tilt(clock, flake.leaf, flake.phase));
                return Sprite {
                    position: flake.position,
                    velocity: motion(flake),
                    size: drawn_size(petal, flake.size, flake.leaf),
                    alpha: flake.alpha * self.falling_opacity,
                    pose: [0.0, tilt.map_or(0.0, |(_, direction)| direction), 0.0, 0.0],
                    leaf: [flake.leaf, flake_turn(clock, flake), tilt.map_or_else(|| tumble(clock, flake.leaf), |(face, _)| face)],
                    spin: [
                        flake.phase.cos() * 0.6 * flake.sway_rate + spin_rate(petal, flake.leaf),
                        if tilt.is_some() { 0.0 } else { tumble_speed(clock, flake.leaf) },
                    ],
                    petal: if petal { 1.0 } else { 0.0 },
                    ..Sprite::default()
                };
            }
            let mut sprite = Sprite {
                position: flake.position,
                velocity: flake.velocity,
                size: flake.size,
                alpha: flake.alpha * self.falling_opacity,
                soft: flake.soft,
                tint_amount: flake.tint_amount,
                tint: flake.tint,
                rain: if flake.rain() { [1.0, 0.0] } else { [0.0; 2] },
                ..Sprite::default()
            };
            // A snowflake over the wallpaper is in its picture: lit as the picture is there, and hidden behind whatever in
            // it is nearer. Over a window or a panel it is in front of them, and of the picture.
            if in_picture
                && flake.kind == Mode::Snow
                && flake.blown == 0.0
                && (0.0..self.width).contains(&flake.position.x)
                && (0.0..self.height).contains(&flake.position.y)
                && !self.picture.in_front(flake.position.x, self.height - flake.position.y)
            {
                sprite.scene = self.picture.nearness(flake.depth);
                sprite.scene_light = 1.0 - ((flake.depth - 0.45) / 0.45).clamp(0.0, 1.0);
            }
            sprite
        });
        let grains = self.air.grains.iter().filter(|grain| !grain.bulk).map(|grain| {
            if grain.kind.leafy() {
                let petal = grain.kind == Mode::Blossom;
                let tilt = is_flower(petal, grain.seed).then(|| flower_tilt(clock, grain.seed, spin(clock, 1.7) + grain.seed * 30.0));
                return Sprite {
                    position: grain.position,
                    velocity: grain.velocity,
                    size: drawn_size(petal, if grain.size >= 5.5 { grain.size } else { 6.0 + grain.seed * 4.5 }, grain.seed),
                    alpha: 0.95 * self.falling_opacity,
                    pose: [0.0, tilt.map_or(0.0, |(_, direction)| direction), 0.0, 0.0],
                    leaf: [grain.seed, grain_turn(clock, grain), tilt.map_or_else(|| tumble(clock, grain.seed), |(face, _)| face)],
                    spin: [(grain.seed - 0.5) * 9.0, if tilt.is_some() { 0.0 } else { tumble_speed(clock, grain.seed) }],
                    petal: if petal { 1.0 } else { 0.0 },
                    ..Sprite::default()
                };
            }
            Sprite {
                position: grain.position,
                velocity: grain.velocity,
                size: grain.size,
                alpha: self.falling_opacity
                    * if grain.lump > 0.0 {
                        0.97
                    } else if grain.blown {
                        0.8
                    } else {
                        0.95
                    },
                soft: if grain.lump > 0.0 { 0.2 } else { 0.3 },
                tint: [1.0; 3],
                lump: grain.lump,
                ..Sprite::default()
            }
        });
        let dust = self.air.dust.iter().map(|dust| {
            let t = dust.age / dust.life;
            let fade = (dust.age / 0.04).min(1.0) * (1.0 - t) * (1.0 - t * t);
            Sprite {
                position: dust.position,
                velocity: dust.velocity,
                size: dust.size * (1.0 + dust.soft * t),
                alpha: dust.alpha * fade * self.falling_opacity,
                soft: dust.soft,
                tint: [1.0; 3],
                ..Sprite::default()
            }
        });
        let motes = self.air.motes.iter().map(|mote| {
            let t = mote.age / mote.life;
            if let (Some(soft), Some((scene, light))) = (mote.still, mote.scene) {
                // Come down, it takes the frost's colour, the picture's light there, and dims to it at once, then goes
                // into the frost it left.
                let settled = smoothstep(0.0, 1.0, (mote.age / 0.3).min(1.0));
                return Sprite {
                    position: mote.position,
                    size: mote.size,
                    alpha: mote.alpha * (1.0 - 0.5 * settled) * (1.0 - t * t) * self.falling_opacity,
                    soft,
                    tint: [1.0; 3],
                    scene,
                    scene_light: light + (1.0 - light) * settled,
                    ..Sprite::default()
                };
            }
            let chunk = mote.chunk.is_some();
            let fade = if chunk { 1.0 - t * t * t } else { (mote.age / 0.06).min(1.0) * (1.0 - t).powf(1.5) };
            let (scene, scene_light) = mote.scene.unwrap_or((-1.0, 0.0));
            Sprite {
                position: mote.position,
                size: if chunk { mote.size } else { mote.size * (1.0 + t) },
                alpha: mote.alpha * fade * self.falling_opacity,
                soft: if chunk { 0.3 } else { 1.0 },
                tint: [1.0; 3],
                scene,
                scene_light,
                ..Sprite::default()
            }
        });
        let mut count = 0;
        for (slot, sprite) in buffer.iter_mut().zip(lying.chain(flakes).chain(self.rain_sprites()).chain(grains).chain(dust).chain(motes)) {
            *slot = sprite;
            count += 1;
        }
        count += self.write_fight(&mut buffer[count..]);
        count + self.write_haunting(&mut buffer[count..])
    }

    pub fn write_layers(&self, buffer: &mut [f32]) -> Vec<PileLayer<'_>> {
        let mut result = Vec::new();
        let mut offset = 0;
        for (li, layer) in self.layers.iter().enumerate() {
            let span = SnowLayer::ROWS * layer.count();
            if layer.top <= 0.05 || offset + span > buffer.len() {
                continue;
            }
            self.write_layer(layer, &mut buffer[offset..offset + span]);
            result.push(PileLayer {
                offset,
                count: layer.count(),
                origin: layer.base(),
                top: layer.top,
                bottom: -layer.bed_depth,
                occluders: &layer.occluders,
                drift: layer.drift,
                behind_glass: li == 0 && self.ground_at_edge,
            });
            offset += span;
        }
        for borrowed in &self.borrowed {
            let span = borrowed.span();
            if offset + span > buffer.len() {
                continue;
            }
            if let Some(pile) = borrowed.write(&mut buffer[offset..offset + span], offset) {
                result.push(pile);
                offset += span;
            }
        }
        result
    }

    /// A layer's smoothed surface, then its bed, as drawn: snow coming back with a window grows in again.
    fn write_layer(&self, layer: &SnowLayer, buffer: &mut [f32]) {
        layer.write_smoothed(buffer, smoothstep(0.0, REGROWTH, (self.air.clock - layer.returned_at) as f32));
    }

    /// Turns the pieces into snowflakes that drift down and fade to white; together they leave a small drift.
    pub fn scatter(&mut self, pieces: &[ScatterPiece]) {
        self.scattered_until = self.air.clock + 8.0;
        for piece in pieces {
            let random = &mut self.air.random;
            let depth = random.next().powf(0.7);
            self.air.flakes.push(Flake {
                position: piece.position,
                velocity: piece.velocity,
                fall_speed: 70.0 + depth * 170.0 + random.range(0.0, 40.0),
                size: 1.8 + depth * 2.6,
                depth,
                alpha: 0.5 + depth * 0.45,
                soft: 0.7 - depth * 0.4,
                phase: random.range(0.0, PHASE_WRAP),
                sway_rate: random.range(0.6, 1.8),
                sway_amount: random.range(8.0, 24.0),
                settles: true,
                mass: 0.06,
                tint: piece.color,
                tint_amount: 1.0,
                blown: 0.0,
                leaf: 0.0,
                kind: Mode::Snow,
                water: 0.0,
            });
        }
    }

    // Windows

    /// A desktop slid past at `velocity` pixels a second, negative to the left: the air it drags along blows the
    /// falling snow that way for a moment.
    pub fn space_slid(&mut self, velocity: f32) {
        let wind = (velocity * SLIDE_DRAG).clamp(-SLIDE_WIND_MAX, SLIDE_WIND_MAX);
        if wind.abs() > self.air.slide_wind.abs() {
            self.air.slide_wind = wind;
        }
    }

    pub fn space_changed(&mut self) {
        self.space_changed_at = self.air.clock;
        for (id, ledge, _) in std::mem::take(&mut self.parking) {
            self.keep_dormant(id, ledge);
        }
    }

    pub fn update_windows(
        &mut self,
        surfaces: &[WindowSurface],
        interval: f32,
        parked: &HashSet<WindowId>,
        elsewhere: &HashSet<WindowId>,
        sliding: bool,
    ) {
        self.air.leaf_budget = self.spare_leaves();
        for li in self.air.held_layers.drain(..) {
            if let Some(layer) = self.layers.get_mut(li) {
                layer.release_support();
            }
        }
        let known: HashMap<WindowId, usize> = self.ids.iter().enumerate().skip(1).map(|(li, &id)| (id, li)).collect();
        let mut seen = HashSet::new();
        for surface in surfaces {
            let left = surface.frame.min_x() + LEDGE_INSET;
            let right = surface.frame.max_x() - LEDGE_INSET;
            let top = surface.frame.max_y();
            let columns = ((surface.frame.width - 2.0 * LEDGE_INSET) / COLUMN_WIDTH) as i64;
            if columns < 8 {
                continue;
            }
            let columns = columns as usize;
            seen.insert(surface.id);

            let seen = self.seen_span();
            let li = if let Some(&li) = known.get(&surface.id) {
                let ledge = &mut self.layers[li];
                if sliding && columns == ledge.count() {
                    self.air.pan(ledge, left, top);
                } else {
                    let before = V2::new(ledge.heap_x(), ledge.base().y);
                    if self.air.move_ledge(ledge, left, right, top, columns, interval) {
                        // The leaves lying on it are left behind with the rest of its heap.
                        self.drop_leaves(surface.id, before);
                    }
                }
                li
            } else {
                let ledge = match self.dormant.remove(&surface.id).map(|(ledge, _)| ledge).or_else(|| self.unpark(surface.id)) {
                    Some(mut returning) => {
                        restore(&mut returning, left, top, columns);
                        returning.returned_at = self.air.clock;
                        returning
                    }
                    None => {
                        let phases = (self.air.random.range(0.0, TAU), self.air.random.range(0.0, TAU));
                        SnowLayer::new(V2::new(left, top), columns, COLUMN_WIDTH, LEDGE_DEPTH, true, phases)
                    }
                };
                self.layers.push(ledge);
                self.ids.push(surface.id);
                let li = self.layers.len() - 1;
                if self.lift_onto == Some(surface.id) {
                    self.lift_onto = None;
                    let (ground, ledges) = self.layers.split_at_mut(1);
                    let (ground, ledge) = (&mut ground[0], &mut ledges[li - 1]);
                    for i in 0..ledge.count() {
                        let column = (ledge.center_x(i) / COLUMN_WIDTH).floor();
                        if column < 0.0 || column as usize >= ground.count() {
                            continue;
                        }
                        let column = column as usize;
                        ledge.set(i, ground.heights[column]);
                        ledge.leaves[i] = ground.leaves[column];
                        ledge.petals[i] = ground.petals[column];
                        ground.set(column, 0.0);
                    }
                    ground.refresh_top();
                    ledge.refresh_top();
                    self.air.heights_changed = true;
                }
                li
            };
            let ledge = &mut self.layers[li];
            ledge.right = right;
            ledge.shape_corners(surface.corner_radius, surface.corner_exponent);
            let blockers: Vec<[f32; 4]> = surface.blockers.iter().map(|b| [b.min_x(), b.min_y(), b.max_x(), b.max_y()]).collect();
            ledge.occluders = blockers.iter().take(16).copied().collect();
            ledge.face = surface.frame.height;
            ledge.face_occluders = surface.cover.iter().take(16).map(|b| [b.min_x(), b.min_y(), b.max_x(), b.max_y()]).collect();
            ledge.update_visibility(seen, &blockers);
        }

        let layers = std::mem::take(&mut self.layers);
        let ids = std::mem::take(&mut self.ids);
        for (li, (mut ledge, id)) in layers.into_iter().zip(ids).enumerate() {
            if li == 0 || seen.contains(&id) {
                self.layers.push(ledge);
                self.ids.push(id);
            } else if elsewhere.contains(&id) {
                self.keep_dormant(id, ledge);
            } else if !parked.contains(&id) {
                let velocity = ledge.track_velocity + ledge.offset_velocity;
                self.drop_leaves(id, V2::new(ledge.heap_x(), ledge.base().y));
                self.air.shed(&mut ledge, 1.0, velocity, false);
            } else if self.air.clock - self.space_changed_at < 0.6 {
                self.keep_dormant(id, ledge);
            } else {
                self.parking.push((id, ledge, self.air.clock));
            }
        }
    }

    /// Keeps the snow of a window gone off screen until it shows up again: only a window with something on it, and
    /// only so many, the one gone longest dropped first. The water on its glass would dry out of sight long before.
    fn keep_dormant(&mut self, id: WindowId, mut ledge: SnowLayer) {
        ledge.spray.clear();
        ledge.film.clear();
        if ledge.top <= 0.0 && !self.lying.iter().any(|leaf| leaf.layer == id) {
            return;
        }
        self.dormant.insert(id, (ledge, self.air.clock));
        if self.dormant.len() > 200
            && let Some(oldest) = self.dormant.iter().filter(|entry| *entry.0 != id).min_by(|a, b| a.1.1.total_cmp(&b.1.1)).map(|(&id, _)| id)
        {
            self.forget_dormant(oldest);
        }
    }

    /// Lets go of the snow kept for windows away that closed meanwhile: only those `open` still knows wait on.
    pub fn forget_closed(&mut self, open: impl Fn(WindowId) -> bool) {
        let closed: Vec<WindowId> = self.dormant.keys().copied().filter(|&id| !open(id)).collect();
        for id in closed {
            self.forget_dormant(id);
        }
    }

    /// The leaves kept with a window's snow fall from where the window was last seen.
    fn forget_dormant(&mut self, id: WindowId) {
        if let Some((ledge, _)) = self.dormant.remove(&id) {
            self.drop_leaves(id, V2::new(ledge.heap_x(), ledge.base().y));
        }
    }

    fn unpark(&mut self, id: WindowId) -> Option<SnowLayer> {
        let index = self.parking.iter().position(|entry| entry.0 == id)?;
        Some(self.parking.remove(index).1)
    }

    /// Off-screen windows that no desktop switch accounts for were minimized or hidden: their snow falls.
    fn expire_parking(&mut self) {
        while let Some(first) = self.parking.first()
            && self.air.clock - first.2 > 0.25
        {
            let (id, mut ledge, _) = self.parking.remove(0);
            self.drop_leaves(id, V2::new(ledge.heap_x(), ledge.base().y));
            self.air.shed(&mut ledge, 1.0, V2::ZERO, false);
        }
    }

    // Cursor

    fn track_cursor(&mut self, point: V2, dt: f32) {
        for li in self.air.held_layers.drain(..) {
            self.layers[li].release_support();
        }

        let center = point + CURSOR_OFFSET;
        let Some(previous) = self.air.cursor.replace(center) else { return };

        let delta = center - previous;
        let mut velocity = delta / dt.max(1.0 / 240.0);
        let speed = velocity.length();
        if speed > 3000.0 {
            velocity *= 3000.0 / speed;
        }
        self.air.cursor_velocity += (velocity - self.air.cursor_velocity) * 0.5;

        let low = center.y.min(previous.y) - CURSOR_RADIUS;
        let high = center.y.max(previous.y) + CURSOR_RADIUS;
        let left = center.x.min(previous.x) - CURSOR_RADIUS;
        let right = center.x.max(previous.x) + CURSOR_RADIUS;
        let touched: Vec<usize> = (0..self.layers.len())
            .filter(|&li| {
                let layer = &self.layers[li];
                let base = layer.base();
                low <= base.y + layer.top + 1.0
                    && high >= base.y - layer.bed_depth
                    && right >= base.x
                    && left <= base.x + layer.width()
                    && (li == 0 || layer.top > 0.01)
            })
            .collect();
        if touched.is_empty() {
            return;
        }

        let distance = delta.length();
        if distance > 400.0 {
            for &li in &touched {
                self.air.carve(&mut self.layers[li], li, center, V2::ZERO, 0.0, true);
            }
            return;
        }
        let steps = (distance / (CURSOR_RADIUS * 0.5)) as usize + 1;
        // Each stretch of the way throws up its own share of the dust, or the first would take it all.
        let spare = self.air.dust_left;
        for step in 1..=steps {
            self.air.dust_left = spare * step / steps - spare * (step - 1) / steps;
            let position = previous + delta * (step as f32 / steps as f32);
            for &li in &touched {
                self.air.carve(&mut self.layers[li], li, position, velocity, distance / steps as f32, step == steps);
            }
        }
    }

    // Particles

    /// Finds where each layer can catch something falling. Whatever lands on one raises it, so from then on in the step
    /// its snow may reach any height.
    fn measure_spans(&mut self) {
        self.spans.clear();
        self.spans.extend(self.layers.iter().map(|layer| {
            let base = layer.base();
            Span {
                left: base.x - layer.column_width,
                right: base.x + layer.width() + layer.column_width,
                low: layer.previous_base_y - layer.bed_depth,
                high: base.y + layer.highest(),
            }
        }));
    }

    /// Moves every flake on, noting how high each was, and counts them by kind.
    fn drift_flakes(&mut self, dt: f32) {
        let wind = self.air.breeze() + self.air.slide_wind;
        // A desktop's wind is short: the flakes take it up faster than the slow breeze, or it would be gone first.
        let follow = (dt * (1.2 + self.air.slide_wind.abs() * 0.03)).min(1.0);
        let settle = (dt * 1.6).min(1.0);
        let lift = self.air.fall_scale();
        let wake = self.air.cursor_wake();
        let mut airborne = [0; 4];
        self.flakes_from.clear();
        self.flakes_from.reserve(self.air.flakes.len());
        for flake in &mut self.air.flakes {
            airborne[flake.kind.index()] += 1;
            if flake.blown != 0.0 {
                // The nearer the flake, the faster the gust seems to carry it.
                flake.velocity.x += (flake.blown * GUST_WIND * (1.3 + 1.3 * flake.depth) - flake.velocity.x) * (dt * 2.5).min(1.0);
            } else {
                // Rain falls slanted, as wind drives it; snow and leaves only drift.
                let drive = if flake.rain() { 3.0 } else { 1.0 };
                flake.velocity.x += (wind * drive * (0.35 + 0.65 * flake.depth) - flake.velocity.x) * follow;
            }
            flake.velocity.y += (-flake.fall_speed * lift - flake.velocity.y) * settle;

            if let Some(wake) = wake
                && !flake.rain()
            {
                stir(&mut flake.velocity, flake.position, wake, dt);
            }

            // Harmonic ratios 2.3 and 1.3 stay continuous across the 20π wrap.
            flake.phase += flake.sway_rate * dt;
            if flake.phase > PHASE_WRAP {
                flake.phase -= PHASE_WRAP;
            }
            if flake.tint_amount > 0.0 {
                flake.tint_amount = (flake.tint_amount - dt * 1.3).max(0.0);
            }
            self.flakes_from.push(flake.position.y);
            flake.position += motion(flake) * dt;
            if flake.blown != 0.0 {
                continue;
            }
            if flake.position.x < -30.0 {
                flake.position.x += self.width + 60.0;
            } else if flake.position.x > self.width + 30.0 {
                flake.position.x -= self.width + 60.0;
            }
        }
        self.air.airborne = airborne;
    }

    /// The last flake before `end` that may have come to something this step: a surface, the bottom of the screen or,
    /// blown, its edge. Most are in mid-air, and are passed over at a glance.
    fn flake_to_look(&self, end: usize) -> Option<usize> {
        let settling = self.accumulates || self.air.airborne[Mode::Rain.index()] > 0;
        let tree_top = self.tree.as_ref().map_or(-f32::MAX, |tree| tree.base.y + TREE_HEIGHT);
        let ground = self.spans[0].high;
        let lent = !self.borrowed.is_empty();
        self.air.flakes[..end].iter().zip(&self.flakes_from[..end]).enumerate().rev().find_map(|(i, (flake, &from))| {
            let y = flake.position.y;
            if flake.blown != 0.0 || y < 0.0 {
                return Some(i);
            }
            if !flake.settles {
                return None;
            }
            // Each flake in the picture is looked at one step in four: it falls a few points meanwhile, far too little to
            // miss the surface it is coming down to.
            let in_picture = i.wrapping_add(self.picture.turn) & 3 == 0 && self.picture_depth && y < self.picture.top;
            let lands = settling && (y <= ground || lent || self.spans[1..].iter().any(|span| (y <= span.high) & (from >= span.low)));
            (y < tree_top || in_picture || lands).then_some(i)
        })
    }

    fn advance_flakes(&mut self, dt: f32) {
        if self.picture.top > 0.0 {
            self.cover_picture();
        }
        self.drift_flakes(dt);
        let mut end = self.air.flakes.len();
        while let Some(i) = self.flake_to_look(end) {
            end = i;
            let flake = self.air.flakes[i];
            let previous_y = self.flakes_from[i];
            if flake.blown != 0.0 && self.crossed(flake.position) {
                self.strays.push(Stray::flake(flake));
                self.air.flakes.swap_remove(i);
                continue;
            }
            if flake.blown != 0.0 && (flake.position.x < -30.0 || flake.position.x > self.width + 30.0) {
                self.air.flakes.swap_remove(i);
                continue;
            }
            if flake.settles
                && self.accumulates
                && flake.blown == 0.0
                && flake.kind == Mode::Snow
                && let Some(tree) = &mut self.tree
                && let Some((index, along)) = tree.catcher(flake.position.x, previous_y, flake.position.y, 0.75)
            {
                tree.add(flake.size * flake.size * DEPOSITION * flake.mass, index, along, flake.velocity);
                self.recycle(i);
                continue;
            }
            if (i.wrapping_add(self.picture.turn)) & 3 == 0
                && flake.settles
                && self.picture_depth
                && flake.blown == 0.0
                && flake.kind == Mode::Snow
                && self.falls_in_picture(&flake)
            {
                self.recycle(i);
                continue;
            }
            if flake.settles && (self.accumulates || flake.rain()) && flake.blown == 0.0 {
                let ground = self.ground_settles || flake.rain();
                let hit = landing(&self.layers, &self.spans, flake.position.x, previous_y, flake.position.y, !self.crossed(flake.position), ground);
                // Only snow is handed over: leaves and rain on a window kept by another display fall on past it.
                if !flake.rain()
                    && flake.leaf <= 0.0
                    && self.lands_on_borrowed(hit, flake.position.x, previous_y, flake.position.y, flake.size * flake.size * DEPOSITION * flake.mass)
                {
                    self.recycle(i);
                    continue;
                }
                if let Some((li, column)) = hit {
                    if flake.rain() {
                        let surface = self.layers[li].surface(column);
                        self.rain_landed(li, flake.position.x, surface, flake.depth, flake.water);
                        self.recycle(i);
                        continue;
                    }
                    if self.snowfall_held && flake.mass < 1.0 && li == 0 {
                        self.snowfall_held = false;
                        self.snowfall_released = true;
                        self.update_target();
                    }
                    if flake.leaf > 0.0 {
                        self.spans[li].high = f32::MAX;
                        let petal = flake.petal();
                        let flip = if is_flower(petal, flake.leaf) {
                            flower_tilt(self.air.clock, flake.leaf, flake.phase).0
                        } else {
                            tumble(self.air.clock, flake.leaf)
                        };
                        let turn = flake_turn(self.air.clock, &flake);
                        let bulk = if self.layers[li].fill(column) > 0.0 { flake.size * LEAF_BULK } else { 0.0 };
                        self.lay(flake.size, flake.leaf, petal, bulk, flake.position.x, li, turn, flip, flake.velocity.x);
                    } else {
                        let layer = &mut self.layers[li];
                        let amount = flake.size * flake.size * DEPOSITION * flake.mass * layer.fill(column);
                        layer.deposit(amount, flake.position.x, true, Blend::SNOW);
                        // Only there can it reach any higher than it did.
                        self.spans[li].high = self.spans[li].high.max(layer.base().y + layer.highest_around(column));
                    }
                    self.air.heights_changed = true;
                    self.recycle(i);
                    continue;
                }
            }
            if flake.position.y < -flake.size * 2.0 {
                self.recycle(i);
            }
        }
    }

    fn advance_grains(&mut self, dt: f32) {
        if self.air.grains.is_empty() {
            return;
        }
        let damping = (-GRAIN_DRAG * dt).exp();
        let air_drag = (-3.2 * dt).exp();
        let wind = self.air.breeze() + self.air.slide_wind;
        let lift = self.air.fall_scale();
        let time = (self.air.clock % 1000.0) as f32;
        let wake = self.air.cursor_wake();
        let mut i = self.air.grains.len();
        while i > 0 {
            i -= 1;
            let mut grain = self.air.grains[i];
            let previous_y = grain.position.y;
            if grain.blown {
                // Light powder: the wind keeps it moving toward the edge it was blown to, and it barely sinks.
                let speed = if grain.velocity.x < 0.0 { -GUST_WIND * 1.6 } else { GUST_WIND * 1.6 };
                grain.velocity.x += (speed - grain.velocity.x) * (dt * 2.0).min(1.0);
                grain.velocity.y -= GRAVITY * 0.08 * dt;
            } else if grain.kind.leafy() {
                // A leaf catches the air: flung up, it soon loses its speed and flutters down, swinging from side to side.
                let phase = time * (1.2 + grain.seed) + grain.seed * 40.0;
                let fall = (35.0 + 30.0 * grain.seed) * (0.3 + 1.1 * phase.cos().abs()) * lift;
                grain.velocity.x = (grain.velocity.x - wind) * air_drag + wind;
                grain.velocity.y = (grain.velocity.y + fall) * air_drag - fall;
                // Leaves falling off a window or swept out of a heap ride the cursor's wake as the falling ones do.
                if let Some(wake) = wake
                    && !grain.bulk
                {
                    stir(&mut grain.velocity, grain.position, wake, dt);
                }
                // As wide as a falling leaf's swing: tossed up, it glides off to one side and back as it comes down.
                grain.position.x += phase.cos() * 60.0 * dt;
            } else {
                grain.velocity.y -= GRAVITY * dt;
                grain.velocity *= damping;
            }
            grain.position += grain.velocity * dt;
            if self.accumulates
                && !grain.blown
                && !grain.kind.leafy()
                && grain.velocity.y < 0.0
                && let Some(tree) = &mut self.tree
                && let Some((index, along)) = tree.catcher(grain.position.x, previous_y, grain.position.y, if grain.lump > 0.0 { 1.0 } else { 0.6 })
            {
                if grain.lump > 0.0 {
                    // A lump crashing onto a bough: half of it stays there, the rest bursts through in powder and
                    // knocks the bough down, which may shake its own snow off.
                    tree.add(grain.area * 0.5, index, along, grain.velocity * 2.0);
                    let below = grain.position + V2::new(0.0, -2.0);
                    let velocity = V2::new(grain.velocity.x * 0.4, grain.velocity.y * 0.3);
                    self.air.release(grain.area * 0.5, Blend::SNOW, 0.0, below, velocity, V2::new(grain.size * 0.5, 1.0), 0.6);
                    self.air.powder(grain.position, grain.size, (-grain.velocity.y / 900.0).clamp(0.35, 1.0));
                } else {
                    tree.add(grain.area, index, along, grain.velocity);
                }
                self.air.grains.swap_remove(i);
                continue;
            }
            let hit = if grain.blown || grain.velocity.y > 0.0 {
                None
            } else {
                landing(&self.layers, &self.spans, grain.position.x, previous_y, grain.position.y, !self.crossed(grain.position), self.ground_settles)
            };

            if grain.position.y >= -10.0 && self.crossed(grain.position) {
                self.strays.push(Stray::grain(grain));
                self.air.grains.swap_remove(i);
            } else if grain.position.x < -10.0
                || grain.position.x > self.width + 10.0
                || grain.position.y < -10.0
                || (!grain.blown
                    && grain.velocity.y <= 0.0
                    && !grain.kind.leafy()
                    && self.lands_on_borrowed(hit, grain.position.x, previous_y, grain.position.y, grain.area))
            {
                // Gone off the screen, or fallen on a window's snow that another display keeps, which it went to.
                self.air.grains.swap_remove(i);
            } else if let Some((li, column)) = hit {
                self.spans[li].high = f32::MAX;
                let layer = &self.layers[li];
                if grain.kind.leafy() && !grain.bulk && grain.lump <= 0.0 && layer.agitation > LEAF_SHAKING {
                    // A shaken window lets no leaf settle: it hops off again the way the window goes, and so works its
                    // way off the edges.
                    let random = &mut self.air.random;
                    grain.position.y = layer.surface(column) + 1.0;
                    let window = layer.track_velocity;
                    grain.velocity = V2::new(
                        window.x * random.range(0.6, 1.0) + random.range(-120.0, 120.0),
                        random.range(80.0, 180.0) + window.y.max(0.0) * random.range(0.6, 1.0),
                    );
                    self.air.grains[i] = grain;
                    continue;
                }
                if grain.kind.leafy() && !grain.bulk && grain.lump <= 0.0 {
                    let size = if grain.size >= 5.5 { grain.size } else { 6.0 + grain.seed * 4.5 };
                    let (turn, flip) = (grain_turn(self.air.clock, &grain), tumble(self.air.clock, grain.seed));
                    let petal = grain.kind == Mode::Blossom;
                    self.lay(size, grain.seed, petal, grain.area, grain.position.x, li, turn, flip, grain.velocity.x);
                    self.air.grains.swap_remove(i);
                    continue;
                }
                let layer = &mut self.layers[li];
                if grain.lump > 0.0 {
                    self.air.burst(&grain, layer);
                } else {
                    let blend = grain.kind.blend();
                    let missed = layer.deposit(grain.area, grain.position.x, true, blend);
                    self.air.drop_past(layer, missed, grain.position.x, grain.velocity.x * 0.5, blend);
                }
                self.air.heights_changed = true;
                self.air.grains.swap_remove(i);
            } else {
                self.air.grains[i] = grain;
            }
        }
    }

    /// A flake that has landed or left starts again at the top. Past the snowfall's target, only every target-th of
    /// the count does, so the top of the screen thins to the new snowfall at once and the change comes down with it.
    fn recycle(&mut self, i: usize) {
        let was = self.air.flakes[i].kind;
        // One of a kind no longer falling, such as a scattered window's, comes back as one that does.
        let kind = if self.air.modes.contains(&was) { was } else { self.air.modes[0] };
        let (airborne, target) = (self.air.airborne[kind.index()], self.air.targets[kind.index()]);
        if !self.holding() && self.air.random.range(0.0, airborne as f32) < target as f32 {
            let y = self.height + self.air.random.range(4.0, 40.0);
            self.air.flakes[i] = self.air.make_flake(kind, self.width, y);
            self.air.airborne[was.index()] = self.air.airborne[was.index()].saturating_sub(1);
            self.air.airborne[kind.index()] += 1;
        } else {
            self.air.flakes.swap_remove(i);
            self.air.airborne[was.index()] = self.air.airborne[was.index()].saturating_sub(1);
        }
    }

    fn kind_counts(&self) -> [usize; 4] {
        let mut counts = [0; 4];
        for flake in &self.air.flakes {
            counts[flake.kind.index()] += 1;
        }
        counts
    }

    /// Of the kinds falling, one picked in proportion to how many of each should be.
    fn pick_kind(&mut self) -> Mode {
        let modes = &self.air.modes;
        if modes.len() <= 1 || self.target_flakes == 0 {
            return modes[0];
        }
        let mut pick = self.air.random.next() * self.target_flakes as f32;
        for &mode in modes {
            pick -= self.air.targets[mode.index()] as f32;
            if pick < 0.0 {
                return mode;
            }
        }
        modes[modes.len() - 1]
    }

    /// Flakes short of the target start above the screen, spread over a screen's height: they come in at the top at
    /// the new rate from the first frame, and a heavier snowfall comes down the screen as a front. No new snow falls
    /// until a gust has carried off the last flake, then the snowfall starts again from the top.
    fn spawn_flakes(&mut self) {
        if self.holding() {
            return;
        }
        let counts = self.kind_counts();
        for mode in self.air.modes.clone() {
            for _ in counts[mode.index()]..self.air.targets[mode.index()] {
                let y = self.height + self.air.random.range(0.0, self.height);
                let flake = self.air.make_flake(mode, self.width, y);
                self.air.flakes.push(flake);
            }
        }
    }

    /// No new snow falls while a gust clears the screen or the mode waits to switch.
    fn holding(&self) -> bool {
        self.next_mode.is_some() || self.air.blowing()
    }

    /// In case none of the scattered snow makes it to the bottom, say because it all came to rest on windows.
    fn release_scattered(&mut self) {
        if self.snowfall_held && self.scattered_until > 0.0 && self.air.clock > self.scattered_until {
            self.snowfall_held = false;
            self.snowfall_released = true;
            self.update_target();
        }
    }

    // Gust

    /// The way the breeze blows now: 1 to the right, -1 to the left.
    /// Sets the menu's wind, which blows over the breeze: x to the right, y up, at most 1 long. Across, it carries what
    /// falls along; up, it holds the fall back, and down, it drives it.
    pub fn set_wind(&mut self, wind: V2) {
        let length = wind.length();
        self.air.wind = if length > 1.0 { wind * (1.0 / length) } else { wind };
    }

    pub fn breeze_direction(&self) -> f32 {
        if self.air.breeze() < 0.0 { -1.0 } else { 1.0 }
    }

    /// Clears all the snow: a gust in `direction` lifts it off the ground and the windows and blows it off the screen,
    /// or, `calm`, it melts away where it lies.
    pub fn blow_away(&mut self, direction: f32, calm: bool) {
        self.blow_away_with_sweep(direction, calm, GUST_SWEEP);
    }

    /// Clears heaps more slowly, and does nothing in rain, which has no snow to clear.
    pub fn clear_snow(&mut self, direction: f32, calm: bool) {
        if self.air.modes.as_slice() == [Mode::Rain] {
            return;
        }
        self.blow_away_with_sweep(direction, calm, CLEAR_SWEEP);
    }

    fn blow_away_with_sweep(&mut self, direction: f32, calm: bool, sweep: f32) {
        let direction = if direction < 0.0 { -1.0 } else { 1.0 };
        self.air.gust = Some(Gust { start: self.air.clock, direction, sweep, calm });
        if let Some(tree) = &mut self.tree {
            let mut shed = Vec::new();
            tree.clear_snow(&mut shed);
            if !calm {
                for piece in shed {
                    let at = piece.position + V2::new(0.0, -3.0);
                    self.air.release(piece.area, Blend::SNOW, 0.0, at, V2::new(direction * 500.0, 60.0), piece.spread, 0.4);
                }
            }
        }
        self.picture.blown_at = self.air.clock;
        self.picture_cleared = true;
        // Snow kept for windows on other desktops goes too, out of sight.
        self.dormant.clear();
        for (_, ledge, _) in &mut self.parking {
            for i in 0..ledge.count() {
                ledge.set(i, 0.0);
            }
        }
    }

    fn blow(&mut self, dt: f32) {
        let Some(gust) = self.air.gust else { return };
        let age = (self.air.clock - gust.start) as f32;
        if age >= gust.sweep + GUST_TAIL && !self.air.flakes.iter().any(|flake| flake.blown != 0.0) {
            self.air.gust = None;
            return;
        }
        let margin = 40.0;
        let front = gust_front(self.width, age, gust.direction, margin, gust.sweep);
        // Whatever the front has long passed is gone by now, however deep it was.
        let finish = age > gust.sweep + if gust.calm { 0.6 } else { 0.8 };
        self.sweep_haunting(front, gust.direction, gust.calm, finish);
        if !gust.calm {
            let trailing = gust_front(self.width, age - GUST_LAG, gust.direction, margin, gust.sweep);
            for flake in self.air.flakes.iter_mut().filter(|flake| flake.blown == 0.0) {
                // Each flake is caught a little further behind, so the snowfall doesn't go as one straight line.
                let stagger = flake.phase / PHASE_WRAP * 240.0;
                if finish || (trailing - flake.position.x) * gust.direction > stagger {
                    flake.blown = gust.direction;
                }
            }
            // Whatever else is in the air, like the snow off a window just closed, goes along with the snowfall.
            let random = &mut self.air.random;
            for grain in self.air.grains.iter_mut().filter(|grain| !grain.blown) {
                if !(finish || (trailing - grain.position.x) * gust.direction > 0.0) {
                    continue;
                }
                grain.blown = true;
                grain.area = 0.0;
                grain.velocity = if grain.kind.leafy() {
                    V2::new(gust.direction * random.range(500.0, 1100.0), random.range(60.0, 260.0))
                } else {
                    V2::new(gust.direction * random.range(800.0, 1600.0), random.range(60.0, 300.0))
                };
            }
        }
        let shown: HashMap<WindowId, usize> = self.ids.iter().enumerate().map(|(li, &id)| (id, li)).collect();
        for k in (0..self.lying.len()).rev() {
            let leaf = self.lying[k];
            let Some(&li) = shown.get(&leaf.layer) else {
                self.lying.remove(k);
                continue;
            };
            let x = self.layers[li].heap_x() + leaf.x;
            if !(finish || gust.calm || (front - x) * gust.direction > 0.0) {
                continue;
            }
            if gust.calm {
                self.lying.remove(k);
            } else {
                let random = &mut self.air.random;
                let velocity = V2::new(gust.direction * random.range(500.0, 1100.0), random.range(60.0, 260.0));
                self.fly(k, li, velocity, true);
            }
        }
        for layer in &mut self.layers {
            let mut dust = 0.0;
            for i in 0..layer.count() {
                let height = layer.heights[i];
                if height <= 0.0 {
                    continue;
                }
                let x = layer.center_x(i);
                if !gust.calm && (front - x) * gust.direction <= 0.0 {
                    continue;
                }
                let surface = layer.surface(i);
                let rate = if gust.calm { height * 2.5 + 6.0 } else { height * 8.0 + 50.0 };
                let loss = if finish { height } else { height.min(rate * dt) };
                // Of a heap of leaves only the lying ones fly off; the bulk under them just goes.
                let snow = 1.0 - layer.blend(i).leaves;
                layer.set(i, height - loss);
                self.air.heights_changed = true;
                if gust.calm || !layer.visible[i] {
                    continue;
                }
                dust += loss * layer.column_width * snow;
                while dust >= 3.5 {
                    self.air.lift(V2::new(x, surface), gust.direction);
                    dust -= 3.5;
                }
            }
        }
    }

    /// The wind of a sliding desktop skims the drifts, most off the crests that stand above the snow around them:
    /// a little powder flies a short way downwind and settles again.
    fn skim(&mut self, dt: f32) {
        let share = self.air.slide_wind.abs() / SLIDE_WIND_MAX;
        if share <= 0.1 {
            return;
        }
        // Of leaves it lifts some of those lying on top, never the mass under them.
        let shown: HashMap<WindowId, usize> = self.ids.iter().enumerate().map(|(li, &id)| (id, li)).collect();
        for k in (0..self.lying.len()).rev() {
            if self.air.random.next() >= share * dt {
                continue;
            }
            let leaf = self.lying[k];
            let Some(&li) = shown.get(&leaf.layer) else { continue };
            let layer = &self.layers[li];
            let Some(i) = layer.index(layer.heap_x() + leaf.x) else { continue };
            if !layer.visible[i] || layer.surface(i) - layer.base().y >= leaf.top + 2.0 {
                continue;
            }
            let random = &mut self.air.random;
            let velocity = V2::new(self.air.slide_wind * random.range(1.5, 3.0), random.range(30.0, 120.0));
            self.fly(k, li, velocity, false);
        }
        for layer in &mut self.layers {
            let count = layer.count();
            let mut dust = 0.0;
            for i in 0..count {
                let height = layer.heights[i];
                let snow = height - layer.leaves[i];
                if !layer.visible[i] || snow <= 1.5 {
                    continue;
                }
                let around = (layer.heights[i.saturating_sub(12)] + layer.heights[(i + 12).min(count - 1)]) / 2.0;
                let loss = (snow * 0.2).min((0.2 + (height - around).max(0.0) * 1.5) * share * dt);
                layer.remove_snow(loss, i);
                self.air.heights_changed = true;
                dust += loss * layer.column_width;
                while dust >= 1.5 {
                    self.air.puff(V2::new(layer.center_x(i), layer.surface(i)), 1.5);
                    dust -= 1.5;
                }
            }
        }
    }

    // Piles

    fn settle(&mut self, dt: f32) {
        // Melting nearly keeps pace with the snowfall, so heavier snowfall builds drifts only a little higher, and the
        // far sparser leaves wither as slowly.
        let falling = flakes_per_megapoint(self.intensity) * self.density * self.heaping();
        let melt_pace = if falling > 0.0 { (falling / THAW_BALANCE).powf(THAW_EXPONENT) } else { 1.0 };
        let outside: Vec<[f32; 2]> = (0..self.layers.len())
            .map(|li| if li == 0 { [0.0; 2] } else { [outside(&self.layers, li, true), outside(&self.layers, li, false)] })
            .collect();
        for (layer, outside) in self.layers.iter_mut().zip(outside) {
            layer.outside = outside;
        }
        for (li, layer) in self.layers.iter_mut().enumerate() {
            let bare = li == 0 && !self.ground_settles;
            if !self.accumulates || self.thaws || bare {
                let floor = if !self.accumulates || bare {
                    0.0
                } else if li == 0 {
                    THAW_DEPTH
                } else {
                    LEDGE_THAW_DEPTH
                };
                if layer.thaw(dt * melt_pace, floor, THAW_RATE, THAW_TIME) {
                    self.air.heights_changed = true;
                }
            }
            // Shaken harder than gravity, a granular pile fluidizes and slumps to a flatter slope.
            // Leaves catch on one another and heap up steeper than snow.
            let steepest = REPOSE * (1.0 + 0.8 * layer.overall().leaves);
            let repose = if layer.agitation > SHAKING { steepest * 0.35 } else { steepest };
            if layer.relax(repose, ROUNDING) {
                self.air.heights_changed = true;
            }
            if layer.spill_left > 1.5 {
                let velocity = layer.track_velocity + V2::new(-6.0, -15.0);
                self.air.release(layer.spill_left, layer.blend(0), 0.0, edge_point(layer, true), velocity, V2::new(0.25, 1.0), 0.0);
                layer.spill_left = 0.0;
            }
            if layer.spill_right > 1.5 {
                let velocity = layer.track_velocity + V2::new(6.0, -15.0);
                let blend = layer.blend(layer.count() - 1);
                self.air.release(layer.spill_right, blend, 0.0, edge_point(layer, false), velocity, V2::new(0.25, 1.0), 0.0);
                layer.spill_right = 0.0;
            }
        }
    }

    /// How much sparser than snow what heaps up falls, over the kinds falling. Rain alone heaps up nothing: what it
    /// finds lying melts as under snow.
    fn heaping(&self) -> f32 {
        let modes = &self.air.modes;
        let heaps: Vec<Mode> = modes.iter().copied().filter(|&mode| mode != Mode::Rain).collect();
        if heaps.is_empty() {
            return 1.0;
        }
        heaps.iter().map(|&mode| share_of(mode)).sum::<f32>() / modes.len() as f32
    }

    fn update_target(&mut self) {
        let per_megapoint = if self.snowfall_held { 0.0 } else { flakes_per_megapoint(self.intensity) };
        let falling = per_megapoint * self.density * self.width * self.height / 1_000_000.0;
        let count = self.air.modes.len() as f32;
        self.air.targets = [0; 4];
        for &mode in &self.air.modes {
            self.air.targets[mode.index()] = (falling * share_of(mode) / count) as usize;
        }
        self.target_flakes = self.air.targets.iter().sum();
    }

    // Leaves

    /// A leaf comes down, slides a little the way it was going and settles flat on whatever lies there, adding its
    /// bulk to the heap under it so the next one lands on top.
    #[allow(clippy::too_many_arguments)]
    fn lay(&mut self, size: f32, seed: f32, petal: bool, area: f32, x: f32, li: usize, turn: f32, flip: f32, drift: f32) {
        let slide = (drift * 0.06).clamp(-8.0, 8.0);
        let spot = x + slide;
        let layer = &mut self.layers[li];
        let i = layer.clamped_index(spot);
        let rest = layer.surface(i) - layer.base().y;
        let steps = ((size / 5.0) as usize).max(1);
        let blend = if petal { Blend::BLOSSOM } else { Blend::AUTUMN };
        if area > 0.0 {
            for step in 0..steps {
                let along = (step as f32 + 0.5) / steps as f32 - 0.5;
                let missed = layer.deposit(area / steps as f32, spot + along * size * 0.8, true, blend);
                self.air.drop_past(layer, missed, spot, 0.0, blend);
            }
        }
        let random = &mut self.air.random;
        let tilt = random.range(-0.2, 0.2);
        let left = i.saturating_sub(2);
        let right = (i + 2).min(layer.count() - 1);
        let slope = (layer.surface(right) - layer.surface(left)) / ((right - left).max(1) as f32 * layer.column_width);
        let flat = slope.atan() + tilt;
        let around = if wrapped(flat - turn).abs() <= PI / 2.0 { 0.0 } else { PI };
        let target = flat + around;
        let leaf = LyingLeaf {
            layer: self.ids[li],
            x: spot - layer.heap_x(),
            rest,
            top: layer.surface(i) - layer.base().y,
            size,
            seed,
            petal,
            tilt,
            around,
            from_turn: target - wrapped(target - turn),
            from_flip: flip,
            slide,
            settling: 0.45 + slide.abs() / 90.0,
            settled: 0.0,
            life: random.range(90.0, 180.0),
            age: 0.0,
            fade: 1.0,
        };
        self.lying.push(leaf);
        if self.lying.len() > MAX_LYING {
            self.lying.remove(0);
        }
        self.air.heights_changed = true;
    }

    /// How many more leaves the heaps can show coming off them: as many as all the bulk lying about is worth, less
    /// the leaves already shown, lying or in the air. Leaves flown off a heap leave their bulk in it, so without
    /// this a heap thrown about again and again would show more and more of them.
    fn spare_leaves(&self) -> f32 {
        let mut bulk: f32 = self.air.grains.iter().filter(|grain| grain.kind.leafy()).map(|grain| grain.area).sum();
        for layer in &self.layers {
            bulk += layer.leaves.iter().map(|l| l.max(0.0)).sum::<f32>() * layer.column_width;
        }
        let shown = self.lying.len() + self.air.grains.iter().filter(|grain| !grain.bulk && grain.kind.leafy()).count();
        bulk / LEAF_SHOWN - shown as f32
    }

    /// Sends a lying leaf off its heap into the air.
    fn fly(&mut self, k: usize, li: usize, velocity: V2, blown: bool) {
        let layer = &self.layers[li];
        let from = V2::new(layer.heap_x(), layer.base().y);
        self.fly_from(k, from, velocity, blown);
    }

    /// The leaves lying on a window that closed fall from where it was.
    /// `from` is where the heap's own positions start, and its base's height.
    fn drop_leaves(&mut self, id: WindowId, from: V2) {
        for k in (0..self.lying.len()).rev() {
            if self.lying[k].layer == id {
                self.fly_from(k, from, V2::ZERO, false);
            }
        }
    }

    fn fly_from(&mut self, k: usize, from: V2, velocity: V2, blown: bool) {
        let leaf = self.lying.remove(k);
        let position = V2::new(from.x + leaf.x, from.y + leaf.rest + 1.0);
        self.fly_lying(leaf, position, velocity, blown);
    }

    fn fly_at(&mut self, k: usize, position: V2, velocity: V2) {
        let leaf = self.lying.remove(k);
        self.fly_lying(leaf, position, velocity, false);
    }

    fn fly_lying(&mut self, leaf: LyingLeaf, position: V2, velocity: V2, blown: bool) {
        self.air.heights_changed = true;
        if self.air.grains.len() >= MAX_GRAINS {
            return;
        }
        let kind = if leaf.petal { Mode::Blossom } else { Mode::Autumn };
        self.air.grains.push(Grain { position, velocity, area: 0.0, size: leaf.size, lump: 0.0, blown, seed: leaf.seed, bulk: false, kind });
    }

    /// Lying leaves fly up when the cursor kicks them or the heap under them comes off, sink with it as it settles,
    /// sink out of sight deep under the leaves that land on them, and wither away while the snow melts.
    fn tend_leaves(&mut self, dt: f32) {
        for layer in &mut self.layers {
            layer.lying_leaves = 0.0;
        }
        if self.lying.is_empty() {
            return;
        }
        let shown: HashMap<WindowId, usize> = self.ids.iter().enumerate().map(|(li, &id)| (id, li)).collect();
        for leaf in &self.lying {
            if let Some(&li) = shown.get(&leaf.layer) {
                self.layers[li].lying_leaves += 1.0;
            }
        }
        let speed = self.air.cursor_velocity.length();
        let mut k = self.lying.len();
        while k > 0 {
            k -= 1;
            let mut leaf = self.lying[k];
            let Some(&li) = shown.get(&leaf.layer) else {
                let kept = self.dormant.contains_key(&leaf.layer) || self.parking.iter().any(|entry| entry.0 == leaf.layer);
                if !kept {
                    self.lying.remove(k);
                }
                continue;
            };
            let layer = &self.layers[li];
            let x = layer.heap_x() + leaf.x;
            let Some(i) = layer.index(x) else {
                let velocity = V2::new(layer.track_velocity.x, 0.0);
                self.fly(k, li, velocity, false);
                continue;
            };
            let surface = layer.surface(i) - layer.base().y;
            let point = V2::new(x, layer.base().y + leaf.rest);
            if let Some(cursor) = self.air.cursor
                && speed > 8.0
                && (point - cursor).length() < CURSOR_RADIUS + leaf.size * 0.4
            {
                let velocity = self.air.swept(self.air.cursor_velocity);
                self.fly(k, li, velocity, false);
                self.air.last_cursor_push = self.air.clock;
                continue;
            }
            // The heap came off its window: every leaf on it goes along, down to the ones lying on the window itself.
            if let Some(thrown) = layer.thrown {
                let random = &mut self.air.random;
                let velocity = thrown + V2::new(random.range(-40.0, 40.0), random.range(10.0, 60.0));
                self.fly(k, li, velocity, false);
                continue;
            }
            // Shaken, the leaves on top go as often as the columns of the heap under them do.
            if self.air.random.next() < leaf_shake_rate(layer.agitation) * 2.0 * dt {
                let random = &mut self.air.random;
                let velocity = layer.track_velocity + layer.offset_velocity + V2::new(random.range(-80.0, 80.0), random.range(20.0, 80.0));
                self.fly(k, li, velocity, false);
                continue;
            }
            if surface < leaf.rest - 3.0 {
                // It goes the way the heap under it went, not the window.
                let carried = layer.track_velocity + layer.offset_velocity;
                let random = &mut self.air.random;
                let tossed = if layer.agitation > LEAF_SHAKING {
                    V2::new(random.range(-40.0, 40.0), random.range(20.0, 80.0))
                } else {
                    V2::new(random.range(-15.0, 15.0), 0.0)
                };
                self.fly(k, li, carried + tossed, false);
                continue;
            }
            // Deep in a heap a leaf is hidden by the ones above it and the mass drawn under them.
            let buried = surface > leaf.top + 10.0;
            if surface < leaf.top {
                let sink = (leaf.top - surface).min(20.0 * dt);
                leaf.top -= sink;
                leaf.rest -= sink;
                self.air.heights_changed = true;
            }
            if leaf.settled < 1.0 {
                leaf.settled = (leaf.settled + dt / leaf.settling).min(1.0);
                self.air.heights_changed = true;
            }
            if buried {
                leaf.fade -= dt * 2.0;
                self.air.heights_changed = true;
            } else if self.thaws {
                leaf.age += dt;
                if leaf.age > leaf.life {
                    leaf.fade -= dt / 4.0;
                    self.air.heights_changed = true;
                }
            }
            if leaf.fade <= 0.0 {
                self.lying.remove(k);
            } else {
                self.lying[k] = leaf;
            }
        }
    }

    /// Notifications sliding in, each with its card's frame now: they push the snow in their way aside.
    pub fn sweep_toasts(&mut self, toasts: &[(WindowId, Rect)], interval: f32) {
        let mut seen = HashSet::new();
        for &(id, card) in toasts {
            seen.insert(id);
            let from = self.sweep_edges.get(&id).copied().unwrap_or(self.width);
            self.sweep(from, card.min_x(), card.min_y(), card.max_y(), interval);
            self.sweep_edges.insert(id, card.min_x());
        }
        self.sweep_edges.retain(|id, _| seen.contains(id));
    }

    /// A notification sliding in, its left edge moving from `from` to `to` over the band from `bottom` to `top`:
    /// it scrapes the snow, or the leaves, off whatever it passes over, which flies off ahead of it, and pushes the
    /// falling snow along.
    fn sweep(&mut self, from: f32, to: f32, bottom: f32, top: f32, interval: f32) {
        if to >= from - 0.5 {
            return;
        }
        let speed = (from - to) / interval.max(1.0 / 120.0);
        // Hard left shove: a soft dump piles into a mound against the banner.
        let thrown = V2::new(-(speed * 0.45).min(1200.0).max(420.0), 90.0);
        for li in 0..self.layers.len() {
            let base_x = self.layers[li].base().x;
            let lower = ((to - base_x) / COLUMN_WIDTH).floor().max(0.0) as usize;
            let upper = (((from - base_x) / COLUMN_WIDTH).ceil() as usize).min(self.layers[li].count());
            let mut start = lower;
            while start < upper {
                let end = upper.min(start + (self.air.random.range(2.0, 7.0) as usize).max(1));
                if end <= start {
                    break;
                }
                let mut swept = Gathered::default();
                let mut seen = 0.0;
                let mut highest = bottom;
                for i in start..end {
                    let floor = self.layers[li].floor(i);
                    let surface = floor + self.layers[li].heights[i];
                    if floor > top || surface <= bottom + 0.01 {
                        continue;
                    }
                    let removed = surface - floor.max(bottom);
                    let height = self.layers[li].heights[i];
                    let blend = self.layers[li].blend(i);
                    self.layers[li].set(i, height - removed);
                    swept.add(removed * COLUMN_WIDTH, blend);
                    seen += (removed - LEAF_COVER).max(0.0) * COLUMN_WIDTH * blend.leaves;
                    highest = highest.max(surface);
                }
                if swept.area > 0.02 {
                    let base_y = self.layers[li].base().y;
                    // Scatter ahead of the edge so one frame doesn't stack a cliff at `to`.
                    let land_x = to - self.air.random.range(COLUMN_WIDTH, 88.0);
                    let position = V2::new(land_x, (bottom.max(base_y) + highest) / 2.0);
                    // Only snow holds together in lumps.
                    let snow = swept.area - swept.leaves;
                    let cohesion = if snow > 18.0 { self.air.random.range(0.15, 0.35) } else { 0.0 };
                    let spread = V2::new(self.air.random.range(24.0, 64.0), (highest - position.y) + 1.0);
                    let kick = thrown + V2::new(self.air.random.range(-80.0, 40.0), self.air.random.range(-20.0, 80.0));
                    let shown = if swept.leaves > 0.0 { seen / swept.leaves } else { 0.0 };
                    self.air.release(swept.leaves, swept.blend().leaf_only(), shown, position, kick, spread, 0.5);
                    self.air.release(snow * (1.0 - cohesion), Blend::SNOW, 0.0, position, kick, spread, 0.5);
                    if cohesion > 0.0 {
                        self.air.throw_lump(snow * cohesion, position, kick);
                    }
                    self.air.heights_changed = true;
                }
                start = end;
            }
        }
        let mut tossed = Vec::new();
        for k in 0..self.lying.len() {
            let leaf = self.lying[k];
            let Some(li) = self.ids.iter().position(|id| *id == leaf.layer) else { continue };
            let x = self.layers[li].heap_x() + leaf.x;
            let y = self.layers[li].base().y + leaf.rest;
            if x < to || x >= from || y < bottom {
                continue;
            }
            let Some(i) = self.layers[li].index(x) else { continue };
            if self.layers[li].floor(i) > top {
                continue;
            }
            tossed.push((k, V2::new(to - self.air.random.range(COLUMN_WIDTH, 72.0), y)));
        }
        for (k, position) in tossed.into_iter().rev() {
            let velocity = thrown + V2::new(self.air.random.range(-120.0, 20.0), self.air.random.range(20.0, 100.0));
            self.fly_at(k, position, velocity);
        }
        for flake in &mut self.air.flakes {
            if flake.position.x >= to && flake.position.x < from && flake.position.y >= bottom && flake.position.y <= top {
                flake.position.x = to - self.air.random.range(2.0, 48.0);
                flake.velocity.x = flake.velocity.x.min(thrown.x);
            }
        }
        self.air.last_window_motion = self.air.clock;
        self.air.windows_changed = true;
        self.air.heights_changed = true;
    }
}

impl Air {
    /// All that heaps up is leaves: autumn's, cherry blossom petals or both.
    fn leafy(&self) -> bool {
        self.modes.iter().any(|mode| mode.leafy()) && !self.modes.contains(&Mode::Snow)
    }

    fn raining(&self) -> bool {
        self.modes.contains(&Mode::Rain)
    }

    /// Carries snow along with a window that the whole desktop is sliding past: nothing pushes the snow, so it doesn't react.
    fn pan(&mut self, ledge: &mut SnowLayer, left: f32, top: f32) {
        let shift = V2::new(left, top) - ledge.origin;
        if shift == V2::ZERO {
            return;
        }
        ledge.origin += shift;
        ledge.track += shift;
        ledge.previous_base_y = ledge.base().y;
        if ledge.top > 0.05 {
            self.last_window_motion = self.clock;
            self.windows_changed = true;
        }
    }

    /// Whether the window jumped, leaving its snow behind.
    fn move_ledge(&mut self, ledge: &mut SnowLayer, left: f32, right: f32, top: f32, columns: usize, interval: f32) -> bool {
        let old_left = ledge.origin.x;
        // The window's own edges, not the snow's: rounded down to whole columns, the snow's right end would twitch as
        // the left edge is dragged, and shake the snow about.
        let old_right = if ledge.right > 0.0 { ledge.right } else { old_left + ledge.width() };
        // A resize keeps the edge that didn't move fixed; a plain move shifts both edges alike. Edges going opposite ways,
        // as a panel grows or shrinks about its middle, moved nothing: the snow stays, and what overhangs falls at once.
        let (moved_left, moved_right) = (left - old_left, right - old_right);
        let shift = if moved_left * moved_right < 0.0 {
            0.0
        } else if moved_left.abs() <= moved_right.abs() {
            moved_left
        } else {
            moved_right
        };
        let displacement = V2::new(shift, top - ledge.origin.y);
        let resized = columns != ledge.count() || (left - old_left - shift).abs() > 0.5;
        if displacement == V2::ZERO && !resized {
            return false;
        }

        let elapsed = interval.max(1.0 / 120.0);
        // Only a motion that began unobserved, between slow polls, has to be picked up mid-flight.
        let was_resting = self.clock - ledge.moved_at > 0.3 && interval > 0.05;
        ledge.moved_at = self.clock;
        if ledge.top > 0.05 {
            self.last_window_motion = self.clock;
            self.windows_changed = true;
        }

        let jumped = displacement.length() / elapsed > JUMP_SPEED;
        if jumped {
            // The window vanished from under the snow and reappeared elsewhere: nothing carried the snow along.
            self.shed(ledge, 1.0, V2::ZERO, true);
            ledge.offset = V2::ZERO;
            ledge.offset_velocity = V2::ZERO;
            ledge.track_velocity = V2::ZERO;
        }

        if resized {
            // The snow stays put as the window's edge moves under it: it shifts along the window by whole columns, as
            // many as the drift it has built up comes to, so that rounding never adds up and walks it off.
            let before = (ledge.drift / COLUMN_WIDTH).round();
            ledge.drift += old_left + shift - left;
            let by = ((ledge.drift / COLUMN_WIDTH).round() - before) as isize;
            let mut fresh = vec![0.0; columns];
            let mut leaves = vec![0.0; columns];
            let mut petals = vec![0.0; columns];
            for i in 0..ledge.count() {
                let h = ledge.heights[i];
                if h <= 0.0 {
                    continue;
                }
                let j = i as isize + by;
                if j >= 0 && (j as usize) < columns {
                    fresh[j as usize] += h;
                    leaves[j as usize] += ledge.leaves[i];
                    petals[j as usize] += ledge.petals[i];
                } else {
                    let position = V2::new(ledge.center_x(i), ledge.floor(i));
                    let shown = (h - LEAF_COVER).max(0.0) / h;
                    self.release(h * COLUMN_WIDTH, ledge.blend(i), shown, position, ledge.track_velocity, V2::new(COLUMN_WIDTH / 2.0, h), 0.0);
                }
            }
            ledge.replace(fresh, leaves, petals);
        }
        ledge.origin = V2::new(left, top);
        // Resized, the window doesn't move under its snow: the edge dragged is no jolt to it.
        ledge.track.x += left - old_left - shift;
        if jumped {
            ledge.track = ledge.origin;
        } else if was_resting {
            // Join the motion at its current pace, with the lag a steady follow would have, instead of as a jolt.
            ledge.track_velocity = displacement / elapsed;
            ledge.track = ledge.origin - ledge.track_velocity * TRACK_TIME;
        }
        jumped
    }

    /// Moves a ledge's snow as a body riding on its window: it feels gravity plus the inertia of the
    /// window's acceleration, sticks by friction, slides when that's exceeded, and flies free when the
    /// window drops away faster than gravity or stops short after rising.
    fn carry(&mut self, ledge: &mut SnowLayer, dt: f32) {
        ledge.thrown = None;
        let previous_velocity = ledge.track_velocity;
        smooth_damp(&mut ledge.track, &mut ledge.track_velocity, ledge.origin, TRACK_TIME, dt);
        let mut acceleration = (ledge.track_velocity - previous_velocity) / dt;
        ledge.jolt = acceleration;
        acceleration.y *= self.jolt_scale;
        // Agitation is vibration: two consecutive back-and-forth swings, not a single start or stop.
        ledge.agitation *= (-dt / 0.3).exp();
        let magnitude = acceleration.length();
        if magnitude > 1.0 && acceleration.dot(ledge.swing_direction) < 0.0 {
            ledge.agitation = ledge.agitation.max(ledge.previous_swing_peak.min(ledge.swing_peak) / GRAVITY);
            ledge.previous_swing_peak = ledge.swing_peak;
            ledge.swing_peak = magnitude;
            ledge.swing_direction = acceleration / magnitude;
        } else {
            ledge.swing_peak = ledge.swing_peak.max(magnitude);
            if magnitude > 1.0 && ledge.swing_direction == V2::ZERO {
                ledge.swing_direction = acceleration / magnitude;
            }
        }

        if ledge.top <= 0.05 {
            ledge.offset = V2::ZERO;
            ledge.offset_velocity = V2::ZERO;
            return;
        }

        let mut lift = ledge.offset.y;
        let mut lift_velocity = ledge.offset_velocity.y;
        // Mostly leaves, the heap holds as leaves do.
        let leafy = ledge.overall().leaves > 0.5;
        let (stick, hold, rub) = if leafy { (LEAF_ADHESION, LEAF_GRIP, LEAF_SLIP) } else { (ADHESION, GRIP, SLIP) };
        let fall = -GRAVITY - acceleration.y;
        if lift > 0.0 || fall > stick {
            lift_velocity += fall * dt;
            lift += lift_velocity * dt;
            if lift <= 0.0 {
                lift = 0.0;
                lift_velocity = 0.0;
            }
        }

        let pressure = if lift > 0.0 { 0.0 } else { (GRAVITY + stick + acceleration.y).max(0.0) };
        let drive = -acceleration.x;
        let mut slide_velocity = ledge.offset_velocity.x;
        if !(slide_velocity == 0.0 && drive.abs() <= hold * pressure) {
            let direction: f32 = if slide_velocity != 0.0 {
                slide_velocity.signum()
            } else if drive > 0.0 {
                1.0
            } else {
                -1.0
            };
            let next = slide_velocity + (drive - direction * rub * pressure) * dt;
            slide_velocity = if pressure > 0.0 && next * direction <= 0.0 { 0.0 } else { next };
        }

        let mut slide = ledge.offset.x + slide_velocity * dt;
        let carried = ledge.track_velocity + V2::new(slide_velocity, lift_velocity);
        while slide.abs() >= COLUMN_WIDTH {
            let direction = if slide > 0.0 { 1 } else { -1 };
            let (height, x, y, blend) = ledge.slide_column(direction);
            slide -= direction as f32 * COLUMN_WIDTH;
            ledge.drift += direction as f32 * COLUMN_WIDTH;
            if height > 0.01 {
                let x = x + direction as f32 * COLUMN_WIDTH;
                let shown = (height - LEAF_COVER).max(0.0) / height;
                self.release(height * COLUMN_WIDTH, blend, shown, V2::new(x, y), carried, V2::new(COLUMN_WIDTH / 2.0, height), 0.0);
            }
        }

        let moved = lift != ledge.offset.y || slide != ledge.offset.x;
        ledge.offset = V2::new(slide, lift);
        ledge.offset_velocity = V2::new(slide_velocity, lift_velocity);
        if moved {
            self.heights_changed = true;
        }

        let shakes = if leafy { LEAF_SHAKING } else { SHAKING };
        if lift > if leafy { LEAF_BREAK_LIFT } else { BREAK_LIFT } {
            self.shed(ledge, 1.0, carried, true);
            ledge.offset = V2::ZERO;
            ledge.offset_velocity = V2::ZERO;
            ledge.thrown = Some(carried);
        } else if ledge.agitation > shakes {
            // A granular bed shaken well past gravity throws grains off its surface.
            let rate = if leafy { leaf_shake_rate(ledge.agitation) } else { (0.06 * (ledge.agitation - shakes)).min(0.8) };
            let picks = (ledge.count() as f32 * rate * dt * 2.0 + self.random.next()) as usize;
            for _ in 0..picks {
                let column = ((self.random.next() * ledge.count() as f32) as usize).min(ledge.count() - 1);
                let h = ledge.heights[column];
                if h <= 0.2 {
                    continue;
                }
                let blend = ledge.blend(column);
                ledge.set(column, h * 0.5);
                let velocity = carried + V2::new(self.random.range(-80.0, 80.0), self.random.range(50.0, 200.0));
                let position = V2::new(ledge.center_x(column), ledge.floor(column) + h * 0.5);
                let shown = (h - LEAF_COVER).max(0.0).min(h * 0.5) / (h * 0.5);
                self.release(h * 0.5 * COLUMN_WIDTH, blend, shown, position, velocity, V2::new(COLUMN_WIDTH / 2.0, h * 0.5), 0.25);
            }
            if picks > 0 {
                self.heights_changed = true;
            }
        }
    }

    /// The part of a window slid past a wall carries no snow: the wall scrapes it off, and it heaps up against the
    /// wall, which holds up the heap's face as the cursor holds up the snow it touches.
    fn confine(&mut self, ledge: &mut SnowLayer, li: usize, width: f32, walls: (bool, bool)) {
        let count = ledge.count() as i64;
        let base = ledge.base().x;
        let first = if walls.0 { ((-base / COLUMN_WIDTH - 0.5).ceil() as i64).clamp(0, count) } else { 0 };
        let last = if walls.1 { (((width - base) / COLUMN_WIDTH - 0.5).floor() as i64).clamp(-1, count - 1) } else { count - 1 };
        if first == 0 && last == count - 1 {
            return;
        }
        if first > last {
            // Nothing of the window is left this side of the wall: its snow falls down the wall.
            let x = if first > 0 { 1.0 } else { width - 1.0 };
            for i in 0..ledge.count() {
                let h = ledge.heights[i];
                if h <= 0.05 {
                    continue;
                }
                let blend = ledge.blend(i);
                ledge.set(i, 0.0);
                self.release(h * COLUMN_WIDTH, blend, 0.0, V2::new(x, ledge.floor(i)), V2::ZERO, V2::new(1.0, h), 0.0);
            }
            self.heights_changed = true;
            return;
        }
        if !self.held_layers.contains(&li) {
            self.held_layers.push(li);
        }
        self.scrape(ledge, 0..first as usize, first as usize, 1);
        self.scrape(ledge, (last + 1) as usize..ledge.count(), last as usize, -1);
    }

    /// Heaps the snow on `columns`, past a wall, onto column `edge` just inside it, packing down what wasn't packed
    /// already. Scraped off fast, some of it crumbles off the heap and tumbles back over the window.
    fn scrape(&mut self, ledge: &mut SnowLayer, columns: Range<usize>, edge: usize, inward: i32) {
        let mut scraped = Gathered::default();
        for i in columns {
            let packed = ledge.packed[i].min(ledge.heights[i]);
            scraped.add((packed + (ledge.heights[i] - packed) * PACKING) * COLUMN_WIDTH, ledge.blend(i));
            ledge.set(i, 0.0);
            ledge.hold(i);
        }
        let area = scraped.area;
        if area <= 0.01 {
            return;
        }
        self.heights_changed = true;
        let direction = inward as f32;
        let speed = (-direction * (ledge.track_velocity.x + ledge.offset_velocity.x)).max(0.0);
        let crumbled = area * 0.4 * smoothstep(200.0, 1200.0, speed);
        if crumbled > 0.5 {
            let position = V2::new(ledge.center_x(edge), ledge.surface(edge));
            let velocity = V2::new(direction * speed * 0.25, 60.0 + speed * 0.12);
            self.release(crumbled, scraped.blend(), 0.0, position, velocity, V2::new(COLUMN_WIDTH, 2.0), 0.6);
        }
        ledge.heap(area - crumbled, edge, inward, REPOSE * COLUMN_WIDTH, scraped.blend());
    }

    /// Turns part of a ledge's snow into falling snow where it lies: a few columns at a time hold together
    /// as a lump, the rest pours off as powder. A heap of leaves thrown off `as_leaves` shows as the leaves it is
    /// made of; one left by a window closing or hiding goes unseen, leaving only the leaves lying on it to fall.
    fn shed(&mut self, ledge: &mut SnowLayer, share: f32, velocity: V2, as_leaves: bool) {
        let shown = if as_leaves && ledge.leaves.iter().any(|&l| l > 0.0) {
            // The leaves lying on top go along with the rest, and count among the leaves the heap shows.
            let area = ledge.leaves.iter().map(|l| l.max(0.0)).sum::<f32>() * share * COLUMN_WIDTH;
            let seen =
                (0..ledge.count()).map(|i| (ledge.heights[i] - LEAF_COVER).max(0.0) * ledge.blend(i).leaves).sum::<f32>() * share * COLUMN_WIDTH;
            if area > 0.0 { (seen / LEAF_SHOWN - ledge.lying_leaves).max(0.0) * LEAF_SHOWN / area } else { 0.0 }
        } else {
            0.0
        };
        // Dust rises all along the window, not only where the snow lets go first.
        let spare = self.dust_left;
        let mut start = 0;
        while start < ledge.count() {
            let end = ledge.count().min(start + self.random.range(2.0, 7.0) as usize);
            let mut snow = 0.0;
            let mut lowest = f32::MAX;
            let mut highest = -f32::MAX;
            for i in start..end {
                let h = ledge.heights[i];
                if h <= 0.05 {
                    continue;
                }
                snow += h * share * COLUMN_WIDTH * (1.0 - ledge.blend(i).leaves);
                lowest = lowest.min(ledge.floor(i) + h * (1.0 - share));
                highest = highest.max(ledge.floor(i) + h);
            }
            // It comes away in a cloud of its own dust, however gently it lets go, and draws the dust down after it.
            if snow > 0.0 {
                self.dust_left = DUST_AT_ONCE;
                let position = V2::new((ledge.center_x(start) + ledge.center_x(end - 1)) / 2.0, lowest);
                let spread = V2::new((end - start) as f32 * COLUMN_WIDTH / 2.0, highest - lowest);
                let most = (DUST_AT_ONCE * 3 * (end - start)) as f32 / ledge.count() as f32;
                self.raise_dust(snow * 0.6, position, velocity + V2::new(0.0, -420.0), spread, 0.8, most);
            }
            self.dust_left = 0;
            // Only snow holds together in lumps.
            let cohesion = if snow > 14.0 { self.random.range(0.4, 0.7) } else { 0.0 };
            for i in start..end {
                let h = ledge.heights[i];
                if h <= 0.05 {
                    continue;
                }
                let amount = h * share;
                let blend = ledge.blend(i);
                ledge.set(i, h - amount);
                let position = V2::new(ledge.center_x(i), ledge.floor(i) + h - amount);
                let spread = V2::new(COLUMN_WIDTH / 2.0, amount);
                self.release(amount * COLUMN_WIDTH * blend.leaves, blend.leaf_only(), shown, position, velocity, spread, 0.25);
                self.release(amount * COLUMN_WIDTH * (1.0 - blend.leaves) * (1.0 - cohesion), Blend::SNOW, 0.0, position, velocity, spread, 0.25);
            }
            if cohesion > 0.0 {
                let left = ledge.center_x(start);
                let right = ledge.center_x(end - 1);
                self.throw_lump(snow * cohesion, V2::new((left + right) / 2.0, (lowest + highest) / 2.0), velocity);
            }
            start = end;
        }
        self.dust_left = spare;
        self.heights_changed = true;
    }

    fn throw_lump(&mut self, area: f32, position: V2, velocity: V2) {
        let pieces = (area / 90.0) as usize + 1;
        let share = area / pieces as f32;
        for _ in 0..pieces {
            if self.grains.len() >= MAX_GRAINS {
                break;
            }
            let random = &mut self.random;
            self.grains.push(Grain {
                position: position + V2::new(random.range(-2.0, 2.0), random.range(-1.0, 1.0)),
                // Lumps break away a moment before the powder around them, so a falling sheet comes apart.
                velocity: velocity * (1.0 + random.range(-0.2, 0.2)) + V2::new(random.range(-25.0, 25.0), random.range(-80.0, 0.0)),
                area: share,
                size: (share.sqrt() * 1.05).min(11.0),
                lump: random.range(0.05, 1.0),
                blown: false,
                seed: random.range(0.001, 1.0),
                bulk: false,
                kind: Mode::Snow,
            });
        }
    }

    /// A lump hitting the snow: most of it packs in where it lands, a few crumbs hop off and a puff of powder rises.
    fn burst(&mut self, lump: &Grain, layer: &mut SnowLayer) {
        let impact = (-lump.velocity.y).max(0.0);
        let force = (impact / 900.0).clamp(0.35, 1.3);
        let crumbs = lump.area * 0.18;
        for spot in [-0.3, 0.0, 0.3] {
            let x = lump.position.x + spot * lump.size;
            let missed = layer.deposit((lump.area - crumbs) / 3.0, x, true, Blend::SNOW);
            self.drop_past(layer, missed, x, lump.velocity.x * 0.3, Blend::SNOW);
        }
        let surface = layer.index(lump.position.x).map_or(lump.position.y, |i| layer.surface(i));
        let thrown = V2::new(lump.velocity.x * 0.3, impact * 0.25);
        self.raise_dust(lump.area * 0.5, V2::new(lump.position.x, surface), thrown, V2::new(lump.size * 0.6, 3.0), force, 10.0);
        let velocity = V2::new(lump.velocity.x * 0.3, impact * self.random.range(0.08, 0.16));
        self.release(crumbs, Blend::SNOW, 0.0, V2::new(lump.position.x, surface + 1.0), velocity, V2::new(lump.size * 0.4, 1.0), 0.6);

        let count = MAX_MOTES.saturating_sub(self.motes.len()).min((2.0 + lump.size * 0.6 * force) as usize);
        for _ in 0..count {
            let random = &mut self.random;
            let angle = random.range(0.15, PI - 0.15);
            let speed = random.range(25.0, 110.0) * force;
            self.motes.push(Mote {
                position: V2::new(lump.position.x + random.range(-0.5, 0.5) * lump.size, surface + random.range(0.0, lump.size * 0.4)),
                velocity: V2::new(angle.cos() * speed * 1.4 + lump.velocity.x * 0.2, angle.sin() * speed * 0.6),
                size: random.range(0.3, 0.6) * lump.size + 1.0,
                alpha: random.range(0.1, 0.22),
                age: 0.0,
                life: random.range(0.45, 0.9),
                ..Default::default()
            });
        }
    }

    /// Lets `area` of a heap, made of `blend`, go as falling snow and leaves. `scatter` varies each clump's speed by
    /// that fraction, so a thrown sheet of snow breaks up instead of flying as one band. Of the leaves in it, `shown`
    /// of what comes off shows as the leaves it is made of.
    #[allow(clippy::too_many_arguments)]
    fn release(&mut self, area: f32, blend: Blend, shown: f32, position: V2, velocity: V2, spread: V2, scatter: f32) {
        if area <= 0.02 {
            return;
        }
        let leafy = area * blend.leaves;
        if leafy > 0.02 {
            self.release_leaves(leafy, blend.leaf_only().petals, shown, position, velocity, spread, scatter);
        }
        let snow = area - leafy;
        if snow <= 0.02 {
            return;
        }
        self.raise_dust(snow, position, velocity, spread, dust_force(velocity), 10.0);
        let room = MAX_GRAINS.saturating_sub(self.grains.len());
        if room == 0 {
            self.overflow.push((snow, position.x, Blend::SNOW));
            return;
        }
        let count = room.min(((snow / 3.0) as usize).clamp(1, 6));
        let share = snow / count as f32;
        for _ in 0..count {
            let random = &mut self.random;
            let jitter = V2::new(random.range(-12.0, 12.0) - 40.0 * scatter * random.range(-1.0, 1.0), random.range(-10.0, 8.0));
            self.grains.push(Grain {
                position: position + V2::new(random.range(-spread.x, spread.x), random.range(0.0, spread.y)),
                velocity: velocity * (1.0 + random.range(-scatter, scatter)) + jitter,
                area: share,
                size: (share.sqrt() * 1.05).clamp(1.1, 5.0),
                lump: 0.0,
                blown: false,
                seed: random.range(0.001, 1.0),
                bulk: false,
                kind: Mode::Snow,
            });
        }
    }

    /// Leaves off a heap, `petals` of them petals: `shown` of them as the leaves they are, the rest as the bulk.
    #[allow(clippy::too_many_arguments)]
    fn release_leaves(&mut self, area: f32, petals: f32, shown: f32, position: V2, velocity: V2, spread: V2, scatter: f32) {
        if shown > 0.0 {
            let count = ((area * shown / LEAF_SHOWN + self.random.next()) as usize)
                .min(MAX_GRAINS.saturating_sub(self.grains.len()))
                .min(self.leaf_budget.max(0.0) as usize);
            self.leaf_budget -= count as f32;
            // The leaves carry the bulk along, so the heap makes up again just where and when they land.
            for _ in 0..count {
                let petal = self.random.next() < petals;
                let depth = self.random.range(0.3, 1.0);
                let size = self.leaf_length(depth, petal);
                let random = &mut self.random;
                self.grains.push(Grain {
                    position: position + V2::new(random.range(-spread.x, spread.x), random.range(0.0, spread.y)),
                    velocity: velocity * (1.0 + random.range(-scatter, scatter)) + V2::new(random.range(-40.0, 40.0), random.range(10.0, 60.0)),
                    area: area / count as f32,
                    size,
                    lump: 0.0,
                    blown: false,
                    seed: random.range(0.001, 1.0),
                    bulk: false,
                    kind: if petal { Mode::Blossom } else { Mode::Autumn },
                });
            }
            if count > 0 {
                return;
            }
        }
        let room = MAX_GRAINS.saturating_sub(self.grains.len());
        if room == 0 {
            self.overflow.push((area, position.x, Blend { leaves: 1.0, petals }));
            return;
        }
        // The bulk goes unseen and makes up a heap again wherever it lands; whatever leaves show come off above.
        let count = room.min((area / LEAF_AREA) as usize + 1).min(4);
        let share = area / count as f32;
        for _ in 0..count {
            let random = &mut self.random;
            let kind = if random.next() < petals { Mode::Blossom } else { Mode::Autumn };
            self.grains.push(Grain {
                position: position + V2::new(random.range(-spread.x, spread.x), random.range(0.0, spread.y)),
                velocity: velocity * (1.0 + random.range(-scatter, scatter)) + V2::new(random.range(-30.0, 30.0), random.range(0.0, 40.0)),
                area: share,
                size: 2.0,
                lump: 0.0,
                blown: false,
                seed: random.range(0.001, 1.0),
                bulk: true,
                kind,
            });
        }
    }

    /// Snow that lands past the end of a ledge drops off that end instead.
    fn drop_past(&mut self, layer: &SnowLayer, area: f32, x: f32, velocity: f32, blend: Blend) {
        if !layer.opens_at_edges || area <= 0.05 {
            return;
        }
        let left_side = x < layer.base().x + layer.width() / 2.0;
        self.release(area, blend, 0.0, edge_point(layer, left_side), V2::new(velocity, -10.0), V2::new(0.25, 1.0), 0.0);
    }

    fn carve(&mut self, layer: &mut SnowLayer, li: usize, center: V2, velocity: V2, travel: f32, last: bool) {
        let radius = CURSOR_RADIUS;
        let base = layer.base();
        let lower = (((center.x - radius - base.x) / COLUMN_WIDTH).floor() as i64).max(0);
        let upper = (((center.x + radius - base.x) / COLUMN_WIDTH).floor() as i64).min(layer.count() as i64 - 1);
        if lower > upper {
            return;
        }

        let local = center.y - base.y;
        let speed = velocity.length();
        let (snow_spray, leaf_spray) = (smoothstep(60.0, 420.0, speed), smoothstep(60.0, 500.0, speed));
        let mut pushed_left = Gathered::default();
        let mut pushed_right = Gathered::default();

        for i in lower as usize..=upper as usize {
            if !layer.visible[i] {
                continue;
            }
            let x = layer.center_x(i);
            let dx = x - center.x;
            let reach = radius * radius - dx * dx;
            if reach <= 0.0 {
                continue;
            }
            let half = reach.sqrt();
            // Heights here are measured up from the bed under this column.
            let bed_level = layer.bed[i];
            let bottom = (local - half - bed_level).max(0.0);
            let top = local + half - bed_level;
            if top <= bottom {
                continue;
            }
            let h = layer.heights[i];
            let buried = h > top;
            if last && !buried && h >= bottom - 1.0 {
                if !self.held_layers.contains(&li) {
                    self.held_layers.push(li);
                }
                layer.hold(i);
            }
            if h <= bottom + 0.01 {
                continue;
            }

            // A buried cursor only displaces the snow it sweeps through; the rest rests on top of it.
            let removed = if buried { (top - bottom) * (travel / (2.0 * radius)).min(1.0) } else { h - bottom };
            if removed <= 0.001 {
                continue;
            }
            let blend = layer.blend(i);
            layer.set(i, h - removed);
            self.last_cursor_push = self.clock;
            self.heights_changed = true;

            // The lying leaves on top fly off by themselves; only the mass under them is swept out.
            let hidden = (LEAF_COVER - if buried { h - top } else { 0.0 }).max(0.0) * blend.leaves;
            let area = (removed - hidden).max(0.0) * COLUMN_WIDTH;
            let surface = layer.floor(i) + if buried { h - removed } else { h };
            let share = if blend.leaves > 0.5 { leaf_spray } else { snow_spray };
            let sprayed = if share > 0.0 { self.emit(area * share, V2::new(x, surface), center, velocity, blend) } else { 0.0 };
            let side = if velocity.x.abs() > 40.0 { velocity.x } else { dx };
            if side < 0.0 {
                pushed_left.add(area - sprayed, blend);
            } else {
                pushed_right.add(area - sprayed, blend);
            }
        }

        for (pushed, x) in [(pushed_left, center.x - radius - COLUMN_WIDTH * 3.0), (pushed_right, center.x + radius + COLUMN_WIDTH * 3.0)] {
            if pushed.area <= 0.0 {
                continue;
            }
            let missed = layer.deposit(pushed.area, x, true, pushed.blend());
            self.drop_past(layer, missed, x, velocity.x * 0.5, pushed.blend());
        }
    }

    /// Throws some of what the cursor sweeps out of a heap into the air; returns how much.
    fn emit(&mut self, area: f32, origin: V2, center: V2, velocity: V2, blend: Blend) -> f32 {
        if area <= 0.6 || self.grains.len() >= MAX_GRAINS {
            return 0.0;
        }
        let speed = velocity.length();
        let offset = origin - center;
        let length = offset.length();
        let outward = if length > 0.001 { offset / length } else { V2::new(0.0, 1.0) };
        let mut thrown = 0.0;

        let leafy = area * blend.leaves;
        // Leaves swept out of a heap skim along the way the cursor goes, a whole leaf at a time.
        let leaves = if leafy > 0.0 { ((leafy / LEAF_AREA + self.random.next()) as usize).min(3) } else { 0 };
        if leaves > 0 {
            let petals = blend.leaf_only().petals;
            for _ in 0..leaves {
                let petal = self.random.next() < petals;
                let push = velocity + outward * (speed * self.random.range(0.05, 0.15));
                let velocity = self.swept(push);
                let depth = self.random.next().powf(1.2);
                let size = self.leaf_length(depth, petal);
                let random = &mut self.random;
                self.grains.push(Grain {
                    position: origin + V2::new(random.range(-2.0, 2.0), random.range(0.0, 3.0)),
                    velocity,
                    area: leafy / leaves as f32,
                    size,
                    lump: 0.0,
                    blown: false,
                    seed: random.range(0.001, 1.0),
                    bulk: false,
                    kind: if petal { Mode::Blossom } else { Mode::Autumn },
                });
            }
            thrown += leafy;
        }

        let snow = area - leafy;
        if snow <= 0.6 {
            return thrown;
        }
        let push = velocity * 0.7 + outward * (speed * 0.15);
        self.raise_dust(snow, origin, push, V2::new(2.0, 2.0), dust_force(push), 10.0);
        let count = ((snow / 1.6) as usize + 1).min(4);
        let share = snow / count as f32;
        for _ in 0..count {
            let random = &mut self.random;
            let mut v = velocity * random.range(0.55, 1.25) + outward * (speed * random.range(0.05, 0.25));
            v.y += speed * random.range(0.02, 0.2);
            v += V2::new(random.range(-30.0, 30.0), random.range(-20.0, 40.0));
            self.grains.push(Grain {
                position: origin + V2::new(random.range(-1.0, 1.0), random.range(0.0, 2.0)),
                velocity: v,
                area: share,
                size: (share.sqrt() * 1.05).clamp(1.1, 4.2),
                lump: 0.0,
                blown: false,
                seed: random.range(0.001, 1.0),
                bulk: false,
                kind: Mode::Snow,
            });
        }
        thrown + snow
    }

    /// Throws up dust where `area` of snow goes off at `velocity`, at most `most` pieces: mostly fine crystals, now and
    /// then a wisp of haze. `force` is how hard it is thrown, from 0 to 1.
    fn raise_dust(&mut self, area: f32, position: V2, velocity: V2, spread: V2, force: f32, most: f32) {
        // The more of it hangs there already, the less joins it, so there is always some to spare for what comes next.
        let room = 1.0 - self.dust.len() as f32 / MAX_DUST as f32;
        let expected = (area * DUST_SHARE * force).min(most) * room;
        if expected <= 0.0 || self.dust_left == 0 {
            return;
        }
        let random = &mut self.dust_random;
        let count = ((expected + random.next()) as usize).min(self.dust_left).min(MAX_DUST.saturating_sub(self.dust.len()));
        self.dust_left -= count;
        // The air stops the lightest at once however hard they are thrown.
        let speed = velocity.length();
        let thrown = if speed > 900.0 { velocity * (900.0 / speed) } else { velocity };
        for _ in 0..count {
            let haze = random.next() < 0.08;
            let fine = random.next();
            let angle = random.range(0.0, TAU);
            let burst = (24.0 + speed.min(900.0) * 0.26) * random.next().sqrt();
            self.dust.push(Dust {
                position: position + V2::new(random.range(-spread.x, spread.x), random.range(0.0, spread.y)),
                velocity: thrown * random.range(0.1, 1.0) + V2::new(angle.cos(), angle.sin() * 0.8 + 0.45) * burst,
                size: if haze { random.range(12.0, 30.0) } else { 1.4 + 2.6 * fine * fine * fine },
                alpha: if haze { random.range(0.07, 0.15) } else { random.range(0.6, 1.0) },
                soft: if haze { 1.0 } else { 0.35 },
                age: 0.0,
                life: if haze { random.range(0.6, 1.3) } else { random.range(0.6, 1.8) },
                phase: random.range(0.0, TAU),
            });
        }
    }

    fn advance_dust(&mut self, dt: f32) {
        self.dust_left = DUST_AT_ONCE;
        let drift = self.breeze() + self.slide_wind;
        let lift = self.fall_scale();
        self.dust.retain_mut(|dust| {
            dust.age += dt;
            // The smaller, the sooner the air has it, and the slower it sinks.
            let weight = dust.size.min(4.0);
            let hold = (dt * (6.5 - weight)).min(1.0);
            dust.phase += 3.1 * dt;
            if dust.phase > PI {
                dust.phase -= TAU;
            }
            // Near enough to a sine: a parabola for each half of the wave.
            let wave = dust.phase * (PI - dust.phase.abs()) * 0.405;
            let resting = V2::new(drift + 26.0 * wave, -(14.0 + 13.0 * weight) * lift);
            dust.velocity += (resting - dust.velocity) * hold;
            dust.position += dust.velocity * dt;
            dust.age < dust.life
        });
    }

    fn advance_motes(&mut self, dt: f32) {
        if self.motes.is_empty() {
            return;
        }
        let damping = (-3.2 * dt).exp();
        let drift = self.wind_speed() * 0.4;
        let mut i = self.motes.len();
        while i > 0 {
            i -= 1;
            let mote = &mut self.motes[i];
            mote.age += dt;
            if mote.age >= mote.life {
                self.motes.swap_remove(i);
            } else if let Some(floor) = mote.chunk {
                if mote.position.y > floor || mote.velocity.y > 0.0 {
                    mote.velocity.y -= 900.0 * dt;
                    mote.velocity.x *= (-0.6 * dt).exp();
                    mote.position += mote.velocity * dt;
                    if mote.position.y <= floor && mote.velocity.y < 0.0 {
                        mote.position.y = floor;
                        mote.velocity = V2::ZERO;
                    }
                }
            } else if mote.still.is_none() {
                mote.velocity.y -= 35.0 * dt;
                mote.velocity *= damping;
                mote.position += (mote.velocity + V2::new(drift, 0.0)) * dt;
            }
        }
    }

    fn make_flake(&mut self, kind: Mode, width: f32, y: f32) -> Flake {
        if kind.leafy() {
            return self.make_leaf(width, y, kind == Mode::Blossom);
        }
        if kind == Mode::Rain {
            return self.make_raindrop(width, y);
        }
        let wind = self.wind_speed();
        let lift = self.fall_scale();
        let random = &mut self.random;
        let near = random.next() < 0.02;
        let depth = if near { 1.0 } else { random.next().powf(1.6) };
        let fall_speed = if near { random.range(75.0, 100.0) } else { 16.0 + depth * 50.0 + random.range(0.0, 10.0) };
        Flake {
            position: V2::new(random.range(-30.0, width + 30.0), y),
            velocity: V2::new(wind * (0.35 + 0.65 * depth), -fall_speed * lift),
            fall_speed,
            size: if near { random.range(8.0, 13.0) } else { 1.4 + depth * 4.4 + random.range(0.0, 1.0) },
            depth,
            alpha: if near { 0.28 } else { 0.4 + depth * 0.5 },
            soft: if near { 0.95 } else { 0.75 - depth * 0.45 },
            phase: random.range(0.0, PHASE_WRAP),
            sway_rate: random.range(0.5, 1.4),
            sway_amount: if near { random.range(10.0, 20.0) } else { random.range(4.0, 9.0) + depth * 10.0 },
            settles: !near,
            mass: 1.0,
            tint: [1.0; 3],
            tint_amount: 0.0,
            blown: 0.0,
            leaf: 0.0,
            kind: Mode::Snow,
            water: 0.0,
        }
    }

    /// A raindrop, drawn as the streak it leaves over the exposure: the nearer, the faster, longer and brighter.
    fn make_raindrop(&mut self, width: f32, y: f32) -> Flake {
        let wind = self.wind_speed();
        let lift = self.fall_scale();
        let random = &mut self.random;
        let depth = random.next().powf(1.5);
        let fall_speed = 650.0 + depth * 550.0 + random.range(0.0, 80.0);
        Flake {
            position: V2::new(random.range(-30.0, width + 30.0), y),
            velocity: V2::new(wind * 3.0 * (0.35 + 0.65 * depth), -fall_speed * lift),
            fall_speed,
            size: 0.8 + depth * 0.9,
            depth,
            alpha: 0.2 + depth * 0.3,
            soft: 0.6,
            phase: 0.0,
            sway_rate: 0.0,
            sway_amount: 0.0,
            settles: true,
            mass: 1.0,
            tint: [1.0; 3],
            tint_amount: 0.0,
            blown: 0.0,
            leaf: 0.0,
            kind: Mode::Rain,
            water: 0.0,
        }
    }

    fn make_leaf(&mut self, width: f32, y: f32, petal: bool) -> Flake {
        let wind = self.wind_speed();
        let lift = self.fall_scale();
        let depth = self.random.next().powf(1.2);
        let size = self.leaf_length(depth, petal);
        let random = &mut self.random;
        let fall_speed = 24.0 + depth * 36.0 + random.range(0.0, 12.0);
        Flake {
            position: V2::new(random.range(-30.0, width + 30.0), y),
            velocity: V2::new(wind * (0.35 + 0.65 * depth), -fall_speed * lift),
            fall_speed,
            size,
            depth,
            alpha: 0.88 + depth * 0.12,
            soft: 0.0,
            phase: random.range(0.0, PHASE_WRAP),
            sway_rate: random.range(1.1, 2.0),
            sway_amount: random.range(26.0, 46.0) + depth * 20.0,
            settles: true,
            mass: 1.0,
            tint: [1.0; 3],
            tint_amount: 0.0,
            blown: 0.0,
            leaf: random.range(0.001, 1.0),
            kind: if petal { Mode::Blossom } else { Mode::Autumn },
            water: 0.0,
        }
    }

    /// A cherry blossom petal is drawn about as big as a small leaf: any smaller and its notch would not show.
    fn leaf_length(&mut self, depth: f32, petal: bool) -> f32 {
        if petal { 8.5 + depth * 5.0 + self.random.range(0.0, 1.5) } else { 7.0 + depth * 7.0 + self.random.range(0.0, 2.5) }
    }

    /// A leaf the cursor sweeps along: it goes the cursor's way a little slower, barely lifting, and the air soon
    /// slows it down, so it lands a short way off.
    fn swept(&mut self, velocity: V2) -> V2 {
        let random = &mut self.random;
        let mut v = velocity * random.range(0.5, 0.9);
        let speed = v.length();
        if speed > 450.0 {
            v *= 450.0 / speed;
        }
        v + V2::new(random.range(-20.0, 20.0), random.range(10.0, 35.0) + speed * random.range(0.03, 0.1))
    }

    /// The air a moving cursor drags along, which carries off what falls through it: where it is and how fast it
    /// goes; none while the cursor is still.
    fn cursor_wake(&self) -> Option<(V2, V2)> {
        let cursor = self.cursor?;
        let speed = self.cursor_velocity.length();
        if speed <= 20.0 {
            return None;
        }
        Some((cursor, if speed > 500.0 { self.cursor_velocity * (500.0 / speed) } else { self.cursor_velocity }))
    }

    fn wind_speed(&self) -> f32 {
        self.breeze() + self.gust_speed() + self.slide_wind
    }

    fn breeze(&self) -> f32 {
        let t = self.clock;
        (10.0 * (t * 0.07).sin() + 6.0 * (t * 0.19 + 1.7).sin() + 3.0 * (t * 0.43 + 4.1).sin()) as f32 + self.wind.x * WIND_MAX
    }

    /// How much faster than in still air things fall in the menu's wind: an updraft holds them back to under a third,
    /// a downdraft drives them two and a half times as fast.
    fn fall_scale(&self) -> f32 {
        if self.wind.y > 0.0 { 1.0 - 0.7 * self.wind.y } else { 1.0 - 1.5 * self.wind.y }
    }

    fn gust_speed(&self) -> f32 {
        let Some(gust) = self.gust.filter(|gust| !gust.calm) else { return 0.0 };
        let age = (self.clock - gust.start) as f32;
        gust.direction * GUST_WIND * smoothstep(0.0, 0.12, age) * (1.0 - smoothstep(0.9, gust.sweep + GUST_TAIL, age))
    }

    fn blowing(&self) -> bool {
        self.gust.is_some_and(|gust| !gust.calm)
    }

    /// A pinch of snow torn off by the gust: a grain of powder, now and then with a faint puff around it.
    fn lift(&mut self, position: V2, direction: f32) {
        if self.grains.len() >= MAX_GRAINS {
            return;
        }
        let random = &mut self.random;
        self.grains.push(Grain {
            position: position + V2::new(random.range(-1.0, 1.0), random.range(-3.0, 0.0)),
            velocity: V2::new(direction * random.range(800.0, 1800.0), random.range(60.0, 420.0)),
            area: 0.0,
            size: random.range(1.1, 2.6),
            lump: 0.0,
            blown: true,
            seed: random.range(0.001, 1.0),
            bulk: false,
            kind: Mode::Snow,
        });
        if random.next() >= 0.35 || self.motes.len() >= MAX_MOTES {
            return;
        }
        self.motes.push(Mote {
            position,
            velocity: V2::new(direction * random.range(200.0, 600.0), random.range(20.0, 120.0)),
            size: random.range(6.0, 14.0),
            alpha: random.range(0.06, 0.14),
            age: 0.0,
            life: random.range(0.6, 1.3),
            ..Default::default()
        });
    }

    /// A pinch of powder off a crest, thrown downwind by a sliding desktop's wind; it lands again where it falls.
    fn puff(&mut self, position: V2, area: f32) {
        if self.grains.len() >= MAX_GRAINS {
            return;
        }
        let wind = self.slide_wind;
        let random = &mut self.random;
        self.grains.push(Grain {
            position: position + V2::new(random.range(-1.0, 1.0), random.range(-2.0, 0.0)),
            velocity: V2::new(wind * random.range(1.5, 3.0), random.range(60.0, 260.0)),
            area,
            size: random.range(1.1, 2.4),
            lump: 0.0,
            blown: false,
            seed: random.range(0.001, 1.0),
            bulk: false,
            kind: Mode::Snow,
        });
        if random.next() >= 0.3 || self.motes.len() >= MAX_MOTES {
            return;
        }
        self.motes.push(Mote {
            position,
            velocity: V2::new(wind * random.range(0.8, 2.0), random.range(20.0, 90.0)),
            size: random.range(6.0, 13.0),
            alpha: random.range(0.06, 0.12),
            age: 0.0,
            life: random.range(0.5, 1.0),
            ..Default::default()
        });
    }
}

/// How a flake actually moves: carried along, swaying from side to side, and for a leaf, swinging like a pendulum,
/// dropping fastest through the middle of each swing.
fn motion(flake: &Flake) -> V2 {
    if is_flower(flake.petal(), flake.leaf) {
        // A whole flower falls cup up and steadier than a leaf, rocking only a little as it spins.
        let sway = flake.phase.cos() * flake.sway_amount * 0.3;
        return V2::new(flake.velocity.x + sway, flake.velocity.y * (1.0 + 0.1 * (flake.phase * 2.0).sin()));
    }
    if flake.leaf <= 0.0 {
        // Snow and rain are thousands at once: their three waves are worked out together.
        let waves = sines([flake.phase + FRAC_PI_2, flake.phase * 2.3 + FRAC_PI_2, flake.phase * 1.3, 0.0]);
        return V2::new(flake.velocity.x + (waves[0] + 0.3 * waves[1]) * flake.sway_amount, flake.velocity.y * (1.0 + 0.12 * waves[2]));
    }
    let sway = (flake.phase.cos() + 0.3 * (flake.phase * 2.3).cos()) * flake.sway_amount;
    let flutter = 0.3 + 1.1 * flake.phase.cos().abs();
    V2::new(flake.velocity.x + sway, flake.velocity.y * flutter)
}

/// Four sines at once, right to about a hundred thousandth for the angles flakes sway through.
#[inline(always)]
fn sines(angles: [f32; 4]) -> [f32; 4] {
    // Added to a number, leaves no room for its fraction, which rounds it, and whether it is odd in its last bit.
    const ROUNDER: f32 = 12_582_912.0;
    angles.map(|angle| {
        // To within a quarter turn of a multiple of half a turn, every other one of which turns the sine over.
        let rounded = angle * FRAC_1_PI + ROUNDER;
        let x = angle - (rounded - ROUNDER) * PI;
        let q = x * x;
        let high = q * (q * (q * 2.755_731_9e-6 - 1.984_127e-4) + 8.333_333e-3);
        let sine = x * (1.0 + q * (high - 0.166_666_67));
        f32::from_bits(sine.to_bits() ^ (rounded.to_bits() << 31))
    })
}

/// How hard snow going off at `velocity` throws up dust: only pouring off an edge, it raises none.
fn dust_force(velocity: V2) -> f32 {
    smoothstep(50.0, 340.0, velocity.length())
}

/// Pulls a velocity toward the cursor's wake, the more the nearer the cursor.
fn stir(velocity: &mut V2, position: V2, wake: (V2, V2), dt: f32) {
    let radius: f32 = 80.0;
    let distance_squared = (position - wake.0).length_squared();
    if distance_squared >= radius * radius {
        return;
    }
    let falloff = 1.0 - distance_squared.sqrt() / radius;
    *velocity += (wake.1 - *velocity) * (falloff * falloff * 4.0 * dt).min(1.0);
}

fn spin(clock: f64, rate: f32) -> f32 {
    ((clock * rate as f64) % std::f64::consts::TAU) as f32
}

/// How a leaf in the air tumbles about its length.
fn tumble(clock: f64, seed: f32) -> f32 {
    (spin(clock, 0.5 + seed * 1.1) + seed * 50.0).cos()
}

fn tumble_speed(clock: f64, seed: f32) -> f32 {
    -(spin(clock, 0.5 + seed * 1.1) + seed * 50.0).sin() * (0.5 + seed * 1.1)
}

fn flake_turn(clock: f64, flake: &Flake) -> f32 {
    flake.leaf * 40.0 + flake.phase.sin() * 0.6 + spin(clock, spin_rate(flake.petal(), flake.leaf))
}

/// Now and then a whole cherry blossom falls instead of a petal: the shaders pick it by its seed, the same way.
fn is_flower(petal: bool, seed: f32) -> bool {
    petal && (seed * 23.3).fract() < 0.035
}

/// How much bigger a leaf is drawn than its size: the leaves cut from photos fill less of their sprite than a drawn
/// oval did, and showed too small.
const LEAF_DRAWN: f32 = 1.2;

/// A whole flower is drawn bigger than the petal it stands in for, though it heaps up the same.
fn drawn_size(petal: bool, size: f32, seed: f32) -> f32 {
    if is_flower(petal, seed) {
        size * 2.1
    } else if petal {
        size
    } else {
        size * LEAF_DRAWN
    }
}

/// How fast a falling leaf turns, a second; a whole flower spins round like a propeller.
fn spin_rate(petal: bool, seed: f32) -> f32 {
    if !is_flower(petal, seed) {
        seed - 0.5
    } else if seed < 0.5 {
        -2.5
    } else {
        2.5
    }
}

/// How a falling flower is tilted: cup up with its stalk hanging below, turned toward us more often than not, and
/// rocking a little as it falls. How far its face looks toward us, and which way on the screen its normal points.
fn flower_tilt(clock: f64, seed: f32, phase: f32) -> (f32, f32) {
    let tilt = 0.8 + 0.25 * phase.sin();
    let around = FRAC_PI_2 + 0.7 * (spin(clock, 0.35) + seed * 20.0).sin();
    let (x, y, z) = (tilt.sin() * around.cos(), tilt.cos(), tilt.sin() * around.sin());
    (z, y.atan2(x))
}

fn grain_turn(clock: f64, grain: &Grain) -> f32 {
    grain.seed * 40.0 + spin(clock, (grain.seed - 0.5) * 9.0)
}

/// A lying leaf follows the slope under it.
fn resting_turn(leaf: &LyingLeaf, layer: &SnowLayer, i: usize) -> f32 {
    let left = i.saturating_sub(2);
    let right = (i + 2).min(layer.count() - 1);
    let slope = (layer.surface(right) - layer.surface(left)) / ((right - left).max(1) as f32 * layer.column_width);
    slope.atan() + leaf.tilt + leaf.around
}

fn wrapped(angle: f32) -> f32 {
    let a = angle % TAU;
    if a > PI {
        a - TAU
    } else if a < -PI {
        a + TAU
    } else {
        a
    }
}

/// Where the gust's front is `age` seconds in, coming in from `margin` past the windward edge of a display `width` wide.
/// It hits at full speed and eases off as it crosses.
fn gust_front(width: f32, age: f32, direction: f32, margin: f32, sweep: f32) -> f32 {
    let t = (age / sweep).clamp(0.0, 1.0);
    let travel = (width + 2.0 * margin) * (1.0 - (1.0 - t) * (1.0 - t));
    if direction > 0.0 { -margin + travel } else { width + margin - travel }
}

/// Puts snow that waited off screen back on its window, wherever the window is now, without treating the jump as motion.
fn restore(ledge: &mut SnowLayer, left: f32, top: f32, columns: usize) {
    ledge.resize(columns);
    ledge.origin = V2::new(left, top);
    ledge.track = ledge.origin;
    ledge.track_velocity = V2::ZERO;
    ledge.offset = V2::ZERO;
    ledge.offset_velocity = V2::ZERO;
    ledge.previous_base_y = top;
    ledge.moved_at = -1.0;
}

/// The highest visible snow surface crossed while falling from `from` to `to` at `x`, allowing for the surface moving meanwhile.
/// Past an edge shared with another display only the ground counts: snow there is the other display's to land.
fn landing(layers: &[SnowLayer], spans: &[Span], x: f32, from: f32, to: f32, here: bool, ground: bool) -> Option<(usize, usize)> {
    let mut hit = None;
    let mut highest = -f32::MAX;
    for (li, span) in spans.iter().enumerate().skip(1).filter(|_| here) {
        // Weighed up all together: which windows a flake is near is anyone's guess, for the processor too.
        if !((to <= span.high) & (from >= span.low) & (x >= span.left) & (x <= span.right)) {
            continue;
        }
        let ledge = &layers[li];
        let Some(i) = ledge.index(x) else { continue };
        if !ledge.visible[i] {
            continue;
        }
        let surface = ledge.surface(i);
        // Entering the snow from above the window's edge counts, even if the surface rose this frame.
        if from >= ledge.previous_base_y + ledge.bed[i] && to <= surface && surface > highest {
            hit = Some((li, i));
            highest = surface;
        }
    }
    if hit.is_some() || !ground || to > spans[0].high {
        return hit;
    }
    let ground = &layers[0];
    let i = ground.clamped_index(x);
    (to <= ground.surface(i)).then_some((0, i))
}

/// Where snow leaves an open layer: just past its end, at the height the snow reaches on the end column,
/// which on a rounded corner lies well down the curve.
fn edge_point(layer: &SnowLayer, left: bool) -> V2 {
    let end = if left { 0 } else { layer.count() - 1 };
    let x = if left { layer.base().x - 0.75 } else { layer.base().x + layer.width() + 0.75 };
    V2::new(x, layer.surface(end))
}

/// Critically damped follow of `target` (the SmoothDamp approximation), stable at any time step.
fn smooth_damp(current: &mut V2, velocity: &mut V2, target: V2, time: f32, dt: f32) {
    let omega = 2.0 / time;
    let x = omega * dt;
    let decay = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x);
    let change = *current - target;
    let temp = (*velocity + change * omega) * dt;
    *velocity = (*velocity - temp * omega) * decay;
    *current = target + (change + temp) * decay;
}

/// How fast a shaken heap of leaves comes apart: the share of its columns, and of the leaves lying on it, thrown off
/// in half a second.
fn leaf_shake_rate(agitation: f32) -> f32 {
    (0.3 * (agitation - LEAF_SHAKING).max(0.0)).min(0.8)
}

/// How high the snow lying just past one end of a window's ledge comes up that end, from below or beside it: a heap
/// grown up to a window's end props up the snow on it, so the window stops pouring onto the heap.
fn outside(layers: &[SnowLayer], li: usize, left: bool) -> f32 {
    let ledge = &layers[li];
    let end = if left { 0 } else { ledge.count() - 1 };
    let floor = ledge.floor(end);
    let x = if left { ledge.base().x - ledge.column_width * 0.5 } else { ledge.base().x + ledge.width() + ledge.column_width * 0.5 };
    let highest = layers
        .iter()
        .enumerate()
        .filter(|&(other, _)| other != li)
        .filter_map(|(_, layer)| layer.index(x).filter(|&i| layer.floor(i) <= floor).map(|i| layer.surface(i)))
        .fold(f32::MIN, f32::max);
    (highest - floor).max(0.0)
}

/// How many of a kind are in sight at once, against snow.
fn share_of(mode: Mode) -> f32 {
    if mode.leafy() {
        LEAF_SHARE
    } else if mode == Mode::Rain {
        RAIN_SHARE
    } else {
        1.0
    }
}

fn jolt_scale(height: f32) -> f32 {
    (TUNED_HEIGHT / height.max(1.0)).clamp(0.5, 2.0) * POINTER_GAIN
}

fn column_count(width: f32) -> usize {
    (width / COLUMN_WIDTH).ceil() as usize + 1
}

// The New Year

impl SnowSimulation {
    /// Stands the New Year's fir in the snow, or takes it away. It comes up from below the screen's edge.
    pub fn set_new_year(&mut self, on: bool) {
        if on == self.tree.is_some() {
            return;
        }
        self.tree = on.then(|| {
            let mut tree = Tree::new();
            tree.base = V2::new(TREE_X, -(TREE_HEIGHT + 40.0));
            tree
        });
        if !on {
            self.fireworks = None;
            self.celebrated_at = None;
        }
    }

    pub fn tree(&self) -> Option<&Tree> {
        self.tree.as_ref()
    }

    pub fn fireworks(&self) -> Option<&Fireworks> {
        self.fireworks.as_ref()
    }

    /// What lights the drift round the tree: the garland's lowest bulbs, in three bunches across it, or while rockets
    /// burst, the brightest bursts. Each is where it is, how far its light reaches and how strong it is, and its colour;
    /// all zero for none.
    pub fn tree_lights(&self) -> [([f32; 4], [f32; 3]); 3] {
        let mut lights = [([0.0; 4], [0.0; 3]); 3];
        let Some(tree) = &self.tree else { return lights };
        let mut sums = [(V2::ZERO, [0.0f32; 3], 0.0f32); 3];
        for bulb in &tree.bulbs {
            let place = tree.bulb_position(bulb);
            if place.y >= tree.base.y + 80.0 {
                continue;
            }
            let side = if place.x < tree.base.x - 18.0 {
                0
            } else if place.x > tree.base.x + 18.0 {
                2
            } else {
                1
            };
            sums[side].0 += place;
            for c in 0..3 {
                sums[side].1[c] += bulb.color[c] * bulb.brightness;
            }
            sums[side].2 += 1.0;
        }
        for (light, (place, color, count)) in lights.iter_mut().zip(sums) {
            if count > 0.0 {
                let place = place / count;
                *light = ([place.x, (place.y - 20.0).max(tree.base.y), 60.0, 0.32], color.map(|c| c / count));
            }
        }
        let flashes = self.fireworks.as_ref().map(|fireworks| fireworks.lights()).unwrap_or_default();
        if !flashes.is_empty() {
            for (k, light) in lights.iter_mut().enumerate() {
                *light = flashes
                    .get(k)
                    .map_or(([0.0; 4], [0.0; 3]), |flash| ([flash.position.x, flash.position.y, 420.0, flash.strength * 0.5], flash.color));
            }
        }
        lights
    }

    /// The tree belongs to the desktop, as the pumpkins do: one a window covers sinks below the screen's edge until it
    /// moves off it. Snow shaken off its boughs falls as loose snow and lumps.
    fn tend_tree(&mut self, dt: f32) {
        let Some(mut tree) = self.tree.take() else { return };
        let (left, right) = (TREE_X - 70.0, TREE_X + 70.0);
        // A panel's shelf along the bottom under all of it, it stands on, as the pumpkins sit in its snow.
        let floor = self
            .shelf
            .and_then(|id| self.ids.iter().position(|&other| other == id))
            .map(|li| &self.layers[li])
            .filter(|layer| layer.base().x <= left && layer.base().x + layer.width() >= right)
            .map_or(0.0, |layer| layer.floor(layer.clamped_index(TREE_X)));
        let covered =
            self.covers.iter().any(|cover| cover[0] < right && cover[2] > left && cover[1] < floor + TREE_HEIGHT + 20.0 && cover[3] > floor);
        let target = if covered { -(TREE_HEIGHT + 40.0) } else { floor };
        tree.floor = floor;
        tree.base = V2::new(TREE_X, tree.base.y + (target - tree.base.y) * (dt * 5.0).min(1.0));
        let shown = tree.base.y > -TREE_HEIGHT;
        tree.celebration = self.celebration.map(|t| t as f32);
        let mut shed = Vec::new();
        let cursor = if shown { self.air.cursor } else { None };
        tree.step(dt, self.air.wind_speed(), cursor, self.air.cursor_velocity, self.thaws, &mut shed);
        for piece in shed {
            // As off a window: some of it holds together in lumps, the rest goes as loose snow. It starts just clear of
            // the bough it came off, so that bough doesn't catch it straight back.
            let at = piece.position + V2::new(0.0, if piece.velocity.y > 0.0 { 1.0 } else { -3.0 });
            let cohesion = if piece.area > 14.0 { self.air.random.range(0.4, 0.7) } else { 0.0 };
            self.air.release(piece.area * (1.0 - cohesion), Blend::SNOW, 0.0, at, piece.velocity, piece.spread, 0.25);
            if cohesion > 0.0 {
                self.air.throw_lump(piece.area * cohesion, at, piece.velocity);
            }
        }
        let ground = &self.layers[0];
        tree.settle_presents(|x| ground.surface(ground.clamped_index(x)), dt);
        if tree.touched {
            self.air.last_cursor_push = self.air.clock;
        }
        self.tree = Some(tree);
    }

    /// Fireworks now and then through the season, more and more toward the New Year; at midnight a rocket right away,
    /// and sparklers in the hands come out of the presents.
    fn celebrate(&mut self, dt: f32) {
        let midnight = self.celebrated_at.unwrap_or(-1.0) < 0.0 && self.celebration.unwrap_or(-1.0) >= 0.0;
        self.celebrated_at = self.celebration;
        if self.fireworks.is_none() && (self.fireworks_per_minute > 0.0 || self.celebration.is_some()) {
            self.fireworks = Some(Fireworks::new(self.width, self.height, TREE_X + 150.0));
        }
        let Some(fireworks) = &mut self.fireworks else { return };
        fireworks.step(dt, self.fireworks_per_minute, midnight, |_, _| None);
        if let Some(tree) = &self.tree {
            for &point in &tree.sparklers {
                fireworks.sparkle(point, dt);
            }
        }
        if self.fireworks_per_minute == 0.0 && self.celebration.is_none() && fireworks.is_empty() {
            self.fireworks = None;
        }
    }
}

impl Air {
    /// A puff of powder where something hit the snow, rising `force` hard, as wide as `size`.
    fn powder(&mut self, position: V2, size: f32, force: f32) {
        let count = MAX_MOTES.saturating_sub(self.motes.len()).min((2.0 + size * 0.6 * force) as usize);
        for _ in 0..count {
            let random = &mut self.random;
            let angle = random.range(0.15, PI - 0.15);
            let speed = random.range(25.0, 110.0) * force;
            self.motes.push(Mote {
                position: position + V2::new(random.range(-0.5, 0.5) * size, random.range(0.0, size * 0.4)),
                velocity: V2::new(angle.cos() * speed * 1.4, angle.sin() * speed * 0.6),
                size: random.range(0.3, 0.6) * size + 1.0,
                alpha: random.range(0.1, 0.22),
                age: 0.0,
                life: random.range(0.45, 0.9),
                ..Default::default()
            });
        }
    }
}
