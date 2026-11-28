;; Module introspection over environments and libraries, as a REPL or a
;; notebook kernel uses it (completion, the list of definitions, doc
;; lookup): %module-bindings, %module-defined-bindings, %module-ref of an
;; environment, current-module. Natively these need (scheme eval), which
;; this program imports.
(import (scheme base) (scheme write) (scheme eval) (srfi 1) (scm module))

(define (show label x) (display label) (display ": ") (write x) (newline))

(define env (environment '(scheme base) '(scheme write)))
(eval '(define foo 1) env)
(eval '(define (bar x) "Returns x." (* x 2)) env)
(eval '(define-syntax swap! (syntax-rules () ((_ a b) (let ((t a)) (set! a b) (set! b t))))) env)

(define (sort-symbols xs)
  (map string->symbol (list-sort-strings (map symbol->string xs))))
(define (list-sort-strings xs)
  (if (null? xs) '()
      (let ((p (car xs)))
        (append (list-sort-strings (filter (lambda (x) (string<? x p)) (cdr xs)))
                (list p)
                (list-sort-strings (filter (lambda (x) (not (string<? x p))) (cdr xs)))))))

;; the session's own definitions (variables and macros), sorted
(show "defined" (%module-defined-bindings env))
;; everything bound there: imports, definitions, macros, core forms
(let ((all (%module-bindings env)))
  (show "imports" (and (memq 'car all) (memq 'display all) #t))
  (show "core forms" (and (memq 'define all) (memq 'lambda all) #t))
  (show "own" (and (memq 'foo all) (memq 'bar all) (memq 'swap! all) #t))
  (show "not imported" (memq 'iota all))
  (show "sorted" (equal? all (sort-symbols all))))

;; real values of an environment's bindings
(show "value" (%module-ref env 'foo))
(show "procedure" ((%module-ref env 'bar) 21))
(show "imported procedure" ((%module-ref env 'car) '(1 2)))
(show "unbound" (guard (e (#t 'error)) (%module-ref env 'no-such-name)))

;; a library by its name: list, string or symbol forms
(show "srfi 1" (and (memq 'iota (%module-bindings '(srfi 1))) #t))
(show "srfi 1 (string)" (and (memq 'iota (%module-bindings "srfi 1")) #t))
(show "unknown library" (guard (e (#t 'error)) (%module-bindings '(no such library))))

;; current-module: the program's top level here (it defines env)
(show "current" (and (memq 'env (%module-bindings (current-module))) #t))
(show "current defined" (and (memq 'show (%module-defined-bindings (current-module))) #t))
