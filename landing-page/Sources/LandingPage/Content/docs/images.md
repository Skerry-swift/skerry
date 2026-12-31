---
title: Images and fonts
searchTitle: "Responsive images and web fonts in a Swift website"
published: 2026-12-25
updated: 2026-12-25
description: Put images and fonts in a folder and get small modern files, no layout shift and names checked by the compiler.
group: pages
order: 4
---

Put originals in the target's `Assets/` folder. Each becomes a name in Swift: `Assets/harbour.jpg` is `.harbour`.

## Set it up

Images are encoded with libvips, in a package of its own. Install the library:

```bash
brew install vips
```

On Debian or Ubuntu:

```bash
apt-get install -y --no-install-recommends libvips-dev libheif-plugin-aomenc
```

In `Package.swift`, add the package, two products and the folder:

<!-- unchecked: part of a manifest -->
```swift
.package(url: "https://github.com/Skerry-swift/skerry-images.git", .upToNextMinor(from: "0.2.0")),
```

<!-- unchecked: part of a manifest -->
```swift
.product(name: "SkerryAssets", package: "skerry"),
.product(name: "SkerryImages", package: "skerry-images"),
```

<!-- unchecked: part of a manifest -->
```swift
resources: [.copy("Public"), .copy("Assets")],
```

Then set the encoder in `main.swift`, after `import SkerryImages`:

```swift
site.imageEncoder = .libvips
```

## Show an image

In a file that imports `SkerryAssets`:

```swift
Image(.harbour, alt: "Blue and amber light over a harbour at dawn", priority: true)
```

```swift
Image(.field, alt: "A green field under scattered cloud", sizes: "(min-width: 42rem) 40rem, 100vw")
```

The page gets AVIF, WebP and JPEG or PNG in several widths, and the browser takes the smallest that fits. The size is in the HTML, so nothing moves while it loads.

- `alt` says what the image shows. For one that is only decoration, write `Image(decorative: .divider)`.
- `priority: true` is for the large image at the top of a page. Others load when they are about to be seen.
- `sizes` says how wide the image is shown, when that is less than the window.

Encoded files are kept in `.skerry-build/`, so only a new or changed image takes time.

## Images in Markdown

Say what `![A harbour at dawn](harbour.jpg)` becomes, once the site is made:

```swift
site.markdownImage = { image in
    ImageAsset.all.first { $0.source == image.source }.map { Image($0, alt: image.alt) }
}
```

## Fonts

Skerry serves WOFF2 files from your own site. Put them in `Assets/Fonts/` and describe the family:

```swift
extension FontFamily {
    // …
    static let sourceSerif = FontFamily(
        provider: .local([.file(.fontsSourceSerif4Regular), .file(.fontsSourceSerif4Bold)]),
        name: "Source Serif 4", fallbacks: [.serif]
    )
}
```

Add it to the site:

```swift
site.fonts = [.sourceSerif]
```

Your stylesheet can now use it as `font-family: var(--font-source-serif-4)`. Until the font arrives, the reader sees a fallback resized to match, so the text doesn't jump. A page that shows the font at the top can ask for it early:

```swift
struct HomePage: PrerenderedPage, UsesFonts {
    // …
    static let fonts: [FontUse] = [.sourceSerif.preload(weights: [400])]
```
