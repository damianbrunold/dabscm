(define-library (scm ini)
  (import (scheme base)
          (scheme char)
          (scheme file)
          (scheme process-context))
  (export dotenv-parse
          dotenv-read-file
          dotenv-ref
          ini->string
          ini-parse
          ini-read-file
          ini-ref
          ini-update
          ini-write-file
          properties->string
          properties-parse
          properties-read-file)
  (begin
    ;; Simple configuration files: INI (with sections), .env files, and
    ;; Java .properties. Values are strings; a file reads into an alist,
    ;; in the order of the file.

    ;; --- lines and strings --------------------------------------------------------

    (define (string->lines s)
      (let ((n (string-length s)))
        (let loop ((i 0) (start 0) (acc '()))
          (cond ((= i n)
                 (reverse (if (< start n)
                              (cons (substring s start n) acc)
                              acc)))
                ((char=? (string-ref s i) #\newline)
                 (let
                     ((end (if (and (> i start)
                                    (char=? (string-ref s (- i 1)) #\return))
                               (- i 1)
                               i)))
                   (loop (+ i 1) (+ i 1) (cons (substring s start end) acc))))
                (else (loop (+ i 1) start acc))))))

    (define (trim s)
      (let* ((n (string-length s))
             (a (let loop ((i 0))
                  (if (and (< i n) (char-whitespace? (string-ref s i)))
                      (loop (+ i 1))
                      i)))
             (b (let loop ((j n))
                  (if (and (> j a) (char-whitespace? (string-ref s (- j 1))))
                      (loop (- j 1))
                      j))))
        (substring s a b)))

    (define (index-of s c from)
      (let loop ((i from))
        (cond ((>= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    ;; the number of white-space characters a line starts with
    (define (indent-of line)
      (let loop ((i 0))
        (if (and (< i (string-length line))
                 (memv (string-ref line i) '(#\space #\tab)))
            (loop (+ i 1))
            i)))

    (define (read-file path)
      (call-with-input-file path
        (lambda (in)
          (let loop ((acc '()))
            (let ((s (read-string 65536 in)))
              (if (eof-object? s)
                  (apply string-append (reverse acc))
                  (loop (cons s acc))))))))

    (define (unquote-value v)
      (let ((n (string-length v)))
        (if (and (>= n 2)
                 (memv (string-ref v 0) '(#\" #\'))
                 (char=? (string-ref v 0) (string-ref v (- n 1))))
            (substring v 1 (- n 1))
            v)))

    ;; alist update keeping the order: replace in place or add at the end
    (define (alist-set alist key value)
      (let loop ((l alist) (acc '()))
        (cond ((null? l) (reverse (cons (cons key value) acc)))
              ((equal? (caar l) key)
               (append (reverse acc) (cons (cons key value) (cdr l))))
              (else (loop (cdr l) (cons (car l) acc))))))

    ;; --- INI ---------------------------------------------------------------------

    (define (option options name default)
      (let ((p (assq name options))) (if p (cdr p) default)))

    (define (comment-line? t)
      (and (> (string-length t) 0) (memv (string-ref t 0) '(#\; #\#))))

    ;; key and value of a line, or #f: (key . value), value #t without = or :
    (define (split-entry t)
      (let ((eq (index-of t #\= 0))
            (colon (index-of t #\: 0)))
        (let ((at (cond ((and eq colon) (min eq colon))
                        (else (or eq colon)))))
          (if at
              (cons (trim (substring t 0 at))
                    (trim (substring t (+ at 1) (string-length t))))
              (cons t #t)))))

    (define (strip-inline-comment v)
      ;; a ; or # after white space starts a comment
      (let ((n (string-length v)))
        (let loop ((i 1))
          (cond ((>= i n) v)
                ((and (memv (string-ref v i) '(#\; #\#))
                      (char-whitespace? (string-ref v (- i 1))))
                 (trim (substring v 0 i)))
                (else (loop (+ i 1)))))))

    (define (ini-parse text . options)
      "Syntax: (ini-parse string [options])
Library: (scm ini)
Description: Reads INI text into an alist of sections, each (name (key .
  value) ...), in the order of the file; keys before the first [section]
  are in the section \"\". Lines are key = value or key: value; a key
  alone has the value #t (as in my.cnf). Values are trimmed and lose
  surrounding quotes; a line indented more than its key continues the
  value (joined with a newline). Lines starting with ; or # are comments. A section or
  key that comes again is merged, the later value winning. options:
  (inline-comments . #t) also cuts ; or # after white space in values,
  (case . lower) makes section names and keys lower case.
Example:
  (ini-parse \"[db]\\nhost = localhost\\nport=5432\\n\")
    => ((\"db\" (\"host\" . \"localhost\") (\"port\" . \"5432\")))"
      (let* ((options (if (pair? options) (car options) '()))
             (inline? (option options 'inline-comments #f))
             (fold (if (eq? (option options 'case #f) 'lower)
                       string-downcase
                       (lambda (s) s))))
        (let loop ((lines (string->lines text))
                   (section "")
                   (last-key #f)
                   (sections '()))
          (if (null? lines)
              (reverse-sections sections)
              (let* ((line (car lines))
                     (t (trim line)))
                (cond ((or (string=? t "") (comment-line? t))
                       (loop (cdr lines) section #f sections))
                      ((and last-key (> (indent-of line) (cdr last-key)))
                       ;; a continuation line
                       (let* ((entries (section-entries sections section))
                              (old (cdr (assoc (car last-key) entries)))
                              (new (if (string? old)
                                       (string-append old "\n" t)
                                       t)))
                         (loop (cdr lines)
                               section
                               last-key
                               (set-section
                                sections
                                section
                                (alist-set entries (car last-key) new)))))
                      ((char=? (string-ref t 0) #\[)
                       (let ((close (index-of t #\] 1)))
                         (unless close
                           (error "ini-parse: a section header without ]"
                                  line))
                         (let ((name (fold (trim (substring t 1 close)))))
                           (loop (cdr lines)
                                 name
                                 #f
                                 (if (assoc name sections)
                                     sections
                                     (cons (list name) sections))))))
                      (else (let* ((e (split-entry t))
                                   (key (fold (car e)))
                                   (v (cdr e))
                                   (v (if
                                       (string? v)
                                       (unquote-value
                                        (if inline?
                                            (strip-inline-comment v)
                                            v))
                                       v))
                                   (sections
                                    (if (assoc section sections)
                                        sections
                                        (cons (list section) sections))))
                              (when (string=? key "")
                                (error "ini-parse: an entry without a key"
                                       line))
                              (loop (cdr lines)
                                    section
                                    (cons key (indent-of line))
                                    (set-section
                                     sections
                                     section
                                     (alist-set
                                      (section-entries sections section)
                                      key
                                      v)))))))))))

    ;; sections are kept newest first while reading
    (define (section-entries sections name) (cdr (assoc name sections)))

    (define (set-section sections name entries)
      (map (lambda (s) (if (equal? (car s) name) (cons name entries) s))
           sections))

    (define (reverse-sections sections) (reverse sections))

    (define (ini-read-file path . options)
      "Syntax: (ini-read-file path [options])
Library: (scm ini)
Description: Reads the INI file at path, as ini-parse does.
Example:
  (ini-ref (ini-read-file \"/etc/app.ini\") \"db\" \"host\")"
      (apply ini-parse (read-file path) options))

    (define (ini-ref ini section key . default)
      "Syntax: (ini-ref ini section key [default])
Library: (scm ini)
Description: Returns the value of key in section of a parsed INI file, or
  default (#f) when there is none.
Example:
  (ini-ref (ini-parse \"[db]\\nport=5432\") \"db\" \"port\")  => \"5432\""
      (let* ((s (assoc section ini))
             (e (and s (assoc key (cdr s)))))
        (if e (cdr e) (and (pair? default) (car default)))))

    (define (needs-quotes? v)
      (or (string=? v "")
          (not (string=? v (trim v)))
          (and (>= (string-length v) 2)
               (memv (string-ref v 0) '(#\" #\'))
               (char=? (string-ref v 0)
                       (string-ref v (- (string-length v) 1))))))

    (define (entry->string key value)
      (cond ((eq? value #t) key)
            ((string? value)
             (string-append key " = "
                            (let ((lines (string->lines value)))
                              (cond ((null? lines) "\"\"")
                                    ((null? (cdr lines))
                                     (if (needs-quotes? value)
                                         (string-append "\"" value "\"")
                                         value))
                                    (else
                                     (apply
                                      string-append
                                      (car lines)
                                      (map
                                       (lambda (l) (string-append "\n    " l))
                                       (cdr lines))))))))
            ((number? value) (string-append key " = " (number->string value)))
            (else (error
                   "ini->string: a value must be a string, a number or #t"
                   value))))

    (define (check-key who key)
      (unless
          (and (string? key)
               (not (string=? key ""))
               (string=? key (trim key))
               (not (index-of key #\= 0))
               (not (index-of key #\: 0))
               (not (index-of key #\newline 0))
               (not (memv (string-ref key 0) '(#\[ #\; #\#))))
        (error (string-append who ": not a key") key)))

    (define (ini->string ini)
      "Syntax: (ini->string ini)
Library: (scm ini)
Description: Returns ini, an alist of sections as ini-parse makes it, as
  INI text: the section \"\" first without a header, a blank line between
  sections. Values that would not read back the same are quoted; values
  with line breaks become indented continuation lines.
Example:
  (ini->string '((\"db\" (\"host\" . \"localhost\") (\"port\" . 5432))))
    => \"[db]\\nhost = localhost\\nport = 5432\\n\""
      (let ((out (open-output-string)))
        (let loop ((sections (append (filter-sections
                                      (lambda (s) (equal? (car s) ""))
                                      ini)
                                     (filter-sections
                                      (lambda (s) (not (equal? (car s) "")))
                                      ini)))
                   (first? #t))
          (unless (null? sections)
            (let ((s (car sections)))
              (unless (string? (car s))
                (error "ini->string: a section name must be a string"
                       (car s)))
              (unless first? (newline out))
              (unless (string=? (car s) "")
                (when
                    (or (index-of (car s) #\] 0)
                        (index-of (car s) #\newline 0))
                  (error "ini->string: not a section name" (car s)))
                (write-string (string-append "[" (car s) "]\n") out))
              (for-each (lambda (e)
                          (check-key "ini->string" (car e))
                          (write-string (entry->string (car e) (cdr e)) out)
                          (newline out))
                        (cdr s))
              (loop (cdr sections) #f))))
        (get-output-string out)))

    (define (filter-sections keep? l)
      (cond ((null? l) '())
            ((keep? (car l)) (cons (car l) (filter-sections keep? (cdr l))))
            (else (filter-sections keep? (cdr l)))))

    (define (ini-write-file path ini)
      "Syntax: (ini-write-file path ini)
Library: (scm ini)
Description: Writes ini as INI text (see ini->string) to the file at path.
Example:
  (ini-write-file \"app.ini\" '((\"server\" (\"port\" . \"8080\"))))"
      (call-with-output-file path
        (lambda (out) (write-string (ini->string ini) out))))

    (define (ini-update text section key value)
      "Syntax: (ini-update text section key value)
Library: (scm ini)
Description: Returns the INI text with key in section set to value (a
  string, a number, or #t for a key without value), keeping everything
  else as it is: comments, order, spacing. A missing key is added after
  the section's last entry, a missing section at the end. value #f
  removes the key. For editing configuration files that people also edit.
Example:
  (ini-update \"; the database\\n[db]\\nport = 5432\\n\" \"db\" \"port\" 6543)
    => \"; the database\\n[db]\\nport = 6543\\n\""
      (when value (check-key "ini-update" key))
      (let* ((lines (string->lines text))
             (entry-indent "")
             (new-line (and value (entry->string key value)))
             (section-of (lambda (t)
                           (and (> (string-length t) 0)
                                (char=? (string-ref t 0) #\[)
                                (let ((c (index-of t #\] 1)))
                                  (and c (trim (substring t 1 c))))))))
        ;; walk the lines: in the section, replace or remove the key and
        ;; its continuation lines; remember where the section's entries end
        (let loop ((ls lines)
                   (current "")
                   (acc '())
                   (done? #f)
                   (insert-at #f)
                   (seen? (string=? section "")))
          (if (null? ls)
              (let* ((acc (reverse acc))
                     (acc (cond ((or done? (not new-line)) acc)
                                ((and seen? insert-at)
                                 (append
                                  (list-head acc insert-at)
                                  (list (string-append entry-indent new-line))
                                  (list-tail acc insert-at)))
                                (seen? (if (string=? section "")
                                           (cons new-line acc)
                                           (append acc (list new-line))))
                                (else (append
                                       acc
                                       (if
                                        (or
                                         (null? acc)
                                         (string=?
                                          (trim (car (last-pair acc)))
                                          ""))
                                        '()
                                        '(""))
                                       (list (string-append "[" section "]")
                                             new-line))))))
                (apply string-append
                       (map (lambda (l) (string-append l "\n")) acc)))
              (let* ((line (car ls))
                     (t (trim line))
                     (sec (section-of t)))
                (cond (sec (loop (cdr ls)
                                 sec
                                 (cons line acc)
                                 done?
                                 insert-at
                                 (or seen? (string=? sec section))))
                      ((and (equal? current section)
                            (not done?)
                            (not (string=? t ""))
                            (not (comment-line? t))
                            (string=? (car (split-entry t)) key))
                       ;; the key: drop its continuation lines too
                       (let skip ((rest (cdr ls)))
                         (if (and (pair? rest)
                                  (> (indent-of (car rest)) (indent-of line))
                                  (not (string=? (trim (car rest)) "")))
                             (skip (cdr rest))
                             (loop rest current
                                   (if new-line
                                       (cons
                                        (string-append
                                         (substring line 0 (indent-of line))
                                         new-line)
                                        acc)
                                       acc)
                                   #t
                                   insert-at
                                   seen?))))
                      ((and (equal? current section)
                            (not (string=? t ""))
                            (not (comment-line? t)))
                       (set! entry-indent (substring line 0 (indent-of line)))
                       (loop (cdr ls)
                             current
                             (cons line acc)
                             done?
                             (+ (length acc) 1)
                             seen?))
                      (else (loop (cdr ls)
                                  current
                                  (cons line acc)
                                  done?
                                  insert-at
                                  seen?))))))))

    (define (list-head l k)
      (if (= k 0) '() (cons (car l) (list-head (cdr l) (- k 1)))))

    (define (last-pair l) (if (null? (cdr l)) l (last-pair (cdr l))))

    ;; --- .env --------------------------------------------------------------------

    (define (dotenv-parse text)
      "Syntax: (dotenv-parse string)
Library: (scm ini)
Description: Reads a .env file's text into an alist of (name . value), as
  Docker Compose and the dotenv libraries do: NAME=value lines, an optional
  export in front, # comments (also after white space in unquoted
  values), 'single quotes' taken literally, \"double quotes\" with \\n,
  \\t, \\\" and \\\\ and over several lines, and ${NAME} or $NAME in
  unquoted and double-quoted values replaced by an earlier value or the
  environment's.
Example:
  (dotenv-parse \"export HOST=db\\nURL=\\\"postgres://${HOST}/app\\\"\\n\")
    => ((\"HOST\" . \"db\") (\"URL\" . \"postgres://db/app\"))"
      (let ((n (string-length text)))
        (define (skip-blank i)
          (if (and (< i n) (memv (string-ref text i) '(#\space #\tab)))
              (skip-blank (+ i 1))
              i))
        (define (skip-line i)
          (cond ((>= i n) n)
                ((char=? (string-ref text i) #\newline) (+ i 1))
                (else (skip-line (+ i 1)))))
        (define (name-char? c)
          (or (char-alphabetic? c) (char-numeric? c) (memv c '(#\_ #\. #\-))))
        (define (expand s env)
          (let ((m (string-length s))
                (out (open-output-string)))
            (let loop ((i 0))
              (cond ((>= i m) (get-output-string out))
                    ((and (char=? (string-ref s i) #\$) (< (+ i 1) m))
                     (let-values
                         (((name next)
                           (if (char=? (string-ref s (+ i 1)) #\{)
                               (let ((c (index-of s #\} (+ i 2))))
                                 (if c
                                     (values (substring s (+ i 2) c) (+ c 1))
                                     (values #f (+ i 1))))
                               (let scan ((j (+ i 1)))
                                 (if (and
                                      (< j m)
                                      (let ((c (string-ref s j)))
                                        (or (char-alphabetic? c)
                                            (char-numeric? c)
                                            (char=? c #\_))))
                                     (scan (+ j 1))
                                     (values
                                      (and (> j (+ i 1))
                                           (substring s (+ i 1) j))
                                      j))))))
                       (if name
                           (let* ((dash
                                   (let find ((k 0))
                                     (cond
                                      ((>= (+ k 1) (string-length name)) #f)
                                      ((and
                                        (char=? (string-ref name k) #\:)
                                        (char=? (string-ref name (+ k 1))
                                                #\-))
                                       k)
                                      (else (find (+ k 1))))))
                                  (var (if dash (substring name 0 dash) name))
                                  (default
                                   (and
                                    dash
                                    (substring name
                                               (+ dash 2)
                                               (string-length name))))
                                  (v (or
                                      (let ((p (assoc var env)))
                                        (and p (cdr p)))
                                      (get-environment-variable var))))
                             (write-string
                              (if (and (or (not v) (string=? v "")) default)
                                  default
                                  (or v ""))
                              out)
                             (loop next))
                           (begin
                             (write-char #\$ out)
                             (loop (+ i 1))))))
                    ((and (char=? (string-ref s i) #\\)
                          (< (+ i 1) m)
                          (char=? (string-ref s (+ i 1)) #\$))
                     (write-char #\$ out)
                     (loop (+ i 2)))
                    (else (write-char (string-ref s i) out)
                          (loop (+ i 1)))))))
        (let loop ((i 0) (env '()))
          (let ((i (skip-blank i)))
            (cond ((>= i n) env)
                  ((memv (string-ref text i) '(#\newline #\return #\#))
                   (loop (skip-line i) env))
                  (else (let* ((i (if (and
                                       (<= (+ i 7) n)
                                       (string=? (substring text i (+ i 7))
                                                 "export ")
                                       (not
                                        (index-of-before text #\= i (+ i 7))))
                                      (skip-blank (+ i 7))
                                      i))
                               (name-end
                                (let scan ((j i))
                                  (if (and (< j n)
                                           (name-char? (string-ref text j)))
                                      (scan (+ j 1))
                                      j)))
                               (name (substring text i name-end))
                               (j (skip-blank name-end)))
                          (if (or (string=? name "")
                                  (>= j n)
                                  (not (char=? (string-ref text j) #\=)))
                              (error "dotenv-parse: not NAME=value"
                                     (substring
                                      text
                                      i
                                      (let e ((k i))
                                        (if
                                         (or
                                          (>= k n)
                                          (char=? (string-ref text k)
                                                  #\newline))
                                         k
                                         (e (+ k 1))))))
                              (let ((v (skip-blank (+ j 1))))
                                (cond ((and (< v n)
                                            (char=? (string-ref text v) #\'))
                                       (let
                                           ((close
                                             (index-of text #\' (+ v 1))))
                                         (unless close
                                           (error
                                            "dotenv-parse: a ' without its end"
                                            name))
                                         (loop
                                          (skip-line close)
                                          (alist-set
                                           env
                                           name
                                           (substring text (+ v 1) close)))))
                                      ((and (< v n)
                                            (char=? (string-ref text v) #\"))
                                       (let ((out (open-output-string)))
                                         (let dq ((k (+ v 1)))
                                           (cond
                                            ((>= k n)
                                             (error
                                              "dotenv-parse: a \" without its end"
                                              name))
                                            ((char=? (string-ref text k) #\")
                                             (loop
                                              (skip-line k)
                                              (alist-set
                                               env
                                               name
                                               (expand (get-output-string out)
                                                       env))))
                                            ((and
                                              (char=? (string-ref text k) #\\)
                                              (< (+ k 1) n))
                                             (let
                                                 ((c
                                                   (string-ref text (+ k 1))))
                                               (case c
                                                 ((#\n)
                                                  (write-char #\newline out))
                                                 ((#\t)
                                                  (write-char #\tab out))
                                                 ((#\r)
                                                  (write-char #\return out))
                                                 ((#\" #\\)
                                                  (write-char c out))
                                                 ((#\$)
                                                  (write-string "\\$" out))
                                                 (else (write-char #\\ out)
                                                       (write-char c out)))
                                               (dq (+ k 2))))
                                            (else
                                             (write-char (string-ref text k)
                                                         out)
                                             (dq (+ k 1)))))))
                                      (else
                                       (let*
                                           ((end
                                             (let e ((k v))
                                               (if
                                                (or
                                                 (>= k n)
                                                 (memv (string-ref text k)
                                                       '(#\newline #\return)))
                                                k
                                                (e (+ k 1)))))
                                            (raw (substring text v end))
                                            ;; # after white space starts a comment
                                            (raw
                                             (let c ((k 0))
                                               (cond
                                                ((>= k (string-length raw))
                                                 raw)
                                                ((and
                                                  (char=? (string-ref raw k)
                                                          #\#)
                                                  (or
                                                   (= k 0)
                                                   (char-whitespace?
                                                    (string-ref raw
                                                                (- k 1)))))
                                                 (substring raw 0 k))
                                                (else (c (+ k 1)))))))
                                         (loop
                                          end
                                          (alist-set
                                           env
                                           name
                                           (expand (trim raw)
                                                   env)))))))))))))))

    (define (index-of-before s c from to)
      (let loop ((i from))
        (cond ((>= i to) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (dotenv-read-file path)
      "Syntax: (dotenv-read-file path)
Library: (scm ini)
Description: Reads the .env file at path, as dotenv-parse does; '() if it
  does not exist, as a missing .env usually means none.
Example:
  (dotenv-ref (dotenv-read-file \".env\") \"DATABASE_URL\")"
      (if (file-exists? path) (dotenv-parse (read-file path)) '()))

    (define (dotenv-ref env name . default)
      "Syntax: (dotenv-ref env name [default])
Library: (scm ini)
Description: Returns the value of name: from the process environment if it
  is set there (so that the environment overrides the .env file, as usual),
  else from env, the alist of dotenv-parse or dotenv-read-file, else
  default (#f). Programs started with start-program get env with
  (env ,env) in their options.
Example:
  (dotenv-ref (dotenv-read-file \".env\") \"PORT\" \"8080\")"
      (or (get-environment-variable name)
          (let ((p (assoc name env))) (and p (cdr p)))
          (and (pair? default) (car default))))

    ;; --- .properties -------------------------------------------------------------

    (define (properties-parse text)
      "Syntax: (properties-parse string)
Library: (scm ini)
Description: Reads Java .properties text into an alist of (key . value):
  key = value, key: value or key value; # and ! comments; a line ending
  in an odd number of backslashes continues on the next line (its leading
  white space dropped); escapes \\t \\n \\r \\f \\uXXXX and \\ before any other
  character (\\= \\: \\  \\\\). A key that comes again keeps the last value.
Example:
  (properties-parse \"# app\\ngreeting = Hello,\\\\\\n   World\\npath=C\\\\:\\\\\\\\tmp\\n\")
    => ((\"greeting\" . \"Hello,World\") (\"path\" . \"C:\\\\tmp\"))"
      ;; join continued lines first
      (let* ((logical (let loop ((ls (string->lines text))
                                 (acc '())
                                 (cur #f))
                        (if (null? ls)
                            (reverse (if cur (cons cur acc) acc))
                            (let* ((line
                                    (if cur (trim-left (car ls)) (car ls)))
                                   (joined
                                    (if cur (string-append cur line) line))
                                   (cont? (odd? (trailing-backslashes line))))
                              (if (and (not cur)
                                       (let ((t (trim-left line)))
                                         (or
                                          (string=? t "")
                                          (memv (string-ref t 0)
                                                '(#\# #\!)))))
                                  (loop (cdr ls) acc #f)
                                  (if cont?
                                      (loop
                                       (cdr ls)
                                       acc
                                       (substring
                                        joined
                                        0
                                        (- (string-length joined) 1)))
                                      (loop (cdr ls)
                                            (cons joined acc)
                                            #f)))))))
             (entries (map (lambda (l)
                             (let* ((l (trim-left l))
                                    (n (string-length l))
                                    ;; the key ends at an unescaped =, : or white space
                                    (kend
                                     (let scan ((i 0))
                                       (cond
                                        ((>= i n) n)
                                        ((char=? (string-ref l i) #\\)
                                         (scan (+ i 2)))
                                        ((memv (string-ref l i)
                                               '(#\= #\: #\space #\tab #\xC))
                                         i)
                                        (else (scan (+ i 1))))))
                                    (vstart
                                     (let skip ((i kend) (sep? #f))
                                       (cond
                                        ((>= i n) n)
                                        ((memv (string-ref l i)
                                               '(#\space #\tab #\xC))
                                         (skip (+ i 1) sep?))
                                        ((and
                                          (not sep?)
                                          (memv (string-ref l i) '(#\= #\:)))
                                         (skip (+ i 1) #t))
                                        (else i)))))
                               (cons (unescape-properties
                                      (substring l 0 (min kend n)))
                                     (unescape-properties
                                      (substring l vstart n)))))
                           logical)))
        (let loop ((es entries) (acc '()))
          (if (null? es)
              acc
              (loop (cdr es) (alist-set acc (caar es) (cdar es)))))))

    (define (trim-left s)
      (let loop ((i 0))
        (if (and (< i (string-length s))
                 (memv (string-ref s i) '(#\space #\tab #\xC)))
            (loop (+ i 1))
            (substring s i (string-length s)))))

    (define (trailing-backslashes s)
      (let loop ((i (- (string-length s) 1))
                 (k 0))
        (if (and (>= i 0) (char=? (string-ref s i) #\\))
            (loop (- i 1) (+ k 1))
            k)))

    (define (unescape-properties s)
      (let ((n (string-length s))
            (out (open-output-string)))
        (let loop ((i 0))
          (cond ((>= i n) (get-output-string out))
                ((and (char=? (string-ref s i) #\\) (< (+ i 1) n))
                 (let ((c (string-ref s (+ i 1))))
                   (case c
                     ((#\t) (write-char #\tab out) (loop (+ i 2)))
                     ((#\n) (write-char #\newline out) (loop (+ i 2)))
                     ((#\r) (write-char #\return out) (loop (+ i 2)))
                     ((#\f) (write-char #\xC out) (loop (+ i 2)))
                     ((#\u)
                      (let
                          ((code (and (<= (+ i 6) n)
                                      (string->number
                                       (substring s (+ i 2) (+ i 6))
                                       16))))
                        (unless code
                          (error "properties-parse: bad \\u escape" s))
                        (write-char (integer->char code) out)
                        (loop (+ i 6))))
                     (else (write-char c out) (loop (+ i 2))))))
                (else (write-char (string-ref s i) out) (loop (+ i 1)))))))

    (define (escape-properties s key?)
      (let ((out (open-output-string)))
        (let loop ((i 0))
          (when (< i (string-length s))
            (let ((c (string-ref s i)))
              (case c
                ((#\\) (write-string "\\\\" out))
                ((#\newline) (write-string "\\n" out))
                ((#\return) (write-string "\\r" out))
                ((#\tab) (write-string "\\t" out))
                ((#\xC) (write-string "\\f" out))
                ((#\= #\: #\# #\!) (write-char #\\ out) (write-char c out))
                ((#\space)
                 (if (or key? (= i 0))
                     (write-string "\\ " out)
                     (write-char c out)))
                (else (write-char c out))))
            (loop (+ i 1))))
        (get-output-string out)))

    (define (properties->string alist)
      "Syntax: (properties->string alist)
Library: (scm ini)
Description: Returns alist of (key . value) strings as .properties text,
  one key=value per line, escaped so that it reads back the same. The text
  is meant to be written as UTF-8, as Java 9 and later read it.
Example:
  (properties->string '((\"a.b\" . \"x=1\") (\"msg\" . \"two\\nlines\")))
    => \"a.b=x\\\\=1\\nmsg=two\\\\nlines\\n\""
      (apply string-append
             (map (lambda (e)
                    (unless (and (string? (car e)) (string? (cdr e)))
                      (error
                       "properties->string: keys and values must be strings"
                       e))
                    (string-append (escape-properties (car e) #t)
                                   "="
                                   (escape-properties (cdr e) #f)
                                   "\n"))
                  alist)))

    (define (properties-read-file path)
      "Syntax: (properties-read-file path)
Library: (scm ini)
Description: Reads the .properties file at path (UTF-8), as
  properties-parse does.
Example:
  (cdr (assoc \"server.port\" (properties-read-file \"application.properties\")))"
      (properties-parse (read-file path)))))
