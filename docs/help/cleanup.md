# Cleaning Up a Library

## Duplicates

- **Library ▸ Select Duplicates** selects publications that share a cite key
  or are exact copies.
- **Library ▸ Select Possible Duplicates** also finds near matches: the same
  title and authors written differently.

## Incomplete publications

The **Incomplete** list in the sidebar, or Library ▸ Select Incomplete
Publications, shows publications missing a field their type requires. The
editor names the missing fields at the top.

## Parse errors

If part of a file can't be read as BibTeX, BibStudio keeps that text so
nothing is lost. Library ▸ Parse Errors… shows each problem with its line; fix
the text there and apply it.

## Crossrefs

- **Library ▸ Sort Publications for Crossrefs** moves parents after the
  publications that cite them, as BibTeX requires.
- **Publication ▸ Select Crossrefs** selects the publications that inherit
  from the selected one.

## Converting old fields

Library ▸ Convert File and URL Fields turns `Local-Url`, `File` and `Url`
fields into BibDesk's linked files and links, which BibStudio shows in the
Files and Links sections.
