import Foundation

public struct SensorRecording: Decodable, Sendable {
  public let motion: [MotionReading]
  public let touches: [TouchEvent]
  public init(from decoder: Decoder) throws {
    enum Key: CodingKey { case motion, touches }
    let container = try decoder.container(keyedBy: Key.self)
    struct Row: Decodable {
      let t: Double
      let accel, gyro, pitch, roll, velocity: Double?
      let kind: String?
    }
    func rows(_ key: Key) -> [Row] {
      guard var list = try? container.nestedUnkeyedContainer(forKey: key) else { return [] }
      var result = [Row]()
      while !list.isAtEnd {
        guard let decoder = try? list.superDecoder() else { break }
        if let row = try? Row(from: decoder), row.t >= 0, row.t.isFinite { result.append(row) }
      }
      return result.sorted { $0.t < $1.t }
    }
    motion = rows(.motion).compactMap { r in
      guard let a = r.accel, let g = r.gyro, let p = r.pitch, let roll = r.roll else { return nil }
      let reading = MotionReading(
        timestamp: r.t, accelerationMagnitude: a, rotationRateMagnitude: g, pitch: p, roll: roll)
      return reading.isValid ? reading : nil
    }
    touches = rows(.touches).compactMap { r in
      if r.kind == "tap" { return .tap(timestamp: r.t) }
      if r.kind == "swipe", let v = r.velocity, v > 0, v.isFinite {
        return .swipe(timestamp: r.t, velocity: v)
      }
      return nil
    }
  }
}
extension TouchEvent {
  var timestamp: Double {
    switch self {
    case .tap(let t), .swipe(let t, _): return t
    }
  }
}
