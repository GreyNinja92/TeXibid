# Web and Search Groups

The **External** section of the sidebar holds sources outside your library.
Their publications aren't in your file until you import them.

## Web

Select **Web** to browse inside BibStudio. On a paper's page at a publisher,
arXiv, PubMed, DBLP and many other sites, click **Import from This Page** to
add it. If a site asks you to prove you're human, do that in the Web group
first; BibStudio then uses the same session.

## Search groups

A search group queries a catalogue and lists the results. Create one with
**+** beside External ▸ New Search Group, or Library ▸ New Search Group….

| Server | Search with |
|---|---|
| PubMed | words, or PubMed tags such as `knuth[au]` |
| arXiv | words, or arXiv fields such as `au:knuth` |
| Crossref, DBLP | words from the title and author names |
| Library of Congress, other SRU catalogues | words |
| Web of Science | words or tags such as `AU=Knuth AND PY=1984` (needs a key) |

Select results and click **Import into Library**, or choose Library ▸ Merge In
External Publications. Library ▸ Refresh All External Groups (⇧⌘R) runs
every search again.

### API keys

- **Web of Science** needs a Clarivate API key: Settings ▸ Search ▸ Web of
  Science. A free trial key allows 50 searches a day.
- **NASA ADS** pages import without a token through their DOI or arXiv link;
  with a free ADS token they import ADS's own records.

Keys are kept in your keychain, never in library files.

## Other external groups

- **External file group:** another `.bib` file or a URL to one, read-only.
- **Script group:** the BibTeX printed by a script or command of yours.
