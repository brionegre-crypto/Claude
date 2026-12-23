import Foundation

// FSRS-6: the open spaced-repetition scheduler (the one Anki offers), used for Keel's flashcards.
//
// Ported to Swift from ts-fsrs (https://github.com/open-spaced-repetition/ts-fsrs), used under the MIT License:
//
//   Copyright (c) 2026 Open Spaced Repetition
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
//   documentation files (the "Software"), to deal in the Software without restriction, including without limitation
//   the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and
//   to permit persons to whom the Software is furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all copies or substantial portions
//   of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO
//   THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF
//   CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
//   DEALINGS IN THE SOFTWARE.

enum FSRS {
    /// What Keel remembers about a card: how hard it is for you (1...10), and how many days until you'd have a
    /// 90% chance of still knowing it.
    struct Memory: Equatable {
        var difficulty: Double
        var stability: Double
    }

    /// The published default weights, fitted on many people's reviews.
    static let w: [Double] = [0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
                              1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542]

    private static let decay: Double = -w[20]
    private static let factor: Double = exp(log(0.9) / decay) - 1

    /// The chance you still know a card after this many days.
    static func recall(days: Double, stability: Double) -> Double {
        pow(1 + factor * days / stability, decay)
    }

    /// Days until the chance of remembering falls to `retention`.
    static func interval(stability: Double, retention: Double = 0.9) -> Double {
        let days = stability / factor * (pow(retention, 1 / decay) - 1)
        return min(36_500, max(1, days.rounded()))
    }

    /// Grades: 1 again, 2 hard, 3 good, 4 easy. `days` = whole days since the last review.
    static func next(_ m: Memory?, days: Double, grade g: Int) -> Memory {
        guard let m else { return Memory(difficulty: clampD(firstDifficulty(g)), stability: w[g - 1]) }
        let d = m.difficulty, s = m.stability
        let r = recall(days: days, stability: s)
        let stability: Double
        if days == 0 {
            let change = pow(s, -w[19]) * exp(w[17] * (Double(g - 3) + w[18]))
            stability = s * (g >= 2 ? max(change, 1) : change)
        } else if g == 1 {
            let forgot = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - r) * w[14])
            stability = min(s / exp(w[17] * w[18]), forgot)
        } else {
            let hard: Double = g == 2 ? w[15] : 1
            let easy: Double = g == 4 ? w[16] : 1
            let growth = exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - r) * w[10]) - 1) * hard * easy
            stability = s * (1 + growth)
        }
        let moved = d + (-w[6] * Double(g - 3)) * (10 - d) / 9
        let settled = w[7] * firstDifficulty(4) + (1 - w[7]) * moved
        return Memory(difficulty: clampD(settled), stability: min(36_500, max(0.001, stability)))
    }

    private static func firstDifficulty(_ g: Int) -> Double { w[4] - exp(Double(g - 1) * w[5]) + 1 }
    private static func clampD(_ d: Double) -> Double { min(10, max(1, d)) }
}
