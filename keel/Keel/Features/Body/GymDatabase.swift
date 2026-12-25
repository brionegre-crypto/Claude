import Foundation

// The databases behind the gym list: Apple Maps for places (see AddGymView), OpenStreetMap for more places, their
// sports and what outdoor gyms have, and Keel's own list of what each gym has, kept on the Keel server.

/// A place from OpenStreetMap.
struct OSMGym: Equatable, Identifiable {
    let id: String
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
    let website: String?
    let outdoor: Bool
    let sports: [String]
    let gear: Set<Gear>

    /// What kind of place its tags say it is.
    var kind: GymKind? {
        if sports.contains("crossfit") { return .functional }
        if sports.contains(where: { ["weightlifting", "powerlifting"].contains($0) }) { return .strength }
        if sports.contains(where: { ["yoga", "pilates", "barre"].contains($0) }) { return .yoga }
        if sports.contains(where: { ["boxing", "kickboxing", "martial_arts", "mma"].contains($0) }) { return .boxing }
        return nil
    }
}

enum OpenStreetMap {
    static let credit = "© OpenStreetMap contributors"

    /// Gyms, gym-like sports centers and outdoor fitness stations around a point.
    static func query(latitude: Double, longitude: Double, meters: Int) -> String {
        // Rounded to about 100 m: enough to find gyms, not where exactly you are.
        let at = String(format: "%d,%.3f,%.3f", locale: Locale(identifier: "en_US_POSIX"), meters, latitude, longitude)
        return "[out:json][timeout:15];(nwr[\"leisure\"=\"fitness_centre\"](around:\(at));nwr[\"leisure\"=\"fitness_station\"](around:\(at));"
            + "nwr[\"leisure\"=\"sports_centre\"][\"sport\"~\"fitness|weightlifting|crossfit|gymnastics\"](around:\(at)););out center tags 80;"
    }

    static func near(latitude: Double, longitude: Double, meters: Int = 12_000) async -> [OSMGym] {
        guard let url = URL(string: "https://overpass-api.de/api/interpreter") else { return [] }
        var c = URLComponents()
        c.queryItems = [URLQueryItem(name: "data", value: query(latitude: latitude, longitude: longitude, meters: meters))]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 18
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return parse(d)
    }

    static func parse(_ data: Data) -> [OSMGym] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = obj["elements"] as? [[String: Any]] else { return [] }
        return list.compactMap { e in
            let center = e["center"] as? [String: Any]
            guard let tags = e["tags"] as? [String: String], let lat = (e["lat"] ?? center?["lat"]) as? Double, let lon = (e["lon"] ?? center?["lon"]) as? Double else { return nil }
            let outdoor = tags["leisure"] == "fitness_station"
            // Outdoor gyms rarely have a name; an indoor one without a name is no use in a list.
            guard let name = tags["name"] ?? tags["brand"] ?? (outdoor ? "Outdoor gym" : nil) else { return nil }
            let street = [tags["addr:housenumber"], tags["addr:street"]].compactMap { $0 }.joined(separator: " ")
            let address = [street, tags["addr:city"] ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
            let sports = (tags["sport"] ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            return OSMGym(id: "\(e["type"] ?? "")\(e["id"] ?? "")", name: name, address: address, latitude: lat, longitude: lon,
                          website: tags["website"] ?? tags["contact:website"], outdoor: outdoor, sports: sports, gear: gear(tags, outdoor: outdoor))
        }
    }

    /// Equipment named in the tags. An outdoor gym with none named gets the bars nearly all of them have.
    static func gear(_ tags: [String: String], outdoor: Bool) -> Set<Gear> {
        var out: Set<Gear> = []
        var named = (tags["fitness_station"] ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        named += tags.filter { $0.key.hasPrefix("fitness_station:") && $0.value != "no" }.map { String($0.key.dropFirst(16)) }
        for n in named {
            switch n {
            case "horizontal_bar", "pull-up", "pull_up", "chin-up", "monkey_bars", "horizontal_ladder", "wall_bars": out.insert(.pullupBar)
            case "parallel_bars", "dip", "dip_bars", "captains_chair": out.insert(.dipBars)
            case "rings": out.insert(.rings)
            case "sit-up", "sit_up", "situp", "bench": out.insert(.bench)
            case "box", "steps", "stairs", "stepping_stone": out.insert(.box)
            case "hyperextension", "back_extension": out.insert(.hyperextension)
            case "exercise_bike", "bicycle": out.insert(.bike)
            case "elliptical_trainer", "air_walker": out.insert(.elliptical)
            case "rower", "rowing_machine": out.insert(.rower)
            case "leg_press": out.insert(.legPress)
            case "chest_press": out.insert(.chestPress)
            case "rope", "climbing_rope": out.insert(.climbingRope)
            case "slackline", "balance_beam", "sign", "push-up", "push_up": break
            default: break
            }
        }
        if outdoor && out.isEmpty { out = [.pullupBar, .dipBars] }
        let sports = tags["sport"] ?? ""
        if sports.contains("swimming") || tags["swimming_pool"] != nil { out.insert(.pool) }
        if sports.contains("boxing") { out.insert(.heavyBag) }
        return out
    }
}

/// One gym in the list, whichever databases it came from.
struct GymPlace: Identifiable, Equatable {
    var id: String
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var website: String?
    var osm: OSMGym?

    static func letters(_ s: String) -> String {
        String(s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).filter { $0.isLetter || $0.isNumber }.prefix(60))
    }
    static func meters(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let k = cos((a.0 + b.0) / 2 * .pi / 180)
        let dy = (a.0 - b.0) * 111_320, dx = (a.1 - b.1) * 111_320 * k
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Apple's places first, each joined to the same gym on OpenStreetMap, then the ones only OpenStreetMap has.
    static func merged(_ apple: [GymPlace], _ osm: [OSMGym], from here: (Double, Double)?) -> [GymPlace] {
        var out = apple
        var left: [GymPlace] = []
        for o in osm {
            let n = letters(o.name)
            if let i = out.firstIndex(where: { p in
                let m = letters(p.name)
                return p.osm == nil && !o.outdoor && meters((p.latitude, p.longitude), (o.latitude, o.longitude)) < 250 && !n.isEmpty && (m.contains(n) || n.contains(m))
            }) { out[i].osm = o; if out[i].website == nil { out[i].website = o.website } }
            else { left.append(GymPlace(id: "osm" + o.id, name: o.name, address: o.address, latitude: o.latitude, longitude: o.longitude, website: o.website, osm: o)) }
        }
        if let here { left.sort { meters(here, ($0.latitude, $0.longitude)) < meters(here, ($1.latitude, $1.longitude)) } }
        return out + left
    }
}

/// What each gym has, from the people who train there. Kept on the Keel server.
enum GymShare {
    struct Answer { let gear: Set<Gear>; let lists: Int }

    /// The same gym gets the same key on every phone: its name and its spot to about 100 m.
    static func key(name: String, latitude: Double, longitude: Double) -> String? {
        let n = GymPlace.letters(name)
        guard n.count >= 2 else { return nil }
        return n + "@" + spot(latitude) + "," + spot(longitude)
    }
    private static func spot(_ v: Double) -> String {
        let s = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), v)
        return s == "-0.000" ? "0.000" : s
    }

    static func answer(_ json: [String: Any]) -> Answer? {
        guard let gear = json["gear"] as? [String], let lists = json["lists"] as? Int else { return nil }
        return Answer(gear: Set(gear.compactMap { Gear(rawValue: $0) }), lists: lists)
    }
}
