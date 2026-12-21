# Script hooks

Settings ▸ Script Hooks runs a script of yours when something happens to a
library, like BibDesk's script hooks. A hook can be any executable (shell,
Python…), an AppleScript (`.scpt`, `.applescript`) or JavaScript for
Automation (`.js`).

## Events

Change Field · Add File or URL · Remove File or URL · Will Auto File ·
Did Auto File · Will Generate Cite Key · Did Generate Cite Key ·
Import Publications · Will Delete Publications · Open Document · Save Document

## What the script gets

A hook gets the event in its environment and the publications' BibTeX on
standard input:

| Variable | Contents |
|---|---|
| `BIBSTUDIO_EVENT` | Event name, also passed as the first argument |
| `BIBSTUDIO_DOCUMENT` | Path of the .bib file (the script also runs in its folder) |
| `BIBSTUDIO_CITE_KEYS` | Cite keys, one per line |
| `BIBSTUDIO_FIELD` | The changed field (Change Field) |
| `BIBSTUDIO_OLD_VALUES`, `BIBSTUDIO_NEW_VALUES` | Old and new values, file paths or URLs, one per line |

If the script prints BibTeX, publications with the same cite key get the fields
it prints (an empty field removes one; others are kept; the entry type it
prints is ignored). That replaces BibDesk's AppleScript access to the
publications. "Will" hooks for Auto File and Generate Cite Key run before the
action and BibStudio waits for them; the others run in the background. Will
Delete Publications isn't waited for: it gets the publications' BibTeX instead.
Save Document runs after every write to disk, autosaves included. A hook is
stopped after 30 seconds; a failing hook shows its error output.

## Example

A Change Field hook that adds a note to publications whose title changed:

```sh
#!/bin/sh
[ "$BIBSTUDIO_FIELD" = "Title" ] || exit 0
echo "$BIBSTUDIO_CITE_KEYS" | while read key; do
  [ -n "$key" ] && printf '@misc{%s, note = {Title edited %s}}\n' "$key" "$(date +%F)"
done
```
