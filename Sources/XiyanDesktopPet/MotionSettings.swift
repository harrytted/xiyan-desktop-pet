import Foundation

enum MotionPreset: String, CaseIterable, Identifiable {
    case quiet, natural, lively

    var id: Self { self }

    var title: String {
        switch self {
        case .quiet: return "安静"
        case .natural: return "自然"
        case .lively: return "活泼"
        }
    }

    var settings: MotionSettings {
        switch self {
        case .quiet: return MotionSettings(turnInterval: 2.10, amplitude: 0.55, showsBell: false)
        case .natural: return MotionSettings(turnInterval: 1.05, amplitude: 1.00, showsBell: true)
        case .lively: return MotionSettings(turnInterval: 0.80, amplitude: 1.40, showsBell: true)
        }
    }
}

struct MotionSettings: Codable, Equatable {
    static let turnRange = 0.70...3.00
    static let amplitudeRange = 0.40...1.60

    var turnInterval: Double
    var amplitude: Double
    var showsBell: Bool

    var preset: MotionPreset? {
        MotionPreset.allCases.first { preset in
            let settings = preset.settings
            return abs(turnInterval - settings.turnInterval) < 0.001 &&
                abs(amplitude - settings.amplitude) < 0.001 && showsBell == settings.showsBell
        }
    }

    var normalized: Self {
        let defaults = MotionPreset.natural.settings
        let interval = turnInterval.isFinite ? min(Self.turnRange.upperBound, max(Self.turnRange.lowerBound, turnInterval)) : defaults.turnInterval
        let strength = amplitude.isFinite ? min(Self.amplitudeRange.upperBound, max(Self.amplitudeRange.lowerBound, amplitude)) : defaults.amplitude
        return Self(turnInterval: interval, amplitude: strength, showsBell: showsBell)
    }
}

enum TypingFacing {
    case front, side, overShoulder

    var next: Self {
        switch self {
        case .front: return .side
        case .side: return .overShoulder
        case .overShoulder: return .front
        }
    }
}

struct PetTurn {
    let from: TypingFacing
    let to: TypingFacing
    let startedAt: TimeInterval

    func isMoving(at time: TimeInterval) -> Bool { time - startedAt < 0.66 }

    func progress(at time: TimeInterval, from start: TimeInterval, to end: TimeInterval) -> CGFloat {
        let fraction = CGFloat(min(1, max(0, (time - startedAt - start) / (end - start))))
        return fraction * fraction * (3 - 2 * fraction)
    }
}
