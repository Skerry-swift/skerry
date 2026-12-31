import Elementary
import Skerry
import SkerryTesting
import Testing

struct AccessibilityTests {
    private func problems(_ body: String) -> [String] {
        accessibilityProblems(in: "<!DOCTYPE html><html><body><main>\(body)</main></body></html>")
    }

    @Test(arguments: [
        #"<a href="/">Home</a>"#,
        #"<a href="/"><img src="/logo.png" alt="Home"></a>"#,
        #"<button aria-label="Close"><svg></svg></button>"#,
        #"<label for="q">Search</label><input id="q" type="search">"#,
        #"<label>Name <input type="text"></label>"#,
        #"<input type="hidden" name="token"><input type="submit">"#,
        #"<div aria-hidden="true"><a href="/"></a></div>"#,
        #"<p title="a > b" id="x">Text</p><p aria-describedby="x">More</p>"#,
    ])
    func accepts(body: String) {
        #expect(problems(body) == [])
    }

    @Test(arguments: [
        (#"<a href="/"></a>"#, "no accessible name"),
        (#"<a href="/"><img src="/logo.png" alt=""></a>"#, "no accessible name"),
        (#"<button><span aria-hidden="true">×</span></button>"#, "no accessible name"),
        (#"<input type="email" name="email">"#, "no label"),
        (#"<p id="a">A</p><p id="a">B</p>"#, "2 elements have the id"),
        (#"<label for="gone">Name</label>"#, "does not have: gone"),
        (#"<main>Second</main>"#, "2 <main> elements"),
    ])
    func rejects(body: String, problem: String) {
        let found = problems(body)
        #expect(found.count == 1 && found[0].contains(problem), "\(found)")
    }
}

struct AnnounceTests {
    @Test func theRoleFollowsThePoliteness() async throws {
        #expect(try await Announce { "Saved" }.renderAsync() == #"<div role="status">Saved</div>"#)
        #expect(try await Announce(.assertive) { "Failed" }.renderAsync() == #"<div role="alert">Failed</div>"#)
    }
}
