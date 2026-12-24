import Foundation

public enum AnomalyScorer {
  public static func score(
    channel: SensorChannel, forecast: QuantileForecast, actual: [Double], location: Double = 0,
    scale: Double = 1, lowerQuantile: Double = 0.1, upperQuantile: Double = 0.9,
    minimumBandHalfWidth: Double = 0.25, quantileLossCap: Double = 1,
    minimumObservedFraction: Double = 0.75, outsideFractionWeight: Double = 0.7
  ) -> ChannelScore? {
    guard location.isFinite, scale.isFinite, scale > 0 else { return nil }
    guard !forecast.levels.isEmpty,
      forecast.levels.count == forecast.values.count,
      forecast.levels.allSatisfy({ $0 > 0 && $0 < 1 }),
      zip(forecast.levels, forecast.levels.dropFirst()).allSatisfy(<),
      forecast.values.allSatisfy({
        $0.count == forecast.values.first?.count && $0.allSatisfy(\.isFinite)
      })
    else { return nil }

    let horizon = forecast.values.first?.count ?? 0
    let steps = min(horizon, actual.count)
    let observed = (0..<steps).filter { actual[$0].isFinite }
    guard steps > 0, !observed.isEmpty,
      Double(observed.count) >= Double(steps) * minimumObservedFraction
    else { return nil }

    func quantileIndex(_ level: Double) -> Int {
      forecast.levels.indices.min {
        abs(forecast.levels[$0] - level) < abs(forecast.levels[$1] - level)
      } ?? 0
    }
    let requestedIndices = forecast.levels.indices.filter {
      forecast.levels[$0] >= lowerQuantile && forecast.levels[$0] <= upperQuantile
    }
    guard !requestedIndices.isEmpty else { return nil }
    let lowerIndex = quantileIndex(lowerQuantile)
    let upperIndex = quantileIndex(upperQuantile)
    let medianIndex = quantileIndex(0.5)
    let lowerLevel = forecast.levels[lowerIndex]
    let upperLevel = forecast.levels[upperIndex]
    let nominalMiss = 1 - (upperLevel - lowerLevel)
    var outside = 0
    var totalLoss = 0.0

    for step in observed {
      let median = (forecast.values[medianIndex][step] - location) / scale
      let lower = (forecast.values[lowerIndex][step] - location) / scale
      let upper = (forecast.values[upperIndex][step] - location) / scale
      let y = (actual[step] - location) / scale
      if y < min(lower, median - minimumBandHalfWidth)
        || y > max(upper, median + minimumBandHalfWidth)
      {
        outside += 1
      }
      for quantile in requestedIndices {
        let prediction = (forecast.values[quantile][step] - location) / scale
        let error = y - prediction
        totalLoss +=
          error >= 0 ? forecast.levels[quantile] * error : (forecast.levels[quantile] - 1) * error
      }
    }

    let outsideFraction = Double(outside) / Double(observed.count)
    let excessMiss = min(max((outsideFraction - nominalMiss) / max(1 - nominalMiss, 0.01), 0), 1)
    let meanLoss = totalLoss / Double(observed.count * requestedIndices.count)
    let lossScore = min(meanLoss / max(quantileLossCap, 0.0001), 1)
    let score = min(
      max(outsideFractionWeight * excessMiss + (1 - outsideFractionWeight) * lossScore, 0), 1)
    return ChannelScore(
      channel: channel, score: score, outsideFraction: outsideFraction, quantileLoss: meanLoss)
  }
}
