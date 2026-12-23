# Contributing

Skerry is in early development and its design still moves, so please open an issue before you write anything larger than a small fix.

## Building and testing

You need Swift 6.4 or later. The core package is the top of the repository; `Examples/SampleSite` and `landing-page` are packages of their own. Run a package's tests from its folder:

```bash
swift test
```

- The core package needs nothing else. On Linux, install `zlib1g-dev`.
- `Examples/SampleSite` needs libvips: `brew install vips` on macOS. The Linux packages are in [the guide](docs/README.md#run-it).
- The server and databases are behind traits, off by default. Test them too with `swift test --traits Server,Database`. That adds their dependencies to `Package.resolved`; leave that change out of your commit, or every clone would fetch them. The database tests use SQLite, and Postgres as well when `SKERRY_TEST_POSTGRES` holds a connection URL.
- The libvips encoder is in [skerry-images](https://github.com/Skerry-swift/skerry-images). To run its tests against your copy of Skerry: `cd "$(./scripts/images-package.sh)" && swift test`. CI does the same.
- To try a change in a site of its own, run this from the folder above your copy: `swift run --package-path skerry skerry new my-site --skerry skerry`. Without `--skerry`, the site uses the Skerry on GitHub.
- `landing-page` is not part of CI, so run its tests when you change what the build checks.

`scripts/linux.sh` runs the main packages in Docker, close to what CI does. When a page's HTML changes on purpose, record its snapshot again with `SNAPSHOT_RECORD=1 swift test`.

## Pull requests

- Add a test that fails without your change.
- `DESIGN.md` is the plan and changes only by agreement. If your code differs from it, say so under "Deviations" in `docs/README.md`.
- Pull requests are squashed, so the title and description become the commit message.
