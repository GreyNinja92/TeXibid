# BibStudio and macOS

## Spotlight and Quick Look

Publications in libraries you've opened appear in Spotlight; choosing one opens
its library with it selected. Pressing Space on a `.bib` file in the Finder
shows its publications.

## Shortcuts

The Shortcuts app has BibStudio actions:

- **Add Reference:** add a DOI, arXiv ID or BibTeX to a library.
- **Search Library:** find publications.
- **Get BibTeX:** get the BibTeX of publications.

## Services

BibStudio's services work in any app's Services menu; see
[Citing in Your Writing](bibstudio-help:citing).

## Script hooks

Settings ▸ Script Hooks runs a script of yours when something happens in a
library: a field changes, a file is attached, publications are imported,
deleted or auto-filed, a cite key is generated, or a library is opened or
saved. A hook can be a shell or Python script, AppleScript or JavaScript.

The script gets the event and cite keys in environment variables, and the
publications' BibTeX on standard input. If it prints BibTeX back, those fields
are updated in the library. The full details are in `docs/script-hooks.md`
in BibStudio's source.
