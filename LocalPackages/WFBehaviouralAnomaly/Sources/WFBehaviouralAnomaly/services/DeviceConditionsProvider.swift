import Foundation

#if os(iOS)
  import UIKit
  import CoreMotion
#endif
public struct DeviceConditions: Sendable {
  public var isUserInMotion = false, isAssistiveInputActive = false, lowPower = false,
    thermal = false
  public init() {}
}
@MainActor public protocol DeviceConditionsProviding {
  var current: DeviceConditions { get }
  func startMonitoring()
  func stopMonitoring()
}
@MainActor public final class SystemDeviceConditionsProvider: DeviceConditionsProviding {
  #if os(iOS)
    private var activity: CMMotionActivityManager?
  #endif
  private var moving = false
  public init() {}
  public var current: DeviceConditions {
    var value = DeviceConditions()
    value.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    value.thermal =
      ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    #if os(iOS)
      value.isAssistiveInputActive =
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        || UIAccessibility.isAssistiveTouchRunning
    #endif
    value.isUserInMotion = moving
    return value
  }
  public func startMonitoring() {
    #if os(iOS)
      if activity == nil, CMMotionActivityManager.isActivityAvailable(),
        CMMotionActivityManager.authorizationStatus() == .authorized
      {
        let manager = CMMotionActivityManager()
        activity = manager
        manager.startActivityUpdates(to: .main) { [weak self, weak manager] a in
          guard let self, let manager, self.activity === manager, let a else { return }
          self.moving = a.walking || a.running || a.cycling || a.automotive
        }
      }
    #endif
  }
  public func stopMonitoring() {
    #if os(iOS)
      activity?.stopActivityUpdates()
      activity = nil
    #endif
    moving = false
  }
}
