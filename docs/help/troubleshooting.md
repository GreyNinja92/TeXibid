# Troubleshooting

### Accented letters look wrong

The file was probably saved in an older encoding. Choose Library ▸ Reopen
Using Encoding and try *Western (Mac OS Roman)* or *Western (Windows Latin 1)*.
Then set Library ▸ Text Encoding to UTF-8 to save it in the modern encoding.

### "BibStudio can't be opened"

Release builds aren't notarized yet. Right-click BibStudio in Applications,
choose **Open**, then **Open** again. This is only needed once per version.

### The TeX tab says TeX wasn't found

The TeX preview needs a TeX distribution such as MacTeX. If it's installed
somewhere unusual, set the folder that holds `pdflatex` and `bibtex` in
Settings ▸ TeX.

### A site won't import, or asks if I'm human

Open the page in the **Web** group and complete the site's check there;
BibStudio uses that session afterwards. Some sites only offer citations to
signed-in users: sign in within the Web group.

### Web of Science search fails

Check the key with Settings ▸ Search ▸ Web of Science ▸ **Test Key**. Trial
keys allow 50 searches a day.

### Part of my file disappeared

It hasn't: text BibStudio can't read is kept as it was. Library ▸ Parse
Errors… shows it; fix it there.

### Something else

Report a problem with Help ▸ Report an Issue…. Mention your macOS version
and, if you can, include a small `.bib` file that shows it.
