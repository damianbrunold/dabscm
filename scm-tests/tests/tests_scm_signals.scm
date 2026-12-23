;; Tests for set-signal-handler! and kill with a signal name ((scm system)).
;; Signals other than Ctrl+C and closing do not exist on Windows: there
;; only the argument checks run.

(import (scheme base)
        (scheme file)
        (scheme time)
        (scheme write)
        (srfi 18)
        (scm system)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm signals")

(define windows? (eq? (sys-platform) 'windows))

(define (seconds) (/ (current-jiffy) (jiffies-per-second)))

;; waits up to 5 s for (ready?)
(define (wait-for ready?)
  (let ((end (+ (seconds) 5)))
    (let loop ()
      (cond ((ready?) #t)
            ((> (seconds) end) #f)
            (else (thread-sleep! 0.02) (loop))))))

;; a child scm running the forms; its stdin and stdout are pipes
(define script-counter 0)
(define (start-child forms)
  (set! script-counter (+ script-counter 1))
  (let
      ((script (string-append "tests-signals-child-"
                              (number->string (current-pid))
                              "-"
                              (number->string script-counter)
                              ".scm")))
    (call-with-output-file script
      (lambda (o)
        (write '(import (scheme base)
                        (scheme write)
                        (scheme process-context)
                        (srfi 18)
                        (scm system))
               o)
        (for-each (lambda (f) (write f o)) forms)))
    (let
        ((p (start-program (append (sys-scm-command) (list script))
                           '((stdin pipe) (stdout pipe) (stderr pipe)))))
      (cons p script))))

(define (finish-child c)
  (let ((code (process-wait (car c))))
    (delete-file (cdr c))
    code))

;; the child scm is the one under test (natively it is scm on the PATH,
;; which may be another version)
(define same-child?
  (and (not windows?)
       (let ((c (start-child '((display (sys-scm-version))))))
         (let ((v (read-line (process-stdout (car c)))))
           (finish-child c)
           (equal? v (sys-scm-version))))))

(define ready-forms '((display "ready") (newline) (flush-output-port)))

(test-error (set-signal-handler! 'stop 'ignore))
(test-error (set-signal-handler! 'hup "ignore"))
(test-error (kill (current-pid) 'nosuch))

(unless windows?

  ;; --- in this process ---------------------------------------------------------

  (let ((got '()))
    (test-equal 'default
                (set-signal-handler! 'usr1
                                     (lambda (s) (set! got (cons s got)))))
    (test-assert (kill (current-pid) 'usr1))
    (test-assert (wait-for (lambda () (pair? got))))
    (test-equal '(usr1) got)
    ;; one call for each signal
    (kill (current-pid) 'usr1)
    (test-assert (wait-for (lambda () (= 2 (length got)))))
    (test-assert (procedure? (set-signal-handler! 'usr1 'ignore)))
    (kill (current-pid) 'usr1)
    (thread-sleep! 0.2)
    (test-equal 2 (length got))
    (test-equal 'ignore (set-signal-handler! 'usr1 'default)))

  ;; the handlers of several signals
  (let ((got '()))
    (set-signal-handler! 'hup (lambda (s) (set! got (cons s got))))
    (set-signal-handler! 'usr2 (lambda (s) (set! got (cons s got))))
    (kill (current-pid) 'hup)
    (test-assert (wait-for (lambda () (memq 'hup got))))
    (kill (current-pid) 'usr2)
    (test-assert (wait-for (lambda () (memq 'usr2 got))))
    (set-signal-handler! 'hup 'default)
    (set-signal-handler! 'usr2 'default))

  (test-assert (kill (current-pid) 'cont)))

;; --- in a child --------------------------------------------------------------

(when same-child?

  ;; TERM: the handler ends the program
  (let
      ((c (start-child (append '((set-signal-handler!
                                  'term
                                  (lambda (s)
                                          (display "bye ")
                                          (write s)
                                          (newline)
                                          (exit 3))))
                               ready-forms
                               '((thread-sleep! 20))))))
    (test-equal "ready" (read-line (process-stdout (car c))))
    (test-assert (kill (process-pid (car c)) 'term))
    (test-equal "bye term" (read-line (process-stdout (car c))))
    (test-equal 3 (finish-child c)))

  ;; 'default puts back the end of the program; 'ignore keeps it running
  (let
      ((c (start-child (append '((set-signal-handler! 'term
                                                      (lambda (s) (exit 3)))
                                 (set-signal-handler! 'term 'default))
                               ready-forms
                               '((thread-sleep! 20))))))
    (test-equal "ready" (read-line (process-stdout (car c))))
    (kill (process-pid (car c)) 'term)
    (let ((code (finish-child c))) (test-assert (not (memv code '(0 3))))))
  (let
      ((c (start-child (append '((set-signal-handler! 'hup 'ignore))
                               ready-forms
                               '((read-line) (display "alive") (newline))))))
    (test-equal "ready" (read-line (process-stdout (car c))))
    (kill (process-pid (car c)) 'hup)
    (thread-sleep! 0.3)
    (write-string "go\n" (process-stdin (car c)))
    (close-port (process-stdin (car c)))
    (test-equal "alive" (read-line (process-stdout (car c))))
    (test-equal 0 (finish-child c)))

  ;; an error in a handler is reported, the next signal is handled again
  (let
      ((c (start-child (append '((define n 0)
                                 (set-signal-handler!
                                  'usr1
                                  (lambda
                                   (s)
                                   (set! n (+ n 1))
                                   (if (= n 1)
                                       (error "first fails" n)
                                       (begin (display "second")
                                              (newline)
                                              (exit 0))))))
                               ready-forms
                               '((thread-sleep! 20))))))
    (test-equal "ready" (read-line (process-stdout (car c))))
    (kill (process-pid (car c)) 'usr1)
    (let ((err (read-line (process-stderr (car c)))))
      (test-assert (and (string? err)
                        (string=?
                         "set-signal-handler!: error in the handler for usr1: first fails 1"
                         err))))
    (kill (process-pid (car c)) 'usr1)
    (test-equal "second" (read-line (process-stdout (car c))))
    (test-equal 0 (finish-child c))))

;; 'tstp (Ctrl+Z) with a handler does not stop the program, 'cont tells that it
;; was continued
(unless windows?
  (let ((got '()))
    (define (note s) (set! got (cons s got)))
    (test-equal 'default (set-signal-handler! 'tstp note))
    (test-equal 'default (set-signal-handler! 'cont note))
    (test-assert (kill (current-pid) 'tstp))
    (test-assert (wait-for (lambda () (memq 'tstp got))))
    (test-assert (kill (current-pid) 'cont))
    (test-assert (wait-for (lambda () (memq 'cont got))))
    (test-equal '(cont tstp) got)
    (test-assert (procedure? (set-signal-handler! 'tstp 'default)))
    (test-assert (procedure? (set-signal-handler! 'cont 'default)))))

;; suspend-program, in a child of a shell with job control, where it has a
;; process group of its own (here it would stop the tests as well)
(define (command-found? c)
  (eqv? 0 (car (run-program/capture
                (list "sh" "-c" (string-append "command -v " c))))))

(when (and same-child? (command-found? "bash") (command-found? "ps"))
  (let* ((c (start-child '()))
         (script (cdr c)))
    (process-wait (car c))
    (call-with-output-file script
      (lambda (o)
        (for-each
         (lambda (f) (write f o))
         '((import (scheme base) (scheme write) (scheme process-context)
                   (srfi 18) (scm system))
           (define (say . l)
             (for-each display l)
             (newline)
             (flush-output-port))
           (define stops 0)
           (set-signal-handler! 'cont (lambda (s) (say "cont")))
           (set-signal-handler!
            'tstp
            (lambda (s)
              (set! stops (+ stops 1))
              (say "stopping " stops)
              (let ((r (suspend-program))) (thread-sleep! 0.2) (say "back " r))
              (when (= stops 2) (say "end") (exit 0))))
           (say (current-pid))
           (thread-sleep! 60)))))
    (let*
        ((p (start-program
             (append (list "bash" "-c"
                           "set -m; \"$@\" & read end"
                           "bash")
                     (sys-scm-command)
                     (list script))
             '((stdin pipe) (stdout pipe) (stderr stdout))))
         (line (lambda () (read-line (process-stdout p))))
         (pid (string->number (line)))
         (stopped?
          (lambda ()
            (let ((r (run-program/capture
                      (list "ps" "-o" "stat=" "-p" (number->string pid)))))
              (and (> (string-length (cadr r)) 0)
                   (char=? #\T (string-ref (cadr r) 0)))))))
      (for-each
       (lambda (n)
         (test-equal #f (stopped?))
         (kill pid 'tstp)
         (test-equal (string-append "stopping " (number->string n)) (line))
         (test-assert (wait-for stopped?))
         (run-program (list "kill" "-s" "CONT" "--"
                            (string-append "-" (number->string pid))))
         ;; once stopped, once continued; then the handler of 'cont
         (test-equal "back #t" (line))
         (test-equal (if (= n 1) "cont" "end") (line)))
       '(1 2))
      ;; the shell ends when its input does
      (close-port (process-stdin p))
      (process-wait p)
      (delete-file script))))

;; set-interrupt-handler! 'raise: Ctrl+C (SIGINT) raises an error
;; "interrupted" in the program's thread, at its next call or loop
(unless windows?
  (test-equal 'default (set-interrupt-handler! 'raise))
  (test-equal "interrupted"
              (guard (e ((error-object? e) (error-object-message e)))
                (kill (current-pid) 'int)
                (let loop ((i 0)) (loop (+ i 1)))))
  (test-equal 'raise (set-interrupt-handler! 'default)))

(test-end "scm signals")
