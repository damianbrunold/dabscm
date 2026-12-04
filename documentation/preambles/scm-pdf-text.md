## Overview

`(scm pdf text)` gets the text out of PDF files read with
`(scm pdf reader)`. It runs the content of each page, including forms, and
turns character codes into Unicode. It uses the font's `/ToUnicode` map, or
else its encoding (WinAnsi, MacRoman, Standard, `/Differences` with Adobe
glyph names). Composite fonts with two-byte codes work too.

The characters are put in reading order:

- characters on one baseline form a line, read left to right, with
  superscripts kept on their line
- lines go top to bottom
- a wide gap between characters becomes a space, and a tall gap between
  lines becomes an empty line
- overprinted text (a fake bold) counts once
- ligatures are spelled out (`fi`, `ffl`)
- rotated pages read as displayed

Text in columns side by side shares its lines, and scanned pages have no
text at all.

## Common uses

```scheme
(import (scm pdf reader) (scm pdf text))

(read-pdf-text "report.pdf")              ; all pages, form feed between them

(define doc (read-pdf "report.pdf"))
(pdf-page-text doc 0)                     ; "Summary\nThis is page 1.\n"
(pdf-page-lines doc 1)                    ; ("Sales" "This is page 2.")
```

For text laid out in fields, such as invoices and forms,
`pdf-page-glyphs` gives every character with its position in points on the
page as displayed, origin at the bottom left:

```scheme
(car (pdf-page-glyphs doc 0))             ; ("S" 72.0 760.0 84.006 18.0)
;; text, x, y (baseline), where the next character follows, font size

;; the text in the top 100 points of an A4 page (filter from (srfi 1))
(apply string-append
       (map car (filter (lambda (g) (> (caddr g) 742))
                        (pdf-page-glyphs doc 0))))   ; "Summary"
```
