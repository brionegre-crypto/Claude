import Foundation
import SwiftUI

// What the Watch's Water and Body screens show, put together on the iPhone.

extension WatchBridge {
    @MainActor static func water() -> WatchWater {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let all = Drinks.all
        var w = WatchWater(day: today)
        w.drinks = Drinks.today.map { WatchWater.Row(id: $0.id, kind: $0.kind, at: $0.at, ml: $0.water, caffeine: $0.caffeine) }
        w.otherML = WaterHealth.otherAppsToday
        w.sources = WaterHealth.otherSources
        w.goal = Drinks.goal
        w.baseGoal = Drinks.baseGoal
        w.reasons = Drinks.extras.map { "+\(Drinks.format($0.ml)): \($0.reason)" }
        w.sizes = Drinks.waterSizes.map { WatchWater.Size(label: $0.label, ml: $0.ml) }
        w.kinds = Drinks.presets.filter { $0.kind != "water" }.map { WatchWater.Kind(kind: $0.kind, label: $0.label, icon: $0.icon, ml: $0.water, caffeine: $0.caffeine) }
        w.cutoff = Drinks.cutoff(bedtime: BodyMath.tonight(BodyEngine.shared.days, base: BodyPrefs.sleepNeed).bedtime)
        w.week = (0..<7).reversed().map { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { return 0 }
            return all.filter { cal.isDate($0.at, inSameDayAs: d) }.reduce(0) { $0 + $1.water }
        }
        w.ounces = Drinks.usesOunces
        return w
    }

    @MainActor static func bodyMore() -> WatchBody? {
        let days = BodyEngine.shared.days
        guard let t = BodyEngine.shared.today else { return nil }
        let base = BodyPrefs.sleepNeed
        var b = WatchBody(day: t.day)
        b.advice = BodyEngine.advice(t.tide)
        b.notes = Array(t.tideNotes.prefix(4))
        b.vitals = vitals(t, past: days.filter { $0.day < t.day }.suffix(30))
        b.asleep = Int(t.asleep); b.inBed = Int(t.inBed); b.deep = Int(t.deep); b.rem = Int(t.rem); b.core = Int(t.core); b.awake = Int(t.awake)
        b.fell = t.bedtime
        b.woke = t.wake
        b.needTonight = Int(BodyMath.tonight(days, base: base).need * 60)
        b.debt = Int(BodyMath.sleepDebt(days, base: base) * 60)
        b.stress = t.stress
        b.workouts = t.workouts.map { WatchBody.Workout(name: $0.name, start: $0.start, minutes: $0.minutes, kcal: $0.kcal) }
        b.week = days.suffix(7).map { WatchBody.Day(day: $0.day, tide: $0.tide, swell: $0.swell, anchor: $0.anchor, asleep: Int($0.asleep)) }
        let p = WorkoutPick.pick(tide: t.tide, swell: t.swell)
        b.pick = WatchBody.Pick(title: p.title, detail: p.detail, minutes: p.minutes, icon: p.icon)
        b.energyLeft = BodyMath.energyLeft(t)
        b.load = CardioLoad.status(CardioLoad.ratio(days, strength: StrengthStore.sessions)).0
        return b
    }

    private static func vitals(_ t: BodyDay, past: ArraySlice<BodyDay>) -> [WatchBody.Vital] {
        let us = Locale.current.measurementSystem == .us
        func row(_ name: String, _ get: (BodyDay) -> Double?, _ say: (Double) -> String) -> WatchBody.Vital? {
            guard let v = get(t) else { return nil }
            let normal = WatchBody.flag(v, among: past.compactMap(get))
            return WatchBody.Vital(name: name, value: say(v), usual: normal.map { say($0.usual) }, flag: normal?.flag ?? 0)
        }
        let whole: (Double) -> String = { "\(Int($0.rounded()))" }
        return [
            row("Heart rate variability", { $0.hrv }, { whole($0) + " ms" }),
            row("Resting heart rate", { $0.rhr }, { whole($0) + " bpm" }),
            row("Breathing", { $0.resp }, { String(format: "%.1f a min", $0) }),
            row("Blood oxygen", { $0.spo2 }, { whole($0) + "%" }),
            row("Wrist temperature", { $0.temp }, { String(format: "%+.1f°", us ? $0 * 1.8 : $0) }),
            row("Cardio fitness", { $0.vo2 }, { String(format: "%.1f", $0) }),
        ].compactMap { $0 }
    }
}
