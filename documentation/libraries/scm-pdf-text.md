# `(scm pdf text)`

PDF text extraction — page text in reading order, lines, glyph positions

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


## Exports

### `pdf-page-glyphs`

```
Syntax: (pdf-page-glyphs doc page)
Library: (scm pdf text)
Description: The characters shown on page (a page of doc or its index
  from 0), in the order the page draws them, as a list of lists
  (text x y x-end size): text is the character's text (a string, empty
  when the font does not say which character it is; a ligature gives
  several letters), x and y its origin on the baseline and x-end where
  the next character would follow, in points on the page as displayed
  (origin bottom left), size its font size. For reading text that is
  laid out in fields, such as invoices and forms.
Example:
  (car (pdf-page-glyphs doc 0)) => ("H" 72.0 769.4 80.7 12.0)
```

### `pdf-page-lines`

```
Syntax: (pdf-page-lines doc page)
Library: (scm pdf text)
Description: The text of page (a page of doc or its index from 0) as
  a list of lines, top to bottom: the characters on one baseline left
  to right, a space where they are far apart, an empty line where a
  tall gap separates text (as between paragraphs). Text in columns
  side by side shares lines.
Example: (pdf-page-lines doc 0) => ("Annual report" "" "Revenue grew ...")
```

### `pdf-page-text`

```
Syntax: (pdf-page-text doc page)
Library: (scm pdf text)
Description: The text of page (a page of doc or its index from 0): its
  lines (see pdf-page-lines), each ending in a newline.
Example: (display (pdf-page-text (read-pdf "letter.pdf") 0))
```

### `pdf-text`

```
Syntax: (pdf-text doc)
Library: (scm pdf text)
Description: The text of all pages of doc (see pdf-page-text), with a
  form feed between pages, as pdftotext writes it.
Example: (string-length (pdf-text (read-pdf "report.pdf"))) => 48213
```

### `read-pdf-text`

```
Syntax: (read-pdf-text path [options])
Library: (scm pdf text)
Description: The text of the PDF file at path (see pdf-text); options
  as for read-pdf of (scm pdf reader), such as a password.
Example: (read-pdf-text "report.pdf") => "Annual report\n\n..."
```

