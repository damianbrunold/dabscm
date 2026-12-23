;; Bootstrap: bind primitives needed by library.scm
(define car (%primitive "car"))
(define cdr (%primitive "cdr"))
(define caar (%primitive "caar"))
(define cadr (%primitive "cadr"))
(define cons (%primitive "cons"))
(define pair? (%primitive "pair?"))
(define null? (%primitive "null?"))
(define append (%primitive "append"))
(define memq (%primitive "memq"))
(define list-ref (%primitive "list-ref"))
(define eq? (%primitive "eq?"))
(define eqv? (%primitive "eqv?"))
(define equal? (%primitive "equal?"))
(define not (%primitive "not"))
(define error (%primitive "error"))
(define = (%primitive "="))
(define < (%primitive "<"))
(define > (%primitive ">"))
(define + (%primitive "+"))
(define - (%primitive "-"))
(define * (%primitive "*"))
(define quotient (%primitive "quotient"))
(define symbol? (%primitive "symbol?"))
(define number? (%primitive "number?"))
(define boolean? (%primitive "boolean?"))
(define char? (%primitive "char?"))
(define string? (%primitive "string?"))
(define vector? (%primitive "vector?"))
(define vector (%primitive "vector"))
(define vector-ref (%primitive "vector-ref"))
(define vector-set! (%primitive "vector-set!"))
(define vector-length (%primitive "vector-length"))
(define string->symbol (%primitive "string->symbol"))
(define symbol->string (%primitive "symbol->string"))
(define apply (%primitive "apply"))
(define gensym (%primitive "gensym"))
(define call-with-current-continuation
  (%primitive "call-with-current-continuation"))
(define call-with-values (%primitive "call-with-values"))
(define values (%primitive "values"))
(define read (%primitive "read"))
(define list? (%primitive "list?"))
(define *input-port* (%primitive "*input-port*"))
(define *output-port* (%primitive "*output-port*"))
(define *error-port* (%primitive "*error-port*"))
(define first (%primitive "first"))
(define second (%primitive "second"))
(define length (%primitive "length"))
(define member (%primitive "member"))
(define list (%primitive "list"))

;; Source location
(define current-source-location (%primitive "current-source-location"))

;; Macro system support primitives
(define syntax->datum (%primitive "syntax->datum"))
(define datum->syntax (%primitive "datum->syntax"))
(define identifier? (%primitive "identifier?"))
(define free-identifier=? (%primitive "free-identifier=?"))
(define bound-identifier=? (%primitive "bound-identifier=?"))
(define generate-temporaries (%primitive "generate-temporaries"))

(define cdar (%primitive "cdar"))
(define cddr (%primitive "cddr"))
(define caddr (%primitive "caddr"))

(define (third pair)
  "Syntax: (third pair)
Library: (scm core)
Description: Returns the third element of a list. Equivalent to (caddr pair).
Example:
  (third '(a b c)) => c"
  (car (cdr (cdr pair))))

;; R7RS auxiliary syntax — must be bound before macros that use them as literals.
;; Their values are irrelevant; only the binding identity matters for

(define-syntax and
  "Syntax: (and expr ...)
Library: (scheme base)
Description: Evaluates expressions left to right. Returns #f if any expression evaluates to #f, otherwise returns the value of the last expression. With no arguments, returns #t.
Example:
  (and 1 2 3) => 3
  (and 1 #f 3) => #f
  (and) => #t"
  (syntax-rules ()
    ((and) #t)
    ((and e) e)
    ((and e1 e2 ...) (if e1 (and e2 ...) #f))))

(define-syntax or
  "Syntax: (or expr ...)
Library: (scheme base)
Description: Evaluates expressions left to right. Returns the value of the first expression that is not #f, or #f if all expressions are #f. With no arguments, returns #f.
Example:
  (or #f #f 3) => 3
  (or #f #f #f) => #f
  (or) => #f"
  (syntax-rules ()
    ((or) #f)
    ((or e) e)
    ((or e1 e2 ...) (let ((t e1)) (if t t (or e2 ...))))))

(define (constant? obj)
  "Syntax: (constant? obj)
Library: (scm core)
Description: Returns #t if obj is a self-quoting constant: a number, boolean, character, string, or a quoted datum. Used internally by the quasiquote expander.
Example:
  (constant? 42) => #t
  (constant? 'x) => #f
  (constant? '(quote foo)) => #t"
  (or (number? obj)
      (boolean? obj)
      (char? obj)
      (string? obj)
      (and (pair? obj) (eq? (car obj) 'quote))))

(define-syntax cond
  "Syntax: (cond (test expr ...) ... (else expr ...))
Library: (scheme base)
Description: Evaluates each test in order. When a test is true, evaluates its associated expressions and returns the last. The else clause matches unconditionally. Supports (test => proc) syntax, which calls proc with the test result.
Example:
  (cond ((= 1 2) 'no) ((= 1 1) 'yes) (else 'other)) => yes
  (cond ((assv 2 '((1 a) (2 b))) => cdr) (else #f)) => (b)"
  (syntax-rules (else =>)
    ((cond (else e1 e2 ...)) (begin e1 e2 ...))
    ((cond (test => proc) rest ...)
     (let ((tmp test)) (if tmp (proc tmp) (cond rest ...))))
    ((cond (test) rest ...) (or test (cond rest ...)))
    ((cond (test e1 e2 ...) rest ...)
     (if test (begin e1 e2 ...) (cond rest ...)))
    ((cond) (if #f #f))))

(define assq (%primitive "assq"))

(define assv (%primitive "assv"))

(define %assoc (%primitive "assoc"))

(define (assoc x ls . rest)
  "Syntax: (assoc key alist)
Library: (scheme base)
Description: Searches association list alist for a pair whose car is equal? to key. Returns the first matching pair, or #f if none is found. An optional third argument may supply an alternative comparison procedure.
Example:
  (assoc \"b\" '((\"a\" 1) (\"b\" 2))) => (b 2)
  (assoc 2.0 '((1 a) (2 b)) =) => (2 b)"
  (if (null? rest)
      (%assoc x ls)
      (let ((compare (car rest)))
        (let loop ((ls ls))
          (cond ((null? ls) #f)
                ((compare x (first (first ls))) (first ls))
                (else (loop (cdr ls))))))))

(define (vector->list v . args)
  "Syntax: (vector->list vector)
Library: (scheme base)
Description: Returns a newly allocated list containing the elements of vector in order. Optional start and end indices (zero-based, exclusive end) may be supplied to convert a subrange.
Example:
  (vector->list #(a b c)) => (a b c)
  (vector->list #(a b c d) 1 3) => (b c)"
  (let ((start (if (null? args) 0 (car args)))
        (end (if (or (null? args) (null? (cdr args)))
                 (vector-length v)
                 (cadr args))))
    (let loop ((n (- end 1))
               (r '()))
      (if (< n start) r (loop (- n 1) (cons (vector-ref v n) r))))))

(define reverse (%primitive "reverse"))

(define-syntax case
  "Syntax: (case key ((datum ...) expr ...) ... (else expr ...))
Library: (scheme base)
Description: Evaluates key, then finds the first clause whose datum list
  contains a value eqv? to the key. Evaluates that clause's expressions and
  returns the last. Supports (datum ... => proc) syntax which calls proc with
  the key value. The else clause matches any key not matched by earlier clauses.
Example:
  (case (* 2 3)
    ((2 3 5 7) 'prime)
    ((1 4 6 8 9) 'composite)) => composite"
  (syntax-rules (else =>)
    ((case expr (else => proc)) (let ((t expr)) (proc t)))
    ((case expr (else body ...)) (begin expr body ...))
    ((case expr ((datum ...) => proc) rest ...)
     (let ((t expr)) (if (memv t '(datum ...)) (proc t) (case t rest ...))))
    ((case expr ((datum ...) body ...) rest ...)
     (let ((t expr))
          (if (memv t '(datum ...)) (begin body ...) (case t rest ...))))
    ((case expr) (if #f #f))))

(define-syntax do
  "Syntax: (do ((var init step) ...) (test result ...) body ...)
Library: (scheme base)
Description: Iterates by initializing each var to init, then on each iteration evaluating test: if true, evaluates result expressions and returns the last; otherwise evaluates body expressions and steps each var to the value of its step expression.
Example:
  (do ((i 0 (+ i 1)) (s 0 (+ s i)))
      ((= i 5) s)) => 10"
  (syntax-rules ()
    ((do ((var init step ...) ...) (test result ...) body ...)
     (let loop
          ((var init) ...)
          (if test
              (begin (if #f #f) result ...)
              (begin body ... (loop (do-step var step ...) ...)))))))

(define-syntax do-step
  (syntax-rules ()
    ((do-step var) var)
    ((do-step var step) step)))

(define-syntax with-values
  "Syntax: (with-values producer consumer)
Library: (scm core)
Description: Calls producer as a thunk and passes its multiple return values to consumer. A convenience wrapper around call-with-values.
Example:
  (with-values (lambda () (values 1 2)) +) => 3"
  (syntax-rules ()
    ((with-values producer consumer)
     (call-with-values (lambda () producer) consumer))))

(define (map f lst . more)
  "Syntax: (map proc list1 list2 ...)
Library: (scheme base)
Description: The lists must be lists, and proc must be a procedure taking as
  many arguments as there are lists and returning a single value. If more than
  one list is given and not all lists have the same length, map terminates when
  the shortest list runs out. Map applies proc element-wise to the elements of
  the lists and returns a list of the results, in order.
Example:
  (map cadr '((a b) (d e) (g h))) => (b e h)
  (map + '(1 2 3) '(4 5 6))      => (5 7 9)"
  (define (any-null? ls)
    (cond ((null? ls) #f)
          ((null? (car ls)) #t)
          (else (any-null? (cdr ls)))))
  (if (null? more)
      (let loop ((lst lst))
        (if (null? lst) '() (cons (f (car lst)) (loop (cdr lst)))))
      (let loop ((lists (cons lst more)))
        (if (any-null? lists)
            '()
            (cons (apply f (map car lists)) (loop (map cdr lists)))))))

(define-syntax unless
  "Syntax: (unless test body ...)
Library: (scheme base)
Description: Evaluates test. If the result is #f, evaluates each body expression in sequence and returns the last. If the test is true, does nothing and returns an unspecified value.
Example:
  (unless #f (display \"yes\")) => yes
  (unless #t (display \"no\"))  => (nothing printed)"
  (syntax-rules () ((unless test body ...) (if (not test) (begin body ...)))))

(define-syntax when
  "Syntax: (when test body ...)
Library: (scheme base)
Description: Evaluates test. If the result is true, evaluates each body expression in sequence and returns the last. If the test is #f, does nothing and returns an unspecified value.
Example:
  (when #t (display \"yes\")) => yes
  (when #f (display \"no\"))  => (nothing printed)"
  (syntax-rules () ((when test body ...) (if test (begin body ...)))))

;; for min and max (exact? and inexact are defined in (scheme base))
(define %exact? (%primitive "exact?"))
(define %inexact (%primitive "inexact"))

(define (min . ls)
  "Syntax: (min x ...)
Library: (scheme base)
Description: Returns the smallest of the given real numbers. Requires at least one argument.
  If any argument is inexact, so is the result.
Example:
  (min 3 1 4 1 5) => 1
  (min 0.5 1/2) => 0.5
  (min 1 2.0) => 1.0"
  ;; inexact if any argument is (R7RS)
  (let loop ((ls (cdr ls))
             (m (car ls))
             (any-inexact (not (%exact? (car ls)))))
    (cond ((null? ls) (if any-inexact (%inexact m) m))
          ((< (car ls) m)
           (loop (cdr ls) (car ls) (or any-inexact (not (%exact? (car ls))))))
          (else (loop (cdr ls) m (or any-inexact (not (%exact? (car ls)))))))))

(define (max . ls)
  "Syntax: (max x ...)
Library: (scheme base)
Description: Returns the largest of the given real numbers. Requires at least one argument.
  If any argument is inexact, so is the result.
Example:
  (max 3 1 4 1 5) => 5
  (max -1 -2 -3) => -1
  (max 1 2.0) => 2.0"
  ;; inexact if any argument is (R7RS)
  (let loop ((ls (cdr ls))
             (m (car ls))
             (any-inexact (not (%exact? (car ls)))))
    (cond ((null? ls) (if any-inexact (%inexact m) m))
          ((> (car ls) m)
           (loop (cdr ls) (car ls) (or any-inexact (not (%exact? (car ls))))))
          (else (loop (cdr ls) m (or any-inexact (not (%exact? (car ls)))))))))

(define (even? n)
  "Syntax: (even? n)
Library: (scheme base)
Description: Returns #t if n is an even integer, #f otherwise.
Example:
  (even? 4) => #t
  (even? 3) => #f"
  (= n (* 2 (quotient n 2))))

(define (odd? n)
  "Syntax: (odd? n)
Library: (scheme base)
Description: Returns #t if n is an odd integer, #f otherwise.
Example:
  (odd? 3) => #t
  (odd? 4) => #f"
  (not (even? n)))

(define (list-tail ls n)
  "Syntax: (list-tail list k)
Library: (scheme base)
Description: Returns the sublist of list obtained by omitting the first k elements. It is an error if list has fewer than k elements.
Example:
  (list-tail '(a b c d) 2) => (c d)
  (list-tail '(a b c) 0) => (a b c)"
  (if (= n 0) ls (list-tail (cdr ls) (- n 1))))

(define (filter proc lst)
  "Syntax: (filter pred list)
Library: (scheme base)
Description: Returns a newly allocated list containing only the elements of list for which pred returns a true value, preserving the original order.
Example:
  (filter odd? '(1 2 3 4 5)) => (1 3 5)
  (filter string? '(1 \"a\" #t \"b\")) => (a b)"
  (cond ((null? lst) '())
        ((proc (car lst)) (cons (car lst) (filter proc (cdr lst))))
        (else (filter proc (cdr lst)))))

(define syntax-error error)

(define *module-search-path* '("."))
(define (module-search-path)
  "Syntax: (module-search-path)
Library: (scm core)
Description: Returns the current list of directory paths searched when loading modules. The default is ('.'). Used by the module loader to locate .sld library files.
Example:
  (module-search-path) => (\".\")"
  *module-search-path*)

(define (module-search-path! path)
  "Syntax: (module-search-path! path)
Library: (scm core)
Description: Sets the module search path to path, which must be a list of directory strings. Subsequent module loads will search these directories.
Example:
  (module-search-path! '(\".\" \"/usr/share/scheme\"))"
  (set! *module-search-path* path))

;; Where the libraries of installed packages are: found when a library is
;; neither built in nor on the module search path. #f until first needed.
(define *package-search-path* #f)

(define (package-root)
  "Syntax: (package-root)
Library: (scm module)
Description: The directory `scm install` keeps the user's packages in:
  dabscm/packages below $XDG_DATA_HOME or ~/.local/share, on Windows below
  the application data folder. The libraries are in its lib directory.
Example:
  (package-root) => \"/home/me/.local/share/dabscm/packages\""
  ((lambda (getenv string-append)
     ((lambda (data-home home)
        (cond ((eq? ((%primitive "sys-platform")) 'windows)
               (string-append ((%primitive "special-folder-application-data"))
                              "/dabscm/packages"))
              ((and data-home (not (equal? data-home "")))
               (string-append data-home "/dabscm/packages"))
              (else (string-append
                     (if (and home (not (equal? home "")))
                         home
                         ((%primitive "special-folder-user-home")))
                     "/.local/share/dabscm/packages"))))
      (getenv "XDG_DATA_HOME")
      (getenv "HOME")))
   (%primitive "get-environment-variable")
   (%primitive "string-append")))

(define (package-search-path)
  "Syntax: (package-search-path)
Library: (scm module)
Description: The directories searched last for a library, after the built-in
  libraries and the module search path: those named by the environment
  variable SCM_PACKAGE_PATH (separated by \":\", on Windows \";\"), the
  user's installed packages, and on other systems than Windows
  /usr/local/share/dabscm/packages/lib and /usr/share/dabscm/packages/lib.
Example:
  (package-search-path) => (\"/home/me/.local/share/dabscm/packages/lib\" ...)"
  (if (not *package-search-path*)
      (set! *package-search-path* (%default-package-search-path)))
  *package-search-path*)

(define (package-search-path! paths)
  "Syntax: (package-search-path! paths)
Library: (scm module)
Description: Sets the list of directories searched for the libraries of
  installed packages. With the empty list a program uses no installed
  package.
Example:
  (package-search-path! '())"
  (set! *package-search-path* paths))

(define (%default-package-search-path)
  ((lambda (windows? env user)
     (append (if env (%split-path env (if windows? #\; #\:)) '())
             (cons user
                   (if windows?
                       '()
                       '("/usr/local/share/dabscm/packages/lib"
                         "/usr/share/dabscm/packages/lib")))))
   (eq? ((%primitive "sys-platform")) 'windows)
   ((%primitive "get-environment-variable") "SCM_PACKAGE_PATH")
   ((%primitive "string-append") (package-root) "/lib")))

;; the non-empty parts of s between the characters sep
(define (%split-path s sep)
  (define n ((%primitive "string-length") s))
  (define (part start end rest)
    (if (= start end)
        rest
        (cons ((%primitive "substring") s start end) rest)))
  (define (split i end)
    (cond ((< i 0) (part 0 end '()))
          ((eqv? ((%primitive "string-ref") s i) sep)
           (append (split (- i 1) i) (part (+ i 1) end '())))
          (else (split (- i 1) end))))
  (split (- n 1) n))

(define *modules* '())
(define (modules) *modules*)

(define (current-input-port . new)
  "Syntax: (current-input-port)
Library: (scheme base)
Description: Returns the current default input port. Read operations that do not specify a port use this port. Initially bound to the standard input. Like a parameter object, it can be rebound with
  parameterize; called with a port, it sets the port (as set-current-input-port).
Example:
  (current-input-port) => #<input-port>
  (parameterize ((current-input-port p)) ...)"
  (if (pair? new) (set! *input-port* (car new)) *input-port*))

(define (current-output-port . new)
  "Syntax: (current-output-port)
Library: (scheme base)
Description: Returns the current default output port. Write and display operations that do not specify a port use this port. Initially bound to the standard output. Like a parameter object, it can be rebound with
  parameterize; called with a port, it sets the port (as set-current-output-port).
Example:
  (current-output-port) => #<output-port>
  (parameterize ((current-output-port p)) ...)"
  (if (pair? new) (set! *output-port* (car new)) *output-port*))

(define (current-error-port . new)
  "Syntax: (current-error-port)
Library: (scheme base)
Description: Returns the current default error output port. Error messages are written to this port. Initially bound to the standard error. Like a parameter object, it can be rebound with
  parameterize; called with a port, it sets the port (as set-current-error-port).
Example:
  (current-error-port) => #<output-port>
  (parameterize ((current-error-port p)) ...)"
  (if (pair? new) (set! *error-port* (car new)) *error-port*))

(define (set-current-input-port port)
  "Syntax: (set-current-input-port port)
Library: (scm core)
Description: Sets the current default input port to port. Subsequent read operations without an explicit port argument will read from port.
Example:
  (set-current-input-port (open-input-file \"input.txt\"))"
  (set! *input-port* port))

(define (set-current-output-port port)
  "Syntax: (set-current-output-port port)
Library: (scm core)
Description: Sets the current default output port to port. Subsequent write and display operations without an explicit port argument will write to port.
Example:
  (set-current-output-port (open-output-file \"output.txt\"))"
  (set! *output-port* port))

(define (set-current-error-port port)
  "Syntax: (set-current-error-port port)
Library: (scm core)
Description: Sets the current default error port to port. Subsequent error output without an explicit port argument will write to port.
Example:
  (set-current-error-port (open-output-file \"errors.txt\"))"
  (set! *error-port* port))

;; call/cc that runs the dynamic-wind before/after thunks when a
;; continuation is invoked from another dynamic extent, and restores the
;; exception handlers of its capture. (scheme base) re-exports it, so
;; programs importing (scm core) after (scheme base) get the same call/cc.
;; The winders list lives in the VM (%winders-get/%winders-set!) and is
;; extended by dynamic-wind in (scheme base).
(define %winders-get (%primitive "%winders-get"))
(define %winders-set! (%primitive "%winders-set!"))
(define %exception-handlers-get (%primitive "%exception-handlers-get"))
(define %exception-handlers-set! (%primitive "%exception-handlers-set!"))

(define (%common-tail x y)
  (let ((lx (length x))
        (ly (length y)))
    (let loop ((x (if (> lx ly) (list-tail x (- lx ly)) x))
               (y (if (> ly lx) (list-tail y (- ly lx)) y)))
      (if (eq? x y) x (loop (cdr x) (cdr y))))))

(define (%do-wind new)
  (let ((tail (%common-tail new (%winders-get))))
    (let f ((l (%winders-get)))
      (if (not (eq? l tail))
          (begin
            (%winders-set! (cdr l))
            ((cdr (car l)))
            (f (cdr l)))))
    (let f ((l new))
      (if (not (eq? l tail))
          (begin
            (f (cdr l))
            ((car (car l)))
            (%winders-set! l))))))

(define call/cc
  (let ((c call-with-current-continuation)
        (ec (%primitive "%call-with-escape-continuation"))
        (escape-only? (%primitive "%escape-only-receiver?")))
    (lambda (f)
      ((if (escape-only? f) ec c)
       (lambda (k)
         (f (let ((save-winders (%winders-get))
                  (save-handlers (%exception-handlers-get)))
              (lambda x
                (if (not (eq? save-winders (%winders-get)))
                    (%do-wind save-winders))
                (%exception-handlers-set! save-handlers)
                (apply k x)))))))))

;; Export public API from (scm core)
;; Primitives declared above are NOT exported — they are internal to scm core.
;; Libraries should use (%primitive "name") or import from their primary library.
(%module-export-bindings '(scm core)
                         ;; Core syntax forms
                         'quote
                         'quasiquote
                         'if
                         'set!
                         'begin
                         'lambda
                         'define
                         'define-syntax
                         'let
                         'let*
                         'letrec
                         'letrec*
                         'let-syntax
                         'letrec-syntax
                         'cond-expand
                         ;; Macros / special forms
                         'and
                         'or
                         'cond
                         'case
                         'do
                         'when
                         'unless
                         'with-values
                         'import
                         ;; Macro support primitives
                         'syntax->datum
                         'datum->syntax
                         'identifier?
                         'free-identifier=?
                         'bound-identifier=?
                         'generate-temporaries
                         ;; Functions
                         'list
                         'cdar
                         'cddr
                         'caddr
                         'third
                         'constant?
                         'syntax-error
                         'call/cc
                         'length
                         'map
                         'reverse
                         'filter
                         'assq
                         'assv
                         'assoc
                         'vector->list
                         'min
                         'max
                         'even?
                         'odd?
                         'list-tail
                         ;; Source location
                         'current-source-location
                         ;; Module/system
                         'module-search-path
                         'module-search-path!
                         'package-root
                         'package-search-path
                         'package-search-path!
                         'modules
                         'current-input-port
                         'current-output-port
                         'current-error-port
                         'set-current-input-port
                         'set-current-output-port
                         'set-current-error-port
                         ;; Internal primitives
                         '%load-module
                         '%primitive)
