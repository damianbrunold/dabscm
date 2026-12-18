## Overview

`(scm ooxml word)` creates Word documents in the OOXML (`.docx`) format. Build a
document, add paragraphs and styled text runs, apply named or inline styles, add
tables/images/headings, and save. To read existing documents, see
`(scm ooxml word-reader)`. (This is the library that renders this project's own
`reference.docx`.)

## Common uses

```scheme
(import (scm ooxml word))

(define doc (make-document))
(define p (document-add-paragraph! doc))
(paragraph-add-run! p "Hello, " )
(paragraph-add-run! p "world" bold size: 14)

(document-save doc "letter.docx")
```

`paragraph-add-run!` takes optional formatting: `font:`, `size:`, `color:`, and
the flags `bold`, `italic`, `underline`. Headings come from
`document-add-heading!`, reusable styles from `document-define-style!`, and
`document-save-to-bytevector` returns the file as bytes.

Document properties (title, category, keywords, custom properties such as a
classification) go into `docProps/` via `document-set-properties!`.

Tables: `document-add-table!` adds a table with a given number of rows and
columns; `table-cell` returns the paragraph of a cell, which takes runs, breaks
and alignment like any paragraph. Columns share the text width unless
`table-set-column-widths!` sets them (in points); `table-set-header-rows!`
shades the first rows and repeats them on every page.

```scheme
(define t (document-add-table! doc 2 2))
(table-set-header-rows! t 1)
(paragraph-add-run! (table-cell t 0 0) "Name" bold)
(paragraph-add-run! (table-cell t 1 0) "Anna")
```
