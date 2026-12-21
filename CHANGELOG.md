# Changelog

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
