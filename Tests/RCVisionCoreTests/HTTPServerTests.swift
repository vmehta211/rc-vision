import XCTest
import Foundation
import Network
@testable import RCVisionCore

private final class StreamProbe {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "rcvision.test.peer")
    private let lock = NSLock()
    private var data = Data()
    private let header: XCTestExpectation
    private let frame: XCTestExpectation
    private var sawHeader = false
    private var sawFrame = false
    init(port: UInt16, header: XCTestExpectation, frame: XCTestExpectation) {
        self.header = header; self.frame = frame
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state {
                self.connection.send(content: Data("GET /stream HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                self.receive()
            }
        }
        connection.start(queue: queue)
    }
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [weak self] bytes, _, complete, error in
            guard let self else { return }
            self.lock.lock()
            if let bytes { self.data.append(bytes) }
            if !self.sawHeader, self.data.range(of: Data("multipart/x-mixed-replace".utf8)) != nil {
                self.sawHeader = true; self.header.fulfill()
            }
            if !self.sawFrame, self.data.range(of: Data("test-jpeg".utf8)) != nil {
                self.sawFrame = true; self.frame.fulfill()
            }
            self.lock.unlock()
            if !complete && error == nil { self.receive() }
        }
    }
    func contents() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    func stop() { connection.cancel() }
}

final class HTTPServerTests: XCTestCase {
    private func launch() -> (HTTPServer, UInt16, Metrics) {
        let metrics = Metrics(), port = UInt16.random(in: 30_000...55_000)
        let server = HTTPServer(metrics: metrics, wifiOnly: false)
        let ready = expectation(description: "listener ready")
        server.statusProvider = { ["cameraRunning": true] }
        server.settingsProvider = { ["remoteSettingsWritable": false] }
        server.capabilitiesProvider = { ["cameras": []] }
        server.onState = { message in if message.hasPrefix("Listening") { ready.fulfill() } }
        server.start(port: port)
        wait(for: [ready], timeout: 5)
        return (server, port, metrics)
    }
    private func get(_ path: String, port: UInt16, method: String = "GET") -> (Int, Data) {
        let done = expectation(description: path)
        var code = 0, body = Data()
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method; request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request) { data, response, error in
            XCTAssertNil(error)
            code = (response as? HTTPURLResponse)?.statusCode ?? 0; body = data ?? Data(); done.fulfill()
        }.resume()
        wait(for: [done], timeout: 6)
        return (code, body)
    }
    func testRoutesAndOfflineViewerResource() throws {
        let (server, port, _) = launch(); defer { server.stop() }
        let home = get("/", port: port)
        XCTAssertEqual(home.0, 200); XCTAssertTrue(String(decoding: home.1, as: UTF8.self).contains("Set up your track"))
        XCTAssertFalse(String(decoding: home.1, as: UTF8.self).contains("https://"))
        for path in ["/api/health", "/api/status", "/api/camera/capabilities", "/api/camera/settings"] {
            let response = get(path, port: port); XCTAssertEqual(response.0, 200)
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: response.1) as? [String: Any])
        }
        let manifest = get("/manifest.webmanifest",port:port)
        XCTAssertEqual(manifest.0,200)
        let app = try XCTUnwrap(try JSONSerialization.jsonObject(with:manifest.1) as? [String:Any])
        XCTAssertEqual(app["display"] as? String,"standalone"); XCTAssertEqual(app["start_url"] as? String,"/")
        let icon = get("/app-icon.png",port:port)
        XCTAssertEqual(icon.0,200); XCTAssertEqual(Array(icon.1.prefix(8)),[137,80,78,71,13,10,26,10])
        XCTAssertEqual(get("/snapshot", port: port).0, 503)
        XCTAssertEqual(get("/absent", port: port).0, 404)
        XCTAssertEqual(get("/api/camera/settings", port: port, method: "POST").0, 405)
    }
    func testTwoSimultaneousClientsSnapshotAndReconnect() {
        let (server, port, metrics) = launch(); defer { server.stop() }
        let headers = (0..<2).map { expectation(description: "client \($0) header") }
        let frames = (0..<2).map { expectation(description: "client \($0) frame") }
        let peers = (0..<2).map { StreamProbe(port: port, header: headers[$0], frame: frames[$0]) }
        defer { peers.forEach { $0.stop() } }
        peers.forEach { $0.start() }
        wait(for: headers, timeout: 5)
        XCTAssertEqual(metrics.snapshot()["clients"], 2)
        server.publish(EncodedFrame(jpeg: Data("test-jpeg".utf8), timestamp: 42.5))
        wait(for: frames, timeout: 5)
        for peer in peers {
            XCTAssertNotNil(peer.contents().range(of: Data("X-Timestamp: 42.5".utf8)))
            XCTAssertNotNil(peer.contents().range(of: Data("Content-Length: 9".utf8)))
        }
        let snapshot = get("/snapshot", port: port)
        XCTAssertEqual(snapshot.0, 200); XCTAssertEqual(snapshot.1, Data("test-jpeg".utf8))
        peers[0].stop()
        let header = expectation(description: "reconnected header"), frame = expectation(description: "reconnected frame")
        let reconnected = StreamProbe(port: port, header: header, frame: frame); defer { reconnected.stop() }
        reconnected.start(); wait(for: [header], timeout: 5)
        server.publish(EncodedFrame(jpeg: Data("test-jpeg".utf8), timestamp: 43))
        wait(for: [frame], timeout: 5)
        XCTAssertNotNil(reconnected.contents().range(of: Data("X-Timestamp: 43.0".utf8)))
    }
    func testTrackingCommandsValidateJSONAndOrigin() {
        let (server, port, _) = launch(); defer { server.stop() }
        let received = expectation(description: "valid reset delivered")
        server.trackingHandler = { command in XCTAssertEqual(command.action, "reset"); received.fulfill() }
        func post(_ body: String, type: String = "application/json", origin: String? = nil) -> Int {
            let done = expectation(description: "tracking POST")
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/tracking")!)
            request.httpMethod = "POST"; request.httpBody = Data(body.utf8)
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
            var status = 0
            URLSession.shared.dataTask(with: request) { _, response, error in
                XCTAssertNil(error); status = (response as? HTTPURLResponse)?.statusCode ?? 0; done.fulfill()
            }.resume()
            wait(for: [done], timeout: 5)
            return status
        }
        XCTAssertEqual(post("{\"action\":\"reset\"}"), 202)
        wait(for: [received], timeout: 2)
        XCTAssertEqual(post("{\"action\":\"select\"}"), 400)
        XCTAssertEqual(post("{\"action\":\"reset\"}", type: "text/plain"), 415)
        XCTAssertEqual(post("{\"action\":\"reset\"}", origin: "https://unrelated.example"), 403)
        XCTAssertEqual(get("/api/tracking", port: port).0, 200)
    }
    func testRecordingDownloadsStreamAllChunksAndRejectUnknownFiles() throws {
        let (server,port,_) = launch(); defer { server.stop() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mov")
        defer { try? FileManager.default.removeItem(at:url) }
        let content = Data((0..<200_123).map { UInt8($0 % 251) })
        try content.write(to:url)
        server.recordingsProvider = { ["files":[["name":url.lastPathComponent]]] }
        server.recordingFileProvider = { $0 == url.lastPathComponent ? url : nil }
        let list = get("/api/recordings",port:port)
        XCTAssertEqual(list.0,200)
        XCTAssertTrue(String(decoding:list.1,as:UTF8.self).contains(url.lastPathComponent))
        let download = get("/recordings/"+url.lastPathComponent,port:port)
        XCTAssertEqual(download.0,200); XCTAssertEqual(download.1,content)
        XCTAssertEqual(get("/recordings/missing.mov",port:port).0,404)
        XCTAssertEqual(get("/recordings/%2Fprivate.mov",port:port).0,404)
    }
    func testRemoteControlsAndCourseCommandsUseOriginChecksAndReportRejections() throws {
        let (server,port,_) = launch(); defer { server.stop() }
        server.controlHandler = { command,reply in reply(command.action != "restartCamera","Stop the session first") }
        server.trackingCommandHandler = { command,reply in reply(command.action == "course","Session is not ready") }
        func post(_ path:String,_ body:Data,origin:String? = nil) -> Int {
            let done = expectation(description:path)
            var request = URLRequest(url:URL(string:"http://127.0.0.1:\(port)\(path)")!)
            request.httpMethod = "POST"; request.httpBody = body; request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            if let origin { request.setValue(origin,forHTTPHeaderField:"Origin") }
            var status = 0
            URLSession.shared.dataTask(with:request) { _,response,error in XCTAssertNil(error); status = (response as? HTTPURLResponse)?.statusCode ?? 0; done.fulfill() }.resume()
            wait(for:[done],timeout:5); return status
        }
        XCTAssertEqual(post("/api/control",Data("{\"action\":\"capture\",\"enabled\":false}".utf8)),202)
        XCTAssertEqual(post("/api/control",Data("{\"action\":\"capture\"}".utf8)),400)
        XCTAssertEqual(post("/api/control",Data("{\"action\":\"capture\",\"enabled\":false}".utf8),origin:"https://outside.example"),403)
        XCTAssertEqual(post("/api/control",Data("{\"action\":\"restartCamera\"}".utf8)),409)
        XCTAssertEqual(post("/api/tracking",Data("{\"action\":\"start\"}".utf8)),409)
        let points = (0..<32).map { i in TrackPoint(x:0.5+0.4*cos(Double(i)*2*Double.pi/32),y:0.5+0.4*sin(Double(i)*2*Double.pi/32)) }
        let inner = (0..<32).map { i in TrackPoint(x:0.5+0.15*cos(Double(i)*2*Double.pi/32),y:0.5+0.15*sin(Double(i)*2*Double.pi/32)) }
        let command = TrackingCommand(action:"course",course:CourseConfiguration(outer:TrackPolygon(points:points),infield:TrackPolygon(points:inner)),revision:UUID().uuidString)
        let body = try JSONEncoder().encode(command)
        XCTAssertGreaterThan(body.count,2048); XCTAssertLessThan(body.count,HTTPRequest.maximumBodyBytes)
        XCTAssertEqual(post("/api/tracking",body),202)
    }
    func testInvalidPortReportsFailure() {
        let server = HTTPServer(metrics: Metrics(), wifiOnly: false)
        let failed = expectation(description: "invalid port rejected")
        server.onState = { if $0.hasPrefix("Server failed") { failed.fulfill() } }
        server.start(port: 0); wait(for: [failed], timeout: 3); server.stop()
    }
}
