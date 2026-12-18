import Foundation

/// Un punto de la curva del ventilador: a esa temperatura (°C), esa fracción del rango del ventilador
/// (0 = su velocidad mínima, 1 = la máxima).
public struct FanCurvePoint: Equatable, Sendable {
    public var temp: Double
    public var level: Double
    public init(temp: Double, level: Double) { self.temp = temp; self.level = level }
}

/// Curva «temperatura media del chip → velocidad» de cinco puntos. Siempre válida: los puntos van ordenados por temperatura,
/// separados al menos `minGap` grados y la velocidad nunca baja al subir la temperatura. A la izquierda del primer punto
/// y a la derecha del último la curva sigue plana.
public struct FanCurve: Equatable, Sendable {
    public static let minTemp = 30.0
    public static let maxTemp = 95.0
    public static let minGap = 3.0
    public static let count = 5

    public private(set) var points: [FanCurvePoint]

    public init(points: [FanCurvePoint]) {
        self.points = Self.normalized(points)
    }

    // MARK: Ajustes de fábrica

    /// Poco ruido: el ventilador espera a que el chip esté bastante caliente
    public static let silent = FanCurve(points: [(55, 0), (62, 0.15), (70, 0.40), (78, 0.75), (85, 1)].map { FanCurvePoint(temp: $0.0, level: $0.1) })
    /// Punto medio: sube de forma progresiva
    public static let balanced = FanCurve(points: [(45, 0), (55, 0.20), (63, 0.45), (71, 0.75), (78, 1)].map { FanCurvePoint(temp: $0.0, level: $0.1) })
    /// Lo más fresco posible, aunque haga más ruido (lo que hacía el antiguo modo Freeze)
    public static let cold = FanCurve(points: [(38, 0.30), (45, 0.45), (52, 0.65), (60, 0.85), (68, 1)].map { FanCurvePoint(temp: $0.0, level: $0.1) })

    // MARK: Lectura

    /// Fracción del rango (0…1) que pide la curva a esa temperatura, interpolando en línea recta entre puntos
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

    // MARK: Edición

    /// Mueve un punto sin salirse de lo válido: no pasa a sus vecinos ni baja de la velocidad del anterior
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

    /// [temp0, nivel0, temp1, nivel1, …] para guardarlo en las preferencias
    public var encoded: [Double] { points.flatMap { [$0.temp, $0.level] } }

    public init?(encoded: [Double]?) {
        guard let encoded, encoded.count == Self.count * 2, encoded.allSatisfy({ $0.isFinite }) else { return nil }
        self.init(points: stride(from: 0, to: encoded.count, by: 2).map { FanCurvePoint(temp: encoded[$0], level: encoded[$0 + 1]) })
    }

    /// Ordena, limita al rango válido, separa los puntos y evita que la velocidad baje al subir la temperatura
    private static func normalized(_ input: [FanCurvePoint]) -> [FanCurvePoint] {
        var pts = Array(input.sorted { $0.temp < $1.temp }.prefix(count))
        while pts.count < count { pts.append(FanCurvePoint(temp: (pts.last?.temp ?? minTemp) + minGap, level: pts.last?.level ?? 0)) }
        for i in pts.indices {
            let floorT = i == 0 ? minTemp : pts[i - 1].temp + minGap
            pts[i].temp = max(pts[i].temp, floorT)
            pts[i].level = min(max(pts[i].level, i == 0 ? 0 : pts[i - 1].level), 1)
        }
        // Si al separarlos el último se pasó del máximo, se corre todo hacia la izquierda
        for i in stride(from: pts.count - 1, through: 0, by: -1) {
            let ceilT = i == pts.count - 1 ? maxTemp : pts[i + 1].temp - minGap
            pts[i].temp = min(pts[i].temp, ceilT)
        }
        return pts
    }
}
