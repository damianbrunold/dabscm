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
