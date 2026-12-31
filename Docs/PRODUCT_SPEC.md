# Digby Book Converter: product spec

Status: **approved 2026-12-26, with the recommended choice for every decision. All five stages are built;** see [IMPLEMENTATION_STATUS](IMPLEMENTATION_STATUS.md).

**Tagline:** Your books, ready to work with.
**One job:** turn books and documents, with the marks you made in them, into a tidy folder that any AI tool can read and quote accurately.
Free, MIT, macOS 14+, Apple silicon. Bundle id `app.digbybooks.converter`. Nothing leaves the Mac.

## Who it's for
Writers and researchers with a shelf of ebooks, PDFs and annotated reading who want to find, quote and write from it.
They shouldn't need to know what Markdown is.

## What it does, and what it leaves alone
| Job | In the app? | Why |
|---|---|---|
| Convert books and documents | Yes | The core job |
| Collect highlights, underlines and handwriting | Yes | They show what the reader thought mattered |
| Check quotes in a draft | Yes | Needs no AI, and catches misquotes before publishing |
| Summarise books, write articles | No | An AI tool pointed at the folder already does this. Building it in would add accounts, costs and uploads |

## The flow
1. **Drop** books, documents or folders. The first time, choose where the library lives.
2. **Look.** Each file gets a card: title, author, format, length, and anything to know first ("This PDF is scanned, so its words will be read from pictures").
3. **Convert.** Progress for each book. One failure never stops the rest.
4. **Check.** A plain report for each book, for example: "8 chapters, 91 pictures, 283 references. 3 things to check." Each item opens the original beside the result.
5. **Use it.** Show in Finder, or copy a ready-made prompt that tells an AI tool how to use the library.

## Screens
- **Add:** drop zone and file cards.
- **Library:** every book, with its report, its marks and search across all books.
- **Marks:** one book's marks by page, filtered by type or color, with the page picture alongside.
- **Quote Check:** paste or open a draft and see a result for each quote.
- **Settings:** library location, picture quality, what each highlight color means.

## Formats in 1.0
| Type | How it's read | What the user is told |
|---|---|---|
| EPUB | Own reader: unzip, then the book's own contents list | Best results |
| Word (.docx) | Own reader: headings, footnotes, pictures | Best results. No fixed page numbers |
| MOBI, AZW3 | Our own reader (changed in stage 1: no outside code needed) | Very good, if not copy-protected |
| PDF with real text | PDFKit, using type size and position to find headings, notes and references | Usually good. Complex layouts need checking |
| Scanned PDF, pictures of pages | Apple's on-device text recognition | Expect small mistakes. Every page is marked as machine-read |
| TXT, Markdown, HTML, RTF, DOC, ODT | Built into macOS | Good, with simple formatting |
| Copy-protected books, Kindle KFX | Not opened | Says why, and suggests the publisher's file or your own manuscript |

Magazines and brochures are PDFs. Articles that jump between pages may come out in the wrong order; the report says so.

## The library folder
```text
Library/
  INDEX.md                every book, plus rules for AI tools
  Book Title/
    book.md               title, author, source file, chapters, conversion notes
    chapters/01-….md      one file per chapter, with page markers and footnotes
    images/
    my-marks.md           your highlights, underlines and handwriting, by page
    handwriting/          a picture of each handwritten note
    notes.md              yours, or your AI tool's. Never touched by the app
```
- Page markers look like `<!-- p. 68 -->`, using the page number printed in the book.
- Text read from a picture is always labelled as machine-read and sits beside the picture.
- **Converting again never overwrites `notes.md` or any file the app didn't create.** If a file the app made was edited since, the app asks first and keeps a copy.
- Originals are never moved or changed.

## Marks
### How they're found
1. **Marks stored separately** (such as the Boox `-scribble` PDFs, and standard PDF highlights): compare the page with and without its marks. No clean copy needed.
2. **Marks flattened into the page picture:** the app asks for a clean copy of the same book, matches each page, lines the two up, and finds what was added. The quoted words come from the clean copy's text.
3. **Flattened with no clean copy:** still works, with words read from the picture and labelled that way.

### What's collected
- Highlights, with color: yellow, red, orange, green, blue, purple and grey.
- Underlines: straight, wavy and hand-drawn.
- Handwriting and symbols such as stars, saved as a picture with the nearest passage. A note that wraps around a corner stays one note.
- Colored handwriting, and notes squeezed beside the text.

### Handwriting
On-device recognition gives a rough reading, always labelled as rough. In the trial it was often wrong on cursive.
The pictures are saved so the reader, or an AI tool they choose, can transcribe them. The app itself sends nothing.
Corrections typed in the app are kept when a book is converted again.

## Quote Check
Paste a draft or open a Word, Markdown or text file. Each quote of four words or more gets one result:
- **Exact:** found word for word, with book, chapter and page.
- **Slightly different:** the closest passage, with the differences marked.
- **Not found:** not in the library. It may still be real, from a source that isn't there.
- **Exact, but read from a picture:** compare with the picture before publishing.

Curly quotes, line breaks and hyphenation are ignored. An ellipsis or [bracketed change] is shown, not counted as an error.
Digby checks the words, not whether the claim is true, and says so on the screen.

## Building blocks and licences
| Part | Used for | Licence |
|---|---|---|
| PDFKit, Vision (macOS) | PDFs, page pictures, text recognition | Built in |

Pandoc and Calibre were used in the trial but are not needed: both are GPL and large.

## Package
`apps/book-converter`: `DigbyDesign` (copied, new accent), `DigbyBookCore` (read, convert, marks, quotes, report), `DigbyBookApp`,
`digby-book` CLI (`convert`, `marks`, `check`), `digby-book-tests`. Offscreen render mode with mock data.

## What the trials showed
Trial scripts, not app code. They show the approach works on a few files, not on every book.
- A 110-page designed PDF: 2,225 of 2,227 text lines matched exactly on the first pass; the other two were a bug, since fixed. All 283 references were rebuilt.
- 91 pictures in that PDF held important text, including quotes, that text-only conversion would drop.
- 171 flattened, marked-up pages: all matched to the clean book in about 30 seconds.
- Missed there: grey highlights, wavy underlines, colored pen and notes close to the text. Corner notes were split.
- 30 pages with marks stored separately: highlights worked well, hand-drawn underlines were patchy.

## Ready to release when
Checked against pages marked up by hand as the answer key, from at least three marked books and ten books overall:
1. No paragraph is lost without a warning in the report.
2. At least 95% of highlighted passages found, with the right page and color; at least 90% of underlines.
3. Every handwritten note is saved as a picture, or the page is flagged.
4. Quote Check never calls a changed quote exact.
5. A 300-page text PDF converts in under a minute on an M1. **Measured on an M1 Max: about 8 seconds for text. Reading words inside pictures or scanned pages takes longer, roughly 0.3 to 0.6 seconds each.**
6. Converting again leaves user files untouched.

## Build order
Each stage is usable by itself and gets a review before the next.
1. **Convert:** all formats, the library folder and the reports, from the command line, with tests.
2. **Marks:** both kinds of marked PDF, with the gaps above fixed.
3. **Quote Check.**
4. **The Mac app:** screens, icon options, render checks.
5. **Website and release:** only after approval.

## Other tools
From web searches, not hands-on tests:
- **Bookdrop:** its release notes list Markdown output and batch conversion, and say it opens Kindle formats. Check its licence and behaviour hands-on before building.
- **PDF Highlights Exporter** (paid): highlights and comments to Markdown, but not underlined text or drawings.
- **Highlights** (Mac, iPad): highlights and notes to Markdown. No sign it reads Boox handwriting.
- **Obsidian plugins for Boox:** import Boox exports into Obsidian.

None that turned up combines chapters with page references, marks matched to a clean copy, and quote checking.

## Honest limits
- Copy-protected books can't be converted.
- Books without fixed pages can only be cited by chapter.
- Tables, equations and unusual layouts may need fixing by hand; the report flags them.
- Cursive handwriting won't be read reliably on the Mac alone.
- Converting a book doesn't give anyone the right to republish it.

## Not in 1.0
AI built into the app, article writing, cloud sync, direct connection to an e-reader, editing books, making EPUBs, Kindle KFX.

## Decisions (all approved as recommended, 2026-12-26)
1. **Name.** Recommended: *Digby Book Converter*, because it's plain and searchable. Alternative: *Digby Book Library*, which covers marks and quotes better but sounds like a reading app.
2. **Handwriting.** Recommended: the app saves pictures and a rough reading, and your AI tool transcribes them. Alternative: AI reading inside the app, which is more convenient but needs a paid key and sends pictures off the Mac.
3. **Highlight colors.** Do yellow, red, green and grey mean different things to you? If so, the app can label them.
4. **First version.** Recommended: all three jobs. Alternative: conversion only, which is ready sooner but leaves out what other tools lack.
