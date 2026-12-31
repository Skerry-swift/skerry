import Elementary
import Foundation

/// `<video>` from `Public/`, with what a reader and a search engine need required: a title, a
/// description, a thumbnail, and captions or a statement that there is no speech. Nothing
/// plays or loads until the reader asks; the thumbnail stands in.
///
///     Video(.tourMp4, title: "A tour of the app", description: "Adding a note and finding it again.",
///           thumbnail: .tourJpg, uploaded: published,
///           captions: .tracks(Video.Track(.tourEnVtt, language: "en", label: "English")),
///           width: 1280, height: 720, duration: 95)
///
/// An indexable video, as they are by default, is served with its thumbnail at a permanent
/// `/media/` address, listed in the sitemap and described in the page's JSON-LD.
public struct Video: HTML, Sendable {
    /// A WebVTT file of captions in one language.
    public struct Track: Sendable {
        let asset: PublicAsset
        let language: String
        let label: String

        public init(_ asset: PublicAsset, language: String, label: String) {
            self.asset = asset
            self.language = language
            self.label = label
        }
    }

    public struct Captions: Sendable {
        let tracks: [Track]

        /// The first is shown unless the reader picks another.
        public static func tracks(_ first: Track, _ others: Track...) -> Captions {
            Captions(tracks: [first] + others)
        }

        /// The video has nothing spoken to caption.
        public static let noSpeech = Captions(tracks: [])
    }

    let asset: PublicAsset
    let title: String
    let summary: String
    let thumbnail: PublicAsset
    let uploaded: Date
    let captions: Captions
    let width: Int
    let height: Int
    let duration: Int?
    let indexable: Bool

    /// - Parameters:
    ///   - description: what happens in it, up to 2,048 characters.
    ///   - uploaded: when it was published.
    ///   - duration: in seconds, up to eight hours.
    public init(
        _ asset: PublicAsset, title: String, description: String, thumbnail: PublicAsset, uploaded: Date, captions: Captions,
        width: Int, height: Int, duration: Int? = nil, indexable: Bool = true
    ) {
        precondition(!title.trimmingCharacters(in: .whitespaces).isEmpty, "Video needs a title")
        precondition(!description.trimmingCharacters(in: .whitespaces).isEmpty && description.count <= 2048, "Video needs a description of at most 2,048 characters")
        precondition(duration.map { (1...28_800).contains($0) } ?? true, "a video's duration is 1 to 28,800 seconds")
        self.asset = asset
        self.title = title
        summary = description
        self.thumbnail = thumbnail
        self.uploaded = uploaded
        self.captions = captions
        self.width = width
        self.height = height
        self.duration = duration
        self.indexable = indexable
    }

    public var body: some HTML<HTMLTag.video> {
        var file = asset.href, poster = thumbnail.href
        if indexable {
            file = PermanentFile.record(asset)
            poster = PermanentFile.record(thumbnail)
            PageRendering.record(VideoListing(path: file, thumbnailPath: poster, title: title, description: summary, uploaded: uploaded, duration: duration))
        }
        let sourcePath = PageRendering.href(file)
        return Elementary.video(
            .custom(name: "controls", value: nil), .custom(name: "playsinline", value: nil), .custom(name: "preload", value: "none"),
            .custom(name: "poster", value: PageRendering.href(poster)), .custom(name: "width", value: String(width)),
            .custom(name: "height", value: String(height)), .custom(name: "aria-label", value: title)
        ) {
            Elementary.source(.custom(name: "src", value: sourcePath), .custom(name: "type", value: asset.contentType))
            for (index, track) in captions.tracks.enumerated() {
                element(track, isDefault: index == 0, href: PageRendering.href(track.asset.href))
            }
        }
    }

    private func element(_ track: Track, isDefault: Bool, href: String) -> Elementary.track {
        var attributes: [HTMLAttribute<HTMLTag.track>] = [
            .custom(name: "kind", value: "captions"), .custom(name: "src", value: href),
            .custom(name: "srclang", value: track.language), .custom(name: "label", value: track.label),
        ]
        if isDefault { attributes.append(.custom(name: "default", value: nil)) }
        return Elementary.track(attributes: attributes)
    }
}
