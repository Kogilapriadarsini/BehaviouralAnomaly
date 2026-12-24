import Foundation

public actor ChronosModelProvider {
  public static let modelInstalledNotification = Notification.Name(
    "BehavioralAnomaly.modelInstalled")
  private let downloader: ChronosModelDownloader?
  private let events: any AnomalyEventReporting
  private var cached: (any TimeSeriesForecasting)?
  private var retry = 0.0
  private var loading = false
  public init(
    source: ChronosModelSource? = nil, events: any AnomalyEventReporting = NoAnomalyEvents()
  ) {
    downloader = source.map { ChronosModelDownloader(source: $0) }
    self.events = events
  }
  public func makeForecaster() async throws -> any TimeSeriesForecasting {
    if let cached { return cached }
    if let model = await downloader?.existing() {
      cached = model
      return model
    }
    do {
      let model = try await ChronosCoreMLForecaster.load()
      if cached == nil { cached = model }
      return cached ?? model
    } catch {
      guard downloader != nil else { throw error }
      startDownloadIfNeeded()
      throw ModelDownloadError.downloading
    }
  }
  public func startDownloadIfNeeded() {
    guard let downloader, !loading, ProcessInfo.processInfo.systemUptime >= retry else { return }
    loading = true
    Task(priority: .utility) {
      defer { loading = false }
      let start = ProcessInfo.processInfo.systemUptime
      if let installed = await downloader.existing() {
        cached = installed
      } else {
        events.report(.modelDownloadStarted(downloader.source.name))
        do {
          let model = try await downloader.ensureInstalled()
          cached = model
          events.report(
            .modelDownloadCompleted(
              model.modelVersion, bytes: await downloader.installedSize(),
              seconds: ProcessInfo.processInfo.systemUptime - start))
        } catch {
          retry = ProcessInfo.processInfo.systemUptime + 600
          events.report(
            .modelDownloadFailed((error as? ModelDownloadError)?.rawValue ?? "download_failed"))
          return
        }
      }
      NotificationCenter.default.post(name: Self.modelInstalledNotification, object: self)
    }
  }
}
