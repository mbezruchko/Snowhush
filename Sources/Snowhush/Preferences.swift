import AppKit

/// What snow and leaves settle on.
struct Surfaces: OptionSet {
    let rawValue: Int
    static let ground = Surfaces(rawValue: 1)
    static let dock = Surfaces(rawValue: 2)
    static let windows = Surfaces(rawValue: 4)
    static let widgets = Surfaces(rawValue: 8)
    /// The tops of things in the wallpaper.
    static let wallpaper = Surfaces(rawValue: 16)
    /// A selection dragged across the desktop.
    static let selection = Surfaces(rawValue: 32)
    /// What the window list is read for: the snow on the wallpaper hides behind every window, and a selection is found
    /// among the windows.
    static let tracked: Surfaces = [.dock, .windows, .widgets, .wallpaper, .selection]
}

enum Preferences {
    private static let defaults = UserDefaults.standard
    static let opacityRange = 0.1...1.0
    private static let intensityKey = "intensity"
    /// Before the slider, the intensity was one of Off, Light, Steady, Heavy and Variable.
    private static let snowfallKey = "snowfall"
    private static let behindWindowsKey = "behindWindows"
    private static let showOverFullScreenKey = "showOverFullScreen"
    private static let meltSnowKey = "meltSnow"
    /// Before Accumulate picked where snow settles, it turned settling off everywhere at once.
    private static let accumulateKey = "accumulate"
    private static let groundKey = "settleGround"
    private static let dockKey = "settleDock"
    private static let widgetsKey = "settleWidgets"
    private static let wallpaperKey = "settleWallpaper"
    private static let snowOnWindowsKey = "snowOnWindows"
    private static let welcomedKey = "welcomed"
    private static let installedAtKey = "installedAt"
    private static let showInScreenshotsKey = "showInScreenshots"
    /// Before Deep Interaction meant the wallpaper's depth, it meant snow settling on a selection on the desktop.
    private static let deepInteractionKey = "deepInteraction"
    private static let selectionKey = "settleSelection"
    private static let depthKey = "wallpaperDepth"
    private static let pictureLevelKey = "pictureLevel"
    private static let halloweenKey = "halloweenOn"
    private static let halloweenSkippedKey = "halloweenSkipped"
    private static let newYearKey = "newYearOn"
    private static let newYearSkippedKey = "newYearSkipped"
    private static let modeKey = "mode"
    private static let mixedKey = "mixed"
    private static let mixKey = "mix"
    /// Before rain, the mode was only whether leaves fell.
    private static let autumnKey = "autumn"
    private static let performanceKey = "performance"
    private static let fallingOpacityKey = "fallingOpacity"
    private static let windKey = "wind"
    private static let windDirectionKey = "windDirection"

    static func registerDefaults() {
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let stop = defaults.object(forKey: snowfallKey) as? Int {
            if defaults.object(forKey: intensityKey) == nil {
                defaults.set([0, 0.25, 0.5, 0.75, 0.5][min(max(stop, 0), 4)], forKey: intensityKey)
            }
            defaults.removeObject(forKey: snowfallKey)
        }
        defaults.register(defaults: [
            intensityKey: calm ? 0.25 : 0.5,
            behindWindowsKey: false,
            showOverFullScreenKey: false,
            meltSnowKey: true,
            groundKey: true,
            dockKey: true,
            widgetsKey: true,
            wallpaperKey: false,
            snowOnWindowsKey: true,
            showInScreenshotsKey: false,
            selectionKey: true,
            depthKey: true,
            halloweenKey: false,
            halloweenSkippedKey: 0,
            newYearKey: false,
            newYearSkippedKey: 0,
            autumnKey: false,
            mixedKey: false,
            fallingOpacityKey: 1.0,
            windDirectionKey: Wind.calm.direction,
        ])
        if defaults.object(forKey: accumulateKey) != nil {
            if !defaults.bool(forKey: accumulateKey) {
                for key in [groundKey, dockKey, widgetsKey, wallpaperKey, snowOnWindowsKey] { defaults.set(false, forKey: key) }
            }
            defaults.removeObject(forKey: accumulateKey)
        }
        if defaults.object(forKey: deepInteractionKey) != nil {
            defaults.set(defaults.bool(forKey: deepInteractionKey), forKey: selectionKey)
            defaults.removeObject(forKey: deepInteractionKey)
        }
        if defaults.object(forKey: installedAtKey) == nil {
            defaults.set(defaults.bool(forKey: welcomedKey) ? 0 : Date().timeIntervalSince1970, forKey: installedAtKey)
        }
    }

    /// When this install was first run, or nil for an install older than the stamp.
    static var installedAt: Date? {
        let stamp = defaults.double(forKey: installedAtKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// How much falls, from 0 to 1.
    static var intensity: Double {
        get { min(max(defaults.double(forKey: intensityKey), 0), 1) }
        set { defaults.set(newValue, forKey: intensityKey) }
    }

    /// Where snow settles; Windows is `snowOnWindows`.
    static var surfaces: Surfaces {
        get {
            var surfaces: Surfaces = []
            for (surface, key) in [(Surfaces.ground, groundKey), (.dock, dockKey), (.widgets, widgetsKey), (.windows, snowOnWindowsKey),
                                   (.wallpaper, wallpaperKey), (.selection, selectionKey)]
            where defaults.bool(forKey: key) {
                surfaces.insert(surface)
            }
            return surfaces
        }
        set {
            for (surface, key) in [(Surfaces.ground, groundKey), (.dock, dockKey), (.widgets, widgetsKey), (.windows, snowOnWindowsKey),
                                   (.wallpaper, wallpaperKey), (.selection, selectionKey)] {
                defaults.set(newValue.contains(surface), forKey: key)
            }
        }
    }

    static var meltSnow: Bool {
        get { defaults.bool(forKey: meltSnowKey) }
        set { defaults.set(newValue, forKey: meltSnowKey) }
    }

    static var welcomed: Bool {
        get { defaults.bool(forKey: welcomedKey) }
        set { defaults.set(newValue, forKey: welcomedKey) }
    }

    static var behindWindows: Bool {
        get { defaults.bool(forKey: behindWindowsKey) }
        set { defaults.set(newValue, forKey: behindWindowsKey) }
    }

    static var showOverFullScreen: Bool {
        get { defaults.bool(forKey: showOverFullScreenKey) }
        set { defaults.set(newValue, forKey: showOverFullScreenKey) }
    }

    static var showInScreenshots: Bool {
        get { defaults.bool(forKey: showInScreenshotsKey) }
        set { defaults.set(newValue, forKey: showInScreenshotsKey) }
    }

    /// Deep Interaction: the snow falls into the wallpaper's depth, behind what is nearer in it, and what lives in the
    /// wallpaper walks its ground.
    static var depth: Bool {
        get { defaults.bool(forKey: depthKey) }
        set { defaults.set(newValue, forKey: depthKey) }
    }

    /// Halloween turned on from the menu, for every day.
    static var halloween: Bool {
        get { defaults.bool(forKey: halloweenKey) }
        set { defaults.set(newValue, forKey: halloweenKey) }
    }

    /// The year whose Halloween was turned off from the menu, zero for none.
    static var halloweenSkipped: Int {
        get { defaults.integer(forKey: halloweenSkippedKey) }
        set { defaults.set(newValue, forKey: halloweenSkippedKey) }
    }

    /// The New Year turned on from the menu, for every day.
    static var newYear: Bool {
        get { defaults.bool(forKey: newYearKey) }
        set { defaults.set(newValue, forKey: newYearKey) }
    }

    /// The year whose New Year season, from its December, was turned off from the menu, zero for none.
    static var newYearSkipped: Int {
        get { defaults.integer(forKey: newYearSkippedKey) }
        set { defaults.set(newValue, forKey: newYearSkippedKey) }
    }

    static var mode: Mode {
        get {
            if let raw = defaults.object(forKey: modeKey) as? Int, let mode = Mode(rawValue: raw) { return mode }
            return defaults.bool(forKey: autumnKey) ? .autumn : .snow
        }
        set { defaults.set(newValue.rawValue, forKey: modeKey) }
    }

    /// Two modes falling together.
    static var mixed: Bool {
        get { defaults.bool(forKey: mixedKey) }
        set { defaults.set(newValue, forKey: mixedKey) }
    }

    /// The two modes Mixed lets fall together, the one picked last at the end.
    static var mix: [Mode] {
        get {
            let picked = (defaults.array(forKey: mixKey) as? [Int] ?? []).compactMap(Mode.init(rawValue:))
            return picked.count == 2 && picked[0] != picked[1] ? picked : [mode == .snow ? .autumn : .snow, mode]
        }
        set { defaults.set(newValue.map(\.rawValue), forKey: mixKey) }
    }

    /// What falls.
    static var modes: [Mode] { mixed ? mix : [mode] }

    /// How opaque snow, leaves and rain are while they fall.
    static var fallingOpacity: Double {
        get { min(max(defaults.double(forKey: fallingOpacityKey), opacityRange.lowerBound), opacityRange.upperBound) }
        set { defaults.set(newValue, forKey: fallingOpacityKey) }
    }

    /// How much snow lies in the wallpaper's picture, kept from one run of the app to the next.
    static var pictureLevel: Float {
        get { defaults.float(forKey: pictureLevelKey) }
        set { defaults.set(newValue, forKey: pictureLevelKey) }
    }

    static var wind: Wind {
        get { Wind(strength: defaults.double(forKey: windKey), direction: defaults.double(forKey: windDirectionKey)) }
        set {
            defaults.set(newValue.strength, forKey: windKey)
            defaults.set(newValue.direction, forKey: windDirectionKey)
        }
    }

    /// Drawn at the display's highest rate all the time, instead of only while something is pushed around.
    static var maxPerformance: Bool {
        get { defaults.integer(forKey: performanceKey) == 1 }
        set { defaults.set(newValue ? 1 : 0, forKey: performanceKey) }
    }
}

/// The wind set from the menu, which blows over the breeze.
struct Wind: Equatable {
    /// From 0, still, to 1.
    var strength: Double
    /// Which way it blows, in degrees clockwise from straight up.
    var direction: Double

    static let calm = Wind(strength: 0, direction: 90)

    init(strength: Double, direction: Double) {
        self.strength = min(max(strength, 0), 1)
        let degrees = direction.truncatingRemainder(dividingBy: 360)
        self.direction = degrees < 0 ? degrees + 360 : degrees
    }

    /// x to the right, y up.
    var vector: SIMD2<Float> {
        let angle = direction * .pi / 180
        return SIMD2(Float(strength * sin(angle)), Float(strength * cos(angle)))
    }

    /// The strength and an arrow the way it blows, or calm.
    var summary: String {
        guard strength > 0 else { return tr("calm") }
        let arrows = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
        return "\(Int((strength * 100).rounded()))% \(arrows[Int((direction + 22.5) / 45) % 8])"
    }
}
