# Libraries and Saving

A library is one `.bib` file. Open as many as you like; each has its own window.

## Opening and creating

- **File ▸ Open** opens a `.bib` file. BibStudio also reads `.ris` and other
  reference files; File ▸ Open Using Filter… runs a command (such as a
  converter) on a file first.
- **File ▸ New** creates an empty library. It's saved in the encoding chosen in
  Settings ▸ Saving.
- Drop a `.bib` or `.ris` file on a library window to add its publications.

## How BibStudio saves

Publications you haven't edited are written back exactly as they were read,
byte for byte, so a save only changes what you changed and Git diffs stay
meaningful. Text that BibStudio can't read is kept too; see
[Cleaning Up a Library](bibstudio-help:cleanup).

Edited publications are written in the style set in Settings ▸ Saving: field
name case, aligned `=` signs, Date-Added and Date-Modified, and optionally
TeX for accented letters.

## Text encodings

Libraries are normally UTF-8. A file saved by BibDesk in another encoding
names it in its header and opens correctly.

- **Library ▸ Text Encoding** changes the encoding the file is saved in.
  Characters that encoding can't hold are written as TeX (ö → `{\"o}`).
- **Library ▸ Reopen Using Encoding** reads the file again in another
  encoding. Use it when accented letters look wrong.

## Document info and macros

- **Library ▸ Document Info…** stores notes about the library itself, such as
  a project name, in the file.
- **Library ▸ Macros & Preamble…** edits `@string` macros and the `@preamble`.
  See [Macros](bibstudio-help:macros).
