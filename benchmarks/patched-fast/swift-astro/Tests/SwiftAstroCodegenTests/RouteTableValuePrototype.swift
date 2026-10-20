import Testing

// Prototype of option (b) for decision 1: a Swift value pairing each case with its shape.
// Kept for comparison; the package uses option (a), the manifest. See the README.
//
// The forward direction is clean, since enum cases are functions (`Proto.post` is
// `(String) -> Proto`). The reverse direction, value to URL, has no macro-free way to
// destructure a case, so it needs `Mirror`: the case name is a string matched at runtime,
// and reflection is unavailable in Embedded Swift, which the shared module must support
// for islands.

struct ValueRouteTable<Route: Hashable> {
    enum Part { case literal(String), slot }

    struct Entry {
        let caseName: String
        let parts: [Part]
        let build: ([String]) -> Route?
    }

    var entries: [Entry] = []

    mutating func add(_ caseName: String, _ parts: [Part], _ make: @escaping () -> Route) {
        entries.append(Entry(caseName: caseName, parts: parts, build: { _ in make() }))
    }

    mutating func add(_ caseName: String, _ parts: [Part], _ make: @escaping (String) -> Route) {
        entries.append(Entry(caseName: caseName, parts: parts, build: { $0.first.map(make) }))
    }

    func route(for segments: [String]) -> Route? {
        for entry in entries where entry.parts.count == segments.count {
            var captures: [String] = []
            var matched = true
            for (part, segment) in zip(entry.parts, segments) {
                switch part {
                case .literal(let s): if s != segment { matched = false }
                case .slot: captures.append(segment)
                }
            }
            if matched, let route = entry.build(captures) { return route }
        }
        return nil
    }

    /// The reverse direction, through reflection.
    func segments(for route: Route) -> [String]? {
        let mirror = Mirror(reflecting: route)
        let name = mirror.children.first?.label ?? "\(route)"
        let values: [String] = mirror.children.first.map { child in
            let inner = Mirror(reflecting: child.value)
            return inner.children.isEmpty ? ["\(child.value)"] : inner.children.map { "\($0.value)" }
        } ?? []
        guard let entry = entries.first(where: { $0.caseName == name }) else { return nil }
        var iterator = values.makeIterator()
        return entry.parts.map { part in
            switch part {
            case .literal(let s): s
            case .slot: iterator.next() ?? ""
            }
        }
    }
}

enum Proto: Hashable {
    case home
    case post(slug: String)
}

@Suite("Route table option (b) prototype")
struct RouteTableValuePrototypeTests {
    static var table: ValueRouteTable<Proto> {
        var table = ValueRouteTable<Proto>()
        table.add("home", []) { .home }
        table.add("post", [.literal("posts"), .slot], Proto.post)
        return table
    }

    @Test func roundTripsThroughReflection() {
        for route in [Proto.home, .post(slug: "hello")] {
            let segments = Self.table.segments(for: route)
            #expect(segments.flatMap(Self.table.route(for:)) == route)
        }
    }

    @Test func aMisspelledCaseNameOnlyFailsAtRuntime() {
        var table = ValueRouteTable<Proto>()
        table.add("pots", [.literal("posts"), .slot], Proto.post)  // typo compiles fine
        #expect(table.segments(for: .post(slug: "x")) == nil)
    }
}
