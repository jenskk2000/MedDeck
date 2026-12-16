import Foundation

public struct SchedulingSettings: Sendable, Equatable {
    public var newCardsPerDay: Int = 20
    public var desiredRetention: Double = 0.9
    /// Learning steps for new cards, in seconds.
    public var learningSteps: [TimeInterval] = [60, 600]
    /// Steps after a lapse, in seconds.
    public var relearningSteps: [TimeInterval] = [600]
    /// Hour (local time) at which a new study day begins, as in Anki.
    public var dayStartHour: Int = 4
    /// Daily study-time budget in minutes; new cards are capped so reviews fit (workload budget).
    public var minutesPerDay: Int = 60
    /// Show only Again / Good (recommended with FSRS). Hard and Easy can be turned back on.
    public var twoButtonGrading: Bool = true
    public var maximumIntervalDays: Double = 1095
    /// Speed focus: reveal the answer automatically after this many seconds (0 = off).
    public var autoRevealSeconds: Double = 0

    public init() {}
}

/// The scheduling-relevant part of a card.
public struct CardSchedule: Sendable, Equatable {
    public var state: CardState
    public var due: Date
    public var stability: Double?
    public var difficulty: Double?
    public var lastReview: Date?
    public var reps: Int
    public var lapses: Int
    public var step: Int

    public init(state: CardState = .new, due: Date = .distantPast, stability: Double? = nil, difficulty: Double? = nil,
                lastReview: Date? = nil, reps: Int = 0, lapses: Int = 0, step: Int = 0) {
        self.state = state
        self.due = due
        self.stability = stability
        self.difficulty = difficulty
        self.lastReview = lastReview
        self.reps = reps
        self.lapses = lapses
        self.step = step
    }

    public var memory: MemoryState? {
        guard let s = stability, let d = difficulty else { return nil }
        return MemoryState(stability: s, difficulty: d)
    }
}

public struct Scheduler: Sendable {
    public var fsrs: FSRS
    public var settings: SchedulingSettings
    /// Exam mode: no review interval may jump past this date. Each review halves the time left, so cards
    /// come back a few times before the exam instead of piling up on the evening before.
    public var examDate: Date?

    public init(settings: SchedulingSettings = SchedulingSettings(), weights: [Double] = FSRS.defaultWeights) {
        self.settings = settings
        self.fsrs = FSRS(weights: weights, desiredRetention: settings.desiredRetention, maximumInterval: settings.maximumIntervalDays)
    }

    func reviewDays(memory: MemoryState) -> Double {
        max(1, fsrs.interval(stability: memory.stability).rounded())
    }

    /// Review intervals (days) for hard/good/easy, kept in increasing order.
    func orderedReviewDays(_ card: CardSchedule, elapsed: Double) -> [Rating: Double] {
        let mem = card.state == .new ? nil : card.memory
        var hard = reviewDays(memory: fsrs.nextState(current: mem, elapsedDays: elapsed, rating: .hard))
        var good = reviewDays(memory: fsrs.nextState(current: mem, elapsedDays: elapsed, rating: .good))
        var easy = reviewDays(memory: fsrs.nextState(current: mem, elapsedDays: elapsed, rating: .easy))
        hard = max(1, hard)
        good = max(good, hard + 1)
        easy = max(easy, good + 1)
        return [.hard: hard, .good: good, .easy: easy]
    }

    public func schedule(_ card: CardSchedule, rating: Rating, now: Date) -> CardSchedule {
        var c = card
        let elapsed = c.lastReview.map { max(0, now.timeIntervalSince($0) / 86400) } ?? 0
        let current: MemoryState? = c.state == .new ? nil : c.memory
        let mem = fsrs.nextState(current: current, elapsedDays: elapsed, rating: rating)
        let wasState = c.state
        c.stability = mem.stability
        c.difficulty = mem.difficulty
        c.lastReview = now
        c.reps += 1

        func graduate(days: Double) {
            c.state = .review
            c.step = 0
            c.due = now.addingTimeInterval(capped(days, now: now) * 86400)
        }

        func stepped(_ steps: [TimeInterval], learningState: CardState) {
            switch rating {
            case .again:
                if steps.isEmpty { return graduate(days: 1) }
                c.state = learningState
                c.step = 0
                c.due = now.addingTimeInterval(steps[0])
            case .hard:
                if steps.isEmpty { return graduate(days: reviewDays(memory: mem)) }
                let idx = min(c.step, steps.count - 1)
                var delay = steps[idx]
                if idx == 0 && steps.count > 1 { delay = (steps[0] + steps[1]) / 2 }
                else if idx == 0 { delay = min(steps[0] * 1.5, steps[0] + 86400) }
                c.state = learningState
                c.due = now.addingTimeInterval(delay)
            case .good:
                let next = c.step + 1
                if next < steps.count {
                    c.state = learningState
                    c.step = next
                    c.due = now.addingTimeInterval(steps[next])
                } else {
                    graduate(days: reviewDays(memory: mem))
                }
            case .easy:
                let goodDays = reviewDays(memory: fsrs.nextState(current: current, elapsedDays: elapsed, rating: .good))
                graduate(days: max(reviewDays(memory: mem), goodDays + 1))
            }
        }

        switch wasState {
        case .new:
            c.step = 0
            stepped(settings.learningSteps, learningState: .learning)
        case .learning:
            stepped(settings.learningSteps, learningState: .learning)
        case .relearning:
            stepped(settings.relearningSteps, learningState: .relearning)
        case .review:
            if rating == .again {
                c.lapses += 1
                c.step = 0
                if let first = settings.relearningSteps.first {
                    c.state = .relearning
                    c.due = now.addingTimeInterval(first)
                } else {
                    graduate(days: reviewDays(memory: mem))
                }
            } else {
                let days = orderedReviewDays(card, elapsed: elapsed)[rating] ?? 1
                graduate(days: days)
            }
        }
        return c
    }

    /// Applies the exam-date cap to a review interval.
    public func capped(_ days: Double, now: Date) -> Double {
        guard let exam = examDate else { return days }
        let daysLeft = exam.timeIntervalSince(now) / 86400
        guard daysLeft >= 1, days > daysLeft else { return days }
        return min(days, max(1, (daysLeft / 2).rounded(.down)))
    }

    /// How long until the card is shown again for each rating (for button labels).
    public func preview(_ card: CardSchedule, now: Date) -> [Rating: TimeInterval] {
        var out: [Rating: TimeInterval] = [:]
        for r in Rating.allCases {
            out[r] = schedule(card, rating: r, now: now).due.timeIntervalSince(now)
        }
        return out
    }

    /// Start of the study day containing `date`.
    public func dayStart(for date: Date, calendar: Calendar = .current) -> Date {
        var start = calendar.date(bySettingHour: settings.dayStartHour, minute: 0, second: 0, of: date) ?? date
        if start > date { start = calendar.date(byAdding: .day, value: -1, to: start) ?? start }
        return start
    }
}

public func formatInterval(_ seconds: TimeInterval) -> String {
    let s = max(0, seconds)
    if s < 3600 { return "\(max(1, Int((s / 60).rounded())))m" }
    if s < 86400 { return "\(Int((s / 3600).rounded()))h" }
    let d = s / 86400
    if d < 30 { return "\(Int(d.rounded()))d" }
    if d < 365 { return String(format: "%.1fmo", d / 30) }
    return String(format: "%.1fy", d / 365)
}
