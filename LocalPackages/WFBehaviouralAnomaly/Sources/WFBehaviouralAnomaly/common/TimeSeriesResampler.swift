import Foundation

public enum AnomalyPipelineError: Error, Sendable {
  case invalidForecast
  case insufficientObservedValues
}

/// Interpolates irregular samples onto a uniform, backwards-looking grid.
public enum TimeSeriesResampler {
  public static func resample(
    _ samples: [TimedValue], count: Int, endTime: TimeInterval, rate: Double, maxGap: TimeInterval
  ) -> [Double] {
    guard count > 0, rate.isFinite, rate > 0, endTime.isFinite else { return [] }
    let ordered = samples.filter { $0.timestamp.isFinite && $0.value.isFinite }.sorted {
      $0.timestamp < $1.timestamp
    }
    guard !ordered.isEmpty else { return Array(repeating: .nan, count: count) }

    let step = 1 / rate
    var result = Array(repeating: Double.nan, count: count)
    var cursor = 0
    for index in 0..<count {
      let target = endTime - Double(count - index - 1) * step
      while cursor + 1 < ordered.count && ordered[cursor + 1].timestamp <= target {
        cursor += 1
      }
      guard cursor < ordered.count else { continue }
      let left = ordered[cursor]
      if abs(target - left.timestamp) < 1e-9 {
        result[index] = left.value
        continue
      }
      if target >= left.timestamp {
        if cursor + 1 < ordered.count {
          let right = ordered[cursor + 1]
          let gap = right.timestamp - left.timestamp
          if gap > 0 && gap <= maxGap && target >= left.timestamp && target <= right.timestamp {
            let fraction = (target - left.timestamp) / gap
            result[index] = left.value + fraction * (right.value - left.value)
            continue
          }
        }
        if cursor + 1 == ordered.count && target - left.timestamp <= step {
          result[index] = left.value
        }
      }
    }
    return result
  }
}
