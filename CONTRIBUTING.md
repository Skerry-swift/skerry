# Contributing

Skerry is in early development and its design still moves, so please open an issue before you write anything larger than a small fix.

## Building and testing

You need Swift 6.4 or later. The core package is the top of the repository, and each `skerry-…` folder and `landing-page` is a package of its own. Run a package's tests from its folder:

```bash
swift test
```

- The core package needs nothing else. On Linux, install `zlib1g-dev`.
- `skerry-images` and `skerry-server` need libvips: `brew install vips` on macOS. The Linux packages are in [the guide](docs/README.md#run-it).
- `skerry-database` tests SQLite. It also tests Postgres when `SKERRY_TEST_POSTGRES` holds a connection URL.
- `landing-page` is not part of CI, so run its tests when you change what the build checks.

`scripts/linux.sh` runs the main packages in Docker, close to what CI does. When a page's HTML changes on purpose, record its snapshot again with `SNAPSHOT_RECORD=1 swift test`.

## Pull requests

- Add a test that fails without your change.
- `DESIGN.md` is the plan and changes only by agreement. If your code differs from it, say so under "Deviations" in `docs/README.md`.
- Pull requests are squashed, so the title and description become the commit message.
