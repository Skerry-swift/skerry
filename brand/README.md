# Skerry brand files

The Skerry mark is a rock and its reflection. The reflection is the rock turned half a turn around one point on the waterline, not mirrored, so the whole mark reads as an S. Lichen orange on the crest marks the part that ships code.

The design canvas, with the other directions and the construction, is the "Skerry logo" artifact.

## Files

| File | Use |
| --- | --- |
| `skerry-mark.svg` | The full mark, for light grounds |
| `skerry-mark-dark.svg` | The full mark, for dark grounds |
| `skerry-mark-mono.svg` | One colour; it uses `currentColor`, so set `color` on the element (inline SVG) |
| `skerry-mark-small.svg`, `skerry-mark-small-dark.svg` | The simpler cut for 48 px and below: one step, one ripple cut, a thicker crest; square viewBox |
| `skerry-app-icon.svg` | App icon: the small cut on a rounded deep sea tile |
| `skerry-avatar.svg` | The same tile with square corners, for GitHub and other services that round avatars themselves; upload `png/skerry-avatar-512.png` |
| `favicon.svg` | The small cut; switches to the dark colours under `prefers-color-scheme: dark` |
| `favicon.ico` | 16, 32 and 48 px, for browsers without SVG favicons |
| `png/` | `favicon-16.png`, `favicon-32.png`, `apple-touch-icon.png` (180 px), `skerry-app-icon-512.png` and `-1024.png`, `skerry-avatar-512.png`, `skerry-mark.png` and `skerry-mark-dark.png` (1000 px wide, transparent) |

The ripple cuts are masks, not white lines, so every mark sits on any background.

```html
<link rel="icon" href="/favicon.ico" sizes="48x48">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
```

## Palette

| Name | Hex | Role |
| --- | --- | --- |
| Deep sea | `#0F1B24` | Rock, text, dark grounds |
| Sea | `#1F6F78` | Reflection on light grounds |
| Shallows | `#6FB3BA` | Reflection on dark grounds |
| Lichen | `#E0A43A` | The crest; never a text colour on light grounds |
| Fog | `#F4F2EC` | Light grounds, rock on dark grounds |

The wordmark is lowercase "skerry" in Space Grotesk SemiBold with -0.03em tracking. There is no outlined wordmark file yet, so lockups are set in the font.

## Regenerating the PNGs

```bash
rsvg-convert -w 32 favicon.svg -o png/favicon-32.png
```

The other sizes follow the same pattern; `favicon.ico` is built with `magick favicon-16.png favicon-32.png favicon-48.png favicon.ico`.
