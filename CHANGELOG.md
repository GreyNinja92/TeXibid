# Changelog

## 0.4.0

BibStudio is now called **TeXibid**. It works the same way.

- Your settings and templates come over the first time you open it. Your `.bib`
  files don't change.
- If you search Web of Science or NASA ADS, enter your key again in Settings ▸
  Search.
- BibStudio doesn't replace itself: move it to the Trash once you have TeXibid.

## 0.3.2

- The app now includes the notices and licences for the files that come from
  other projects, such as BibDesk's templates. Nothing else has changed.

## 0.3.1

A security fix for how BibStudio is signed. Nothing else has changed in how it works.

- The app and its Quick Look extension no longer carry the `get-task-allow`
  entitlement, a development setting that let debuggers attach to them.
  BibStudio 0.3.0 was published with it by mistake.
- The app now includes the text of its licence.

## 0.3.0

A redesign of the screens you use most, plus built-in help and update checks.

- **Add References** is one box for DOIs, arXiv IDs, links, BibTeX/RIS and
  Crossref searches. It previews every reference before adding it and marks
  ones already in your library.
- **New Publication from Text** has an editable form, a live BibTeX preview,
  Detect Fields, ⌘1–⌘9 shortcuts and smarter clean-up of selected text (author
  lists, years, page ranges, DOIs). Its field buttons now work.
- **Publication editor:** a new header with quick actions, collapsible
  sections, authors as chips you can reorder, checks with one-click fixes for
  page ranges, DOIs, years, URLs, ISBNs, ISSNs and months, and file thumbnails.
- **Find and Replace** previews every change as before → after; untick any
  you don't want.
- **Export** shows the formats by what they're for, with a live preview and a
  Copy button.
- **Smart groups** show their matching publications as you edit, and can start
  from suggestions such as *No PDF* or *Missing DOI*.
- **Settings** uses a sidebar, with the same preset menus throughout.
- **Help ▸ BibStudio Help** (⌘?): 21 searchable topics, with ? buttons in the
  main sheets.
- **BibStudio ▸ Check for Updates…**, and an optional daily check.
- **Edit ▸ Find** (⌘F) jumps to the search field.

## 0.2.0 — first public release

BibStudio is a native macOS reference manager for LaTeX and a BibDesk-compatible
successor. This first release covers nearly all of BibDesk's features; see
[docs/BibDesk-parity.md](docs/BibDesk-parity.md).

- Edits `.bib` files directly and losslessly: publications you don't edit are
  saved back byte for byte. Files keep opening cleanly in BibDesk.
- Adds references by DOI, arXiv id, catalogue search, pasted BibTeX, RIS,
  MEDLINE, EndNote, MODS, MARC or CSL-JSON, dropped PDFs, links from dozens of
  publisher and archive sites, or plain text (with Apple Intelligence).
- Search groups for PubMed, arXiv, Crossref, DBLP, SRU catalogues and Web of
  Science (with your own API key).
- Static, smart and field groups; several groups at once with Any/All.
- AutoFile, orphaned-file matching, PDF full-text search, downloads from URLs.
- Exports to BibTeX, RIS, MODS, CSL-JSON, HTML, RTF, RTFD, Word and BibDesk
  templates; TeX preview with any `.bst` style (needs a TeX installation).
- Services menu, Shortcuts actions, Spotlight, Quick Look and script hooks.
- Reads and saves libraries in their own text encoding.

Requires macOS 27 on a Mac with Apple silicon.
