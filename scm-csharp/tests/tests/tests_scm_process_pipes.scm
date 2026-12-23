;; Tests for pipes to child processes: start-program's 'pipe, process-stdin,
;; process-stdout, process-stderr, start-pipeline, run-pipeline and
;; call-with-process-lines. They run POSIX tools (sh, cat, sort, tr, head,
;; yes), so they are skipped on Windows.

(import (scheme base)
        (scheme file)
        (scheme time)
        (srfi 18)
        (scm system)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm process pipes")

(define windows? (eq? (sys-platform) 'windows))

(define (read-lines port)
  (let loop ((acc '()))
    (let ((l (read-line port)))
      (if (eof-object? l) (reverse acc) (loop (cons l acc))))))

(define (read-all-bytes port)
  (let loop ((acc '()))
    (let ((bv (read-bytevector 65536 port)))
      (if (eof-object? bv)
          (apply bytevector-append (reverse acc))
          (loop (cons bv acc))))))

(define (seconds) (/ (current-jiffy) (jiffies-per-second)))

(unless windows?

  ;; --- start-program and the ports -------------------------------------------

  (let ((p (start-program '("sort") '((stdin pipe) (stdout pipe)))))
    (write-string "pear\napple\nfig\n" (process-stdin p))
    (close-port (process-stdin p))
    (test-equal '("apple" "fig" "pear") (read-lines (process-stdout p)))
    (test-equal #f (process-stderr p))
    (test-equal 0 (process-wait p)))

  ;; without pipes there are no ports
  (let ((p (start-program '("true"))))
    (test-equal '(#f #f #f)
                (list (process-stdin p)
                      (process-stdout p)
                      (process-stderr p)))
    (test-equal 0 (process-wait p)))

  ;; stderr apart, and stderr where stdout goes
  (let
      ((p (start-program '("sh" "-c" "echo out; echo err >&2; exit 3")
                         '((stdout pipe) (stderr pipe)))))
    (test-equal '("err") (read-lines (process-stderr p)))
    (test-equal '("out") (read-lines (process-stdout p)))
    (test-equal 3 (process-wait p)))
  (let
      ((p (start-program '("sh" "-c" "echo out; echo err >&2")
                         '((stdout pipe) (stderr stdout)))))
    (test-equal '("out" "err") (read-lines (process-stdout p)))
    (test-equal 0 (process-wait p)))
  ;; in the order written, also in a file and a log
  (let* ((script "for i in 1 2 3 4 5 6 7 8 9; do echo $i; echo e$i >&2; done")
         (command (list "sh" "-c" script "it's" "a b"))
         (lines '("1" "e1" "2" "e2" "3" "e3" "4" "e4" "5" "e5" "6" "e6" "7"
                  "e7" "8" "e8" "9" "e9"))
         (file "tests-process-order.txt")
         (file-lines (lambda () (call-with-input-file file read-lines))))
    (do ((k 0 (+ k 1))) ((= k 10))
      (let ((p (start-program command '((stdout pipe) (stderr stdout)))))
        (test-equal lines (read-lines (process-stdout p)))
        (process-wait p)))
    (test-equal 0 (run-program command `((stdout ,file) (stderr stdout))))
    (test-equal lines (file-lines))
    (process-wait (start-program command `((log-file ,file))))
    (test-equal lines (file-lines))
    (delete-file file))
  ;; the arguments and the exit code pass unchanged; a program not found
  (let
      ((p (start-program '("sh" "-c" "echo \"$0|$1|$2\" >&2; exit 7" "it's"
                                "a  b" "$x*")
                         '((stdout pipe) (stderr stdout)))))
    (test-equal '("it's|a  b|$x*") (read-lines (process-stdout p)))
    (test-equal 7 (process-wait p)))
  (test-error (start-program '("no-such-program-x")
                             '((stdout pipe) (stderr stdout))))

  ;; text is UTF-8 both ways; 'binary makes all pipes or the ones named binary
  (let
      ((p (start-program '("cat")
                         '((stdin pipe) (stdout pipe) (binary (stdout))))))
    (write-string "Grüße\n" (process-stdin p))
    (close-port (process-stdin p))
    (test-equal (string->utf8 "Grüße\n") (read-all-bytes (process-stdout p)))
    (process-wait p))
  (let
      ((p (start-program '("cat") '((stdin pipe) (stdout pipe) (binary #t)))))
    (write-bytevector (bytevector 0 255 10 13) (process-stdin p))
    (close-port (process-stdin p))
    (test-equal (bytevector 0 255 10 13) (read-all-bytes (process-stdout p)))
    (process-wait p))

  ;; run-program waits for the program: a pipe would never be read
  (test-error (run-program '("true") '((stdout pipe))))

  ;; --- pipelines ---------------------------------------------------------------

  (let
      ((ps (start-pipeline '(("cat") ("tr" "a-z" "A-Z") ("sort"))
                           '((stdin pipe) (stdout pipe)))))
    (test-equal 3 (length ps))
    (write-string "b line\na line\n" (process-stdin (car ps)))
    (close-port (process-stdin (car ps)))
    (test-equal '("A LINE" "B LINE") (read-lines (process-stdout (caddr ps))))
    (test-equal '(0 0 0) (map process-wait ps)))

  (test-equal '(0 3)
              (run-pipeline '(("echo" "x")
                              ("sh" "-c" "cat >/dev/null; exit 3"))
                            '((stdout "/dev/null"))))

  ;; an endless producer ends when the reader stops
  (let
      ((codes (run-pipeline '(("yes") ("head" "-1"))
                            '((stdout "/dev/null")))))
    (test-equal 0 (cadr codes))
    (test-assert (not (= 0 (car codes)))))

  ;; binary data through several programs, written by another thread
  (let* ((data (let ((bv (make-bytevector 300000)))
                 (do ((i 0 (+ i 1))) ((= i 300000) bv)
                   (bytevector-u8-set! bv i (modulo (* i 7) 256)))))
         (ps (start-pipeline '(("cat") ("cat") ("cat"))
                             '((stdin pipe) (stdout pipe) (binary #t))))
         (writer (make-thread (lambda ()
                                (write-bytevector data
                                                  (process-stdin (car ps)))
                                (close-port (process-stdin (car ps)))))))
    (thread-start! writer)
    (test-equal data (read-all-bytes (process-stdout (caddr ps))))
    (thread-join! writer)
    (test-equal '(0 0 0) (map process-wait ps)))

  (test-error (start-pipeline '()))

  ;; --- call-with-process-lines ---------------------------------------------------

  (let ((lines '()))
    (test-equal 0
                (call-with-process-lines '("printf" "a\\nb\\n")
                  (lambda (l) (set! lines (cons l lines)))))
    (test-equal '("b" "a") lines))

  (let ((lines '()))
    (test-equal 1
                (call-with-process-lines
                    '(("printf" "x1\\ny2\\nx3\\n") ("grep" "z"))
                  (lambda (l) (set! lines (cons l lines)))))
    (test-equal '() lines))

  ;; lines arrive as they are written, also through a pipeline
  (let ((times '())
        (start (seconds)))
    (call-with-process-lines
        '(("sh" "-c" "echo first; sleep 2; echo second") ("cat"))
      (lambda (l) (set! times (cons (- (seconds) start) times))))
    (test-equal 2 (length times))
    (test-assert (> (- (car times) (cadr times)) 1)))

  ;; an error in proc stops the programs and is raised again
  (test-equal 'stopped
              (guard (e ((error-object? e) 'stopped))
                (call-with-process-lines '("yes")
                  (lambda (l) (error "enough"))))))

;; threads after processes with pipes: natively, the collection that frees
;; ended threads (after 8 of them) closed the unreachable pipe ports with a
;; flush, a blocking call waiting for the stopped world, and the program froze
(unless windows?
  (test-equal 12
              (let loop ((i 0))
                (if (= i 12)
                    i
                    (let* ((h (start-program '("sh" "-c" "echo hi")
                                             '((stdin pipe) (stdout pipe))))
                           (th (make-thread
                                (lambda ()
                                  (let read ()
                                    (unless (eof-object? (read-char (process-stdout h)))
                                      (read)))))))
                      (thread-start! th)
                      (thread-join! th)
                      (process-wait h)
                      (loop (+ i 1)))))))

(test-end "scm process pipes")
