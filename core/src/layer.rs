use crate::geometry::V2;

/// How steep a bed snow still clings to, as a rise over run: about 55 degrees.
const CLING_SLOPE: f32 = 1.4;

/// What a heap, or some of it, is made of: the share of it that is leaves, and the share that is cherry blossom
/// petals, which are leaves too. The rest is snow.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Blend {
    pub leaves: f32,
    pub petals: f32,
}

impl Blend {
    pub const SNOW: Blend = Blend { leaves: 0.0, petals: 0.0 };
    pub const AUTUMN: Blend = Blend { leaves: 1.0, petals: 0.0 };
    pub const BLOSSOM: Blend = Blend { leaves: 1.0, petals: 1.0 };

    /// Only the leaves of it, in the same proportions of leaves to petals.
    pub fn leaf_only(self) -> Blend {
        if self.leaves > 0.0 { Blend { leaves: 1.0, petals: (self.petals / self.leaves).min(1.0) } } else { Blend::AUTUMN }
    }
}

/// A height field of snow columns lying on a bed: the screen bottom, or the top edge of a window
/// whose rounded corners curve the bed down at both ends.
/// A droplet of rain's spray on a window's glass: from the left end of its top edge, and how big it is.
#[derive(Clone, Copy)]
pub struct Droplet {
    pub offset: V2,
    pub radius: f32,
}

/// A piece of the film of water a running drop leaves on a window's glass: from where to where, from the left end of
/// its top edge, how wide, how old and how long it takes to dry.
#[derive(Clone, Copy)]
pub struct FilmPiece {
    pub from: V2,
    pub to: V2,
    pub width: f32,
    pub age: f32,
    pub life: f32,
}

pub struct SnowLayer {
    pub column_width: f32,
    pub opens_at_edges: bool,
    pub origin: V2,
    pub heights: Vec<f32>,
    /// How much of each column's snow a wall has packed down already, so it isn't packed again.
    pub packed: Vec<f32>,
    /// How much of each column's height is leaves, and how much of that is petals; the rest is snow.
    pub leaves: Vec<f32>,
    pub petals: Vec<f32>,
    /// The bed under each column relative to `origin.y`; zero along a flat edge, negative where a corner rounds off.
    pub bed: Vec<f32>,
    pub visible: Vec<bool>,
    pub top: f32,
    pub bed_depth: f32,
    pub occluders: Vec<[f32; 4]>,
    /// How far the window it lies on reaches down from its top edge: as far as a drop can run down it.
    pub face: f32,
    /// Windows in front of any part of the window it lies on, which hide a drop running down it.
    pub face_occluders: Vec<[f32; 4]>,
    /// Rain's spray on the window's glass, and the film running drops leave on it.
    pub spray: Vec<Droplet>,
    pub film: Vec<FilmPiece>,
    pub moved_at: f64,
    /// When the snow came back onto its window from elsewhere, to grow back into shape rather than appear at once.
    pub returned_at: f64,
    pub spill_left: f32,
    pub spill_right: f32,
    /// How high the snow lying just past each end, left then right, comes up that end: it holds up the snow on the
    /// ledge, which spills off only above it.
    pub outside: [f32; 2],
    /// Smoothed path of the supporting edge; the snow reacts to its accelerations, not to raw jittery samples.
    pub track: V2,
    pub track_velocity: V2,
    /// How hard the window was jerked this step: its acceleration.
    pub jolt: V2,
    /// The snow body's displacement from its support: x slides along it, y lifts off it.
    pub offset: V2,
    pub offset_velocity: V2,
    pub previous_base_y: f32,
    pub agitation: f32,
    /// How far the snow has moved along the window since it came, as the window's left edge was dragged in or out
    /// under it: what is drawn in it moves along too.
    pub drift: f32,
    /// The window's right edge, where the snow ends short of a whole column: which edge moved tells a resize from a
    /// move.
    pub right: f32,
    /// How many leaves lie on this heap, as of the last step.
    pub lying_leaves: f32,
    /// How fast the heap was going as it came off its window at this step, for the leaves lying on it to go along.
    pub thrown: Option<V2>,
    pub swing_direction: V2,
    pub swing_peak: f32,
    pub previous_swing_peak: f32,

    capacity: Vec<f32>,
    depth: f32,
    phases: (f32, f32),
    /// The radius of the left corner and of the right one, and the exponent of their curve.
    corner: (f32, f32, f32),
    supported: Vec<bool>,
    supported_range: Option<(usize, usize)>,
    parity: bool,
}

impl SnowLayer {
    /// Floats `write_smoothed` writes per column.
    pub const ROWS: usize = 4;

    pub fn new(origin: V2, columns: usize, column_width: f32, depth: f32, opens_at_edges: bool, phases: (f32, f32)) -> SnowLayer {
        let mut layer = SnowLayer {
            column_width,
            opens_at_edges,
            origin,
            heights: vec![0.0; columns],
            packed: vec![0.0; columns],
            leaves: vec![0.0; columns],
            petals: vec![0.0; columns],
            bed: vec![0.0; columns],
            visible: vec![true; columns],
            top: 0.0,
            bed_depth: 0.0,
            occluders: Vec::new(),
            face: 200.0,
            face_occluders: Vec::new(),
            spray: Vec::new(),
            film: Vec::new(),
            moved_at: -1.0,
            returned_at: -10.0,
            spill_left: 0.0,
            spill_right: 0.0,
            outside: [0.0; 2],
            track: origin,
            track_velocity: V2::ZERO,
            jolt: V2::ZERO,
            offset: V2::ZERO,
            offset_velocity: V2::ZERO,
            previous_base_y: origin.y,
            agitation: 0.0,
            drift: 0.0,
            right: 0.0,
            lying_leaves: 0.0,
            thrown: None,
            swing_direction: V2::ZERO,
            swing_peak: 0.0,
            previous_swing_peak: 0.0,
            capacity: Vec::new(),
            depth,
            phases,
            corner: (0.0, 0.0, 2.0),
            supported: vec![false; columns],
            supported_range: None,
            parity: false,
        };
        layer.update_capacity();
        layer
    }

    pub fn count(&self) -> usize {
        self.heights.len()
    }

    pub fn width(&self) -> f32 {
        self.heights.len() as f32 * self.column_width
    }

    pub fn base(&self) -> V2 {
        self.origin + self.offset
    }

    /// Where the snow's own positions along it start: what lies in it keeps its place there as it slides or the
    /// window's left edge moves under it.
    pub fn heap_x(&self) -> f32 {
        self.base().x + self.drift
    }

    pub fn index(&self, x: f32) -> Option<usize> {
        let i = ((x - self.base().x) / self.column_width).floor();
        (i >= 0.0 && (i as usize) < self.heights.len()).then_some(i as usize)
    }

    pub fn clamped_index(&self, x: f32) -> usize {
        let i = ((x - self.base().x) / self.column_width).floor() as i64;
        i.clamp(0, self.heights.len() as i64 - 1) as usize
    }

    pub fn center_x(&self, i: usize) -> f32 {
        self.base().x + (i as f32 + 0.5) * self.column_width
    }

    /// Height of the snow's underside (the bed) at column `i`, in overlay coordinates.
    pub fn floor(&self, i: usize) -> f32 {
        self.base().y + self.bed[i]
    }

    pub fn surface(&self, i: usize) -> f32 {
        self.base().y + self.bed[i] + self.heights[i]
    }

    /// Rounds the bed's ends like the window's corners: a superellipse quadrant of the given radius.
    pub fn shape_corners(&mut self, left: f32, right: f32, exponent: f32) {
        if (left, right, exponent) == self.corner {
            return;
        }
        self.corner = (left, right, exponent);
        self.update_bed();
    }

    /// What column `i` is made of.
    pub fn blend(&self, i: usize) -> Blend {
        let h = self.heights[i];
        if h <= 0.0 || self.leaves[i] <= 0.0 {
            return Blend::SNOW;
        }
        Blend { leaves: (self.leaves[i] / h).min(1.0), petals: (self.petals[i] / h).min(1.0) }
    }

    /// What the whole layer is made of.
    pub fn overall(&self) -> Blend {
        if !self.holds_leaves() {
            return Blend::SNOW;
        }
        let total: f32 = self.heights.iter().sum();
        if total <= 0.0 {
            return Blend::SNOW;
        }
        let leaves: f32 = self.leaves.iter().sum();
        let petals: f32 = self.petals.iter().sum();
        Blend { leaves: (leaves / total).min(1.0), petals: (petals / total).min(1.0) }
    }

    /// Whether any leaves lie in it: only snow, as it is most of the time, needs none of the work on them.
    fn holds_leaves(&self) -> bool {
        self.leaves.iter().fold(false, |any, &leaves| any | (leaves != 0.0))
    }

    /// Moves the snow one column along its support and returns the column that slid off the end: its height, where
    /// it was and what it was made of.
    pub fn slide_column(&mut self, direction: i32) -> (f32, f32, f32, Blend) {
        self.release_support();
        if direction > 0 {
            let last = self.heights.len() - 1;
            let x = self.center_x(last);
            let y = self.floor(last);
            let blend = self.blend(last);
            let dropped = self.heights.pop().unwrap_or(0.0);
            self.heights.insert(0, 0.0);
            self.roll(true);
            return (dropped, x, y, blend);
        }
        let x = self.center_x(0);
        let y = self.floor(0);
        let blend = self.blend(0);
        let dropped = self.heights.remove(0);
        self.heights.push(0.0);
        self.roll(false);
        (dropped, x, y, blend)
    }

    /// Moves the packing, leaves and petals along with the heights.
    fn roll(&mut self, right: bool) {
        for values in [&mut self.packed, &mut self.leaves, &mut self.petals] {
            if right {
                values.pop();
                values.insert(0, 0.0);
            } else {
                values.remove(0);
                values.push(0.0);
            }
        }
    }

    pub fn fill(&self, i: usize) -> f32 {
        (1.0 - self.heights[i] / self.capacity[i]).max(0.0)
    }

    /// Snow taken off a column takes its leaves along in proportion; snow added to it is snow.
    pub fn set(&mut self, i: usize, height: f32) {
        let old = self.heights[i];
        self.heights[i] = height.max(0.0);
        self.packed[i] = self.packed[i].min(self.heights[i]);
        if self.heights[i] < old {
            let kept = self.heights[i] / old;
            self.leaves[i] *= kept;
            self.petals[i] *= kept;
        }
    }

    /// Takes snow alone off a column, leaving its leaves.
    pub fn remove_snow(&mut self, amount: f32, i: usize) {
        self.heights[i] = (self.heights[i] - amount).max(self.leaves[i]).max(0.0);
        self.packed[i] = self.packed[i].min(self.heights[i]);
    }

    pub fn replace(&mut self, fresh: Vec<f32>, leaves: Vec<f32>, petals: Vec<f32>) {
        let count = fresh.len();
        self.heights = fresh;
        self.leaves = leaves;
        self.petals = petals;
        self.packed = vec![0.0; count];
        self.visible = vec![true; count];
        self.supported = vec![false; count];
        self.supported_range = None;
        self.update_capacity();
        self.update_bed();
    }

    pub fn resize(&mut self, columns: usize) {
        if columns == self.heights.len() {
            return;
        }
        let mut fresh = self.heights.clone();
        let mut leaves = self.leaves.clone();
        let mut petals = self.petals.clone();
        fresh.resize(columns, 0.0);
        leaves.resize(columns, 0.0);
        petals.resize(columns, 0.0);
        self.replace(fresh, leaves, petals);
    }

    /// `seen` is where a column can be seen from, left to right: the screen, and the displays beside it.
    pub fn update_visibility(&mut self, seen: (f32, f32), blockers: &[[f32; 4]]) {
        for i in 0..self.heights.len() {
            let x = self.center_x(i);
            let y = self.origin.y + self.bed[i] + 1.0;
            self.visible[i] = x >= seen.0 && x <= seen.1 && !blockers.iter().any(|b| x >= b[0] && x < b[2] && y >= b[1] && y < b[3]);
        }
    }

    /// Moves the layer and what it remembers of its window's path up by `by`, as the screen's coordinates shift under
    /// it, so it takes this for no motion of its window.
    pub fn raise(&mut self, by: f32) {
        self.origin.y += by;
        self.track.y += by;
        self.previous_base_y += by;
    }

    /// The deepest its snow is now, whatever `top` was at the end of the last step.
    pub fn highest(&self) -> f32 {
        let mut most = [0.0f32; LANES];
        let (eights, rest) = self.heights.as_chunks::<LANES>();
        for eight in eights {
            for (most, &height) in most.iter_mut().zip(eight) {
                *most = if height > *most { height } else { *most };
            }
        }
        most.iter().chain(rest).copied().fold(0.0, f32::max)
    }

    /// The deepest its snow is as far from column `i` as a landing flake's snow spreads.
    pub fn highest_around(&self, i: usize) -> f32 {
        self.heights[i.saturating_sub(2)..(i + 3).min(self.heights.len())].iter().copied().fold(0.0, f32::max)
    }

    pub fn refresh_top(&mut self) {
        self.top = self.highest();
    }

    /// Adds snow, or what `blend` says, centred on `x` and returns the area that fell outside the layer.
    pub fn deposit(&mut self, area: f32, x: f32, wide: bool, blend: Blend) -> f32 {
        if area <= 0.0 {
            return 0.0;
        }
        let center = ((x - self.base().x) / self.column_width).floor() as i64;
        let amount = area / self.column_width;
        let kernel: &[(i64, f32)] =
            if wide { &[(-2, 0.0625), (-1, 0.25), (0, 0.375), (1, 0.25), (2, 0.0625)] } else { &[(-1, 0.25), (0, 0.5), (1, 0.25)] };
        let mut missed = 0.0;
        for &(offset, weight) in kernel {
            let i = center + offset;
            if i >= 0 && (i as usize) < self.heights.len() {
                self.heights[i as usize] += amount * weight;
                self.leaves[i as usize] += amount * weight * blend.leaves;
                self.petals[i as usize] += amount * weight * blend.petals;
            } else {
                missed += area * weight;
            }
        }
        missed
    }

    /// Piles snow against a wall just past column `edge`, as a plough heaps it: a wedge falling away from the wall
    /// at `slope` per column, the way `inward` points.
    pub fn heap(&mut self, area: f32, edge: usize, inward: i32, slope: f32, blend: Blend) {
        let amount = area / self.column_width;
        if amount <= 0.0 {
            return;
        }
        let mut low = self.bed[edge] + self.heights[edge];
        let mut high = low + amount;
        for _ in 0..20 {
            let middle = (low + high) / 2.0;
            if self.wedge(middle, edge, inward, slope, 0.0, blend) < amount {
                low = middle;
            } else {
                high = middle;
            }
        }
        let total = self.wedge(high, edge, inward, slope, 0.0, blend);
        self.wedge(high, edge, inward, slope, amount / total, blend);
    }

    /// The snow it takes to raise the surface to a line falling away from `level` at `edge`; adds `scale` of it.
    fn wedge(&mut self, level: f32, edge: usize, inward: i32, slope: f32, scale: f32, blend: Blend) -> f32 {
        let reach = if inward > 0 { self.heights.len() - edge } else { edge + 1 };
        let mut total = 0.0;
        for k in 0..reach {
            let line = level - slope * k as f32;
            if line <= -self.bed_depth {
                break;
            }
            let i = if inward > 0 { edge + k } else { edge - k };
            let gap = line - (self.bed[i] + self.heights[i]);
            if gap <= 0.0 {
                continue;
            }
            total += gap;
            self.heights[i] += gap * scale;
            self.packed[i] += gap * scale;
            self.leaves[i] += gap * scale * blend.leaves;
            self.petals[i] += gap * scale * blend.petals;
        }
        total
    }

    /// Columns touching the cursor are held up by it, so their walls don't slump into the hole until it leaves.
    pub fn hold(&mut self, i: usize) {
        self.supported[i] = true;
        self.supported_range = Some(match self.supported_range {
            Some((low, high)) => (low.min(i), high.max(i)),
            None => (i, i),
        });
    }

    pub fn release_support(&mut self) {
        let Some((low, high)) = self.supported_range.take() else { return };
        for held in &mut self.supported[low..=high] {
            *held = false;
        }
    }

    /// Slumps slopes steeper than the angle of repose and rounds crests, measured on the snow surface over the bed,
    /// so snow slides off rounded corners. Open layers shed what slides past their ends into `spill`.
    /// Nearly all of the snow lies still at any moment: eight columns at a time are looked over for the next one that
    /// moves, and only those are worked through one by one.
    pub fn relax(&mut self, repose: f32, rounding: f32) -> bool {
        let count = self.heights.len();
        if count <= 1 || self.top <= 0.0 {
            return false;
        }
        let limit = repose * self.column_width;
        // Snow clings to its bed: a layer may follow the bed down a rounded corner as far as it is no steeper than
        // `CLING_SLOPE`, on top of the angle of repose its own surface keeps.
        let steepest = CLING_SLOPE * self.column_width;
        let forward_first = self.parity;
        self.parity = !self.parity;
        let mut moved = false;
        let mut spilled_left = 0.0;
        let mut spilled_right = 0.0;
        let open = self.opens_at_edges;
        let [outside_left, outside_right] = self.outside;
        let h = &mut self.heights;
        let p = &mut self.packed;
        let l = &mut self.leaves;
        let q = &mut self.petals;
        let b = &self.bed;
        let held = &self.supported;

        for pass in 0..6 {
            let mut shifted = false;
            let forward = (pass % 2 == 0) == forward_first;
            let pairs = count - 1;
            let mut k = 0;
            while k < pairs {
                if k % LANES == 0 && k + LANES <= pairs {
                    let first = if forward { k } else { pairs - k - LANES };
                    if !steep(b, h, first, limit, steepest) {
                        k += LANES;
                        continue;
                    }
                }
                let i = if forward { k } else { pairs - 1 - k };
                k += 1;
                if held[i] || held[i + 1] {
                    continue;
                }
                let difference = (b[i] + h[i]) - (b[i + 1] + h[i + 1]);
                let fall = b[i] - b[i + 1];
                let ahead = limit + fall.clamp(0.0, steepest);
                let behind = limit + (-fall).clamp(0.0, steepest);
                if difference > ahead + 0.01 {
                    let transfer = ((difference - ahead) * 0.5).min(h[i]);
                    shift(h, p, l, q, transfer, i, i + 1);
                    if transfer > 0.0 {
                        moved = true;
                        shifted = true;
                    }
                } else if difference < -behind - 0.01 {
                    let transfer = ((-difference - behind) * 0.5).min(h[i + 1]);
                    shift(h, p, l, q, transfer, i + 1, i);
                    if transfer > 0.0 {
                        moved = true;
                        shifted = true;
                    }
                }
            }
            if open {
                if !held[0] && h[0] - outside_left > limit + 0.01 {
                    let transfer = (h[0] - outside_left - limit) * 0.5;
                    spill(h, p, l, q, transfer, 0);
                    spilled_left += transfer;
                    moved = true;
                    shifted = true;
                }
                if !held[count - 1] && h[count - 1] - outside_right > limit + 0.01 {
                    let transfer = (h[count - 1] - outside_right - limit) * 0.5;
                    spill(h, p, l, q, transfer, count - 1);
                    spilled_right += transfer;
                    moved = true;
                    shifted = true;
                }
            }
            // Nothing moved, so nothing changed: the passes left would find the same and move nothing.
            if !shifted {
                break;
            }
        }
        // Pulls each slope toward its neighbours' average: rounds crests and notches, leaves even slopes alone.
        let last = count.saturating_sub(2).max(1);
        let mut next = 1;
        while next < last {
            if next % LANES == 1 && next + LANES <= last && !kinked(b, h, next) {
                next += LANES;
                continue;
            }
            let i = next;
            next += 1;
            if held[i - 1] || held[i] || held[i + 1] || held[i + 2] {
                continue;
            }
            let (s0, s1, s2, s3) = (b[i - 1] + h[i - 1], b[i] + h[i], b[i + 1] + h[i + 1], b[i + 2] + h[i + 2]);
            let kink = (s1 - s2) - 0.5 * ((s0 - s1) + (s2 - s3));
            if kink.abs() <= 0.02 {
                continue;
            }
            let transfer = if kink > 0.0 { (kink * rounding).min(h[i]) } else { (kink * rounding).max(-h[i + 1]) };
            if transfer > 0.0 {
                shift(h, p, l, q, transfer, i, i + 1);
            } else {
                shift(h, p, l, q, -transfer, i + 1, i);
            }
            if transfer.abs() > 0.003 {
                moved = true;
            }
        }
        self.spill_left += spilled_left * self.column_width;
        self.spill_right += spilled_right * self.column_width;
        moved
    }

    /// Snow down to `floor` melts slowly; anything heaped above it settles back down over `settle` seconds. Leaves
    /// wither away to nothing: a column partly leaves keeps that much less of its floor.
    pub fn thaw(&mut self, dt: f32, floor: f32, rate: f32, settle: f32) -> bool {
        if self.top <= 0.0 {
            return false;
        }
        let mut fastest: f32 = 0.0;
        if !self.holds_leaves() {
            // Snow alone, eight columns at a time.
            let mut losses = [0.0f32; LANES];
            for (heights, packed) in self.heights.chunks_mut(LANES).zip(self.packed.chunks_mut(LANES)) {
                for ((h, p), most) in heights.iter_mut().zip(packed).zip(&mut losses) {
                    let over = *h - floor;
                    let over = if over > 0.0 { over } else { 0.0 };
                    let loss = (rate + over / settle) * dt;
                    let loss = if loss < *h { loss } else { *h };
                    let left = *h - loss;
                    let snowy = *h > 0.0;
                    *most = if snowy & (loss > *most) { loss } else { *most };
                    *p = if snowy & (left < *p) { left } else { *p };
                    *h = if snowy { left } else { *h };
                }
            }
            return losses.iter().any(|&loss| loss > 0.01);
        }
        for i in 0..self.heights.len() {
            let h = self.heights[i];
            if h <= 0.0 {
                continue;
            }
            let kept = floor * (1.0 - (self.leaves[i] / h).min(1.0));
            let loss = h.min((rate + (h - kept).max(0.0) / settle) * dt);
            self.heights[i] = h - loss;
            self.packed[i] = self.packed[i].min(self.heights[i]);
            self.leaves[i] *= self.heights[i] / h;
            self.petals[i] *= self.heights[i] / h;
            fastest = fastest.max(loss);
        }
        // Sub-pixel melting is picked up by the idle glint refresh instead of forcing full-rate frames.
        fastest > 0.01
    }

    /// Writes the smoothed snow surface for each column, `grown` of the way up from the bed, then the bed under it, the
    /// share of it that is leaves and the share of those that are petals.
    pub fn write_smoothed(&self, buffer: &mut [f32], grown: f32) {
        let count = self.heights.len();
        let smoothed = |values: &[f32], i: usize| {
            let (l, r) = (i.saturating_sub(1), (i + 1).min(count - 1));
            0.25 * values[l] + 0.5 * values[i] + 0.25 * values[r]
        };
        let kind = |i: usize| {
            let leafy = smoothed(&self.leaves, i);
            if leafy > 0.0 { (smoothed(&self.petals, i) / leafy).min(1.0) } else { 0.0 }
        };
        let makeup = |i: usize| {
            let height = smoothed(&self.heights, i);
            (height > 0.0).then(|| ((smoothed(&self.leaves, i) / height).min(1.0), kind(i)))
        };
        if count > 1 && !self.holds_leaves() {
            // Snow alone: every column's makeup is nothing.
            let (surfaces, rest) = buffer[..Self::ROWS * count].split_at_mut(count);
            let (beds, makeups) = rest.split_at_mut(count);
            let (h, b) = (&self.heights[..count], &self.bed[..count]);
            for i in [0, count - 1] {
                surfaces[i] = b[i] + smoothed(h, i) * grown;
            }
            for ((surface, near), bed) in surfaces[1..count - 1].iter_mut().zip(h.windows(3)).zip(&b[1..count - 1]) {
                *surface = bed + (0.25 * near[0] + 0.5 * near[1] + 0.25 * near[2]) * grown;
            }
            beds.copy_from_slice(b);
            makeups.fill(0.0);
            return;
        }
        // Only ever written: on Windows the buffer is mapped GPU memory, write-combined, and slow to read back.
        // A bare column takes the makeup of the nearest snow before it, or else after it, or the shader would blend a
        // heap's end with snow that isn't there.
        let mut last = (0..count).find_map(makeup);
        for i in 0..count {
            buffer[i] = self.bed[i] + smoothed(&self.heights, i) * grown;
            buffer[count + i] = self.bed[i];
            let (share, kind) = match makeup(i) {
                Some(own) => {
                    last = Some(own);
                    own
                }
                None => last.unwrap_or_else(|| (0.0, kind(i))),
            };
            buffer[2 * count + i] = share;
            buffer[3 * count + i] = kind;
        }
    }

    fn update_bed(&mut self) {
        let (left, right, exponent) = self.corner;
        let span = self.width();
        let column_width = self.column_width;
        self.bed = (0..self.heights.len())
            .map(|i| {
                let x = (i as f32 + 0.5) * column_width;
                let (inset, radius) = if x < span - x { (x, left) } else { (span - x, right) };
                if radius <= 0.0 || inset >= radius {
                    return 0.0;
                }
                let u = 1.0 - inset / radius;
                -radius * (1.0 - (1.0 - u.powf(exponent)).max(0.0).powf(1.0 / exponent))
            })
            .collect();
        self.bed_depth = -self.bed.iter().copied().fold(0.0, f32::min);
    }

    fn update_capacity(&mut self) {
        let (phase0, phase1) = self.phases;
        self.capacity = (0..self.heights.len())
            .map(|i| {
                let x = i as f32 * self.column_width;
                let drift = 0.12 * (x * 0.0105 + phase0).sin() + 0.07 * (x * 0.037 + phase1).sin();
                self.depth * (0.95 + drift)
            })
            .collect();
    }
}

/// How many columns are looked over at once.
const LANES: usize = 8;

/// Whether any of the eight pairs of columns from `i` on is steeper than snow holds.
#[inline(always)]
fn steep(b: &[f32], h: &[f32], i: usize, limit: f32, steepest: f32) -> bool {
    let (b, h) = (&b[i..i + LANES + 1], &h[i..i + LANES + 1]);
    let mut any = false;
    for k in 0..LANES {
        let difference = (b[k] + h[k]) - (b[k + 1] + h[k + 1]);
        let fall = b[k] - b[k + 1];
        any |= (difference > limit + fall.clamp(0.0, steepest) + 0.01) | (difference < -(limit + (-fall).clamp(0.0, steepest)) - 0.01);
    }
    any
}

/// Whether the snow bends anywhere enough to round off, in the eight columns from `i` on.
#[inline(always)]
fn kinked(b: &[f32], h: &[f32], i: usize) -> bool {
    let (b, h) = (&b[i - 1..i + LANES + 2], &h[i - 1..i + LANES + 2]);
    let mut any = false;
    for k in 0..LANES {
        let (s0, s1, s2, s3) = (b[k] + h[k], b[k + 1] + h[k + 1], b[k + 2] + h[k + 2], b[k + 3] + h[k + 3]);
        any |= ((s1 - s2) - 0.5 * ((s0 - s1) + (s2 - s3))).abs() > 0.02;
    }
    any
}

/// Moves snow between columns, packed snow and leaves in proportion.
fn shift(h: &mut [f32], p: &mut [f32], l: &mut [f32], q: &mut [f32], amount: f32, from: usize, to: usize) {
    let share = if h[from] > 0.0 { p[from].min(amount * p[from] / h[from]) } else { 0.0 };
    let part = if h[from] > 0.0 { (amount / h[from]).min(1.0) } else { 0.0 };
    h[from] -= amount;
    h[to] += amount;
    p[from] -= share;
    p[to] += share;
    let (leaf, petal) = (l[from] * part, q[from] * part);
    l[from] -= leaf;
    l[to] += leaf;
    q[from] -= petal;
    q[to] += petal;
}

/// Spilled off an end, a column's leaves go with its snow.
fn spill(h: &mut [f32], p: &mut [f32], l: &mut [f32], q: &mut [f32], amount: f32, from: usize) {
    let part = if h[from] > 0.0 { (amount / h[from]).min(1.0) } else { 0.0 };
    h[from] -= amount;
    p[from] = p[from].min(h[from]);
    l[from] *= 1.0 - part;
    q[from] *= 1.0 - part;
}
