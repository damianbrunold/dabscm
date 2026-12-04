---
title: (scm pdf reader), edit and text: working with existing PDFs
part: libraries
order: 1048
libraries: (scm pdf reader) (scm pdf edit) (scm pdf text)
summary: Reading page sizes, metadata and bookmarks; merging, extracting, deleting, rotating and splitting pages; stamping page numbers, letterheads and n-up handouts; getting the text out of a PDF.
---
# (scm pdf reader), edit and text: working with existing PDFs

`(scm pdf)` writes new PDFs. Three libraries work with PDFs that exist
already:

- `(scm pdf reader)` reads them: pages, sizes, metadata, bookmarks and every
  object in the file
- `(scm pdf edit)` merges, splits, extracts, deletes and rotates pages, and
  draws on existing pages (stamps, letterheads, n-up)
- `(scm pdf text)` gets the text out

They read what real files contain, including compressed cross-reference
streams, damaged files and encrypted files.

`(scm pdf)` and `(scm pdf reader)` share some names (`pdf-page-width`,
`pdf-page-count` and others), so import the reader with `only`, a
`prefix` or `except` when you use both.

```scheme
(import (scheme base) (scheme write)
        (scm fs) (scm pdf) (scm pdf edit) (scm pdf text)
        (only (scm pdf reader) read-pdf read-pdf-meta pdf-pages pdf-outline
              pdf-outline-item-title pdf-outline-item-page pdf-page-rotation))

(define dir (mktempdir '(prefix . "pdf-edit")))
(define (at name) (join-path dir name))
```

## Some PDFs to work with

The examples need input files, so we write two with `(scm pdf)`: a report of
four pages with a bookmark per chapter, and a letterhead.

```scheme
(define (write-report path)
  (let* ((doc (make-pdf))
         (helv (pdf-use-font doc 'helvetica))
         (bold (pdf-use-font doc 'helvetica-bold)))
    (for-each
     (lambda (n title)
       (let ((page (pdf-add-page! doc)))
         (pdf-draw-text page bold 18 72 760 title)
         (pdf-draw-text page helv 11 72 730
                        (string-append "This is page " (number->string n) "."))
         (pdf-add-outline! doc page title)))
     '(1 2 3 4)
     '("Summary" "Sales" "Costs" "Outlook"))
    (pdf-set-metadata! doc 'title "Annual report" 'author "Ada")
    (pdf-save doc path)))

(write-report (at "report.pdf"))

(let* ((doc (make-pdf))
       (page (pdf-add-page! doc)))
  (pdf-set-fill-rgb page 0.18 0.49 0.2)
  (pdf-rect page 0 812 595 30)
  (pdf-fill page)
  (pdf-save doc (at "letterhead.pdf")))
```

## Reading

`read-pdf` opens a file; objects load when they are first used, so asking a
large file for its page count is quick. `read-pdf-meta` gives the
properties with the same keys as the readers of Word and OpenDocument files.

```scheme
(define report (read-pdf (at "report.pdf")))
(length (pdf-pages report))                   ;; => 4
(map pdf-outline-item-title (pdf-outline report))
;; => ("Summary" "Sales" "Costs" "Outlook")
(map pdf-outline-item-page (pdf-outline report)) ;; => (0 1 2 3)

(define meta (read-pdf-meta (at "report.pdf")))
(cdr (assq 'title meta))                      ;; => "Annual report"
(cdr (assq 'creator meta))                    ;; => "Ada"
(cdr (assq 'pages meta))                      ;; => 4
```

Bookmarks point to page indexes from 0, as list indexes do. The editing
procedures below count pages from 1, as a PDF viewer does.

An encrypted file that only restricts printing or copying opens as it is.
For one that needs a password, pass it: `(read-pdf "secret.pdf" '((password
. "geheim")))`.

## Pages in, pages out

Every editing procedure takes its input as a path, a bytevector or a
document from `read-pdf`. The last argument is the output: a path to write
to, or `#f` to get the PDF back as a bytevector. Pages are chosen with page
numbers from 1, alone or in ranges: `"1-3,7"`, `"10-"` (to the end),
`"last-1"` (all pages, backwards).

```scheme
(pdf-page-numbers "1-3,7,10-" 12)            ;; => (1 2 3 7 10 11 12)
(pdf-page-numbers "last-1" 4)                ;; => (4 3 2 1)

(define (page-count path) (length (pdf-pages (read-pdf path))))

(pdf-extract-pages (at "report.pdf") "1,3" (at "excerpt.pdf"))
(page-count (at "excerpt.pdf"))              ;; => 2

(pdf-delete-pages (at "report.pdf") "2" (at "short.pdf"))
(map pdf-outline-item-title (pdf-outline (read-pdf (at "short.pdf"))))
;; => ("Summary" "Costs" "Outlook")
```

Bookmarks and links to pages that remain are kept. Fonts and images that
several pages share are copied once.

`pdf-merge` joins documents. Each input may come with a page selection. With
`(bookmarks . files)` every input gets a bookmark of its own, with its
bookmarks below it.

```scheme
(pdf-merge (list (at "report.pdf") (cons (at "excerpt.pdf") "2"))
           (at "merged.pdf")
           '((bookmarks . files)))
(page-count (at "merged.pdf"))               ;; => 5
(map pdf-outline-item-title (pdf-outline (read-pdf (at "merged.pdf"))))
;; => ("Annual report" "Annual report")
```

`pdf-rotate-pages` turns pages clockwise by multiples of 90 degrees, and
`pdf-insert-blank-pages` adds empty pages after the page numbers given. One
use is to make every chapter start on a right-hand page.

```scheme
(pdf-rotate-pages (at "report.pdf") "2" 90 (at "turned.pdf"))
(map pdf-page-rotation (pdf-pages (read-pdf (at "turned.pdf"))))
;; => (0 90 0 0)

(pdf-insert-blank-pages (at "report.pdf") '(0) (at "padded.pdf"))
(page-count (at "padded.pdf"))               ;; => 5
```

`pdf-split` cuts a document into parts: every n pages, by page selections,
or at the top-level bookmarks. With a prefix it writes files.

```scheme
(map file-exists? (pdf-split (at "report.pdf") 2 (at "part"))) ;; => (#t #t)
(length (pdf-split (at "report.pdf") 'bookmarks)) ;; => 4
(map page-count (list (at "part-1.pdf") (at "part-2.pdf"))) ;; => (2 2)
```

## Drawing on existing pages

`pdf-stamp-pages` calls a procedure for each page with a `(scm pdf)`
document and page of the same size, so the whole drawing API of `(scm pdf)`
is available. Whatever it draws goes on top of the page. Page numbers look
like this:

```scheme
(pdf-stamp-pages
 (at "report.pdf")
 (lambda (doc page number count)
   (let ((helv (pdf-use-font doc 'helvetica))
         (text (string-append "Page " (number->string number)
                              " of " (number->string count))))
     (pdf-draw-text page helv 9
                    (- (pdf-page-width page) 72 (pdf-text-width helv 9 text))
                    30 text)))
 (at "numbered.pdf"))
(pdf-page-text (read-pdf (at "numbered.pdf")) 3)
;; => "Outlook\nThis is page 4.\n\nPage 4 of 4\n"
```

Pages are matched as they are displayed, so a stamp stays upright on a
turned page. `pdf-underlay` puts the pages of another PDF below the content,
which suits a letterhead or a background. `pdf-overlay` puts them on top.
A one-page underlay goes on every page you select.

```scheme
(pdf-underlay (at "report.pdf") (at "letterhead.pdf") "1" (at "headed.pdf"))
(page-count (at "headed.pdf"))               ;; => 4
```

`pdf-n-up` puts 2, 4, 6, 8, 9 or 16 pages on each sheet, for handouts:

```scheme
(pdf-n-up (at "report.pdf") 4 (at "handout.pdf") '((margin . 12)))
(page-count (at "handout.pdf"))              ;; => 1
```

For anything else, `make-pdf-builder` gives the building blocks these
procedures use: add pages of any documents in any order, blank pages,
rotations, overlays with a transformation matrix, document information and
bookmarks.

```scheme
(define b (make-pdf-builder))
(pdf-builder-add-page! b report 3)            ;; => 0
(pdf-builder-add-page! b report 0 90)         ;; => 1
(pdf-builder-add-blank-page! b 595 842)       ;; => 2
(pdf-builder-set-info! b '((Title . "Picked pages")))
(pdf-builder-add-outline! b "Outlook first" 0)
(pdf-builder-save b (at "picked.pdf"))
(cdr (assq 'title (read-pdf-meta (at "picked.pdf")))) ;; => "Picked pages"
```

## Getting the text out

`(scm pdf text)` reads the characters a page shows and puts them in
reading order. Characters on one baseline form a line, left to right. A
wide gap becomes a space and a tall one an empty line. `read-pdf-text`
gives a whole file, with a form feed between pages, as `pdftotext` does.

```scheme
(pdf-page-lines report 1)                    ;; => ("Sales" "This is page 2.")
(pdf-page-text report 0)                     ;; => "Summary\nThis is page 1.\n"
(string-length (read-pdf-text (at "report.pdf"))) ;; => 95
```

For text laid out in fields, such as invoices or forms, `pdf-page-glyphs`
gives every character with its position in points, from the bottom left:

```scheme
(car (pdf-page-glyphs report 0))             ;; => ("S" 72.0 760.0 84.006 18.0)
```

Scanned pages are pictures and contain no text. Text in columns side by
side comes out line by line across the columns.

## Where next

- [`(scm pdf)` and `(scm svg pdf)`](scm-pdf.md) to write PDFs, and to draw
  stamps.
- The readers of other documents: [Word and OpenDocument texts](scm-word.md),
  [Excel and OpenDocument spreadsheets](scm-excel.md).
- Reference: `(scm pdf reader)`, `(scm pdf edit)`, `(scm pdf text)`.
