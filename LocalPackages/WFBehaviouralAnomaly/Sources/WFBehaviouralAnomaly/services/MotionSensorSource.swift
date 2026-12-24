import Foundation

#if os(iOS)
  import CoreMotion
#endif
@MainActor public protocol MotionSensorSource {
  var isAvailable: Bool { get }
  func startMotion(rate: Double, receive: @escaping @MainActor (MotionReading) -> Void)
  func stopMotion()
}
@MainActor public final class CoreMotionSensorSource: MotionSensorSource {
  public init() {}
  #if os(iOS)
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
      let queue = OperationQueue()
      queue.maxConcurrentOperationCount = 1
      queue.qualityOfService = .utility
      return queue
    }()
    public var isAvailable: Bool { manager.isDeviceMotionAvailable }
    public func startMotion(rate: Double, receive: @escaping @MainActor (MotionReading) -> Void) {
      manager.deviceMotionUpdateInterval = 1 / min(100, max(1, rate))
      manager.startDeviceMotionUpdates(to: queue) { data, error in
        guard let data, error == nil else { return }
        let a = data.userAcceleration
        let r = data.rotationRate
        let reading = MotionReading(
          timestamp: data.timestamp, accelerationMagnitude: hypot(hypot(a.x, a.y), a.z),
          rotationRateMagnitude: hypot(hypot(r.x, r.y), r.z), pitch: data.attitude.pitch,
          roll: data.attitude.roll)
        if reading.isValid { DispatchQueue.main.async { receive(reading) } }
      }
    }
    public func stopMotion() { manager.stopDeviceMotionUpdates() }
  #else
    public var isAvailable: Bool { false }
    public func startMotion(rate: Double, receive: @escaping @MainActor (MotionReading) -> Void) {}
    public func stopMotion() {}
  #endif
}
