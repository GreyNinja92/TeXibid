# PDFs and Files

Attach PDFs and other files to publications. Links are stored in the `.bib`
file the way BibDesk stores them, so they survive moving the library.

## Attaching

- Drop files on a publication's **Files** section, or click **Attach File…**.
- Drop a PDF on the window to add a new publication from it.
- **Publication ▸ Download URLs** downloads the PDF from a publication's link.

Open files from the editor, or with Publication ▸ Open Files or URL (⇧⌘O).
Publication ▸ Show Files in Finder (⌥⌘R) reveals them.

## AutoFile

AutoFile moves and renames attached files into your papers folder, for example
`Knuth/1984.pdf`. Set the folder and the name format in Settings ▸ AutoFile.
The format uses the same specifiers as [cite keys](bibstudio-help:cite-keys), plus `%l`
(the original name), `%e` (the extension) and `/` for subfolders.

- **Publication ▸ AutoFile Files** files the selected publications' files.
- *File papers automatically when attached* does it as you attach them.

## Finding lost files

- The **Missing Files** list shows publications whose files can't be found.
- **Library ▸ Orphaned Files…** lists files in your papers folder that no
  publication links to.
- **Library ▸ Match Files to Publications…** suggests a publication for each
  of a set of files, from the DOI inside them or their title, author and year.

## Skim notes

PDFs annotated in Skim show a note badge, and their notes appear in the
editor's *Skim Notes* section.
