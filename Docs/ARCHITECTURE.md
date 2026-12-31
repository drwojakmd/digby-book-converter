# How it's built

SwiftPM and Apple's Command Line Tools only. Nothing is downloaded, and everything it uses is part of macOS: PDFKit, Vision, SwiftUI.

| Part | Job |
|---|---|
| `DigbyBookCore` | All the work: reading, marks, library, search, quote checking. No screens |
| `DigbyDesign` | Colors, type, controls and the lamp-lit book |
| `DigbyBookApp` | The Mac app |
| `digby-book` | The command line |
| `digby-book-tests` | Every test, as a plain program |

## From a file to a folder

1. A reader for each format (`PDF`, `EPUB`, `MOBI`, `DOCX`, `HTML`, `Plain`) produces a `Draft`: paragraphs, headings, notes, pictures and page marks.
2. `Assemble` splits it into chapters and places the notes.
3. `Library` writes the Markdown, a report and `INDEX.md`, under a lock so two copies can't write at once. Edited files are kept.

## Marks

`MarkReader` reads marks stored in the PDF, or compares a flattened page with a clean copy. What it finds is saved in `.marks.json` and never changed by hand. The reader's own fixes are saved apart, in `.mark-edits.json`, and applied whenever `my-marks.md` is written. That's why collecting again can't lose them.

## Quote Check

`QuoteChecker` finds the quotes in a draft, looks up likely passages by word order, and compares them word by word. Curly quotes, dashes and ligatures don't count as differences. Changed, missing or added words always do.

## Safety

- The app does each conversion in a separate copy of itself (`Worker`). A damaged file can stop that copy but not the app, and Stop ends it. Once saving has begun it's allowed to finish.
- Nothing here opens a network connection. Outside links inside Word files are never followed, including links to other files on the Mac.
- Original files are only read.
