# Searching

Type in the search field at the top right (⌘F) to filter the publication list.
The search covers every field and is not fussy about accents: `godel` finds
Gödel and `G{\"o}del`.

| Type | Finds |
|---|---|
| `knuth 1984` | publications containing both words |
| `"literate programming"` | the exact phrase |
| `author:knuth` | Knuth in the author field |
| `year:1984` | publications from 1984 |
| `-draft` | publications *without* "draft" |
| `k:transformers` | the keyword transformers |

Field names can be shortened: `a:` or `au:` author, `t:` or `ti:` title,
`y:` year, `j:` journal, `k:` or `kw:` keywords, `key:` cite key, `type:`
publication type. Any other field works by its name, such as `publisher:acm`.

The search applies to whatever is selected in the sidebar, so you can search
within a group.

## Searching inside PDFs

Edit ▸ Search Linked Files… (⇧⌥⌘F) searches the text of the PDFs attached to
your publications.
