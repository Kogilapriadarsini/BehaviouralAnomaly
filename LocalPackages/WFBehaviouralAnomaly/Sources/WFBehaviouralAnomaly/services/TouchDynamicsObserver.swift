import Foundation

#if os(iOS)
  import UIKit
#endif
@MainActor public protocol TouchEventSource {
  func startTouch(receive: @escaping @MainActor (TouchEvent) -> Void)
  func stopTouch()
}
extension TouchEvent {
  static func classify(end: Double, duration: Double, distance: Double) -> Self? {
    if duration >= 0 && duration <= 0.35 && distance < 10 { return .tap(timestamp: end) }
    if duration >= 0.02 && distance >= 20 {
      return .swipe(timestamp: end, velocity: distance / duration)
    }
    return nil
  }
}
@MainActor public final class TouchDynamicsObserver: TouchEventSource {
  public init() {}
  private var handler: ((TouchEvent) -> Void)?
  public func startTouch(receive: @escaping @MainActor (TouchEvent) -> Void) {
    handler = receive
    toggle(true)
  }
  public func stopTouch() {
    handler = nil
    toggle(false)
  }
  private func toggle(_ enabled: Bool) {
    #if os(iOS)
      recognizers.removeAll { $0.view == nil }
      recognizers.forEach { $0.isEnabled = enabled }
    #endif
  }
  #if os(iOS)
    private var recognizers = [TouchDynamicsRecognizer]()
    public func attach(to window: UIWindow) {
      guard window.windowLevel == .normal, !recognizers.contains(where: { $0.view === window })
      else { return }
      let r = TouchDynamicsRecognizer(target: nil, action: nil)
      r.cancelsTouchesInView = false
      r.delaysTouchesBegan = false
      r.delaysTouchesEnded = false
      r.delegate = r
      r.isEnabled = handler != nil
      r.emit = { [weak self] in self?.handler?($0) }
      window.addGestureRecognizer(r)
      recognizers.append(r)
    }
  #endif
}
#if os(iOS)
  private final class TouchDynamicsRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var emit: ((TouchEvent) -> Void)?
    private var start: (CGPoint, Double)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      guard start == nil, touches.count == 1, let t = touches.first, t.type == .direct else {
        state = .failed
        return
      }
      start = (t.location(in: view), t.timestamp)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
      defer { state = .failed }
      guard let start, let t = touches.first else { return }
      let p = t.location(in: view)
      if let value = TouchEvent.classify(
        end: t.timestamp, duration: t.timestamp - start.1,
        distance: hypot(p.x - start.0.x, p.y - start.0.y))
      {
        emit?(value)
      }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func reset() {
      super.reset()
      start = nil
    }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
      false
    }
  }
#endif
