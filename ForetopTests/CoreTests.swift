import CoreMedia
import Foundation
import Testing
@testable import Foretop

private final class Anchor {}
private func fixture(_ name: String, _ type: String) throws -> Data {
    try Data(contentsOf: #require(Bundle(for: Anchor.self).url(forResource: name, withExtension: type)))
}

struct AddressTests {
    @Test(arguments: [
        ("192.168.1.5:8971", "https://192.168.1.5:8971"),
        ("192.168.1.5:5000", "http://192.168.1.5:5000"),
        (" https://nvr.example.com/ ", "https://nvr.example.com"),
        ("https://example.com/frigate/?x=1#front", "https://example.com/frigate"),
        ("HTTP://nvr.local", "http://nvr.local"),
        ("https://me:secret@nvr.example.com", "https://nvr.example.com"),
    ])
    func acceptsWhatPeopleType(input: String, expected: String) {
        #expect(ServerProfile.normalizedURL(from: input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://nvr", "https://"])
    func refusesOtherText(input: String) { #expect(ServerProfile.normalizedURL(from: input) == nil) }

    @Test func keepsSubPathAndEscapes() throws {
        let base = try #require(URL(string: "https://example.com/frigate"))
        #expect(base.appendingServerPath("api/version").absoluteString == "https://example.com/frigate/api/version")
        #expect(base.appendingServerPath("/api/faces/Anna Müller").absoluteString == "https://example.com/frigate/api/faces/Anna%20M%C3%BCller")
        #expect(base.appendingServerPath("api/events", query: [URLQueryItem(name: "query", value: "a+b & c")]).absoluteString == "https://example.com/frigate/api/events?query=a%2Bb%20%26%20c")
        #expect(base.appendingServerPath("api/a.jpg?quality=95").query() == "quality=95")
    }
}

struct HeaderTests {
    @Test func skipsHeadersThatCouldBreakTheRequest() {
        let headers = [CustomHeader(name: "X-Token", value: "abc"), CustomHeader(name: "Bad Name", value: "x"), CustomHeader(name: "", value: "x"), CustomHeader(name: "X-Split", value: "a\r\nHost: evil")]
        #expect(ServerSecrets(headers: headers).activeHeaders.map(\.name) == ["X-Token"])
    }

    @Test func everyRequestCarriesThem() throws {
        let profile = ServerProfile(name: "Home", url: try #require(URL(string: "https://nvr.example.com")))
        let client = APIClient(profile: profile, secrets: ServerSecrets(headers: [CustomHeader(name: "X-Token", value: "abc")]))
        #expect(client.request(client.url("api/config")).value(forHTTPHeaderField: "X-Token") == "abc")
        #expect(client.request(client.url("api/restart"), method: .post).value(forHTTPHeaderField: "X-CSRF-TOKEN") == "1")
        #expect(client.webSocket("ws").originalRequest?.value(forHTTPHeaderField: "X-Token") == "abc")
        #expect(client.webSocket("ws").originalRequest?.url?.scheme == "wss")
    }
}

struct PushTests {
    /// The example from RFC 8291, appendix A.
    @Test func decryptsTheStandardsExample() throws {
        let keys = PushKeys(privateKey: try #require(Data(base64URL: "q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94")), authSecret: try #require(Data(base64URL: "BTBZMqHH6r4Tts7J_aSIgg")))
        let body = try #require(Data(base64URL: "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"))
        #expect(String(decoding: try WebPushDecryptor.decrypt(body, keys: keys), as: UTF8.self) == "When I grow up, I want to be a watermelon")
    }

    @Test func refusesDamagedAndForeignMessages() throws {
        let keys = WebPushDecryptor.makeKeys()
        #expect(try WebPushDecryptor.publicKey(of: keys).count == 65)
        #expect(keys.authSecret.count == 16)
        #expect(throws: (any Error).self) { try WebPushDecryptor.decrypt(Data(repeating: 7, count: 10), keys: keys) }
        #expect(throws: (any Error).self) { try WebPushDecryptor.decrypt(Data(repeating: 4, count: 300), keys: keys) }
    }
}

struct RecordingMapTests {
    private let map = RecordingMap(segments: [
        RecordingSegment(id: "b", start_time: 130, end_time: 140), RecordingSegment(id: "a", start_time: 100, end_time: 110),
    ], from: 105, to: 200)

    @Test func skipsGapsBothWays() {
        #expect(map.duration == 15)
        #expect(map.position(at: 107) == 2)
        #expect(map.position(at: 120) == 5) // in the gap: next recording
        #expect(map.position(at: 133) == 8)
        #expect(map.position(at: 150) == nil)
        #expect(map.time(at: 2) == 107)
        #expect(map.time(at: 8) == 133)
        #expect(map.time(at: 99) == 140)
    }

    @Test func handlesNoRecordings() {
        #expect(RecordingMap().isEmpty)
        #expect(RecordingMap().time(at: 3) == nil)
    }
}

struct SettingsTests {
    @Test func sendsOnlyWhatChanged() {
        let old: JSONValue = ["enabled": true, "days": 3, "list": [1, 2], "nested": ["a": 1, "b": 2], "gone": "x"]
        let new: JSONValue = ["enabled": false, "days": 3, "list": [2], "nested": ["a": 1, "b": 5]]
        #expect(new.changes(from: old) == ["enabled": false, "list": [2], "nested": ["b": 5], "gone": ""])
        #expect(old.changes(from: old) == nil)
    }

    @Test func knowsWhichChangesNeedARestart() {
        var layout = SettingsLayout(section: "none", scope: .global, catalog: .null)
        layout.needsRestart = ["input_args", "output_args.record"]
        #expect(layout.restarts(for: ["input_args": "x"]))
        #expect(layout.restarts(for: ["output_args": ["record": "x"]]))
        #expect(!layout.restarts(for: ["output_args": ["detect": "x"]]))
    }

    @Test func catalogIsBundled() { #expect(SettingsLayout.catalog.keys.count > 20) }

    @Test func deletesNestedKeys() {
        var value: JSONValue = ["a": ["b": 1, "c": 2]]
        value.remove(path: ["a", "b"])
        #expect(value == ["a": ["c": 2]])
        #expect(JSONValue.nested(["x", "y"], 1) == ["x": ["y": 1]])
    }
}

struct VideoTests {
    @Test(arguments: [7, 1000, 1_000_000])
    func splitsLiveVideoIntoFrames(chunk: Int) throws {
        let data = try fixture("live", "mp4")
        var demuxer = FMP4Demuxer(), keyframes = 0, video = 0, audio = 0
        for start in stride(from: 0, to: data.count, by: chunk) {
            for sample in demuxer.append(data[start..<min(start + chunk, data.count)]) {
                switch sample {
                case .video(let buffer, let isKeyframe):
                    video += 1
                    keyframes += isKeyframe ? 1 : 0
                    #expect(CMSampleBufferGetTotalSampleSize(buffer) > 0)
                case .audio: audio += 1
                }
            }
        }
        #expect(video == 10)
        #expect(keyframes == 2)
        #expect(audio > 40)
        let size = CMVideoFormatDescriptionGetDimensions(try #require(demuxer.videoFormat))
        #expect(size.width == 320 && size.height == 180)
    }

    @Test func survivesDamagedVideo() throws {
        var data = try fixture("live", "mp4")
        for index in stride(from: 900, to: data.count, by: 137) { data[index] = data[index] &* 31 &+ 7 }
        var demuxer = FMP4Demuxer()
        _ = demuxer.append(data)
    }

    @Test(arguments: [100, 188, 4096])
    func decodesBirdseye(chunk: Int) async throws {
        let data = try fixture("birdseye", "ts"), decoder = MPEG1Decoder()
        var frames: [MPEG1Decoder.Frame] = []
        for start in stride(from: 0, to: data.count, by: chunk) { frames += await decoder.decode(data[start..<min(start + chunk, data.count)]) }
        #expect(frames.count >= 23)
        let size = CMVideoFormatDescriptionGetDimensions(try #require(frames.first?.buffer.formatDescription))
        #expect(size.width == 320 && size.height == 180)
    }

    @Test func survivesDamagedBirdseye() async throws {
        var data = try fixture("birdseye", "ts")
        for index in stride(from: 400, to: data.count, by: 53) { data[index] = data[index] &* 29 &+ 11 }
        _ = await MPEG1Decoder().decode(data)
    }
}

struct TextTests {
    @Test func readsBothAreaFormats() {
        let size = CGSize(width: 1280, height: 720)
        #expect(PolygonEditor.parse("0.1,0.2,0.5,1", size: size) == [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.5, y: 1)])
        #expect(PolygonEditor.parse("640,360,1280,720", size: size) == [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1)])
        #expect(PolygonEditor.text([CGPoint(x: 0.12345, y: 1)]) == "0.123,1.0")
    }

    @Test func namesLabels() {
        #expect("license_plate".labelName != "license_plate")
        #expect("person".labelName.first?.isUppercase == true)
        #expect("some_new_label".labelName == "Some new label")
    }

    @Test func readsLogLines() {
        let line = LogLine(id: 1, raw: "2026-12-26 17:43:43.220256207  [2026-12-26 17:43:43] frigate.app  ERROR : Out of space")
        #expect(line.time == "17:43:43")
        #expect(line.level == .error)
        #expect(line.text.hasSuffix("Out of space"))
        #expect(LogLine(id: 2, raw: "plain text").text == "plain text")
    }
}
