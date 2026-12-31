# Implementation status

Updated 2026-12-31. Version 1.0.0.

| Stage | State |
|---|---|
| 1. Convert: all formats, library, reports, command line, tests | Built |
| 2. Marks: highlights, underlines, circles, handwriting, command line, tests | Built |
| 3. Quote checking and better handwriting | Built |
| 4. Mac app | Built |
| 5. Icon and site | Built |

`Scripts/test.sh`: 243 checks, all passing.

## The app

- **Tried by hand on a demo library:** opening files from Finder, a broken file, converting, Stop, checking a typed draft, Show in Book, adding a mark, Kindle import, the menus and the Library settings page.
- **Bad files:** six damaged, empty or missing files each fail with a plain reason. Stopping, or losing the app halfway, leaves nothing half-written.
- **Privacy:** Word, web, EPUB, RTF and OpenDocument files with hidden outside links made no network request. A Word file could pull in another file from the Mac; fixed, with a test.
- **Not tried by hand:** dragging files in, the Finder service, export, VoiceOver, keyboard only.

## Evidence for Quote Check

- **600 passages from seven real books:** all 300 untouched ones were exact. Of 300 changed by a script, none with a visible changed word was called exact: 296 came back different and 1 not found. The other 3 were called exact because two had only lost a dash, and an ellipsis covered the third's missing word.
- **Speed:** those 600 took 0.3 seconds.
- **Limit:** a missing dash isn't reported. Digby compares words.

## Evidence for stage 1

- **Tests:** every test file is made on the spot in a temporary folder.
- **Every EPUB, MOBI, AZW3 and text file in a real library (306 files):** 304 converted in 72 seconds with six running at once, no crashes. The other 2 are empty files and were refused with that reason.
- **44 real PDFs** (born-digital, scanned, two-column): all convert. Two failed at first because every page was a scan with recognized text; fixed, and a test added.
- **Words kept, EPUB and MOBI:** 42 books, 5.3 million words, compared with a separate extraction (Calibre for MOBI). 794 words differ (0.015%), mostly capitals in chapter titles.
- **Words kept, PDF:** 7 books compared with pypdf. No missing words found; the differences were print-shop marks and words pypdf had run together.
- **Notes:** in one book whose notes restart in each chapter, 612 of 631 numbers linked, and the pairing of every list was checked. In three other books, nine links picked at random were read and all were right.
- **Speed on an M1 Max:** a 300-page text PDF takes about 8 seconds. A 110-page PDF with 90 pictures takes about 5 seconds, or 32 with words in pictures read. A 228-page scan takes about 2 and a half minutes.

## Evidence for stage 2

Three hand-made answer keys, 108 pages from real marked books. The first set was used to tune the code. The other two were labeled before the code was first run on them, then used while handwriting was improved.

| | Tuning, 45 pages | Second set, 24 pages | Third set, 39 pages |
|---|---|---|---|
| Highlighted passages, right page and color | 90 of 92 | 42 of 44 | 104 of 113 |
| Underlined passages | 41 of 45 | 13 of 13 | 25 of 29 |
| Circled passages | 11 of 13 | 2 of 2 | 8 of 8 |
| Handwritten notes and symbols with a picture of their own | 45 of 47 | 26 of 29 | 67 of 74 |
| Sharing a picture with a neighbor | 1 | 3 | 7 |
| Missed | 1 | 0 | 0 |

- **On the third set's first run,** before any fixes, highlights were 104 of 113, underlines 23 of 29, and notes with their own picture 59 of 74. That is the fairest guess for a new book.
- **Targets:** highlights (95%) and underlines (90%) are met on the second set but not on the third. Handwriting is close: every note is saved except one star drawn over a circle, and its page isn't flagged.
- **Extra words:** about 8% of the words reported as highlighted on the second and third sets weren't in the key, mostly footnote numbers and words at the edge of a highlight.
- **Thirteen whole marked files** ran without a crash. Their totals weren't checked mark by mark.
- **Converting again** keeps corrected readings, edited files and `notes.md`. Tested automatically.
- **Speed on an M1 Max:** 171 flattened pages with a clean copy, about 50 seconds. A 147-page file with separate marks, 23 seconds. 150 flattened pages with no clean copy, about 4 minutes; 193 of them, nine and a half minutes, before a small speed-up that wasn't timed on the whole file.

## Known limits of marks

- Without a clean copy, underlines and circles are less reliable, handwriting can get mixed into the converted text, and printed drawings or table lines may be listed as marks.
- Rough readings of handwriting are often wrong. The picture is the record.
- Neighboring notes can share one picture, and mostly do when they run side by side or are joined by a long arrow.
- Gray highlighter is only found with a clean copy.
- If a file shows each page twice, side by side, only the left copy is read. The report says so.

## Known limits

- Tables in PDFs come out as text, not rows and columns. The report lists the pages where it sees one.
- Notes on scanned pages aren't linked. The numbers are kept and reported.
- Chapter lists for scans and for PDFs without a contents list can be uneven, with too many or too few chapters.
- Wide-spaced headings in some scans keep the gaps between letters.
- MOBI contents come from the book's contents page or its headings, not Amazon's internal index.
- AZW3 was tried on the four files available. `.doc` and `.odt` were tried only on small files made by macOS.
- Two copies of the tool writing to one library at the same time could leave a book out of INDEX.md until the next conversion.
