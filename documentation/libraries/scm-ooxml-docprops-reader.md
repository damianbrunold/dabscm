# `(scm ooxml docprops-reader)`

Document properties reading — title, author, dates of DOCX/XLSX/PPTX

## Overview

`(scm ooxml docprops-reader)` reads the document properties of Office files
(`.docx`, `.xlsx`, `.pptx`): title, subject, author, keywords, the dates of
creation and last change and the like from `docProps/core.xml`, the
application, company and page or slide counts from `docProps/app.xml`. Only
the properties the file has are returned. `(scm ooxml docprops)` writes them.

## Common uses

```scheme
(import (scm ooxml docprops-reader))

(read-docprops "Bericht.docx")
;; => ((title . "Jahresbericht") (creator . "Anna Muster")
;;     (created . "2026-11-30T08:00:00Z") (application . "Microsoft Office Word"))
```


## Exports

### `read-docprops`

```
Syntax: (read-docprops path)
Library: (scm ooxml docprops-reader)
Description: Reads the document properties of the Office file (.docx,
  .xlsx, .pptx) at path and returns them as an alist; only properties
  the file has are included. Keys: title, subject, creator, keywords,
  description, last-modified-by, revision, created, modified (ISO 8601
  strings as stored), category, content-status, language, last-printed
  (from docProps/core.xml) and application, company, manager, pages,
  words, slides, notes, total-time (from docProps/app.xml; the counts as
  numbers).
Example:
  (read-docprops "Bericht.docx")
  => ((title . "Jahresbericht") (creator . "Anna Muster")
      (created . "2026-11-30T08:00:00Z") (application . "Microsoft Office Word"))
```

### `read-docprops-from-bytevector`

```
Syntax: (read-docprops-from-bytevector bv)
Library: (scm ooxml docprops-reader)
Description: Like read-docprops, for the bytes of an Office file in the
  bytevector bv (through a temporary file).
Example:
  (assq 'title (read-docprops-from-bytevector bytes))
```

