import Foundation
import Testing
@testable import PacePupDesktop
@testable import PacePupMenuBar

let golden = #"{"v":1,"epoch":"BA58D4A2-66EB-4A01-87B7-9356895A241B","seq":7,"issuedMs":100,"ttlMs":3000,"mode":"operating","risk":"none","queued":false,"outcome":"none","space":"cg-global-pt-v1","primaryHeight":0,"avoid":[]}"#

func snapshot(_ mode: String, seq: UInt64 = 7, at: UInt64 = 100, extra: [String: Any] = [:]) throws -> CompanionFrame {
    var object = try #require(JSONSerialization.jsonObject(with: Data(golden.utf8)) as? [String: Any])
    object["mode"] = mode
    object["seq"] = seq
    object["issuedMs"] = at
    if mode == "idle" { object["ttlMs"] = 0 }
    object.merge(extra) { _, new in new }
    return try CompanionFrame.decode(JSONSerialization.data(withJSONObject: object))
}

private func framed(_ string: String) -> Data {
    withUnsafeBytes(of: UInt32(string.utf8.count).bigEndian) { Data($0) } + Data(string.utf8)
}

struct CompanionProtocolTests {
    @Test func fragmentedAndCombined() throws {
        var parser = CompanionFramer()
        let packet = framed(golden)
        for byte in packet.dropLast() {
            let result = try parser.append(Data([byte]))
            #expect(result.isEmpty)
        }
        let frames = try parser.append(packet.suffix(1) + packet)
        #expect(frames.map(\.seq) == [7, 7])
        #expect(frames.first?.mode == .operating)
        let max = golden.replacingOccurrences(of: #""seq":7"#, with: #""seq":18446744073709551615"#)
        #expect(try CompanionFrame.decode(Data(max.utf8)).seq == UInt64.max)
    }

    @Test func badFrames() {
        for data in [Data([0,0,0,0]), Data([0,0,16,1]), Data([0,0,0,1,255]), framed("[]"), framed("{}"),
                     framed(golden.replacingOccurrences(of: "3000", with: "1e999")),
                     framed(golden.replacingOccurrences(of: "3000", with: #"3000,"mode":"idle""#))] {
            var parser = CompanionFramer()
            #expect(throws: (any Error).self) { try parser.append(data) }
        }
    }

    @Test func rejectsInvalidFields() {
        let failures: [[String: Any]] = [
            ["v": 2], ["epoch": "bad"], ["space": "pixels"], ["queued": 1], ["seq": -1],
            ["risk": "secret"], ["outcome": "ok"], ["mode": "unknown"], ["ttlMs": 0],
            ["extra": "secret"], ["tutor": NSNull()], ["tutor": ["completed": true]],
            ["primaryHeight": 900], ["avoid": [[0,0,1,1]]],
            ["primaryHeight": 900, "avoid": [[0,0,1,0]]],
            ["primaryHeight": 900, "avoid": [[0,0,-1,10]]],
            ["primaryHeight": 900, "avoid": [[0,0,10]]],
            ["primaryHeight": 900, "avoid": Array(repeating: [1,1,2,2], count: 9)]
        ]
        for fields in failures {
            #expect(throws: (any Error).self) { try snapshot("operating", extra: fields) }
        }
    }

    @Test func tutorWhitelist() throws {
        var tutor: [String: Any] = ["tone":"verified", "stepVerified":true, "completed":false,
                                    "resolution":"window_only", "current":2, "total":4]
        let frame = try snapshot("tutor", extra: ["tutor": tutor])
        #expect(frame.tutor?.current == 2)
        for key in ["tone", "resolution", "extra"] {
            var invalid = tutor
            invalid[key] = "bad"
            #expect(throws: (any Error).self) { try snapshot("tutor", extra: ["tutor": invalid]) }
        }
        tutor.removeValue(forKey: "total")
        #expect(throws: (any Error).self) { try snapshot("tutor", extra: ["tutor": tutor]) }
    }

    @Test func globalLogicalPoints() throws {
        let frame = try snapshot("operating", extra: ["primaryHeight": 900,
            "avoid": [[10,20,30,40],[-800,0,200,80],[30,-400,80,30],[30,950,40,60],[1600.5,100,20.5,30]]])
        let rects = try #require(frame.appKitRects(primary: 901))
        #expect(rects.map(\.minY) == [840,820,1270,-110,770])
        #expect(rects.map(\.minX) == [10,-800,30,30,1600.5])
        #expect(rects.last?.width == 20.5)
        #expect(frame.appKitRects(primary: 898.9) == nil)
    }

    @Test func unixSocketPeerGate() async throws {
        let directory = URL(fileURLWithPath: "/tmp/pp-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("test.sock")
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(server) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.path.utf8) }
        let status = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(status == 0 && listen(server, 2) == 0)
        try #require(chmod(path.path, 0o600) == 0)
        #expect(MacPilotActivityReceiver.trustedPath(path))
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("alias"), withDestinationURL: path)
        #expect(!MacPilotActivityReceiver.trustedPath(directory.appendingPathComponent("alias")))
        let alias = directory.appendingPathComponent("parent-link")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        #expect(!MacPilotActivityReceiver.trustedPath(alias.appendingPathComponent("test.sock")))
        try #require(chmod(directory.path, 0o755) == 0)
        #expect(!MacPilotActivityReceiver.trustedPath(path))
        try #require(chmod(directory.path, 0o700) == 0 && chmod(path.path, 0o666) == 0)
        #expect(!MacPilotActivityReceiver.trustedPath(path))
        try #require(chmod(path.path, 0o600) == 0)
        for allowed in [false, true] {
            let (events, sink) = AsyncStream<Int>.makeStream()
            let receiver = MacPilotActivityReceiver(socketURL: path, verify: { _ in allowed }) { frame in
                sink.yield(frame == nil ? 0 : 1)
            }
            receiver.start()
            var ready = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
            try #require(poll(&ready, 1, 2000) == 1)
            let client = accept(server, nil, nil)
            try #require(client >= 0)
            defer { close(client) }
            if !allowed {
                var event = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
                try #require(poll(&event, 1, 2000) == 1)
                var byte: UInt8 = 0
                #expect(read(client, &byte, 1) == 0)
            } else {
                let packet = framed(golden)
                let sent = packet.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
                #expect(sent == packet.count)
                shutdown(client, SHUT_WR)
                let timeout = Task {
                    try await Task.sleep(for: .seconds(2))
                    sink.finish()
                }
                var received: [Int] = []
                for await value in events.prefix(2) { received.append(value) }
                timeout.cancel()
                #expect(received == [1, 0])
            }
            withExtendedLifetime(receiver) {}
        }
    }
}
