## Overview

`(scm rtf)` reads RTF for its text:

- `rtf->text` turns an RTF document into plain text: paragraphs and line
  breaks become newlines, tabs and table cells tabs, `\'xx` and `\uN`
  characters are decoded with the document's `\ansicpg` code page, and the
  destinations without text (font and colour tables, style sheets, pictures,
  objects, document info, field instructions) are left out. It is meant for
  reading and indexing, not for keeping the layout.
- `rtf-html` recovers the HTML that Outlook stores in RTF for HTML mail
  (`\fromhtml1`, MS-OXRTFEX), or returns `#f`.
- `rtf-decompress` unpacks compressed RTF (MS-OXRTFCP, "LZFu"), the form in
  which Outlook keeps message bodies.

## Common uses

```scheme
(import (scm rtf) (scm html parser))

(rtf->text "{\\rtf1\\ansi\\ansicpg1252 Gr\\'fc\\'dfe\\par Welt}")  ; => "Grüße\nWelt"

(let* ((rtf (rtf-decompress compressed-bytes))
       (html (rtf-html rtf)))
  (if html (html->text html) (rtf->text rtf)))
```
