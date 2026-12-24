<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" height="128" alt="BibStudio icon">
</p>

<h1 align="center">BibStudio</h1>

<p align="center">
  A native macOS reference manager for LaTeX, built as a modern successor to
  <a href="https://bibdesk.sourceforge.io">BibDesk</a>.
</p>

<p align="center">
  Part of <a href="https://texsuite.amplify.app">TeXsuite</a>, which sets up LaTeX on your Mac together with TeXfolio and TeXset.
</p>

BibStudio edits your `.bib` file directly: there's no database or import step,
and the file stays plain BibTeX you can keep in Git or share with co-authors.
It reads and writes everything BibDesk stores in a file (linked PDFs, groups,
smart groups, document info, cite-key formats), so you can switch between the
two apps freely.

<p align="center">
  <img src="docs/screenshot.png" width="900" alt="BibStudio with a library open: groups and keywords in the sidebar, the publication list, and the editor showing a selected paper">
</p>

It's written in Swift and SwiftUI for macOS 27, and covers nearly all of
BibDesk's features; [docs/BibDesk-parity.md](docs/BibDesk-parity.md) goes
through them one by one.

> **Status:** early (0.3). It works with real libraries every day, but expect
> rough edges, and keep backups of libraries that matter. Feedback and bug
> reports are welcome.

## Highlights

- **Your file, untouched.** Publications you don't edit are saved back byte for
  byte, so a save only changes what you changed and Git diffs stay meaningful.
  Text that fails to parse is kept, and can be fixed in the Parse Errors sheet.
- **Works alongside BibDesk.** Files open cleanly in BibDesk: linked files and
  URLs use BibDesk's own fields, and groups use its comment blocks.
- **Adding references is quick.** Paste a DOI, arXiv id or any BibTeX, RIS,
  MEDLINE, EndNote, MODS, MARC or CSL-JSON. Drop a PDF and the DOI inside it is
  looked up. Drop a link from a publisher, arXiv, DBLP, ACL Anthology, PubMed,
  NASA ADS and dozens of other sites. Or paste a reference as plain text and
  Apple Intelligence turns it into BibTeX on your Mac (where Apple Intelligence
  is available).
- **Search catalogues from the sidebar.** PubMed, arXiv, Crossref, DBLP, Library
  of Congress or any SRU catalogue, and Web of Science with your own API key.
- **Cite from anywhere.** Drag publications into your TeX editor as `\cite{…}`
  (or `\citep`, Pandoc, Typst…), or use the Services menu in any app: select
  part of a title, press ⇧⌘J, and it becomes a citation.
- **Organise with groups.** Static groups, smart groups, groups by keyword or
  any field, and several groups at once with Any/All.
- **Keep PDFs in order.** AutoFile files PDFs into your papers folder by
  author and year. Find orphaned files and match them to publications.
  Search inside linked PDFs. Download PDFs from URLs.
- **Export anything.** BibTeX, RIS, MODS, CSL-JSON, HTML, RTF, Word, or your own
  templates in BibDesk's template syntax. Preview a selection typeset with any
  `.bst` style.
- **Part of macOS.** Spotlight finds your publications, Quick Look previews
  `.bib` files, Shortcuts can add and search references, and scripts can run on
  library events.

## Requirements

- macOS 27 or later (Apple silicon)
- To build: Xcode 27 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- Optional: [MacTeX](https://www.tug.org/mactex/) for the TeX preview

Download the app from the [latest release](https://github.com/GreyNinja92/BibStudio/releases/latest)
(Apple silicon), or build it from source as below. Release builds aren't
notarized yet; the release notes say how to open them the first time.

## Building

```bash
git clone https://github.com/GreyNinja92/BibStudio.git
cd BibStudio
brew install xcodegen
xcodegen generate              # creates BibStudio.xcodeproj from project.yml
open BibStudio.xcodeproj       # then Product ▸ Run
```

Or build and open the sample library from the command line:

```bash
xcodebuild -project BibStudio.xcodeproj -scheme BibStudio -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/BibStudio.app --args "$PWD/Examples/sample.bib"
```

Debug builds are signed to run locally only. To run BibStudio on other Macs,
sign it with your own Developer ID in Xcode.

## Using BibStudio

Open any `.bib` file, or create a new library with File ▸ New. Help ▸ BibStudio
Help (⌘?) explains everything; the same pages are in [docs/help](docs/help).
A few places worth knowing:

| To… | Use |
|---|---|
| Add references by DOI, arXiv id, search or pasted text | the **+** button, or drop files and links on the window |
| Browse a publisher's site and import from it | **Web** in the sidebar, then **Import from This Page** |
| Search a catalogue | **+** in the sidebar's External section ▸ New Search Group |
| Cite the selection | drag it to your editor, or ⇧⌘C |
| Cite from another app | select text, then app menu ▸ Services ▸ BibStudio |
| Set cite-key format, papers folder, fonts, encodings, API keys | BibStudio ▸ Settings |
| Run scripts when a library changes | Settings ▸ Script Hooks ([details](docs/script-hooks.md)) |

### Coming from BibDesk

Open your existing `.bib` file in BibStudio; there's nothing to convert. Linked
files, groups, smart groups, script and URL groups, document info, macros and
cite-key formats carry over, and your BibDesk templates are picked up from
BibDesk's Templates folder. A file saved by BibStudio keeps opening in BibDesk.

A few things work differently:

- **Shortcuts and script hooks replace AppleScript**, and Core Spotlight
  replaces BibDesk's Spotlight importer.
- **Search groups** cover PubMed, arXiv, Crossref, DBLP, SRU catalogues and
  Web of Science (with a Clarivate API key). BibDesk's ISI server no longer works.
- **Not available:** Bonjour group sharing, input-manager completion (use the
  Services menu), AppleScript script groups.

## Development

```bash
swift test                                    # 141 offline tests
BIBCORE_NETWORK_TESTS=1 swift test            # also tests live services (Crossref, arXiv, PubMed…)
BIBCORE_BENCH=1 swift test -c release --filter Benchmarks   # timings on a 20,000-entry library
```

The logic lives in **BibCore** (`Sources/BibCore`), a Swift package with no user
interface and with the tests; the SwiftUI app is in `App`. See
[docs/architecture.md](docs/architecture.md) for the source layout, the macOS
technologies used and performance figures, and
[CONTRIBUTING.md](CONTRIBUTING.md) for how to contribute.

The app icon is drawn in code; after changing `Tools/make-icon.swift`, run:

```bash
swift Tools/make-icon.swift App/Assets.xcassets/AppIcon.appiconset
```

## Known issues

- **DBLP** shows some networks a browser check ("Making sure you're not a bot").
  BibStudio doesn't try to get past it on its own: open dblp.org in the Web
  group once and let the check finish there (a DBLP search group that hits the
  check offers a button for this). BibStudio then uses that session.
- **Crossref keyword searches** take 2–4 seconds on Crossref's side. DOI lookups
  take well under a second.
- **`qlmanage -p`** crashes for `.bib` files because of a macOS bug that affects
  BibDesk's Quick Look extension too. Previewing with Space in Finder works.

## License

BibStudio is released under the [BSD 3-Clause License](LICENSE).

It is an independent project, not affiliated with BibDesk. It bundles BibDesk's
export templates and field and character tables, used under BibDesk's BSD
license (© Michael O. McCracken and the BibDesk contributors); see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Thanks to everyone who has
worked on BibDesk over the past two decades.
