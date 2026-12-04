# `(scm odf reader)`

OpenDocument reading — text, sheets, slides, properties (ODT/ODS/ODP)

## Overview

`(scm odf reader)` reads the text and the properties of OpenDocument files:
text documents (`.odt`, `.ott`), spreadsheets (`.ods`), presentations
(`.odp`) and drawings (`.odg`), zipped or as one flat XML file (`.fodt`,
`.fods`, `.fodp`). A text document gives its paragraphs and headings, a
spreadsheet its sheets as rows of cell texts (as displayed), a presentation
its pages with title, paragraphs and speaker notes. Formatting, pictures,
charts, deleted text from tracked changes and generated indexes are not
read; a password-protected document raises an error.
`(scm odf writer)` and `(scm odf spreadsheet)` write documents.

## Common uses

```scheme
(import (scm odf reader))

(define d (read-odf "Bericht.odt"))
(odf-kind d)                   ; text, spreadsheet, presentation or drawing
(odf-headings d)               ; ((1 . "Einleitung") (2 . "Ziele"))
(odf-text d)                   ; all text, for indexing
(read-odf-meta "Bericht.odt")  ; ((title . "Jahresbericht") (creator . "Anna Muster") ...)

(for-each (lambda (s)
            (display (odf-sheet-name s)) (newline)
            (for-each (lambda (row) (write row) (newline))
                      (odf-sheet-rows s)))
          (odf-sheets (read-odf "Zahlen.ods")))
```


## Exports

### `odf-document?`

*(no documentation)*

### `odf-headings`

```
Syntax: (odf-headings document)
Library: (scm odf reader)
Description: Returns the headings of a text document in order as
  (level . text) pairs.
Example:
  (odf-headings d) => ((1 . "Einleitung") (2 . "Ziele"))
```

### `odf-kind`

```
Syntax: (odf-kind document)
Library: (scm odf reader)
Description: Returns what the document is: text, spreadsheet,
  presentation, drawing or other.
Example:
  (odf-kind (read-odf "Zahlen.ods")) => spreadsheet
```

### `odf-meta`

```
Syntax: (odf-meta document)
Library: (scm odf reader)
Description: Returns the document properties as an alist (see
  read-odf-meta for the keys).
Example:
  (assq 'title (odf-meta d)) => (title . "Jahresbericht")
```

### `odf-mimetype`

```
Syntax: (odf-mimetype document)
Library: (scm odf reader)
Description: Returns the media type the document declares, or #f.
Example:
  (odf-mimetype d) => "application/vnd.oasis.opendocument.text"
```

### `odf-page-name`

```
Syntax: (odf-page-name page)
Library: (scm odf reader)
Description: Returns the name of a page from odf-pages ("page1" if
  the author gave none).
Example:
  (odf-page-name p) => "page1"
```

### `odf-page-notes`

```
Syntax: (odf-page-notes page)
Library: (scm odf reader)
Description: Returns the speaker notes of the page, "" if none.
Example:
  (odf-page-notes p) => "Zahlen aus dem Bericht"
```

### `odf-page-paragraphs`

```
Syntax: (odf-page-paragraphs page)
Library: (scm odf reader)
Description: Returns the paragraphs of all shapes and tables on the
  page, the title included, in document order.
Example:
  (odf-page-paragraphs p) => ("Agenda" "Rückblick" "Ausblick")
```

### `odf-page-title`

```
Syntax: (odf-page-title page)
Library: (scm odf reader)
Description: Returns the text of the page's title placeholder, or #f.
Example:
  (odf-page-title p) => "Agenda"
```

### `odf-pages`

```
Syntax: (odf-pages document)
Library: (scm odf reader)
Description: Returns the pages (slides) of a presentation or drawing in
  order ('() for other documents). Read them with odf-page-name,
  odf-page-title, odf-page-paragraphs and odf-page-notes.
Example:
  (length (odf-pages (read-odf "Vortrag.odp"))) => 12
```

### `odf-paragraphs`

```
Syntax: (odf-paragraphs document)
Library: (scm odf reader)
Description: Returns the text of the document's paragraphs and headings
  in order, empty ones left out; table cells of a text document give
  paragraphs too. For a spreadsheet or presentation only the text
  outside sheets and pages. Line breaks within a paragraph are newlines,
  tabs are tab characters.
Example:
  (odf-paragraphs d) => ("Einleitung" "Im Jahr 2026 ...")
```

### `odf-sheet-name`

```
Syntax: (odf-sheet-name sheet)
Library: (scm odf reader)
Description: Returns the name of a sheet from odf-sheets.
Example:
  (odf-sheet-name s) => "Tabelle1"
```

### `odf-sheet-rows`

```
Syntax: (odf-sheet-rows sheet)
Library: (scm odf reader)
Description: Returns the rows of a sheet from odf-sheets, each a list of
  cell texts.
Example:
  (odf-sheet-rows s) => (("Jahr" "Besuche") ("2025" "12400"))
```

### `odf-sheets`

```
Syntax: (odf-sheets document)
Library: (scm odf reader)
Description: Returns the sheets of a spreadsheet in order ('() for
  other documents). odf-sheet-name gives a sheet's name, odf-sheet-rows
  its rows: each a list of cell texts as displayed (a cell's paragraphs
  joined by newlines). Empty rows and trailing empty cells are left out;
  a repeated row or cell that is not empty is given at most 100 times.
Example:
  (map odf-sheet-name (odf-sheets d)) => ("2025" "2026")
```

### `odf-text`

```
Syntax: (odf-text document)
Library: (scm odf reader)
Description: Returns all text of the document, for indexing: the
  paragraphs of a text document one per line; for each sheet its name
  and its rows, cells separated by tabs; for each page its paragraphs
  and notes, pages separated by an empty line.
Example:
  (odf-text (read-odf "Zahlen.ods")) => "2025\nJahr\tBesuche\n..."
```

### `read-odf`

```
Syntax: (read-odf path)
Library: (scm odf reader)
Description: Reads the OpenDocument file at path (a text document,
  spreadsheet, presentation or drawing, zipped or as flat XML) and
  returns an odf document; read it with odf-kind, odf-mimetype,
  odf-meta, odf-paragraphs, odf-headings, odf-sheets, odf-pages and
  odf-text. Raises an error for a password-protected document.
Example:
  (odf-kind (read-odf "Bericht.odt")) => text
  (odf-headings (read-odf "Bericht.odt")) => ((1 . "Einleitung"))
```

### `read-odf-from-bytevector`

```
Syntax: (read-odf-from-bytevector bv)
Library: (scm odf reader)
Description: Like read-odf, for the bytes of an OpenDocument file in
  the bytevector bv (a zipped one through a temporary file).
Example:
  (odf-text (read-odf-from-bytevector bytes))
```

### `read-odf-meta`

```
Syntax: (read-odf-meta path)
Library: (scm odf reader)
Description: Reads only the document properties of the OpenDocument
  file at path and returns them as an alist; only properties the file
  has are included. Keys: title, subject, description, keywords (joined
  by ", "), creator (the initial author), last-modified-by, created,
  modified, last-printed (ISO 8601 strings as stored), language,
  generator, editing-cycles, editing-duration, and the statistics pages,
  words, characters, paragraph-count, tables, images, objects, cells
  (numbers).
Example:
  (read-odf-meta "Bericht.odt")
  => ((title . "Jahresbericht") (creator . "Anna Muster")
      (created . "2026-11-30T08:00:00") (pages . 3))
```

