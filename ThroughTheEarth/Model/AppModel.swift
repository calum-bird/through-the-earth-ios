import Combine
import CoreLocation
import Foundation
import QuartzCore
import simd

enum MapMode: Int, CaseIterable {
    /// `night` clears the Earth away, cities and all, and shows the whole sky.
    case none, coastlines, full, night
}

/// Everything the screen shows that is not sensor state: the data, the user's choices,
/// and the per-location cache of directions to every place.
@MainActor
final class AppModel: ObservableObject {
    // MARK: Data
    @Published private(set) var data: CityData = .empty
    @Published private(set) var fullDataLoaded = false
    private(set) var regions = Regions()
    private(set) var globe = GlobeData()
    private(set) var stars = StarData()
    private var searcher: CitySearch?

    // MARK: Location
    @Published private(set) var fix: Fix?
    @Published private(set) var statusFix: Fix?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    /// For the fix in `fix`: east/north/up chord vectors, central angle / π, and surface distance in km.
    private(set) var directions: [SIMD3<Float>] = []
    private(set) var far: [Float] = []
    private(set) var distanceKm: [Float] = []
    private(set) var localFrame: LocalFrame?
    /// Bumped whenever the arrays above change, so the renderer can drop caches.
    private(set) var geometryVersion = 0

    // MARK: Choices
    @Published var mapMode: MapMode {
        didSet {
            UserDefaults.standard.set(mapMode.rawValue, forKey: "mapMode")
            guard (mapMode == .night) != (oldValue == .night) else { return }
            // A card or a focus left over from the map would be for a city that is no longer drawn.
            if mapMode == .night { selected = nil; focused = nil }
            refreshSky()
        }
    }
    /// Nothing below this population is drawn, however close.
    @Published var cutoff: Int {
        didSet {
            UserDefaults.standard.set(cutoff, forKey: "cutoff")
            cutoffCount = data.prefixCount(atLeast: cutoff)
        }
    }
    private(set) var cutoffCount = 0
    @Published var selected: Int? {
        didSet { if selected != oldValue { showCountry = false } }
    }
    @Published var focused: Int?
    @Published var showCountry = false

    @Published var searchOpen = false
    @Published var settingsOpen = false
    @Published var query = "" { didSet { runSearch() } }
    @Published private(set) var results: [Int] = []

    @Published private(set) var histogram: [Int] = Array(repeating: 0, count: 16)

    // MARK: Sky
    /// The layers the user has switched on or off by hand. A layer with no entry follows its default:
    /// the Sun always shows, and the Moon, planets and stars show between sunset and sunrise.
    @Published private var skyChoices: [SkyLayer: Bool] = [:]
    /// Whether the Sun is down where the phone is.
    @Published private(set) var isNight = false
    /// The Sun's direction whether or not it is drawn: the Moon's lit side faces it.
    private(set) var sunDirection: SIMD3<Float>?
    /// Turns a star's catalogue direction into east, north, up right now; nil when the stars are switched off.
    private(set) var starsToLocal: simd_float3x3?
    /// The bodies switched on, with the direction to each in east, north, up. They cross the sky
    /// a quarter of a degree a minute, so this is worked out again every few seconds.
    private(set) var sky: [(body: SkyBody, direction: SIMD3<Float>)] = []
    private(set) var moonLitFraction = 0.5
    /// Bumped whenever `sky` changes, so the frame loop redraws a phone that is lying still.
    private(set) var skyVersion = 0
    private var skyTimer: Timer?

    // MARK: Guessing game
    @Published private(set) var guess: GuessState?
    /// While aiming: whether the centre of the screen looks into the ground, so a guess can be locked in.
    @Published private(set) var aimBelowHorizon = false
    /// The rounds played so far in this game, oldest first.
    @Published private(set) var guessRounds: [GuessResult] = []
    private(set) var difficulty = Difficulty.medium
    private var aimTrace = AimTrace()
    /// The latest line of sight, kept outside rounds too so a round starts knowing where the phone points.
    private var lastAim: SIMD3<Float>?
    private var askedTargets = Set<Int>()

    let usesMiles: Bool

    private let location = LocationSource()
    private var searchGeneration = 0

    init() {
        let d = UserDefaults.standard
        mapMode = d.object(forKey: "mapMode") == nil ? .full : MapMode(rawValue: d.integer(forKey: "mapMode")) ?? .full
        cutoff = d.object(forKey: "cutoff") == nil ? 1_000_000 : max(1_000, d.integer(forKey: "cutoff"))
        let region = Locale.current.region?.identifier ?? ""
        let lang = Locale.current.language.languageCode?.identifier ?? ""
        usesMiles = lang == "en" && ["US", "GB", "LR", "MM"].contains(region)
        for layer in SkyLayer.allCases where d.object(forKey: AppModel.key(layer)) != nil {
            skyChoices[layer] = d.bool(forKey: AppModel.key(layer))
        }
    }

    // MARK: Startup

    func start() {
        location.onFix = { [weak self] fix in self?.setFix(fix) }
        location.onStatus = { [weak self] fix, auth in
            self?.statusFix = fix
            self?.authorization = auth
        }
        location.start()
        loadData()
        skyTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshSky() }
        }
    }

    private static func key(_ layer: SkyLayer) -> String { "shows.\(layer.rawValue)" }

    /// Night mode shows the whole night sky whatever the switches say; the Sun keeps its own switch.
    func shows(_ layer: SkyLayer) -> Bool {
        (mapMode == .night && layer != .sun) || layer.isShown(choice: skyChoices[layer], night: isNight)
    }

    /// Whether night mode is holding a layer's switch on.
    func forcesOn(_ layer: SkyLayer) -> Bool { mapMode == .night && layer != .sun }

    /// The user's own choice for a layer, which is remembered and overrides its default from then on.
    func setShows(_ layer: SkyLayer, _ on: Bool) {
        skyChoices[layer] = on
        UserDefaults.standard.set(on, forKey: AppModel.key(layer))
        refreshSky()
    }

    /// Where the Sun, Moon and planets are right now, for the ones switched on.
    private func refreshSky() {
        guard let frame = localFrame else { return }
        let now = Date()
        let sun = Sky.direction(of: .sun, at: now, frame: frame)
        sunDirection = SIMD3<Float>(sun)
        // Published, so only touched when day turns to night or back.
        let night = Sky.isNight(sun: sun)
        if night != isNight { isNight = night }
        sky = SkyBody.allCases
            .filter { shows($0.layer) }
            .map { ($0, SIMD3<Float>(Sky.direction(of: $0, at: now, frame: frame))) }
        moonLitFraction = Sky.moonLitFraction(at: now)
        if shows(.stars) {
            let turn = Sky.starsToLocal(at: now, frame: frame)
            starsToLocal = simd_float3x3(columns: (SIMD3<Float>(turn.columns.0), SIMD3<Float>(turn.columns.1), SIMD3<Float>(turn.columns.2)))
        } else {
            starsToLocal = nil
        }
        #if DEBUG
        // `-demoSky 1` lines every body up due south to look at the drawings; `-demoMoonLit 0.3` sets the phase.
        let d = UserDefaults.standard
        if d.bool(forKey: "demoSky") {
            sky = sky.enumerated().map { i, mark in
                let bearing = (180 + Double(i % 3 - 1) * 9) * Double.pi / 180
                let elevation = (26 - Double(i / 3) * 9) * Double.pi / 180
                return (mark.body, SIMD3<Float>(Geo.direction(bearing: bearing, depression: -elevation)))
            }
        }
        if d.object(forKey: "demoMoonLit") != nil { moonLitFraction = d.double(forKey: "demoMoonLit") }
        #endif
        skyVersion += 1
    }

    /// Cities over 100k load first so the app starts at once; all 226,664 places load behind them.
    private func loadData() {
        Task.detached(priority: .userInitiated) {
            let regions = Regions.load()
            let globe = GlobeData.load()
            let stars = StarData.load()
            let top = CityData.load(resource: "top") ?? .empty
            await MainActor.run {
                self.regions = regions
                self.globe = globe
                self.stars = stars
                self.setData(top)
                PerfMonitor.shared.mark("top cities ready")
            }
            let full = CityData.load(resource: "cities") ?? top
            let searcher = CitySearch(data: full, regions: regions)
            let hist = AppModel.histogram(full)
            await MainActor.run {
                self.setData(full)
                self.searcher = searcher
                self.histogram = hist
                self.fullDataLoaded = true
                PerfMonitor.shared.mark("all places ready")
                self.runSearch()
                #if DEBUG
                self.applyDemoState()
                #endif
            }
        }
    }

    private func setData(_ newData: CityData) {
        data = newData
        cutoffCount = newData.prefixCount(atLeast: cutoff)
        if searcher == nil { searcher = CitySearch(data: newData, regions: regions) }
        recomputeGeometry()
    }

    private func setFix(_ f: Fix) {
        fix = f
        recomputeGeometry()
    }

    private func recomputeGeometry() {
        guard let fix else { return }
        let frame = LocalFrame(lat: fix.lat, lon: fix.lon)
        let unit = data.unit
        Task.detached(priority: .userInitiated) {
            let (dirs, far, km) = AppModel.geometry(frame: frame, unit: unit)
            await MainActor.run {
                // Ignore a result that a newer fix or larger dataset has overtaken.
                guard unit.count == self.data.count, self.fix.map({ $0.lat == frame.lat && $0.lon == frame.lon }) ?? false else { return }
                self.localFrame = frame
                self.directions = dirs
                self.far = far
                self.distanceKm = km
                self.geometryVersion += 1
                self.refreshSky()
                self.objectWillChange.send()
            }
        }
    }

    nonisolated static func geometry(frame: LocalFrame, unit: [SIMD3<Float>]) -> ([SIMD3<Float>], [Float], [Float]) {
        let o = SIMD3<Float>(frame.origin)
        let e = SIMD3<Float>(frame.east), n = SIMD3<Float>(frame.north), u = SIMD3<Float>(frame.up)
        var dirs = [SIMD3<Float>](repeating: .zero, count: unit.count)
        var far = [Float](repeating: 0, count: unit.count)
        var km = [Float](repeating: 0, count: unit.count)
        for i in 0..<unit.count {
            let p = unit[i]
            let v = p - o
            dirs[i] = SIMD3(simd_dot(v, e), simd_dot(v, n), simd_dot(v, u))
            let theta = atan2(simd_length(simd_cross(o, p)), simd_dot(o, p))
            far[i] = theta / .pi
            km[i] = theta * Float(Earth.radiusKm)
        }
        return (dirs, far, km)
    }

    // MARK: Histogram and slider

    /// The slider runs on a log scale from 10M on the left to 1k on the right.
    static let sliderMaxPop = 10_000_000.0
    static let sliderMinPop = 1_000.0
    nonisolated static let bins = 16

    static func population(atSlider t: Double) -> Int {
        let p = pow(10, log10(sliderMaxPop) - t * (log10(sliderMaxPop) - log10(sliderMinPop)))
        return roundTwoSignificant(p)
    }

    static func slider(forPopulation p: Int) -> Double {
        let l = log10(Double(max(p, 1)))
        return min(max((log10(sliderMaxPop) - l) / (log10(sliderMaxPop) - log10(sliderMinPop)), 0), 1)
    }

    static func roundTwoSignificant(_ x: Double) -> Int {
        guard x > 0 else { return 0 }
        let mag = pow(10, floor(log10(x)) - 1)
        return Int((x / mag).rounded() * mag)
    }

    nonisolated static func histogram(_ data: CityData) -> [Int] {
        var bins = [Int](repeating: 0, count: Self.bins)
        let hi = log10(10_000_000.0), lo = log10(1_000.0)
        for p in data.population where p >= 1_000 {
            let t = (hi - log10(Double(p))) / (hi - lo)
            bins[min(max(Int(t * Double(Self.bins)), 0), Self.bins - 1)] += 1
        }
        return bins
    }

    // MARK: Selection and focus

    func select(_ index: Int?) {
        selected = index
    }

    func focus(_ index: Int?) {
        focused = index
        if let index { selected = index }
    }

    func toggleFocusOnSelected() {
        guard let s = selected else { return }
        focused = focused == s ? nil : s
    }

    // MARK: Guessing game

    /// A round needs to know where you are and where every city is.
    var canPlay: Bool { localFrame != nil && data.count > 0 && distanceKm.count == data.count }

    /// The city being looked for, once a round is under way.
    var guessTarget: Int? {
        switch guess {
        case .aiming(let target): return target
        case .revealed(let result): return result.target
        default: return nil
        }
    }

    /// The map is hidden while aiming and always shown for the reveal; otherwise it is the user's choice.
    var shownMapMode: MapMode {
        switch guess {
        case .aiming: return .none
        case .revealed: return .full
        default: return mapMode
        }
    }

    /// The one city the overlay singles out: the revealed target, the tutorial's target while aiming,
    /// or the city in focus mode.
    var shownFocus: Int? {
        switch guess {
        case .aiming(let target): return difficulty.guided ? target : nil
        case .revealed(let result): return result.target
        default: return focused
        }
    }

    /// While aiming the screen is bare but for the crosshair.
    var hidesSky: Bool {
        if case .aiming = guess { return true }
        return false
    }

    /// Night mode leaves only a city that was searched for.
    var hidesCities: Bool { hidesSky || shownMapMode == .night }

    func toggleGuessMenu() {
        if guess == .choosing {
            guess = nil
        } else if guess == nil, canPlay {
            searchOpen = false
            settingsOpen = false
            guess = .choosing
        }
    }

    /// Which round is on screen, counting from 1.
    var guessRoundNumber: Int {
        if case .aiming = guess { return guessRounds.count + 1 }
        return guessRounds.count
    }

    var guessIsLastRound: Bool { guessRounds.count >= GuessGame.rounds }

    var guessTotal: Int { guessRounds.reduce(0) { $0 + $1.points } }

    /// What the share sheet sends: the total, each city with its miss, and a link to the app.
    var guessShareText: String {
        var lines = ["I scored \(guessTotal)/\(GuessGame.rounds * GuessGame.maxPoints) pointing at cities straight through the Earth (\(difficulty.title.lowercased()))."]
        lines.append("")
        for round in guessRounds where round.target < data.count {
            let miss = distanceParts(km: round.missKm)
            lines.append("\(flagEmoji(data.country[round.target])) \(data.names[round.target]): \(miss.number) \(miss.unit) off, \(round.points) pts")
        }
        lines.append("")
        lines.append(GuessGame.shareURL)
        return lines.joined(separator: "\n")
    }

    /// A game is `GuessGame.rounds` cities at one difficulty.
    func startGuessing(_ difficulty: Difficulty) {
        self.difficulty = difficulty
        guessRounds = []
        nextGuess()
    }

    /// After a reveal: the next city, or the final score once every round is played.
    func advanceGuessing() {
        guard case .revealed = guess else { return }
        if guessIsLastRound { guess = .finished } else { nextGuess() }
    }

    private func nextGuess() {
        var rng = SystemRandomNumberGenerator()
        guard canPlay, let target = GuessGame.pickTarget(data: data, distanceKm: distanceKm, difficulty: difficulty,
                                                         excluding: askedTargets, using: &rng) else {
            guess = nil
            return
        }
        askedTargets.insert(target)
        searchOpen = false
        settingsOpen = false
        focused = nil
        selected = nil
        aimTrace.clear()
        aimBelowHorizon = lastAim.map { $0.z < -GuessGame.minDip } ?? false
        guess = .aiming(target: target)
    }

    /// Called every frame with the direction the centre of the screen looks along, in east/north/up.
    func noteAim(_ aim: SIMD3<Float>, at time: CFTimeInterval) {
        lastAim = aim
        guard case .aiming = guess else { return }
        aimTrace.add(aim, at: time)
        // A little hysteresis so the button does not flicker with the phone held on the horizon.
        let ok = aim.z < -GuessGame.minDip * (aimBelowHorizon ? 1 : 2)
        if ok != aimBelowHorizon { aimBelowHorizon = ok }
    }

    /// Score the guess on where the phone pointed just before the tap, falling back to where it points now.
    func lockIn() {
        guard case .aiming(let target) = guess, let frame = localFrame, target < data.count else { return }
        let aims = [aimTrace.aim(before: CACurrentMediaTime()), aimTrace.latest].compactMap { $0 }
        guard let point = aims.lazy.compactMap({ GuessGame.exitPoint(frame: frame, aim: $0) }).first else { return }
        let result = GuessGame.result(target: target, point: point, data: data)
        guessRounds.append(result)
        guess = .revealed(result)
    }

    /// From the tutorial's final score: back to the menu to pick a real game.
    func chooseGuessDifficulty() {
        guess = .choosing
    }

    func endGuessing() {
        guess = nil
    }

    // MARK: Search

    private func runSearch() {
        let q = query
        searchGeneration += 1
        let gen = searchGeneration
        guard let searcher, !q.trimmingCharacters(in: .whitespaces).isEmpty else { results = []; return }
        Task.detached(priority: .userInitiated) {
            let r = searcher.search(q)
            await MainActor.run {
                guard gen == self.searchGeneration else { return }
                self.results = r
            }
        }
    }

    func pickResult(_ index: Int) {
        searchOpen = false
        query = ""
        focus(index)
    }

    #if DEBUG
    /// Debug builds only: open a UI state from launch arguments, for screenshots without touch input.
    /// `-demoSelect Tokyo`, `-demoFocus Paris`, `-demoSearch paris`, `-demoSettings 1`,
    /// `-demoGuess menu|easy|medium|hard`, `-demoGuessReveal 1` to lock the guess in after a moment,
    /// and `-demoGuessFinish 1` to play every round the same way and show the final score.
    private func applyDemoState() {
        let d = UserDefaults.standard
        func find(_ name: String) -> Int? { searcher?.search(name, limit: 1).first }
        if let n = d.string(forKey: "demoSelect"), let i = find(n) { select(i) }
        if let n = d.string(forKey: "demoFocus"), let i = find(n) { focus(i) }
        if let q = d.string(forKey: "demoSearch") { searchOpen = true; query = q }
        if d.bool(forKey: "demoSettings") { settingsOpen = true }
        if d.bool(forKey: "demoFlag") { showCountry = true }
        if let g = d.string(forKey: "demoGuess") {
            Task {
                // The directions to every place are worked out a moment after the data arrives.
                while !canPlay { try? await Task.sleep(nanoseconds: 100_000_000) }
                if let level = Difficulty.allCases.first(where: { $0.title.lowercased() == g }) {
                    startGuessing(level)
                } else {
                    toggleGuessMenu()
                }
                if d.bool(forKey: "demoGuessFinish") {
                    while guess != .finished && guess != .choosing {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        lockIn()
                        advanceGuessing()
                    }
                }
                guard d.bool(forKey: "demoGuessReveal") else { return }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                lockIn()
            }
        }
    }
    #endif

    // MARK: Formatting

    private static let integer: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    func distanceParts(_ index: Int) -> (number: String, unit: String)? {
        guard index < distanceKm.count else { return nil }
        return distanceParts(km: Double(distanceKm[index]))
    }

    func distanceParts(km: Double) -> (number: String, unit: String) {
        let value = usesMiles ? km / 1.609344 : km
        let rounded = value < 10 ? (value * 10).rounded() / 10 : value.rounded()
        let s = value < 10 ? String(format: "%.1f", rounded) : (AppModel.integer.string(from: NSNumber(value: rounded)) ?? "\(Int(rounded))")
        return (s, usesMiles ? "mi" : "km")
    }

    func distanceText(_ index: Int) -> String {
        guard let p = distanceParts(index) else { return "" }
        return "\(p.number) \(p.unit)"
    }

    static func compactPopulation(_ p: Int) -> String {
        let x = Double(p)
        func fmt(_ v: Double, _ suffix: String) -> String {
            let s = v >= 100 ? String(format: "%.0f", v) : v >= 10 ? String(format: "%.0f", v) : String(format: "%.1f", v)
            return s + suffix
        }
        if x >= 1_000_000_000 { return fmt(x / 1_000_000_000, "B") }
        if x >= 1_000_000 { return fmt(x / 1_000_000, "M") }
        if x >= 1_000 { return fmt(x / 1_000, "k") }
        return "\(p)"
    }

    func populationText(_ index: Int) -> String {
        AppModel.integer.string(from: NSNumber(value: data.population[index])) ?? "\(data.population[index])"
    }

    func subtitle(_ index: Int) -> String {
        let country = regions.countryName(data.country[index])
        if let r = regionName(index) { return "\(r), \(country)" }
        return country
    }

    /// The state or province a place is in, unless it is unknown or only repeats the place's own name.
    func regionName(_ index: Int) -> String? {
        guard let r = regions.regionName(data.country[index], data.admin1[index]), r != data.names[index] else { return nil }
        return r
    }

    /// One line for the settings panel saying where the GPS fix came from.
    var gpsStatus: String {
        switch authorization {
        case .denied, .restricted:
            return statusFix.map { "Location off · using fix from \(Self.age($0.time))" } ?? "Location access is off in Settings"
        default:
            guard let f = statusFix else { return "Waiting for GPS…" }
            let pos = String(format: "%.2f°, %.2f°", f.lat, f.lon)
            if f.saved { return "Last GPS fix, \(Self.age(f.time)) · \(pos)" }
            return "GPS ±\(Int(f.accuracy.rounded())) m · \(pos)"
        }
    }

    private static func age(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}
