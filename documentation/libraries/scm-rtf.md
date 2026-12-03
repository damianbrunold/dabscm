# `(scm rtf)`

RTF reading — text, HTML encapsulated by Outlook, compressed RTF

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


## Exports

### `rtf->text`

```
Syntax: (rtf->text rtf)
Library: (scm rtf)
Description: Returns the text of the RTF document rtf (a bytevector, or
  a string of its characters): paragraphs and line breaks as newlines
  (at most one empty line in a row), tabs and table cells as tabs,
  \'xx and \uN characters decoded with the document's code page, and
  the destinations without text (fonts, colours, styles, pictures,
  objects, document info, field instructions) left out. RTF made from
  HTML gives the text of its HTML parts as written in the RTF.
Example:
  (rtf->text "{\\rtf1\\ansi\\ansicpg1252 Gr\\'fc\\'dfe\\par Welt}")
  => "Grüße\nWelt"
```

### `rtf-decompress`

```
Syntax: (rtf-decompress bytevector)
Library: (scm rtf)
Description: Unpacks compressed RTF (the PR_RTF_COMPRESSED property of
  Outlook messages, MS-OXRTFCP) and returns the RTF as a bytevector. Both
  the compressed (LZFu) and the uncompressed (MELA) form are read.
  Raises an error on other input.
Example:
  (rtf->text (rtf-decompress (msg-property msg #x1009)))
```

### `rtf-html`

```
Syntax: (rtf-html rtf)
Library: (scm rtf)
Description: Returns the HTML that the RTF document rtf (a bytevector or
  string) encapsulates, as Outlook stores HTML mail in compressed RTF
  (\fromhtml1, MS-OXRTFEX), or #f if rtf was not made from HTML. Turn it
  into text with html->text from (scm html parser).
Example:
  (rtf-html "{\\rtf1\\ansi\\fromhtml1 {\\*\\htmltag <p>}Hi{\\*\\htmltag </p>}}")
  => "<p>Hi</p>"
```

