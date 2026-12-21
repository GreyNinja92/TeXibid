# Exporting and Printing

## Export (⇧⌘E)

File ▸ Export… shows the formats grouped by what they're for:

- **BibTeX & LaTeX:** BibTeX, Minimal BibTeX (standard fields only), Amsrefs.
- **Other reference managers:** RIS (Zotero, Mendeley, EndNote), CSL-JSON
  (Zotero, Pandoc), Refer/EndNote, MODS XML.
- **Documents:** Word, Rich Text, HTML and plain text reference lists.
- **Feeds:** RSS.
- **Your templates.**

The right side previews the first few publications in the chosen format.
Choose *All* or *Selected* at the bottom, then **Export…**, or **Copy** for
text formats.

## Templates

Templates use BibDesk's syntax, for example:

```
<$publications><$fields.Title/> (<$fields.Year/>)
</$publications>
```

Make and edit them in Settings ▸ Templates, which previews the result with
sample publications. BibDesk's own templates folder is read too. Templates
appear in Export, in Edit ▸ Copy As, and in the editor's Preview tab.

## TeX preview

The editor's **TeX** tab typesets the selection with a BibTeX style, as it
would appear in your paper. It needs a TeX distribution such as MacTeX; set
its folder and the default style in Settings ▸ TeX.

## Printing

File ▸ Print… (⌘P) prints the library as a reference list; File ▸ Print
Selection… prints only the selected publications.
