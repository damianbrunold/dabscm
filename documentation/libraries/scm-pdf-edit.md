# `(scm pdf edit)`

PDF editing — merge, split, extract, delete, rotate pages; overlays, stamps, n-up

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


## Exports

### `make-pdf-builder`

```
Syntax: (make-pdf-builder)
Library: (scm pdf edit)
Description: Makes an empty builder for a new PDF. Add pages with
  pdf-builder-add-page! (a page of a document read with (scm pdf
  reader)) and pdf-builder-add-blank-page!, then write the result with
  pdf-builder->bytevector or pdf-builder-save.
Example:
  (define b (make-pdf-builder))
  (define doc (read-pdf "in.pdf"))
  (for-each (lambda (p) (pdf-builder-add-page! b doc p))
            (reverse (pdf-pages doc)))
  (pdf-builder-save b "reversed.pdf")
```

### `pdf-builder->bytevector`

```
Syntax: (pdf-builder->bytevector builder)
Library: (scm pdf edit)
Description: The PDF built in builder as a bytevector. Raises an error
  when no page has been added.
Example: (pdf-builder->bytevector b)
```

### `pdf-builder-add-blank-page!`

```
Syntax: (pdf-builder-add-blank-page! builder width height)
Library: (scm pdf edit)
Description: Appends an empty page of width by height points to
  builder and returns its index in the output, from 0.
Example: (pdf-builder-add-blank-page! b 595 842)
```

### `pdf-builder-add-outline!`

```
Syntax: (pdf-builder-add-outline! builder title index [parent])
Library: (scm pdf edit)
Description: Adds an outline item (bookmark) titled title that goes to
  the output page with the given index (from 0, or #f for an item
  without target). With parent, an item returned by an earlier call,
  the new item becomes its last child; else a top-level item. Returns
  the new item.
Example:
  (define ch (pdf-builder-add-outline! b "Chapter 1" 0))
  (pdf-builder-add-outline! b "Section 1.1" 2 ch)
```

### `pdf-builder-add-page!`

```
Syntax: (pdf-builder-add-page! builder doc page [rotate])
Library: (scm pdf edit)
Description: Appends a copy of page, a page of the pdf document doc
  (see pdf-pages of (scm pdf reader)), to builder; page may also be the
  index of the page in doc (from 0). rotate turns the copy by that many
  degrees clockwise (a multiple of 90). Returns the index of the new
  page in the output, from 0.
Example:
  (pdf-builder-add-page! b doc 0)
  (pdf-builder-add-page! b doc (cadr (pdf-pages doc)) 90)
```

### `pdf-builder-overlay!`

```
Syntax: (pdf-builder-overlay! builder index doc page [options])
Library: (scm pdf edit)
Description: Draws page, a page of the pdf document doc (or its index
  from 0), on the output page with the given index. Both pages are
  taken as displayed: the bottom left corners of their visible areas
  meet and rotation is accounted for. options is an alist: (under . #t)
  draws page below the existing content (an underlay, such as a
  letterhead), else above it (an overlay, such as a stamp);
  (matrix . (a b c d e f)) transforms page further, in points of the
  displayed output page.
Example:
  (pdf-builder-overlay! b 0 (read-pdf "stamp.pdf") 0)
  (pdf-builder-overlay! b 0 letterhead 0 '((under . #t)))
```

### `pdf-builder-page-count`

```
Syntax: (pdf-builder-page-count builder)
Library: (scm pdf edit)
Description: The number of pages added to builder so far.
Example: (pdf-builder-page-count (make-pdf-builder)) => 0
```

### `pdf-builder-rotate-page!`

```
Syntax: (pdf-builder-rotate-page! builder index degrees)
Library: (scm pdf edit)
Description: Turns the output page with the given index (from 0) by
  degrees clockwise, a multiple of 90.
Example: (pdf-builder-rotate-page! b 0 90)
```

### `pdf-builder-save`

```
Syntax: (pdf-builder-save builder path)
Library: (scm pdf edit)
Description: Writes the PDF built in builder to the file at path,
  replacing it.
Example: (pdf-builder-save b "out.pdf")
```

### `pdf-builder-set-info!`

```
Syntax: (pdf-builder-set-info! builder alist)
Library: (scm pdf edit)
Description: Sets entries of the document information of the output:
  alist holds (key . string) pairs, key a symbol such as Title, Author,
  Subject, Keywords, Creator or Producer; a value #f removes the entry.
  Entries not named stay as they are.
Example: (pdf-builder-set-info! b '((Title . "Merged") (Author . #f)))
```

### `pdf-builder?`

*(no documentation)*

### `pdf-delete-pages`

```
Syntax: (pdf-delete-pages input pages output)
Library: (scm pdf edit)
Description: input without the pages selected by pages (see
  pdf-page-numbers). Raises an error if no page would be left. input
  and output as for pdf-extract-pages.
Example: (pdf-delete-pages "scan.pdf" "2,4" "cleaned.pdf")
```

### `pdf-extract-pages`

```
Syntax: (pdf-extract-pages input pages output)
Library: (scm pdf edit)
Description: A PDF of the pages of input selected by pages (see
  pdf-page-numbers), in the order given; a page may come more than
  once. input is a path, a bytevector or a pdf document. The result is
  written to the file output, or returned as a bytevector when output
  is #f. Document information, the bookmarks of the selected pages and
  links between them are kept.
Example:
  (pdf-extract-pages "report.pdf" "1-3,7" "excerpt.pdf")
  (pdf-extract-pages "report.pdf" "last-1" "reversed.pdf")
```

### `pdf-insert-blank-pages`

```
Syntax: (pdf-insert-blank-pages input after output)
Library: (scm pdf edit)
Description: input with a blank page inserted after each page number
  in the list after (0 inserts one before the first page; a number
  given twice inserts two pages). A blank page has the size of the
  page before it (of the first page when it comes first). input and
  output as for pdf-extract-pages.
Example: (pdf-insert-blank-pages "draft.pdf" '(0 3) "padded.pdf")
```

### `pdf-merge`

```
Syntax: (pdf-merge inputs output [options])
Library: (scm pdf edit)
Description: Merges PDFs into one. inputs is a list whose elements are
  a path, a bytevector or a pdf document (all pages), or a pair of one
  of these and a page selection (see pdf-page-numbers). The result is
  written to the file output, or returned as a bytevector when output
  is #f. options is an alist: (bookmarks . keep) keeps the outlines of
  the inputs (the default), (bookmarks . files) adds one top-level
  bookmark per input with its outline below it, titled with its
  document title or file name, (bookmarks . none) leaves them out;
  (info . alist) sets document information as pdf-builder-set-info!
  does. The document information is taken from the first input.
Example:
  (pdf-merge '("a.pdf" "b.pdf") "ab.pdf")
  (pdf-merge (list "cover.pdf" (cons "report.pdf" "2-")) "out.pdf"
             '((bookmarks . files)))
```

### `pdf-n-up`

```
Syntax: (pdf-n-up input n output [options])
Library: (scm pdf edit)
Description: Puts n pages of input on each sheet, scaled down to fit:
  n is 2 or 6 or 8 (side by side on a sheet turned to landscape), or 4,
  9 or 16 (in a square grid). The sheet has the size of the first
  page; options is an alist where (size . (width . height)) gives
  another sheet size in points (it is still turned for 2, 6 and 8)
  and (margin . points) leaves space around each page (default 0).
  Pages keep their order, row by row. input and output as for
  pdf-extract-pages.
Example: (pdf-n-up "slides.pdf" 4 "handout.pdf" '((margin . 10)))
```

### `pdf-overlay`

```
Syntax: (pdf-overlay input overlay pages output)
Library: (scm pdf edit)
Description: input with the pages of the PDF overlay drawn on top of
  the pages selected by pages (see pdf-page-numbers; #t for all): an
  overlay of one page goes on every selected page, else page i of the
  overlay goes on page i. Pages are matched as displayed, bottom left
  corners together. input and overlay are paths, bytevectors or pdf
  documents; output as for pdf-extract-pages.
Example: (pdf-overlay "letter.pdf" "stamp.pdf" 1 "stamped.pdf")
```

### `pdf-page-numbers`

```
Syntax: (pdf-page-numbers spec count)
Library: (scm pdf edit)
Description: The page numbers (from 1) that spec selects in a document
  of count pages, in the order given. spec is #t (all pages), a page
  number, a list of page numbers, or a string of comma-separated page
  numbers and ranges: "3", "1-4", "10-" (to the end), "5-2"
  (backwards); in a string, "last" stands for the last page. Raises
  an error for a page that does not exist.
Example:
  (pdf-page-numbers "1-3,7,10-" 12) => (1 2 3 7 10 11 12)
  (pdf-page-numbers "last-1" 3) => (3 2 1)
```

### `pdf-rotate-pages`

```
Syntax: (pdf-rotate-pages input pages degrees output)
Library: (scm pdf edit)
Description: input with the pages selected by pages (see
  pdf-page-numbers; #t for all) turned by degrees clockwise, a
  multiple of 90 (negative turns counterclockwise). input and output
  as for pdf-extract-pages.
Example: (pdf-rotate-pages "scan.pdf" "2-3" 90 "fixed.pdf")
```

### `pdf-split`

```
Syntax: (pdf-split input spec [prefix])
Library: (scm pdf edit)
Description: Splits input into several PDFs. spec is a number n (parts
  of n pages each), a list of page selections (one part each, see
  pdf-page-numbers), or the symbol bookmarks (a new part at the page of
  each top-level bookmark). Returns the parts as a list of
  bytevectors; with prefix, writes them to the files prefix-1.pdf,
  prefix-2.pdf, ... instead and returns their paths. input as for
  pdf-extract-pages.
Example:
  (pdf-split "book.pdf" 10 "book") => ("book-1.pdf" "book-2.pdf")
  (pdf-split "book.pdf" '("1-3" "4-"))
```

### `pdf-stamp-pages`

```
Syntax: (pdf-stamp-pages input proc output)
Library: (scm pdf edit)
Description: Draws on every page of input with the drawing procedures
  of (scm pdf): proc is called as (proc doc page number count) for
  each page, with doc a (scm pdf) document (for pdf-use-font), page a
  (scm pdf) page of the size of the input page as displayed (origin at
  its bottom left), number the page number from 1 and count the
  number of pages. What proc draws goes on top of the page; for page
  numbers, headers, footers and watermarks. input and output as for
  pdf-extract-pages.
Example:
  (import (scm pdf) (scm pdf edit))
  (pdf-stamp-pages "report.pdf"
    (lambda (doc page number count)
      (pdf-draw-text page (pdf-use-font doc 'helvetica) 9
                     (- (pdf-page-width page) 80) 20
                     (string-append "Page " (number->string number)
                                    " of " (number->string count))))
    "numbered.pdf")
```

### `pdf-underlay`

```
Syntax: (pdf-underlay input underlay pages output)
Library: (scm pdf edit)
Description: Like pdf-overlay, but the pages of underlay are drawn
  below the content of the pages of input, as a letterhead or a
  background.
Example: (pdf-underlay "letter.pdf" "letterhead.pdf" #t "final.pdf")
```

