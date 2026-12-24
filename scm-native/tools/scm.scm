;; scm as a native program: a REPL, -e, and scripts, over the native eval.
;;
;; Build: scm scm-native/scmc.scm scm-native/tools/scm.scm -o scm-native/build/scm
;;
;; Usage, the same as the JVM and .NET scm:
;;   scm                      the REPL (line editing on a terminal), in (user main)
;;   scm -e|-b|-f expr        prints the value of expr: -e in (scheme base) and
;;                            (scheme write), -b in a bare program (import what
;;                            it needs), -f in the REPL's environment
;;   scm -e|-b|-f             the REPL in that environment
;;   scm script.scm arg ...   runs the script; an integer result is the exit code
;;   scm fmt|lint|new-app|install|update|remove|pkg ... the built-in tools
;;   scm --version | -v       prints the dabscm version
;;   scm --help | -h | help   prints the commands and options ((scm help))
;; Flags, anywhere: --sysadmin (the REPL and scripts with the sysadmin
;; libraries), --geiser (the Geiser protocol, for Emacs), --strict (accepted;
;; strict imports are not implemented natively, a note says so).
;;
;; The libraries imported here are compiled into the executable; a script or
;; the REPL importing others loads them from source and interprets them.

(import (scheme base)
        (scheme case-lambda)
        (scheme char)
        (scheme complex)
        (scheme cxr)
        (scheme eval)
        (scheme file)
        (scheme inexact)
        (scheme lazy)
        (scheme load)
        (scheme process-context)
        (scheme read)
        (scheme repl)
        (scheme time)
        (scheme write)
        (srfi 1)
        (srfi 13)
        (srfi 69)
        (srfi 132)
        (scm fs)
        (scm io)
        (scm module)
        (scm string)
        (scm system)
        (scm terminal)
        (only (scm native eval) named-module-environment)
        ;; linked for the REPL's environments (user main, user sysadmin),
        ;; without importing their names here
        (only (scm doc))
        (only (scm glob))
        (only (scm list))
        (only (scm sysadmin)))

(define (error-text e)
  (let ((out (open-output-string)))
    (cond ((error-object? e)
           (display (error-object-message e) out)
           (for-each (lambda (x) (write-char #\space out) (write x out)) (error-object-irritants e)))
          (else (display "uncaught exception: " out) (write e out)))
    (get-output-string out)))

(define (report-error e)
  (let ((err (current-error-port)))
    (display (error-text e) err)
    (newline err)
    (flush-output-port err)))

(define (print-value v)
  (write v)
  (newline)
  (flush-output-port))

;; --- reading a datum from text ---------------------------------------------

;; The data in text, or 'incomplete if the text ends inside a datum
(define (read-all text)
  (guard (e (#t (if (and (error-object? e)
                         (let ((m (error-object-message e)))
                           (or (string-contains m "end of file")
                               (string-contains m "unterminated"))))
                    'incomplete
                    (raise e))))
    (let ((p (open-input-string text)))
      (let loop ((acc '()))
        (let ((x (read p)))
          (if (eof-object? x) (reverse acc) (loop (cons x acc))))))))

;; --- line editor -------------------------------------------------------------

(define history-file
  (or (get-environment-variable "DABSCM_HISTORY")
      (let ((home (get-environment-variable "HOME")))
        (and home (string-append home "/.dabscm-history")))))

(define history
  (if (and history-file (file-exists? history-file))
      (reverse (filter (lambda (l) (not (string=? l ""))) (read-file-lines history-file)))
      '()))

(define (remember! line)
  (unless (or (string=? line "") (and (pair? history) (string=? line (car history))))
    (set! history (cons line history))
    (when history-file
      (guard (e (#t #f))
        (call-with-output-file history-file
          (lambda (p)
            (for-each (lambda (l) (write-string l p) (newline p))
                      (reverse (if (> (length history) 1000) (take history 1000) history)))))))))

(define (out s) (write-string s) (flush-output-port))

;; --- completion ---------------------------------------------------------------

;; the identifier being typed: the characters before pos up to a delimiter
(define (word-start text pos)
  (let loop ((i pos))
    (if (and (> i 0)
             (not (memv (string-ref text (- i 1))
                        '(#\space #\tab #\( #\) #\[ #\] #\' #\` #\, #\" #\;))))
        (loop (- i 1))
        i)))

;; the names bound in the REPL's environment (its definitions, imports and
;; the core forms) that start with prefix, sorted
(define (completions prefix)
  (filter (lambda (n) (string-prefix? prefix n))
          (map symbol->string
               (guard (e (#t '())) (%module-bindings env)))))

(define (common-prefix names)
  (fold (lambda (n p)
          (let ((k (string-prefix-length n p)))
            (substring p 0 k)))
        (car names) (cdr names)))

;; Tab: complete the word before the cursor as far as the candidates agree;
;; with several and nothing more to add, list them below the line. Returns
;; the new text and cursor position.
(define (complete-word text pos prompt)
  (let* ((start (word-start text pos))
         (prefix (substring text start pos))
         (names (if (string=? prefix "") '() (completions prefix))))
    (cond ((null? names) (values text pos))
          (else
           (let ((common (common-prefix names)))
             (cond ((> (string-length common) (string-length prefix))
                    (let ((add (substring common (string-length prefix) (string-length common))))
                      (values (string-append (substring text 0 pos) add
                                             (substring text pos (string-length text)))
                              (+ pos (string-length add)))))
                   (else
                    (out "\r\n")
                    (out (string-join (if (> (length names) 60) (append (take names 60) '("...")) names)
                                      "  "))
                    (out "\r\n")
                    (values text pos))))))))

;; Read one line with editing; #f at end of input (ctrl-d on an empty line)
(define (edit-line prompt)
  (let loop ((text "") (pos 0) (hist -1) (saved ""))
    (define (redraw text pos)
      (out (string-append "\r" prompt text "\x1b;[K"))
      (let ((back (string-width (substring text pos (string-length text)))))
        (when (> back 0) (out (string-append "\x1b;[" (number->string back) "D")))))
    (redraw text pos)
    (let ((k (terminal-read-key)))
      (cond ((eof-object? k) #f)
            ((or (eq? k 'enter) (eqv? k #\return) (eqv? k #\newline))
             (out "\r\n")
             text)
            ((and (eq? k 'ctrl-d) (string=? text "")) (out "\r\n") #f)
            ((eq? k 'ctrl-c) (out "\r\n") (loop "" 0 -1 ""))
            ((or (char? k) (string? k))
             (let ((s (if (char? k) (string k) k)))
               (loop (string-append (substring text 0 pos) s (substring text pos (string-length text)))
                     (+ pos (string-length s)) hist saved)))
            ((and (eq? k 'backspace) (> pos 0))
             (loop (string-append (substring text 0 (- pos 1)) (substring text pos (string-length text)))
                   (- pos 1) hist saved))
            ((and (memq k '(delete ctrl-d)) (< pos (string-length text)))
             (loop (string-append (substring text 0 pos) (substring text (+ pos 1) (string-length text)))
                   pos hist saved))
            ((and (memq k '(left ctrl-b)) (> pos 0)) (loop text (- pos 1) hist saved))
            ((and (memq k '(right ctrl-f)) (< pos (string-length text))) (loop text (+ pos 1) hist saved))
            ((memq k '(home ctrl-a)) (loop text 0 hist saved))
            ((memq k '(end ctrl-e)) (loop text (string-length text) hist saved))
            ((eq? k 'ctrl-k) (loop (substring text 0 pos) pos hist saved))
            ((eq? k 'tab)
             (let-values (((text pos) (complete-word text pos prompt)))
               (loop text pos hist saved)))
            ((and (memq k '(up ctrl-p)) (< (+ hist 1) (length history)))
             (let ((l (list-ref history (+ hist 1))))
               (loop l (string-length l) (+ hist 1) (if (= hist -1) text saved))))
            ((and (memq k '(down ctrl-n)) (>= hist 0))
             (let ((l (if (= hist 0) saved (list-ref history (- hist 1)))))
               (loop l (string-length l) (- hist 1) saved)))
            (else (loop text pos hist saved))))))

;; --- the REPL ------------------------------------------------------------------

;; The environments of the JVM implementation's modes (Scheme.java's
;; setupUser*Module)
(define user-main-libraries
  '((scheme base) (scheme file) (scheme process-context) (scheme read) (scheme time)
    (scheme write) (scm fs) (scm io) (scm list) (scm string) (scm doc) (srfi 13)))
(define user-sysadmin-libraries
  '((scheme base) (scheme file) (scheme process-context) (scheme read) (scheme time)
    (scheme write) (scm sysadmin) (scm io) (scm glob) (scm string) (scm doc) (srfi 1)
    (srfi 13)))

;; named as the JVM's modules, which error messages show ("user main: x is
;; not bound")
(define (user-main-environment)
  (named-module-environment user-main-libraries '(user main)))
(define (user-sysadmin-environment)
  (named-module-environment user-sysadmin-libraries '(user sysadmin)))
(define (user-minimal-environment)
  (named-module-environment '((scheme base) (scheme write)) '(user minimal)))
;; a program: nothing imported but the core forms (as the JVM's user program)
(define (user-program-environment) (environment))

;; the REPL's environment (set before the REPL starts)
(define env #f)

(define (eval-and-print forms)
  (for-each (lambda (f)
              (guard (e (#t (report-error e)))
                (call-with-values (lambda () (eval f env))
                  (lambda vs (for-each print-value vs)))))
            forms))

(define (repl-terminal)
  (let loop ((pending ""))
    (let ((line (with-terminal-raw (lambda () (edit-line (if (string=? pending "") "> " "  "))))))
      (when line
        (let* ((text (if (string=? pending "") line (string-append pending "\n" line)))
               (forms (guard (e (#t (report-error e) '())) (read-all text))))
          (cond ((eq? forms 'incomplete) (loop text))
                (else
                 ;; one line in the history (and its file)
                 (remember! (string-map (lambda (c) (if (char=? c #\newline) #\space c))
                                        (string-trim-both text)))
                 (eval-and-print forms)
                 (loop ""))))))))

;; stdin is not a terminal: read data, print values
(define (repl-cooked)
  (let loop ()
    (let ((x (guard (e (#t (report-error e) #f)) (read))))
      (unless (eof-object? x)
        (when x (eval-and-print (list x)))
        (loop)))))

;; --- scripts -------------------------------------------------------------------

;; The script's value: the program ends with it, so that an integer is the
;; exit code unless the script called set-exit-code!, as on the JVM
(define (run-script file args sysadmin?)
  ((%primitive "%set-command-line!") (cons file args))
  (let ((e (if sysadmin? (user-sysadmin-environment) (user-program-environment))))
    (eval `(define script-name ,file) e)
    (eval `(define script-arguments ',args) e)
    (guard (x (#t (report-error x) (exit 1)))
      (load file e))))

;; --geiser: read, evaluate, print, as the JVM implementation's replGeiser,
;; in the REPL's environment with (scm geiser), whose procedures Emacs calls
(define (repl-geiser)
  (eval '(import (scm geiser)) env)
  ;; Ctrl+C (SIGINT) interrupts an evaluation (an error "interrupted"), and
  ;; is ignored while the REPL waits for input
  (set-interrupt-handler! 'ignore)
  (let loop ()
    (write-string "> ")
    (flush-output-port)
    (let ((x (guard (e (#t (report-error e) #f)) (read))))
      (unless (eof-object? x)
        (when x
          (guard (e (#t (report-error e)))
            (let ((v (dynamic-wind
                      (lambda () (set-interrupt-handler! 'raise))
                      (lambda () (eval x env))
                      (lambda () (set-interrupt-handler! 'ignore)))))
              ;; the procedures a typed form defines, for geiser:autodoc
              (guard (e (#t #f)) (eval `(geiser:note-form ',x) env))
              (flush-output-port)
              (write v)
              (newline))))
        (loop)))))

(define (evaluate-expression text e)
  (guard (x (#t (report-error x) (exit 1)))
    (let ((forms (read-all text)))
      (when (eq? forms 'incomplete) (error "incomplete expression"))
      (let loop ((fs forms) (v (if #f #f)))
        (if (null? fs)
            (print-value v)
            (loop (cdr fs) (eval (car fs) e)))))))

(define (repl)
  (if (terminal?) (repl-terminal) (repl-cooked)))

;; the built-in tools (scm new-app, scm fmt, scm install, ...), as the JVM
;; implementation's, unless there is a script (a file) of that name
(define (regular-file? path)
  (and (file-exists? path) (not (directory-exists? path))))

(define builtin-tools
  '(("new-app" . "(import (scm scaffold)) (new-app-command script-arguments)")
    ("fmt" . "(import (scm source format)) (fmt-command script-arguments)")
    ("lint" . "(import (scm source lint)) (lint-command script-arguments)")
    ("install" . "(import (scm package)) (install-command script-arguments)")
    ("update" . "(import (scm package)) (update-command script-arguments)")
    ("remove" . "(import (scm package)) (remove-command script-arguments)")
    ("pkg" . "(import (scm package)) (pkg-command script-arguments)")
    ("help" . "(import (scm help)) (help-command script-arguments)")
    ("--help" . "(import (scm help)) (help-command script-arguments)")
    ("-h" . "(import (scm help)) (help-command script-arguments)")))

(define (run-tool name code args)
  ((%primitive "%set-command-line!") (cons name args))
  (let ((e (environment)))
    (eval `(define script-name ,name) e)
    (eval `(define script-arguments ',args) e)
    (guard (x (#t (report-error x) (exit 1)))
      (let loop ((forms (read-all code)) (v #f))
        (if (null? forms)
            (exit (if (exact-integer? v) v 0))
            (loop (cdr forms) (eval (car forms) e)))))))

;; --- the command line ------------------------------------------------------------

(define flags '("--strict" "--sysadmin" "--geiser"))

(let* ((all (cdr (command-line)))
       ;; the flags count anywhere, as on the JVM, and are taken out
       (flag? (lambda (f) (and (member f all) #t)))
       (args (remove (lambda (a) (member a flags)) all))
       (sysadmin? (flag? "--sysadmin")))
  (when (flag? "--strict")
    (display "scm-native: --strict is not implemented natively (imports are checked as without it)\n"
             (current-error-port)))
  (cond
   ((flag? "--geiser")
    (set! env (user-main-environment))
    (repl-geiser))
   ((and (pair? args) (member (car args) '("--version" "-v")))
    (display (sys-scm-version))
    (newline))
   ((and (pair? args) (member (car args) '("-e" "-b" "-f")))
    (let ((e (cond ((string=? (car args) "-e") (user-minimal-environment))
                   ((string=? (car args) "-b") (user-program-environment))
                   (else (user-main-environment)))))
      (if (pair? (cdr args))
          (begin (evaluate-expression (cadr args) e) #t)
          (begin (set! env e) (repl) #t))))
   ((null? args)
    (set! env (if sysadmin? (user-sysadmin-environment) (user-main-environment)))
    (repl)
    #t)
   ((and (assoc (car args) builtin-tools) (not (regular-file? (car args))))
    (run-tool (car args) (cdr (assoc (car args) builtin-tools)) (cdr args)))
   (else (run-script (car args) (cdr args) sysadmin?))))
