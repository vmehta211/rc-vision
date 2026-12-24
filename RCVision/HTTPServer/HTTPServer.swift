import Foundation
import Network

/// All connection state belongs to queue. Each stream has one send in flight;
/// newer frames are discarded for a slow peer, never queued behind its send.
public final class HTTPServer {
    private final class Client {
        let connection: NWConnection
        var header = Data()
        var file: FileHandle?
        var remainingBytes: UInt64 = 0
        var streaming = false
        var sending = false
        var lastProgress = ProcessInfo.processInfo.systemUptime
        init(_ connection: NWConnection) { self.connection = connection }
    }
    private let queue = DispatchQueue(label: "rcvision.http")
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var latest: EncodedFrame?
    private let incoming = LatestValueMailbox<EncodedFrame>()
    private var timer: DispatchSourceTimer?
    private let metrics: Metrics
    private let wifiOnly: Bool
    private let viewer = Bundle.module.url(forResource: "index", withExtension: "html", subdirectory: "WebInterface").flatMap { try? Data(contentsOf: $0) }
    private let manifest = Bundle.module.url(forResource:"manifest",withExtension:"webmanifest",subdirectory:"WebInterface").flatMap { try? Data(contentsOf:$0) }
    private lazy var homeIcon = Bundle.module.url(forResource:"app-icon",withExtension:"png",subdirectory:"WebInterface").flatMap { try? Data(contentsOf:$0) }
    public var statusProvider: () -> [String: Any] = { [:] }
    public var capabilitiesProvider: () -> [String: Any] = { [:] }
    public var settingsProvider: () -> [String: Any] = { [:] }
    public var recordingsProvider: () -> [String: Any] = { [:] }
    public var recordingFileProvider: (String) -> URL? = { _ in nil }
    public var benchmarkProvider: () -> [String:Any] = {[:]}
    public var trackingProvider: () -> [String: Any] = { [:] }
    public var trackingCommandHandler: ((TrackingCommand, @escaping (Bool,String) -> Void) -> Void)?
    public var controlHandler: ((RemoteControlCommand, @escaping (Bool,String) -> Void) -> Void)?
    public var trackingHandler: ((TrackingCommand) -> Void)?
    public var onState: (String) -> Void = { _ in }
    public init(metrics: Metrics, wifiOnly: Bool = true) { self.metrics = metrics; self.wifiOnly = wifiOnly }

    public func start(port: UInt16 = 8080) {
        queue.async { [self] in
            stopOnQueue()
            do {
                guard let endpointPort = NWEndpoint.Port(rawValue: port), port != 0 else { throw ServerError.invalidPort }
                let parameters = NWParameters.tcp
                if wifiOnly { parameters.requiredInterfaceType = .wifi }
                parameters.allowLocalEndpointReuse = true
                let newListener = try NWListener(using: parameters, on: endpointPort)
                listener = newListener
                newListener.service = NWListener.Service(name: "RC Vision", type: "_http._tcp")
                newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                    guard let self, let newListener, self.listener === newListener else { return }
                    switch state {
                    case .ready: self.onState("Listening on port \(port)")
                    case .failed(let error): self.onState("Server failed: \(error.localizedDescription)"); self.stopOnQueue()
                    case .waiting(let error): self.onState("Waiting for Wi-Fi: \(error.localizedDescription)")
                    default: break
                    }
                }
                newListener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                newListener.start(queue: queue)
                let tick = DispatchSource.makeTimerSource(queue: queue)
                tick.schedule(deadline: .now(), repeating: .milliseconds(10))
                tick.setEventHandler { [weak self] in self?.drain() }
                timer = tick; tick.resume()
            } catch { onState("Server failed: \(error.localizedDescription)") }
        }
    }
    public func stop() { queue.async { self.stopOnQueue(); self.onState("Stopped") } }
    public func publish(_ frame: EncodedFrame) { if incoming.offer(frame) { metrics.add("dropped") } }
    private func stopOnQueue() {
        listener?.cancel(); listener = nil
        timer?.cancel(); timer = nil
        for client in clients.values { try? client.file?.close(); client.connection.cancel() }
        clients.removeAll(); latest = nil; _ = incoming.take(); metrics.set("clients", 0)
    }
    private func accept(_ connection: NWConnection) {
        // Bound sockets as well as frames, including clients that never send a request.
        guard clients.count < 16 else { connection.cancel(); return }
        let id = UUID(); clients[id] = Client(connection)
        connection.stateUpdateHandler = { [weak self] state in
            switch state { case .failed, .cancelled: self?.remove(id); default: break }
        }
        connection.start(queue: queue); receive(id)
    }
    private func remove(_ id: UUID) {
        if let client = clients.removeValue(forKey:id) { try? client.file?.close(); client.connection.cancel() }
        metrics.set("clients", Double(clients.values.filter { $0.streaming }.count))
    }
    private func receive(_ id: UUID) {
        guard let client = clients[id] else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self, self.clients[id] === client else { return }
            if let data { client.header.append(data) }
            do {
                if let request = try HTTPRequest.parse(client.header) { self.route(request, id: id); return }
                if complete || error != nil { self.remove(id) } else { self.receive(id) }
            } catch { self.reply(id, status: "400 Bad Request", text: "Invalid or oversized request") }
        }
    }
    private func route(_ request: HTTPRequest, id: UUID) {
        if request.path == "/api/control" { control(request,id:id); return }
        if request.path == "/api/tracking" { tracking(request, id: id); return }
        guard request.method == "GET" else { reply(id, status: "405 Method Not Allowed", text: "Read-only M1/M2 server"); return }
        if request.path.hasPrefix("/recordings/") {
            let name = String(request.path.dropFirst("/recordings/".count))
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }),
                  let url = recordingFileProvider(name), url.lastPathComponent == name else { reply(id,status:"404 Not Found",text:"Recording not found"); return }
            download(url,id:id); return
        }
        switch request.path {
        case "/":
            guard let page = viewer else { reply(id, status: "500 Internal Server Error", text: "Missing viewer"); return }
            sendResponse(id, type: "text/html; charset=utf-8", body: page)
        case "/manifest.webmanifest":
            guard let manifest else { reply(id,status:"404 Not Found",text:"Manifest unavailable"); return }
            sendResponse(id,type:"application/manifest+json",body:manifest)
        case "/app-icon.png", "/apple-touch-icon.png":
            guard let homeIcon else { reply(id,status:"404 Not Found",text:"Icon unavailable"); return }
            sendResponse(id,type:"image/png",body:homeIcon)
        case "/stream":
            guard let client = clients[id] else { return }
            client.header.removeAll(keepingCapacity: false); client.streaming = true; client.sending = true
            metrics.set("clients", Double(clients.values.filter { $0.streaming }.count))
            let header = Data("HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=\(HTTPWire.boundary)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
            send(header, id: id, close: false)
            // Keep a read pending to detect browser closure even while camera is paused.
            client.connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in self?.remove(id) }
        case "/snapshot":
            guard let latest else { reply(id, status: "503 Service Unavailable", text: "Waiting for camera"); return }
            sendResponse(id, type: "image/jpeg", body: latest.jpeg)
        case "/api/benchmark": json(id,object:benchmarkProvider())
        case "/api/recordings": json(id,object:recordingsProvider())
        case "/api/status": json(id, object: statusProvider().merging(["metrics": metrics.snapshot()]) { _, new in new })
        case "/api/health": json(id, object: ["ok": true, "milestone": "M1/M2"])
        case "/api/camera/capabilities": json(id, object: capabilitiesProvider())
        case "/api/camera/settings": json(id, object: settingsProvider())
        default: reply(id, status: "404 Not Found", text: "Not found")
        }
    }
    private func download(_ url: URL, id: UUID) {
        guard let client = clients[id] else { return }
        do {
            let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            client.file = try FileHandle(forReadingFrom:url); client.remainingBytes = UInt64(size)
            client.sending = true; client.lastProgress = ProcessInfo.processInfo.systemUptime
            let type = ["mov":"video/quicktime","jsonl":"application/x-ndjson","jpg":"image/jpeg","json":"application/json"][url.pathExtension] ?? "application/octet-stream"
            let disposition = url.pathExtension == "jpg" ? "inline" : "attachment"
            let header = Data("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Disposition: \(disposition); filename=\"\(url.lastPathComponent)\"\r\nContent-Length: \(size)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
            sendFilePart(header,id:id)
        } catch { reply(id,status:"500 Internal Server Error",text:"Recording unavailable") }
    }
    private func sendFilePart(_ data: Data, id: UUID) {
        guard let client = clients[id] else { return }
        client.connection.send(content:data,completion:.contentProcessed { [weak self] error in
            guard let self, self.clients[id] === client else { return }
            guard error == nil else { self.remove(id); return }
            self.metrics.add("bytes",Double(data.count)); client.lastProgress = ProcessInfo.processInfo.systemUptime
            guard client.remainingBytes > 0 else { self.remove(id); return }
            do {
                let chunk = try client.file?.read(upToCount:Int(min(65536,client.remainingBytes))) ?? Data()
                guard !chunk.isEmpty else { self.remove(id); return }
                client.remainingBytes -= UInt64(chunk.count)
                self.sendFilePart(chunk,id:id)
            } catch { self.remove(id) }
        })
    }
    private func tracking(_ request: HTTPRequest, id: UUID) {
        if request.method == "GET" { json(id, object: trackingProvider()); return }
        guard request.method == "POST" else { reply(id, status: "405 Method Not Allowed", text: "Use GET or POST"); return }
        guard validMutation(request,id:id) else { return }
        guard let command = try? JSONDecoder().decode(TrackingCommand.self, from: request.body), command.isValid else { reply(id, status: "400 Bad Request", text: "Invalid tracking command or normalized coordinates"); return }
        if let handler = trackingCommandHandler {
            handler(command) { [weak self] accepted,message in self?.queue.async {
                guard let self, self.clients[id] != nil else { return }
                if accepted { self.json(id,object:["accepted":true],status:"202 Accepted") }
                else { self.reply(id,status:"409 Conflict",text:message) }
            } }; return
        }
        guard let trackingHandler else { reply(id, status: "503 Service Unavailable", text: "Tracking unavailable"); return }
        trackingHandler(command)
        json(id, object: ["accepted": true], status: "202 Accepted")
    }
    private func validMutation(_ request:HTTPRequest,id:UUID) -> Bool {
        guard request.headers["content-type"]?.split(separator:";").first?.trimmingCharacters(in:.whitespaces).lowercased() == "application/json" else { reply(id,status:"415 Unsupported Media Type",text:"Use application/json"); return false }
        if let origin = request.headers["origin"], origin.lowercased() != "http://"+(request.headers["host"] ?? "").lowercased() { reply(id,status:"403 Forbidden",text:"Same-origin requests only"); return false }
        return true
    }
    private func control(_ request:HTTPRequest,id:UUID) {
        if request.method == "GET" { json(id,object:settingsProvider()); return }
        guard request.method == "POST" else { reply(id,status:"405 Method Not Allowed",text:"Use GET or POST"); return }
        guard validMutation(request,id:id) else { return }
        guard let command = try? JSONDecoder().decode(RemoteControlCommand.self,from:request.body), command.isValid else { reply(id,status:"400 Bad Request",text:"Invalid device command"); return }
        guard let handler = controlHandler else { reply(id,status:"503 Service Unavailable",text:"Device controls unavailable"); return }
        handler(command) { [weak self] accepted,message in self?.queue.async {
            guard let self, self.clients[id] != nil else { return }
            if accepted { self.json(id,object:["accepted":true,"message":message],status:"202 Accepted") }
            else { self.reply(id,status:"409 Conflict",text:message) }
        } }
    }
    private func json(_ id: UUID, object: [String: Any], status: String = "200 OK") {
        guard let body = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { reply(id, status: "500 Internal Server Error", text: "Status unavailable"); return }
        sendResponse(id, status: status, type: "application/json", body: body)
    }
    private func reply(_ id: UUID, status: String, text: String) { sendResponse(id, status: status, type: "text/plain; charset=utf-8", body: Data(text.utf8)) }
    private func sendResponse(_ id: UUID, status: String = "200 OK", type: String, body: Data) { send(HTTPWire.response(status: status, type: type, body: body), id: id, close: true) }
    private func send(_ data: Data, id: UUID, close: Bool) {
        guard let client = clients[id] else { return }
        client.lastProgress = ProcessInfo.processInfo.systemUptime
        client.connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, self.clients[id] === client else { return }
            if error != nil { self.remove(id); return }
            self.metrics.add("bytes", Double(data.count))
            if close { self.remove(id); return }
            client.sending = false; client.lastProgress = ProcessInfo.processInfo.systemUptime
        })
    }
    private func drain() {
        let now = ProcessInfo.processInfo.systemUptime
        let expired = clients.filter { _, c in (!c.streaming || c.sending) && now - c.lastProgress > 10 }.map(\.key)
        for id in expired { remove(id) }
        guard let frame = incoming.take() else { return }
        latest = frame
        let recipients = clients.filter { $0.value.streaming && !$0.value.sending }.map(\.key)
        if !recipients.isEmpty {
            let part = HTTPWire.multipart(frame)
            for id in recipients { clients[id]?.sending = true; send(part, id: id, close: false) }
        }
    }
    private enum ServerError: Error { case invalidPort }
}
