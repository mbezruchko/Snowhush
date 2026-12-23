//! The snow itself, free of any platform: the simulation, its drifts and the geometry they use.
//! The Mac app has its own in Swift, and the site its own in JavaScript.

pub mod geometry;
pub mod grain;
pub mod halloween;
pub mod layer;
pub mod modes;
pub mod new_year;
pub mod preview;
pub mod simulation;
pub mod snowman;
pub mod text;
pub mod version;
pub mod wallpaper;
pub mod wind;

#[cfg(test)]
mod tests;
