import Foundation

/// A point of the fan curve: at that temperature (°C), that fraction of the fan's range
/// (0 = its minimum speed, 1 = the maximum).
public struct FanCurvePoint: Equatable, Sendable {
    public var temp: Double
    public var level: Double
    public init(temp: Double, level: Double) { self.temp = temp; self.level = level }
}

/// Five-point "average chip temperature → speed" curve. Always valid: the points are sorted by temperature,
/// at least `minGap` degrees apart and the speed never drops as the temperature rises. To the left of the first point
/// and to the right of the last one the curve stays flat.
public struct FanCurve: Equatable, Sendable {
    public static let minTemp = 30.0
    public static let maxTemp = 95.0
    public static let minGap = 3.0
    public static let count = 5

    public private(set) var points: [FanCurvePoint]

    public init(points: [FanCurvePoint]) {
        self.points = Self.normalized(points)
    }

    // MARK: Factory settings

    /// Quiet: the fan waits until the chip is quite hot
    public static let silent = FanCurve(points: [(55, 0), (62, 0.15), (70, 0.40), (78, 0.75), (85, 1)].map { FanCurvePoint(temp: $0.0, level: $0.1) })
    /// Midpoint: rises progressively
    public static let balanced = FanCurve(points: [(45, 0), (55, 0.20), (63, 0.45), (71, 0.75), (78, 1)].map { FanCurvePoint(temp: $0.0, level: $0.1) })
    /// As cool as possible, even if it is noisier (what the old Freeze mode did)
    public static let cold = FanCurve(points: [(38, 0.30), (45, 0.45), (52, 0.65), (60, 0.85), (68, 1)].map { FanCurvePoint(temp: $0.0, level: $0.1) })

    // MARK: Lectura

    /// Fraction of the range (0…1) the curve asks for at that temperature, interpolating in a straight line between points
    public func level(at temp: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if temp <= first.temp { return first.level }
        if temp >= last.temp { return last.level }
        for i in 1..<points.count where temp <= points[i].temp {
            let a = points[i - 1], b = points[i]
            let t = (temp - a.temp) / (b.temp - a.temp)
            return a.level + (b.level - a.level) * t
        }
        return last.level
    }

    // MARK: Editing

    /// Moves a point without leaving what is valid: it doesn't pass its neighbors or drop below the previous one's speed
    public mutating func move(_ index: Int, temp: Double, level: Double) {
        guard points.indices.contains(index) else { return }
        let lowT = index == 0 ? Self.minTemp : points[index - 1].temp + Self.minGap
        let highT = index == points.count - 1 ? Self.maxTemp : points[index + 1].temp - Self.minGap
        let lowL = index == 0 ? 0 : points[index - 1].level
        let highL = index == points.count - 1 ? 1 : points[index + 1].level
        points[index].temp = min(max(temp, lowT), highT)
        points[index].level = min(max(level, lowL), highL)
    }

    // MARK: Guardado

    /// [temp0, level0, temp1, level1, …] to save it in the preferences
    public var encoded: [Double] { points.flatMap { [$0.temp, $0.level] } }

    public init?(encoded: [Double]?) {
        guard let encoded, encoded.count == Self.count * 2, encoded.allSatisfy({ $0.isFinite }) else { return nil }
        self.init(points: stride(from: 0, to: encoded.count, by: 2).map { FanCurvePoint(temp: encoded[$0], level: encoded[$0 + 1]) })
    }

    /// Sorts, clamps to the valid range, spaces the points out and prevents the speed from dropping as the temperature rises
    private static func normalized(_ input: [FanCurvePoint]) -> [FanCurvePoint] {
        var pts = Array(input.sorted { $0.temp < $1.temp }.prefix(count))
        while pts.count < count { pts.append(FanCurvePoint(temp: (pts.last?.temp ?? minTemp) + minGap, level: pts.last?.level ?? 0)) }
        for i in pts.indices {
            let floorT = i == 0 ? minTemp : pts[i - 1].temp + minGap
            pts[i].temp = max(pts[i].temp, floorT)
            pts[i].level = min(max(pts[i].level, i == 0 ? 0 : pts[i - 1].level), 1)
        }
        // If after spacing them out the last one went past the maximum, everything is shifted to the left
        for i in stride(from: pts.count - 1, through: 0, by: -1) {
            let ceilT = i == pts.count - 1 ? maxTemp : pts[i + 1].temp - minGap
            pts[i].temp = min(pts[i].temp, ceilT)
        }
        return pts
    }
}
