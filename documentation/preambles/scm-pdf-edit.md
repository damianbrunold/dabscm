## Overview

`(scm pdf edit)` makes new PDFs from the pages of existing ones: merge,
extract, delete, reorder, rotate and split pages, insert blank pages, and
draw on existing pages (stamps, page numbers, letterheads, n-up handouts).
It reads its inputs with `(scm pdf reader)`, so damaged and encrypted files
work too. The output is never encrypted.

Every operation takes its input as a path, a bytevector or a document from
`read-pdf`. The last argument is the output: a path, or `#f` to get the PDF
back as a bytevector. Pages are chosen with page numbers from 1, as in a
viewer: a number, a list, or a string such as `"1-3,7,10-"` or `"last-1"`
(see `pdf-page-numbers`).

Copied pages keep everything they use. Fonts and images shared by several
pages are copied once. Bookmarks and links that go to copied pages are
kept. Links to pages left out go nowhere. Form fields keep their look but
not their function.

## Common uses

```scheme
(import (scm pdf edit))

(pdf-merge '("cover.pdf" "report.pdf") "out.pdf")
(pdf-merge (list "a.pdf" (cons "b.pdf" "2-")) "ab.pdf" '((bookmarks . files)))
(pdf-extract-pages "report.pdf" "1-3,7" "excerpt.pdf")
(pdf-extract-pages "scan.pdf" "last-1" "reversed.pdf")
(pdf-delete-pages "scan.pdf" "2,4" "cleaned.pdf")
(pdf-rotate-pages "scan.pdf" "2-3" 90 "fixed.pdf")
(pdf-insert-blank-pages "draft.pdf" '(0 3) "padded.pdf")
(pdf-split "book.pdf" 10 "book")            ; => ("book-1.pdf" "book-2.pdf" ...)
(pdf-split "book.pdf" 'bookmarks)           ; a bytevector per chapter
```

## Drawing on pages

`pdf-stamp-pages` hands each page to a procedure as a `(scm pdf)` page of
the same size, so text, shapes and images can be drawn with the
`(scm pdf)` API:

```scheme
(import (scm pdf) (scm pdf edit))

(pdf-stamp-pages "report.pdf"
  (lambda (doc page number count)
    (pdf-draw-text page (pdf-use-font doc 'helvetica) 9
                   (- (pdf-page-width page) 100) 30
                   (string-append "Page " (number->string number)
                                  " of " (number->string count))))
  "numbered.pdf")

(pdf-underlay "letter.pdf" "letterhead.pdf" #t "final.pdf")
(pdf-overlay "contract.pdf" "signature.pdf" "last" "signed.pdf")
(pdf-n-up "slides.pdf" 4 "handout.pdf" '((margin . 10)))
```

Pages are matched as displayed, so stamps stay upright on rotated pages.

## The builder

The operations above are made from a builder. You can use it directly to
add pages of several documents in any order, blank pages, rotations,
overlays with a transformation, document information and bookmarks:

```scheme
(import (scm pdf reader) (scm pdf edit))

(define doc (read-pdf "report.pdf"))
(define b (make-pdf-builder))
(pdf-builder-add-page! b doc 3)            ; => 0, the index in the output
(pdf-builder-add-page! b doc 0 90)         ; turned by 90 degrees
(pdf-builder-add-blank-page! b 595 842)
(pdf-builder-overlay! b 2 doc 1 '((matrix . (0.5 0 0 0.5 0 0))))
(pdf-builder-set-info! b '((Title . "Picked pages")))
(pdf-builder-add-outline! b "Outlook" 0)
(pdf-builder-save b "picked.pdf")
```
