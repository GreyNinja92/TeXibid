# Cite Keys

Every publication has a cite key, such as `Knuth:1984`, that you use in
`\cite{…}`.

## Generating keys

- **Publication ▸ Generate Cite Key** (⌘K) makes keys for the selected
  publications from the format in Settings ▸ Cite Keys.
- New and imported publications get a key automatically.
- With *Generate the key automatically when enough fields are filled in*, a
  generated key follows the author and year as you type them. Keys you typed
  yourself are never changed.

A warning sign beside a cite key means another publication uses the same key.
Library ▸ Select Duplicates finds them all.

## The format

The format uses the same specifiers as BibDesk. Choose a preset from the menu
beside the format, or write your own; the example underneath updates as you
type.

| Specifier | Gives |
|---|---|
| `%a1` | the first author's last name (`%a2` the first two…) |
| `%A1` | the same, with initials |
| `%t15` / `%T3` | title: the first 15 characters / the first 3 words |
| `%y` / `%Y` | year, two digits / four digits |
| `%m` | month |
| `%k` | keywords |
| `%f{Journal}` | any field |
| `%w{Field}` / `%c{Field}` | words of a field / its acronym |
| `%u2` / `%U2` / `%n2` | a unique suffix (a, b…; A, B…; 1, 2…) |
| `%r` / `%R` / `%d` | random letters or digits |

`%a1:%Y%u2` gives `Godel:1931aa`; `%a1%Y%T[3]1` gives Google Scholar-style keys.
