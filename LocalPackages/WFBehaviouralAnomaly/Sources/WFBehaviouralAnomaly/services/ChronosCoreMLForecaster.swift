import CoreML
import Foundation

public actor ChronosCoreMLForecaster: TimeSeriesForecasting {
  public nonisolated let contextLength: Int
  public nonisolated let predictionLength: Int
  public nonisolated let modelVersion: String
  private let descriptor: ChronosModelDescriptor
  private let model: MLModel
  private let transposed: Bool
  public static func load(descriptor: ChronosModelDescriptor = .chronos3Mini) async throws
    -> ChronosCoreMLForecaster
  {
    try await Task.detached(priority: .utility) {
      try ChronosCoreMLForecaster(descriptor: descriptor)
    }.value
  }
  public init(
    descriptor d: ChronosModelDescriptor = .chronos3Mini,
    configuration: MLModelConfiguration = MLModelConfiguration(), compiledURL: URL? = nil,
    version: String? = nil
  ) throws {
    #if targetEnvironment(simulator) || os(macOS)
      configuration.computeUnits = .cpuOnly
    #endif
    let url = try compiledURL ?? ChronosModelLocator.compiled(d.resourceName)
    let loaded = try MLModel(contentsOf: url, configuration: configuration)
    let inputs = loaded.modelDescription.inputDescriptionsByName
    let q = d.quantileLevels.count
    let h = d.predictionLength
    guard (1...65536).contains(d.contextLength), (1...4096).contains(h), (3...1024).contains(q),
      d.quantileLevels.allSatisfy({ $0 > 0 && $0 < 1 }),
      zip(d.quantileLevels, d.quantileLevels.dropFirst()).allSatisfy(<),
      inputs[d.inputName]?.multiArrayConstraint?.shape.map(\.intValue) == [1, d.contextLength],
      let shape = loaded.modelDescription.outputDescriptionsByName[d.outputName]?
        .multiArrayConstraint?.shape.map(\.intValue),
      shape == [1, q, h] || shape == [1, h, q],
      inputs.count == (d.maskName == nil ? 1 : 2)
    else { throw ForecastingError.incompatibleModel("Invalid tensor signature") }
    if let mask = d.maskName,
      mask == d.inputName
        || inputs[mask]?.multiArrayConstraint?.shape.map(\.intValue) != [1, d.contextLength]
    {
      throw ForecastingError.incompatibleModel("Invalid mask")
    }
    transposed = shape[1] != q
    descriptor = d
    model = loaded
    contextLength = d.contextLength
    predictionLength = h
    let metadata = loaded.modelDescription.metadata[.versionString] as? String
    let revision = version ?? metadata.flatMap { $0.isEmpty ? nil : $0 } ?? "finite-mask-v1"
    modelVersion = d.modelName + "-" + revision
  }
  public func forecast(_ inputs: [ChronosModelInput]) async throws -> [QuantileForecast] {
    try await forecastForScoring(inputs, band: 0...1)
  }
  public func forecastForScoring(_ inputs: [ChronosModelInput], band: ClosedRange<Double>)
    async throws -> [QuantileForecast]
  {
    // FP16 tails can overflow even when the requested scoring band is finite.
    let levels = descriptor.quantileLevels
    let lower = levels.lastIndex(where: { $0 <= min(band.lowerBound, 0.5) }) ?? 0
    let upper = levels.firstIndex(where: { $0 >= max(band.upperBound, 0.5) }) ?? (levels.count - 1)
    let rows = lower...upper
    guard !inputs.isEmpty else { return [] }
    func tensor(_ values: [Float]) throws -> MLFeatureValue {
      guard values.count == contextLength, values.allSatisfy(\.isFinite) else {
        throw ForecastingError.invalidInput
      }
      let array = try MLMultiArray(shape: [1, NSNumber(value: contextLength)], dataType: .float32)
      for (i, v) in values.enumerated() { array[i] = NSNumber(value: v) }
      return MLFeatureValue(multiArray: array)
    }
    let providers = try inputs.map { input -> MLDictionaryFeatureProvider in
      guard input.location.isFinite, input.scale.isFinite, input.scale > 0 else {
        throw ForecastingError.invalidInput
      }
      var features = [descriptor.inputName: try tensor(input.normalizedContext)]
      if let mask = descriptor.maskName { features[mask] = try tensor(input.mask) }
      return try MLDictionaryFeatureProvider(dictionary: features)
    }
    let batch = try model.predictions(fromBatch: MLArrayBatchProvider(array: providers))
    guard batch.count == inputs.count else { throw ForecastingError.invalidOutput }
    return try inputs.enumerated().map { i, input in
      let q = descriptor.quantileLevels.count
      guard
        let array = batch.features(at: i).featureValue(for: descriptor.outputName)?.multiArrayValue,
        array.shape.map(\.intValue)
          == (transposed ? [1, predictionLength, q] : [1, q, predictionLength])
      else { throw ForecastingError.invalidOutput }
      var values = Array(
        repeating: Array(repeating: 0.0, count: predictionLength), count: rows.count)
      for row in rows {
        for step in 0..<predictionLength {
          let index = [0, transposed ? step : row, transposed ? row : step].map {
            NSNumber(value: $0)
          }
          let value = array[index].doubleValue * input.scale + input.location
          guard value.isFinite else { throw ForecastingError.invalidOutput }
          values[row - lower][step] = value
        }
      }
      return QuantileForecast(levels: Array(levels[rows]), values: values)
    }
  }
}

private enum ChronosModelLocator {
  static let lock = NSLock()
  static var cache = [URL: URL]()
  static func compiled(_ name: String) throws -> URL {
    try lock.withLock {
      if let url = Bundle.module.url(forResource: name, withExtension: "mlmodelc") { return url }
      guard
        let source = Bundle.module.url(forResource: name, withExtension: "mlpackage")
          ?? Bundle.module.url(forResource: name, withExtension: "mlmodel")
      else { throw ForecastingError.modelNotFound }
      if let url = cache[source], FileManager.default.fileExists(atPath: url.path) { return url }
      let compiled = try MLModel.compileModel(at: source)
      cache[source] = compiled
      return compiled
    }
  }
}
