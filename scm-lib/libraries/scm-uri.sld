(define-library (scm uri)
  (import (scheme base)
          (scm core))
  (export alist->query-string
          percent-decode
          percent-encode
          query-string->alist
          uri->string
          uri-build
          uri-fragment
          uri-host
          uri-parse
          uri-password
          uri-path
          uri-path-segments
          uri-port
          uri-query
          uri-query-alist
          uri-resolve
          uri-scheme
          uri-user
          uri-userinfo
          uri?)
  (begin

    (define (hex-digit? c)
      (or (and (char>=? c #\0) (char<=? c #\9))
          (and (char>=? c #\a) (char<=? c #\f))
          (and (char>=? c #\A) (char<=? c #\F))))

    (define (hex-value c)
      (cond ((and (char>=? c #\0) (char<=? c #\9))
             (- (char->integer c) (char->integer #\0)))
            ((and (char>=? c #\a) (char<=? c #\f))
             (+ 10 (- (char->integer c) (char->integer #\a))))
            ((and (char>=? c #\A) (char<=? c #\F))
             (+ 10 (- (char->integer c) (char->integer #\A))))
            (else (error "percent-decode: not a hex digit" c))))

    (define (unreserved? c)
      (or (and (char>=? c #\a) (char<=? c #\z))
          (and (char>=? c #\A) (char<=? c #\Z))
          (and (char>=? c #\0) (char<=? c #\9))
          (char=? c #\-)
          (char=? c #\_)
          (char=? c #\.)
          (char=? c #\~)))

    (define hex-digits "0123456789ABCDEF")

    (define (write-hex-byte n out)
      (write-char #\% out)
      (write-char (string-ref hex-digits (quotient n 16)) out)
      (write-char (string-ref hex-digits (modulo n 16)) out))

    (define (percent-encode s)
      "Syntax: (percent-encode s)
Library: (scm uri)
Description: Encodes string s as UTF-8 and percent-escapes every byte
  outside the RFC 3986 unreserved set (A-Z a-z 0-9 - _ . ~). Suitable for
  building query values and path segments.
Example:
  (percent-encode \"a b/c\") => \"a%20b%2Fc\"
  (percent-encode \"hello\") => \"hello\""
      (let* ((bv (string->utf8 s))
             (n (bytevector-length bv))
             (out (open-output-string)))
        (let loop ((i 0))
          (cond ((= i n) (get-output-string out))
                (else (let* ((b (bytevector-u8-ref bv i))
                             (c (integer->char b)))
                        (cond ((and (< b 128) (unreserved? c))
                               (write-char c out))
                              (else (write-hex-byte b out)))
                        (loop (+ i 1))))))))

    (define (percent-decode s . opt)
      "Syntax: (percent-decode s [plus-as-space?])
Library: (scm uri)
Description: Decodes percent-escaped UTF-8 in s. When plus-as-space? is
  true (the default), '+' is treated as space — appropriate for
  application/x-www-form-urlencoded bodies and query strings. Pass #f to
  preserve '+' literally (e.g. for URL path segments).
Example:
  (percent-decode \"a%20b\") => \"a b\"
  (percent-decode \"a+b\") => \"a b\"
  (percent-decode \"a+b\" #f) => \"a+b\""
      (let* ((plus-as-space? (if (null? opt) #t (car opt)))
             (n (string-length s))
             ;; the UTF-8 length of s bounds the decoded length: an escape
             ;; gives one byte for three, any other character its own bytes
             (bv (make-bytevector (bytevector-length (string->utf8 s)) 0)))
        (let loop ((i 0) (j 0))
          (cond ((= i n) (utf8->string bv 0 j))
                ((and (char=? (string-ref s i) #\%)
                      (< (+ i 2) n)
                      (hex-digit? (string-ref s (+ i 1)))
                      (hex-digit? (string-ref s (+ i 2))))
                 (bytevector-u8-set! bv j
                                     (+
                                      (* 16
                                         (hex-value (string-ref s (+ i 1))))
                                      (hex-value (string-ref s (+ i 2)))))
                 (loop (+ i 3) (+ j 1)))
                ((and plus-as-space? (char=? (string-ref s i) #\+))
                 (bytevector-u8-set! bv j 32)
                 (loop (+ i 1) (+ j 1)))
                (else (let ((c (string-ref s i)))
                        (cond ((< (char->integer c) 128)
                               (bytevector-u8-set! bv j (char->integer c))
                               (loop (+ i 1) (+ j 1)))
                              (else (let ((cb (string->utf8 (string c))))
                                      (let copy ((k 0) (j j))
                                        (cond
                                         ((= k (bytevector-length cb))
                                          (loop (+ i 1) j))
                                         (else
                                          (bytevector-u8-set!
                                           bv
                                           j
                                           (bytevector-u8-ref cb k))
                                          (copy (+ k 1) (+ j 1))))))))))))))

    ;; --- URIs (RFC 3986) ---------------------------------------------

    ;; The components as they are written (percent-escapes kept), #f for
    ;; an absent one: a URI without "//" has no host; "?" alone gives the
    ;; query "". The scheme is in lower case, the brackets of an IPv6 host
    ;; are dropped, the port is a number.
    (define-record-type <uri>
      (make-uri scheme userinfo host port path query fragment)
      uri?
      (scheme uri-scheme)
      (userinfo uri-userinfo)
      (host uri-host)
      (port uri-port)
      (path uri-path)
      (query uri-query)
      (fragment uri-fragment))

    (define (index-of s chars start)
      (let loop ((i start))
        (cond ((= i (string-length s)) #f)
              ((memv (string-ref s i) chars) i)
              (else (loop (+ i 1))))))

    (define (last-index-of s c start end)
      (let loop ((i (- end 1)))
        (cond ((< i start) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (- i 1))))))

    (define (scheme-char? c first?)
      (or (and (char>=? c #\a) (char<=? c #\z))
          (and (char>=? c #\A) (char<=? c #\Z))
          (and (not first?)
               (or (and (char>=? c #\0) (char<=? c #\9))
                   (memv c '(#\+ #\- #\.))))))

    (define (string-downcase-ascii s)
      (let ((out (string-copy s)))
        (do ((i 0 (+ i 1))) ((= i (string-length out)) out)
          (let ((c (string-ref out i)))
            (when (and (char>=? c #\A) (char<=? c #\Z))
              (string-set! out i
                           (integer->char (+ (char->integer c) 32))))))))

    (define (uri-parse s)
      "Syntax: (uri-parse string)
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
  (define u (uri-parse \"https://ada@example.com:8443/a/b?x=1#top\"))
  (uri-host u) => \"example.com\"
  (uri-port u) => 8443
  (uri-query-alist u) => ((\"x\" . \"1\"))"
      (string-for-each (lambda (c)
                         (when (or (char<=? c #\space) (char=? c #\x7F))
                           (error
                            "uri-parse: white space or a control character in"
                            s)))
                       s)
      (let* ((n (string-length s))
             (colon (index-of s '(#\: #\/ #\? #\#) 0))
             (scheme (and colon
                          (> colon 0)
                          (char=? (string-ref s colon) #\:)
                          (scheme-char? (string-ref s 0) #t)
                          (let loop ((i 1))
                            (or (= i colon)
                                (and (scheme-char? (string-ref s i) #f)
                                     (loop (+ i 1)))))
                          (string-downcase-ascii (substring s 0 colon))))
             (rest (if scheme (+ colon 1) 0))
             (auth? (and (<= (+ rest 2) n)
                         (string=? (substring s rest (+ rest 2)) "//")))
             (auth-end (if auth?
                           (or (index-of s '(#\/ #\? #\#) (+ rest 2)) n)
                           rest))
             (path-end (or (index-of s '(#\? #\#) auth-end) n))
             (hash (index-of s '(#\#) path-end))
             (query (and (< path-end n)
                         (char=? (string-ref s path-end) #\?)
                         (substring s (+ path-end 1) (or hash n))))
             (fragment (and hash (substring s (+ hash 1) n)))
             (path (substring s auth-end path-end)))
        (if (not auth?)
            (make-uri scheme #f #f #f path query fragment)
            (let* ((a-start (+ rest 2))
                   (at (last-index-of s #\@ a-start auth-end))
                   (userinfo (and at (substring s a-start at)))
                   (h-start (if at (+ at 1) a-start)))
              (let-values (((host port-text)
                            (if (and (< h-start auth-end)
                                     (char=? (string-ref s h-start) #\[))
                                (let
                                    ((close
                                      (last-index-of s #\] h-start auth-end)))
                                  (unless close
                                    (error "uri-parse: unclosed [ in" s))
                                  (values
                                   (substring s (+ h-start 1) close)
                                   (and
                                    (< (+ close 1) auth-end)
                                    (char=? (string-ref s (+ close 1)) #\:)
                                    (substring s (+ close 2) auth-end))))
                                (let
                                    ((c
                                      (last-index-of s #\: h-start auth-end)))
                                  (values
                                   (substring s h-start (or c auth-end))
                                   (and c (substring s (+ c 1) auth-end)))))))
                (let ((port (cond ((or (not port-text)
                                       (string=? port-text ""))
                                   #f)
                                  ((let loop ((i 0))
                                     (or
                                      (= i (string-length port-text))
                                      (and
                                       (char-numeric?
                                        (string-ref port-text i))
                                       (loop (+ i 1)))))
                                   (string->number port-text))
                                  (else (error "uri-parse: bad port in" s)))))
                  (make-uri scheme userinfo host port path query
                            fragment)))))))

    (define (char-numeric? c) (and (char>=? c #\0) (char<=? c #\9)))

    (define (as-uri x who)
      (cond ((uri? x) x)
            ((string? x) (uri-parse x))
            (else (error (string-append who ": expected a URI") x))))

    (define (userinfo-part u which)
      (let ((ui (uri-userinfo (as-uri u "uri-user"))))
        (and ui
             (let ((c (index-of ui '(#\:) 0)))
               (case which
                 ((user) (percent-decode (if c (substring ui 0 c) ui) #f))
                 (else (and c
                            (percent-decode
                             (substring ui (+ c 1) (string-length ui))
                             #f))))))))

    (define (uri-user u)
      "Syntax: (uri-user uri)
Library: (scm uri)
Description: The user name of the userinfo of uri (a uri record or a
  string), decoded, or #f.
Example: (uri-user \"postgres://alice:s%40cret@db/shop\") => \"alice\""
      (userinfo-part u 'user))

    (define (uri-password u)
      "Syntax: (uri-password uri)
Library: (scm uri)
Description: The password of the userinfo of uri (a uri record or a
  string; after the first :), decoded, or #f.
Example: (uri-password \"postgres://alice:s%40cret@db/shop\") => \"s@cret\""
      (userinfo-part u 'password))

    (define (split-string s c)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((char=? (string-ref s i) c)
               (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
              (else (loop (+ i 1) start acc)))))

    (define (uri-path-segments u)
      "Syntax: (uri-path-segments uri)
Library: (scm uri)
Description: The segments of the path of uri (a uri record or a string),
  decoded (+ stays +); the empty segment before the first / of an
  absolute path is left out, so \"/a/b/\" gives (\"a\" \"b\" \"\").
Example: (uri-path-segments \"https://x/files/a%20b/c\") => (\"files\" \"a b\" \"c\")"
      (let* ((p (uri-path (as-uri u "uri-path-segments")))
             (p (if (and (> (string-length p) 0)
                         (char=? (string-ref p 0) #\/))
                    (substring p 1 (string-length p))
                    p)))
        (if (string=? p "")
            '()
            (map (lambda (seg) (percent-decode seg #f))
                 (split-string p #\/)))))

    (define (query-string->alist q)
      "Syntax: (query-string->alist string)
Library: (scm uri)
Description: The pairs of a query string (or a form body) name=value&...
  as an alist of decoded strings, in order; + is a space. A name without
  = has the value \"\"; empty pieces are left out.
Example: (query-string->alist \"q=a+b&lang=de&x\") => ((\"q\" . \"a b\") (\"lang\" . \"de\") (\"x\" . \"\"))"
      (let loop ((parts (if (string=? q "") '() (split-string q #\&)))
                 (acc '()))
        (cond ((null? parts) (reverse acc))
              ((string=? (car parts) "") (loop (cdr parts) acc))
              (else (let ((eq (index-of (car parts) '(#\=) 0)))
                      (loop (cdr parts)
                            (cons (if eq
                                      (cons
                                       (percent-decode
                                        (substring (car parts) 0 eq))
                                       (percent-decode
                                        (substring
                                         (car parts)
                                         (+ eq 1)
                                         (string-length (car parts)))))
                                      (cons (percent-decode (car parts)) ""))
                                  acc)))))))

    (define (uri-query-alist u)
      "Syntax: (uri-query-alist uri)
Library: (scm uri)
Description: The query of uri (a uri record or a string) decoded as by
  query-string->alist; () without a query.
Example: (uri-query-alist \"/search?q=scheme&page=2\") => ((\"q\" . \"scheme\") (\"page\" . \"2\"))"
      (let ((q (uri-query (as-uri u "uri-query-alist"))))
        (if q (query-string->alist q) '())))

    (define (alist->query-string alist)
      "Syntax: (alist->query-string alist)
Library: (scm uri)
Description: A query string from an alist of (name . value): both
  percent-encoded, pairs joined with &. A value may be a string, a
  number or a symbol; #f gives the name alone.
Example: (alist->query-string '((\"q\" . \"a b\") (\"page\" . 2))) => \"q=a%20b&page=2\""
      (let loop ((l alist) (acc '()))
        (if (null? l)
            (join (reverse acc) "&")
            (let* ((name (->string (caar l) "alist->query-string"))
                   (v (cdar l)))
              (loop (cdr l)
                    (cons (if v
                              (string-append
                               (percent-encode name)
                               "="
                               (percent-encode
                                (->string v "alist->query-string")))
                              (percent-encode name))
                          acc))))))

    (define (->string x who)
      (cond ((string? x) x)
            ((number? x) (number->string x))
            ((symbol? x) (symbol->string x))
            (else (error (string-append who
                                        ": not a string, number or symbol")
                         x))))

    (define (join strings sep)
      (if (null? strings)
          ""
          (let loop ((l (cdr strings))
                     (acc (car strings)))
            (if (null? l)
                acc
                (loop (cdr l) (string-append acc sep (car l)))))))

    (define (host->string h)
      (if (index-of h '(#\:) 0) (string-append "[" h "]") h))

    (define (uri->string u)
      "Syntax: (uri->string uri)
Library: (scm uri)
Description: The text of the uri record u: scheme, authority (userinfo,
  host, port), path, query and fragment as they are in it.
Example: (uri->string (uri-parse \"HTTP://example.com/a?b#c\")) => \"http://example.com/a?b#c\""
      (string-append (if (uri-scheme u) (string-append (uri-scheme u) ":") "")
                     (if (uri-host u)
                         (string-append
                          "//"
                          (if (uri-userinfo u)
                              (string-append (uri-userinfo u) "@")
                              "")
                          (host->string (uri-host u))
                          (if (uri-port u)
                              (string-append ":"
                                             (number->string (uri-port u)))
                              ""))
                         "")
                     (uri-path u)
                     (if (uri-query u) (string-append "?" (uri-query u)) "")
                     (if (uri-fragment u)
                         (string-append "#" (uri-fragment u))
                         "")))

    (define (uri-build parts)
      "Syntax: (uri-build alist)
Library: (scm uri)
Description: A URI string from its parts, given in alist with the keys
  scheme, user, password, host, port, path, query and fragment (all
  optional). user, password and fragment are encoded; path is a string
  used as it is, or a list of segments, which are encoded and joined
  with / after a leading /; query is a string used as it is, or an alist
  for alist->query-string.
Example:
  (uri-build '((scheme . \"https\") (host . \"example.com\")
               (path \"docs\" \"a b\") (query (\"q\" . \"x y\"))))
    => \"https://example.com/docs/a%20b?q=x%20y\""
      (define (get k) (let ((e (assq k parts))) (and e (cdr e))))
      (let* ((user (get 'user))
             (password (get 'password))
             (path (get 'path))
             (query (get 'query))
             (fragment (get 'fragment)))
        (uri->string (make-uri (get 'scheme)
                               (and user
                                    (string-append
                                     (percent-encode user)
                                     (if
                                      password
                                      (string-append
                                       ":"
                                       (percent-encode password))
                                      "")))
                               (get 'host)
                               (get 'port)
                               (cond ((not path) "")
                                     ((string? path) path)
                                     (else
                                      (apply
                                       string-append
                                       (map
                                        (lambda (seg)
                                          (string-append
                                           "/"
                                           (percent-encode seg)))
                                        path))))
                               (cond ((not query) #f)
                                     ((string? query) query)
                                     (else (alist->query-string query)))
                               (and fragment (percent-encode fragment))))))

    ;; RFC 3986 5.2.4
    (define (remove-dot-segments path)
      (let loop ((in path) (out '()))
        (cond ((string=? in "") (apply string-append (reverse out)))
              ((prefix? "../" in)
               (loop (substring in 3 (string-length in)) out))
              ((prefix? "./" in)
               (loop (substring in 2 (string-length in)) out))
              ((prefix? "/./" in)
               (loop (substring in 2 (string-length in)) out))
              ((string=? in "/.") (loop "/" out))
              ((prefix? "/../" in)
               (loop (substring in 3 (string-length in))
                     (if (pair? out) (cdr out) out)))
              ((string=? in "/..") (loop "/" (if (pair? out) (cdr out) out)))
              ((or (string=? in ".") (string=? in "..")) (loop "" out))
              (else
               ;; the first segment, with its leading /
               (let
                   ((end (or (index-of in
                                       '(#\/)
                                       (if (char=? (string-ref in 0) #\/)
                                           1
                                           0))
                             (string-length in))))
                 (loop (substring in end (string-length in))
                       (cons (substring in 0 end) out)))))))

    (define (prefix? p s)
      (and (<= (string-length p) (string-length s))
           (string=? (substring s 0 (string-length p)) p)))

    (define (uri-resolve base ref)
      "Syntax: (uri-resolve base reference)
Library: (scm uri)
Description: The URI a relative reference stands for in a document at
  base (RFC 3986, 5.2), as a string; base and reference are uri records
  or strings. . and .. segments are removed.
Example:
  (uri-resolve \"https://example.com/a/b/c\" \"../d?x=1\") => \"https://example.com/a/d?x=1\"
  (uri-resolve \"https://example.com/a/b\" \"//cdn.example.com/s.js\") => \"https://cdn.example.com/s.js\""
      (let ((b (as-uri base "uri-resolve"))
            (r (as-uri ref "uri-resolve")))
        (uri->string (cond ((uri-scheme r)
                            (make-uri (uri-scheme r)
                                      (uri-userinfo r)
                                      (uri-host r)
                                      (uri-port r)
                                      (remove-dot-segments (uri-path r))
                                      (uri-query r)
                                      (uri-fragment r)))
                           ((uri-host r)
                            (make-uri (uri-scheme b)
                                      (uri-userinfo r)
                                      (uri-host r)
                                      (uri-port r)
                                      (remove-dot-segments (uri-path r))
                                      (uri-query r)
                                      (uri-fragment r)))
                           (else (let-values
                                     (((path query)
                                       (cond
                                        ((string=? (uri-path r) "")
                                         (values
                                          (uri-path b)
                                          (or (uri-query r) (uri-query b))))
                                        ((prefix? "/" (uri-path r))
                                         (values
                                          (remove-dot-segments (uri-path r))
                                          (uri-query r)))
                                        (else
                                         (values
                                          (remove-dot-segments
                                           (if
                                            (and (uri-host b)
                                                 (string=? (uri-path b) ""))
                                            (string-append "/" (uri-path r))
                                            (let
                                                ((slash
                                                  (last-index-of
                                                   (uri-path b)
                                                   #\/
                                                   0
                                                   (string-length
                                                    (uri-path b)))))
                                              (string-append
                                               (if
                                                slash
                                                (substring (uri-path b)
                                                           0
                                                           (+ slash 1))
                                                "")
                                               (uri-path r)))))
                                          (uri-query r))))))
                                   (make-uri (uri-scheme b)
                                             (uri-userinfo b)
                                             (uri-host b)
                                             (uri-port b)
                                             path
                                             query
                                             (uri-fragment r))))))))))
