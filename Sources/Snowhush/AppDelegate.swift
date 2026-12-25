import AppKit
import MetalKit
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, SPUStandardUserDriverDelegate {
    private var device: MTLDevice!
    private var screens: [ScreenSnow] = []
    private let displays = Displays()
    private var surfaces: Surfaces = []
    private var thaws = true
    private var behindWindows = false
    private var snowfallHeld = false
    private var halloween = false
    private var newYear = false
    private var statusItem: NSStatusItem!
    private let intensitySlider = MenuSlider(range: 0...1)
    private let opacitySlider = MenuSlider(range: Preferences.opacityRange, captioned: false)
    private var opacityItem: NSMenuItem!
    private let opacityRow = MenuDisclosure()
    private var opacitySliderItem: NSMenuItem!
    private var windItem: NSMenuItem!
    private let windRow = MenuDisclosure()
    private let windPad = MenuWindPad()
    private var windPadItem: NSMenuItem!
    private let windButtons = MenuWindButtons()
    private var windButtonsItem: NSMenuItem!
    private var accumulateItem: NSMenuItem!
    private let accumulateRow = MenuDisclosure()
    private var surfacesItem: NSMenuItem!
    private let surfacePicker = SurfacePicker()
    private var meltItem: NSMenuItem!
    private var clearItem: NSMenuItem!
    private var halloweenItem: NSMenuItem!
    private var newYearItem: NSMenuItem!
    private var fightItem: NSMenuItem?
    private var shimmerTimer: Timer?
    /// Max Smoothness as it was before this player came into a snowball fight's room, to go back to on leaving it.
    private var performanceBeforeFight: Bool?
    private var fightStatusItem: NSMenuItem?
    private var fightInviteItem: NSMenuItem?
    private var fightJoinItem: NSMenuItem?
    /// A word on what was just done, shown in place of the room's state for a moment.
    private var fightNotice: String?
    private var fightNoticeTimer: Timer?
    private var fightLeaveItem: NSMenuItem?
    private var mixedItem: NSMenuItem!
    private var modeItems: [(item: NSMenuItem, mode: Mode)] = []
    private var maxPerformanceItem: NSMenuItem!
    private var behindWindowsItem: NSMenuItem!
    private var ignoredAppsMenu: NSMenu!
    private var fullScreenItem: NSMenuItem!
    private var screenshotsItem: NSMenuItem!
    private var deepInteractionItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var observers: [NSObjectProtocol] = []
    private var screensAsleep = false
    private let screenshots = ScreenshotWatch()
    private var screenLocked = false
    private var sessionInactive = false
    private var updater: SPUStandardUpdaterController!
    private var welcome: WelcomeController?
    private let power = PowerMonitor()
    private var halloweenTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppMover.moveIfNeeded() {
            NSApp.terminate(nil)
            return
        }
        Preferences.registerDefaults()
        LoginItem.carryOver()
        guard let device = Self.lowPowerDevice() ?? MTLCreateSystemDefaultDevice() else {
            NSApp.terminate(nil)
            return
        }
        self.device = device
        surfaces = Preferences.surfaces
        thaws = Preferences.meltSnow
        behindWindows = Preferences.behindWindows
        snowfallHeld = !Preferences.welcomed
        syncScreens()
        // With no display attached yet, the snow comes once one is.
        guard !screens.isEmpty || NSScreen.screens.isEmpty else {
            NSApp.terminate(nil)
            return
        }

        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        statusItem = makeStatusItem()
        updateStatusIcon()
        refreshHalloween()
        halloweenTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refreshHalloween() }
        observeSystem()
        Marquee.enabled = Preferences.surfaces.contains(.selection)
        // What the room comes to shows in the open menu at once.
        observers.append(NotificationCenter.default.addObserver(forName: SnowballRoom.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            boostForFight()
            updateFightItems()
            fightStatusItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
        })
        screenshots.stepAside = { [weak self] aside in self?.screens.forEach { $0.stepAside(aside) } }
        screenshots.start()
        if snowfallHeld {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.showWelcome() }
        }
    }

    // A menu bar app has no Dock icon to badge, so update reminders are left to Sparkle's own gentle alerts.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    // MARK: - Displays

    /// One overlay per display: new displays get snow, removed ones lose theirs, the rest follow resolution changes.
    private func syncScreens() {
        let current = NSScreen.screens
        displays.update(screens: current)
        let ids = Set(current.compactMap(\.displayID))
        for gone in screens where !ids.contains(gone.displayID) { gone.close() }
        screens.removeAll { !ids.contains($0.displayID) }

        for screen in current {
            if let existing = screens.first(where: { $0.displayID == screen.displayID }) {
                existing.fit(to: screen)
            } else if let snow = ScreenSnow(screen: screen, device: device, displays: displays, surfaces: { [unowned self] in
                // The wallpaper's depth needs the windows too: a flake over one is in front of it, not in the picture.
                surfaces.union(Preferences.depth ? .wallpaper : [])
            }) {
                snow.simulation.snowfallHeld = snowfallHeld
                snow.simulation.snowfallReleased = { [weak self] in self?.releaseSnowfall() }
                snow.halloween = halloween
                snow.newYear = newYear
                snow.modes = Preferences.modes
                snow.maxFrameRate = Preferences.maxPerformance
                snow.activityChanged = { [weak self] in self?.updateActivity() }
                snow.apply(power.budget)
                screens.append(snow)
            }
        }
        displays.snows = screens
        updateActivity()
    }

    private func releaseSnowfall() {
        snowfallHeld = false
        for snow in screens { snow.simulation.snowfallHeld = false }
    }

    private func showWelcome() {
        let welcome = WelcomeController()
        welcome.scatter = { [weak self] pieces in
            guard let self, let first = pieces.first else { return }
            let point = CGPoint(x: CGFloat(first.position.x), y: CGFloat(first.position.y))
            guard let snow = screens.first(where: { $0.window.frame.contains(point) }) ?? screens.first else { return }
            let origin = SIMD2(Float(snow.window.frame.minX), Float(snow.window.frame.minY))
            snow.simulation.scatter(pieces.map { piece in
                var local = piece
                local.position -= origin
                return local
            })
        }
        welcome.skipped = { [weak self] in self?.releaseSnowfall() }
        welcome.finished = { [weak self] in
            Preferences.welcomed = true
            self?.welcome = nil
        }
        self.welcome = welcome
        welcome.show()
    }

    // MARK: - Menu

    private func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        menu.addItem(.header(tr("intensity")))
        intensitySlider.changed = { [unowned self] in select(intensity: $0) }
        let intensityItem = NSMenuItem()
        intensityItem.view = intensitySlider
        menu.addItem(intensityItem)
        // Opacity is set once and left, so it folds away like Accumulate, its value on the row.
        opacityItem = menu.addItem(withTitle: tr("opacity"), action: nil, keyEquivalent: "")
        opacityItem.view = opacityRow
        opacityRow.summaryWhileOpen = true
        opacityRow.toggled = { [unowned self] in
            opacityRow.open.toggle()
            opacitySliderItem.fold(!opacityRow.open)
        }
        opacitySlider.changed = { [unowned self] opacity in
            Preferences.fallingOpacity = opacity
            for snow in screens { snow.simulation.fallingOpacity = Float(opacity) }
            opacityRow.summary = MenuSlider.percent(opacity)
        }
        opacitySliderItem = NSMenuItem()
        opacitySliderItem.view = opacitySlider
        opacitySliderItem.fold(true)
        menu.addItem(opacitySliderItem)
        accumulateItem = menu.addItem(withTitle: tr("accumulate"), action: nil, keyEquivalent: "")
        accumulateItem.view = accumulateRow
        accumulateRow.toggled = { [unowned self] in
            accumulateRow.open.toggle()
            surfacesItem.fold(!accumulateRow.open)
            if !accumulateRow.open { accumulateRow.fit(accumulateItem.title, least: surfacePicker.frame.width) }
        }
        surfacesItem = NSMenuItem()
        surfacesItem.view = surfacePicker
        surfacesItem.fold(true)
        surfacePicker.toggled = { [unowned self] surface in toggle(surface) }
        menu.addItem(surfacesItem)
        windItem = menu.addItem(withTitle: tr("wind"), action: nil, keyEquivalent: "")
        windItem.view = windRow
        windRow.summaryWhileOpen = true
        windRow.toggled = { [unowned self] in
            windRow.open.toggle()
            windPadItem.fold(!windRow.open)
            windButtonsItem.fold(!windRow.open)
        }
        windPad.changed = { [unowned self] wind in
            Preferences.wind = wind
            for snow in screens { snow.simulation.wind = wind.vector }
            windRow.summary = wind.summary
            refreshWindReset()
        }
        windPad.stoppedWandering = { [unowned self] in wander(false) }
        windPadItem = NSMenuItem()
        windPadItem.view = windPad
        windPadItem.fold(true)
        menu.addItem(windPadItem)
        windButtons.toggled = { [unowned self] in wander($0) }
        windButtons.reset = { [unowned self] in resetWind() }
        windButtonsItem = NSMenuItem()
        windButtonsItem.view = windButtons
        windButtonsItem.fold(true)
        menu.addItem(windButtonsItem)
        let modes = NSMenu()
        modes.autoenablesItems = false
        mixedItem = toggle(tr("mixed"), #selector(toggleMixed), to: modes)
        modes.addItem(.separator())
        modeItems = Mode.allCases.map { mode in
            let item = toggle(tr(mode.key), #selector(chooseMode), to: modes)
            (item.view as? MenuToggle)?.staysOpen = { Preferences.mixed }
            return (item, mode)
        }
        modes.addItem(.separator())
        halloweenItem = add(tr("halloween"), #selector(toggleHalloween), to: modes)
        newYearItem = add(tr("newyear"), #selector(toggleNewYear), to: modes)
        menu.addItem(withTitle: tr("mode"), action: nil, keyEquivalent: "").submenu = modes
        let fight = NSMenu()
        fight.autoenablesItems = false
        let status = fight.addItem(withTitle: "", action: nil, keyEquivalent: "")
        status.isEnabled = false
        fightStatusItem = status
        // They leave the menu open, to see the room open and who comes into it.
        fightInviteItem = action(tr("fight.invite"), #selector(inviteToFight), to: fight)
        fightJoinItem = action(tr("fight.join"), #selector(joinFight), to: fight)
        fightLeaveItem = action(tr("fight.leave"), #selector(leaveFight), to: fight)
        let fightRow = menu.addItem(withTitle: tr("fight"), action: nil, keyEquivalent: "")
        fightRow.submenu = fight
        fightRow.attributedTitle = Shimmer.title(tr("fight"), phase: 0)
        fightItem = fightRow
        clearItem = add(tr("clear.snow"), #selector(clearSnow), to: menu)
        menu.addItem(.separator())
        let settings = NSMenu()
        settings.autoenablesItems = false
        settings.addItem(.header(tr("behavior")))
        meltItem = toggle(tr("melt.snow"), #selector(toggleMeltSnow), to: settings)
        deepInteractionItem = toggle(tr("deep"), #selector(toggleDeepInteraction), to: settings)
        settings.addItem(.separator())
        settings.addItem(.header(tr("display")))
        behindWindowsItem = toggle(tr("behind"), #selector(toggleBehindWindows), to: settings)
        fullScreenItem = toggle(tr("full_screen"), #selector(toggleFullScreen), to: settings)
        screenshotsItem = toggle(tr("screenshots"), #selector(toggleScreenshots), to: settings)
        maxPerformanceItem = toggle(tr("performance"), #selector(toggleMaxPerformance), to: settings)
        ignoredAppsMenu = NSMenu()
        ignoredAppsMenu.delegate = self
        ignoredAppsMenu.autoenablesItems = false
        settings.addItem(withTitle: tr("ignore.apps"), action: nil, keyEquivalent: "").submenu = ignoredAppsMenu
        settings.addItem(.separator())
        settings.addItem(.header(tr("general")))
        loginItem = toggle(tr("login"), #selector(toggleOpenAtLogin), to: settings)
        let updates = settings.addItem(withTitle: tr("updates"), action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = updater
        menu.addItem(withTitle: tr("settings"), action: nil, keyEquivalent: "").submenu = settings
        add(tr("support"), #selector(openSponsors), to: menu).attributedTitle = Self.supportTitle
        menu.addItem(withTitle: tr("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.menu = menu
        return item
    }

    /// The site's sponsor heart, in its colour, ahead of the title: set as the item's image, the status menu doesn't
    /// show it.
    private static let supportTitle: NSAttributedString = {
        let font = NSFont.menuFont(ofSize: 0)
        let title = NSMutableAttributedString(string: tr("support"), attributes: [.font: font])
        guard let heart = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: font.pointSize * 0.85, weight: .regular).applying(.init(paletteColors: [NSColor(srgbRed: 0.92, green: 0.51, blue: 0.51, alpha: 1)])))
        else { return title }
        heart.isTemplate = false
        let attachment = NSTextAttachment()
        attachment.image = heart
        attachment.bounds = CGRect(x: 0, y: (font.capHeight - heart.size.height) / 2, width: heart.size.width, height: heart.size.height)
        title.insert(NSAttributedString(string: "  ", attributes: [.font: font]), at: 0)
        title.insert(NSAttributedString(attachment: attachment), at: 0)
        return title
    }()

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// A row that does something and keeps the menu open.
    private func action(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let row = MenuToggle(action: action, target: self)
        row.plain = true
        row.fit(title)
        item.view = row
        return item
    }

    private func toggle(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let toggle = MenuToggle(action: action, target: self)
        toggle.fit(title)
        item.view = toggle
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === ignoredAppsMenu {
            fillIgnoredApps()
            return
        }
        intensitySlider.value = Preferences.intensity
        opacitySlider.value = Preferences.fallingOpacity
        opacityRow.summary = MenuSlider.percent(Preferences.fallingOpacity)
        opacityRow.fit(opacityItem.title, least: 0)
        if !Preferences.windRandom { windPad.wind = Preferences.wind }
        windPad.wanders = Preferences.windRandom
        windButtons.isRandom = Preferences.windRandom
        windRow.summary = Preferences.windRandom ? tr("random") : Preferences.wind.summary
        windRow.fit(windItem.title, least: 0)
        refreshWindReset()
        let modes = Mode.allCases.filter(Preferences.modes.contains)
        mixedItem.state = Preferences.mixed ? .on : .off
        for (item, mode) in modeItems { item.state = modes.contains(mode) ? .on : .off }
        // Rain neither heaps up nor lies about to clear away.
        let heaps = modes.filter { $0 != .rain }
        meltItem.fold(heaps.isEmpty)
        clearItem.isHidden = heaps.isEmpty
        meltItem.title = tr(heaps.contains(.snow) ? "melt.snow" : heaps == [.blossom] ? "melt.blossom" : "melt.autumn")
        clearItem.title = tr("clear", heaps)
        (meltItem.view as? MenuToggle)?.fit(meltItem.title)
        // Top to bottom, as they lie on the screen, the wallpaper behind them all first. Rain splashes on the ground
        // whatever it says.
        let choices = ([.wallpaper, .selection, .widgets, .windows, .dock] + (heaps.isEmpty ? [] : [.ground])).filter(Surfaces.offered.contains)
        if surfacePicker.choices != choices { surfacePicker.choices = choices }
        surfacePicker.on = surfaces
        let lit = choices.filter(surfaces.contains)
        let every = lit.count == choices.count
        accumulateRow.summary = every ? tr("all") : lit.isEmpty ? tr("off") : ""
        accumulateRow.summaryIcons = every || lit.isEmpty ? [] : lit
        // Unfolded, the summary isn't shown: the menu keeps its width while the icons are switched.
        if !accumulateRow.open { accumulateRow.fit(accumulateItem.title, least: surfacePicker.frame.width) }
        meltItem.state = thaws ? .on : .off
        meltItem.isEnabled = !surfaces.isEmpty
        deepInteractionItem.state = Preferences.depth ? .on : .off
        clearItem.isEnabled = screens.contains { $0.simulation.hasSnow || $0.simulation.spriteCount > 0 }
        halloweenItem.state = Halloween.isWanted ? .on : .off
        halloweenItem.isEnabled = modes == [.snow]
        newYearItem.state = NewYear.isWanted ? .on : .off
        newYearItem.isEnabled = modes == [.snow]
        updateFightItems()
        maxPerformanceItem.state = Preferences.maxPerformance ? .on : .off
        behindWindowsItem.state = behindWindows ? .on : .off
        fullScreenItem.state = Preferences.showOverFullScreen ? .on : .off
        fullScreenItem.isEnabled = !behindWindows
        screenshotsItem.state = Preferences.showInScreenshots ? .on : .off
        loginItem.state = LoginItem.isOn ? .on : .off
    }

    private func fillIgnoredApps() {
        ignoredAppsMenu.removeAllItems()
        let ignored = Set(Preferences.ignoredApps)
        let owners = Set(WindowTracker.appOwners()).union(ignored)
        for owner in owners.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            let item = ignoredAppsMenu.addItem(withTitle: owner, action: #selector(toggleIgnoredApp(_:)), keyEquivalent: "")
            item.target = self
            item.state = ignored.contains(owner) ? .on : .off
        }
    }

    @objc private func toggleIgnoredApp(_ item: NSMenuItem) {
        var ignored = Preferences.ignoredApps
        if let index = ignored.firstIndex(of: item.title) {
            ignored.remove(at: index)
        } else {
            ignored.append(item.title)
        }
        Preferences.ignoredApps = ignored
    }

    /// Lets the wind wander on its own, or has it blow as set.
    private func wander(_ on: Bool) {
        Preferences.windRandom = on
        windButtons.isRandom = on
        windPad.wanders = on
        if !on { windPad.wind = Preferences.wind }
        for snow in screens {
            snow.simulation.windWanders = on
            if !on { snow.simulation.wind = Preferences.wind.vector }
        }
        windRow.summary = on ? tr("random") : Preferences.wind.summary
        refreshWindReset()
    }

    /// Back to the default: calm, set by hand.
    private func resetWind() {
        Preferences.wind = .calm
        wander(false)
    }

    /// Reset is there only while the wind is off its default.
    private func refreshWindReset() {
        windButtons.canReset = Preferences.windRandom || Preferences.wind.strength > 0
    }

    private func select(intensity: Double) {
        Preferences.intensity = intensity
        for snow in screens { snow.simulation.intensity = Float(intensity) }
        updateStatusIcon()
    }

    private func toggle(_ surface: Surfaces) {
        surfaces.formSymmetricDifference(surface)
        Preferences.surfaces = surfaces
        for snow in screens {
            snow.simulation.accumulates = !surfaces.isEmpty
            snow.simulation.groundSettles = surfaces.contains(.ground)
            snow.picture?.frost = surfaces.contains(.wallpaper)
            snow.picture?.wanted = surfaces.contains(.wallpaper) || Preferences.depth
        }
        Marquee.enabled = surfaces.contains(.selection)
        if surfaces.isDisjoint(with: .tracked) { screens.forEach { $0.dropWindowSnow() } }
        if let menu = statusItem.menu {
            menuNeedsUpdate(menu)
            menu.items.forEach { $0.view?.needsDisplay = true }
        }
    }

    @objc private func toggleMeltSnow() {
        thaws.toggle()
        Preferences.meltSnow = thaws
        for snow in screens { snow.simulation.thaws = thaws }
    }

    @objc private func toggleDeepInteraction() {
        Preferences.depth.toggle()
        for snow in screens {
            snow.picture?.depth = Preferences.depth
            snow.picture?.wanted = surfaces.contains(.wallpaper) || Preferences.depth
        }
    }

    @objc private func clearSnow() {
        let direction = screens.first?.simulation.breezeDirection ?? -1
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for snow in screens { snow.simulation.blowAway(direction: direction, calm: calm) }
    }

    @objc private func toggleBehindWindows() {
        behindWindows.toggle()
        Preferences.behindWindows = behindWindows
        for snow in screens { snow.window.behindWindows = behindWindows }
    }

    @objc private func toggleFullScreen() {
        Preferences.showOverFullScreen.toggle()
        for snow in screens { snow.overFullScreen = Preferences.showOverFullScreen }
    }

    @objc private func toggleScreenshots() {
        Preferences.showInScreenshots.toggle()
        for snow in screens {
            snow.window.showsInScreenshots = Preferences.showInScreenshots
            snow.dock.window.showsInScreenshots = Preferences.showInScreenshots
            snow.picture?.showsInScreenshots = Preferences.showInScreenshots
        }
    }

    @objc private func openSponsors() {
        NSWorkspace.shared.open(URL(string: "https://github.com/sponsors/mbezruchko")!)
    }

    @objc private func toggleOpenAtLogin() {
        do {
            try LoginItem.toggle()
        } catch {
            NSLog("Snowhush: login item change failed: \(error)")
        }
    }

    /// Mixed, a third mode picked takes the place of the one picked before the other.
    @objc private func chooseMode(_ sender: NSMenuItem) {
        guard let mode = modeItems.first(where: { $0.item === sender })?.mode else { return }
        if Preferences.mixed {
            let mix = Preferences.mix
            guard !mix.contains(mode) else { return }
            Preferences.mix = [mix[1], mode]
        } else {
            guard mode != Preferences.mode else { return }
        }
        Preferences.mode = mode
        switchModes()
    }

    /// Mixed, the mode picked last falls along with the one picked before it; unmixed, it falls alone.
    @objc private func toggleMixed() {
        Preferences.mixed.toggle()
        let mode = Preferences.mode
        if Preferences.mixed, !Preferences.mix.contains(mode) {
            Preferences.mix = [Preferences.mix[1], mode]
        } else if Preferences.mixed {
            Preferences.mix = [Preferences.mix.first { $0 != mode } ?? .snow, mode]
        }
        switchModes()
    }

    private func switchModes() {
        refreshHalloween()
        updateStatusIcon()
        let direction = screens.first?.simulation.breezeDirection ?? -1
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for snow in screens { snow.simulation.switchMode(to: Preferences.modes, direction: direction, calm: calm) }
    }

    @objc private func toggleMaxPerformance() {
        setMaxPerformance(!Preferences.maxPerformance)
    }

    private func setMaxPerformance(_ on: Bool) {
        Preferences.maxPerformance = on
        for snow in screens { snow.maxFrameRate = on }
    }

    /// In a snowball fight's room the snow runs at full frame rate, snowballs flying smooth; leaving it, Max Smoothness
    /// goes back to what it was.
    private func boostForFight() {
        let inRoom = SnowballRoom.shared.me != nil
        if inRoom, performanceBeforeFight == nil {
            performanceBeforeFight = Preferences.maxPerformance
            setMaxPerformance(true)
        } else if !inRoom, let before = performanceBeforeFight {
            performanceBeforeFight = nil
            setMaxPerformance(before)
        }
    }

    @objc private func toggleHalloween() {
        Halloween.toggle()
        refreshHalloween()
    }

    /// While the menu is open, and only then, the wind pad follows a wandering wind and the snowball fight's name
    /// shimmers.
    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        windPad.showing = true
        guard let item = fightItem, shimmerTimer == nil else { return }
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            item.attributedTitle = Shimmer.title(tr("fight"), phase: CGFloat((CACurrentMediaTime() - start) / 2.5))
        }
        RunLoop.main.add(timer, forMode: .common)
        shimmerTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        windPad.showing = false
        shimmerTimer?.invalidate()
        shimmerTimer = nil
    }

    /// The snowball fight's room as it is now: what is going on, and what can be done.
    private func updateFightItems() {
        guard let status = fightStatusItem else { return }
        let room = SnowballRoom.shared
        let invite = room.invite != nil ? tr("fight.copy") : tr("fight.invite")
        fightInviteItem?.title = invite
        (fightInviteItem?.view as? MenuToggle)?.fit(invite)
        fightLeaveItem?.fold(room.state == .none)
        if let notice = fightNotice {
            status.isHidden = false
            status.title = notice
            return
        }
        switch room.state {
        case .none:
            status.isHidden = true
        case .opening:
            status.isHidden = false
            status.title = tr("fight.opening")
        case .joining:
            status.isHidden = false
            status.title = tr("fight.joining")
        case .open:
            status.isHidden = false
            // The round: what is left of each snowman, this player's first; once it is won, who won it.
            let everyone = (room.me.map { [$0] } ?? []) + room.players.map(\.id)
            if let winner = room.winner {
                status.title = winner == room.me ? tr("fight.youwon") : String(format: tr("fight.won"), room.name(of: winner))
            } else if room.players.isEmpty {
                status.title = tr("fight.waiting")
            } else {
                status.title = everyone.map { "\(room.name(of: $0)) ♥\(room.hearts(of: $0))" }.joined(separator: " · ")
            }
        case let .failed(reason):
            status.isHidden = false
            status.title = reason
        }
    }

    /// Opens a room, its invite link going to the clipboard; in one already, copies its link again.
    @objc private func inviteToFight() {
        let room = SnowballRoom.shared
        if let invite = room.invite {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(SnowballRoom.link(for: invite), forType: .string)
            noteFight(tr("fight.copied"))
        } else {
            room.host()
        }
    }

    /// Joins the room of the link on the clipboard; says so when there is none.
    @objc private func joinFight() {
        guard let text = NSPasteboard.general.string(forType: .string), SnowballRoom.holdsInvite(text) else {
            noteFight(tr("fight.nolink"))
            return
        }
        SnowballRoom.shared.join(text)
    }

    private func noteFight(_ notice: String) {
        fightNotice = notice
        fightNoticeTimer?.invalidate()
        let timer = Timer(timeInterval: 2.5, repeats: false) { [weak self] _ in
            self?.fightNotice = nil
            self?.updateFightItems()
        }
        RunLoop.main.add(timer, forMode: .common)
        fightNoticeTimer = timer
        updateFightItems()
    }

    @objc private func leaveFight() {
        SnowballRoom.shared.leave()
    }

    func applicationWillTerminate(_ notification: Notification) {
        SnowballRoom.shared.leaveNow()
        if let before = performanceBeforeFight { Preferences.maxPerformance = before }
    }

    /// An invite link clicked anywhere opens the app and brings it into the room.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.scheme == "snowhush" && $0.host == "join" }) else { return }
        SnowballRoom.shared.join(url.absoluteString)
    }

    @objc private func toggleNewYear() {
        NewYear.toggle()
        refreshHalloween()
    }

    private func updateStatusIcon() {
        statusItem.button?.image = Self.icon(halloween: halloween, newYear: newYear, dimmed: Preferences.intensity <= 0)
    }

    private static let symbol: [Mode: String] = [.snow: "snowflake", .autumn: "leaf", .rain: "cloud.rain"]

    /// The integrated GPU on a Mac with two: asking for the default device would wake the discrete one and hold it
    /// awake for as long as the snow falls. The devices left unused are let go before the discrete GPU powers up.
    private static func lowPowerDevice() -> MTLDevice? {
        autoreleasepool { MTLCopyAllDevices().first { $0.isLowPower } }
    }

    private static func icon(halloween: Bool, newYear: Bool, dimmed: Bool) -> NSImage? {
        let image = halloween ? Halloween.icon : newYear ? NewYear.icon : Preferences.mode == .blossom ? Blossom.icon
            : NSImage(systemSymbolName: Self.symbol[Preferences.mode] ?? "snowflake", accessibilityDescription: "Snowhush")
        guard dimmed, let image else { return image }
        // Dimmed by hand: the button's appearsDisabled also disables the slider in its menu, so Off could not be left.
        let faded = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.4)
            return true
        }
        faded.isTemplate = image.isTemplate
        faded.accessibilityDescription = image.accessibilityDescription
        return faded
    }

    /// Halloween or the New Year, whichever the snow keeps now. A season that comes round puts away the other
    /// holiday turned on for every day, so only one of them is ticked.
    private func refreshHalloween() {
        if NewYear.isSeason(), NewYear.isWanted, Preferences.halloween { Preferences.halloween = false }
        if Halloween.isSeason(), Halloween.isWanted, Preferences.newYear { Preferences.newYear = false }
        let holiday = Holiday.current
        let spooky = holiday == .halloween, festive = holiday == .newYear
        guard spooky != halloween || festive != newYear else { return }
        halloween = spooky
        newYear = festive
        updateStatusIcon()
        for snow in screens {
            snow.halloween = halloween
            snow.newYear = newYear
        }
    }

    // MARK: - System

    private func observeSystem() {
        power.changed = { [unowned self] in screens.forEach { $0.apply(power.budget) } }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
        observe(.default, NSWindow.didChangeOcclusionStateNotification) { _ in }
        observe(.default, NSApplication.didChangeScreenParametersNotification) {
            Spaces.invalidate()
            $0.syncScreens()
        }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) {
            Spaces.invalidate()
            $0.screens.forEach { $0.spaceChanged() }
        }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.screens.forEach { $0.watchWindows() } }
    }

    private func observe(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        object: AnyObject? = nil,
        _ change: @escaping (AppDelegate) -> Void
    ) {
        observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            guard let self else { return }
            change(self)
            self.updateActivity()
        })
    }

    private func updateActivity() {
        let awake = !screensAsleep && !screenLocked && !sessionInactive
        for snow in screens {
            snow.occlusionChanged()
            snow.setActive(awake && !snow.givesWay && (snow.window.occlusionState.contains(.visible) || snow.fading), asleep: !awake)
        }
    }
}

extension NSMenuItem {
    /// The title over a group of items. Before macOS 14 menus have none of their own: a small grey row that can't be
    /// picked, as the system's menus drew them.
    fileprivate static func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14, *) { return .sectionHeader(title: title) }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        return item
    }

    /// Hides the item, or brings it back. Before macOS 14 menus go on showing the view of a hidden item, so there the
    /// view is put aside with it.
    fileprivate func fold(_ away: Bool) {
        isHidden = away
        if #available(macOS 14, *) { return }
        if away, let view {
            representedObject = view
            self.view = nil
        } else if !away, let kept = representedObject as? NSView {
            representedObject = nil
            view = kept
        }
    }
}
