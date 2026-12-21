import XCTest
@testable import RCVisionCore

final class CoreTests: XCTestCase {
    func testMailboxKeepsOnlyNewestAndReleasesConsumedValue() {
        let mailbox = LatestValueMailbox<Int>()
        XCTAssertFalse(mailbox.offer(1))
        for value in 2...10_000 { XCTAssertTrue(mailbox.offer(value)) }
        XCTAssertEqual(mailbox.take(), 10_000)
        XCTAssertNil(mailbox.take())
        XCTAssertFalse(mailbox.offer(42)); XCTAssertEqual(mailbox.take(), 42)
    }
    func testConfigurationRejectsUnsafeValues() throws {
        XCTAssertEqual(try StreamConfiguration().validated(), StreamConfiguration())
        for configuration in [StreamConfiguration(width: -1), StreamConfiguration(fps: 0), StreamConfiguration(fps: 61), StreamConfiguration(quality: .nan), StreamConfiguration(quality: 1.1)] {
            XCTAssertThrowsError(try configuration.validated())
        }
    }
    func testFragmentedHeadersAndQuery() throws {
        XCTAssertNil(try HTTPRequest.parse(Data("GET /stream HTTP/1.1\r\nHost: phone".utf8)))
        let request = try XCTUnwrap(HTTPRequest.parse(Data("GET /stream?t=123 HTTP/1.1\r\nHost: phone\r\n\r\n".utf8)))
        XCTAssertEqual(request.method, "GET"); XCTAssertEqual(request.path, "/stream")
        XCTAssertThrowsError(try HTTPRequest.parse(Data("bad request\r\n\r\n".utf8)))
        XCTAssertThrowsError(try HTTPRequest.parse(Data(repeating: 65, count: HTTPRequest.maximumHeaderBytes + 1)))
    }
    func testMultipartHasExactBinaryLengthAndMonotonicTimestamp() {
        let jpeg = Data([0xff, 0xd8, 0, 10, 13, 0xff, 0xd9])
        let part = HTTPWire.multipart(EncodedFrame(jpeg: jpeg, timestamp: 1234.125))
        let header = Data("--rcvision-frame\r\nContent-Type: image/jpeg\r\nContent-Length: 7\r\nX-Timestamp: 1234.125\r\n\r\n".utf8)
        XCTAssertEqual(part, header + jpeg + Data("\r\n".utf8))
        let response = HTTPWire.response(type: "image/jpeg", body: jpeg)
        XCTAssertTrue(response.starts(with: Data("HTTP/1.1 200 OK\r\n".utf8)))
        XCTAssertTrue(response.suffix(jpeg.count) == jpeg)
    }
    func testConcurrentMailboxRemainsUsable() {
        let mailbox = LatestValueMailbox<Int>()
        DispatchQueue.concurrentPerform(iterations: 1000) { mailbox.offer($0) }
        XCTAssertNotNil(mailbox.take()); XCTAssertNil(mailbox.take())
    }
}
