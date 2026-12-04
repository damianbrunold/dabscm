## Overview

`(scm sxml)` works with whole XML documents as SXML trees: `xml->sxml`
reads them (over the pull reader of `(scm xml)`), `sxml-select` queries
them with a small part of XPath, and `sxml->xml` writes XML, escaping text
and attribute values. The tree is the one of `(scm html parser)` and
`(scm html builder)`: `(tag (@ (attr "value") ...) child ...)`, text as
strings, under `*TOP*` for a document. The accessors `sxml-attribute`,
`sxml-children`, `sxml-find`, `sxml-tag` and `sxml-text` are those of
`(scm html parser)`, so both libraries can be imported together.

## Common uses

```scheme
(import (scm sxml))

(define doc (xml->sxml "<r><i id='1'>a</i><i id='2'>b</i></r>"))
doc                                   ;; => (*TOP* (r (i (@ (id "1")) "a") (i (@ (id "2")) "b")))
(sxml-select doc "//i[@id='2']/text()")   ;; => ("b")
(sxml-select doc "r/i/@id")               ;; => ("1" "2")

(sxml->xml '(a (@ (href "x?a=1&b=2")) "<tag>"))
;; => "<a href=\"x?a=1&amp;b=2\">&lt;tag&gt;</a>"
```

Paths have steps separated by `/` (a leading `/` starts at the document),
`//` for any depth, names (`item` matches any prefix, `dc:title` only
that one), `*`, `@name`, `@*`, `text()` and `node()`, and predicates
`[2]`, `[last()]`, `[@id]`, `[@id='x']`, `[name]`, `[name='text']` and
`[text()='text']`.

`sxml->xml` takes `'((declaration . #t))` for the XML declaration and
`'((indent . 2))` for indented output (elements with text keep their
content as it is). Names are checked, and characters XML cannot hold are
an error rather than broken output. Comments and processing instructions
are written from `(*COMMENT* "text")` and `(*PI* target "text")`; reading
leaves them out.
