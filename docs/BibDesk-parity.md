# BibDesk feature parity

BibStudio was built from a pass over BibDesk's source code (trunk r30906): every
menu and contextual-menu item, sheet and preference pane. This page lists each
BibDesk feature and what BibStudio does instead.

✅ ported · 🔁 ported in a modernized form · ➕ new in BibStudio · ✗ not ported

| Area | BibDesk feature | BibStudio |
|---|---|---|
| **Files** | Read/write .bib, lossless round-trip | ✅ (stricter: untouched entries byte-identical) |
| | `@string` macros, `@preamble`, `@comment` | ✅ Macros & Preamble editor |
| | Document info (`@bibdesk_info`) | ✅ |
| | Parse error window with fixing | ✅ |
| | Temporary cite keys | 🔁 empty keys are generated |
| | String encodings other than UTF-8 | ✅ a library is read in its encoding (Unicode byte-order mark, UTF-8, the encoding BibDesk's header names, then the one set in Settings ▸ Saving) and saved back in it; characters it can't hold are written as TeX, others stop the save with an explanation. Library ▸ Text Encoding changes it, Library ▸ Reopen Using Encoding fixes a wrong guess, and the status bar shows it when it isn't UTF-8. Shortcuts and Quick Look use it too |
| **Entries** | Types & required/optional fields (TypeInfo.plist) | ✅ BibDesk's table + biblatex types |
| | Crossref inheritance, select parent, new with crossref, sort for crossrefs, duplicate title→booktitle | ✅ |
| | Person, rating, boolean, tri-state, color, citation, URL/local-file field kinds | ✅ configurable in Settings ▸ Fields |
| | Date-Added / Date-Modified | ✅ |
| | Add / remove / rename fields across selection | ✅ |
| | Database find & replace: contains / starts with / ends with / whole field / regex; replace, prepend prefix, append suffix, overwrite-or-add | ✅ |
| | Field value completion | ✅ |
| | Edit field as raw BibTeX | ✅ BibTeX tab |
| | Merge duplicates / paste and merge | ✅ |
| **Cite keys** | Format language (`%a %A %p %P %t %T %y %Y %m %k %f %w %c %s %i %r %R %d %u %U %n`) and presets | ✅ |
| | Autogenerate the key when enough fields are supplied | ✅ generated keys follow edits; hand-written keys are never changed |
| **Citing** | Drag/copy `\cite{…}`, TeX `{}` / ConTeXt `[]` / Typst `@`, single or separate commands, prepend `~` | ✅ Settings ▸ Cite Keys ▸ Copy & Drag |
| **Groups** | Static groups | ✅ (drag rows onto a group) |
| | Show items in all / any of several selected groups | ✅ ⌘-click groups; Any/All switch above the list (also View Options) |
| | Smart groups (all condition types: string, date, attachment, boolean, rating, any field) | ✅ reads/writes BibDesk's format |
| | Field ("category") groups on any field | ✅ |
| | Last import group | ✅ |
| | External file (URL) groups | ✅ |
| | Script groups | ✅ (shell scripts; AppleScript type ✗) |
| | Search groups: PubMed/Entrez, DBLP, Z39.50, ISI | 🔁 PubMed, DBLP, arXiv, Crossref, SRU (the HTTP form of Z39.50, e.g. Library of Congress), and Web of Science (ISI) through Clarivate's Starter API with your own key (Settings ▸ Search, stored in the keychain; free trial keys allow 50 searches a day). BibDesk's ISI server used Clarivate's old web service, which no longer exists; results keep BibDesk's `Wok-Uid` and `Times-Cited` fields |
| | Web groups (built-in browser) | ✅ with "Import from This Page", bookmarks (☆) and history |
| | Search bookmarks, recent searches | ✅ search group bookmarks shared by all libraries (Bookmarks menu in the search group sheet, New Search Group from Bookmark); recent searches in the search field |
| | Shared groups (Bonjour sharing) | ✗ obsolete; use iCloud Drive / Git |
| **Import** | BibTeX, RIS, MEDLINE, PubMed XML, Refer/EndNote, Web of Science, MODS, Dublin Core, MARC | ✅ using BibDesk's field-mapping tables |
| | Site-specific web parsers (ACM, IEEE, Springer, JSTOR, SIAM, Google Scholar…) | ✅ per-site rules go to each site's exact source: its BibTeX export (DBLP, ACL Anthology, NeurIPS, HAL, INSPIRE, zbMATH, Google Scholar), its API (arXiv, PubMed, OpenReview, Semantic Scholar) or the DOI its addresses carry (ACM, Springer, Wiley, Taylor & Francis, SIAM, Nature, JSTOR, IEEE, ScienceDirect, bioRxiv, Zenodo, SSRN, and any address containing a DOI). NASA ADS through its own BibTeX with an optional ADS token (Settings ▸ Search), otherwise the DOI or arXiv record ADS links to; MathSciNet through its BibTeX export (needs a subscription, or open the page in the Web group); ResearchGate, which refuses automated requests, by the title in its address. Then page metadata, a BibTeX link on the page, a DOI in it, and last an exact, unambiguous title match in Crossref. Used for dropped links, Web Page… import and the Web group |
| | DOI / arXiv lookup | ✅ |
| | Text import window (select text → field) | ✅ |
| | — | ➕ CSL-JSON import/export, Crossref search, PDF DOI detection |
| **Export** | BibTeX (all / selection, with macros and crossref parents), minimal BibTeX, RIS, MODS | ✅ |
| | Word (.doc) and RTFD | ✅ from the RTF export, as BibDesk's doc/RTFD templates; also Word (.docx) |
| | Templates (HTML, RSS, RTF, text) with BibDesk syntax | ✅ BibDesk's own templates bundled; user templates from `~/Library/Application Support/BibStudio/Templates` or BibDesk's folder |
| | Copy As (cite, BibTeX, minimal, RIS, rich text, PDF, LaTeX, amsrefs, URL) and Copy Using Template | ✅ |
| | Share Selection | 🔁 macOS share sheet (BibTeX) |
| | Template documents (New/Open Template), template registry | 🔁 Settings ▸ Templates: list, new from BibDesk's templates (HTML, text, RTF) or Markdown, edit with a live preview on sample publications, Open in Editor, Move to Trash |
| | Custom citations drawer | ✅ Custom Citations panel (toolbar): drag \citet, \citep… with the selection, or click to copy; editable list |
| | Print / Print selection | ✅ |
| **Files** | Linked files (`Bdsk-File-N`), linked URLs (`Bdsk-Url-N`) | ✅ |
| | AutoFile (papers folder, format presets, file on attach) | ✅ |
| | Convert Local-Url/Url fields | ✅ |
| | Download URLs | ✅ |
| | Orphaned files (show, attach, new publication, move to Trash) | ✅ |
| | Match files to publications | 🔁 Library ▸ Match Files to Publications… or Orphaned Files ▸ Match…: suggests a publication per file from a DOI or arXiv id in it, else title words, first author and year (no SearchKit index); you check which to link |
| | Move deleted publications' files to the Trash | ✅ offered in the delete dialog |
| | Automatically download remote URLs when importing | ✅ Settings ▸ General |
| | Skim notes | ✅ shows text notes and a notes badge |
| | Quick Look of linked files | ✅ |
| | File content search (SearchKit) | 🔁 PDFKit search across linked PDFs (Edit ▸ Search Linked Files…) |
| **Preview** | TeX preview with .bst style | ✅ |
| | Preview display templates | ✅ Preview tab ▸ Style: the built-in card or any of your templates |
| | Formatted (template) preview, PDF preview | ✅ |
| **Integration** | Send to LyX | ✅ |
| | Spotlight importer (`.bdskcache`) | 🔁 Core Spotlight: every publication is a Spotlight item that opens and selects it |
| | Quick Look plugin for .bib files | 🔁 Quick Look preview extension (`BibStudioQuickLook.appex`) |
| | AppleScript dictionary | 🔁 App Intents: Add Reference, Search Bibliography, Get BibTeX (Shortcuts, Spotlight, Siri) |
| | Text import window | ➕ also on-device free-text parsing with Apple Intelligence (Foundation Models) |
| | Script hooks (run scripts on events) | 🔁 Settings ▸ Script Hooks: any script (shell, Python, AppleScript, JXA) for Change Field, Add/Remove File or URL, Will/Did Auto File, Will/Did Generate Cite Key, Import Publications, Will Delete Publications, Open Document, Save Document. See [script hooks](script-hooks.md). Close Editor Window and Revert Document ✗ |
| **Preferences** | Author name display (Last, F. / Last, First / First Last) | ✅ Settings ▸ General |
| | Fonts, group highlights, path display styles | ✅ Settings ▸ General: font family and size for the list and the editor, dot on groups holding the selection, linked file paths relative / full / name only |
| | Saving: annote/abstract last, normalized author names, template header | ✅ Settings ▸ Saving (these rewrite every publication they apply to on the next save). Backups → macOS Versions |
| | Global macro definitions / macro files / macros from .bst | ✅ Settings ▸ Macros; the Macros & Preamble sheet lists them and flags undefined macros |
| | Character-conversion table editor | ✅ Settings ▸ TeX ▸ Character Conversions, used before the built-in table both ways |
| | Warn before removing from group / editing inherited fields | ✅ with "Don't ask again"; inherited fields offer Edit Parent Instead |
| | Open Using Filter (shell filter on open) | ✅ File ▸ Open Using Filter…: the file goes to a shell command on stdin; its output (BibTeX or any import format) opens as a new library; recent commands remembered |
| | Services menu (Complete Cite Key, Complete Citation, Complete Text / Rich Text Bibliography, Show Reference With Cite Key, Add to Bibliography, New Document With Selection, Open URL in Web Group) | ✅ under BibStudio in every app's Services menu; selections match titles, or `author=knuth & year=1984`, in the open libraries. ⇧⌘K completes a cite key and ⇧⌘J a citation, as in BibDesk (with BibDesk also installed, macOS gives the shortcut to one of them); change them in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services |
| | Input manager cite-key completion | ✗ input managers no longer exist on macOS |
| | Sparkle updates, Touch Bar | ✗ |

## Not ported

- **Bonjour group sharing:** obsolete; share the `.bib` file through iCloud Drive or Git.
- **Input-manager cite-key completion:** macOS no longer supports input managers.
  The Services menu's Complete Cite Key (⇧⌘K) does the same job.
- **Sparkle updates and the Touch Bar.**
- **AppleScript dictionary:** replaced by Shortcuts actions and script hooks.
  Script groups can't be AppleScripts yet.
- **Close Editor Window and Revert Document hooks:** BibStudio edits in the main window.
