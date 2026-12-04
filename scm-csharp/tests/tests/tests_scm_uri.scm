(import (scheme base)
        (scm test)
        (scm uri))

(test-runner-factory scm-test-runner)

(test-begin "scm-uri")

(test-group "percent-encode"
  (test-equal "" (percent-encode ""))
  (test-equal "hello" (percent-encode "hello"))
  (test-equal "a%20b" (percent-encode "a b"))
  (test-equal "a%2Fb" (percent-encode "a/b"))
  (test-equal "a%2Bb" (percent-encode "a+b"))
  (test-equal "a%26b%3Dc" (percent-encode "a&b=c"))
  ;; unreserved set stays literal
  (test-equal "AZaz09-_.~" (percent-encode "AZaz09-_.~"))
  ;; non-ASCII gets UTF-8-encoded then percent-escaped
  (test-equal "%C3%A4" (percent-encode "ä")))

(test-group "percent-decode"
  (test-equal "" (percent-decode ""))
  (test-equal "a b" (percent-decode "a%20b"))
  (test-equal "a/b" (percent-decode "a%2Fb"))
  ;; '+' is treated as space by default (form-urlencoded)
  (test-equal "a b" (percent-decode "a+b"))
  (test-equal "a+b" (percent-decode "a+b" #f))
  ;; lowercase hex is also accepted
  (test-equal "a/b" (percent-decode "a%2fb"))
  (test-equal "ä" (percent-decode "%C3%A4"))
  ;; non-ASCII characters left as they are (they used to overflow the
  ;; buffer, which was sized by the number of characters)
  (test-equal "Ölbäume" (percent-decode "Ölbäume" #f))
  (test-equal "Ölbäume ä" (percent-decode "%C3%96lbäume+%C3%A4"))
  (test-equal "日本語 x" (percent-decode "日本語%20x"))
  ;; malformed % at end is passed through literally
  (test-equal "a%" (percent-decode "a%")))

(test-group "percent-roundtrip"
  (test-equal "hello world" (percent-decode (percent-encode "hello world")))
  (test-equal "a/b?c=d&e=f" (percent-decode (percent-encode "a/b?c=d&e=f")))
  (test-equal "Grüße" (percent-decode (percent-encode "Grüße"))))

;; --- uri-parse and friends -------------------------------------------------

(test-group "uri-parse"
  (let
      ((u (uri-parse
           "HTTPS://Ada:pa%40ss@example.com:8443/a/b%20c/?q=x+y&z=%26#top")))
    (test-assert (uri? u))
    (test-equal "https" (uri-scheme u))
    (test-equal "Ada:pa%40ss" (uri-userinfo u))
    (test-equal "Ada" (uri-user u))
    (test-equal "pa@ss" (uri-password u))
    (test-equal "example.com" (uri-host u))
    (test-equal 8443 (uri-port u))
    (test-equal "/a/b%20c/" (uri-path u))
    (test-equal "q=x+y&z=%26" (uri-query u))
    (test-equal "top" (uri-fragment u))
    (test-equal '("a" "b c" "") (uri-path-segments u))
    (test-equal '(("q" . "x y") ("z" . "&")) (uri-query-alist u))
    (test-equal
     "https://Ada:pa%40ss@example.com:8443/a/b%20c/?q=x+y&z=%26#top"
     (uri->string u)))
  (let ((u (uri-parse "http://[2001:db8::1]:8080/")))
    (test-equal "2001:db8::1" (uri-host u))
    (test-equal 8080 (uri-port u))
    (test-equal "http://[2001:db8::1]:8080/" (uri->string u)))
  ;; parts that are not there are #f; "?" alone is an empty query
  (test-equal '("mailto" #f #f "a@b.c" #f #f)
              (let ((u (uri-parse "mailto:a@b.c")))
                (list (uri-scheme u)
                      (uri-host u)
                      (uri-port u)
                      (uri-path u)
                      (uri-query u)
                      (uri-fragment u))))
  (test-equal '("file" "" "/etc/hosts")
              (let ((u (uri-parse "file:///etc/hosts")))
                (list (uri-scheme u) (uri-host u) (uri-path u))))
  (test-equal '(#f #f "/rel/path" "")
              (let ((u (uri-parse "/rel/path?")))
                (list (uri-scheme u)
                      (uri-host u)
                      (uri-path u)
                      (uri-query u))))
  (test-equal '("urn" "isbn:0451450523")
              (let ((u (uri-parse "urn:isbn:0451450523")))
                (list (uri-scheme u) (uri-path u))))
  (test-equal #f (uri-port (uri-parse "http://host:/p")))
  (test-equal #f (uri-user "http://example.com/"))
  (test-equal #f (uri-password "http://ada@example.com/"))
  (test-equal '() (uri-query-alist "http://example.com/"))
  (test-error (uri-parse "http://a b/"))
  (test-error (uri-parse "http://host:80x/"))
  (test-error (uri-parse "http://[::1/")))

(test-group "query strings"
  (test-equal '(("q" . "a b") ("lang" . "de") ("x" . "") ("é" . "1"))
              (query-string->alist "q=a+b&lang=de&&x&%C3%A9=1"))
  (test-equal '() (query-string->alist ""))
  (test-equal "q=a%20b&page=2&flag&s=x"
              (alist->query-string '(("q" . "a b")
                                     ("page" . 2)
                                     ("flag" . #f)
                                     (s . x))))
  (test-equal '(("q" . "a b&c"))
              (query-string->alist (alist->query-string '(("q" . "a b&c"))))))

(test-group "uri-build"
  (test-equal "https://example.com/docs/a%20b?q=x%20y#part%201"
              (uri-build '((scheme . "https")
                           (host . "example.com")
                           (path "docs" "a b")
                           (query ("q" . "x y"))
                           (fragment . "part 1"))))
  (test-equal "postgres://al%20ice:p%40ss@db:5432/shop?sslmode=require"
              (uri-build '((scheme . "postgres")
                           (user . "al ice")
                           (password . "p@ss")
                           (host . "db")
                           (port . 5432)
                           (path "shop")
                           (query . "sslmode=require"))))
  (test-equal "/a/b" (uri-build '((path . "/a/b")))))

;; the examples of RFC 3986, 5.4
(test-group "uri-resolve"
  (for-each (lambda (c)
              (test-equal (cadr c)
                          (uri-resolve "http://a/b/c/d;p?q" (car c))))
            '(("g:h" "g:h")
              ("g" "http://a/b/c/g")
              ("./g" "http://a/b/c/g")
              ("g/" "http://a/b/c/g/")
              ("/g" "http://a/g")
              ("//g" "http://g")
              ("?y" "http://a/b/c/d;p?y")
              ("g?y" "http://a/b/c/g?y")
              ("#s" "http://a/b/c/d;p?q#s")
              ("g#s" "http://a/b/c/g#s")
              ("g?y#s" "http://a/b/c/g?y#s")
              (";x" "http://a/b/c/;x")
              ("g;x?y#s" "http://a/b/c/g;x?y#s")
              ("" "http://a/b/c/d;p?q")
              ("." "http://a/b/c/")
              ("./" "http://a/b/c/")
              (".." "http://a/b/")
              ("../g" "http://a/b/g")
              ("../.." "http://a/")
              ("../../g" "http://a/g")
              ("../../../../g" "http://a/g")
              ("/./g" "http://a/g")
              ("/../g" "http://a/g")
              ("g." "http://a/b/c/g.")
              ("..g" "http://a/b/c/..g")
              ("./../g" "http://a/b/g")
              ("./g/." "http://a/b/c/g/")
              ("g/./h" "http://a/b/c/g/h")
              ("g/../h" "http://a/b/c/h")
              ("g;x=1/../y" "http://a/b/c/y")
              ("g?y/../x" "http://a/b/c/g?y/../x")
              ("g#s/../x" "http://a/b/c/g#s/../x")
              ("http:g" "http:g")))
  (test-equal "https://cdn.example.com/s.js"
              (uri-resolve (uri-parse "https://example.com/a/b")
                           "//cdn.example.com/s.js"))
  (test-equal "http://example.com/x" (uri-resolve "http://example.com" "x")))

(test-end "scm-uri")
