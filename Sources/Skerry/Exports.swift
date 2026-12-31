// The HTML vocabulary site code sees. Sites import Skerry, not Elementary, so only
// the names below are in scope (DESIGN.md, HTML element tiers):
//
// - Tier 1 elements whose plain form is already correct are re-exported as-is.
// - Tier 1 elements with rules (links, headings, sectioning, time) are typed wrappers in
//   Elements.swift: `Link`, `ExternalLink`, `Heading`, `Section`, `Article`, `Aside`, `Nav`, `Time`.
// - Content-model rules are types where Swift can say them (ContentModel.swift): `ul`/`ol`
//   accept only `li`, and `li` is not HTML anywhere else; `Img` needs `alt` (or `decorative:`);
//   `Field` needs a label; `a` is only reachable as `Link`/`ExternalLink`, which need an href;
//   void elements (`br`, `hr`, `wbr`) take no content. A link inside a link fails the build.
// - `html`, `head`, `body`, `title`, `meta`, `link`, `main`, `script`, `style` are owned by `Page`.
// - Tier 3 elements (`b`, `i`, `u`, `s`, presentational and obsolete tags) are not exported.
// - Elements that need a name or a relationship are typed in Semantics.swift: `Region`,
//   `Search`, `Table`, `ColumnHeader`, `RowHeader`, `Dialog` and `DialogButton`.
// - `audio` is not exported until it has a typed API.
// - There is no `HTMLRaw`: the only unescaped output is `RawHTML(unsafe:)`.
@_exported import SkerryShared
import Elementary

public typealias HTML = Elementary.HTML
public typealias HTMLBuilder = Elementary.ContentBuilder
public typealias HTMLAttribute = Elementary.HTMLAttribute
public typealias HTMLTag = Elementary.HTMLTag
public typealias EmptyHTML = Elementary.EmptyContent
public typealias ForEach = Elementary.ForEach
public typealias Group = Elementary.Group

public typealias p<Content: HTML> = Elementary.p<Content>
public typealias blockquote<Content: HTML> = Elementary.blockquote<Content>
public typealias figure<Content: HTML> = Elementary.figure<Content>
public typealias figcaption<Content: HTML> = Elementary.figcaption<Content>
public typealias pre<Content: HTML> = Elementary.pre<Content>
public typealias code<Content: HTML> = Elementary.code<Content>
public typealias em<Content: HTML> = Elementary.em<Content>
public typealias strong<Content: HTML> = Elementary.strong<Content>
public typealias abbr<Content: HTML> = Elementary.abbr<Content>
public typealias dl<Content: HTML> = Elementary.dl<Content>
public typealias dt<Content: HTML> = Elementary.dt<Content>
public typealias dd<Content: HTML> = Elementary.dd<Content>
public typealias small<Content: HTML> = Elementary.small<Content>
public typealias table<Content: HTML> = Elementary.table<Content>
public typealias caption<Content: HTML> = Elementary.caption<Content>
public typealias thead<Content: HTML> = Elementary.thead<Content>
public typealias tbody<Content: HTML> = Elementary.tbody<Content>
public typealias tfoot<Content: HTML> = Elementary.tfoot<Content>
public typealias tr<Content: HTML> = Elementary.tr<Content>
public typealias th<Content: HTML> = Elementary.th<Content>
public typealias td<Content: HTML> = Elementary.td<Content>
public typealias details<Content: HTML> = Elementary.details<Content>
public typealias summary<Content: HTML> = Elementary.summary<Content>
public typealias header<Content: HTML> = Elementary.header<Content>
public typealias footer<Content: HTML> = Elementary.footer<Content>
public typealias div<Content: HTML> = Elementary.div<Content>
public typealias span<Content: HTML> = Elementary.span<Content>
public typealias address<Content: HTML> = Elementary.address<Content>
public typealias cite<Content: HTML> = Elementary.cite<Content>
public typealias q<Content: HTML> = Elementary.q<Content>
public typealias kbd<Content: HTML> = Elementary.kbd<Content>
public typealias samp<Content: HTML> = Elementary.samp<Content>
public typealias mark<Content: HTML> = Elementary.mark<Content>
public typealias sub<Content: HTML> = Elementary.sub<Content>
public typealias sup<Content: HTML> = Elementary.sup<Content>
public typealias del<Content: HTML> = Elementary.del<Content>
public typealias ins<Content: HTML> = Elementary.ins<Content>
public typealias data<Content: HTML> = Elementary.data<Content>
public typealias noscript<Content: HTML> = Elementary.noscript<Content>
public typealias template<Content: HTML> = Elementary.template<Content>
public typealias slot<Content: HTML> = Elementary.slot<Content>
public typealias dfn<Content: HTML> = Elementary.dfn<Content>
public typealias bdi<Content: HTML> = Elementary.bdi<Content>
public typealias bdo<Content: HTML> = Elementary.bdo<Content>
public typealias ruby<Content: HTML> = Elementary.ruby<Content>
public typealias rt<Content: HTML> = Elementary.rt<Content>
public typealias rp<Content: HTML> = Elementary.rp<Content>
public typealias hgroup<Content: HTML> = Elementary.hgroup<Content>
public typealias wbr = Elementary.wbr
public typealias br = Elementary.br
public typealias hr = Elementary.hr

/// Markup written out exactly as given, with no escaping. The only escape hatch from
/// escaping-by-default; the `unsafe:` label is there so it is easy to find in review.
public struct RawHTML: HTML, Sendable {
    public let markup: String

    public init(unsafe markup: String) {
        self.markup = markup
    }

    public var body: some HTML { HTMLRaw(markup) }
}
