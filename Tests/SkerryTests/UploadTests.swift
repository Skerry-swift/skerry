import Foundation
@testable import Skerry
@testable import SkerryActions
import Synchronization
import Testing

struct FileInput: FormInput {
    var title = ""
    var photo: UploadedFile?
    var notes: UploadedFile?
    static let fields: [FormField<Self>] = [
        .text("Title", name: "title", \.title),
        .file("Photo", name: "photo", \.photo, types: [.jpeg, .png], maxSize: .kb(100)),
        .file("Notes", name: "notes", \.notes, types: [.plainText], maxSize: .kb(1), required: false),
    ]
}

struct FilePage: OnDemandPage {
    @TaskLocal static var action = Action<FileInput, NoFailure>("send") { _, _ in .redirect(to: TestRoute.home) }
    let action: Action<FileInput, NoFailure>
    var meta: PageMeta<TestRoute> { PageMeta(title: "Send", description: "d") }
    var content: some HTML { Heading("Send"); Form(action, submit: "Send") }
    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) -> FilePage { FilePage(action: action) }
}

@Suite("File uploads")
struct UploadTests {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    enum Part { case field(String, String), file(String, String, Data) }

    static func body(_ parts: [Part], boundary: String = "----WebKitFormBoundary7") -> Data {
        var data = Data()
        for part in parts {
            data += Data("--\(boundary)\r\n".utf8)
            switch part {
            case .field(let name, let value): data += Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)".utf8)
            case .file(let name, let filename, let bytes):
                data += Data("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: image/png\r\n\r\n".utf8) + bytes
            }
            data += Data("\r\n".utf8)
        }
        return data + Data("--\(boundary)--\r\n".utf8)
    }

    struct Saved: Sendable { let title: String, name: String, type: String, bytes: Data, url: URL, notes: Data? }

    final class Rig {
        let visitor: Visitor
        let saved: Box
        final class Box: Sendable { let files = Mutex<[Saved]>([]) }
        init(_ visitor: Visitor, _ saved: Box) { self.visitor = visitor; self.saved = saved }

        /// Sends a body in chunks, as an HTTP server does. Returns how much was read.
        func post(_ body: Data, type: String = "multipart/form-data; boundary=----WebKitFormBoundary7", headers: [String: String] = [:], chunk: Int = 16_000) async -> (response: ServedResponse, read: Int) {
            var all = ["Host": "test.example", "Content-Type": type, "Cookie": visitor.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")]
            all.merge(headers) { $1 }
            guard let receiver = await visitor.server.receiver(method: "POST", path: "/", headers: all, clientAddress: "192.0.2.1") else {
                return (await visitor.server.respond(method: "POST", path: "/", headers: all, body: body, clientAddress: "192.0.2.1"), 0)
            }
            var read = 0
            while read < body.count {
                let next = min(read + chunk, body.count)
                guard await receiver.receive(body.subdata(in: read..<next)) else { break }
                read = next
            }
            return (await visitor.server.respond(method: "POST", path: "/", headers: all, clientAddress: "192.0.2.1", receiver: receiver), read)
        }
    }

    func browse(requires: [Requirement] = [], _ body: (Rig, String) async throws -> Void) async throws {
        let box = Rig.Box()
        let action = Action<FileInput, NoFailure>("send", protection: Protection(limit: 500), requires: requires) { input, _ in
            let photo = try #require(input.photo)
            let saved = Saved(title: input.title, name: photo.filename, type: photo.type.name, bytes: try photo.data(), url: photo.url, notes: try input.notes?.data())
            box.files.withLock { $0.append(saved) }
            return .redirect(to: TestRoute.live)
        }
        var site = makeTestSite(pages: [FilePage.self], url: "https://test.example")
        site.actions = [action]
        site.sessionKey = Secret(key: "SESSION_KEY", value: String(repeating: "k", count: 40))
        let clock = ClockBox()
        site.actionsExtension.state.now = { clock.now }
        try await FilePage.$action.withValue(action) {
            let visitor = Visitor(SiteServer(site: site))
            let token = Visitor.token(await visitor.send("GET", "/"))
            clock.advance(10)  // as a person would take
            try await body(Rig(visitor, box), token)
        }
    }

    final class ClockBox: Sendable {
        private let time = Mutex(Date())
        var now: Date { time.withLock { $0 } }
        func advance(_ seconds: Double) { time.withLock { $0 += seconds } }
    }

    static func parts(_ token: String, title: String = "Harbour", _ files: Part...) -> [Part] {
        [.field("_action", "send"), .field("_token", token), .field("website", ""), .field("title", title)] + files
    }

    @Test func theFormSaysWhatItAccepts() async throws {
        try await browse { rig, _ in
            let page = await rig.visitor.send("GET", "/")
            let html = Visitor.html(page)
            #expect(html.contains(#"data-sk-form="send" enctype="multipart/form-data">"#))
            #expect(html.contains(#"<label for="form-send-photo">Photo</label><input type="file" id="form-send-photo" name="photo" required aria-describedby="form-send-photo-hint" accept="image/jpeg,.jpg,.jpeg,image/png,.png" data-sk-max="102400" data-sk-big="Photo can be at most 100 KB.">"#), "\(html)")
            #expect(html.contains(#"<p id="form-send-photo-hint">JPEG or PNG, up to 100 KB.</p>"#))
            #expect(page.header("Content-Security-Policy")?.contains(FileFieldScript.script.hash) == true)
        }
    }

    /// Every way the network can cut the body, the boundary included.
    @Test func aFileArrivesWhole() async throws {
        // Bytes that look like the start of a boundary, and line breaks at both ends.
        let photo = Self.png + Data("\r\n------WebKitFormBoundary\r\n--\r\n\r\n".utf8) + Data((0..<3000).map { UInt8($0 % 256) }) + Data("\r\n".utf8)
        for chunk in [1, 2, 3, 7, 41, 64, 1000, 100_000] {
            try await browse { rig, token in
                let (response, _) = await rig.post(Self.body(Self.parts(token, .file("photo", "C:\\pics\\..\\har\u{7}bour.png", photo), .file("notes", "a.txt", Data("hi".utf8)))), chunk: chunk)
                #expect(response.status == 303 && response.header("Location") == "/live/", "chunk \(chunk): \(response.status) \(response.header("Location") ?? "")")
                let saved = try #require(rig.saved.files.withLock { $0 }.first)
                #expect(saved.title == "Harbour" && saved.name == "harbour.png" && saved.type == "PNG" && saved.notes == Data("hi".utf8))
                #expect(saved.bytes == photo, "chunk \(chunk)")
                // Gone once the action is over.
                #expect(!FileManager.default.fileExists(atPath: saved.url.path))
            }
        }
    }

    @Test func wrongFilesAreExplained() async throws {
        let html = Data("<script>alert(1)</script>".utf8)
        let cases: [([Part], String)] = [
            ([], "photo.missing"), ([.file("photo", "", Data())], "photo.missing"), ([.field("photo", "text")], "photo.missing"),
            ([.file("photo", "x.png", html)], "photo.wrongType"), ([.file("photo", "x.png", Data())], "photo.wrongType"),
            ([.file("photo", "x.png", Self.png + Data(count: 102_400))], "photo.tooLarge"),
            ([.file("photo", "x.png", Self.png), .file("notes", "n", Data([1, 0]))], "notes.wrongType"),
        ]
        for (files, code) in cases {
            try await browse { rig, token in
                let (response, _) = await rig.post(Self.body(Self.parts(token) + files))
                #expect(response.header("Location") == "/?error=\(code)&form=send", "\(code): \(response.status)")
                let shown = Visitor.html(await { rig.visitor.cookies.merge(Self.cookies(response)) { $1 }; return await rig.visitor.follow(response) }())
                #expect(shown.contains("role=\"alert\"") && shown.contains("value=\"Harbour\""), "\(code)")
            }
        }
    }

    static func cookies(_ response: ServedResponse) -> [String: String] {
        Dictionary(response.headers.filter { $0.0 == "Set-Cookie" }.map {
            let pair = $0.1.split(separator: ";")[0].split(separator: "=", maxSplits: 1).map(String.init)
            return (pair[0], pair.count > 1 ? pair[1] : "")
        }, uniquingKeysWith: { $1 })
    }

    /// The phase 3c gate for uploads: nothing over the limit is kept, in memory or on disk.
    @Test func aFileOverItsLimitIsDroppedAsItArrives() async throws {
        try await browse { rig, token in
            // 60 MB against a limit of 100 KB: read to the end, so the browser gets the message.
            let body = Self.body(Self.parts(token, .file("photo", "big.png", Self.png)))
            let end = body.range(of: Data("\r\n------WebKitFormBoundary7--".utf8))!.lowerBound
            let headers = ["Host": "test.example", "Content-Type": "multipart/form-data; boundary=----WebKitFormBoundary7", "Cookie": rig.visitor.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")]
            let receiver = try #require(await rig.visitor.server.receiver(method: "POST", path: "/", headers: headers) as? UploadReceiver)
            #expect(await receiver.receive(body[..<end]))
            let megabyte = Data(count: 1 << 20)
            for _ in 0..<60 {
                #expect(await receiver.receive(megabyte))
                #expect(await receiver.held < 1000)
            }
            #expect(await receiver.receive(body[end...]))
            let answer = await rig.visitor.server.respond(method: "POST", path: "/", headers: headers.merging(["X-Enhanced": "1"]) { $1 }, receiver: receiver)
            #expect(answer.status == 422 && Visitor.html(answer).contains("Photo can be at most 100 KB."))
        }
        // Past the part that is read and dropped, the server stops.
        try await browse { rig, token in
            let headers = ["Host": "test.example", "Content-Type": "multipart/form-data; boundary=x", "Cookie": rig.visitor.cookies.map { "\($0.key)=\($0.value)" }.joined()]
            let receiver = try #require(await rig.visitor.server.receiver(method: "POST", path: "/", headers: headers))
            var sent = 0
            while await receiver.receive(Data(count: 1 << 20)) { sent += 1 }
            #expect((100...103).contains(sent))
            #expect(await rig.visitor.server.respond(method: "POST", path: "/", headers: headers, receiver: receiver).status == 413)
        }
    }

    /// `authorize` returns no limits, so no file is even opened.
    @Test func nothingIsWrittenForAPostThatWillBeRefused() async throws {
        try await browse(requires: [.signedIn]) { rig, token in
            let file = Part.file("photo", "x.png", Self.png)
            for (parts, status) in [(Self.parts(token, file), 401), (Self.parts("1.x", file), 403), ([file] + Self.parts(token), 401)] {
                let headers = ["Host": "test.example", "Content-Type": "multipart/form-data; boundary=----WebKitFormBoundary7", "Cookie": rig.visitor.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")]
                let receiver = try #require(await rig.visitor.server.receiver(method: "POST", path: "/", headers: headers) as? UploadReceiver)
                #expect(await receiver.receive(Self.body(parts)))
                #expect(await receiver.finish().files.isEmpty)
                #expect(await rig.visitor.server.respond(method: "POST", path: "/", headers: headers, receiver: receiver).status == status)
            }
            // Another site's post gets no receiver at all, and is refused as any other.
            #expect(await rig.post(Self.body(Self.parts(token, file)), headers: ["Origin": "https://evil.example"]).response.status == 403)
        }
    }

    @Test func manyUploadsFromOneAddressAreLimited() async throws {
        try await browse { rig, token in
            var statuses: [Int] = []
            for _ in 0..<31 { statuses.append(await rig.post(Self.body(Self.parts(token, .file("photo", "x.png", Self.png)))).response.status) }
            #expect(statuses.prefix(30).allSatisfy { $0 == 303 } && statuses.last == 429)
        }
    }

    @Test(arguments: [
        "", "--x\r\n", "--x\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nno end", "--x\r\nNope: 1\r\n\r\na\r\n--x--", "--xContent-Disposition: form-data; name=\"a\"\r\n\r\n\r\n--x--",
        "--x\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\n\u{0}",
    ])
    func brokenBodiesAreRefused(body: String) async throws {
        try await browse { rig, _ in
            #expect(await rig.post(Data(body.utf8), type: "multipart/form-data; boundary=x").response.status == 400)
        }
    }

    @Test func parsing() throws {
        var parser = try #require(MultipartParser(contentType: "Multipart/Form-Data; charset=utf-8; boundary=\"a b\""))
        let events = try parser.parse(Array("preamble\r\n--a b  \r\ncontent-disposition: form-data; name=\"q%22\"; filename=\"a;b=c.png\"\r\n\r\n\r\n--a b\r\nContent-Disposition: form-data; name=e\r\n\r\n\r\n--a b--\r\nepilogue".utf8))
        #expect(events == [.part(name: "q\"", filename: "a;b=c.png"), .endOfPart, .part(name: "e", filename: nil), .endOfPart])
        #expect(parser.isFinished)
        for type in ["multipart/form-data", "multipart/form-data; boundary=", "multipart/mixed; boundary=x", "multipart/form-data; boundary=" + String(repeating: "x", count: 71)] {
            #expect(MultipartParser(contentType: type) == nil, "\(type)")
        }
        #expect(UploadReceiver.cleaned("..") == "file" && UploadReceiver.cleaned("/etc/passwd") == "passwd" && UploadReceiver.cleaned("") == "file")
    }

    @Test func types() {
        func box(_ brands: String) -> Data { Data([0, 0, 0, UInt8(8 + brands.utf8.count)]) + Data(("ftyp" + brands).utf8) }
        #expect(FileType.avif.matches(box("avif\0\0\0\0mif1")) && FileType.avif.matches(box("mif1\0\0\0\0avif")) && !FileType.avif.matches(box("heic\0\0\0\0mif1")))
        #expect(FileType.heic.matches(box("heic\0\0\0\0mif1")) && !FileType.heic.matches(box("isom\0\0\0\0mp42")))
        #expect(FileType.webp.matches(Data("RIFF1234WEBPVP8 ".utf8)) && !FileType.webp.matches(Data("RIFF1234WAVE".utf8)))
        #expect(FileType.gif.matches(Data("GIF89a".utf8)) && FileType.pdf.matches(Data("%PDF-1.7".utf8)) && !FileType.jpeg.matches(Data()))
    }

    @Test func anActionWithAFileIsNotInTheAPI() async throws {
        let action = FilePage.action
        var site = makeTestSite(pages: [FilePage.self])
        site.actions = [action]
        site.actionsAPI = ActionsAPI(keys: ["app": Secret(key: "API_KEY", value: String(repeating: "a", count: 40))])
        let response = await SiteServer(site: site).respond(method: "GET", path: "/api/openapi.json")
        #expect(response.status == 200 && !Visitor.html(response).contains("/api/send"))
    }
}
