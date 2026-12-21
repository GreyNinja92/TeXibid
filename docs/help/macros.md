# Macros

BibTeX macros (`@string`) are abbreviations, such as `jan` for January or `TOMS`
for a journal name, used in field values without braces.

## A library's macros

Library ▸ Macros & Preamble… lists the library's `@string` definitions and its
`@preamble`. In the editor a field that uses macros is marked ƒ and edited as a
BibTeX expression, for example:

```
TOMS # " (special issue)"
```

## Global macros

Settings ▸ Macros holds macros every library can use, without its own
`@string`:

- **Global Macros:** definitions typed in the table.
- **Macro Files:** `.bib` files (their `@string` definitions) and `.bst` styles
  (their `MACRO` definitions), read in order.

A library's own definitions take precedence over global ones.
