import Foundation

public struct TimedValue: Codable, Sendable, Equatable {
  public let timestamp: TimeInterval
  public let value: Double

  public init(timestamp: TimeInterval, value: Double) {
    self.timestamp = timestamp
    self.value = value
  }
}

public struct MotionReading: Codable, Sendable, Equatable {
  public let timestamp: TimeInterval
  public let accelerationMagnitude: Double
  public let rotationRateMagnitude: Double
  public let pitch: Double
  public let roll: Double

  public init(
    timestamp: TimeInterval, accelerationMagnitude: Double, rotationRateMagnitude: Double,
    pitch: Double, roll: Double
  ) {
    self.timestamp = timestamp
    self.accelerationMagnitude = accelerationMagnitude
    self.rotationRateMagnitude = rotationRateMagnitude
    self.pitch = pitch
    self.roll = roll
  }

  public var isValid: Bool {
    [timestamp, accelerationMagnitude, rotationRateMagnitude, pitch, roll].allSatisfy(\.isFinite)
  }

  public func value(for channel: SensorChannel) -> Double? {
    switch channel {
    case .accelerationMagnitude: accelerationMagnitude
    case .rotationRateMagnitude: rotationRateMagnitude
    case .pitch: pitch
    case .roll: roll
    case .swipeVelocity, .interTapInterval: nil
    }
  }
}

public enum TouchEvent: Codable, Sendable, Equatable {
  case tap(timestamp: TimeInterval)
  case swipe(timestamp: TimeInterval, velocity: Double)
}
