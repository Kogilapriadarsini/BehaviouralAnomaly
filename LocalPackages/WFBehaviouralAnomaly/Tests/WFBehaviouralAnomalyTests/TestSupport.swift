import Foundation

@testable import WFBehaviouralAnomaly

struct FixtureModel: TimeSeriesForecasting {
  let contextLength = 32, predictionLength = 4, modelVersion = "test"
  func forecast(_ inputs: [ChronosModelInput]) async throws -> [QuantileForecast] {
    inputs.map { input in
      QuantileForecast(
        levels: [0.1, 0.5, 0.9],
        values: [-0.2, 0, 0.2].map { Array(repeating: input.location + $0 * input.scale, count: 4) }
      )
    }
  }
}
func configuration() -> AnomalyConfiguration {
  var c = AnomalyConfiguration()
  c.minimumMotionPoints = 20
  c.ewmaAlpha = 1
  c.minimumProfileSessionWindows = 1
  return c
}
func reading(_ index: Int, _ value: Double = 0) -> MotionReading {
  .init(
    timestamp: Double(index) / 25, accelerationMagnitude: value, rotationRateMagnitude: value,
    pitch: value, roll: value)
}
@MainActor func feed(_ pipeline: AnomalyPipeline, _ start: Int, _ value: Double = 0) async throws
  -> AnomalyAssessment?
{
  for i in start..<start + 36 { pipeline.ingest(reading(i, value)) }
  return try await pipeline.evaluate(at: Double(start + 35) / 25)
}
