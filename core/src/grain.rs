//! The grain every drift is drawn with: a tile of snow baked by scripts/bake-snow.py, so its light, shadows and hollows
//! cost a single look at a texture rather than being worked out for every pixel of every frame.

/// The tile, 512 points across and 128 high, two pixels to a point.
pub const PICTURE: &[u8] = include_bytes!("../assets/snow.png");

/// How far over the snow's surface its crumbs may stick out, in points: a drift is drawn that much higher.
pub const REACH: f32 = 4.0;

/// The whole tile's average: smooth snow, should the picture fail to load.
pub const AVERAGE: [u8; 4] = [96, 209, 128, 255];

/// A picture of four bytes a pixel at half its size: the snow is drawn a pixel to the point.
pub fn halved(pixels: &[u8], width: usize, height: usize) -> (Vec<u8>, usize, usize) {
    let (across, down) = (width / 2, height / 2);
    let mut half = Vec::with_capacity(across * down * 4);
    for y in 0..down {
        for x in 0..across {
            for channel in 0..4 {
                let at = (y * 2 * width + x * 2) * 4 + channel;
                let sum: u32 = [at, at + 4, at + width * 4, at + width * 4 + 4].iter().map(|&k| pixels[k] as u32).sum();
                half.push(((sum + 2) / 4) as u8);
            }
        }
    }
    (half, across, down)
}

#[cfg(test)]
mod tests {
    use super::halved;

    #[test]
    fn halving_averages_each_square_of_four() {
        let pixels: Vec<u8> = (0..4 * 2 * 4).map(|k| if k % 4 == 3 { 255 } else { k as u8 }).collect();
        let (half, width, height) = halved(&pixels, 4, 2);
        assert_eq!((width, height), (2, 1));
        assert_eq!(half, [10, 11, 12, 255, 18, 19, 20, 255]);
    }
}
