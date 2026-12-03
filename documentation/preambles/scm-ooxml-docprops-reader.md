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
