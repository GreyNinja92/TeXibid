# Editing a Publication

Select one publication to edit it on the right.

## The header

The header shows the title, authors and venue, and:

- **The type menu** (such as *Article*) changes the publication type.
- **The cite key button** copies `\cite{key}`.
- **Open PDF**, **DOI** and web buttons, when the publication has them.
- **Missing fields:** a line naming any required field that's empty.

## Fields

Fields are grouped into **Publication**, **Identifiers & Links**, **Keywords &
Notes** and **Other Fields**. Click a section title to collapse it. Changes are
saved when you press Return or leave the field, and each one can be undone
with ⌘Z.

- **Required fields** for the type have a medium-weight name; empty ones show
  an orange dot.
- **Authors and editors** are shown as names. Type more names at the end
  ("A, B and C" adds three), click a name to edit how it's written, drag to
  reorder, or right-click ▸ Edit All as Text.
- **Checks:** problems show under a field, with **Fix** where the correction
  is clear. Covered: page ranges written with one hyphen, DOIs saved with a
  link prefix, years, web addresses, ISBN check digits, ISSN format and month
  names.
- **Add Field** (in Other Fields) adds any field; Rating, Read and Color fields
  get their own controls.
- **Accents and TeX:** a field containing TeX shows how it reads underneath
  (`G{\"o}del` → Gödel).
- **Macros:** a field that uses `@string` macros is marked ƒ and edited as a
  BibTeX expression, such as `jan # { 1}`. See [Macros](bibstudio-help:macros).

## Crossref

Set **Crossref** to a parent's cite key (a book or proceedings) and the
publication inherits the parent's empty fields; inherited values show in grey.
Typing into an inherited field asks whether to set it here or edit the parent.
Publication ▸ Select Parent Publication (⌥⌘P) jumps to the parent.

## Files

Attached files show as thumbnails. Click one to Quick Look it, double-click
to open it, and right-click for more. Drop files on the Files section, or click
**Attach File…**. See [PDFs and Files](bibstudio-help:files).

## The other tabs

- **BibTeX:** edit the raw BibTeX and press ⌘Return to apply.
- **File:** read the first linked PDF.
- **Preview:** a formatted reference, or one of your templates.
- **TeX:** the publication typeset with a BibTeX style (needs TeX installed).

## Several publications

With several selected, the right side offers actions for all of them: copy a
citation, generate cite keys, AutoFile, add to a group or delete. For field
changes across many publications, see [Find and Replace](bibstudio-help:find-replace).
