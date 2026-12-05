(import (scheme base)
        (scheme file)
        (scheme write)
        (srfi 1)
        (scm geiser)
        (scm module)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "geiser")

;; Helpers to pull fields out of the retort alist that geiser:eval returns:
;;   ((result <string>) (output . <string>))
(define (retort-result r) (cadr (assq 'result r)))
(define (retort-output r) (cdr (assq 'output r)))

(test-group "geiser:eval result/output shape"
  (let ((r (geiser:eval #f '(+ 1 2))))
    (test-equal "3" (retort-result r))
    (test-equal "" (retort-output r)))
  ;; Output produced by the evaluated form is captured into the output field,
  ;; not printed to the real stdout.
  (let ((r (geiser:eval #f '(begin (display "hi") 42))))
    (test-equal "42" (retort-result r))
    (test-equal "hi" (retort-output r)))
  ;; Strings are written (machine readable) so geiser can read them back.
  (let ((r (geiser:eval #f '(string-append "a" "b"))))
    (test-equal "\"ab\"" (retort-result r))))

(test-group "geiser:eval error handling"
  ;; Errors are never raised to the driving REPL: Geiser's error entry, and
  ;; no result
  (let ((r (geiser:eval #f '(car '()))))
    (test-equal '(result) (assq 'result r))
    (test-equal 'error (cdr (assq 'key (cdr (assq 'error r)))))
    (test-assert (string? (cdr (assq 'msg (cdr (assq 'error r))))))
    (test-equal "" (retort-output r)))
  ;; output before the error stays output
  (let ((r (geiser:eval #f '(begin (display "so far") (car '())))))
    (test-equal "so far" (retort-output r))
    (test-assert (assq 'error r))))

(test-group "geiser:completions"
  (let ((cs (geiser:completions "ca")))
    (test-assert (list? cs))
    (test-assert (member "car" cs))
    (test-assert (member "cadr" cs))
    ;; Every completion actually starts with the prefix.
    (test-assert (every (lambda (s) (string=? "ca" (substring s 0 2))) cs))))

(test-group "geiser:module-completions"
  (let ((ms (geiser:module-completions "(scheme")))
    (test-assert (member "(scheme base)" ms))))

(test-group "geiser:autodoc"
  ;; (map proc list1 list2 ...) -> required proc list1 list2, optional "..."
  (let* ((ad (geiser:autodoc '(map)))
         (entry (car ad))
         (args (cadr (cadr entry))) ; the list of arg groups
         (required (cdr (assoc "required" args)))
         (optional (cdr (assoc "optional" args))))
    (test-equal 'map (car entry))
    (test-assert (memq 'proc required))
    (test-assert (member "..." optional)))
  ;; Unknown symbols degrade gracefully to (id ()).
  (test-equal '(definitely-not-bound-xyz ())
              (car (geiser:autodoc '(definitely-not-bound-xyz)))))

(test-group "geiser:macroexpand"
  (test-assert (string? (geiser:macroexpand '(when #t 1)))))

(test-group "geiser:locations of definitions not loaded through Geiser"
  (test-equal '() (geiser:symbol-location 'car))
  (test-equal '() (geiser:module-location '(scheme base))))

;; the arguments of the procedures given args
(define (autodoc-args name)
  (let ((entry (car (geiser:autodoc (list name)))))
    (if (null? (cdr entry))
        '()
        (let ((groups (cadr (cadr entry))))
          (list (cdr (assoc "required" groups)) (cdr (assoc "optional" groups)))))))

(test-group "definitions evaluated through Geiser: autodoc"
  (geiser:eval #f '(define (geiser-test-sq x) (* x x)))
  (geiser:eval #f '(define geiser-test-add (lambda (a b . more) (+ a b))))
  (test-equal '((x) ()) (autodoc-args 'geiser-test-sq))
  (test-equal '((a b) ("...")) (autodoc-args 'geiser-test-add))
  ;; typed in the REPL: noted by the REPL loop
  (geiser:note-form '(define (geiser-test-typed p q) p))
  (test-equal '((p q) ()) (autodoc-args 'geiser-test-typed))
  ;; no location for what was not loaded from a file
  (test-equal '() (geiser:symbol-location 'geiser-test-sq)))

(test-group "definitions loaded through Geiser: autodoc and location"
  (let ((file "geiser-test-defs.scm"))
    (call-with-output-file file
      (lambda (p)
        (write-string ";; definitions\n(define (geiser-test-first a)\n  a)\n\n(define (geiser-test-second x y . z)\n  y)\n" p)))
    (let ((r (geiser:load-file file)))
      (test-assert (not (assq 'error r))))
    (test-equal '((x y) ("...")) (autodoc-args 'geiser-test-second))
    (let ((loc (geiser:symbol-location 'geiser-test-second)))
      (test-equal 5 (cdr (assoc "line" loc)))
      (test-equal 0 (cdr (assoc "column" loc)))
      ;; an absolute path, for an editor
      (test-assert (let ((f (cdr (assoc "file" loc))))
                     (or (char=? (string-ref f 0) #\/)
                         (char=? (string-ref f 1) #\:)))))
    (test-equal 2 (cdr (assoc "line" (geiser:symbol-location 'geiser-test-first))))
    (delete-file file)))

(test-group "geiser:module-exports"
  ;; the module browser lists a library's exports as procs
  (let ((r (geiser:module-exports '(scheme cxr))))
    (test-equal '("modules") (car r))
    (test-assert (member '("caddr") (cdr (assoc "procs" r)))))
  ;; an unknown module: empty lists, no error
  (test-equal '() (cdr (assoc "procs" (geiser:module-exports '(no such module))))))

(test-group "geiser:eval in a library: its own definitions too"
  (let ((file "geiser-test-lib.sld"))
    (call-with-output-file file
      (lambda (p)
        (write-string "(define-library (geiser-test lib)\n  (import (scheme base))\n  (export pub)\n  (begin\n    (define secret 42)\n    (define (pub) secret)))\n" p)))
    (module-search-path! (cons "." (module-search-path)))
    (test-equal "42" (retort-result (geiser:eval '(geiser-test lib) 'secret)))
    (geiser:eval '(geiser-test lib) '(define (helper z) (+ z secret)))
    (test-equal "43" (retort-result (geiser:eval '(geiser-test lib) '(helper 1))))
    (delete-file file)))

(test-end "geiser")
