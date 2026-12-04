(define-library (scm yaml)
  (import (scheme base)
          (scheme char)
          (scheme inexact))
  (export yaml->string
          yaml-documents->string
          yaml-null?
          yaml-parse
          yaml-parse-all
          yaml-read
          yaml-read-all
          yaml-ref
          yaml-write)
  (begin

    ;; --------------------------------------------------------------
    ;; YAML 1.2 reading and writing, pure Scheme, with the data mapping
    ;; of (scm json simple): mappings are alists, sequences vectors,
    ;; null the symbol null.
    ;;
    ;; Reading: block and flow collections, plain, single- and double-
    ;; quoted scalars, literal and folded block scalars (chomping and
    ;; indentation indicators), comments, documents (--- and ...),
    ;; directives (skipped), anchors and aliases, the merge key <<,
    ;; tags of the core schema (!!str, !!int, ...; other tags are
    ;; dropped). Plain scalars resolve by the core schema: null, true,
    ;; false, integers (also 0o and 0x), floats (also .inf and .nan);
    ;; yes, no, on and off stay strings (that was YAML 1.1).
    ;;
    ;; Writing: block style, strings plain where that reads back the
    ;; same, else double-quoted, text with line breaks as literal
    ;; blocks.
    ;; --------------------------------------------------------------

    (define (yaml-null? x)
      "Syntax: (yaml-null? x)
Library: (scm yaml)
Description: True if x is the YAML null value, the symbol null.
Example: (yaml-null? (yaml-parse \"~\")) => #t"
      (eq? x 'null))

    (define (yaml-ref obj key . default)
      "Syntax: (yaml-ref obj key [default])
Library: (scm yaml)
Description: The value of key in obj, a parsed YAML mapping (an alist),
  or default (#f when not given) if obj is no mapping or has no such
  key. Keys are compared with equal?, so a key is usually a string.
Example:
  (yaml-ref (yaml-parse \"port: 8080\") \"port\") => 8080
  (yaml-ref (yaml-parse \"a: 1\") \"b\" 'none) => none"
      (let ((p (and (pair? obj) (pair? (car obj)) (assoc key obj))))
        (cond (p (cdr p))
              ((pair? default) (car default))
              (else #f))))

    ;; --- characters beyond U+FFFF --------------------------------------

    ;; The JVM keeps them as surrogate pairs and its integer->char refuses
    ;; them: they are made through utf8->string
    (define (code-point->string cp)
      (cond ((< cp #x80) (string (integer->char cp)))
            ((< cp #x10000)
             (if (and (>= cp #xD800) (<= cp #xDFFF))
                 (string (integer->char #xFFFD))
                 (string (integer->char cp))))
            (else (utf8->string (bytevector
                                 (+ #xF0 (quotient cp 262144))
                                 (+ #x80 (modulo (quotient cp 4096) 64))
                                 (+ #x80 (modulo (quotient cp 64) 64))
                                 (+ #x80 (modulo cp 64)))))))

    ;; --- scalar resolution (core schema) -------------------------------

    (define (digits? s start end pred)
      (and (< start end)
           (let loop ((i start))
             (or (= i end) (and (pred (string-ref s i)) (loop (+ i 1)))))))

    (define (dec? c) (and (char>=? c #\0) (char<=? c #\9)))
    (define (oct? c) (and (char>=? c #\0) (char<=? c #\7)))
    (define (hex? c)
      (or (dec? c)
          (and (char>=? c #\a) (char<=? c #\f))
          (and (char>=? c #\A) (char<=? c #\F))))

    ;; The integer s means, or #f
    (define (parse-int s)
      (let* ((n (string-length s))
             (sign (and (> n 0) (memv (string-ref s 0) '(#\+ #\-))))
             (start (if sign 1 0))
             (neg? (and sign (char=? (string-ref s 0) #\-))))
        (define (signed v) (if neg? (- v) v))
        (cond ((and (not sign)
                    (> n 2)
                    (string=? (substring s 0 2) "0o")
                    (digits? s 2 n oct?))
               (string->number (substring s 2 n) 8))
              ((and (not sign)
                    (> n 2)
                    (string=? (substring s 0 2) "0x")
                    (digits? s 2 n hex?))
               (string->number (substring s 2 n) 16))
              ((digits? s start n dec?)
               (signed (string->number (substring s start n) 10)))
              (else #f))))

    ;; The float s means, or #f: [-+]? (.d+ | d+(.d*)?) ([eE][-+]?d+)?,
    ;; .inf, .nan
    (define (parse-float s)
      (let* ((n (string-length s))
             (sign (and (> n 0) (memv (string-ref s 0) '(#\+ #\-))))
             (start (if sign 1 0))
             (neg? (and sign (char=? (string-ref s 0) #\-)))
             (body (substring s start n)))
        (cond ((member body '(".inf" ".Inf" ".INF"))
               (if neg? (- (/ 1.0 0.0)) (/ 1.0 0.0)))
              ((and (not sign) (member body '(".nan" ".NaN" ".NAN")))
               (- (/ 0.0 0.0) (/ 0.0 0.0)))
              (else (let* ((m (string-length body))
                           (int-end (let loop ((i 0))
                                      (if
                                       (and (< i m)
                                            (dec? (string-ref body i)))
                                       (loop (+ i 1))
                                       i)))
                           (frac-end (if
                                      (and
                                       (< int-end m)
                                       (char=? (string-ref body int-end) #\.))
                                      (let loop ((i (+ int-end 1)))
                                        (if
                                         (and (< i m)
                                              (dec? (string-ref body i)))
                                         (loop (+ i 1))
                                         i))
                                      int-end))
                           (has-int? (> int-end 0))
                           (has-frac? (> frac-end (+ int-end 1)))
                           (exp-ok? (or
                                     (= frac-end m)
                                     (and
                                      (memv (string-ref body frac-end)
                                            '(#\e #\E))
                                      (let ((e (+ frac-end 1)))
                                        (digits?
                                         body
                                         (if
                                          (and
                                           (< e m)
                                           (memv (string-ref body e)
                                                 '(#\+ #\-)))
                                          (+ e 1)
                                          e)
                                         m
                                         dec?))))))
                      (and (or has-int? has-frac?)
                           exp-ok?
                           ;; an integer is not a float
                           (or (> frac-end int-end) (< frac-end m))
                           (let* ((mant
                                   (string-append
                                    (if has-int?
                                        (substring body 0 int-end)
                                        "0")
                                    "."
                                    (if
                                     has-frac?
                                     (substring body (+ int-end 1) frac-end)
                                     "0")))
                                  (expo
                                   (if (< frac-end m)
                                       (string-append
                                        "e"
                                        (substring body (+ frac-end 1) m))
                                       ""))
                                  (v (string->number
                                      (string-append mant expo))))
                             (and v
                                  (let ((x (inexact v)))
                                    (if neg? (- x) x))))))))))

    ;; A plain scalar's value by the core schema
    (define (resolve-plain s)
      (cond ((member s '("" "~" "null" "Null" "NULL")) 'null)
            ((member s '("true" "True" "TRUE")) #t)
            ((member s '("false" "False" "FALSE")) #f)
            ((parse-int s) => (lambda (v) v))
            ((parse-float s) => (lambda (v) v))
            (else s)))

    ;; A scalar's value: text, its style (plain or quoted) and tag (a
    ;; string such as "tag:yaml.org,2002:int", or #f)
    (define (resolve-scalar text plain? tag fail)
      (define (core name) (string-append "tag:yaml.org,2002:" name))
      (cond ((not tag) (if plain? (resolve-plain text) text))
            ((string=? tag (core "str")) text)
            ((string=? tag "!") text)
            ((string=? tag (core "null")) 'null)
            ((string=? tag (core "bool"))
             (let ((v (resolve-plain text)))
               (if (boolean? v) v (fail "not a boolean" text))))
            ((string=? tag (core "int"))
             (or (parse-int text) (fail "not an integer" text)))
            ((string=? tag (core "float"))
             (or (parse-float text)
                 (let ((i (parse-int text))) (and i (inexact i)))
                 (fail "not a float" text)))
            ;; tags of other kinds are dropped
            (else (if plain? (resolve-plain text) text))))

    ;; --- the parser --------------------------------------------------------

    (define (normalize-input s)
      ;; CR LF and CR become LF; a byte order mark goes
      (let ((out (open-output-string))
            (n (string-length s)))
        (let loop
            ((i (if (and (> n 0) (char=? (string-ref s 0) #\xFEFF)) 1 0)))
          (when (< i n)
            (let ((c (string-ref s i)))
              (cond ((char=? c #\return)
                     (write-char #\newline out)
                     (loop (if (and (< (+ i 1) n)
                                    (char=? (string-ref s (+ i 1)) #\newline))
                               (+ i 2)
                               (+ i 1))))
                    (else (write-char c out) (loop (+ i 1)))))))
        (get-output-string out)))

    ;; The documents of the YAML text s, as a list of values
    (define (parse-stream text)
      (define s (normalize-input text))
      (define n (string-length s))
      (define pos 0)
      (define anchors '())
      (define tag-handles '())

      (define (ch i) (if (< i n) (string-ref s i) #\x0))
      (define (eof? i) (>= i n))

      (define (column i)
        (let loop ((j i))
          (if (and (> j 0) (not (char=? (string-ref s (- j 1)) #\newline)))
              (loop (- j 1))
              (- i j))))

      (define (line-of i)
        (let loop ((j 0) (line 1))
          (cond ((>= j i) line)
                ((char=? (string-ref s j) #\newline)
                 (loop (+ j 1) (+ line 1)))
                (else (loop (+ j 1) line)))))

      (define (fail msg . irritants)
        (apply error
               (string-append "yaml: line "
                              (number->string (line-of pos))
                              ", column "
                              (number->string (+ 1 (column pos)))
                              ": "
                              msg)
               irritants))

      (define (space? c) (or (char=? c #\space) (char=? c #\tab)))
      (define (ws-or-end? i)
        (or (eof? i) (space? (ch i)) (char=? (ch i) #\newline)))
      (define (flow-indicator? c) (memv c '(#\, #\[ #\] #\{ #\})))

      (define (skip-spaces!)
        (let loop ()
          (when (and (not (eof? pos)) (space? (ch pos)))
            (set! pos (+ pos 1))
            (loop))))

      ;; a comment from here to the end of the line (not the line break)
      (define (skip-comment!)
        (when (and (not (eof? pos)) (char=? (ch pos) #\#))
          (let loop ()
            (when (and (not (eof? pos)) (not (char=? (ch pos) #\newline)))
              (set! pos (+ pos 1))
              (loop)))))

      ;; spaces, comments and line breaks: to the next content, or the end.
      ;; Indentation is spaces: a line of content that starts with a tab is
      ;; an error (a tab after the indentation separates).
      (define (skip-blank-lines!)
        (let loop ((line-start? #f))
          (let ((start pos))
            (skip-spaces!)
            (when
                (and line-start?
                     (not (eof? pos))
                     (not (memv (ch pos) '(#\newline #\#)))
                     (< start pos)
                     (char=? (ch start) #\tab))
              (fail "tabs are not allowed for indentation")))
          (skip-comment!)
          (when (and (not (eof? pos)) (char=? (ch pos) #\newline))
            (set! pos (+ pos 1))
            (loop #t))))

      (define (marker-at? i m)
        (and (= (column i) 0)
             (<= (+ i 3) n)
             (string=? (substring s i (+ i 3)) m)
             (ws-or-end? (+ i 3))))
      (define (doc-marker? i) (or (marker-at? i "---") (marker-at? i "...")))

      ;; Where block collections end: a document marker, or a directive at
      ;; the start of a line, which ends a document without "..." (as
      ;; libyaml reads it; a plain scalar cannot start with %)
      (define (boundary? i)
        (or (doc-marker? i) (and (char=? (ch i) #\%) (= (column i) 0))))

      ;; --- properties ---

      (define (read-name! start-char)
        ;; an anchor or alias name: up to space, line break or flow indicator
        (set! pos (+ pos 1))
        (let ((start pos))
          (let loop ()
            (when
                (and (not (ws-or-end? pos)) (not (flow-indicator? (ch pos))))
              (set! pos (+ pos 1))
              (loop)))
          (when (= start pos)
            (fail "a name expected after" (string start-char)))
          (substring s start pos)))

      (define (read-tag!)
        (let ((start pos))
          (set! pos (+ pos 1))
          (if (char=? (ch pos) #\<)
              ;; verbatim !<tag>
              (let loop ()
                (cond ((eof? pos) (fail "unterminated tag"))
                      ((char=? (ch pos) #\>)
                       (set! pos (+ pos 1))
                       (substring s (+ start 2) (- pos 1)))
                      (else (set! pos (+ pos 1)) (loop))))
              (begin
                (let loop ()
                  (when
                      (and (not (ws-or-end? pos))
                           (not (flow-indicator? (ch pos))))
                    (set! pos (+ pos 1))
                    (loop)))
                (expand-tag (substring s start pos))))))

      (define (expand-tag t)
        (cond ((string=? t "!") "!")
              ((and (>= (string-length t) 2)
                    (string=? (substring t 0 2) "!!"))
               (string-append (handle-prefix "!!" "tag:yaml.org,2002:")
                              (substring t 2 (string-length t))))
              (else t)))

      (define (handle-prefix handle default)
        (let ((e (assoc handle tag-handles))) (if e (cdr e) default)))

      ;; anchor and tag before a node, in either order: (values anchor tag)
      (define (read-properties!)
        (let loop ((anchor #f) (tag #f))
          (cond ((and (not (eof? pos)) (char=? (ch pos) #\&) (not anchor))
                 (let ((a (read-name! #\&)))
                   (skip-spaces!)
                   (loop a tag)))
                ((and (not (eof? pos)) (char=? (ch pos) #\!) (not tag))
                 (let ((t (read-tag!)))
                   (skip-spaces!)
                   (loop anchor t)))
                (else (values anchor tag)))))

      (define (remember! anchor value)
        (when anchor (set! anchors (cons (cons anchor value) anchors)))
        value)

      (define (alias!)
        (let* ((name (read-name! #\*))
               (e (assoc name anchors)))
          (unless e (fail "unknown alias" name))
          (cdr e)))

      ;; --- block nodes ---

      ;; The node from pos: on this line, or on the next lines indented
      ;; more than indent (as much, for a sequence that is the value of a
      ;; mapping entry: seq-ok?). Empty: null.
      ;; Was the last block node empty (no content)?
      (define last-empty? #f)

      ;; compact?: a collection may start on this line (after "- " or "? ");
      ;; after "key: " or "---" it starts on a line of its own
      (define (block-node indent seq-ok? . compact)
        (set! last-empty? #f)
        (skip-spaces!)
        (skip-comment!)
        (let* ((same-line? (not (or (eof? pos) (char=? (ch pos) #\newline))))
               (_ (unless same-line? (skip-blank-lines!)))
               ;; only spaces before the content on its line
               (line-start? (let back ((i (- pos 1)))
                              (cond ((or (< i 0) (char=? (ch i) #\newline))
                                     #t)
                                    ((char=? (ch i) #\space) (back (- i 1)))
                                    (else #f))))
               (compact? (or line-start?
                             (and (pair? compact) (car compact)))))
          (cond ((or (eof? pos) (boundary? pos)) (set! last-empty? #t) 'null)
                ((and (not same-line?)
                      (let ((c (column pos)))
                        (not (or (> c indent)
                                 (and seq-ok?
                                      (= c indent)
                                      (char=? (ch pos) #\-)
                                      (ws-or-end? (+ pos 1)))))))
                 (set! last-empty? #t)
                 'null)
                (else (let ((c (column pos)))
                        (let-values (((anchor tag) (read-properties!)))
                          (define (collection-here! what)
                            (unless (and compact? (not anchor) (not tag))
                              (fail (string-append "a " what
                                                   " cannot start on this line"))))
                          (cond
                           ;; properties alone on their line: they are the block
                           ;; node's below
                           ((and (or anchor tag)
                                 (or (eof? pos)
                                     (char=? (ch pos) #\newline)
                                     (char=? (ch pos) #\#)))
                            (let ((v (block-node indent seq-ok?)))
                              (remember!
                               anchor
                               (if (and last-empty? tag)
                                   (resolve-scalar "" #t tag fail)
                                   (tag-node v tag)))))
                           ((and (char=? (ch pos) #\-) (ws-or-end? (+ pos 1)))
                            (collection-here! "sequence")
                            (block-sequence (column pos)))
                           ((and (char=? (ch pos) #\?) (ws-or-end? (+ pos 1)))
                            (collection-here! "mapping")
                            (block-mapping (column pos) #f))
                           ((memv (ch pos) '(#\| #\>))
                            (remember! anchor
                                       (resolve-scalar (block-scalar indent)
                                                       #f
                                                       tag
                                                       fail)))
                           (else
                            ;; a scalar, flow collection or alias; followed by ": "
                            ;; it is the first key of a block mapping
                            (let* ((key-start pos)
                                   (item (inline-node indent tag)))
                              (skip-spaces!)
                              (if (and (char=? (ch pos) #\:)
                                       (ws-or-end? (+ pos 1)))
                                  (begin
                                    (unless compact?
                                      (fail
                                       "a mapping cannot start on this line"))
                                    (unless
                                        (= (line-of key-start) (line-of pos))
                                      (fail
                                       "a mapping key must be on one line"))
                                    ;; the properties were the key's
                                    (block-mapping c (remember! anchor item)))
                                  (remember! anchor item)))))))))))

      (define (tag-node v tag)
        (if (and tag (string? v)) (resolve-scalar v #f tag fail) v))

      (define (block-sequence c)
        (let loop ((items '()))
          ;; at "-" in column c
          (set! pos (+ pos 1))
          (let ((item (block-node c #f #t)))
            (skip-blank-lines!)
            (cond ((and (not (eof? pos))
                        (not (boundary? pos))
                        (= (column pos) c)
                        (char=? (ch pos) #\-)
                        (ws-or-end? (+ pos 1)))
                   (loop (cons item items)))
                  ((and (not (eof? pos))
                        (not (boundary? pos))
                        (> (column pos) c))
                   (fail "bad indentation of a sequence entry"))
                  (else (list->vector (reverse (cons item items))))))))

      ;; A block mapping in column c: first-key is the key just read (pos
      ;; at its ":"), or #f when pos is at an explicit "?".
      (define (block-mapping c first-key)
        (let loop ((entries '())
                   (key first-key)
                   (explicit? (not first-key)))
          (let* ((key (if explicit?
                          (begin
                            (set! pos (+ pos 1))
                            (block-node c #t #t))
                          key))
                 (value (if explicit?
                            (begin
                              (skip-blank-lines!)
                              (if (and (not (eof? pos))
                                       (= (column pos) c)
                                       (char=? (ch pos) #\:)
                                       (ws-or-end? (+ pos 1)))
                                  (begin
                                    (set! pos (+ pos 1))
                                    (block-node c #t #t))
                                  'null))
                            (begin
                              (set! pos (+ pos 1))
                              (block-node c #t))))
                 (entries (cons (cons key value) entries)))
            (skip-blank-lines!)
            (cond ((or (eof? pos) (boundary? pos) (< (column pos) c))
                   (finish-mapping (reverse entries)))
                  ((> (column pos) c)
                   (fail "bad indentation of a mapping entry"))
                  ((and (char=? (ch pos) #\?) (ws-or-end? (+ pos 1)))
                   (loop entries #f #t))
                  ((and (char=? (ch pos) #\-) (ws-or-end? (+ pos 1)))
                   (finish-mapping (reverse entries)))
                  (else (let-values (((anchor tag) (read-properties!)))
                          (let* ((key-start pos)
                                 (k (remember! anchor (inline-node c tag))))
                            (skip-spaces!)
                            (unless (= (line-of key-start) (line-of pos))
                              (fail "a mapping key must be on one line"))
                            (unless
                                (and (char=? (ch pos) #\:)
                                     (ws-or-end? (+ pos 1)))
                              (fail
                               "a mapping entry \"key: value\" expected"))
                            (loop entries k #f))))))))

      ;; Duplicate keys: the last value, in the first place; the merge key
      ;; << adds the entries of its mapping(s) whose keys are not there
      (define (finish-mapping entries)
        (let* ((merge? (lambda (e) (equal? (car e) "<<")))
               (own (let loop ((es entries) (acc '()))
                      (cond ((null? es) (reverse acc))
                            ((merge? (car es))
                             (loop (cdr es) (cons (car es) acc)))
                            ((assoc (caar es) acc)
                             (loop (cdr es)
                                   (map
                                    (lambda (a)
                                      (if (equal? (car a) (caar es))
                                          (car es)
                                          a))
                                    acc)))
                            (else (loop (cdr es) (cons (car es) acc)))))))
          (let loop ((es own) (acc '()))
            (cond ((null? es) (reverse acc))
                  ((merge? (car es))
                   (let* ((v (cdar es))
                          (sources (cond ((vector? v) (vector->list v))
                                         (else (list v)))))
                     (for-each (lambda (m)
                                 (unless
                                     (or (null? m)
                                         (and (pair? m) (pair? (car m))))
                                   (fail
                                    "<< needs a mapping or a sequence of mappings")))
                               sources)
                     (loop (cdr es)
                           (let add ((ms sources) (acc acc))
                             (if (null? ms)
                                 acc
                                 (add (cdr ms)
                                      (let add-entry
                                          ((m (car ms))
                                           (acc acc))
                                        (cond
                                         ((null? m) acc)
                                         ((or (assoc (caar m) own)
                                              (assoc (caar m) acc))
                                          (add-entry (cdr m) acc))
                                         (else
                                          (add-entry
                                           (cdr m)
                                           (cons (car m) acc)))))))))))
                  (else (loop (cdr es) (cons (car es) acc)))))))

      ;; --- inline nodes: scalars, flow collections, aliases ---

      (define (inline-node indent tag)
        (case (ch pos)
          ((#\[ #\{) (flow-collection))
          ((#\") (resolve-scalar (double-quoted) #f tag fail))
          ((#\') (resolve-scalar (single-quoted) #f tag fail))
          ((#\*) (alias!))
          ((#\| #\>) (resolve-scalar (block-scalar indent) #f tag fail))
          (else (when (memv (ch pos) '(#\@ #\`))
                  (fail "a plain scalar cannot start with" (string (ch pos))))
                (resolve-scalar (plain-scalar indent #f) #t tag fail))))

      ;; A plain scalar; in a block, lines that follow indented more than
      ;; indent continue it (folded); in a flow collection it ends at a
      ;; flow indicator
      (define (plain-scalar indent flow?)
        (define (stop? i)
          (let ((c (ch i)))
            (or (eof? i)
                (char=? c #\newline)
                (and (char=? c #\:)
                     (or (ws-or-end? (+ i 1))
                         (and flow? (flow-indicator? (ch (+ i 1))))))
                (and (char=? c #\#) (> i 0) (space? (ch (- i 1))))
                (and flow? (flow-indicator? c)))))
        ;; the rest of the line, trailing white space dropped
        (define (line-part!)
          (let ((start pos))
            (let loop ()
              (unless (stop? pos)
                (set! pos (+ pos 1))
                (loop)))
            (let trim ((end pos))
              (if (and (> end start) (space? (ch (- end 1))))
                  (trim (- end 1))
                  (substring s start end)))))
        (let ((out (open-output-string)))
          (write-string (line-part!) out)
          (let more ()
            (when (and (char=? (ch pos) #\newline))
              ;; a continuation line? (empty lines become line breaks)
              (let scan ((i (+ pos 1))
                         (breaks 0))
                (let* ((line-start i)
                       (first (let skip ((j i))
                                (if (and (< j n) (space? (ch j)))
                                    (skip (+ j 1))
                                    j))))
                  (cond ((and (< first n) (char=? (ch first) #\newline))
                         (scan (+ first 1) (+ breaks 1)))
                        ((or (eof? first)
                             (doc-marker? line-start)
                             (char=? (ch first) #\#)
                             (and (not flow?)
                                  (<= (- first line-start) indent))
                             (and flow?
                                  (or (flow-indicator? (ch first))
                                      (char=? (ch first) #\:))))
                         #f)
                        (else (set! pos first)
                              (if (= breaks 0)
                                  (write-char #\space out)
                                  (write-string (make-string breaks #\newline)
                                                out))
                              (write-string (line-part!) out)
                              (more)))))))
          (get-output-string out)))

      ;; Folding of a quoted scalar at a line break: pos at the break;
      ;; writes a space, or a line break per empty line
      (define (fold-quoted! out)
        (let loop ((breaks 0))
          (set! pos (+ pos 1))
          (skip-spaces!)
          (cond ((eof? pos) (fail "unterminated quoted scalar"))
                ((char=? (ch pos) #\newline) (loop (+ breaks 1)))
                (else (if (= breaks 0)
                          (write-char #\space out)
                          (write-string (make-string breaks #\newline)
                                        out))))))

      ;; text written so far without white space at its end (before a
      ;; folded line break)
      (define (trimmed-port out)
        (let* ((t (get-output-string out))
               (end (let loop ((e (string-length t)))
                      (if (and (> e 0) (space? (string-ref t (- e 1))))
                          (loop (- e 1))
                          e)))
               (p (open-output-string)))
          (write-string (substring t 0 end) p)
          p))

      (define (single-quoted)
        (set! pos (+ pos 1))
        (let loop ((out (open-output-string)))
          (cond ((eof? pos) (fail "unterminated single-quoted scalar"))
                ((char=? (ch pos) #\')
                 (if (char=? (ch (+ pos 1)) #\')
                     (begin
                       (write-char #\' out)
                       (set! pos (+ pos 2))
                       (loop out))
                     (begin
                       (set! pos (+ pos 1))
                       (get-output-string out))))
                ((char=? (ch pos) #\newline)
                 (let ((out (trimmed-port out)))
                   (fold-quoted! out)
                   (loop out)))
                (else (write-char (ch pos) out)
                      (set! pos (+ pos 1))
                      (loop out)))))

      (define (hex-escape! len out)
        (let ((start (+ pos 1)))
          (unless
              (and (<= (+ start len) n) (digits? s start (+ start len) hex?))
            (fail "bad escape"))
          (write-string (code-point->string
                         (string->number (substring s start (+ start len))
                                         16))
                        out)
          (set! pos (+ start len))))

      (define (double-quoted)
        (set! pos (+ pos 1))
        ;; the text as reversed characters; protected: how many of them
        ;; trimming at a line break leaves (escaped white space stays)
        (let loop ((acc '()) (len 0) (protected 0))
          (define (add str acc len)
            (let add-chars ((cs (string->list str))
                            (acc acc)
                            (len len))
              (if (null? cs)
                  (values acc len)
                  (add-chars (cdr cs) (cons (car cs) acc) (+ len 1)))))
          (cond ((eof? pos) (fail "unterminated double-quoted scalar"))
                ((char=? (ch pos) #\")
                 (set! pos (+ pos 1))
                 (list->string (reverse acc)))
                ((char=? (ch pos) #\\)
                 (set! pos (+ pos 1))
                 (let ((c (ch pos)))
                   (cond ((char=? c #\newline)
                          ;; an escaped line break: no space, leading white space of
                          ;; the next line dropped
                          (set! pos (+ pos 1))
                          (skip-spaces!)
                          (loop acc len len))
                         ((memv c '(#\x #\u #\U))
                          (let ((p (open-output-string)))
                            (hex-escape!
                             (case c
                               ((#\x) 2)
                               ((#\u) 4)
                               (else 8))
                             p)
                            (let-values
                                (((acc len)
                                  (add (get-output-string p) acc len)))
                              (loop acc len len))))
                         (else (let ((str
                                      (case c
                                        ((#\0) (string (integer->char 0)))
                                        ((#\a) (string (integer->char 7)))
                                        ((#\b) (string (integer->char 8)))
                                        ((#\t #\tab) (string #\tab))
                                        ((#\n) (string #\newline))
                                        ((#\v) (string (integer->char 11)))
                                        ((#\f) (string (integer->char 12)))
                                        ((#\r) (string (integer->char 13)))
                                        ((#\e) (string (integer->char 27)))
                                        ((#\space) " ")
                                        ((#\") "\"")
                                        ((#\/) "/")
                                        ((#\\) "\\")
                                        ((#\N) (string (integer->char #x85)))
                                        ((#\_) (string (integer->char #xA0)))
                                        ((#\L)
                                         (string (integer->char #x2028)))
                                        ((#\P)
                                         (string (integer->char #x2029)))
                                        (else
                                         (fail "unknown escape"
                                               (string #\\ c))))))
                                 (set! pos (+ pos 1))
                                 (let-values (((acc len) (add str acc len)))
                                   (loop acc len len)))))))
                ((char=? (ch pos) #\newline)
                 ;; trailing white space goes, then the line break folds
                 (let trim ((acc acc) (len len))
                   (if (and (> len protected) (space? (car acc)))
                       (trim (cdr acc) (- len 1))
                       (let ((p (open-output-string)))
                         (fold-quoted! p)
                         (let-values
                             (((acc len) (add (get-output-string p) acc len)))
                           (loop acc len protected))))))
                (else (let ((c (ch pos)))
                        (set! pos (+ pos 1))
                        (loop (cons c acc) (+ len 1) protected))))))

      ;; A literal (|) or folded (>) block scalar; indent: its parent's
      ;; indentation. pos ends at the start of the line after it.
      (define (block-scalar indent)
        (let ((folded? (char=? (ch pos) #\>)))
          (set! pos (+ pos 1))
          ;; the header: chomping and indentation indicators
          (let header ((chomp 'clip) (explicit #f))
            (let ((c (ch pos)))
              (cond ((and (char=? c #\-) (eq? chomp 'clip))
                     (set! pos (+ pos 1))
                     (header 'strip explicit))
                    ((and (char=? c #\+) (eq? chomp 'clip))
                     (set! pos (+ pos 1))
                     (header 'keep explicit))
                    ((and (dec? c) (not (char=? c #\0)) (not explicit))
                     (set! pos (+ pos 1))
                     (header chomp (- (char->integer c) 48)))
                    (else (skip-spaces!)
                          (skip-comment!)
                          (unless (or (eof? pos) (char=? (ch pos) #\newline))
                            (fail "a block scalar header ends its line"))
                          (unless (eof? pos) (set! pos (+ pos 1)))
                          (block-scalar-body
                           folded?
                           chomp
                           (and explicit (+ (max indent 0) explicit))
                           indent)))))))

      (define (block-scalar-body folded? chomp explicit indent)
        ;; the lines: (spaces . text) of each, text #f for empty ones
        (define (line-at i)
          (let skip ((j i))
            (cond ((and (< j n) (char=? (ch j) #\space)) (skip (+ j 1)))
                  ((or (eof? j) (char=? (ch j) #\newline)) (cons (- j i) #f))
                  (else (cons (- j i) j)))))
        (define content-indent
          (or explicit
              (let scan ((i pos) (most 0))
                (if (eof? i)
                    (max (+ indent 1) most)
                    (let ((l (line-at i)))
                      (if (cdr l)
                          (car l)
                          (scan (let ((j (+ i (car l))))
                                  (if (eof? j) j (+ j 1)))
                                (max most (car l)))))))))
        (let loop ((lines '()))
          (let ((l (line-at pos)))
            (cond ((eof? pos) (finish-block (reverse lines) folded? chomp #f))
                  ((and (cdr l)
                        (or (< (car l) content-indent)
                            (and (= content-indent 0) (doc-marker? pos))))
                   (finish-block (reverse lines) folded? chomp #t))
                  ((<= content-indent indent)
                   (finish-block (reverse lines) folded? chomp #t))
                  (else (let* ((start (+ pos (min (car l) content-indent)))
                               (end (let e ((j start))
                                      (if
                                       (or (eof? j) (char=? (ch j) #\newline))
                                       j
                                       (e (+ j 1)))))
                               (text (if
                                      (cdr l)
                                      (substring s start end)
                                      (if (> (car l) content-indent)
                                          (substring s start end)
                                          #f))))
                          (set! pos (if (eof? end) end (+ end 1)))
                          (loop (cons (if
                                       (and (not (cdr l))
                                            (<= (car l) content-indent))
                                       ""
                                       text)
                                      lines))))))))

      ;; lines: their texts ("" for empty ones)
      (define (finish-block lines folded? chomp ended-by-line?)
        (let* ((rev (reverse lines))
               (trailing (let count ((l rev) (k 0))
                           (if (and (pair? l) (string=? (car l) ""))
                               (count (cdr l) (+ k 1))
                               k)))
               (body (reverse (list-tail rev trailing)))
               (text (if folded? (fold-lines body) (join-lines body))))
          (cond ((null? body)
                 (if (eq? chomp 'keep) (make-string trailing #\newline) ""))
                (else (case chomp
                        ((strip) text)
                        ((keep)
                         (string-append
                          text
                          (make-string (+ 1 trailing) #\newline)))
                        (else (string-append text "\n")))))))

      (define (join-lines lines)
        (let ((out (open-output-string)))
          (let loop ((ls lines) (first? #t))
            (unless (null? ls)
              (unless first? (write-char #\newline out))
              (write-string (car ls) out)
              (loop (cdr ls) #f)))
          (get-output-string out)))

      ;; Folding: a line break between two lines of text becomes a space,
      ;; but not next to more-indented lines; empty lines are line breaks
      (define (fold-lines lines)
        (define (more-indented? l)
          (and (> (string-length l) 0) (space? (string-ref l 0))))
        (let ((out (open-output-string)))
          (let loop ((ls lines) (prev #f) (empties 0))
            (cond ((null? ls) (get-output-string out))
                  ((string=? (car ls) "") (loop (cdr ls) prev (+ empties 1)))
                  (else
                   ;; empty lines before the first line of text
                   (unless prev
                     (write-string (make-string empties #\newline) out))
                   (when prev
                     (if (or (more-indented? prev) (more-indented? (car ls)))
                         (write-string (make-string (+ 1 empties) #\newline)
                                       out)
                         (if (> empties 0)
                             (write-string (make-string empties #\newline)
                                           out)
                             (write-char #\space out))))
                   (write-string (car ls) out)
                   (loop (cdr ls) (car ls) 0))))))

      ;; --- flow collections ---

      (define (skip-flow-space!)
        (let loop ()
          (skip-spaces!)
          (skip-comment!)
          (when (and (not (eof? pos)) (char=? (ch pos) #\newline))
            (set! pos (+ pos 1))
            (loop))))

      (define (flow-node)
        (let-values (((anchor tag) (read-properties!)))
          (skip-flow-space!)
          (remember! anchor
                     (case (ch pos)
                       ((#\[ #\{) (flow-collection))
                       ((#\") (resolve-scalar (double-quoted) #f tag fail))
                       ((#\') (resolve-scalar (single-quoted) #f tag fail))
                       ((#\*) (alias!))
                       ((#\, #\] #\}) (resolve-scalar "" #t tag fail))
                       (else (resolve-scalar (plain-scalar -1 #t)
                                             #t
                                             tag
                                             fail))))))

      (define (flow-collection)
        (let ((open (ch pos)))
          (set! pos (+ pos 1))
          (if (char=? open #\[) (flow-sequence) (flow-mapping))))

      (define (expect-separator! close)
        (skip-flow-space!)
        (cond ((char=? (ch pos) #\,) (set! pos (+ pos 1)) #t)
              ((char=? (ch pos) close) #f)
              ((eof? pos) (fail "unterminated flow collection"))
              (else (fail (string-append "\",\" or \""
                                         (string close)
                                         "\" expected")))))

      (define (flow-sequence)
        (let loop ((items '()))
          (skip-flow-space!)
          (cond ((eof? pos) (fail "unterminated flow sequence"))
                ((char=? (ch pos) #\])
                 (set! pos (+ pos 1))
                 (list->vector (reverse items)))
                ((char=? (ch pos) #\,)
                 (fail "a flow sequence entry expected before \",\""))
                (else (let* ((explicit?
                              (and (char=? (ch pos) #\?)
                                   (ws-or-end? (+ pos 1))))
                             (_ (when explicit?
                                  (set! pos (+ pos 1))
                                  (skip-flow-space!)))
                             (item (flow-node)))
                        (skip-flow-space!)
                        ;; "k: v" in a sequence is a mapping of one entry
                        (let ((item (if
                                     (char=? (ch pos) #\:)
                                     (begin
                                       (set! pos (+ pos 1))
                                       (skip-flow-space!)
                                       (list
                                        (cons
                                         item
                                         (if (memv (ch pos) '(#\, #\]))
                                             'null
                                             (flow-node)))))
                                     (if explicit?
                                         (list (cons item 'null))
                                         item))))
                          (expect-separator! #\])
                          (loop (cons item items))))))))

      (define (flow-mapping)
        (let loop ((entries '()))
          (skip-flow-space!)
          (cond ((eof? pos) (fail "unterminated flow mapping"))
                ((char=? (ch pos) #\})
                 (set! pos (+ pos 1))
                 (finish-mapping (reverse entries)))
                ((char=? (ch pos) #\,)
                 (fail "a flow mapping entry expected before \",\""))
                (else (when (and (char=? (ch pos) #\?) (ws-or-end? (+ pos 1)))
                        (set! pos (+ pos 1))
                        (skip-flow-space!))
                      (let
                          ((key (if (char=? (ch pos) #\:) 'null (flow-node))))
                        (skip-flow-space!)
                        (let ((value (if
                                      (char=? (ch pos) #\:)
                                      (begin
                                        (set! pos (+ pos 1))
                                        (skip-flow-space!)
                                        (if (memv (ch pos) '(#\, #\}))
                                            'null
                                            (flow-node)))
                                      'null)))
                          (expect-separator! #\})
                          (loop (cons (cons key value) entries))))))))

      ;; --- documents ---

      (define (directive!)
        ;; %TAG !handle! prefix is honoured; %YAML and others are skipped
        (let* ((start pos)
               (end (let e ((j pos))
                      (if (or (eof? j) (char=? (ch j) #\newline))
                          j
                          (e (+ j 1)))))
               (line (substring s start end))
               (parts (let split ((i 0) (word-start #f) (acc '()))
                        (cond ((= i (string-length line))
                               (reverse
                                (if word-start
                                    (cons (substring line word-start i) acc)
                                    acc)))
                              ((space? (string-ref line i))
                               (split (+ i 1)
                                      #f
                                      (if
                                       word-start
                                       (cons (substring line word-start i)
                                             acc)
                                       acc)))
                              (else (split (+ i 1) (or word-start i) acc))))))
          (when (and (= (length parts) 3) (string=? (car parts) "%TAG"))
            (set! tag-handles
                  (cons (cons (cadr parts) (caddr parts)) tag-handles)))
          (set! pos end)))

      (let loop ((docs '()))
        (skip-blank-lines!)
        (cond ((eof? pos) (reverse docs))
              ((and (= (column pos) 0) (char=? (ch pos) #\%))
               (directive!)
               (loop docs))
              ((marker-at? pos "...")
               (set! pos (+ pos 3))
               (skip-spaces!)
               (skip-comment!)
               (unless (or (eof? pos) (char=? (ch pos) #\newline))
                 (fail "content after the document end marker"))
               (loop docs))
              (else (let ((explicit? (marker-at? pos "---")))
                      (when explicit? (set! pos (+ pos 3)))
                      (set! anchors '())
                      (let ((value (block-node -1 #f)))
                        (skip-blank-lines!)
                        (cond ((or (eof? pos) (boundary? pos))
                               (set! tag-handles '())
                               (loop (cons value docs)))
                              (else (fail
                                     "content after the end of the document node")))))))))

    ;; --- reading -----------------------------------------------------------

    (define (yaml-parse-all text)
      "Syntax: (yaml-parse-all string)
Library: (scm yaml)
Description: The documents of the YAML stream in string, as a list of
  values (see yaml-parse); documents are separated by --- lines.
Example:
  (yaml-parse-all \"a: 1\\n---\\nb: 2\\n\") => (((\"a\" . 1)) ((\"b\" . 2)))"
      (parse-stream text))

    (define (yaml-parse text)
      "Syntax: (yaml-parse string)
Library: (scm yaml)
Description: The value of the (first) YAML document in string: mappings
  become alists ((key . value) ...) in their order, sequences vectors,
  strings strings, integers exact and floats inexact numbers, true and
  false #t and #f, null (also ~ and an empty value) the symbol null.
  Aliases give the anchored value itself; the merge key << adds the
  entries of other mappings. Raises an error, with line and column, for
  text that is not YAML. An empty document is null.
Example:
  (yaml-parse \"name: web\\nports: [80, 443]\\ndebug: false\\n\")
    => ((\"name\" . \"web\") (\"ports\" . #(80 443)) (\"debug\" . #f))"
      (let ((docs (parse-stream text))) (if (null? docs) 'null (car docs))))

    (define (read-all-text port)
      (let ((out (open-output-string)))
        (let loop ()
          (let ((chunk (read-string 65536 port)))
            (unless (eof-object? chunk)
              (write-string chunk out)
              (loop))))
        (get-output-string out)))

    (define (yaml-read . port)
      "Syntax: (yaml-read [port])
Library: (scm yaml)
Description: Reads the rest of the textual input port (by default the
  current input port) and returns its first YAML document, as
  yaml-parse does.
Example:
  (call-with-input-file \"docker-compose.yml\" yaml-read)"
      (yaml-parse (read-all-text (if (pair? port)
                                     (car port)
                                     (current-input-port)))))

    (define (yaml-read-all . port)
      "Syntax: (yaml-read-all [port])
Library: (scm yaml)
Description: Reads the rest of the textual input port (by default the
  current input port) and returns all its YAML documents as a list, as
  yaml-parse-all does.
Example:
  (length (call-with-input-file \"deployment.yaml\" yaml-read-all)) => 3"
      (yaml-parse-all (read-all-text (if (pair? port)
                                         (car port)
                                         (current-input-port)))))

    ;; --- writing -----------------------------------------------------------

    (define (mapping? v)
      (and (pair? v)
           (list? v)
           (let loop ((l v))
             (or (null? l) (and (pair? (car l)) (loop (cdr l)))))))

    (define (scalar? v)
      (or (string? v) (number? v) (boolean? v) (symbol? v) (char? v)))

    (define (number->yaml x)
      (cond ((exact-integer? x) (number->string x))
            ((and (exact? x) (rational? x)) (number->yaml (inexact x)))
            ((not (real? x)) (error "yaml->string: not a real number" x))
            ((not (= x x)) ".nan")
            ((and (infinite? x) (> x 0)) ".inf")
            ((infinite? x) "-.inf")
            (else (let ((t (number->string x)))
                    ;; it must read back as a float
                    (if (parse-float t)
                        t
                        (let ((t2 (string-append t ".0")))
                          (if (parse-float t2) t2 (string-append t "0"))))))))

    (define (printable? c)
      (let ((i (char->integer c)))
        (or (char=? c #\tab)
            (char=? c #\newline)
            (and (>= i 32)
                 (not (= i 127))
                 (not (and (>= i #x80) (<= i #x9F)))
                 (not (= i #xFEFF))))))

    ;; Would a YAML 1.1 reader take plain s for something else than a
    ;; string? yes/no/on/off, y/n, base 60 numbers (80:80), dates,
    ;; numbers with _ or 0b: written quoted, the output is read the same
    ;; by older tools
    (define (yaml-1.1-special? s)
      (let ((n (string-length s))
            (low (string-downcase s)))
        (or (member low '("y" "n" "yes" "no" "on" "off"))
            ;; starts like a number and holds : _ or -
            (and (> n 0)
                 (let ((c (string-ref s 0)))
                   (or (dec? c)
                       (and (memv c '(#\+ #\- #\.))
                            (> n 1)
                            (dec? (string-ref s 1)))))
                 (let loop ((i 0))
                   (and (< i n)
                        (or (memv (string-ref s i) '(#\: #\_ #\-))
                            (loop (+ i 1))))))
            (and (> n 2) (string=? (substring low 0 2) "0b")))))

    ;; Can s be written as a plain scalar that reads back as this string?
    (define (plain-ok? s)
      (let ((n (string-length s)))
        (and (> n 0)
             (string? (resolve-plain s))
             (not (yaml-1.1-special? s))
             (not (memv (string-ref s 0)
                        '(#\- #\? #\: #\, #\[ #\] #\{ #\} #\# #\& #\* #\! #\|
                          #\> #\' #\" #\% #\@ #\` #\space #\tab)))
             (not (memv (string-ref s (- n 1)) '(#\space #\tab #\:)))
             (let loop ((i 0))
               (or (= i n)
                   (let ((c (string-ref s i)))
                     (and (printable? c)
                          (not (memv c '(#\newline #\tab)))
                          (not (and (char=? c #\:)
                                    (< (+ i 1) n)
                                    (memv (string-ref s (+ i 1))
                                          '(#\space #\tab))))
                          (not (and (char=? c #\#)
                                    (> i 0)
                                    (memv (string-ref s (- i 1))
                                          '(#\space #\tab))))
                          (loop (+ i 1)))))))))

    (define (double-quote s)
      (let ((out (open-output-string)))
        (write-char #\" out)
        (string-for-each (lambda (c)
                           (let ((i (char->integer c)))
                             (cond ((char=? c #\") (write-string "\\\"" out))
                                   ((char=? c #\\) (write-string "\\\\" out))
                                   ((char=? c #\newline)
                                    (write-string "\\n" out))
                                   ((char=? c #\tab) (write-string "\\t" out))
                                   ((char=? c #\return)
                                    (write-string "\\r" out))
                                   ((= i 0) (write-string "\\0" out))
                                   ((not (printable? c))
                                    (write-string (if (< i 256) "\\x" "\\u")
                                                  out)
                                    (let ((h (number->string i 16)))
                                      (write-string
                                       (make-string
                                        (- (if (< i 256) 2 4)
                                           (string-length h))
                                        #\0)
                                       out)
                                      (write-string h out)))
                                   (else (write-char c out)))))
                         s)
        (write-char #\" out)
        (get-output-string out)))

    (define (scalar->yaml v)
      (cond ((eq? v 'null) "null")
            ((eq? v #t) "true")
            ((eq? v #f) "false")
            ((number? v) (number->yaml v))
            ((symbol? v) (scalar->yaml (symbol->string v)))
            ((char? v) (scalar->yaml (string v)))
            ((plain-ok? v) v)
            (else (double-quote v))))

    ;; Text that a literal block scalar keeps as it is
    (define (literal-ok? s)
      (and (> (string-length s) 0)
           (let loop ((i 0))
             (or (= i (string-length s))
                 (let ((c (string-ref s i)))
                   (and (printable? c)
                        (not (char=? c #\tab))
                        (loop (+ i 1))))))
           (let loop ((i 0))
             (and (< i (string-length s))
                  (or (char=? (string-ref s i) #\newline) (loop (+ i 1)))))
           ;; no line of spaces only, which the reader takes for an empty line
           (let loop ((lines (split-lines s)))
             (or (null? lines)
                 (and (not (let blank ((j 0))
                             (and (> (string-length (car lines)) 0)
                                  (or (= j (string-length (car lines)))
                                      (and
                                       (char=? (string-ref (car lines) j)
                                               #\space)
                                       (blank (+ j 1)))))))
                      (loop (cdr lines)))))))

    (define (split-lines s)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((char=? (string-ref s i) #\newline)
               (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
              (else (loop (+ i 1) start acc)))))

    ;; " |" and the lines of a literal block at indentation indent
    (define (literal-block s indent out)
      (let* ((lines (split-lines s))
             ;; the trailing line breaks decide the chomping indicator
             (rev (reverse lines))
             (trailing (let count ((l rev) (k 0))
                         (if (and (pair? l) (string=? (car l) ""))
                             (count (cdr l) (+ k 1))
                             k)))
             (body (reverse (list-tail rev (min trailing (length rev)))))
             (chomp (cond ((= trailing 0) "-")
                          ((= trailing 1) "")
                          (else "+")))
             (lead (if (and (pair? body)
                            (> (string-length (car body)) 0)
                            (char=? (string-ref (car body) 0) #\space))
                       "2"
                       "")))
        (write-string (string-append " |" lead chomp "\n") out)
        (for-each (lambda (l)
                    (unless (string=? l "")
                      (write-string (make-string indent #\space) out))
                    (write-string l out)
                    (newline out))
                  (append body
                          (if (> trailing 1)
                              (make-list (- trailing 1) "")
                              '())))))

    (define (key->yaml k)
      (unless (scalar? k) (error "yaml->string: a key must be a scalar" k))
      (scalar->yaml k))

    ;; v at indentation indent; after-key?: right after "key:" (or "- ")
    ;; on the current line
    (define (write-node v indent out)
      (cond ((and (string? v) (literal-ok? v)) (literal-block v indent out))
            ((or (scalar? v) (null? v) (equal? v #()))
             (write-string " " out)
             (write-string (cond ((null? v) "{}")
                                 ((vector? v) "[]")
                                 (else (scalar->yaml v)))
                           out)
             (newline out))
            ((mapping? v) (newline out) (write-mapping v indent out))
            ((or (vector? v) (list? v))
             (newline out)
             (write-sequence (if (vector? v) (vector->list v) v) indent out))
            (else (error "yaml->string: cannot write" v))))

    (define (write-mapping m indent out)
      (for-each (lambda (e)
                  (write-string (make-string indent #\space) out)
                  (write-string (key->yaml (car e)) out)
                  (write-string ":" out)
                  (let ((v (cdr e)))
                    ;; a sequence under a key is indented by two
                    (write-node v (+ indent 2) out)))
                m))

    (define (write-sequence items indent out)
      (for-each (lambda (v)
                  (write-string (make-string indent #\space) out)
                  (write-string "-" out)
                  (cond
                   ;; a mapping or sequence starts on the line of its "-"
                   ((mapping? v)
                    (write-string " " out)
                    (let ((first (car v)))
                      (write-string (key->yaml (car first)) out)
                      (write-string ":" out)
                      (write-node (cdr first) (+ indent 4) out)
                      (write-mapping (cdr v) (+ indent 2) out)))
                   ((and (or (vector? v) (and (list? v) (pair? v)))
                         (not (equal? v #())))
                    (write-string " " out)
                    (let ((items (if (vector? v) (vector->list v) v))
                          (tmp (open-output-string)))
                      (write-sequence items (+ indent 2) tmp)
                      ;; the first entry continues this line
                      (let ((t (get-output-string tmp)))
                        (write-string (substring t
                                                 (+ indent 2)
                                                 (string-length t))
                                      out))))
                   (else (write-node v (+ indent 2) out))))
                items))

    (define (yaml->string v)
      "Syntax: (yaml->string value)
Library: (scm yaml)
Description: value as a YAML document in block style. Alists (lists of
  pairs) are mappings, '() the empty mapping {}, vectors (and other
  lists) sequences; strings are plain where that reads back as the same
  string, else double-quoted, and text with line breaks is a literal
  block (|); numbers, #t, #f and the symbol null are themselves, other
  symbols and characters strings. Keys must be scalars.
Example:
  (yaml->string '((\"name\" . \"web\") (\"ports\" . #(80 443))))
    => \"name: web\\nports:\\n  - 80\\n  - 443\\n\""
      (let ((out (open-output-string)))
        (cond ((mapping? v) (write-mapping v 0 out))
              ((and (or (vector? v) (list? v))
                    (not (null? v))
                    (not (equal? v #())))
               (write-sequence (if (vector? v) (vector->list v) v) 0 out))
              ((and (string? v) (literal-ok? v))
               (let ((tmp (open-output-string)))
                 (literal-block v 2 tmp)
                 ;; " |..." without its leading space
                 (let ((t (get-output-string tmp)))
                   (write-string (substring t 1 (string-length t)) out))))
              (else (write-string (cond ((null? v) "{}")
                                        ((vector? v) "[]")
                                        (else (scalar->yaml v)))
                                  out)
                    (newline out)))
        (get-output-string out)))

    (define (yaml-documents->string values)
      "Syntax: (yaml-documents->string list)
Library: (scm yaml)
Description: The values of list as a YAML stream of documents, each
  starting with a --- line (see yaml->string).
Example:
  (yaml-documents->string '(((\"a\" . 1)) ((\"b\" . 2))))
    => \"---\\na: 1\\n---\\nb: 2\\n\""
      (apply string-append
             (map (lambda (v) (string-append "---\n" (yaml->string v)))
                  values)))

    (define (yaml-write v . port)
      "Syntax: (yaml-write value [port])
Library: (scm yaml)
Description: Writes value as YAML (see yaml->string) to the textual
  output port, by default the current output port.
Example: (yaml-write '((\"debug\" . #t))) ; prints debug: true"
      (write-string (yaml->string v)
                    (if (pair? port) (car port) (current-output-port))))))
