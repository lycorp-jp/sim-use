// SPDX-License-Identifier: Apache-2.0
import Darwin
import Foundation

/// Finds the port of a service on a physical device. CoreDevice keeps a tunnel
/// to the device; a directory there lists the services in RemoteXPC, which is
/// XPC over HTTP/2.
struct RemoteServiceDirectory {
    struct Failure: Error, LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    let udid: String?
    private let ports: [String: UInt16]

    /// The device can remove the services when the directory closes, so the caller keeps the descriptor.
    static func open(address: String) throws -> (directory: Self, descriptor: Int32) {
        let list = try run("/usr/bin/nettop", ["-L", "1", "-m", "tcp", "-n", "-x", "-p", "remoted", "-J", "state"])
        guard let port = port(of: address, in: list) else { throw Failure("macOS has no connection to the services of the device") }
        let descriptor = try connect(address: address, port: port)
        do { return (try Self(descriptor: descriptor), descriptor) } catch {
            close(descriptor)
            throw error
        }
    }

    func port(of service: String) throws -> UInt16 {
        guard let port = ports[service] else { throw Failure("the device does not offer \(service)") }
        return port
    }

    /// `remoted` holds a connection to the directory, and no public API gives its port.
    static func port(of address: String, in list: String) -> UInt16? {
        var wanted = in6_addr()
        guard inet_pton(AF_INET6, address, &wanted) == 1 else { return nil }
        for line in list.split(separator: "\n") where line.contains("Established") {
            // tcp6 fd30::2.50123<->fd30::1%utun4.58783,Established,
            guard let remote = line.components(separatedBy: "<->").last?.split(separator: ",").first,
                  let dot = remote.lastIndex(of: "."), let host = remote[..<dot].split(separator: "%").first else { continue }
            var found = in6_addr()
            guard inet_pton(AF_INET6, String(host), &found) == 1, memcmp(&wanted, &found, 16) == 0 else { continue }
            return UInt16(remote[remote.index(after: dot)...])
        }
        return nil
    }

    static func connect(address: String, port: UInt16) throws -> Int32 {
        var target = sockaddr_in6()
        target.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        target.sin6_family = sa_family_t(AF_INET6)
        target.sin6_port = port.bigEndian
        guard inet_pton(AF_INET6, address, &target.sin6_addr) == 1 else { throw Failure("the device has no tunnel address") }
        let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(String(cString: strerror(errno))) }
        // On macOS the send limit is also the limit of connect.
        var limit = timeval(tv_sec: 5, tv_usec: 0), enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, IPPROTO_TCP, TCP_NODELAY, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
        }
        guard result == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw Failure("could not connect to the device: \(reason)")
        }
        return descriptor
    }

    // MARK: - RemoteXPC

    private static let magic: UInt32 = 0x29B0_0B92

    /// Reads the list that the device sends after the start of a connection.
    init(descriptor: Int32) throws {
        try Self.write(Self.hello, to: descriptor)
        var streams: [UInt32: Data] = [:]
        while true {
            let head = try Self.read(9, from: descriptor)
            let length = Int(head[0]) << 16 | Int(head[1]) << 8 | Int(head[2])
            let (type, flags) = (head[3], head[4])
            let stream = head[5...].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
            let body = try Self.read(length, from: descriptor)
            switch type {
            case 0: streams[stream, default: Data()].append(body)
            case 4 where flags & 1 == 0: try Self.write(Self.frame(4, flags: 1, stream: 0, Data()), to: descriptor)
            case 6 where flags & 1 == 0: try Self.write(Self.frame(6, flags: 1, stream: 0, body), to: descriptor)
            case 3, 7: throw Failure("the device closed the list of its services")
            default: break
            }
            while let data = streams[stream], data.count >= 24 {
                var reader = XPCReader(data)
                guard try reader.integer(UInt32.self) == Self.magic else { throw Failure("the list of services has an unknown format") }
                _ = try reader.integer(UInt32.self)
                guard let size = Int(exactly: try reader.integer(UInt64.self)), size < 1 << 24 else {
                    throw Failure("the list of services has an unknown format")
                }
                guard data.count >= 24 + size else { break }
                if size > 8 {
                    var body = XPCReader(data.dropFirst(32).prefix(size - 8))
                    if let message = try body.object() as? [String: Any], let services = message["Services"] as? [String: Any] {
                        ports = services.compactMapValues { (($0 as? [String: Any])?["Port"] as? String).flatMap(UInt16.init) }
                        udid = (message["Properties"] as? [String: Any])?["UniqueDeviceID"] as? String
                        return
                    }
                }
                streams[stream] = Data(data.dropFirst(24 + size))
            }
        }
    }

    /// The start of HTTP/2 and of the two streams that RemoteXPC uses.
    private static var hello: Data {
        let emptyDictionary = Data([0x42, 0x37, 0x13, 0x42, 5, 0, 0, 0, 0, 0xF0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0])
        let settings = Data([0, 3, 0, 0, 0, 100, 0, 4, 1, 0, 0, 0])
        return Data("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8)
            + frame(4, flags: 0, stream: 0, settings) + frame(8, flags: 0, stream: 0, Data([0, 0xFF, 0, 1]))
            + frame(1, flags: 4, stream: 1, Data()) + frame(0, flags: 0, stream: 1, message(0x1, emptyDictionary))
            + frame(1, flags: 4, stream: 3, Data()) + frame(0, flags: 0, stream: 1, message(0x201, Data()))
            + frame(0, flags: 0, stream: 3, message(0x40_0001, Data()))
    }

    static func frame(_ type: UInt8, flags: UInt8, stream: UInt32, _ body: Data) -> Data {
        Data([UInt8(body.count >> 16 & 0xFF), UInt8(body.count >> 8 & 0xFF), UInt8(body.count & 0xFF), type, flags])
            + withUnsafeBytes(of: stream.bigEndian) { Data($0) } + body
    }

    static func message(_ flags: UInt32, _ body: Data) -> Data {
        withUnsafeBytes(of: magic.littleEndian) { Data($0) } + withUnsafeBytes(of: flags.littleEndian) { Data($0) }
            + withUnsafeBytes(of: UInt64(body.count).littleEndian) { Data($0) } + Data(count: 8) + body
    }

    private static func write(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(descriptor, raw.baseAddress! + offset, raw.count - offset)
                guard count > 0 else { throw Failure("the device closed the list of its services") }
                offset += count
            }
        }
    }

    private static func read(_ count: Int, from descriptor: Int32) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        let received = data.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress!, count, MSG_WAITALL) }
        guard received == count else { throw Failure("the device did not send the list of its services") }
        return data
    }

    private static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reads the values of an XPC message.
struct XPCReader {
    private var data: Data

    init(_ data: Data) { self.data = data }

    mutating func integer<T: FixedWidthInteger>(_: T.Type) throws -> T {
        try bytes(MemoryLayout<T>.size).reversed().reduce(T(0)) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }

    /// Each value fills complete groups of four bytes.
    private mutating func bytes(_ count: Int) throws -> Data {
        let padded = (count + 3) & ~3
        guard padded <= data.count else { throw RemoteServiceDirectory.Failure("the list of services is not complete") }
        defer { data = data.dropFirst(padded) }
        return data.prefix(count)
    }

    mutating func object() throws -> Any {
        let type = try integer(UInt32.self)
        switch type {
        case 0x1000: return NSNull()
        case 0x2000: return try integer(UInt32.self) != 0
        case 0x3000, 0x7000: return try integer(Int64.self)
        case 0x4000: return try integer(UInt64.self)
        case 0x5000: return Double(bitPattern: try integer(UInt64.self))
        case 0x8000: return try bytes(Int(try integer(UInt32.self)))
        case 0x9000: return String(decoding: try bytes(Int(try integer(UInt32.self))).prefix { $0 != 0 }, as: UTF8.self)
        case 0xA000: return try bytes(16)
        case 0xE000:
            _ = try integer(UInt32.self)
            return try (0..<(try integer(UInt32.self))).map { _ in try object() }
        case 0xF000:
            _ = try integer(UInt32.self)
            var result: [String: Any] = [:]
            for _ in 0..<(try integer(UInt32.self)) {
                guard let end = data.firstIndex(of: 0) else { throw RemoteServiceDirectory.Failure("the list of services is not complete") }
                let key = String(decoding: try bytes(end - data.startIndex + 1).dropLast(), as: UTF8.self)
                result[key] = try object()
            }
            return result
        default: throw RemoteServiceDirectory.Failure("the list of services has an unknown value of type \(type)")
        }
    }
}
