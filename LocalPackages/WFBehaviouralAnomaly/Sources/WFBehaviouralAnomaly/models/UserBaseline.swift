import Foundation

public struct UserBaseline: Codable, Sendable {
  public var schemaVersion: Int
  public var modelVersion: String
  public var sessionCount: Int
  public var windowScores: [Double]

  public init(
    schemaVersion: Int = 1, modelVersion: String, sessionCount: Int = 0, windowScores: [Double] = []
  ) {
    self.schemaVersion = schemaVersion
    self.modelVersion = modelVersion
    self.sessionCount = sessionCount
    self.windowScores = windowScores.filter { $0.isFinite && (0...1).contains($0) }.suffix(500)
  }
}
