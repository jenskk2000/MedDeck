import Foundation

public enum Rating: Int, CaseIterable, Sendable, Codable {
    case again = 1, hard, good, easy

    public var label: String {
        switch self {
        case .again: return "Again"
        case .hard: return "Hard"
        case .good: return "Good"
        case .easy: return "Easy"
        }
    }
}

public enum CardState: Int, Sendable, Codable {
    case new = 0, learning = 1, review = 2, relearning = 3
}

public struct MemoryState: Equatable, Sendable {
    public var stability: Double
    public var difficulty: Double
    public init(stability: Double, difficulty: Double) {
        self.stability = stability
        self.difficulty = difficulty
    }
}

/// Free Spaced Repetition Scheduler (FSRS-6), implemented from the published algorithm
/// description (https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm).
public struct FSRS: Sendable {
    public static let defaultWeights: [Double] = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666,
        0.796, 1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658,
        0.1542,
    ]

    public var w: [Double]
    public var desiredRetention: Double
    public var maximumInterval: Double

    public init(weights: [Double] = FSRS.defaultWeights, desiredRetention: Double = 0.9, maximumInterval: Double = 36500) {
        precondition(weights.count == 21, "FSRS-6 needs 21 weights")
        self.w = weights
        self.desiredRetention = desiredRetention
        self.maximumInterval = maximumInterval
    }

    var decay: Double { -w[20] }
    var factor: Double { pow(0.9, 1 / decay) - 1 }

    /// Probability of recall after `t` days for a memory with stability `s`.
    public func retrievability(elapsedDays t: Double, stability s: Double) -> Double {
        pow(1 + factor * max(t, 0) / s, decay)
    }

    /// Interval in days at which recall probability falls to the desired retention.
    public func interval(stability s: Double) -> Double {
        let ivl = s / factor * (pow(desiredRetention, 1 / decay) - 1)
        return min(max(ivl, 0), maximumInterval)
    }

    func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }

    func initialStability(_ r: Rating) -> Double { max(w[r.rawValue - 1], 0.001) }

    func initialDifficultyRaw(_ r: Rating) -> Double { w[4] - exp(w[5] * Double(r.rawValue - 1)) + 1 }
    func initialDifficulty(_ r: Rating) -> Double { clampD(initialDifficultyRaw(r)) }

    func nextDifficulty(_ d: Double, _ r: Rating) -> Double {
        let delta = -w[6] * Double(r.rawValue - 3)
        let damped = d + delta * (10 - d) / 9
        return clampD(w[7] * initialDifficultyRaw(.easy) + (1 - w[7]) * damped)
    }

    func recallStability(d: Double, s: Double, r: Double, rating: Rating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1
        let easyBonus = rating == .easy ? w[16] : 1
        return s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hardPenalty * easyBonus)
    }

    func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let sf = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        return min(sf, s)
    }

    func shortTermStability(s: Double, rating: Rating) -> Double {
        var inc = exp(w[17] * (Double(rating.rawValue) - 3 + w[18])) * pow(s, -w[19])
        if rating.rawValue >= 3 { inc = max(inc, 1) }
        return s * inc
    }

    /// Memory state after answering with `rating`, `elapsedDays` after the previous review.
    public func nextState(current: MemoryState?, elapsedDays: Double, rating: Rating) -> MemoryState {
        guard let m = current else {
            return MemoryState(stability: initialStability(rating), difficulty: initialDifficulty(rating))
        }
        let s: Double
        if elapsedDays < 1 {
            s = shortTermStability(s: m.stability, rating: rating)
        } else {
            let r = retrievability(elapsedDays: elapsedDays, stability: m.stability)
            s = rating == .again
                ? forgetStability(d: m.difficulty, s: m.stability, r: r)
                : recallStability(d: m.difficulty, s: m.stability, r: r, rating: rating)
        }
        return MemoryState(stability: min(max(s, 0.001), 36500), difficulty: nextDifficulty(m.difficulty, rating))
    }
}
