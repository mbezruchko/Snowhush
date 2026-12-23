//! Draws the snow with OpenGL ES 3 through EGL, the same passes as the Windows renderer: Halloween's pumpkins, the
//! piles, read from a height texture, the ghosts' signs, then every flake, grain, puff and ghost as an instanced quad,
//! and rain's drops on the glass, added up into a field first and drawn from it as glass.

use std::cell::Cell;
use std::ffi::c_void;
use std::mem::size_of;

use glow::HasContext;
use khronos_egl as egl;
use wayland_client::Proxy;
use wayland_client::protocol::wl_surface::WlSurface;
use wayland_egl::WlEglSurface;

use snowhush_core::geometry::V2;
use snowhush_core::grain;
use snowhush_core::halloween::{self, PUMPKIN_ASPECT, PUMPKIN_CANDLE, SIGN_CAPTIONS};
use snowhush_core::simulation::{BOUGH_SEGMENTS, COLUMN_WIDTH, PumpkinSprite, SnowSimulation, Sprite, TREE_HEIGHT, TreePiece, spark_pieces};

mod picture;

pub use picture::{Lying, Painting};

const SPRITE_VERTEX: &str = include_str!("shaders/sprite.vert");
const SPRITE_FRAGMENT: &str = include_str!("shaders/sprite.frag");
const PILE_VERTEX: &str = include_str!("shaders/pile.vert");
const PILE_FRAGMENT: &str = include_str!("shaders/pile.frag");
const SIGN_VERTEX: &str = include_str!("shaders/sign.vert");
const SIGN_FRAGMENT: &str = include_str!("shaders/sign.frag");
const PUMPKIN_VERTEX: &str = include_str!("shaders/pumpkin.vert");
const PUMPKIN_FRAGMENT: &str = include_str!("shaders/pumpkin.frag");
const FIELD_FRAGMENT: &str = include_str!("shaders/field.frag");
const GLASS_VERTEX: &str = include_str!("shaders/glass.vert");
const GLASS_FRAGMENT: &str = include_str!("shaders/glass.frag");
/// A drop on the glass, as both the sprites and the field draw it, put into each where it is included.
const DROP: &str = include_str!("shaders/drop.glsl");
const LEAVES: &str = include_str!("shaders/leaves.glsl");
const LITTER: &str = include_str!("shaders/litter.glsl");
const CRUMBS: &str = include_str!("shaders/crumbs.glsl");
const TREE: &str = include_str!("shaders/tree.glsl");
const BOUGH_VERTEX: &str = include_str!("shaders/bough.vert");
const BOUGH_FRAGMENT: &str = include_str!("shaders/bough.frag");
const DECOR_VERTEX: &str = include_str!("shaders/decor.vert");
const DECOR_FRAGMENT: &str = include_str!("shaders/decor.frag");
const SPARK_VERTEX: &str = include_str!("shaders/spark.vert");
const SPARK_FRAGMENT: &str = include_str!("shaders/spark.frag");
/// The New Year fir's three bough pictures, drawn once on the Mac, its root at the left and its upper side at the top.
const NEEDLES: [&[u8]; 3] = [
    include_bytes!("../../windows/assets/tree/needles-0.png"),
    include_bytes!("../../windows/assets/tree/needles-1.png"),
    include_bytes!("../../windows/assets/tree/needles-2.png"),
];
/// What the tree's two programs are given.
const TREE_UNIFORMS: [&str; 9] = ["viewSize", "shake", "time", "light", "shadowTint", "bulbCount", "bulbs", "panel", "needles"];
/// A quad over the whole surface, drawn with a blend that leaves what is there at the given opacity.
const FADE_VERTEX: &str = "#version 300 es
void main() {
    gl_Position = vec4(float(gl_VertexID & 1) * 2.0 - 1.0, float(gl_VertexID >> 1) * 2.0 - 1.0, 0.0, 1.0);
}
";
const FADE_FRAGMENT: &str = "#version 300 es
precision mediump float;
out vec4 color;
void main() {
    color = vec4(0.0);
}
";
/// The ghosts' signs, one picture per caption at two pixels per point, the stick's foot at the middle of the bottom edge.
const SIGNS: [&[u8]; SIGN_CAPTIONS.len()] = [
    include_bytes!("../../windows/assets/signs/sign-00.png"),
    include_bytes!("../../windows/assets/signs/sign-01.png"),
    include_bytes!("../../windows/assets/signs/sign-02.png"),
    include_bytes!("../../windows/assets/signs/sign-03.png"),
    include_bytes!("../../windows/assets/signs/sign-04.png"),
    include_bytes!("../../windows/assets/signs/sign-05.png"),
    include_bytes!("../../windows/assets/signs/sign-06.png"),
    include_bytes!("../../windows/assets/signs/sign-07.png"),
    include_bytes!("../../windows/assets/signs/sign-08.png"),
    include_bytes!("../../windows/assets/signs/sign-09.png"),
    include_bytes!("../../windows/assets/signs/sign-10.png"),
    include_bytes!("../../windows/assets/signs/sign-11.png"),
];
/// The jack-o'-lantern's shell and its carved face, apart so the candle flickers in the face alone, at two pixels per
/// unit of a drawing 100 units wide.
const PUMPKIN: [&[u8]; 2] = [include_bytes!("../../windows/assets/lanterns/shell.png"), include_bytes!("../../windows/assets/lanterns/face.png")];
/// How far the cursor's candle reaches, in points.
pub const LANTERN_REACH: f32 = 130.0;
/// The height texture's width; the pile shader wraps its index at the same width.
const ROW: usize = 4096;
const OCCLUDERS: usize = 16;
/// The texture unit the sprites read the wallpaper's air from, out of the way of every other pass's.
const AIR_UNIT: u32 = 5;
/// The texture unit the snow's grain stays bound to.
const SNOW_UNIT: u32 = 6;

/// The light the snow is drawn in.
#[derive(Clone, Copy)]
pub struct Ambient {
    pub light: [f32; 3],
    pub shadow_tint: [f32; 4],
    /// How far into Halloween night it is: moonlit snow, a candle's glow along the drifts' edges and one at the cursor.
    pub night: f32,
    /// Where the cursor's candle is, in the simulation's points.
    pub lantern: V2,
}

struct Program {
    program: glow::Program,
    uniforms: Vec<(String, Option<glow::UniformLocation>)>,
}

impl Program {
    fn location(&self, name: &str) -> Option<&glow::UniformLocation> {
        self.uniforms.iter().find(|(n, _)| n == name).and_then(|(_, location)| location.as_ref())
    }
}

pub struct Gpu {
    egl: egl::DynamicInstance<egl::EGL1_4>,
    display: egl::Display,
    config: egl::Config,
    context: egl::Context,
    gl: glow::Context,
    sprite: Program,
    pile: Program,
    sign: Program,
    pumpkin: Program,
    /// The New Year's fir: its boughs, what hangs on it and lies under it, and the fireworks' sparks.
    bough: Program,
    decor: Program,
    spark: Program,
    fade: Program,
    /// Drops on the glass: their bumps added up into a field, and the glass drawn from it.
    field: Program,
    glass: Program,
    /// Whether the graphics driver can draw into a half-float texture, as the field needs; without, drops on the
    /// glass are drawn as sprites.
    fields_drawable: bool,
    sprite_array: glow::VertexArray,
    sprite_buffer: glow::Buffer,
    /// Holds no attributes: the corners of the piles, the signs and the pumpkins come from the vertex index alone.
    empty_array: glow::VertexArray,
    /// The tree's pieces and the sparks, one `TreePiece` an instance.
    tree_array: glow::VertexArray,
    tree_buffer: glow::Buffer,
    /// The bough pictures, made the first time the tree is drawn.
    needles: Option<glow::Texture>,
    heights: glow::Texture,
    /// Rows the height texture has room for; it is only made again when that changes.
    height_rows: usize,
    sprites: Vec<Sprite>,
    columns: Vec<f32>,
    /// Each caption's sign, made the first time a ghost holds it up, and its size in points.
    signs: Vec<Option<(glow::Texture, [f32; 2])>>,
    /// The pumpkin's shell and face, made the first time one is drawn.
    pumpkin_pictures: [Option<glow::Texture>; 2],
    /// What draws the snow lying in wallpapers, made the first time it is.
    picture: Option<picture::Programs>,
    pub adapter: String,
}

/// One display's drawing surface.
pub struct Surface {
    window: WlEglSurface,
    surface: egl::Surface,
    pub width: i32,
    pub height: i32,
    /// The field its drops on the glass add up into, and the size it was made for, while it has any.
    field: Cell<Option<Field>>,
    /// The wallpaper's air for the flakes falling in its picture, as the simulation last counted it.
    air: Cell<Option<(glow::Texture, u64)>>,
}

/// A field's texture, its framebuffer and the size they were made for.
type Field = (glow::Texture, glow::Framebuffer, (i32, i32));

impl Gpu {
    /// `display` is the Wayland connection's `wl_display`.
    pub fn new(display: *mut c_void) -> Result<Gpu, String> {
        let egl = unsafe { egl::DynamicInstance::<egl::EGL1_4>::load_required() }.map_err(|error| format!("loading EGL: {error}"))?;
        let display = unsafe { egl.get_display(display) }.ok_or("no EGL display")?;
        egl.initialize(display).map_err(|error| format!("EGL initialize: {error}"))?;
        egl.bind_api(egl::OPENGL_ES_API).map_err(|error| format!("EGL bind: {error}"))?;
        let attributes = [
            egl::SURFACE_TYPE,
            egl::WINDOW_BIT,
            egl::RENDERABLE_TYPE,
            egl::OPENGL_ES3_BIT,
            egl::RED_SIZE,
            8,
            egl::GREEN_SIZE,
            8,
            egl::BLUE_SIZE,
            8,
            egl::ALPHA_SIZE,
            8,
            egl::NONE,
        ];
        let config = egl.choose_first_config(display, &attributes).map_err(|error| error.to_string())?.ok_or("no EGL config with alpha")?;
        let context = egl
            .create_context(display, config, None, &[egl::CONTEXT_CLIENT_VERSION, 3, egl::NONE])
            .map_err(|error| format!("EGL context: {error}"))?;
        let unfinished = Unfinished { egl: &egl, display, context };
        egl.make_current(display, None, None, Some(context)).map_err(|error| format!("EGL make current: {error}"))?;
        let gl = unsafe {
            glow::Context::from_loader_function(|name| egl.get_proc_address(name).map_or(std::ptr::null(), |function| function as *const c_void))
        };
        unsafe {
            let adapter = gl.get_parameter_string(glow::RENDERER);
            let included = |source: &str| {
                source
                    .replace("#include \"drop.glsl\"", DROP)
                    .replace("#include \"leaves.glsl\"", LEAVES)
                    .replace("#include \"litter.glsl\"", LITTER)
                    .replace("#include \"crumbs.glsl\"", CRUMBS)
                    .replace("#include \"tree.glsl\"", TREE)
            };
            let sprite = program(
                &gl,
                SPRITE_VERTEX,
                &included(SPRITE_FRAGMENT),
                &[
                    "viewSize",
                    "scale",
                    "time",
                    "light",
                    "shadowTint",
                    "rim",
                    "lantern",
                    "pumpkins",
                    "shake",
                    "panel",
                    "autumn",
                    "blossom",
                    "wilt",
                    "glass",
                    "air",
                    "snow",
                ],
            )?;
            let field = program(
                &gl,
                SPRITE_VERTEX,
                &included(FIELD_FRAGMENT),
                &["viewSize", "scale", "time", "lantern", "pumpkins", "shake", "panel", "field", "air"],
            )?;
            let glass = program(&gl, GLASS_VERTEX, GLASS_FRAGMENT, &["field", "light", "scale"])?;
            let extensions = gl.supported_extensions();
            let fields_drawable = extensions.contains("GL_EXT_color_buffer_float") || extensions.contains("GL_EXT_color_buffer_half_float");
            let pile = program(
                &gl,
                PILE_VERTEX,
                &included(PILE_FRAGMENT),
                &[
                    "viewSize",
                    "scale",
                    "time",
                    "columnWidth",
                    "columnCount",
                    "pileTop",
                    "occluderCount",
                    "origin",
                    "pileBottom",
                    "heightOffset",
                    "light",
                    "shadowTint",
                    "rim",
                    "lantern",
                    "pumpkins",
                    "garland",
                    "garlandColors",
                    "shake",
                    "occluders",
                    "heights",
                    "panel",
                    "wilt",
                    "drift",
                    "behindGlass",
                    "snow",
                ],
            )?;
            let sign = program(
                &gl,
                SIGN_VERTEX,
                SIGN_FRAGMENT,
                &["viewSize", "shake", "anchor", "size", "angle", "time", "ground", "light", "lantern", "pumpkins", "panel", "picture"],
            )?;
            let pumpkin = program(
                &gl,
                PUMPKIN_VERTEX,
                PUMPKIN_FRAGMENT,
                &["viewSize", "shake", "anchor", "size", "wick", "seed", "time", "light", "night", "panel", "shell", "face"],
            )?;

            let fade = program(&gl, FADE_VERTEX, FADE_FRAGMENT, &[])?;
            let bough = program(&gl, BOUGH_VERTEX, &included(BOUGH_FRAGMENT), &TREE_UNIFORMS)?;
            let decor = program(&gl, DECOR_VERTEX, &included(DECOR_FRAGMENT), &TREE_UNIFORMS)?;
            let spark = program(&gl, SPARK_VERTEX, SPARK_FRAGMENT, &["viewSize", "shake", "covers", "coverCount", "panel"])?;

            let sprite_array = gl.create_vertex_array()?;
            let sprite_buffer = gl.create_buffer()?;
            gl.bind_vertex_array(Some(sprite_array));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(sprite_buffer));
            let stride = size_of::<Sprite>() as i32;
            // Position, velocity, size, alpha, soft, tint amount, tint, lump, ghost, pose, mood, leaf, spin, rain, drop,
            // and, together as the attributes run out, petal, nearness and light in the wallpaper's picture: see `Sprite`.
            for (location, components, offset) in [
                (0, 2, 0),
                (1, 2, 8),
                (2, 1, 16),
                (3, 1, 20),
                (4, 1, 24),
                (5, 1, 28),
                (6, 3, 32),
                (7, 1, 44),
                (8, 4, 48),
                (9, 4, 64),
                (10, 2, 80),
                (11, 3, 88),
                (12, 2, 100),
                (13, 2, 108),
                (14, 4, 116),
                (15, 3, 132),
            ] {
                gl.enable_vertex_attrib_array(location);
                gl.vertex_attrib_pointer_f32(location, components, glow::FLOAT, false, stride, offset);
                gl.vertex_attrib_divisor(location, 1);
            }
            let empty_array = gl.create_vertex_array()?;
            let tree_array = gl.create_vertex_array()?;
            let tree_buffer = gl.create_buffer()?;
            gl.bind_vertex_array(Some(tree_array));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(tree_buffer));
            for location in 0..6 {
                gl.enable_vertex_attrib_array(location);
                gl.vertex_attrib_pointer_f32(location, 4, glow::FLOAT, false, size_of::<TreePiece>() as i32, location as i32 * 16);
                gl.vertex_attrib_divisor(location, 1);
            }
            gl.bind_vertex_array(None);

            let heights = gl.create_texture()?;
            gl.bind_texture(glow::TEXTURE_2D, Some(heights));
            for (parameter, value) in [
                (glow::TEXTURE_MIN_FILTER, glow::NEAREST),
                (glow::TEXTURE_MAG_FILTER, glow::NEAREST),
                (glow::TEXTURE_WRAP_S, glow::CLAMP_TO_EDGE),
                (glow::TEXTURE_WRAP_T, glow::CLAMP_TO_EDGE),
            ] {
                gl.tex_parameter_i32(glow::TEXTURE_2D, parameter, value as i32);
            }

            // The snow's grain, which nothing else is ever bound over.
            let (pixels, width, height) = match image::load_from_memory(grain::PICTURE) {
                Ok(picture) => {
                    let picture = picture.to_rgba8();
                    let (width, height) = picture.dimensions();
                    grain::halved(&picture, width as usize, height as usize)
                }
                Err(_) => (grain::AVERAGE.to_vec(), 1, 1),
            };
            gl.active_texture(glow::TEXTURE0 + SNOW_UNIT);
            gl.bind_texture(glow::TEXTURE_2D, Some(gl.create_texture()?));
            for (parameter, value) in [
                (glow::TEXTURE_MIN_FILTER, glow::LINEAR),
                (glow::TEXTURE_MAG_FILTER, glow::LINEAR),
                (glow::TEXTURE_WRAP_S, glow::REPEAT),
                (glow::TEXTURE_WRAP_T, glow::REPEAT),
            ] {
                gl.tex_parameter_i32(glow::TEXTURE_2D, parameter, value as i32);
            }
            let data = glow::PixelUnpackData::Slice(Some(&pixels));
            gl.tex_image_2d(glow::TEXTURE_2D, 0, glow::RGBA8 as i32, width as i32, height as i32, 0, glow::RGBA, glow::UNSIGNED_BYTE, data);
            gl.active_texture(glow::TEXTURE0);

            std::mem::forget(unfinished);
            Ok(Gpu {
                egl,
                display,
                config,
                context,
                gl,
                sprite,
                pile,
                sign,
                pumpkin,
                bough,
                decor,
                spark,
                fade,
                field,
                glass,
                fields_drawable,
                sprite_array,
                sprite_buffer,
                empty_array,
                tree_array,
                tree_buffer,
                needles: None,
                heights,
                height_rows: 0,
                sprites: Vec::new(),
                columns: Vec::new(),
                signs: vec![None; SIGNS.len()],
                pumpkin_pictures: [None; 2],
                picture: None,
                adapter,
            })
        }
    }

    pub fn surface(&self, surface: &WlSurface, width: i32, height: i32) -> Result<Surface, String> {
        let window = WlEglSurface::new(surface.id(), width.max(1), height.max(1)).map_err(|error| error.to_string())?;
        let surface = unsafe { self.egl.create_window_surface(self.display, self.config, window.ptr() as egl::NativeWindowType, None) }
            .map_err(|error| format!("EGL surface: {error}"))?;
        self.egl.make_current(self.display, Some(surface), Some(surface), Some(self.context)).map_err(|error| error.to_string())?;
        // Frames are paced by the snow loop; a swap must never wait on a display that is off.
        let _ = self.egl.swap_interval(self.display, 0);
        Ok(Surface { window, surface, width, height, field: Cell::new(None), air: Cell::new(None) })
    }

    pub fn resize(&self, surface: &mut Surface, width: i32, height: i32) {
        surface.window.resize(width.max(1), height.max(1), 0, 0);
        surface.width = width;
        surface.height = height;
    }

    pub fn release(&self, surface: Surface) {
        let _ = self.egl.make_current(self.display, None, None, Some(self.context));
        if let Some((texture, framebuffer, _)) = surface.field.take() {
            unsafe {
                self.gl.delete_framebuffer(framebuffer);
                self.gl.delete_texture(texture);
            }
        }
        if let Some((texture, _)) = surface.air.take() {
            unsafe { self.gl.delete_texture(texture) };
        }
        let _ = self.egl.destroy_surface(self.display, surface.surface);
    }

    /// Shows nothing on the surface, as when its display is covered.
    pub fn clear(&self, surface: &Surface) -> Result<(), String> {
        self.egl.make_current(self.display, Some(surface.surface), Some(surface.surface), Some(self.context)).map_err(|error| error.to_string())?;
        unsafe {
            self.gl.clear_color(0.0, 0.0, 0.0, 0.0);
            self.gl.clear(glow::COLOR_BUFFER_BIT);
        }
        self.egl.swap_buffers(self.display, surface.surface).map_err(|error| error.to_string())
    }

    /// Fireworks' sparks, or the sparklers', hidden behind the `covers` and the `panel`.
    fn draw_sparks(&self, pieces: &[TreePiece], covers: &[f32], view: [f32; 2], shake: [f32; 2], panel: [f32; 4]) {
        if pieces.is_empty() {
            return;
        }
        let gl = &self.gl;
        let spark = &self.spark;
        unsafe {
            gl.use_program(Some(spark.program));
            gl.bind_vertex_array(Some(self.tree_array));
            gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.tree_buffer));
            gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, bytes(pieces), glow::STREAM_DRAW);
            gl.uniform_2_f32_slice(spark.location("viewSize"), &view);
            gl.uniform_2_f32_slice(spark.location("shake"), &shake);
            gl.uniform_4_f32_slice(spark.location("panel"), &panel);
            gl.uniform_1_i32(spark.location("coverCount"), (covers.len() / 4) as i32);
            if !covers.is_empty() {
                gl.uniform_4_f32_slice(spark.location("covers"), covers);
            }
            gl.draw_arrays_instanced(glow::TRIANGLE_STRIP, 0, 4, pieces.len() as i32);
        }
    }

    /// `panel` is a rectangle the panel stands in front of, left, bottom, right, top in the simulation's
    /// coordinates: nothing of the snow shows inside it.
    pub fn draw(
        &mut self,
        surface: &Surface,
        simulation: &SnowSimulation,
        ambient: Ambient,
        panel: Option<[f32; 4]>,
        time: f32,
        opacity: f32,
    ) -> Result<(), String> {
        self.egl.make_current(self.display, Some(surface.surface), Some(surface.surface), Some(self.context)).map_err(|error| error.to_string())?;
        let sprite_count = simulation.sprite_count();
        self.sprites.resize(sprite_count, Sprite::default());
        let sprites = simulation.write_sprites(&mut self.sprites);
        let columns = simulation.column_count();
        let rows = columns.div_ceil(ROW).max(1);
        self.columns.resize(rows * ROW, 0.0);
        let piles = simulation.write_layers(&mut self.columns[..columns]);
        let signs = simulation.signs();
        for sign in &signs {
            self.load_sign(sign.caption);
        }
        let pumpkins = simulation.pumpkins();
        if !pumpkins.is_empty() {
            self.load_pumpkin();
        }
        let tree = simulation.tree().filter(|tree| tree.base.y > -TREE_HEIGHT - 30.0);
        if tree.is_some() {
            self.load_needles();
        }
        let lights = simulation.tree_lights();
        let garland: Vec<f32> = lights.iter().flat_map(|(light, _)| *light).collect();
        let garland_colors: Vec<f32> = lights.iter().flat_map(|(_, color)| [color[0], color[1], color[2], 0.0]).collect();

        let gl = &self.gl;
        let view = [simulation.width(), simulation.height()];
        let (light, shadow_tint) = halloween::moonlit(ambient.light, ambient.shadow_tint, ambient.night);
        let light = [light[0], light[1], light[2], 1.0];
        let rim = [1.0, 0.56, 0.2, 0.3 * ambient.night];
        let lantern = [ambient.lantern.x, ambient.lantern.y, LANTERN_REACH, ambient.night];
        // The pumpkins' candles light the snow as the cursor's does, a little even by day; a missing one is dark.
        let mut candles = [[0.0; 4]; 3];
        for (candle, pumpkin) in candles.iter_mut().zip(&pumpkins) {
            let wick = wick(pumpkin);
            *candle = [wick.x, wick.y, pumpkin.width * 1.6, 0.4 + 0.6 * ambient.night];
        }
        let candles = candles.as_flattened();
        let shake = simulation.shake();
        let shake = [shake.x, shake.y];
        // An empty rectangle hides nothing.
        let panel = panel.unwrap_or([0.0; 4]);
        let autumn = if simulation.leafy() { 1.0 } else { 0.0 };
        let blossom = if simulation.blossom() { 1.0 } else { 0.0 };
        let wilt = if simulation.wilts() { 1.0 } else { 0.0 };
        unsafe {
            gl.viewport(0, 0, surface.width, surface.height);
            gl.clear_color(0.0, 0.0, 0.0, 0.0);
            gl.clear(glow::COLOR_BUFFER_BIT);
            gl.enable(glow::BLEND);
            gl.blend_func_separate(glow::ONE, glow::ONE_MINUS_SRC_ALPHA, glow::ONE, glow::ONE_MINUS_SRC_ALPHA);

            // The fireworks, far off in the sky behind the tree and the snow, and behind the windows.
            if let Some(fireworks) = simulation.fireworks() {
                let covers: Vec<f32> = simulation.covers.iter().take(32).flatten().copied().collect();
                self.draw_sparks(&spark_pieces(&fireworks.sparks, time), &covers, view, shake, panel);
            }
            // The New Year's fir under the snow, the drift round its foot covering the presents' bottoms: the bulbs
            // behind it, its boughs back to front, then what hangs on it and lies under it.
            if let Some(tree) = tree
                && let Some(needles) = self.needles
            {
                let drawing = tree.drawing();
                let bulbs: Vec<f32> = drawing.bulbs.iter().flat_map(|bulb| bulb.place.into_iter().chain(bulb.color)).collect();
                // Standing on a panel, its lowest boughs, which reach under its foot, would hang over the panel.
                if tree.floor > 0.0 {
                    let bottom = (tree.floor * surface.height as f32 / view[1].max(1.0)).round() as i32;
                    gl.enable(glow::SCISSOR_TEST);
                    gl.scissor(0, bottom, surface.width, surface.height - bottom);
                }
                gl.active_texture(glow::TEXTURE0);
                gl.bind_texture(glow::TEXTURE_2D_ARRAY, Some(needles));
                gl.bind_vertex_array(Some(self.tree_array));
                gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.tree_buffer));
                for (program, pieces, vertices) in [
                    (&self.decor, &drawing.back, 4),
                    (&self.bough, &drawing.boughs, (BOUGH_SEGMENTS as i32 + 1) * 2),
                    (&self.decor, &drawing.decor, 4),
                ] {
                    if pieces.is_empty() {
                        continue;
                    }
                    gl.use_program(Some(program.program));
                    gl.uniform_2_f32_slice(program.location("viewSize"), &view);
                    gl.uniform_2_f32_slice(program.location("shake"), &shake);
                    gl.uniform_1_f32(program.location("time"), time);
                    gl.uniform_4_f32_slice(program.location("light"), &light);
                    gl.uniform_4_f32_slice(program.location("shadowTint"), &shadow_tint);
                    gl.uniform_4_f32_slice(program.location("panel"), &panel);
                    gl.uniform_1_i32(program.location("bulbCount"), drawing.bulbs.len().min(46) as i32);
                    if !bulbs.is_empty() {
                        gl.uniform_4_f32_slice(program.location("bulbs"), &bulbs[..bulbs.len().min(46 * 8)]);
                    }
                    gl.uniform_1_i32(program.location("needles"), 0);
                    gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, bytes(pieces), glow::STREAM_DRAW);
                    gl.draw_arrays_instanced(glow::TRIANGLE_STRIP, 0, vertices, pieces.len() as i32);
                }
                gl.bind_texture(glow::TEXTURE_2D_ARRAY, None);
                gl.disable(glow::SCISSOR_TEST);
            }
            // The sparklers in the hands, in front of the tree as the hands are, and of the windows as it is.
            if let Some(fireworks) = simulation.fireworks() {
                self.draw_sparks(&spark_pieces(&fireworks.held, time), &[], view, shake, panel);
            }

            // The pumpkins go down before the snow, so the drift they sit in covers their bottoms.
            if !pumpkins.is_empty()
                && let [Some(shell), Some(face)] = self.pumpkin_pictures
            {
                let pumpkin = &self.pumpkin;
                gl.use_program(Some(pumpkin.program));
                gl.bind_vertex_array(Some(self.empty_array));
                gl.active_texture(glow::TEXTURE1);
                gl.bind_texture(glow::TEXTURE_2D, Some(face));
                gl.active_texture(glow::TEXTURE0);
                gl.bind_texture(glow::TEXTURE_2D, Some(shell));
                gl.uniform_2_f32_slice(pumpkin.location("viewSize"), &view);
                gl.uniform_2_f32_slice(pumpkin.location("shake"), &shake);
                gl.uniform_1_f32(pumpkin.location("time"), time);
                gl.uniform_4_f32_slice(pumpkin.location("light"), &light);
                gl.uniform_1_f32(pumpkin.location("night"), ambient.night);
                gl.uniform_4_f32_slice(pumpkin.location("panel"), &panel);
                gl.uniform_1_i32(pumpkin.location("shell"), 0);
                gl.uniform_1_i32(pumpkin.location("face"), 1);
                for sitting in &pumpkins {
                    let wick = wick(sitting);
                    gl.uniform_2_f32(pumpkin.location("anchor"), sitting.anchor.x, sitting.anchor.y);
                    gl.uniform_2_f32(pumpkin.location("size"), sitting.width, sitting.width * PUMPKIN_ASPECT);
                    gl.uniform_2_f32(pumpkin.location("wick"), wick.x, wick.y);
                    gl.uniform_1_f32(pumpkin.location("seed"), sitting.seed);
                    gl.draw_arrays(glow::TRIANGLE_STRIP, 0, 4);
                }
            }
            if !piles.is_empty() {
                gl.active_texture(glow::TEXTURE0);
                gl.bind_texture(glow::TEXTURE_2D, Some(self.heights));
                let data = glow::PixelUnpackData::Slice(Some(bytes(&self.columns)));
                if rows == self.height_rows {
                    gl.tex_sub_image_2d(glow::TEXTURE_2D, 0, 0, 0, ROW as i32, rows as i32, glow::RED, glow::FLOAT, data);
                } else {
                    gl.tex_image_2d(glow::TEXTURE_2D, 0, glow::R32F as i32, ROW as i32, rows as i32, 0, glow::RED, glow::FLOAT, data);
                    self.height_rows = rows;
                }
                let pile = &self.pile;
                gl.use_program(Some(pile.program));
                gl.bind_vertex_array(Some(self.empty_array));
                gl.uniform_2_f32_slice(pile.location("viewSize"), &view);
                gl.uniform_1_f32(pile.location("scale"), 1.0);
                gl.uniform_1_f32(pile.location("time"), time);
                gl.uniform_1_f32(pile.location("columnWidth"), COLUMN_WIDTH);
                gl.uniform_4_f32_slice(pile.location("light"), &light);
                gl.uniform_4_f32_slice(pile.location("shadowTint"), &shadow_tint);
                gl.uniform_4_f32_slice(pile.location("rim"), &rim);
                gl.uniform_4_f32_slice(pile.location("lantern"), &lantern);
                gl.uniform_4_f32_slice(pile.location("pumpkins"), candles);
                gl.uniform_4_f32_slice(pile.location("garland"), &garland);
                gl.uniform_4_f32_slice(pile.location("garlandColors"), &garland_colors);
                gl.uniform_2_f32_slice(pile.location("shake"), &shake);
                gl.uniform_1_i32(pile.location("heights"), 0);
                gl.uniform_1_i32(pile.location("snow"), SNOW_UNIT as i32);
                gl.uniform_4_f32_slice(pile.location("panel"), &panel);
                gl.uniform_1_f32(pile.location("wilt"), wilt);
                for layer in &piles {
                    let count = layer.occluders.len().min(OCCLUDERS);
                    let occluders: Vec<f32> = layer.occluders[..count].iter().flatten().copied().collect();
                    gl.uniform_1_i32(pile.location("columnCount"), layer.count as i32);
                    gl.uniform_1_f32(pile.location("pileTop"), layer.top + grain::REACH);
                    gl.uniform_1_f32(pile.location("pileBottom"), layer.bottom);
                    gl.uniform_2_f32(pile.location("origin"), layer.origin.x, layer.origin.y);
                    gl.uniform_1_f32(pile.location("drift"), layer.drift);
                    gl.uniform_1_f32(pile.location("behindGlass"), if layer.behind_glass { 1.0 } else { 0.0 });
                    gl.uniform_1_i32(pile.location("heightOffset"), layer.offset as i32);
                    gl.uniform_1_i32(pile.location("occluderCount"), count as i32);
                    if count > 0 {
                        gl.uniform_4_f32_slice(pile.location("occluders"), &occluders);
                    }
                    gl.draw_arrays(glow::TRIANGLE_STRIP, 0, 4);
                }
            }
            if !signs.is_empty() {
                let sign = &self.sign;
                gl.use_program(Some(sign.program));
                gl.bind_vertex_array(Some(self.empty_array));
                gl.active_texture(glow::TEXTURE0);
                gl.uniform_2_f32_slice(sign.location("viewSize"), &view);
                gl.uniform_2_f32_slice(sign.location("shake"), &shake);
                gl.uniform_1_f32(sign.location("time"), time);
                gl.uniform_4_f32_slice(sign.location("light"), &light);
                gl.uniform_4_f32_slice(sign.location("lantern"), &lantern);
                gl.uniform_4_f32_slice(sign.location("pumpkins"), candles);
                gl.uniform_4_f32_slice(sign.location("panel"), &panel);
                gl.uniform_1_i32(sign.location("picture"), 0);
                for held in &signs {
                    let Some(&Some((texture, size))) = self.signs.get(held.caption) else { continue };
                    gl.bind_texture(glow::TEXTURE_2D, Some(texture));
                    gl.uniform_2_f32(sign.location("anchor"), held.anchor.x, held.anchor.y);
                    gl.uniform_2_f32_slice(sign.location("size"), &size);
                    gl.uniform_1_f32(sign.location("angle"), held.angle);
                    gl.uniform_1_f32(sign.location("ground"), held.ground);
                    gl.draw_arrays(glow::TRIANGLE_STRIP, 0, 4);
                }
            }
            let size = (surface.width.max(1), surface.height.max(1));
            let glass = sprites > 0 && self.fields_drawable && simulation.has_glass_drops();
            if let Some((texture, framebuffer, made)) = surface.field.get()
                && (!glass || made != size)
            {
                surface.field.set(None);
                gl.delete_framebuffer(framebuffer);
                gl.delete_texture(texture);
            }
            if glass && surface.field.get().is_none() {
                let texture = gl.create_texture()?;
                gl.bind_texture(glow::TEXTURE_2D, Some(texture));
                for (parameter, value) in [
                    (glow::TEXTURE_MIN_FILTER, glow::NEAREST),
                    (glow::TEXTURE_MAG_FILTER, glow::NEAREST),
                    (glow::TEXTURE_WRAP_S, glow::CLAMP_TO_EDGE),
                    (glow::TEXTURE_WRAP_T, glow::CLAMP_TO_EDGE),
                ] {
                    gl.tex_parameter_i32(glow::TEXTURE_2D, parameter, value as i32);
                }
                gl.tex_image_2d(
                    glow::TEXTURE_2D,
                    0,
                    glow::RG16F as i32,
                    size.0,
                    size.1,
                    0,
                    glow::RG,
                    glow::HALF_FLOAT,
                    glow::PixelUnpackData::Slice(None),
                );
                let framebuffer = gl.create_framebuffer()?;
                gl.bind_framebuffer(glow::FRAMEBUFFER, Some(framebuffer));
                gl.framebuffer_texture_2d(glow::FRAMEBUFFER, glow::COLOR_ATTACHMENT0, glow::TEXTURE_2D, Some(texture), 0);
                gl.bind_framebuffer(glow::FRAMEBUFFER, None);
                surface.field.set(Some((texture, framebuffer, size)));
            }
            if sprites > 0 {
                Self::bind_air(gl, surface, simulation);
                gl.bind_vertex_array(Some(self.sprite_array));
                gl.bind_buffer(glow::ARRAY_BUFFER, Some(self.sprite_buffer));
                gl.buffer_data_u8_slice(glow::ARRAY_BUFFER, bytes(&self.sprites[..sprites]), glow::STREAM_DRAW);
                // Drops on the glass first add up into their field.
                let field = if glass { surface.field.get() } else { None };
                let drops = if field.is_some() { drop_bounds(&self.sprites[..sprites], shake, view, size) } else { [0.0; 4] };
                if let Some((_, framebuffer, _)) = field {
                    let program = &self.field;
                    gl.bind_framebuffer(glow::FRAMEBUFFER, Some(framebuffer));
                    // The glass shows at most 2 pixels below the drops and reads the field at most 2 pixels around
                    // where it is drawn: drawn within 4 pixels of them, it reads only what is cleared within 8.
                    gl.enable(glow::SCISSOR_TEST);
                    scissor(gl, drops, 8.0, size);
                    gl.clear(glow::COLOR_BUFFER_BIT);
                    gl.blend_func(glow::ONE, glow::ONE);
                    gl.use_program(Some(program.program));
                    gl.uniform_2_f32_slice(program.location("viewSize"), &view);
                    gl.uniform_1_f32(program.location("scale"), 1.0);
                    gl.uniform_1_f32(program.location("time"), time);
                    gl.uniform_4_f32_slice(program.location("lantern"), &lantern);
                    gl.uniform_4_f32_slice(program.location("pumpkins"), candles);
                    gl.uniform_2_f32_slice(program.location("shake"), &shake);
                    gl.uniform_4_f32_slice(program.location("panel"), &panel);
                    gl.uniform_1_f32(program.location("field"), 1.0);
                    gl.uniform_1_i32(program.location("air"), AIR_UNIT as i32);
                    gl.draw_arrays_instanced(glow::TRIANGLE_STRIP, 0, 4, sprites as i32);
                    gl.disable(glow::SCISSOR_TEST);
                    gl.bind_framebuffer(glow::FRAMEBUFFER, None);
                    gl.blend_func_separate(glow::ONE, glow::ONE_MINUS_SRC_ALPHA, glow::ONE, glow::ONE_MINUS_SRC_ALPHA);
                }
                let sprite = &self.sprite;
                gl.use_program(Some(sprite.program));
                gl.uniform_1_f32(sprite.location("glass"), if field.is_some() { 1.0 } else { 0.0 });
                gl.uniform_2_f32_slice(sprite.location("viewSize"), &view);
                gl.uniform_1_f32(sprite.location("scale"), 1.0);
                gl.uniform_1_f32(sprite.location("time"), time);
                gl.uniform_4_f32_slice(sprite.location("light"), &light);
                gl.uniform_4_f32_slice(sprite.location("shadowTint"), &shadow_tint);
                gl.uniform_4_f32_slice(sprite.location("rim"), &rim);
                gl.uniform_4_f32_slice(sprite.location("lantern"), &lantern);
                gl.uniform_4_f32_slice(sprite.location("pumpkins"), candles);
                gl.uniform_2_f32_slice(sprite.location("shake"), &shake);
                gl.uniform_4_f32_slice(sprite.location("panel"), &panel);
                gl.uniform_1_f32(sprite.location("autumn"), autumn);
                gl.uniform_1_f32(sprite.location("blossom"), blossom);
                gl.uniform_1_f32(sprite.location("wilt"), wilt);
                gl.uniform_1_i32(sprite.location("air"), AIR_UNIT as i32);
                gl.uniform_1_i32(sprite.location("snow"), SNOW_UNIT as i32);
                gl.draw_arrays_instanced(glow::TRIANGLE_STRIP, 0, 4, sprites as i32);
                if let Some((texture, _, _)) = field {
                    let program = &self.glass;
                    gl.bind_vertex_array(Some(self.empty_array));
                    gl.use_program(Some(program.program));
                    gl.active_texture(glow::TEXTURE0);
                    gl.bind_texture(glow::TEXTURE_2D, Some(texture));
                    gl.uniform_1_i32(program.location("field"), 0);
                    gl.uniform_4_f32_slice(program.location("light"), &light);
                    gl.uniform_1_f32(program.location("scale"), 1.0);
                    gl.enable(glow::SCISSOR_TEST);
                    scissor(gl, drops, 4.0, size);
                    gl.draw_arrays(glow::TRIANGLES, 0, 3);
                    gl.disable(glow::SCISSOR_TEST);
                }
            }
            // Fading under a full-screen app or back: the snow as drawn, all of it at once, so where flakes cross a
            // drift it fades as one.
            if opacity < 1.0 {
                gl.bind_vertex_array(Some(self.empty_array));
                gl.use_program(Some(self.fade.program));
                gl.blend_color(0.0, 0.0, 0.0, opacity);
                gl.blend_func_separate(glow::ZERO, glow::CONSTANT_ALPHA, glow::ZERO, glow::CONSTANT_ALPHA);
                gl.draw_arrays(glow::TRIANGLE_STRIP, 0, 4);
            }
            gl.bind_vertex_array(None);
        }
        self.egl.swap_buffers(self.display, surface.surface).map_err(|error| error.to_string())
    }

    /// Makes a caption's sign the first time a ghost holds it up.
    /// The wallpaper's air for the flakes falling in its picture on the surface's texture unit for it, made again only when
    /// the picture changes; one clear cell while there is none.
    unsafe fn bind_air(gl: &glow::Context, surface: &Surface, simulation: &SnowSimulation) {
        let (cells, size, version) = simulation.picture_air();
        unsafe {
            gl.active_texture(glow::TEXTURE0 + AIR_UNIT);
            let texture = match surface.air.get() {
                Some((texture, seen)) if seen == version => texture,
                held => {
                    let Some(texture) = held.map(|(texture, _)| texture).or_else(|| gl.create_texture().ok()) else { return };
                    gl.bind_texture(glow::TEXTURE_2D, Some(texture));
                    gl.pixel_store_i32(glow::UNPACK_ALIGNMENT, 1);
                    let (pixels, width, height) = if size.0 > 0 { (cells, size.0, size.1) } else { (&[255u8, 255, 255, 0][..], 1, 1) };
                    let data = glow::PixelUnpackData::Slice(Some(pixels));
                    gl.tex_image_2d(glow::TEXTURE_2D, 0, glow::RGBA8 as i32, width as i32, height as i32, 0, glow::RGBA, glow::UNSIGNED_BYTE, data);
                    for (parameter, value) in [
                        (glow::TEXTURE_MIN_FILTER, glow::LINEAR),
                        (glow::TEXTURE_MAG_FILTER, glow::LINEAR),
                        (glow::TEXTURE_WRAP_S, glow::CLAMP_TO_EDGE),
                        (glow::TEXTURE_WRAP_T, glow::CLAMP_TO_EDGE),
                    ] {
                        gl.tex_parameter_i32(glow::TEXTURE_2D, parameter, value as i32);
                    }
                    surface.air.set(Some((texture, version)));
                    texture
                }
            };
            gl.bind_texture(glow::TEXTURE_2D, Some(texture));
            gl.active_texture(glow::TEXTURE0);
        }
    }

    fn load_sign(&mut self, caption: usize) {
        if self.signs.get(caption).is_none_or(Option::is_some) {
            return;
        }
        let Some((texture, [width, height])) = self.picture(SIGNS[caption], false) else { return };
        self.signs[caption] = Some((texture, [width as f32 / 2.0, height as f32 / 2.0]));
    }

    /// Makes the pumpkin's pictures the first time one is drawn. They are mipmapped: the pumpkins are shown at a
    /// fraction of their size, and would shimmer otherwise.
    fn load_pumpkin(&mut self) {
        for (part, png) in PUMPKIN.iter().enumerate() {
            if self.pumpkin_pictures[part].is_none() {
                self.pumpkin_pictures[part] = self.picture(png, true).map(|(texture, _)| texture);
            }
        }
    }

    /// The fir's bough pictures as one array texture the first time the tree is drawn, mipmapped: the boughs are shown
    /// at a fraction of their size, and would shimmer otherwise.
    fn load_needles(&mut self) {
        if self.needles.is_some() {
            return;
        }
        let mut pixels = Vec::new();
        let mut size = (0, 0);
        for png in NEEDLES {
            let Ok(picture) = image::load_from_memory(png) else { return };
            let picture = picture.to_rgba8();
            size = picture.dimensions();
            let mut layer = picture.into_raw();
            for pixel in layer.chunks_exact_mut(4) {
                let alpha = pixel[3] as u32;
                for channel in &mut pixel[..3] {
                    *channel = ((*channel as u32 * alpha + 127) / 255) as u8;
                }
            }
            pixels.extend(layer);
        }
        let gl = &self.gl;
        unsafe {
            let Ok(texture) = gl.create_texture() else { return };
            gl.active_texture(glow::TEXTURE0);
            gl.bind_texture(glow::TEXTURE_2D_ARRAY, Some(texture));
            for (parameter, value) in [
                (glow::TEXTURE_MIN_FILTER, glow::LINEAR_MIPMAP_LINEAR),
                (glow::TEXTURE_MAG_FILTER, glow::LINEAR),
                (glow::TEXTURE_WRAP_S, glow::CLAMP_TO_EDGE),
                (glow::TEXTURE_WRAP_T, glow::CLAMP_TO_EDGE),
            ] {
                gl.tex_parameter_i32(glow::TEXTURE_2D_ARRAY, parameter, value as i32);
            }
            gl.tex_image_3d(
                glow::TEXTURE_2D_ARRAY,
                0,
                glow::RGBA8 as i32,
                size.0 as i32,
                size.1 as i32,
                NEEDLES.len() as i32,
                0,
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelUnpackData::Slice(Some(&pixels)),
            );
            gl.generate_mipmap(glow::TEXTURE_2D_ARRAY);
            gl.bind_texture(glow::TEXTURE_2D_ARRAY, None);
            self.needles = Some(texture);
        }
    }

    /// A PNG as a texture, with its colours premultiplied as the blending wants, and its size in pixels.
    fn picture(&self, png: &[u8], mipmapped: bool) -> Option<(glow::Texture, [u32; 2])> {
        let picture = image::load_from_memory(png).ok()?.to_rgba8();
        let (width, height) = picture.dimensions();
        let mut pixels = picture.into_raw();
        for pixel in pixels.chunks_exact_mut(4) {
            let alpha = pixel[3] as u32;
            for channel in &mut pixel[..3] {
                *channel = ((*channel as u32 * alpha + 127) / 255) as u8;
            }
        }
        let gl = &self.gl;
        unsafe {
            let texture = gl.create_texture().ok()?;
            gl.active_texture(glow::TEXTURE0);
            gl.bind_texture(glow::TEXTURE_2D, Some(texture));
            for (parameter, value) in [
                (glow::TEXTURE_MIN_FILTER, if mipmapped { glow::LINEAR_MIPMAP_LINEAR } else { glow::LINEAR }),
                (glow::TEXTURE_MAG_FILTER, glow::LINEAR),
                (glow::TEXTURE_WRAP_S, glow::CLAMP_TO_EDGE),
                (glow::TEXTURE_WRAP_T, glow::CLAMP_TO_EDGE),
            ] {
                gl.tex_parameter_i32(glow::TEXTURE_2D, parameter, value as i32);
            }
            gl.tex_image_2d(
                glow::TEXTURE_2D,
                0,
                glow::RGBA8 as i32,
                width as i32,
                height as i32,
                0,
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelUnpackData::Slice(Some(&pixels)),
            );
            if mipmapped {
                gl.generate_mipmap(glow::TEXTURE_2D);
            }
            Some((texture, [width, height]))
        }
    }
}

impl Drop for Gpu {
    /// Surfaces made on this Gpu must have been released already. The display is left initialized: a Gpu made again
    /// after the context was lost shares it.
    fn drop(&mut self) {
        if self.egl.make_current(self.display, None, None, Some(self.context)).is_ok() {
            let gl = &self.gl;
            unsafe {
                for program in
                    [&self.sprite, &self.pile, &self.sign, &self.pumpkin, &self.bough, &self.decor, &self.spark, &self.fade, &self.field, &self.glass]
                {
                    gl.delete_program(program.program);
                }
                gl.delete_vertex_array(self.sprite_array);
                gl.delete_vertex_array(self.empty_array);
                gl.delete_vertex_array(self.tree_array);
                gl.delete_buffer(self.sprite_buffer);
                gl.delete_buffer(self.tree_buffer);
                if let Some(needles) = self.needles {
                    gl.delete_texture(needles);
                }
                gl.delete_texture(self.heights);
                for texture in self.signs.iter().flatten().map(|(texture, _)| *texture).chain(self.pumpkin_pictures.iter().flatten().copied()) {
                    gl.delete_texture(texture);
                }
            }
        }
        let _ = self.egl.make_current(self.display, None, None, None);
        let _ = self.egl.destroy_context(self.display, self.context);
    }
}

/// A context whose Gpu failed to be made; destroying it frees the GL objects made on it so far.
struct Unfinished<'a> {
    egl: &'a egl::DynamicInstance<egl::EGL1_4>,
    display: egl::Display,
    context: egl::Context,
}

impl Drop for Unfinished<'_> {
    fn drop(&mut self) {
        let _ = self.egl.make_current(self.display, None, None, None);
        let _ = self.egl.destroy_context(self.display, self.context);
    }
}

/// Where a pumpkin's candle burns, in the simulation's points.
fn wick(pumpkin: &PumpkinSprite) -> V2 {
    let [across, up] = PUMPKIN_CANDLE;
    pumpkin.anchor + V2::new((across - 0.5) * pumpkin.width, up * pumpkin.width * PUMPKIN_ASPECT)
}

/// Where the running drops and beads add to their field, in the surface's pixels, left, bottom, right, top: each
/// reaches as far as the sprite shader draws it.
fn drop_bounds(sprites: &[Sprite], shake: [f32; 2], view: [f32; 2], size: (i32, i32)) -> [f32; 4] {
    let mut bounds = [f32::MAX, f32::MAX, f32::MIN, f32::MIN];
    for sprite in sprites.iter().filter(|sprite| sprite.rain[0] > 1.5 && sprite.rain[0] < 2.5) {
        let speed = sprite.velocity.length();
        let reach = sprite.size.max(1.5) * 1.1 + (speed * 0.08).min(sprite.size * 0.9) + speed * 0.024 + 1.0;
        let (x, y) = (sprite.position.x + shake[0], sprite.position.y + shake[1]);
        bounds = [bounds[0].min(x - reach), bounds[1].min(y - reach), bounds[2].max(x + reach), bounds[3].max(y + reach)];
    }
    let (across, up) = (size.0 as f32 / view[0], size.1 as f32 / view[1]);
    [bounds[0] * across, bounds[1] * up, bounds[2] * across, bounds[3] * up]
}

/// Draws only within `bounds` and `margin` pixels around them; nothing at all when they are empty.
unsafe fn scissor(gl: &glow::Context, bounds: [f32; 4], margin: f32, size: (i32, i32)) {
    let (width, height) = (size.0 as f32, size.1 as f32);
    let left = (bounds[0] - margin).floor().clamp(0.0, width) as i32;
    let bottom = (bounds[1] - margin).floor().clamp(0.0, height) as i32;
    let right = (bounds[2] + margin).ceil().clamp(0.0, width) as i32;
    let top = (bounds[3] + margin).ceil().clamp(0.0, height) as i32;
    unsafe { gl.scissor(left, bottom, (right - left).max(0), (top - bottom).max(0)) };
}

/// Plain numbers as the bytes OpenGL takes.
fn bytes<T: Copy>(values: &[T]) -> &[u8] {
    unsafe { std::slice::from_raw_parts(values.as_ptr().cast::<u8>(), std::mem::size_of_val(values)) }
}

unsafe fn program(gl: &glow::Context, vertex: &str, fragment: &str, uniforms: &[&str]) -> Result<Program, String> {
    unsafe {
        let program = gl.create_program()?;
        let mut shaders = Vec::new();
        for (kind, source) in [(glow::VERTEX_SHADER, vertex), (glow::FRAGMENT_SHADER, fragment)] {
            let shader = gl.create_shader(kind)?;
            gl.shader_source(shader, source);
            gl.compile_shader(shader);
            if !gl.get_shader_compile_status(shader) {
                return Err(format!("shader: {}", gl.get_shader_info_log(shader)));
            }
            gl.attach_shader(program, shader);
            shaders.push(shader);
        }
        gl.link_program(program);
        if !gl.get_program_link_status(program) {
            return Err(format!("program: {}", gl.get_program_info_log(program)));
        }
        for shader in shaders {
            gl.detach_shader(program, shader);
            gl.delete_shader(shader);
        }
        let uniforms = uniforms.iter().map(|&name| (name.to_string(), gl.get_uniform_location(program, name))).collect();
        Ok(Program { program, uniforms })
    }
}
