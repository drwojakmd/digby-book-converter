# Digby Book Converter

Your books, ready for any AI tool. Free, open source, and everything happens on your Mac.

It turns EPUB, Word, MOBI, AZW3, PDF, web pages, RTF, OpenDocument, Markdown and text files into a tidy folder: one plain Markdown file per chapter, the pictures, and an index that tells an AI tool where to look and how to quote.

It also collects the highlights, underlines and handwriting from a marked-up PDF, imports Kindle highlights, and checks the quotes in a draft against your books, word for word.

Free and open source (MIT). For macOS 14 or later on Apple silicon. Get it from the [Releases page](https://github.com/drwojakmd/digby-book-converter/releases).

## The app

- **Add Books:** drop in files or folders. Each book gets a short report on what to check before you quote from it.
- **Library:** search every book and note, or open one to read it beside its original page.
- **All Marks:** highlights and notes from all your books, by color or word. Name your colors in Settings, and Digby tells AI tools what they mean.
- **Quote Check:** paste a draft and see which quotes are exact, which differ and where, and which aren't in your library.

If Digby gets a mark wrong or misses one, fix it. Your fix is kept if you collect the marks again.

In Finder, right-click a file and choose Services > Convert with Digby. To bring in Kindle highlights, choose File > Import Kindle Highlights and pick `My Clippings.txt` from the Kindle.

## The command line

```
digby-book convert <files or folders> --library <folder>
```

- `--skip-picture-text` doesn't read words inside pictures. Much faster for illustrated books.
- `--json` prints the reports for other programs.

### Collect your marks

```
digby-book marks <marked.pdf> --library <folder> [--clean <original.pdf>]
```

- Marks saved as separate objects (Boox `-scribble` files, highlights made in Preview and similar): no clean copy needed.
- Marks baked into the page picture: add `--clean` with an unmarked copy of the same book. Your quotes then come from the book's real text, and the results are better.
- Without a clean copy it still works, but the words are read by machine and labeled that way.

## What you get

```
Library/
  INDEX.md            every book, and rules for AI tools
  Book Title/
    book.md           chapters, pages, and what to check before quoting
    chapters/01-….md  text with page marks and footnotes
    images/
    my-marks.md       your highlights, underlines, circles and notes, by page
    handwriting/      a picture of each handwritten note
    notes.md          yours, if you make one. Digby never touches it
```

## What it does carefully

- **Notes stay with their text.** If Digby can't be sure which note a number belongs to, it leaves the number and tells you.
- **Machine-read words are marked,** because scans and pictures can be misread.
- **Handwriting is kept as a picture.** The Mac's reading of it is always called a rough reading. Correct one by changing its line to “Reading: …” and Digby keeps it.
- **Your files are safe.** Originals are only read. If you edited a converted file, converting again keeps your version beside the new one.

## What it can't do

- Open copy-protected books, or Kindle KFX files.
- Rebuild tables in PDFs. Their words are kept, but not the rows and columns. The report lists the pages where it sees one.
- Read handwriting reliably. Look at the picture, or let an AI tool that reads pictures transcribe it.
- Promise a perfect chapter list for scans, where heading sizes are guesses.

## Build and test

Needs macOS 14 or later on Apple silicon, and Apple's Command Line Tools.

```
Scripts/test.sh          # every test
Scripts/build_app.sh     # tests, then build/Digby Book Converter.app
```

MIT license. © 2026 Digby
