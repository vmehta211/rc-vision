import Foundation

public struct HTTPRequest {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data
    public static let maximumHeaderBytes = 8192
    public static let maximumBodyBytes = 8192
    public static func parse(_ data: Data) throws -> HTTPRequest? {
        guard data.count <= maximumHeaderBytes + maximumBodyBytes + 4 else { throw ParseError.tooLarge }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            guard data.count <= maximumHeaderBytes else { throw ParseError.tooLarge }
            return nil
        }
        guard end.lowerBound <= maximumHeaderBytes else { throw ParseError.tooLarge }
        guard let text = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw ParseError.malformed }
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0", parts[1].hasPrefix("/") else { throw ParseError.malformed }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw ParseError.malformed }
            let name = String(line[..<colon]).lowercased()
            guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }), headers[name] == nil else { throw ParseError.malformed }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { throw ParseError.malformed }
        let lengthText = headers["content-length"] ?? "0"
        guard !lengthText.isEmpty, lengthText.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(lengthText), length <= maximumBodyBytes else { throw ParseError.tooLarge }
        let bodyEnd = end.upperBound + length
        guard data.count >= bodyEnd else { return nil }
        return HTTPRequest(method: String(parts[0]), path: String(parts[1].split(separator: "?", maxSplits: 1)[0]), headers: headers, body: Data(data[end.upperBound..<bodyEnd]))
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
