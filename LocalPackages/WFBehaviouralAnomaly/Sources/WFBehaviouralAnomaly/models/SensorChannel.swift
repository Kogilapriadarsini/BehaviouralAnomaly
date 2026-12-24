import Foundation

public enum SensorChannel: String, CaseIterable, Codable, Sendable {
  case accelerationMagnitude
  case rotationRateMagnitude
  case pitch
  case roll
  case swipeVelocity
  case interTapInterval

  public var defaultWeight: Double {
    switch self {
    case .accelerationMagnitude: 0.20
    case .rotationRateMagnitude: 0.20
    case .pitch, .roll, .swipeVelocity, .interTapInterval: 0.15
    }
  }
}
