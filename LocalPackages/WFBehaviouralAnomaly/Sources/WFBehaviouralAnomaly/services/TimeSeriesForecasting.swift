import CoreML
import Foundation

public enum ForecastingError: LocalizedError {
  case modelNotFound
  case incompatibleModel(String)
  case invalidInput
  case invalidOutput

  public var errorDescription: String? {
    switch self {
    case .modelNotFound: "The bundled Chronos model is missing."
    case .incompatibleModel(let reason): "The bundled Chronos model is incompatible: \(reason)"
    case .invalidInput: "A Chronos input must contain exactly 512 finite values."
    case .invalidOutput: "Chronos returned an unexpected quantile tensor."
    }
  }
}

public struct ChronosModelDescriptor: Sendable {
  public let modelName: String
  public let resourceName: String
  public let contextLength: Int
  public let predictionLength: Int
  public let quantileLevels: [Double]
  public let inputName: String
  public let outputName: String
  public var maskName: String?

  public static let chronos3Mini = ChronosModelDescriptor(
    modelName: "chronos-3-mini",
    resourceName: "chronos-3-mini",
    contextLength: 512,
    predictionLength: 16,
    quantileLevels: [0.001, 0.005] + (1...99).map { Double($0) / 100 } + [0.995, 0.999],
    inputName: "context",
    outputName: "quantile_forecasts"
  )

  public init(
    modelName: String, resourceName: String, contextLength: Int, predictionLength: Int,
    quantileLevels: [Double], inputName: String, outputName: String
  ) {
    self.modelName = modelName
    self.resourceName = resourceName
    self.contextLength = contextLength
    self.predictionLength = predictionLength
    self.quantileLevels = quantileLevels
    self.inputName = inputName
    self.outputName = outputName
  }
}

public protocol TimeSeriesForecasting: Sendable {
  var contextLength: Int { get }
  var predictionLength: Int { get }
  var modelVersion: String { get }
  func forecastForScoring(_ inputs: [ChronosModelInput], band: ClosedRange<Double>) async throws
    -> [QuantileForecast]
  func forecast(_ inputs: [ChronosModelInput]) async throws -> [QuantileForecast]
}

/// App-side preprocessing and Chronos postprocessing around the exported Core ML graph.
public struct ChronosForecastPipeline: Sendable {
  public let forecaster: any TimeSeriesForecasting

  public init(forecaster: any TimeSeriesForecasting) {
    self.forecaster = forecaster
  }

  public func forecast(context: [Double], channel: SensorChannel, requestedLength: Int? = nil)
    async throws -> QuantileForecast?
  {
    let length = min(
      max(requestedLength ?? forecaster.predictionLength, 1), forecaster.predictionLength)
    guard
      let input = ChronosPreprocessor.makeInput(
        context, contextLength: forecaster.contextLength, channel: channel)
    else { return nil }
    guard let raw = try await forecaster.forecast([input]).first else {
      throw ForecastingError.invalidOutput
    }
    var result = QuantileForecast(
      levels: raw.levels, values: raw.values.map { Array($0.prefix(length)) })

    // Chronos3Pipeline's symmetric averaging mirrors forecasts for negative context.
    if context.filter(\.isFinite).min() != 0 {
      let mirrored = ChronosModelInput(
        channel: channel,
        normalizedContext: input.normalizedContext.map(-),
        mask: input.mask,
        location: -input.location,
        scale: input.scale
      )
      guard let reverse = try await forecaster.forecast([mirrored]).first,
        reverse.values.count == result.values.count,
        reverse.values.allSatisfy({ $0.count >= length })
      else { throw ForecastingError.invalidOutput }
      if reverse.levels.count == result.levels.count,
        zip(result.levels, reverse.levels.reversed()).allSatisfy({ abs($0.0 + $0.1 - 1) < 1e-6 })
      {
        let values = result.values.indices.map { quantile in
          result.values[quantile].indices.map { step in
            (result.values[quantile][step]
              - reverse.values[reverse.values.count - 1 - quantile][step]) / 2
          }
        }
        result = QuantileForecast(levels: result.levels, values: values)
      }
    }

    let finite = context.filter(\.isFinite)
    if !finite.isEmpty && finite.allSatisfy({ $0 >= 0 }) {
      result = QuantileForecast(
        levels: result.levels, values: result.values.map { $0.map { max(0, $0) } })
    }
    if !finite.isEmpty && finite.allSatisfy({ $0.rounded() == $0 }) {
      result = QuantileForecast(
        levels: result.levels, values: result.values.map { $0.map { $0.rounded() } })
    }
    return result
  }
}

extension TimeSeriesForecasting {
  public func forecastForScoring(_ inputs: [ChronosModelInput], band: ClosedRange<Double>)
    async throws -> [QuantileForecast]
  {
    try await forecast(inputs)
  }
}
