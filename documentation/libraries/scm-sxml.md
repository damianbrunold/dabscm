# `(scm sxml)`

XML as SXML trees — reading documents, XPath-style queries, writing XML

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


## Exports

### `sxml->xml`

```
Syntax: (sxml->xml sxml [options])
Library: (scm sxml)
Description: Returns sxml as XML text: elements (tag (@ (attr value) ...)
  child ...), empty ones as <tag/>; strings, numbers and characters as
  escaped text; (*TOP* node ...), (*COMMENT* text) and (*PI* target text);
  lists of nodes inside an element are spliced in. Names must be XML names,
  text must not hold control characters. options is an alist:
  (declaration . #t) puts <?xml version="1.0" encoding="UTF-8"?> in
  front, (indent . 2) (or #t) indents elements that hold no text.
Example:
  (sxml->xml '(a (@ (href "x?a=1&b=2")) "<tag>"))
    => "<a href=\"x?a=1&amp;b=2\">&lt;tag&gt;</a>"
```

### `sxml-attribute`

```
Syntax: (sxml-attribute node name)
Library: (scm html parser)
Description: The value of attribute name (a symbol or string) of the
  SXML element node, or #f when it has no such attribute.
Example:
  (sxml-attribute '(a (@ (href "/x")) "z") 'href) => "/x"
  (sxml-attribute '(a "z") "href") => #f
```

### `sxml-attributes`

```
Syntax: (sxml-attributes node)
Library: (scm html parser)
Description: The attributes of the SXML element node as a list of (name
  value) lists, () when it has none.
Example:
  (sxml-attributes '(a (@ (href "/x") (id "y")) "z"))
  => ((href "/x") (id "y"))
```

### `sxml-children`

```
Syntax: (sxml-children node)
Library: (scm html parser)
Description: The children (elements and strings) of the SXML element
  node, without its attributes; () for text.
Example:
  (sxml-children '(p (@ (class "x")) "a" (b "c"))) => ("a" (b "c"))
```

### `sxml-find`

```
Syntax: (sxml-find node which)
Library: (scm html parser)
Description: The elements in node (an element or a list of nodes),
  node itself included, in document order, that which selects: which is
  a tag (symbol or string) or a predicate on elements.
Example:
  (sxml-find (html->sxml "<p>a <a href=x>b</a></p><a href=y>c</a>") 'a)
  => ((a (@ (href "x")) "b") (a (@ (href "y")) "c"))
  (sxml-find doc (lambda (e) (sxml-attribute e 'id)))
```

### `sxml-select`

```
Syntax: (sxml-select node path)
Library: (scm sxml)
Description: Returns the nodes of node (an SXML element or document) that
  path selects, in document order, as a list: elements, strings for text()
  and for attributes. path is a small part of XPath: steps separated by /,
  // before a step for all descendants, a leading / for the document's
  root; a step is a name (ns:item, or item for any prefix), *, @name, @*,
  text() or node(), with predicates [2], [last()], [@id], [@id='x'],
  [name], [name='text'] and [text()='text'].
Example:
  (sxml-select (xml->sxml "<r><i id='1'>a</i><i id='2'>b</i></r>")
               "//i[@id='2']/text()")                 => ("b")
```

### `sxml-tag`

```
Syntax: (sxml-tag node)
Library: (scm html parser)
Description: The tag of the SXML element node as a symbol, or #f when
  node is text (a string) or not an element.
Example:
  (sxml-tag '(p (@ (class "x")) "a")) => p
  (sxml-tag "a") => #f
```

### `sxml-text`

```
Syntax: (sxml-text node)
Library: (scm html parser)
Description: The text of node: a string itself, an element the text of
  all its descendants in order (without the contents of script and
  style), a list of nodes their texts joined. White space is kept as it
  is.
Example:
  (sxml-text '(p "a " (b "b") (script "x()") " c")) => "a b c"
```

### `write-sxml`

```
Syntax: (write-sxml sxml [port] [options])
Library: (scm sxml)
Description: Writes sxml as XML to port (default the current output port),
  as sxml->xml returns it.
Example:
  (write-sxml '(*TOP* (a "x")) (current-output-port) '((declaration . #t)))
```

### `xml->sxml`

```
Syntax: (xml->sxml source [options])
Library: (scm sxml)
Description: Reads an XML document, source a string or a bytevector, into
  SXML: (*TOP* root), an element is (tag (@ (attr "value") ...) child
  ...) without the (@) when it has no attributes, text is a string, and
  names are symbols of the qualified names (ns:item, also for xmlns
  declarations, which come first). Character references and CDATA become
  text; comments, processing instructions and the doctype are left out.
  Text of white space only is dropped unless options has (whitespace . #t).
Example:
  (xml->sxml "<a x='1'><b>hi</b> <c/></a>")
    => (*TOP* (a (@ (x "1")) (b "hi") (c)))
```

### `xml-file->sxml`

```
Syntax: (xml-file->sxml path [options])
Library: (scm sxml)
Description: Reads the XML file at path into SXML, as xml->sxml does.
Example:
  (sxml-select (xml-file->sxml "feed.xml") "//item/title/text()")
```

