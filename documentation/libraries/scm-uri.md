# `(scm uri)`

URIs (RFC 3986) — parsing, building, resolving, query strings, percent-encoding

## Overview

`(scm uri)` parses, builds and resolves URIs (RFC 3986), reads and writes
query strings, and does the percent-encoding (`%XX`) they use.

## Percent-encoding

```scheme
(import (scm uri))

(percent-encode "a b/c")   ;; => "a%20b%2Fc"
(percent-decode "a%20b")   ;; => "a b"
```

`percent-encode` leaves the RFC 3986 unreserved set (`A–Z a–z 0–9 - _ . ~`)
untouched and UTF-8-encodes everything else before escaping. `percent-decode`
reverses it, and by default also treats `+` as a space (the form-urlencoded
convention); pass `#f` as a second argument to keep `+` literal.

## Parsing

`uri-parse` splits a URI, or a relative reference, into its parts. Absent parts
are `#f`; path, query and fragment keep their escapes. `uri-user`,
`uri-password`, `uri-path-segments` and `uri-query-alist` decode them:

```scheme
(define u (uri-parse "https://ada:pa%40ss@example.com:8443/a/b%20c?q=x+y#top"))
(uri-scheme u)          ;; => "https"
(uri-host u)            ;; => "example.com"
(uri-port u)            ;; => 8443
(uri-path u)            ;; => "/a/b%20c"
(uri-path-segments u)   ;; => ("a" "b c")
(uri-query-alist u)     ;; => (("q" . "x y"))
(uri-password u)        ;; => "pa@ss"
(uri->string u)         ;; the text again
```

IPv6 hosts come without their brackets (`http://[::1]:8080/` has the host
`"::1"`). Spaces, control characters and a bad port raise an error.

## Building and resolving

```scheme
(uri-build '((scheme . "https") (host . "example.com")
             (path "docs" "a b") (query ("q" . "x y"))))
;; => "https://example.com/docs/a%20b?q=x%20y"

(uri-resolve "https://example.com/a/b/c" "../d?x=1")
;; => "https://example.com/a/d?x=1"

(alist->query-string '(("q" . "a b") ("page" . 2)))   ;; => "q=a%20b&page=2"
(query-string->alist "q=a+b&page=2")                  ;; => (("q" . "a b") ("page" . "2"))
```

`uri-resolve` follows RFC 3986, section 5.2, including the removal of `.` and
`..` segments, which makes it suitable for links found in HTML pages.


## Exports

### `alist->query-string`

```
Syntax: (alist->query-string alist)
Library: (scm uri)
Description: A query string from an alist of (name . value): both
  percent-encoded, pairs joined with &. A value may be a string, a
  number or a symbol; #f gives the name alone.
Example: (alist->query-string '(("q" . "a b") ("page" . 2))) => "q=a%20b&page=2"
```

### `percent-decode`

```
Syntax: (percent-decode s [plus-as-space?])
Library: (scm uri)
Description: Decodes percent-escaped UTF-8 in s. When plus-as-space? is
  true (the default), '+' is treated as space — appropriate for
  application/x-www-form-urlencoded bodies and query strings. Pass #f to
  preserve '+' literally (e.g. for URL path segments).
Example:
  (percent-decode "a%20b") => "a b"
  (percent-decode "a+b") => "a b"
  (percent-decode "a+b" #f) => "a+b"
```

### `percent-encode`

```
Syntax: (percent-encode s)
Library: (scm uri)
Description: Encodes string s as UTF-8 and percent-escapes every byte
  outside the RFC 3986 unreserved set (A-Z a-z 0-9 - _ . ~). Suitable for
  building query values and path segments.
Example:
  (percent-encode "a b/c") => "a%20b%2Fc"
  (percent-encode "hello") => "hello"
```

### `query-string->alist`

```
Syntax: (query-string->alist string)
Library: (scm uri)
Description: The pairs of a query string (or a form body) name=value&...
  as an alist of decoded strings, in order; + is a space. A name without
  = has the value ""; empty pieces are left out.
Example: (query-string->alist "q=a+b&lang=de&x") => (("q" . "a b") ("lang" . "de") ("x" . ""))
```

### `uri->string`

```
Syntax: (uri->string uri)
Library: (scm uri)
Description: The text of the uri record u: scheme, authority (userinfo,
  host, port), path, query and fragment as they are in it.
Example: (uri->string (uri-parse "HTTP://example.com/a?b#c")) => "http://example.com/a?b#c"
```

### `uri-build`

```
Syntax: (uri-build alist)
Library: (scm uri)
Description: A URI string from its parts, given in alist with the keys
  scheme, user, password, host, port, path, query and fragment (all
  optional). user, password and fragment are encoded; path is a string
  used as it is, or a list of segments, which are encoded and joined
  with / after a leading /; query is a string used as it is, or an alist
  for alist->query-string.
Example:
  (uri-build '((scheme . "https") (host . "example.com")
               (path "docs" "a b") (query ("q" . "x y"))))
    => "https://example.com/docs/a%20b?q=x%20y"
```

### `uri-fragment`

*(no documentation)*

### `uri-host`

*(no documentation)*

### `uri-parse`

```
Syntax: (uri-parse string)
Library: (scm uri)
Description: Parses a URI or a relative reference (RFC 3986) into a uri
  record. Read its parts with uri-scheme (lower case), uri-userinfo,
  uri-user and uri-password (decoded), uri-host (without the brackets of
  an IPv6 address), uri-port (a number), uri-path, uri-query and
  uri-fragment (as written, escapes kept), uri-path-segments and
  uri-query-alist (decoded). A part that is not there is #f. Raises an
  error for white space, control characters, a bad port or an
  unclosed IPv6 bracket.
Example:
  (define u (uri-parse "https://ada@example.com:8443/a/b?x=1#top"))
  (uri-host u) => "example.com"
  (uri-port u) => 8443
  (uri-query-alist u) => (("x" . "1"))
```

### `uri-password`

```
Syntax: (uri-password uri)
Library: (scm uri)
Description: The password of the userinfo of uri (a uri record or a
  string; after the first :), decoded, or #f.
Example: (uri-password "postgres://alice:s%40cret@db/shop") => "s@cret"
```

### `uri-path`

*(no documentation)*

### `uri-path-segments`

```
Syntax: (uri-path-segments uri)
Library: (scm uri)
Description: The segments of the path of uri (a uri record or a string),
  decoded (+ stays +); the empty segment before the first / of an
  absolute path is left out, so "/a/b/" gives ("a" "b" "").
Example: (uri-path-segments "https://x/files/a%20b/c") => ("files" "a b" "c")
```

### `uri-port`

*(no documentation)*

### `uri-query`

*(no documentation)*

### `uri-query-alist`

```
Syntax: (uri-query-alist uri)
Library: (scm uri)
Description: The query of uri (a uri record or a string) decoded as by
  query-string->alist; () without a query.
Example: (uri-query-alist "/search?q=scheme&page=2") => (("q" . "scheme") ("page" . "2"))
```

### `uri-resolve`

```
Syntax: (uri-resolve base reference)
Library: (scm uri)
Description: The URI a relative reference stands for in a document at
  base (RFC 3986, 5.2), as a string; base and reference are uri records
  or strings. . and .. segments are removed.
Example:
  (uri-resolve "https://example.com/a/b/c" "../d?x=1") => "https://example.com/a/d?x=1"
  (uri-resolve "https://example.com/a/b" "//cdn.example.com/s.js") => "https://cdn.example.com/s.js"
```

### `uri-scheme`

*(no documentation)*

### `uri-user`

```
Syntax: (uri-user uri)
Library: (scm uri)
Description: The user name of the userinfo of uri (a uri record or a
  string), decoded, or #f.
Example: (uri-user "postgres://alice:s%40cret@db/shop") => "alice"
```

### `uri-userinfo`

*(no documentation)*

### `uri?`

*(no documentation)*

