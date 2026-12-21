import Foundation

public struct HTTPRequest {
    public let method: String
    public let path: String
    public static let maximumHeaderBytes = 8192
    public static func parse(_ data: Data) throws -> HTTPRequest? {
        guard data.count <= maximumHeaderBytes else { throw ParseError.tooLarge }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let text = String(data: data[..<end.lowerBound], encoding: .utf8),
              let first = text.components(separatedBy: "\r\n").first else { throw ParseError.malformed }
        let parts = first.split(separator: " ")
        guard parts.count == 3, parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0", parts[1].hasPrefix("/") else { throw ParseError.malformed }
        return HTTPRequest(method: String(parts[0]), path: String(parts[1].split(separator: "?", maxSplits: 1)[0]))
    }
    public enum ParseError: Error { case tooLarge, malformed }
}

public enum HTTPWire {
    public static let boundary = "rcvision-frame"
    public static func response(status: String = "200 OK", type: String, body: Data) -> Data {
        var data = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
        data.append(body); return data
    }
    public static func multipart(_ frame: EncodedFrame) -> Data {
        var data = Data("--\(boundary)\r\nContent-Type: image/jpeg\r\nContent-Length: \(frame.jpeg.count)\r\nX-Timestamp: \(frame.timestamp)\r\n\r\n".utf8)
        data.append(frame.jpeg); data.append(Data("\r\n".utf8)); return data
    }
}
