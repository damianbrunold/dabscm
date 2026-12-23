(import (scheme base)
        (scheme file)
        (scheme read)
        (scheme write)
        (scm fs)
        (scm io)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm-io")

(define test-base
  (normalized-path (join-path (special-folder-temp) "scm-io-test")))

(define (setup)
  (when (directory-exists? test-base) (delete-directory test-base))
  (make-directory test-base))

(define (teardown)
  (when (directory-exists? test-base) (delete-directory test-base)))

(define (write-text path text . opts)
  (let ((p (apply open-output-file path opts)))
    (display text p)
    (close-output-port p)))

;; --- file->string ---
(test-group "file->string"
  (setup)
  (let ((path (join-path test-base "plain.txt")))
    (write-text path "line one\nline two\nline three\n")
    (test-equal "line one\nline two\nline three\n" (file->string path))
    ;; empty file yields empty string
    (write-text (join-path test-base "empty.txt") "")
    (test-equal "" (file->string (join-path test-base "empty.txt")))
    ;; no trailing newline
    (write-text (join-path test-base "notrail.txt") "abc")
    (test-equal "abc" (file->string (join-path test-base "notrail.txt"))))
  (teardown))

;; --- file->lines ---
(test-group "file->lines"
  (setup)
  (let ((path (join-path test-base "lines.txt")))
    (write-text path "alpha\nbeta\ngamma\n")
    (test-equal '("alpha" "beta" "gamma") (file->lines path))
    ;; trailing newline does not produce a trailing empty line
    (write-text (join-path test-base "one.txt") "solo\n")
    (test-equal '("solo") (file->lines (join-path test-base "one.txt")))
    ;; no trailing newline still yields the final line
    (write-text (join-path test-base "notrail.txt") "x\ny")
    (test-equal '("x" "y") (file->lines (join-path test-base "notrail.txt")))
    ;; empty file yields empty list
    (write-text (join-path test-base "empty.txt") "")
    (test-equal '() (file->lines (join-path test-base "empty.txt"))))
  (teardown))

;; --- missing file: file->* returns #f ---
(test-group "missing-file"
  (setup)
  (test-equal #f (file->string (join-path test-base "does-not-exist.txt")))
  (test-equal #f (file->lines (join-path test-base "does-not-exist.txt")))
  (teardown))

;; --- read-file-* raising variants ---
(define (raised? thunk)
  (guard (e (#t #t))
    (thunk)
    #f))

(test-group "read-file-success"
  (setup)
  (let ((path (join-path test-base "plain.txt")))
    (write-text path "line one\nline two\n")
    (test-equal "line one\nline two\n" (read-file-string path))
    (test-equal '("line one" "line two") (read-file-lines path)))
  (teardown))

(test-group "read-file-missing-raises"
  (setup)
  (let ((path (join-path test-base "does-not-exist.txt")))
    (test-equal #t (raised? (lambda () (read-file-string path))))
    (test-equal #t (raised? (lambda () (read-file-lines path)))))
  (teardown))

;; --- deflate option round-trips ---
(test-group "deflate"
  (setup)
  (let ((path (join-path test-base "data.def")))
    (write-text path "compressed one\ncompressed two\n" 'deflate)
    (test-equal "compressed one\ncompressed two\n"
                (file->string path 'deflate))
    (test-equal '("compressed one" "compressed two")
                (file->lines path 'deflate)))
  (teardown))

;; --- encoding option round-trips ---
(test-group "encoding"
  (setup)
  (let ((path (join-path test-base "latin.txt")))
    (write-text path "caf\xe9;" 'latin-1)
    (test-equal "caf\xe9;" (file->string path 'latin-1))
    (test-equal '("caf\xe9;") (file->lines path 'latin-1)))
  (teardown))

;; --- the bytes the encoding options write and read ---
(define (file-bytes path)
  (let* ((p (open-binary-input-file path))
         (bv (read-bytevector 1000 p)))
    (close-port p)
    (if (eof-object? bv)
        '()
        (let loop ((i (- (bytevector-length bv) 1)) (acc '()))
          (if (< i 0) acc (loop (- i 1) (cons (bytevector-u8-ref bv i) acc)))))))

(define (write-bytes path bytes)
  (let ((p (open-binary-output-file path)))
    (write-bytevector (apply bytevector bytes) p)
    (close-port p)))

(test-group "encoding bytes"
  (setup)
  (let ((path (join-path test-base "bytes.txt")))
    ;; Latin-1: one byte per character, ? for characters it lacks
    (write-text path "caf\xe9; \x20ac;" 'latin-1)
    (test-equal '(99 97 102 233 32 63) (file-bytes path))
    ;; UTF-8 with a byte order mark, which reading skips
    (write-text path "\xe9;" 'utf-8-bom)
    (test-equal '(#xef #xbb #xbf #xc3 #xa9) (file-bytes path))
    (test-equal "\xe9;" (file->string path))
    ;; appending: after the content, without a second byte order mark
    (write-text path "!" 'append 'utf-8-bom)
    (test-equal '(#xef #xbb #xbf #xc3 #xa9 33) (file-bytes path))
    (write-text path "ab")
    (write-text path "c" 'append)
    (test-equal "abc" (file->string path))
    ;; Latin-1 bytes read as characters
    (write-bytes path '(97 233 98))
    (test-equal "a\xe9;b" (file->string path 'latin-1))
    ;; UTF-16 round trip
    (write-text path "a\xe9;\x20ac;" 'utf-16)
    (test-equal "a\xe9;\x20ac;" (file->string path 'utf-16))
    ;; deflate and an encoding together
    (write-text path "caf\xe9;" 'deflate 'latin-1)
    (test-equal "caf\xe9;" (file->string path 'deflate 'latin-1)))
  (teardown))

(test-group "port-position"
  (let ((p (open-input-string "(a)\n\n  (b)")))
    (test-equal '("{string}" 1 0) (port-position p))
    (read p)
    (read-char p)
    (read-char p)
    (read-char p)
    (read-char p)
    (let ((pos (port-position p)))
      (test-equal "line is a number" #t (number? (cadr pos)))
      (test-equal "line" 3 (cadr pos))
      (test-equal "column + 1" 3 (+ 1 (list-ref pos 2)))
      (test-equal "filename is a string" #t (string? (car pos))))))

(test-group "read-data"
  (define (rd s . depth) (apply read-data (open-input-string s) depth))
  (define (rd-error s . depth)
    (guard (e ((read-error? e) 'read-error)
              (#t 'other))
      (apply rd s depth)
      'no-error))
  (test-equal '(a (b "c") #(1 2) 'q) (rd "(a (b \"c\") #(1 2) 'q)"))
  (test-equal #t (eof-object? (rd "  ")))
  (test-equal 'x (rd "#;(skipped) x"))
  (let ((p (open-input-string "(a) (b)")))
    (test-equal '(a) (read-data p))
    (test-equal '(b) (read-data p))
    (test-equal #t (eof-object? (read-data p))))
  ;; datum labels: never a cycle or shared structure
  (test-equal 'read-error (rd-error "#0=(a . #0#)"))
  (test-equal 'read-error (rd-error "((burnr 1) #0=(icd \"A\" . #0#))"))
  (test-equal 'read-error (rd-error "(#1=(x) #1#)"))
  ;; nesting depth
  (test-equal '((x)) (rd "((x))" 2))
  (test-equal 'read-error (rd-error "((x))" 1))
  (test-equal 'read-error (rd-error "(quote (quote (quote (quote x))))" 3))
  (test-equal 'read-error
              (rd-error (string-append (make-string 5000 #\()
                                       (make-string 5000 #\)))))
  (test-equal 'read-error
              (rd-error (string-append (make-string 200000 #\()
                                       (make-string 200000 #\)))))
  ;; plain read still understands datum labels
  (let ((v (read (open-input-string "#0=(a . #0#)"))))
    (test-equal #t (eq? v (cdr v)))))

(test-group "deep nesting is a catchable error"
  ;; Java: a StackOverflowError becomes a Scheme error; .NET: the reader
  ;; checks its stack. Either way guard sees it and the thread lives on.
  (let
      ((deep (string-append (make-string 300000 #\()
                            (make-string 300000 #\)))))
    (test-equal 'caught
                (guard (e (#t 'caught))
                  (read (open-input-string deep))
                  'not-caught))))

(test-group "a write that fails is an error"
  ;; /dev/full: every write says that the disk is full
  (define (fails? thunk) (guard (e (#t (error-object? e))) (thunk) #f))
  (define long (make-string 200000 #\a))
  (when (path-exists? "/dev/full")
    (test-assert "text longer than the buffer"
                 (fails? (lambda ()
                           (let ((p (open-output-file "/dev/full"))) (write-string long p)))))
    (test-assert "flush"
                 (fails? (lambda ()
                           (let ((p (open-output-file "/dev/full")))
                             (display "abc" p)
                             (flush-output-port p)))))
    (test-assert "close"
                 (fails? (lambda ()
                           (let ((p (open-output-file "/dev/full")))
                             (display "abc" p)
                             (close-port p)))))
    (test-assert "call-with-output-file"
                 (fails? (lambda ()
                           (call-with-output-file "/dev/full" (lambda (p) (write 'abc p))))))
    (test-assert "bytes"
                 (fails? (lambda ()
                           (let ((p (open-binary-output-file "/dev/full")))
                             (write-bytevector (make-bytevector 200000 1) p)
                             (close-port p)))))
    (test-assert "deflate"
                 (fails? (lambda ()
                           (let ((p (open-output-file "/dev/full" 'deflate)))
                             (display "abc" p)
                             (close-port p)))))
    ;; these close the port while the error is on its way: no second error
    (test-equal "caught once, after the cleanup"
                '(caught cleanup)
                (let ((log '()))
                  (guard (e (#t (set! log (cons 'caught log))))
                    (guard (e (#t (set! log (cons 'cleanup log)) (raise e)))
                      (call-with-port (open-binary-output-file "/dev/full")
                        (lambda (p) (write-bytevector (make-bytevector 200000 1) p)))))
                  log))
    (test-assert "in call-with-output-file, text longer than the buffer"
                 (fails? (lambda ()
                           (call-with-output-file "/dev/full"
                             (lambda (p) (write-string long p))))))
    (test-assert "the port is closed all the same"
                 (let ((p (open-output-file "/dev/full")))
                   (display "abc" p)
                   (fails? (lambda () (close-port p)))
                   (not (output-port-open? p))))))

(test-end "scm-io")
