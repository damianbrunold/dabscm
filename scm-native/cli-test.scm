;; The command line of scm-native against the JVM implementation's: the same
;; cases through both, compared by standard output, exit code and the first
;; line of standard error (the JVM prints a call stack after it).
;;
;; Usage: scm scm-native/cli-test.scm [path/to/scm-native]
;;   default: scm-native/build/scm (build it first:
;;   scm scm-native/scmc.scm scm-native/tools/scm.scm -o scm-native/build/scm)
(import (scheme base)
        (scheme file)
        (scheme process-context)
        (scheme write)
        (srfi 1)
        (srfi 13)
        (scm fs)
        (scm system))

(define native-dir (directory-name (normalized-path (absolute-path (car (command-line))))))
(define base-dir (directory-name native-dir))
(define jar (join-path base-dir "scm-java" "scm.jar"))
(define native
  (let ((args (cdr (command-line))))
    (if (pair? args) (absolute-path (car args)) (join-path native-dir "build" "scm"))))
(define tmp (mktempdir '(prefix . "scm-cli-test")))

(define (file name text)
  (let ((path (join-path tmp name)))
    (call-with-output-file path (lambda (p) (write-string text p)))
    path))

(define int-script (file "int.scm" "(import (scheme base) (scheme write))\n(display \"x\")\n42\n"))
(define exit-script (file "exit.scm" "(import (scheme base) (scheme process-context))\n(exit 5)\n"))
(define code-script
  (file "code.scm" "(import (scheme base) (scheme process-context))\n(set-exit-code! 3)\n7\n"))
(define args-script
  (file "args.scm" "(import (scheme base) (scheme write))\n(write script-arguments)\n(newline)\n0\n"))
(define error-script (file "error.scm" "(import (scheme base))\n(car 1)\n"))
;; a script that runs the compiler and then evaluates more: natively the
;; compiler shares the expander with eval, whose state must survive it
(define hello-program (file "hello.scm" "(import (scheme base) (scheme write))\n(display 1)\n"))
(define (written x)
  (let ((p (open-output-string))) (write x p) (get-output-string p)))
(define compile-script
  (file "compile.scm"
        (string-append
         "(import (scheme base) (scheme write) (scm fs) (scm module))\n"
         "(module-search-path! (cons " (written (join-path native-dir "compiler"))
         " (module-search-path)))\n"
         "(import (scm native driver))\n"
         "(define-syntax twice (syntax-rules () ((_ e) (begin e e))))\n"
         "(define x 41)\n"
         "(define zig (compile-to-zig " (written hello-program)
         " " (written (join-path native-dir "runtime"))
         " " (written (join-path base-dir "scm-lib"))
         " #f))\n"
         "(twice (display (+ x 1)))\n"
         "(display (pair? zig))\n"
         "0\n")))

;; (label args stdin)
(define cases
  `(("--version" ("--version") #f)
    ("-v" ("-v") #f)
    ("--help" ("--help") #f)
    ("-h" ("-h") #f)
    ("help of a command" ("help" "fmt") #f)
    ("help of no command" ("help" "nope") #f)
    ("-e value" ("-e" "(+ 1 2)") #f)
    ("-e environment" ("-e" "(file-exists? \"/\")") #f)
    ("-e error" ("-e" "(car 1)") #f)
    ("-b value" ("-b" "(+ 1 2)") #f)
    ("-b environment" ("-b" "(display 1)") #f)
    ("-f environment" ("-f" "(string-index \"abc\" #\\b)") #f)
    ("-e REPL" ("-e") "(+ 1 2)\n(file-exists? \"/\")\n")
    ("REPL" () "(string-index \"abc\" #\\b)\nnope\n")
    ("REPL --sysadmin" ("--sysadmin") "(procedure? glob)\n")
    ("script integer result" (,int-script) #f)
    ("script exit" (,exit-script) #f)
    ("script set-exit-code!" (,code-script) #f)
    ("script arguments" (,args-script "a" "b c") #f)
    ("script error" (,error-script) #f)
    ("script compiling a program" (,compile-script) #f)
    ("geiser" ("--geiser") "(+ 1 2)\n(geiser:eval #f '(+ 4 5))\n")))

(define (first-line s)
  (let ((i (string-index s #\newline))) (if i (substring s 0 i) s)))

(define (run cmd c)
  (let ((r (run-program/capture (append cmd (cadr c))
                                (if (caddr c) `((stdin ,(caddr c))) '()))))
    (list (car r) (cadr r) (first-line (caddr r)))))

(define failures 0)
(for-each
 (lambda (c)
   (let ((j (run (list "java" "-jar" jar) c))
         (n (run (list native) c)))
     ;; the JVM adds the source location to an error message: " (file 2:1)"
     (define (clean e)
       (let loop ((i (- (string-length e) 2)))
         (cond ((or (< i 0) (not (string-suffix? ")" e))) e)
               ((and (char=? (string-ref e i) #\space) (char=? (string-ref e (+ i 1)) #\())
                (substring e 0 i))
               (else (loop (- i 1))))))
     (if (and (equal? (car j) (car n)) (equal? (cadr j) (cadr n))
              (equal? (clean (caddr j)) (clean (caddr n))))
         (begin (display (car c)) (display " ... ok\n"))
         (begin
           (set! failures (+ failures 1))
           (display (car c)) (display " ... DIFFERS\n")
           (display "  jvm:    ") (write j) (newline)
           (display "  native: ") (write n) (newline)))))
 cases)
(rm tmp 'recursive 'force)
(newline)
(display (- (length cases) failures)) (display " of ") (display (length cases))
(display " the same\n")
(if (= failures 0) 0 1)
