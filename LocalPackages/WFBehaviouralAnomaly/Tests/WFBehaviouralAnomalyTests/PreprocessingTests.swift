import XCTest

@testable import WFBehaviouralAnomaly

final class PreprocessingTests: XCTestCase {
  func testRing() {
    var buffer = RingBuffer<Int>(capacity: 3)
    (0..<10).forEach { buffer.append($0) }
    XCTAssertEqual(buffer.values, [7, 8, 9])
    XCTAssertEqual(buffer.last, 9)
    buffer.clear()
    XCTAssertNil(buffer.last)
  }
  func testMask() {
    let input = ChronosPreprocessor.makeInput([1, .nan, 3], contextLength: 4, channel: .roll)
    XCTAssertEqual(input?.mask, [0, 1, 0, 1])
    XCTAssertEqual(input?.normalizedContext, [0, -1, 0, 1])
  }
  func testFlat() { XCTAssertEqual(ChronosPreprocessor.normalize([5, 5])?.scale, 1) }
  func testMissing() { XCTAssertNil(ChronosPreprocessor.normalize([.nan, .infinity])) }
  func testResample() {
    let result = TimeSeriesResampler.resample(
      [
        .init(timestamp: 0, value: 1), .init(timestamp: 0.4, value: 5),
        .init(timestamp: 1, value: 7),
      ], count: 11, endTime: 1, rate: 10, maxGap: 0.5)
    XCTAssertEqual(result[3], 4, accuracy: 1e-6)
    XCTAssertTrue(result[5].isNaN)
    XCTAssertEqual(result[10], 7)
  }
}
