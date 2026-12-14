import Foundation
import Testing
@testable import FreedomCore

@Suite("Chrome bridge messages")
struct BrowserBridgeTests {
    @Test func framesRoundTripAndWaitForMoreBytes() throws {
        let payload = Data(#"{"id":1,"type":"status"}"#.utf8)
        let frame = try NativeMessageFrame.encode(payload)
        #expect(frame.prefix(4) == Data([UInt8(payload.count), 0, 0, 0]))
        #expect(try NativeMessageFrame.decode(frame.prefix(10)) == nil)
        let decoded = try #require(try NativeMessageFrame.decode(frame + Data([1, 2])))
        #expect(decoded.payload == payload)
        #expect(decoded.consumed == frame.count)
    }

    @Test func refusesHugeFrames() {
        let header = Data([0xFF, 0xFF, 0xFF, 0x7F])
        #expect(throws: NativeMessageFrame.FrameError.tooLarge(0x7FFF_FFFF)) { try NativeMessageFrame.decode(header) }
    }

    @Test func requestDecodesFromTheExtensionsJSON() throws {
        let json = #"{"id":7,"type":"fill","url":"https://github.com/login","itemID":"A"}"#
        let request = try JSONDecoder().decode(BrowserBridge.Request.self, from: Data(json.utf8))
        #expect(request == BrowserBridge.Request(id: 7, type: .fill, url: "https://github.com/login", itemID: "A"))
    }

    @Test func responseLeavesOutEmptyFields() throws {
        let json = String(decoding: try JSONEncoder().encode(BrowserBridge.Response(id: 3)), as: UTF8.self)
        #expect(json.contains("\"ok\":true"))
        #expect(!json.contains("credentials"))
    }
}
