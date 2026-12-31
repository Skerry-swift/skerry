import Elementary
import Skerry
import SkerryTesting
import Testing

struct SemanticsTests {
    @Test func aRegionIsNamedByItsHeading() async throws {
        let html = try await Region("Latest posts!") { p { "None yet." } }.renderAsync()
        #expect(html == #"<section aria-labelledby="region-latest-posts"><h1 id="region-latest-posts">Latest posts!</h1><p>None yet.</p></section>"#)
    }

    @Test func aTableHasACaptionAndScopedHeaders() async throws {
        let html = try await Table(caption: "Prices") {
            tr {
                ColumnHeader("Plan")
                RowHeader("Free")
            }
        }.renderAsync()
        #expect(html == #"<table><caption>Prices</caption><tr><th scope="col">Plan</th><th scope="row">Free</th></tr></table>"#)
    }

    @Test func search() async throws {
        #expect(try await Search { "x" }.renderAsync() == "<search>x</search>")
    }

    @Test func aDialogAndItsButtonNameEachOther() async throws {
        let confirm = Fragment("confirm")
        let button = try await DialogButton(opens: confirm) { "Delete" }.renderAsync()
        let dialog = try await Dialog(confirm, title: "Delete this?", dismissal: .lightDismiss) { p { "For good." } }.renderAsync()
        #expect(button == #"<button type="button" commandfor="confirm" command="show-modal">Delete</button>"#)
        #expect(dialog == #"<dialog id="confirm" closedby="any" aria-labelledby="confirm-title"><h2 id="confirm-title">Delete this?</h2><p>For good.</p><button type="button" commandfor="confirm" command="close">Close</button></dialog>"#)
        #expect(accessibilityProblems(in: "<main>\(button)\(dialog)</main>") == [])
        #expect(accessibilityProblems(in: "<main>\(button)</main>").first?.contains("does not have: confirm") == true)
    }
}
