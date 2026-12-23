# schema.org in Swift: compile-cost spike

2026-10-17/18. Question: can Swift types for **all** of schema.org (a layer under `PageKind`) compile
cheaply enough that nobody needs a precompiled binary? Which code shape gets there?

**Short answer: yes, but only with the right shape.** The obvious shape (one struct per type with
every inherited property stored on it) costs **3–4 minutes per cold release build** (191 s with
Codable, 230 s encode-only, 174 s with dictionary storage). Splitting it into 8 domain modules only
gets it to 98 s. Storing properties in an ordered
dictionary **and defining each property's typed accessor once, on a per-property protocol
extension** (variant e), keeps the same user-facing API and builds the whole vocabulary in
**10.6 s debug / 21.1 s release** cold, which is +8.6 s and +19.6 s over an empty package. A per-site
subset in the same shape takes 4.9 s / 6.1 s. No prebuilt binary is needed.

## Setup

| | |
|---|---|
| Vocabulary | schema.org **v30.1** (GitHub release `v30.1`, 2026-09-15), `data/releases/30.1/schemaorg-current-https.jsonld` from https://raw.githubusercontent.com/schemaorg/schemaorg/main/data/releases/30.1/schemaorg-current-https.jsonld, stored as `vocab/schemaorg-current-https-30.1.jsonld` (sha256 `0a4b8c4c910fc831ec8695196510973390906a5ee34dc6b862dfec4d21a12f74`) |
| Terms kept | `schema:` terms not marked `isPartOf https://pending.schema.org`. The "current" file already excludes attic. The hosted sections that are now part of the core release (health-lifesci, bib, auto, meta) are **kept**, which is what makes a health domain possible. 184 pending terms and 233 external mapping terms (`bibo:`, `dcterms:` …) were skipped. |
| Machine | MacBook Air, Apple M5 (10 cores), 24 GB, macOS 27.0.1 (26A434) |
| Toolchain | Xcode 27.0 (27A266a), Apple Swift 6.4 (swiftlang-6.4.0.34.1), `swift build` (SwiftPM on the Swift Build backend: products land in `out/Products/Debug`) |
| Power | Timed matrix run **on AC only** (2026-10-18, 03:33–04:18). The harness checks `pmset` before every build and pauses on battery. Battery-era runs are kept separately in `results/battery-round1*.csv` and `results/trial-battery-exploratory.csv`, and are not used in the tables. |
| Load | Other processes used about 0.6–2 cores during the matrix (XProtect scans and logd after a wake, the Music app, other development tools mostly idle). The load average per build is in `results/timings.csv`. Readings of 20–40 come mostly from the build's own parallel jobs. |

Generator and commands: see [README.md](README.md). `gen/gen.py` is Python 3 stdlib only; one run emits
variants a–e in 0.4 s, and regenerating reproduces `variants/` byte for byte.

```
python3 -I gen/gen.py vocab/schemaorg-current-https-30.1.jsonld variants --variants a,b,c,d,e
python3 -I gen/gen.py vocab/schemaorg-current-https-30.1.jsonld /tmp/sub --variants b --only "$(cat variants/site-types.txt)"  # f
python3 -I gen/gen.py vocab/schemaorg-current-https-30.1.jsonld /tmp/sub --variants e --only "$(cat variants/site-types.txt)"  # g
python3 -I bench/bench.py results/timings.csv --runs 3          # cold + incremental, debug + release, interleaved
python3 -I bench/summarize.py results/timings.csv
```

## What was generated

| | count |
|---|---|
| Classes generated (excluding data types and the Quantity tree) | **869** |
| … as structs | 776 |
| … as enumerations (descendants of `Enumeration`) | 93 (515 members); enumerations with no members in the vocabulary become open `RawRepresentable` structs |
| Classes with more than one parent (e.g. LocalBusiness: Organization + Place) | 45 |
| Properties (used by at least one generated struct) | **1,425** |
| … whose range has several types (one union enum each, shared by range set, e.g. `OrganizationOrPerson`) | 412 properties → 170 union enums |
| Superseded terms, each with `@available(*, deprecated, renamed:)` | 92 (70 properties, 17 classes, 5 enum members) |
| Stored properties after flattening inheritance (variants a–d) | **57,680** (up to 168 on one struct: VideoGame) |

Data types live under `Schema`: Text, CssSelectorType, XPathType and PronounceableText map to `String`;
URL to `Schema.URL`; Date, DateTime and Time to ISO 8601 string wrappers (`Schema.Date` has
`init(year:month:day:)`, `Schema.DateTime` has `init(_: Foundation.Date)`); Number to `Decimal`;
Integer to `Int`; Float to `Double`; Boolean to `Bool`; Duration to `Schema.Duration`; and
Quantity, Distance, Energy and Mass to `Schema.Quantity`.

API shape (all variants share it; `gen/app/main.swift` compiles unchanged against every variant):

```swift
var shop = LocalBusiness()                       // struct LocalBusiness: LocalBusinessProtocol
shop.name = "Corner Records"                     // Text → String
shop.address = .postalAddress(address)           // PostalAddress | Text → PostalAddressOrText
offer.seller = .organization(shop)               // case organization(any OrganizationProtocol): accepts LocalBusiness
event.location = .place(shop)                    // ... and so does case place(any PlaceProtocol)
article.datePublished = "2026-10-17T09:00:00+01:00"   // DateOrDateTime: literal picks .dateTime when it contains "T"
article.image = "https://example.com/cover.jpg"  // ImageObjectOrURL: literal picks .url
offer.availability = .inStock                    // enum ItemAvailability
m.actors = …                                     // warning: 'actors' is deprecated: renamed to 'actor'
```

Protocols: one per type (`protocol LocalBusinessProtocol: OrganizationProtocol, PlaceProtocol`), rooted
in `JSONLDNode`. They are marker protocols with no property requirements, except in variant e (below).
Each property holds one value (no arrays; see Limits).

### Variants

| | shape | modules | generated source |
|---|---|---|---|
| **a** | structs with flattened stored properties, **synthesized `Codable`** (`CodingKeys` for `@type`/`@id`; existential properties through a `@Polymorphic` property wrapper that decodes by `@type`), encoded with `JSONEncoder` | 1 | 5.8 MB, 139k lines, 808 files |
| **b** | same structs, **encode-only**: each struct has a `writeProperties(to: inout JSONLDWriter)` with one `w.value("k", k)` / `w.node("k", k)` line per property. No Codable. | 1 | 6.4 MB, 135k lines, 807 files |
| **c** | b split into 8 modules: Core (writer, data types, all 869 protocols, enumerations, union enums), then CreativeWorks 153 structs, PlacesOrganizations 230, Actions 111, Intangibles 93, Health 80, Commerce 75, Events 34, plus an umbrella `SchemaOrg` that re-exports them. Protocols in Core break the cross-domain cycles. | 9 | 6.4 MB |
| **d** | like b, but each struct holds one `storage: JSONLDStorage` (keys in insertion order plus a `[String: Any]`). Every flattened property becomes a typed computed accessor on the struct (`get { storage["k"] } set { storage["k"] = newValue }`). One generic `writeProperties`. | 1 | 7.9 MB, 72k lines |
| **e** | like d, but **not flattened**: each property is declared **once**, as `protocol HasHeadline: JSONLDStorageNode {}` with `extension HasHeadline { var headline: String? {…} }`, and each type's protocol refines the `Has…` protocols of its own properties. Structs are empty shells (`storage` + `init()`). | 1 | **0.74 MB, 18k lines** |
| **f** | b generated for one site's 30 declared types (`variants/site-types.txt`) plus their ancestors and the enumerations they use: 41 structs, 22 enumerations, 415 properties. The union enums keep the full-vocabulary names and cases for the types that are present, so site code is source-compatible with the full module. | 1 | 0.34 MB |
| **g** | e generated for the same subset | 1 | 0.15 MB |
| **z** | baseline: the app target alone, no schema module | – | – |

## Correctness

* Every variant builds and runs `App`. It encodes an Article (Person author, Organization
  publisher, Date/DateTime, URL image), a Product with a Brand and an Offer (Decimal price,
  ItemAvailability, OfferItemCondition, a LocalBusiness as seller), a MusicEvent (a LocalBusiness as
  location, a MusicGroup as performer, EventStatusType) and a LocalBusiness (PostalAddress,
  GeoCoordinates, OpeningHoursSpecification with DayOfWeek).
* All output parses as JSON. `gen/validate.py` checks it against the vocabulary: every `@type` is a
  class, every property's `domainIncludes` covers the node type or an ancestor, nested nodes fall in
  the property's range, and enumeration IRIs are members of a range enumeration. Result: **25 nodes,
  0 problems in every variant**. Parsed output is identical across a–g (b, c and f byte-identical;
  d, e and g keep insertion order).
* Type safety, from `swiftc -typecheck` against the built module: `a.wordCount = "many"` → cannot
  assign String to Int. `o.seller = .place(...)` → `OrganizationOrPerson?` has no member `place`.
  `e.location = .organization(...)` → no member `organization`. `a.price = 3` on Article → no member.
  `o.availability = .yes` → no member. Deprecated `actors` and `Season` → deprecation warning with
  the rename. The generated module itself compiles with **0 warnings**: deprecated stored properties
  sit behind internal `_name` storage and deprecated types behind `_Name` plus a deprecated typealias,
  so the module never references its own deprecated declarations.
* Finding: **variant a's `JSONEncoder` output leaves `</script>` unescaped**. JSONEncoder does not escape `<`.
  With default options it writes `<\/script>` (escaping `/`), which is safe by accident; this spike used
  `.withoutEscapingSlashes`, so the output was not safe. Inline JSON-LD built on Codable needs a
  post-pass for `<`; the hand-written writer escapes it as `<`. JSONEncoder also reorders keys
  (`@type` is not first).

## Build times

Seconds, on AC, Xcode Swift 6.4. Median (min–max) of 3 runs; raw data in `results/timings.csv`.

| variant | source | cold debug | cold release | incremental debug (app edit) | incremental release (app edit) |
|---|---|---|---|---|---|
| z baseline (no schema) | – | 2.0 (1.6–3.9) | 1.5 (1.5–1.7) | 0.7 (0.7–0.8) | 0.9 (0.8–0.9) |
| a Codable, 1 module | 5.8 MB | 40.0 (39.6–40.7) | 190.9 (190.2–192.5) | 1.5 (1.5–1.7) | 4.1 (4.0–4.1) |
| b encode-only, 1 module | 6.4 MB | 24.2 (23.0–24.7) | **230.1** (230.0–231.0) | 1.5 (1.4–1.6) | 3.8 (3.8–3.9) |
| c encode-only, 8 domain modules | 6.4 MB | 22.7 (22.5–23.1) | 98.2 (97.6–98.2) | 1.4 (1.3–1.5) | 3.2 (3.1–3.2) |
| d dictionary, flattened accessors | 7.9 MB | 20.0 (19.9–20.7) | 173.9 (173.9–176.5) | 1.3 (1.3–1.3) | 3.2 (3.2–4.8) |
| **e dictionary, accessors once per property** | **0.74 MB** | **10.6** (9.8–10.7) | **21.1** (21.0–21.5) | 1.2 (1.2–1.4) | 1.6 (1.6–1.6) |
| f subset of b (30 site types) | 0.34 MB | 5.0 (5.0–5.3) | 11.3 (11.3–11.5) | 0.9 (0.9–1.1) | 1.2 (1.2–1.2) |
| g subset of e (30 site types) | 0.15 MB | 4.9 (4.8–5.2) | 6.1 (6.1–6.2) | 0.9 (0.9–1.0) | 1.1 (1.1–1.2) |

The 1-minute load average before each build had a median of 10–14. That is mostly the matrix's own
parallel jobs: in samples, other processes used 0.6–2 cores. Spread between runs is ≤ 3 % for every
cold build, so the ordering is not a load artefact.

Cross-check with swift.org **6.4.1** (1 run each, `results/timings-6.4.1.csv`): e 15.5 s debug,
24.3 s release; b 27.5 s debug, 260.8 s release. Same picture.

Battery note: the battery-era runs (excluded) were 1.4× slower for b release (326 s and 389 s with
stats, against 230 s on AC). The fanless Air throttles under sustained load on battery, so on this
machine the AC requirement matters.

Generated source size: a 5.8 MB, b 6.4 MB, c 6.4 MB, d 7.9 MB, **e 0.74 MB**, f 0.34 MB, g 0.15 MB.

Cold = empty scratch directory, `swift build [-c release]`, which builds the schema module(s) and the
small `App` target. Incremental = after each cold build, edit only `App/Edit.swift` (a string
literal) and rebuild. 3 runs each, interleaved (run → config → variant). Median (min–max).

**Incremental rebuilds after an app-only edit are 1–4 s in every variant**: the schema module is not
rebuilt. The extra 2–3 s in a–d release over the baseline is probably relinking against a 180–290 MB object (not profiled).
The cost to fix is the cold build: CI, clean checkouts, `swift build -c release` for deploys, and
Docker builds without a cache.

## Where the time goes (hot spots)

From `-stats-output-dir` (single cold builds, JSON in `results/stats/`). These builds ran with stats
on and partly on battery, so their totals run higher than the table; the proportions are what matter.

**Release (whole-module, one frontend per module, effectively single-threaded through SIL):**

| | frontend total | type-check | SILGen | **SIL optimization** | IRGen | LLVM | SIL functions | object |
|---|---|---|---|---|---|---|---|---|
| a Codable | 313 s | 33 s | 28 s | **151 s** | 12 s | 67 s | 301,825 | 288 MB |
| b encode-only | 389 s | 8 s | 4 s | **287 s** | 11 s | 65 s | 243,696 | 219 MB |
| b + `@_optimize(none)` on every `writeProperties` | 181 s wall | 10 s | – | 68 s | – | 71 s | 243,550 | – |
| c largest module (PlacesOrganizations) | 158 s | 9 s | 6 s | 98 s | 3 s | 30 s | 99,047 | 79 MB |
| c CreativeWorks | 111 s | 7 s | 6 s | 67 s | 3 s | 22 s | 84,629 | 64 MB |
| d dictionary, flattened accessors | 212 s | 11 s | 4 s | **140 s** | 8 s | 38 s | 203,956 | 181 MB |
| **e** dictionary, accessors once per property | **21 s** | 3 s | 1 s | **10 s** | 2 s | 4 s | **19,851** | 56 MB |

* The cost scales with the **57,680 flattened properties**, not with Codable and not with type-checking.
  Each stored property in a public struct gets a getter, a setter and a `_modify` coroutine (about
  173k functions). In b, the per-struct `writeProperties` (avg. 74 calls, max. 168) is then inlined and
  specialized in turn. Turning optimization off for `writeProperties` halves b's release build but
  leaves ~180 s of accessor and LLVM work.
* Codable (a) is not what makes it slow in release (151 s of SIL optimization against b's 287 s). It
  costs in type-checking and SILGen (33 s + 28 s against 8 s + 4 s) and in debug (below).
* Splitting by domain (c) only parallelizes. The modules still total ~380 s of frontend work, and the
  wall time is set by the largest domain (PlacesOrganizations: 230 structs, since LocalBusiness alone
  has 130 subtypes that each carry ~129 flattened properties). The split could be finer, but the shape
  stays the same.
* Moving storage into a dictionary (d) without removing the flattening barely helps: the computed
  accessors are still 57k getter/setter pairs.
* **e** is cheap because nothing is duplicated per subtype: 1,425 property extensions + 869 protocols
  + 776 empty structs. Its object file is still 56 MB (metadata for the
  869 protocols and their conformances, not investigated further). Whether dead-stripping removes it from a
  site binary that uses a few types was not measured.

**Debug (batch mode, parallel across 10 cores):** the critical path is the single serial
**emit-module** job, which type-checks the whole module.

| | emit-module job | of which type-check | sum of all frontend jobs |
|---|---|---|---|
| a | 75 s | 42 s | 663 s CPU |
| b | 52 s | 30 s | 467 s CPU |
| d | 34 s | 17 s | 296 s CPU |
| e | 13 s | 11 s | 104 s CPU |

The slowest function bodies (`-debug-time-function-bodies`) are small: the worst is a synthesized
`init(from:)` (97 ms, SpecialAnnouncement) in a, `writeProperties` (≤ 43 ms) in b, and union
`writeValue` switches (≤ 31 ms) in e. No expression is pathological. The cost is volume, not one
slow expression.

## Recommendation

Of the four options:

1. **Ship the full generated module as is: yes, in shape e.** Typed accessors for each property live
   once, on a per-property protocol (`HasHeadline`). Each type's protocol refines the protocols for
   its own properties, and structs hold an ordered dictionary. Same API as the stored-property
   design: property names, value types and the `.person(…)`/`.organization(…)` unions are all
   checked at compile time, and multi-parent types work where either parent is expected. Cold cost
   over an empty package: +8.6 s debug, +19.6 s release (10.6 s / 21.1 s total). Incremental app rebuilds are unchanged.
   Bonus: properties are readable and writable through existentials
   (`var org: any OrganizationProtocol = shop; org.name = "x"` type-checks), which the stored-property shape cannot offer
   without 57k protocol requirements.
2. **Split by domain: not worth it.** It only parallelizes a cost that shape e removes, and the
   domains do not separate cleanly (LocalBusiness is in every graph, and cross-domain ranges force all
   protocols and unions into Core anyway). Revisit only if e grows a lot.
3. **Generate only the types each site declares: keep as an option, not the default.** With shape e it
   saves ~6 s debug and ~15 s release (g against e), and the union-name scheme above keeps site code source-compatible
   with the full module. It costs a plugin step and makes "add a type" a regenerate. Worth it only if
   cold builds stay the project's top complaint after other fixes.
4. **Apple-only prebuilt XCFramework: not needed.** It would not help Linux, the production target.

Do **not** ship the flattened stored-property shape (a–d) in any form: ~3–4 min cold release builds
on this machine, 3–4× the whole 57 s phase 1 compile measured on 2026-10-16.

Fit with the existing design: `PageKind` stays the primary API and compiles down to these types.
Because e's storage is a dictionary, `PageKind` can also attach properties the generator does not
know (pending terms, Google-only extras) through `storage` without a schema change.

## Limits and caveats

* **Single value per property.** schema.org allows repeated values (`image`, `sameAs`, `author`).
  Real use needs `[V]` or a `One/Many` wrapper. That adds generic surface to every accessor. In e
  the cost is per property (1,425), not per flattened property (57,680), so it should stay cheap,
  but it was not measured.
* No doc comments were generated. Real ones (the `rdfs:comment` per type and property) add parse
  time only, and in e only once per property.
* e trades static storage for `[String: Any]` plus `as?` casts at read and encode time. That is
  irrelevant for JSON-LD sizes (a few nodes per page) but is a runtime cost a stored struct
  would not have.
* e adds 1,425 public `Has…` protocols to the module namespace. Nest them (`Schema.Has.Headline`;
  protocols in non-generic types are allowed since Swift 5.10) before shipping.
* Some schema.org names collide with the standard library or Foundation (`Collection`, `Duration`,
  `Date`, `URL`, `Class`, `Action` …). The generated code avoids the stdlib ones by spelling data
  types as `Schema.*`, but user code that says `Collection` after `import SchemaOrg` becomes
  ambiguous. `PageKind` hides this from most users.
* Codable decoding (a) works through an `@type` → type switch for nodes. It was built only to make
  synthesis honest, and decoding was not tested beyond compiling.
* Enumerations with no members in the vocabulary (e.g. BusinessFunction, whose GoodRelations members
  are external) are open `RawRepresentable` structs, so `.sell` is not available.
* swift.org 6.4.1 got one run per cell. **Linux was not timed.** It is the production target and worth a run in the swift:6.4 Docker image (shape e should behave the same, since nothing in it is Apple-specific).
* The Swift Build backend's debug emit-module job is serial. A toolchain that type-checks the
  module interface lazily, or skips function bodies, would shrink a–d's debug times but not their
  release times.
