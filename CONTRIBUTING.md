# Contributing to BibStudio

Thanks for helping. Bug reports with a small `.bib` file that shows the problem
are the most useful kind of report.

## Setting up

You need macOS 27 or later, Xcode 27 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate          # creates BibStudio.xcodeproj from project.yml
open BibStudio.xcodeproj
```

The Xcode project and the apps' `Info.plist` and entitlements files are generated
from `project.yml` and aren't checked in. Change `project.yml`, then run
`xcodegen generate` again.

## Where things go

- **`Sources/BibCore`** is a Swift package with everything that doesn't need a
  window: parsing and writing `.bib` files, cite keys, groups, imports, exports,
  templates, searching. Put logic here and test it here.
- **`App`** is the SwiftUI app. Views and document operations (`Session.swift`)
  call into BibCore.
- **`QuickLook`** is the Quick Look preview extension for `.bib` files.

## Rules the code keeps

- **Lossless files.** A publication you didn't edit is written back exactly as it
  was read. Don't reformat what the user didn't change.
- **BibDesk compatibility.** Files saved by BibStudio must open cleanly in
  BibDesk: same link fields, group comments, `@bibdesk_info` and cite-key format
  language. If a change affects what's written to disk, say so in the pull request.
- **Swift 6, strict concurrency.** The project builds with no warnings; keep it that way.
- **No network calls in the offline tests.** Tests that need the network check
  `BIBCORE_NETWORK_TESTS`.

## Tests

```bash
swift test                                    # offline tests
BIBCORE_NETWORK_TESTS=1 swift test            # also the live-service tests
BIBCORE_BENCH=1 swift test -c release --filter Benchmarks
```

Add a test with every fix. Most of BibCore's behaviour can be tested with a
short BibTeX string; see `Tests/BibCoreTests` for examples.

## Releasing

Pushing a version tag builds the app and publishes it on GitHub
([`release.yml`](.github/workflows/release.yml)):

1. In `project.yml`, set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION`,
   both for the app and for the Quick Look extension.
2. Add a `## 0.4.0` section to `CHANGELOG.md`. It becomes the release notes;
   preview them with `Tools/release-notes.sh 0.4.0`.
3. Commit and push to `main`, then tag that commit:

   ```bash
   git tag -a v0.4.0 -m "BibStudio 0.4.0"
   git push origin v0.4.0
   ```

The workflow runs the tests, builds the app, and publishes `BibStudio-0.4.0.zip`
with its checksum. It stops before publishing if the tests fail, or if the tag,
`project.yml` and `CHANGELOG.md` don't agree. Don't create the release on GitHub
yourself: the workflow does that, and fails if it already exists.

If the job never gets a runner, use **Re-run jobs** on its page under Actions.

## Pull requests

Keep them focused on one change, describe how you tested it, and note anything
that changes what's written to `.bib` files.
