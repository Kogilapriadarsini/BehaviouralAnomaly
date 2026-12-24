import Foundation

@MainActor public final class ReplaySensorSource: MotionSensorSource, TouchEventSource {
  private let recording: SensorRecording
  private let loop: Bool
  private var task: Task<Void, Never>?
  private var motion: ((MotionReading) -> Void)?
  private var touch: ((TouchEvent) -> Void)?
  public var isAvailable: Bool { !recording.motion.isEmpty }
  public init(_ recording: SensorRecording, loop: Bool = false) {
    self.recording = recording
    self.loop = loop
  }
  public func startMotion(rate: Double, receive: @escaping @MainActor (MotionReading) -> Void) {
    motion = receive
    start()
  }
  public func startTouch(receive: @escaping @MainActor (TouchEvent) -> Void) {
    touch = receive
    start()
  }
  public func stopMotion() {
    motion = nil
    stopIfIdle()
  }
  public func stopTouch() {
    touch = nil
    stopIfIdle()
  }
  private func stopIfIdle() {
    if motion == nil && touch == nil {
      task?.cancel()
      task = nil
    }
  }
  private func start() {
    guard task == nil else { return }
    task = Task { [weak self, recording, loop] in
      let origin = min(
        recording.motion.first?.timestamp ?? .infinity,
        recording.touches.first?.timestamp ?? .infinity)
      guard origin.isFinite else { return }
      repeat {
        let offset = ProcessInfo.processInfo.systemUptime - origin
        var m = 0
        var t = 0
        while !Task.isCancelled && self != nil
          && (m < recording.motion.count || t < recording.touches.count)
        {
          let now = ProcessInfo.processInfo.systemUptime - offset
          while m < recording.motion.count && recording.motion[m].timestamp <= now {
            let r = recording.motion[m]
            self?.motion?(
              .init(
                timestamp: r.timestamp + offset, accelerationMagnitude: r.accelerationMagnitude,
                rotationRateMagnitude: r.rotationRateMagnitude, pitch: r.pitch, roll: r.roll))
            m += 1
          }
          while t < recording.touches.count && recording.touches[t].timestamp <= now {
            switch recording.touches[t] {
            case .tap(let time): self?.touch?(.tap(timestamp: time + offset))
            case .swipe(let time, let v):
              self?.touch?(.swipe(timestamp: time + offset, velocity: v))
            }
            t += 1
          }
          try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(30))
      } while loop && !Task.isCancelled && self != nil
    }
  }
}
