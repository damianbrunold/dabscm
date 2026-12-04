## Overview

`(scm pdf reader)` reads existing PDF files: the page tree with page sizes and
rotation, the document information, the outline (bookmarks), and every object
and stream in the file. It is the foundation for `(scm pdf edit)`, which
merges, splits and stamps PDFs. `(scm pdf)` writes new PDFs.

The reader handles what real files contain:

- cross-reference tables and streams (PDF 1.5 and later), object streams,
  incremental updates and hybrid files
- damaged files: a wrong `startxref`, wrong offsets or a missing
  cross-reference table are repaired by scanning the file for objects
- the filters Flate and LZW (with PNG and TIFF predictors), ASCIIHex,
  ASCII85 and RunLength; image data (DCT, JPX, JBIG2, CCITTFax) stays encoded
- encryption with the standard security handler: RC4 40 and 128 bit,
  AES-128 and AES-256. Files that only restrict printing or copying open
  with the empty password. For other files, pass the user or the owner
  password.

Objects load on first use and are cached, so reading a page count or the
metadata of a large file is fast.

`(scm pdf)` exports some of the same names (`pdf-page-width`,
`pdf-page-count`, `pdf-dict?` and others). To use both libraries, import one
of them with a prefix, as in `(prefix (scm pdf) w:)`, or with `only`.

## Common uses

```scheme
(import (scm pdf reader))

(define doc (read-pdf "report.pdf"))
(pdf-page-count doc)                     ; 12
(map pdf-page-width (pdf-pages doc))     ; (595 595 842 ...) in points, as displayed
(pdf-page-rotation (car (pdf-pages doc))) ; 0, 90, 180 or 270

(read-pdf-meta "report.pdf")
;; ((title . "Annual report") (creator . "Anna Muster")
;;  (created . "2026-03-01T10:15:00+01:00") (pages . 12)
;;  (pdf-version . "1.7") (encrypted . #f))

(for-each (lambda (item)
            (display (pdf-outline-item-title item))
            (display " -> page ")
            (display (pdf-outline-item-page item))
            (newline))
          (pdf-outline doc))

(read-pdf "secret.pdf" '((password . "geheim")))
```

## Objects

PDF values map to Scheme values like this:

- names are symbols, such as `Page`
- numbers and booleans are themselves
- strings are `pdf-string` records holding bytes; use `pdf-string->string`
  for text strings
- arrays are vectors
- dictionaries are `pdf-dict` records, read with `pdf-dict-ref`
- streams are `pdf-stream` records; `pdf-stream-data` gives the decoded data
- references are `pdf-ref` records, followed with `pdf-resolve`
- null is `pdf-null`

```scheme
(define page (car (pdf-pages doc)))
(define fonts (pdf-resolve doc (pdf-dict-ref (pdf-page-resources page) 'Font)))
(map car (pdf-dict-entries fonts))       ; (F1 F2)

(pdf-content-operations
 (pdf-stream-data (car (pdf-page-contents page))))
;; (("BT") ("Tf" F1 12) ("Td" 72 720) ("TJ" #(#<record> -250 #<record>)) ...)
;; the strings are pdf-string records
```
