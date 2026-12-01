import XCTest
import SwiftData
@testable import Keel

@MainActor
final class NewFeatureTests: XCTestCase {
    // Experiments: a clear difference is called real; identical days are not.
    func testExperimentVerdict() {
        let a = [80.0, 82, 79, 85, 81, 83, 84, 80], b = [62.0, 65, 60, 63, 61, 64, 66, 62]
        let r = ExperimentResult.analyse(a, b)!
        XCTAssertTrue(r.enough)
        XCTAssertLessThan(r.p, 0.05)
        XCTAssertGreaterThan(r.diff, 15)
        let same = ExperimentResult.analyse([70, 71, 69, 70, 72], [70, 69, 71, 70, 71])!
        XCTAssertGreaterThan(same.p, 0.2)
    }

    // Experiments: a balanced, shuffled plan.
    func testExperimentPlanBalanced() {
        let e = BodyExperiments.shared.start(question: "test", doIt: "a", skipIt: "b", outcome: .tide, days: 20)
        XCTAssertEqual(e.plan.filter { $0 }.count, 10)
        BodyExperiments.shared.delete(e)
    }

    // Adaptive calories: eating 2,500 a day while losing 0.5 kg a week means maintenance ≈ 3,050.
    func testAdaptiveCalories() throws {
        let container = try ModelContainer(for: FoodEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        var entries: [FoodEntry] = []
        for d in 0..<21 {
            var f = NutritionFacts(); f.calories = 2500
            let e = FoodEntry(name: "day \(d)", facts: f, meal: "lunch", verdict: .unknown)
            e.date = Date().addingTimeInterval(-Double(d) * 86_400)
            ctx.insert(e); entries.append(e)
        }
        var weights: [(Date, Double)] = []
        for i in 0..<5 {
            let daysAgo: Double = Double(20 - i * 5)
            let kg: Double = 90.0 - Double(i * 5) * (0.5 / 7.0)
            weights.append((Date().addingTimeInterval(-daysAgo * 86_400), kg))
        }
        let est = try XCTUnwrap(AdaptiveCalories.estimate(entries: entries, weights: weights))
        XCTAssertEqual(Double(est.maintenance), 3050, accuracy: 60)
        XCTAssertEqual(est.kgPerWeek, -0.5, accuracy: 0.05)
    }

    // Re-plan: a timed task 2 hours ago counts as slipped; one later today doesn't.
    func testReplannerSlipped() throws {
        let container = try ModelContainer(for: TaskItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let cal = Calendar.current
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let past = TaskItem(title: "missed", dueDate: noon.addingTimeInterval(-2 * 3600))
        let future = TaskItem(title: "later", dueDate: noon.addingTimeInterval(4 * 3600))
        let yesterday = TaskItem(title: "overdue", dueDate: cal.startOfDay(for: Date()).addingTimeInterval(-86_400))
        [past, future, yesterday].forEach(ctx.insert)
        let slipped = Replanner.slipped([past, future, yesterday], now: noon).map(\.title)
        XCTAssertTrue(slipped.contains("missed"))
        XCTAssertTrue(slipped.contains("overdue"))
        XCTAssertFalse(slipped.contains("later"))
    }

    // Water shows in the units people use.
    func testWaterFormat() {
        let ml = Drinks.format(500)
        XCTAssertTrue(ml.hasSuffix("fl oz") || ml.hasSuffix("ml") || ml.hasSuffix("L"))
    }
}
