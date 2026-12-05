(define-library (scm geiser)
  (import (scheme base)
          (scheme char)
          (scheme cxr)
          (scheme eval)
          (scheme file)
          (scheme load)
          (scheme read)
          (scheme write)
          (only (scm core) set-current-output-port)
          (scm doc)
          (only (scm fs) current-directory)
          (scm macro)
          (scm module)
          (scm repl))
  (export geiser:add-to-load-path
          geiser:autodoc
          geiser:completions
          geiser:eval
          geiser:load-file
          geiser:macroexpand
          geiser:module-completions
          geiser:module-exports
          geiser:module-location
          geiser:newline
          geiser:no-values
          geiser:note-form
          geiser:symbol-location)
  (begin

    ;; ---------- helpers ----------

    (define (write-to-string form)
      (let ((p (open-output-string)))
        (write form p)
        (get-output-string p)))

    (define (str-prefix? prefix s)
      (let ((np (string-length prefix))
            (ns (string-length s)))
        (and (<= np ns)
             (let loop ((i 0))
               (cond ((= i np) #t)
                     ((char=? (string-ref prefix i) (string-ref s i))
                      (loop (+ i 1)))
                     (else #f))))))

    (define (->string x)
      (cond ((string? x) x)
            ((symbol? x) (symbol->string x))
            (else (write-to-string x))))

    (define (condition->string err)
      (cond ((error-object? err)
             (let ((msg (error-object-message err))
                   (irritants (error-object-irritants err)))
               (if (null? irritants)
                   msg
                   (string-append msg " " (write-to-string irritants)))))
            (else (write-to-string err))))

    (define (geiser-environment module)
      ;; Geiser sends the module as a library-name list, #f or '() (no module
      ;; context). With no module context evaluate in the current module (the
      ;; REPL namespace when driven by Geiser); otherwise in the given module.
      (cond ((eq? module #f) (current-module))
            ((null? module) (current-module))
            ((pair? module) module)
            (else (current-module))))

    ;; Run THUNK with the default output port redirected into a string, and
    ;; return the Geiser retort alist ((result . <printed>) (output . <stdout>)).
    ;; Errors are captured and reported as the result rather than thrown, so the
    ;; driving REPL never sees an exception for a Geiser request.
    (define (run-capturing thunk)
      (let ((out (open-output-string))
            (saved (current-output-port))
            (failed #f)
            (message #f))
        (let ((value (dynamic-wind
                       (lambda () (set-current-output-port out))
                       (lambda ()
                         (guard
                             (err (#t
                                   (set! failed #t)
                                   (set! message (condition->string err))
                                   #f))
                           (thunk)))
                       (lambda () (set-current-output-port saved)))))
          ;; an error: Geiser's error entry, and no result (so that output
          ;; that ends like a message is no error)
          (if failed
              (list (list 'result)
                    (cons 'output (get-output-string out))
                    (list 'error (cons 'key 'error) (cons 'msg message)))
              (list (list 'result (write-to-string value))
                    (cons 'output (get-output-string out)))))))

    ;; ---------- the definitions seen (autodoc, symbol locations) ----------

    ;; name -> (params file line): the parameter list of a procedure
    ;; definition evaluated or loaded through Geiser (#f if it is no
    ;; procedure), and where it is (file and line, or #f)
    (define definitions '())

    (define (note-definition! name params file line)
      (set! definitions
            (cons (list name params file line)
                  (let loop ((ds definitions))
                    (cond ((null? ds) '())
                          ((eq? (caar ds) name) (cdr ds))
                          (else (cons (car ds) (loop (cdr ds)))))))))

    (define (definition-of name) (assq name definitions))

    ;; the definitions in form (in begin, define-library and its begin too),
    ;; each as (name params)
    (define (form-definitions form)
      (cond ((not (pair? form)) '())
            ((and (eq? (car form) 'define) (pair? (cdr form)))
             (let ((target (cadr form)))
               (cond ((and (pair? target) (symbol? (car target)))
                      (list (list (car target) (cdr target))))
                     ((and (pair? target) (pair? (car target)))
                      ;; curried: (define ((f a) b) ...)
                      (form-definitions (list 'define (car target))))
                     ((and (symbol? target) (pair? (cddr form))
                           (pair? (caddr form)) (eq? (car (caddr form)) 'lambda)
                           (pair? (cdr (caddr form))))
                      (list (list target (cadr (caddr form)))))
                     ((symbol? target) (list (list target #f)))
                     (else '()))))
            ((memq (car form) '(begin define-library))
             (let loop ((fs (cdr form)) (acc '()))
               (if (pair? fs)
                   (loop (cdr fs) (append acc (form-definitions (car fs))))
                   acc)))
            (else '())))

    (define (note-form! form file text)
      (for-each (lambda (d)
                  (note-definition! (car d) (cadr d) file
                                    (and text (definition-line text (car d)))))
                (form-definitions form)))

    ;; the line (from 1) of the definition of name in text: "(define (name"
    ;; or "(define name" followed by a delimiter, or #f
    (define (definition-line text name)
      (let ((n (symbol->string name))
            (len (string-length text)))
        (define (delimiter? i)
          (or (>= i len)
              (let ((c (string-ref text i)))
                (or (char-whitespace? c) (memv c '(#\( #\) #\;))))))
        (define (match-at? i s)
          (let ((m (string-length s)))
            (and (<= (+ i m) len) (string=? s (substring text i (+ i m))))))
        (let loop ((i 0) (line 1))
          (cond ((>= i len) #f)
                ((char=? (string-ref text i) #\newline) (loop (+ i 1) (+ line 1)))
                ((and (match-at? i "(define")
                      (let skip ((j (+ i 7)))
                        (cond ((and (< j len) (char-whitespace? (string-ref text j)))
                               (skip (+ j 1)))
                              ((and (< j len) (char=? (string-ref text j) #\())
                               (let ((k (+ j 1)))
                                 (and (match-at? k n) (delimiter? (+ k (string-length n))))))
                              (else (and (> j (+ i 7)) (match-at? j n)
                                         (delimiter? (+ j (string-length n))))))))
                 line)
                (else (loop (+ i 1) line))))))

    ;; the absolute form of path (for an editor's jump to a definition)
    (define (absolute path)
      (if (and (> (string-length path) 0)
               (or (char=? (string-ref path 0) #\/)
                   (and (> (string-length path) 2) (char=? (string-ref path 1) #\:))))
          path
          (let ((dir (current-directory)))
            (if (and (> (string-length dir) 0)
                     (memv (string-ref dir (- (string-length dir) 1)) '(#\/ #\\)))
                (string-append dir path)
                (string-append dir "/" path)))))

    (define (file->string path)
      (call-with-input-file path
        (lambda (p)
          (let loop ((acc '()))
            (let ((s (read-string 65536 p)))
              (if (eof-object? s)
                  (apply string-append (reverse acc))
                  (loop (cons s acc))))))))

    (define (file-forms path)
      (call-with-input-file path
        (lambda (p)
          (let loop ((acc '()))
            (let ((x (read p)))
              (if (eof-object? x) (reverse acc) (loop (cons x acc))))))))

    ;; ---------- evaluation ----------

    (define (geiser:eval module form . rest)
      "Syntax: (geiser:eval module form)
Library: (scm geiser)
Description: Geiser protocol entry point. Evaluates form in the namespace of
module (a library-name list, or #f for the REPL namespace) while capturing
default output, and returns an association list of the form
((result <printed-value>) (output . <captured-output>)) that the Geiser Emacs
frontend reads back. An evaluation error is not raised: the retort is then
((result) (output . <captured-output>) (error (key . error) (msg . <message>))).
The parameters of the procedures form defines are noted for geiser:autodoc.
Example:
  (geiser:eval #f '(+ 1 2)) => ((result \"3\") (output . \"\"))"
      (run-capturing (lambda ()
                       (let ((value (eval form (geiser-environment module))))
                         (note-form! form #f #f)
                         value))))

    (define (geiser:load-file path . rest)
      "Syntax: (geiser:load-file path)
Library: (scm geiser)
Description: Geiser protocol entry point used when loading a file from Emacs.
Loads path while capturing output and returns the same retort alist as
geiser:eval. The parameters and locations of the file's definitions are noted
for geiser:autodoc and geiser:symbol-location.
Example:
  (geiser:load-file \"foo.scm\")"
      (run-capturing (lambda ()
                       (let ((value (load path)))
                         ;; where the file's definitions are
                         (guard (e (#t #f))
                           (let ((text (file->string path)))
                             (for-each (lambda (f) (note-form! f (absolute path) text))
                                       (file-forms path))))
                         value))))

    ;; ---------- completion ----------

    (define (geiser:completions prefix . rest)
      "Syntax: (geiser:completions prefix)
Library: (scm geiser)
Description: Geiser protocol entry point for identifier completion. Returns the
list of names visible in the current module that start with prefix.
Example:
  (geiser:completions \"ca\") => (\"caar\" \"cadr\" \"car\" \"case\" ...)"
      (repl-completions (->string prefix)))

    (define (geiser:module-completions prefix . rest)
      "Syntax: (geiser:module-completions prefix)
Library: (scm geiser)
Description: Geiser protocol entry point for module-name completion. Returns the
list of loaded module names (as written strings) starting with prefix.
Example:
  (geiser:module-completions \"(scheme\") => (\"(scheme base)\" ...)"
      (let ((p (->string prefix)))
        (let loop ((ms (modules))
                   (acc '()))
          (cond ((null? ms) (reverse acc))
                (else (let ((name (write-to-string (car ms))))
                        (if (str-prefix? p name)
                            (loop (cdr ms) (cons name acc))
                            (loop (cdr ms) acc))))))))

    ;; ---------- autodoc ----------

    ;; Turn a signature string like "(map proc list1 list2 ...)" into the
    ;; argument structure Geiser expects:
    ;;   (id ("args" (("required" ...) ("optional" ...) ("key") ("module" #f))))
    (define (parse-arglist id sig)
      (guard (e (#t (list id '())))
        (let ((form (read (open-input-string sig))))
          (if (pair? form)
              (let loop ((args (cdr form))
                         (req '())
                         (opt '()))
                (cond ((null? args)
                       (list id
                             (list "args"
                                   (list (cons "required" (reverse req))
                                         (cons "optional" (reverse opt))
                                         (list "key")
                                         (list "module" #f)))))
                      ((symbol? args) ; dotted rest argument
                       (list id
                             (list "args"
                                   (list
                                    (cons "required" (reverse req))
                                    (cons "optional"
                                          (reverse (cons "..." opt)))
                                    (list "key")
                                    (list "module" #f)))))
                      ((eq? (car args) '...)
                       (loop (cdr args) req (cons "..." opt)))
                      (else (loop (cdr args) (cons (car args) req) opt))))
              (list id '())))))

    (define (operator-arglist id)
      (let ((info (repl-syntax-info id)))
        (if (or (not info) (not (pair? info)) (= 0 (string-length (cadr info))))
            (defined-arglist id)
            (parse-arglist id (cadr info)))))

    ;; a procedure defined through Geiser (no documented signature): its
    ;; parameters
    (define (defined-arglist id)
      (let ((d (definition-of id)))
        (if (and d (cadr d))
            (parse-arglist id (write-to-string (cons id (cadr d))))
            (list id '()))))

    (define (geiser:autodoc ids . rest)
      "Syntax: (geiser:autodoc ids)
Library: (scm geiser)
Description: Geiser protocol entry point for autodoc (echo-area signatures).
Given a list of operator symbols, returns their argument descriptions derived
from the documented Syntax: lines.
Example:
  (geiser:autodoc '(map))"
      (cond ((null? ids) '())
            ((not (list? ids)) (geiser:autodoc (list ids)))
            ((not (symbol? (car ids))) (geiser:autodoc (cdr ids)))
            (else (map operator-arglist ids))))

    ;; ---------- locations (jump to definition) ----------

    (define (geiser:symbol-location symbol . rest)
      "Syntax: (geiser:symbol-location symbol)
Library: (scm geiser)
Description: Geiser protocol entry point for jumping to a definition. For a
definition in a file loaded with geiser:load-file, returns its location as
((\"file\" . path) (\"line\" . line) (\"column\" . 0)); else the empty list
(Geiser then reports no location).
Example:
  (geiser:symbol-location 'sq) => ((\"file\" . \"/src/m.scm\") (\"line\" . 3) (\"column\" . 0))"
      (let ((d (and (symbol? symbol) (definition-of symbol))))
        (if (and d (caddr d) (cadddr d))
            (list (cons "file" (caddr d)) (cons "line" (cadddr d)) (cons "column" 0))
            '())))

    (define (geiser:module-location module . rest)
      "Syntax: (geiser:module-location module)
Library: (scm geiser)
Description: Geiser protocol entry point for jumping to a module definition. Not
tracked in this implementation; always returns the empty list."
      '())

    ;; ---------- misc protocol entry points ----------

    (define (geiser:macroexpand form . rest)
      "Syntax: (geiser:macroexpand form)
Library: (scm geiser)
Description: Geiser protocol entry point for macro expansion. Returns the fully
expanded form rendered as a string.
Example:
  (geiser:macroexpand '(when #t 1)) => \"(if #t (begin 1) )\""
      (write-to-string (macroexpand form)))

    (define (geiser:module-exports module . rest)
      "Syntax: (geiser:module-exports module)
Library: (scm geiser)
Description: Geiser protocol entry point for the module browser. Returns the
exported bindings of module grouped into procs/syntax/vars."
      (let ((exports (guard (e (#t '())) (%module-exports module))))
        (list (list "modules")
              (cons "procs" (map (lambda (s) (list (->string s))) exports))
              (list "syntax")
              (list "vars"))))

    (define (geiser:add-to-load-path directory . rest)
      "Syntax: (geiser:add-to-load-path directory)
Library: (scm geiser)
Description: Geiser protocol entry point. Prepends directory to the module
search path."
      (module-search-path! (cons directory (module-search-path)))
      (geiser:no-values))

    (define (geiser:no-values . rest)
      "Syntax: (geiser:no-values)
Library: (scm geiser)
Description: Geiser protocol entry point representing the absence of a value.
Returns an unspecified value."
      (if #f #f))

    (define (geiser:note-form form)
      "Syntax: (geiser:note-form form)
Library: (scm geiser)
Description: Notes the procedures form defines (their parameters), for
geiser:autodoc. The REPL of scm --geiser calls it for the forms typed in it,
which reach it without geiser:eval.
Example:
  (geiser:note-form '(define (sq x) (* x x)))"
      (note-form! form #f #f))

    (define (geiser:newline . rest)
      "Syntax: (geiser:newline)
Library: (scm geiser)
Description: Geiser protocol entry point. Writes a newline to the current output
port."
      (newline))))
