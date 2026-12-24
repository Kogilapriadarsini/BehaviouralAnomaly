import XCTest

@testable import WFBehaviouralAnomaly

final class ServicesTests: XCTestCase {
  func testBundledModelBatch() async throws {
    let model = try await ChronosCoreMLForecaster.load()
    let input = try XCTUnwrap(
      ChronosPreprocessor.makeInput(
        (0..<512).map { sin(Double($0)) }, contextLength: 512, channel: .pitch))
    let results = try await model.forecast([input, input])
    XCTAssertEqual(results.count, 2)
    XCTAssertEqual(results.first?.values.count, 103)
    XCTAssertEqual(results.first?.values.first?.count, 16)
  }
}
extension ServicesTests {
  func testSignal() throws {
    let signal = AnomalyRiskSignal(
      level: .medium, score: 0.456, modelVersion: "v", isCalibrating: true, channelCount: 4)
    let dict =
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(signal)) as! [String: Any]
    XCTAssertEqual(
      Set(dict.keys), ["level", "score", "modelVersion", "isCalibrating", "channelCount"])
    XCTAssertEqual(signal.score, 0.46)
  }
  func testProfile() throws {
    var p = HandlingProfile(modelVersion: "v")
    p.enroll([.nan, 1], channel: .roll, cap: 2)
    p.enroll([.nan, .nan], channel: .roll, cap: 2)
    let profile = try JSONDecoder().decode(HandlingProfile.self, from: JSONEncoder().encode(p))
    let values = profile.contexts(.roll, limit: 2)
    XCTAssertEqual(values.count, 1)
    XCTAssertTrue(values[0][0].isNaN)
  }
  func testTouch() {
    XCTAssertEqual(TouchEvent.classify(end: 1, duration: 0.2, distance: 8), .tap(timestamp: 1))
    XCTAssertNil(TouchEvent.classify(end: 1, duration: 0.2, distance: 15))
    XCTAssertEqual(
      TouchEvent.classify(end: 1, duration: 0.2, distance: 30), .swipe(timestamp: 1, velocity: 150))
  }
}
