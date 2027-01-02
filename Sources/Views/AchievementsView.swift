import AppKit
import SwiftUI

enum AchievementCategory: String, CaseIterable, Identifiable {
    case story = "Story"
    case activities = "Activities & Heists"
    case strangers = "Strangers & Freaks"
    case collectibles = "Collectibles & World"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .story: return "book.closed.fill"
        case .activities: return "flag.checkered"
        case .strangers: return "person.2.fill"
        case .collectibles: return "map.fill"
        }
    }
}

enum AchievementTier: String {
    case mythic = "Mythic"
    case gold = "Gold"
    case silver = "Silver"
    case bronze = "Bronze"

    func displayName(for platform: AchievementPlatform) -> String {
        switch self {
        case .mythic: return platform == .ps5 ? "Platinum" : "Mythic"
        case .gold: return "Gold"
        case .silver: return "Silver"
        case .bronze: return "Bronze"
        }
    }

    func displayColor(for platform: AchievementPlatform) -> Color {
        switch self {
        case .mythic: return platform == .ps5 ? Color(red: 0.70, green: 0.84, blue: 1.0) : Color(red: 0.72, green: 0.56, blue: 1.0)
        case .gold: return Color(red: 0.96, green: 0.76, blue: 0.24)
        case .silver: return Color(red: 0.74, green: 0.78, blue: 0.84)
        case .bronze: return Color(red: 0.80, green: 0.52, blue: 0.32)
        }
    }

    var color: Color {
        displayColor(for: AchievementPlatform.current)
    }
}

struct AchievementItem: Identifiable, Hashable {
    let id: String
    let title: String
    let description: String
    let gamerscore: Int
    let tier: AchievementTier
    let category: AchievementCategory
    let hidden: Bool

    /// Bundled artwork name inside `Resources/rpc/assets/<name>.png`.
    var artworkName: String {
        switch id {
        case "vice_got_a_price": return "gtavi_1"
        case "a_long_road": return "gtavi_2"
        case "you_gotta_know": return "gtavi_4"
        case "just_like_paradise": return "region_leonida_keys"
        case "paradise_lost": return "region_grassrivers"
        case "chapter_2": return "region_port_gellhorn"
        case "vice_city_baby": return "region_vice_city"
        case "top_of_the_world": return "region_mount_kalaga"
        case "trust": return "together"
        case "break_the_bank", "maximum_withdrawal": return "gtavi_3"
        case "family_matters": return "lucia"
        case "personal_best": return "together"
        case "stick_fiddler": return "game_time_jackers"
        case "the_goodtime_state": return "region_ambrosia"
        case "whip_it_good", "cunning_stunts", "earn_cash_not_kudos": return "gtavi_2"
        case "baited_my_tackle", "fair_game": return "region_grassrivers"
        case "positive_mental_attitude": return "region_mount_kalaga"
        case "hi_jacked", "catch_me_if_you_can": return "region_vice_city"
        case "snow_storm": return "region_mount_kalaga"
        default:
            switch category {
            case .story: return "gtavi_1"
            case .activities: return "jason"
            case .strangers: return "lucia"
            case .collectibles: return "region_vice_city"
            }
        }
    }
}

enum AchievementCatalog {
    /// Verified Xbox achievements pulled from published GTA VI achievement guides.
    static let all: [AchievementItem] = [
        // Story Progression & Completion
        .init(id: "vice_got_a_price", title: "Vice Got a Price!", description: "Congratulations! You're a Leonida Legend. Unlock all other achievements.", gamerscore: 0, tier: .mythic, category: .story, hidden: false),
        .init(id: "a_long_road", title: "A Long Road", description: "Attain 100% Completion.", gamerscore: 100, tier: .gold, category: .story, hidden: false),
        .init(id: "you_gotta_know", title: "You Gotta Know When to Get Off", description: "Complete the final mission.", gamerscore: 50, tier: .gold, category: .story, hidden: true),
        .init(id: "just_like_paradise", title: "Just Like Paradise", description: "Complete Gone Fishing.", gamerscore: 5, tier: .bronze, category: .story, hidden: true),
        .init(id: "paradise_lost", title: "Paradise Lost", description: "Complete Chapter 1.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "chapter_2", title: "T**s Ass Drug Money", description: "Complete Chapter 2.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "vice_city_baby", title: "Vice City, Baby!", description: "Complete Chapter 3.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "top_of_the_world", title: "Top of the World, Ma", description: "Complete Chapter 4.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "trust", title: "Trust", description: "Complete Breakfast Run.", gamerscore: 10, tier: .bronze, category: .story, hidden: true),
        .init(id: "break_the_bank", title: "Break the Bank", description: "Complete The Cartel Heist.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "family_matters", title: "Family Matters", description: "Complete Child's Play.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "dwnfall", title: "DWNFALL", description: "Complete Headliners.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "hi_jacked", title: "Hi-Jacked", description: "Complete VCIA Takedown.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),
        .init(id: "snow_storm", title: "Snow Storm", description: "Complete Operation Savage Glory.", gamerscore: 20, tier: .bronze, category: .story, hidden: true),

        // Activities & Heists
        .init(id: "cunning_stunts", title: "Cunning Stunts", description: "Complete 250 Stunts.", gamerscore: 40, tier: .silver, category: .activities, hidden: false),
        .init(id: "the_shootist", title: "The Shootist", description: "Earn a gold medal in all Shooting Range challenges.", gamerscore: 40, tier: .silver, category: .activities, hidden: false),
        .init(id: "maximum_withdrawal", title: "Maximum Withdrawal", description: "Rob 5 Bank Vaults and escape.", gamerscore: 40, tier: .silver, category: .activities, hidden: false),
        .init(id: "master_of_none", title: "Master of None", description: "Try each type of activity once.", gamerscore: 20, tier: .bronze, category: .activities, hidden: false),
        .init(id: "top_fun", title: "Top Fun", description: "Win a Top Fun Drone Race at every location.", gamerscore: 15, tier: .bronze, category: .activities, hidden: false),
        .init(id: "earn_cash_not_kudos", title: "Earn Cash, Not Kudos", description: "Win 20 different races.", gamerscore: 20, tier: .bronze, category: .activities, hidden: false),
        .init(id: "baited_my_tackle", title: "Baited My Tackle", description: "Beat Cal in a fishing challenge.", gamerscore: 15, tier: .bronze, category: .activities, hidden: false),
        .init(id: "stick_fiddler", title: "Stick Fiddler", description: "Complete an arcade game.", gamerscore: 15, tier: .bronze, category: .activities, hidden: false),
        .init(id: "a_classic_blitz_play", title: "A Classic Blitz Play", description: "Rob an Armored Truck and escape.", gamerscore: 15, tier: .bronze, category: .activities, hidden: false),
        .init(id: "capital_offense", title: "Capital Offense", description: "Smash your way out of a vehicle showroom in classic style.", gamerscore: 15, tier: .bronze, category: .activities, hidden: true),
        .init(id: "catch_me_if_you_can", title: "Catch Me If You Can", description: "Make an unscheduled departure at VCIA.", gamerscore: 15, tier: .bronze, category: .activities, hidden: true),
        .init(id: "challenging_tank", title: "Challenging Tank", description: "Kinda hot in these Rhinos.", gamerscore: 15, tier: .bronze, category: .activities, hidden: true),
        .init(id: "dime_on_the_dollar", title: "Dime on the Dollar", description: "Earn $250,000 laundering Marked Bills through your contacts.", gamerscore: 20, tier: .bronze, category: .activities, hidden: false),
        .init(id: "one_last_thing", title: "One Last Thing", description: "Complete 50 Challenges.", gamerscore: 20, tier: .bronze, category: .activities, hidden: false),

        // Strangers & Freaks
        .init(id: "strangers_and_freaks", title: "Strangers & Freaks", description: "Complete 8 mission strands for strangers across the state of Leonida.", gamerscore: 30, tier: .silver, category: .strangers, hidden: false),
        .init(id: "road_to_rehab", title: "Road to Rehabilitation", description: "Complete the final mission for Andy.", gamerscore: 15, tier: .bronze, category: .strangers, hidden: true),
        .init(id: "no_boat_accident", title: "This Was No Boat Accident", description: "Complete the final mission for Kenton.", gamerscore: 15, tier: .bronze, category: .strangers, hidden: true),
        .init(id: "the_lone_rider", title: "The Lone Rider", description: "Complete the final mission for Billy.", gamerscore: 15, tier: .bronze, category: .strangers, hidden: true),
        .init(id: "supply_and_demand", title: "Supply & Demand", description: "Complete the final mission for Randy.", gamerscore: 15, tier: .bronze, category: .strangers, hidden: true),
        .init(id: "spin_on_this", title: "Spin On This!", description: "Complete the final mission for Tyrone.", gamerscore: 15, tier: .bronze, category: .strangers, hidden: true),
        .init(id: "fair_game", title: "Fair Game", description: "Hunt a unique animal for Bret.", gamerscore: 15, tier: .bronze, category: .strangers, hidden: true),

        // Collectibles & Exploration
        .init(id: "dont_touch_my_deck", title: "Don't Touch My Deck", description: "Complete 3 Collectible Card sets.", gamerscore: 30, tier: .silver, category: .collectibles, hidden: false),
        .init(id: "you_wainker", title: "You WAiNKer!", description: "WAiNK It at 100 locations.", gamerscore: 30, tier: .silver, category: .collectibles, hidden: false),
        .init(id: "positive_mental_attitude", title: "Positive Mental Attitude", description: "Meditate at every spot across Leonida.", gamerscore: 15, tier: .bronze, category: .collectibles, hidden: false),
        .init(id: "whip_it_good", title: "Whip It Good", description: "Discover 100 vehicles.", gamerscore: 15, tier: .bronze, category: .collectibles, hidden: false),
        .init(id: "the_goodtime_state", title: "The Goodtime State", description: "Fully explore the map of Leonida.", gamerscore: 20, tier: .bronze, category: .collectibles, hidden: false),
        .init(id: "little_boxes", title: "Little Boxes", description: "Purchase all garage properties.", gamerscore: 15, tier: .bronze, category: .collectibles, hidden: false),
        .init(id: "personal_best", title: "Personal Best", description: "Reach peak stat levels for both Jason and Lucia.", gamerscore: 15, tier: .bronze, category: .collectibles, hidden: true),
    ]

    static var totalGamerscore: Int { all.reduce(0) { $0 + $1.gamerscore } }
}

final class AchievementStore: ObservableObject {
    static let shared = AchievementStore()
    private static let legacyKey = "unlockedAchievementsV1"
    private static let xboxKey = "unlockedAchievementsXboxV1"
    private static let ps5Key = "unlockedAchievementsPS5V1"
    private static let vehiclesKey = "achVehiclesV1"
    private static let regionsKey = "achRegionsV1"
    private static let statsKey = "achStatsV1"

    private static func storageKey(for platform: AchievementPlatform) -> String {
        platform == .ps5 ? ps5Key : xboxKey
    }

    private var activeKey: String { Self.storageKey(for: AchievementPlatform.current) }

    /// Maps achievement ID -> ISO8601 unlock timestamp string for the *active* platform only.
    @Published private(set) var unlocked: [String: String] = [:]
    @Published private(set) var discoveredVehicles: Set<String> = []
    @Published private(set) var visitedRegions: Set<String> = []
    @Published private(set) var maxSpeedMph: Int = 0
    @Published private(set) var maxWanted: Int = 0
    @Published private(set) var liveHookConnected = false
    @Published private(set) var lastVehicleName = ""
    @Published private(set) var lastRegionName = ""
    @Published private(set) var saveCompletionPct: Double? = nil
    @Published private(set) var saveMissionName: String = ""
    @Published private(set) var lastSyncNote: String = ""

    private var hookTimer: Timer?
    private var modsDirProvider: (() -> URL?)?
    private var lastTelemetryMtime: Date?
    private var lastSaveMtime: Date?
    private var lastSaveCheckAt: Date = .distantPast

    // Ordered smallest / most specific first so overlapping bounding boxes don't swallow smaller regions.
    private static let majorRegions: [(id: String, name: String, minX: Double, maxX: Double, minY: Double, maxY: Double)] = [
        ("leonida_keys", "Leonida Keys", -6214, -4212, -2455, -1142),
        ("vice_city", "Vice City", -5119, 2573, -4312, 3373),
        ("ambrosia", "Ambrosia", -2840, 1186, 1250, 6697),
        ("mount_kalaga", "Mount Kalaga", -8589, -316, 5267, 9655),
        ("port_gellhorn", "Port Gellhorn", -9738, -2137, 54, 6002),
        ("grassrivers", "Grassrivers", -9158, 271, -8167, 1481),
    ]

    static let totalMajorRegions = majorRegions.count

    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private init() {
        let ud = UserDefaults.standard
        // One-time migration from the shared legacy key into Xbox storage.
        if ud.dictionary(forKey: Self.xboxKey) == nil,
           let legacy = ud.dictionary(forKey: Self.legacyKey) as? [String: String] {
            ud.set(legacy, forKey: Self.xboxKey)
        }
        if let saved = ud.dictionary(forKey: activeKey) as? [String: String] {
            unlocked = saved
        }
        if let vehicles = ud.stringArray(forKey: Self.vehiclesKey) {
            discoveredVehicles = Set(vehicles)
        }
        if let regions = ud.stringArray(forKey: Self.regionsKey) {
            visitedRegions = Set(regions)
        }
        if let stats = ud.dictionary(forKey: Self.statsKey) {
            maxSpeedMph = stats["maxSpeedMph"] as? Int ?? 0
            maxWanted = stats["maxWanted"] as? Int ?? 0
        }
    }

    /// Switches the single active tracking platform and loads its isolated progress store.
    func switchPlatform(to next: AchievementPlatform) {
        let ud = UserDefaults.standard
        ud.set(unlocked, forKey: activeKey)
        ud.set(next.rawValue, forKey: "achievementPlatform")
        unlocked = (ud.dictionary(forKey: Self.storageKey(for: next)) as? [String: String]) ?? [:]
        lastSyncNote = "Switched tracking to \(next.label). Only \(next.label) \(next == .ps5 ? "trophies" : "achievements") will update from now on."
    }

    /// Connects to ViceHook's live ViceLua telemetry (`mods/scripts/lml_rpc/telemetry.json`)
    /// to auto-track vehicles, regions, speed, and wanted level with zero extra game overhead.
    func startLiveHook(modsDirProvider: @escaping () -> URL?) {
        self.modsDirProvider = modsDirProvider
        _ = syncFromSaves(SavesView.savesRoot)
        hookTimer?.invalidate()
        pollTelemetry()
        hookTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.pollTelemetry()
        }
    }

    /// Scans all WinMac `ASAV` save headers (read-only) to backfill progress from before
    /// Leonida Mod Loader started tracking achievements.
    @discardableResult
    func syncFromSaves(_ root: URL, playSound: Bool = false) -> Int {
        var bestPct: Double? = nil
        var bestDate = Date.distantPast
        var bestMission = ""
        var seenMissions: [String] = []
        var scannedCount = 0

        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
        while let file = walker?.nextObject() as? URL {
            guard file.lastPathComponent == "0", file.path.contains("/SARC"),
                  let fh = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? fh.close() }
            guard let header = try? fh.read(upToCount: 0x164), header.count >= 0x160 else { continue }
            let bytes = [UInt8](header)
            guard Array(bytes[0..<4]) == Array("ASAV".utf8) else { continue }
            scannedCount += 1

            var units: [UInt16] = []
            for i in stride(from: 0x28, to: 0x120, by: 2) {
                let unit = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
                if unit == 0 { break }
                units.append(unit)
            }
            let mission = String(decoding: units, as: UTF16.self)
                .replacingOccurrences(of: "^\\s*\\(Autosave\\)\\s*", with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !mission.isEmpty { seenMissions.append(mission.lowercased()) }

            let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[0x158 + $1]) << (8 * $1) }
            let pct = Double(Float(bitPattern: bits))
            let modDate = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modDate > (lastSaveMtime ?? .distantPast) {
                lastSaveMtime = modDate
            }
            if pct >= 0, pct <= 100 {
                if bestPct == nil || pct > bestPct! || (pct == bestPct! && modDate > bestDate) {
                    bestPct = pct
                    bestDate = modDate
                    bestMission = mission
                }
            }
        }

        if let bestPct {
            saveCompletionPct = (bestPct * 100).rounded() / 100
        }
        if !bestMission.isEmpty {
            saveMissionName = bestMission
        }

        var newlyUnlockedIDs: [String] = []
        func unlockIfNeeded(_ id: String) {
            if unlocked[id] == nil {
                unlocked[id] = formatter.string(from: Date())
                newlyUnlockedIDs.append(id)
            }
        }

        // Exact mission name matches found inside any save slot header.
        let missionMap: [(needle: String, id: String)] = [
            ("gone fishing", "just_like_paradise"),
            ("breakfast run", "trust"),
            ("cartel heist", "break_the_bank"),
            ("child's play", "family_matters"),
            ("headliners", "dwnfall"),
            ("vcia takedown", "hi_jacked"),
            ("operation savage glory", "snow_storm"),
        ]
        for m in seenMissions {
            for entry in missionMap where m.contains(entry.needle) {
                unlockIfNeeded(entry.id)
            }
        }

        // Seeing a Chapter 3 mission proves Chapters 1 & 2 (incl. Breakfast Run) are complete.
        let chapter3Missions = ["dubious provenance", "top billing", "mami knows best"]
        let inOrPastChapter3 = seenMissions.contains { m in chapter3Missions.contains { m.contains($0) } }

        // Backfill guaranteed story milestones from the highest readable completion %.
        if let pct = saveCompletionPct {
            if pct >= 10 { unlockIfNeeded("just_like_paradise") }
            if pct >= 15 { unlockIfNeeded("paradise_lost") }
            if pct >= 30 || inOrPastChapter3 {
                unlockIfNeeded("trust")      // Breakfast Run (Chapter 2)
                unlockIfNeeded("chapter_2")  // Complete Chapter 2
            }
            if pct >= 55 {
                unlockIfNeeded("vice_city_baby") // Complete Chapter 3
                unlockIfNeeded("break_the_bank") // Complete The Cartel Heist
            }
            if pct >= 70 { unlockIfNeeded("top_of_the_world") }
            if pct >= 100 { unlockIfNeeded("a_long_road") }
        } else if inOrPastChapter3 {
            unlockIfNeeded("just_like_paradise")
            unlockIfNeeded("paradise_lost")
            unlockIfNeeded("trust")
            unlockIfNeeded("chapter_2")
        }

        // Mission-specific follow-ups (covers autosaves that already moved past the mission).
        if seenMissions.contains(where: { $0.contains("another life") }) {
            unlockIfNeeded("break_the_bank")
        }

        if !newlyUnlockedIDs.isEmpty {
            UserDefaults.standard.set(unlocked, forKey: activeKey)
            if playSound, let newestID = newlyUnlockedIDs.last,
               let item = AchievementCatalog.all.first(where: { $0.id == newestID }) {
                let platform = AchievementPlatform.current
                Task { @MainActor in
                    AchievementToast.shared.show(
                        title: item.title,
                        gamerscore: item.gamerscore,
                        tierName: item.tier.displayName(for: platform),
                        tierColor: item.tier.displayColor(for: platform),
                        artworkName: item.artworkName,
                        platform: platform
                    )
                }
            }
            lastSyncNote = "Scanned \(scannedCount) save\(scannedCount == 1 ? "" : "s") — unlocked \(newlyUnlockedIDs.count) achievement\(newlyUnlockedIDs.count == 1 ? "" : "s") (\(String(format: "%.1f", saveCompletionPct ?? 0))%)."
        } else if let pct = saveCompletionPct {
            lastSyncNote = "Scanned \(scannedCount) save\(scannedCount == 1 ? "" : "s") (\(String(format: "%.1f", pct))%) — no new story unlocks found (save body is encrypted)."
        } else {
            lastSyncNote = "No readable ASAV save files found."
        }
        return newlyUnlockedIDs.count
    }

    private func checkForNewAutosave() {
        let splitRoot = SavesView.savesRoot.deletingLastPathComponent().appendingPathComponent("SplitScreenSaves", isDirectory: true)
        let roots = [SavesView.savesRoot, splitRoot]
        var newest = Date.distantPast
        var newestRoot: URL?
        for root in roots {
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
            while let file = walker?.nextObject() as? URL {
                guard file.lastPathComponent == "0", file.path.contains("/SARC"),
                      let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                if date > newest {
                    newest = date
                    newestRoot = root
                }
            }
        }
        guard let targetRoot = newestRoot else { return }
        if let prev = lastSaveMtime, newest > prev {
            _ = syncFromSaves(targetRoot, playSound: true)
        } else if lastSaveMtime == nil, newest > Date.distantPast {
            _ = syncFromSaves(targetRoot, playSound: false)
        }
    }

    func pollTelemetry() {
        let now = Date()
        if now.timeIntervalSince(lastSaveCheckAt) >= 12.0 {
            lastSaveCheckAt = now
            checkForNewAutosave()
        }
        guard let mods = modsDirProvider?() else {
            if liveHookConnected { liveHookConnected = false }
            return
        }
        let file = mods.appendingPathComponent("scripts/lml_rpc/telemetry.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let mtime = attrs[.modificationDate] as? Date else {
            if liveHookConnected { liveHookConnected = false }
            return
        }
        let fresh = Date().timeIntervalSince(mtime) < 15
        if liveHookConnected != fresh {
            liveHookConnected = fresh
        }
        guard mtime != lastTelemetryMtime,
              let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        lastTelemetryMtime = mtime

        let inWorld = (json["in_world"] as? Bool) ?? false
        guard inWorld else { return }

        var dirtyStats = false
        let inVehicle = (json["in_vehicle"] as? Bool) ?? false
        if inVehicle {
            let model = (json["vehicle_model"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (json["vehicle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = !model.isEmpty && model != "0x0" ? model : name
            if !key.isEmpty && !discoveredVehicles.contains(key) {
                discoveredVehicles.insert(key)
                UserDefaults.standard.set(Array(discoveredVehicles), forKey: Self.vehiclesKey)
                if discoveredVehicles.count >= 100 {
                    autoUnlock("whip_it_good")
                }
            }
            if !name.isEmpty { lastVehicleName = name }
        }

        if let x = json["x"] as? Double, let y = json["y"] as? Double {
            if let region = Self.majorRegions.first(where: {
                x >= $0.minX && x <= $0.maxX && y >= $0.minY && y <= $0.maxY
            }) {
                lastRegionName = region.name
                if !visitedRegions.contains(region.id) {
                    visitedRegions.insert(region.id)
                    UserDefaults.standard.set(Array(visitedRegions), forKey: Self.regionsKey)
                    if visitedRegions.count >= Self.majorRegions.count {
                        autoUnlock("the_goodtime_state")
                    }
                }
            }
        }

        if let mph = (json["speed_mph"] as? NSNumber)?.intValue, mph > maxSpeedMph, mph < 400 {
            maxSpeedMph = mph
            dirtyStats = true
        }
        if let wanted = (json["wanted_level"] as? NSNumber)?.intValue, wanted > maxWanted, wanted <= 6 {
            maxWanted = wanted
            dirtyStats = true
        }
        if dirtyStats {
            UserDefaults.standard.set([
                "maxSpeedMph": maxSpeedMph,
                "maxWanted": maxWanted,
            ], forKey: Self.statsKey)
        }
    }

    private func autoUnlock(_ id: String) {
        guard unlocked[id] == nil else { return }
        unlocked[id] = formatter.string(from: Date())
        UserDefaults.standard.set(unlocked, forKey: activeKey)
        if let item = AchievementCatalog.all.first(where: { $0.id == id }) {
            let platform = AchievementPlatform.current
            Task { @MainActor in
                AchievementToast.shared.show(
                    title: item.title,
                    gamerscore: item.gamerscore,
                    tierName: item.tier.displayName(for: platform),
                    tierColor: item.tier.displayColor(for: platform),
                    artworkName: item.artworkName,
                    platform: platform
                )
            }
        } else {
            NSSound(named: "Glass")?.play()
        }
    }

    func progressText(for id: String) -> String? {
        switch id {
        case "whip_it_good":
            return "\(discoveredVehicles.count) / 100 vehicles driven"
        case "the_goodtime_state":
            return "\(visitedRegions.count) / \(Self.majorRegions.count) regions visited"
        default:
            return nil
        }
    }

    func progressValue(for id: String) -> Double? {
        switch id {
        case "whip_it_good":
            return min(Double(discoveredVehicles.count) / 100.0, 1.0)
        case "the_goodtime_state":
            return min(Double(visitedRegions.count) / Double(Self.majorRegions.count), 1.0)
        default:
            return nil
        }
    }

    var unlockedCount: Int {
        AchievementCatalog.all.filter { unlocked[$0.id] != nil }.count
    }

    var earnedGamerscore: Int {
        AchievementCatalog.all.reduce(0) { total, item in
            total + (unlocked[item.id] != nil ? item.gamerscore : 0)
        }
    }

    func isUnlocked(_ id: String) -> Bool {
        unlocked[id] != nil
    }

    func toggle(_ id: String) {
        if unlocked[id] != nil {
            unlocked.removeValue(forKey: id)
        } else {
            unlocked[id] = formatter.string(from: Date())
            if let item = AchievementCatalog.all.first(where: { $0.id == id }) {
                let platform = AchievementPlatform.current
                Task { @MainActor in
                    AchievementToast.shared.show(
                        title: item.title,
                        gamerscore: item.gamerscore,
                        tierName: item.tier.displayName(for: platform),
                        tierColor: item.tier.displayColor(for: platform),
                        artworkName: item.artworkName,
                        platform: platform
                    )
                }
            }
        }
        UserDefaults.standard.set(unlocked, forKey: activeKey)
    }

    func resetAll() {
        unlocked.removeAll()
        UserDefaults.standard.set(unlocked, forKey: activeKey)
    }

    func formattedDate(for id: String) -> String? {
        guard let raw = unlocked[id], let date = formatter.date(from: raw) else { return nil }
        let display = DateFormatter()
        display.dateStyle = .medium
        display.timeStyle = .short
        return display.string(from: date)
    }
}

struct AchievementsView: View {
    @ObservedObject private var tracker = AchievementStore.shared
    @State private var search = ""
    @State private var filter = "all"
    @State private var showHidden = false
    @State private var confirmReset = false
    @AppStorage("seenAchievementsNotice") private var seenNotice = false
    @AppStorage("achievementPlatform") private var platformRaw = AchievementPlatform.xbox.rawValue
    @State private var showFirstOpenNotice = false
    @State private var pendingPlatform: AchievementPlatform? = nil

    private var platform: AchievementPlatform {
        AchievementPlatform(rawValue: platformRaw) ?? .xbox
    }

    private func earnedTrophies(_ tier: AchievementTier) -> Int {
        AchievementCatalog.all.filter { $0.tier == tier && tracker.isUnlocked($0.id) }.count
    }

    private func totalTrophies(_ tier: AchievementTier) -> Int {
        AchievementCatalog.all.filter { $0.tier == tier }.count
    }

    private var filtered: [AchievementItem] {
        AchievementCatalog.all.filter { item in
            if filter == "unlocked", !tracker.isUnlocked(item.id) { return false }
            if filter == "locked", tracker.isUnlocked(item.id) { return false }
            if let cat = AchievementCategory(rawValue: filter), item.category != cat { return false }
            if !search.isEmpty {
                let q = search.lowercased()
                let matchTitle = item.title.lowercased().contains(q)
                let matchDesc = (!item.hidden || showHidden || tracker.isUnlocked(item.id)) && item.description.lowercased().contains(q)
                if !matchTitle && !matchDesc { return false }
            }
            return true
        }
    }

    private var progress: Double {
        let total = max(AchievementCatalog.all.count, 1)
        return Double(tracker.unlockedCount) / Double(total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                platform == .ps5 ? "Trophies" : "Achievements",
                subtitle: platform == .ps5
                    ? "Track your PS5 trophy collection across Leonida."
                    : "Track your Xbox achievement progress and Gamerscore across Leonida."
            ) {
                HStack(spacing: 8) {
                    Picker("Platform", selection: Binding(
                        get: { platformRaw },
                        set: { nextRaw in
                            guard nextRaw != platformRaw,
                                  let next = AchievementPlatform(rawValue: nextRaw) else { return }
                            pendingPlatform = next
                        }
                    )) {
                        ForEach(AchievementPlatform.allCases) { p in
                            Text(p.label).tag(p.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 112)
                    .alert(
                        "Switch to \(pendingPlatform?.label ?? "PS5")?",
                        isPresented: Binding(
                            get: { pendingPlatform != nil },
                            set: { if !$0 { pendingPlatform = nil } }
                        )
                    ) {
                        Button("Switch Platform", role: .destructive) {
                            if let next = pendingPlatform {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    platformRaw = next.rawValue
                                    tracker.switchPlatform(to: next)
                                }
                            }
                            pendingPlatform = nil
                        }
                        Button("Keep \(platform.label)", role: .cancel) {
                            pendingPlatform = nil
                        }
                    } message: {
                        let next = pendingPlatform ?? .ps5
                        Text("You can only track one platform at a time — switching to \(next.label) pauses \(platform.label) tracking. Swapping back and forth could cause data loss, missed unlocks, or out-of-sync \(platform == .ps5 ? "trophies" : "achievements").")
                    }

                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            _ = tracker.syncFromSaves(SavesView.savesRoot, playSound: true)
                        }
                    } label: {
                        Label(platform == .ps5 ? "Sync Trophies" : "Get achievements from save", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        AchievementToast.shared.show(
                            title: "Trust — Breakfast Run",
                            gamerscore: 10,
                            tierName: AchievementTier.bronze.displayName(for: platform),
                            tierColor: AchievementTier.bronze.displayColor(for: platform),
                            artworkName: "together",
                            platform: platform
                        )
                    } label: {
                        Label("Test Popup", systemImage: "bell.badge")
                    }
                    .controlSize(.small)

                    Toggle("Show Hidden", isOn: $showHidden)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.caption.weight(.medium))

                    Button("Reset…", role: .destructive) {
                        confirmReset = true
                    }
                    .controlSize(.small)
                    .disabled(tracker.unlockedCount == 0)
                }
            }
            .alert("Reset All Achievements?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        tracker.resetAll()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This clears all \(tracker.unlockedCount) unlocked achievements in Leonida Mod Loader. Your game saves are not affected.")
            }
            .onAppear {
                if !seenNotice {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showFirstOpenNotice = true
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if showFirstOpenNotice {
                        HStack(spacing: 12) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Tracking starts from now")
                                    .font(.caption.weight(.semibold))
                                Text("Old achievements, such as cars, regions, and more, cannot be tracked accurately.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button("Got it") {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    seenNotice = true
                                    showFirstOpenNotice = false
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Theme.cardFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Theme.accent.opacity(0.28), lineWidth: 0.75)
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Gamerscore & completion summary
                    SectionSurface(padding: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center, spacing: 16) {
                                ZStack {
                                    Circle()
                                        .fill(Theme.brandGradient.opacity(0.18))
                                    Image(systemName: "trophy.fill")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                }
                                .frame(width: 46, height: 46)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("\(tracker.unlockedCount) / \(AchievementCatalog.all.count)")
                                            .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                        Text("unlocked")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text("\(Int((progress * 100).rounded()))% complete · \(AchievementCatalog.all.count - tracker.unlockedCount) remaining")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if platform == .ps5 {
                                    HStack(spacing: 10) {
                                        trophyCountPill(.mythic)
                                        trophyCountPill(.gold)
                                        trophyCountPill(.silver)
                                        trophyCountPill(.bronze)
                                    }
                                } else {
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("\(tracker.earnedGamerscore) G")
                                            .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(Theme.accent)
                                        Text("of \(AchievementCatalog.totalGamerscore) G tracked")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            ProgressView(value: progress)
                                .tint(Theme.accent)
                        }
                    }

                    InlineNotice(
                        tracker.liveHookConnected
                            ? "Live ViceLua hook active — auto-tracking vehicles, regions, top speed & wanted level from lml_rpc/telemetry.json. Save sync backfills story milestones from your ASAV save headers (read-only)."
                            : "Save sync reads your ASAV completion % & mission history to backfill past progress. Live ViceLua hook auto-tracks vehicles & regions once you're in-game.",
                        tone: tracker.liveHookConnected ? .success : .info
                    ) {
                        HStack(spacing: 6) {
                            if let pct = tracker.saveCompletionPct {
                                StatusBadge(text: String(format: "%.1f%% Save", pct), color: Theme.accent)
                            }
                            StatusBadge(
                                text: tracker.liveHookConnected ? "Hook Live" : "Standby",
                                color: tracker.liveHookConnected ? .green : .secondary
                            )
                        }
                    }
                    if !tracker.lastSyncNote.isEmpty {
                        Text(tracker.lastSyncNote + (tracker.saveMissionName.isEmpty ? "" : " · Latest: \(tracker.saveMissionName)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }

                    // Live telemetry stats strip (responsive grid so it works at every window width)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                        liveStatTile("Vehicles (live)", value: "\(tracker.discoveredVehicles.count)/100", icon: "car.fill")
                        liveStatTile("Regions (live)", value: "\(tracker.visitedRegions.count)/\(AchievementStore.totalMajorRegions)", icon: "map.fill")
                        liveStatTile("Top Speed", value: tracker.maxSpeedMph > 0 ? "\(tracker.maxSpeedMph) mph" : "—", icon: "speedometer")
                        liveStatTile("Max Wanted", value: tracker.maxWanted > 0 ? "\(tracker.maxWanted)★" : "—", icon: "star.fill")
                    }

                    // Filter & search bar (responsive width)
                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                filterChip("All", id: "all")
                                filterChip("Unlocked", id: "unlocked")
                                filterChip("Locked", id: "locked")
                                ForEach(AchievementCategory.allCases) { cat in
                                    filterChip(cat.rawValue, id: cat.rawValue)
                                }
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("Search…", text: $search)
                                .textFieldStyle(.plain)
                                .font(.caption)
                                .frame(minWidth: 110, maxWidth: 160)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                    }

                    // Achievement list
                    if filtered.isEmpty {
                        EmptyStatePanel(
                            icon: "trophy",
                            title: "No Matching Achievements",
                            message: "Try another filter or clear your search query."
                        )
                    } else {
                        SectionSurface(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, item in
                                    if idx > 0 { Divider().opacity(0.55) }
                                    achievementRow(item)
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
        }
    }

    private func liveStatTile(_ label: String, value: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent.opacity(0.12)))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    private func filterChip(_ title: String, id: String) -> some View {
        let active = filter == id
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                filter = id
            }
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(active ? Theme.accent : Theme.cardFill)
                )
                .overlay(
                    Capsule().strokeBorder(active ? Color.clear : Theme.border, lineWidth: 0.75)
                )
                .foregroundStyle(active ? Theme.current.foregroundOnAccent : Color.primary.opacity(0.85))
        }
        .buttonStyle(.plain)
    }

    private func trophyCountPill(_ tier: AchievementTier) -> some View {
        let color = tier.displayColor(for: .ps5)
        return VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                Text("\(earnedTrophies(tier))")
                    .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
            }
            Text("\(tier.displayName(for: .ps5)) · /\(totalTrophies(tier))")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(color.opacity(0.24), lineWidth: 0.75))
    }

    private func achievementRow(_ item: AchievementItem) -> some View {
        let unlocked = tracker.isUnlocked(item.id)
        let spoiled = !item.hidden || showHidden || unlocked
        let tierColor = item.tier.displayColor(for: platform)
        let tierLabel = item.tier.displayName(for: platform)
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                tracker.toggle(item.id)
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    if spoiled, let img = AchievementArtwork.image(named: item.artworkName) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .opacity(unlocked ? 1.0 : 0.42)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(unlocked ? tierColor.opacity(0.20) : Color.primary.opacity(0.05))
                        Image(systemName: unlocked ? "trophy.fill" : (item.hidden && !spoiled ? "eye.slash" : "trophy"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(unlocked ? tierColor : .secondary)
                    }
                }
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(unlocked ? tierColor.opacity(0.55) : Theme.border, lineWidth: 0.75)
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(unlocked ? .primary : Color.primary.opacity(0.86))
                        if item.hidden && !unlocked {
                            StatusBadge(text: "Hidden", color: .secondary)
                        }
                    }
                    Text(spoiled ? item.description : "Hidden \(platform == .ps5 ? "trophy" : "achievement") — toggle “Show Hidden” to reveal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let progressText = tracker.progressText(for: item.id),
                       let progressVal = tracker.progressValue(for: item.id) {
                        HStack(spacing: 8) {
                            ProgressView(value: progressVal)
                                .tint(Theme.accent)
                                .frame(maxWidth: 130)
                            Text(progressText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                    }
                    if let date = tracker.formattedDate(for: item.id) {
                        Text("Unlocked \(date)")
                            .font(.caption2)
                            .foregroundStyle(Theme.accent)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 4) {
                    if platform == .ps5 {
                        StatusBadge(text: tierLabel, color: tierColor)
                    } else if item.gamerscore > 0 {
                        Text("\(item.gamerscore) G")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(unlocked ? Theme.accent : .secondary)
                    } else {
                        StatusBadge(text: tierLabel, color: tierColor)
                    }
                    Image(systemName: unlocked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(unlocked ? Theme.accent : Color.secondary.opacity(0.4))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .modifier(SubtleHoverRow())
        }
        .buttonStyle(.plain)
    }
}
