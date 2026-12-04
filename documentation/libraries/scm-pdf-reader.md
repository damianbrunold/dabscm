# `(scm pdf reader)`

PDF reading — objects, pages, info, outline; xref streams, repair, decryption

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


## Exports

### `pdf-array-ref`

```
Syntax: (pdf-array-ref array index)
Library: (scm pdf reader)
Description: Element index of the PDF array (a vector), or #f when
  array is not a vector or index is out of range.
Example: (pdf-array-ref (vector 0 0 595 842) 2) => 595
```

### `pdf-content-operations`

```
Syntax: (pdf-content-operations bytevector)
Library: (scm pdf reader)
Description: The operations of a content stream as a list of
  (operator operand ...): the operator is a string such as "Tj" or
  "re", the operands are PDF values. An inline image comes out as
  ("BI" dict data) with the image dictionary and its raw data.
Example:
  (pdf-content-operations (string->utf8 "1 0 0 RG 10 10 50 50 re S"))
    => (("RG" 1 0 0) ("re" 10 10 50 50) ("S"))
```

### `pdf-dict`

```
Syntax: (pdf-dict key1 value1 key2 value2 ...)
Library: (scm pdf reader)
Description: Makes a PDF dictionary from alternating symbol keys and
  values, in the object model of (scm pdf reader): symbols are names,
  pdf-string records strings, vectors arrays.
Example:
  (pdf-dict-ref (pdf-dict 'Type 'Page 'Rotate 90) 'Rotate) => 90
```

### `pdf-dict-entries`

*(no documentation)*

### `pdf-dict-ref`

```
Syntax: (pdf-dict-ref dict key [default])
Library: (scm pdf reader)
Description: The value of the symbol key in the pdf-dict dict, or
  default (#f when not given) if the key is absent. A stream may be
  given for dict and stands for its dictionary. The value is returned
  as stored: an indirect value is a pdf-ref, see pdf-resolve.
Example:
  (pdf-dict-ref (pdf-page-dict page) 'Rotate 0) => 0
```

### `pdf-dict?`

*(no documentation)*

### `pdf-document?`

*(no documentation)*

### `pdf-encrypted?`

```
Syntax: (pdf-encrypted? doc)
Library: (scm pdf reader)
Description: True if doc is encrypted. The reader decrypts what it
  reads, so strings and streams come out in the clear either way.
Example: (pdf-encrypted? (read-pdf "plain.pdf")) => #f
```

### `pdf-info`

```
Syntax: (pdf-info doc)
Library: (scm pdf reader)
Description: The document information dictionary of doc as an alist
  of (key . string), key the entry's name as a symbol (Title, Author,
  Subject, Keywords, Creator, Producer, CreationDate, ModDate and any
  other). Dates stay as written (D:YYYYMMDDHHmmSS...).
Example: (assq 'Title (pdf-info doc)) => (Title . "Annual report")
```

### `pdf-null`

*(no documentation)*

### `pdf-null?`

*(no documentation)*

### `pdf-object`

```
Syntax: (pdf-object doc number)
Library: (scm pdf reader)
Description: The indirect object with the given number in doc, loaded
  and decrypted on first use; pdf-null if there is none.
Example: (pdf-object doc 1)
```

### `pdf-object-numbers`

```
Syntax: (pdf-object-numbers doc)
Library: (scm pdf reader)
Description: The numbers of the objects in use in doc, ascending.
Example: (pdf-object-numbers doc) => (1 2 3 4 5)
```

### `pdf-outline`

```
Syntax: (pdf-outline doc)
Library: (scm pdf reader)
Description: The outline (bookmarks) of doc as a list of
  pdf-outline-item records, read with pdf-outline-item-title (a
  string), pdf-outline-item-page (the index of the target page from
  0, or #f when the item does not go to a page of doc) and
  pdf-outline-item-children.
Example:
  (map pdf-outline-item-title (pdf-outline doc))
    => ("Introduction" "Results")
```

### `pdf-outline-item-children`

*(no documentation)*

### `pdf-outline-item-page`

*(no documentation)*

### `pdf-outline-item-title`

*(no documentation)*

### `pdf-outline-item?`

*(no documentation)*

### `pdf-page-contents`

```
Syntax: (pdf-page-contents page)
Library: (scm pdf reader)
Description: The content streams of page as a list of pdf-stream
  records (the page's /Contents, one stream or several). Their
  decoded data, one after the other, is the page's content.
Example:
  (map pdf-stream-data (pdf-page-contents page))
```

### `pdf-page-count`

```
Syntax: (pdf-page-count doc)
Library: (scm pdf reader)
Description: The number of pages of doc.
Example: (pdf-page-count (read-pdf "report.pdf")) => 12
```

### `pdf-page-crop-box`

*(no documentation)*

### `pdf-page-dict`

*(no documentation)*

### `pdf-page-height`

```
Syntax: (pdf-page-height page)
Library: (scm pdf reader)
Description: The height of page in points as displayed (see
  pdf-page-width).
Example: (pdf-page-height (car (pdf-pages doc))) => 842
```

### `pdf-page-index`

*(no documentation)*

### `pdf-page-media-box`

*(no documentation)*

### `pdf-page-ref`

*(no documentation)*

### `pdf-page-resources`

*(no documentation)*

### `pdf-page-rotation`

*(no documentation)*

### `pdf-page-width`

```
Syntax: (pdf-page-width page)
Library: (scm pdf reader)
Description: The width of page in points as displayed: the width of
  its crop box, or its height when the page is rotated by 90 or 270.
Example: (pdf-page-width (car (pdf-pages doc))) => 595
```

### `pdf-page?`

*(no documentation)*

### `pdf-pages`

```
Syntax: (pdf-pages doc)
Library: (scm pdf reader)
Description: The pages of doc in order, as a list of pdf-page records.
  Read them with pdf-page-index (from 0), pdf-page-dict, pdf-page-ref,
  pdf-page-media-box and pdf-page-crop-box (lists (x0 y0 x1 y1) in
  points), pdf-page-rotation (0, 90, 180 or 270), pdf-page-width and
  pdf-page-height (as displayed), pdf-page-resources and
  pdf-page-contents. Attributes a page inherits from the page tree are
  resolved.
Example: (map pdf-page-width (pdf-pages doc)) => (595 595 842)
```

### `pdf-ref`

*(no documentation)*

### `pdf-ref-generation`

*(no documentation)*

### `pdf-ref-number`

*(no documentation)*

### `pdf-ref?`

*(no documentation)*

### `pdf-resolve`

```
Syntax: (pdf-resolve doc value)
Library: (scm pdf reader)
Description: value with references followed: a pdf-ref becomes the
  object it refers to (pdf-null if there is none), any other value is
  returned as it is. Values inside arrays and dictionaries are not
  resolved.
Example: (pdf-resolve doc (pdf-dict-ref (pdf-trailer doc) 'Root))
```

### `pdf-resolve-destination`

```
Syntax: (pdf-resolve-destination doc destination)
Library: (scm pdf reader)
Description: The explicit destination array, such as #(page-ref XYZ 0
  800 #f), of a destination of doc: an array, a named destination (a
  name or a string, looked up in the catalog's /Dests or /Names), or a
  dictionary with /D. #f if it cannot be resolved.
Example:
  (pdf-resolve-destination doc (pdf-string (string->utf8 "chapter1")))
    => #(#<record> XYZ 0 800 0)
```

### `pdf-root`

```
Syntax: (pdf-root doc)
Library: (scm pdf reader)
Description: The document catalog of doc, the dictionary the trailer's
  /Root refers to.
Example: (pdf-dict-ref (pdf-root doc) 'Type) => Catalog
```

### `pdf-stream`

```
Syntax: (pdf-stream dict bytevector)
Library: (scm pdf reader)
Description: Makes a PDF stream from a pdf-dict and its data as
  stored, that is encoded with the filters the dictionary names.
Example:
  (pdf-stream-data (pdf-stream (pdf-dict) (bytevector 113 32 81)))
    => #u8(113 32 81)
```

### `pdf-stream-data`

```
Syntax: (pdf-stream-data stream)
Library: (scm pdf reader)
Description: The data of stream with its filters undone: Flate and LZW
  (with predictors), ASCIIHex, ASCII85 and RunLength. Decoding stops
  at an image filter (DCT, JPX, JBIG2, CCITTFax): the data comes out
  still encoded with that filter and the ones after it. Raises an
  error for a filter it does not know or data it cannot decode.
Example:
  (utf8->string (pdf-stream-data (car (pdf-page-contents page))))
```

### `pdf-stream-dict`

*(no documentation)*

### `pdf-stream-filters`

```
Syntax: (pdf-stream-filters stream)
Library: (scm pdf reader)
Description: The names of the filters of stream as a list of symbols,
  in the order they decode, such as (FlateDecode).
Example: (pdf-stream-filters s) => (FlateDecode)
```

### `pdf-stream-raw`

*(no documentation)*

### `pdf-stream?`

*(no documentation)*

### `pdf-string`

*(no documentation)*

### `pdf-string->string`

```
Syntax: (pdf-string->string pdf-string)
Library: (scm pdf reader)
Description: The text of a PDF text string (such as a title or a
  bookmark): UTF-16BE with a byte order mark, UTF-8 with one, or else
  PDFDocEncoding. A Scheme string is returned as it is, other values
  give #f.
Example: (pdf-string->string (pdf-string (bytevector 72 105))) => "Hi"
```

### `pdf-string-bytes`

*(no documentation)*

### `pdf-string?`

*(no documentation)*

### `pdf-trailer`

```
Syntax: (pdf-trailer doc)
Library: (scm pdf reader)
Description: The trailer dictionary of doc (for a file with incremental
  updates the entries of all trailers, the newest winning; for an xref
  stream its dictionary).
Example: (pdf-dict-ref (pdf-trailer doc) 'Size) => 42
```

### `pdf-version`

```
Syntax: (pdf-version doc)
Library: (scm pdf reader)
Description: The PDF version of doc as a string such as "1.7": the
  catalog's /Version when it is newer than the file header's.
Example: (pdf-version doc) => "1.4"
```

### `read-pdf`

```
Syntax: (read-pdf path [options])
Library: (scm pdf reader)
Description: Reads the PDF file at path and returns a pdf document;
  objects load when they are first used. options is an alist; the key
  password gives the user or owner password of an encrypted file (by
  default the empty password, which opens most files that only
  restrict printing or copying). A damaged cross-reference table is
  rebuilt by scanning the file. Raises an error for a file that is no
  PDF or a wrong password.
Example:
  (define doc (read-pdf "report.pdf"))
  (pdf-page-count doc) => 12
  (read-pdf "secret.pdf" '((password . "geheim")))
```

### `read-pdf-from-bytevector`

```
Syntax: (read-pdf-from-bytevector bytevector [options])
Library: (scm pdf reader)
Description: Reads a PDF from the bytes of a bytevector, like read-pdf.
Example:
  (pdf-page-count (read-pdf-from-bytevector (pdf->bytevector doc)))
```

### `read-pdf-meta`

```
Syntax: (read-pdf-meta path [options])
Library: (scm pdf reader)
Description: The properties of the PDF file at path as an alist, with
  the keys of (scm odf reader) and (scm ooxml docprops-reader) where
  they overlap: title, subject, creator (the author), keywords,
  application (the program that made the original), producer (the
  program that made the PDF), created and modified (ISO 8601), pages,
  pdf-version and encrypted. Empty and missing properties are left
  out. options as for read-pdf.
Example:
  (read-pdf-meta "report.pdf")
    => ((title . "Annual report") (creator . "Anna Muster")
        (created . "2026-03-01T10:15:00+01:00") (pages . 12)
        (pdf-version . "1.7") (encrypted . #f))
```

