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
