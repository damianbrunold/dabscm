;; Tests for (scm mbox): reading mbox folders.

(import (scheme base)
        (scheme file)
        (scm fs)
        (scm mbox)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm mbox")

(define dir (mktempdir '(prefix . "scm-mbox-test")))
(define (path name) (string-append dir "/" name))

(define (write-text! file s)
  (let ((p (open-binary-output-file file)))
    (write-bytevector (string->utf8 s) p)
    (close-port p)))

(write-text! (path "test.mbox")
             (string-append "From a@b Tue Dec  1 09:00:00 2026\n"
                            "From: a@b.ch\nSubject: one\n\nbody one\n>From the start\n>>From two\n"
                            "From inside without empty line\n\n"
                            "From b@c Tue Dec  1 10:00:00 2026\r\n"
                            "Subject: two\r\n\r\nbody two\r\n\r\n\r\n"
                            "From c@d Tue Dec  1 11:00:00 2026\n"
                            "Subject: drei\n\nletzte Zeile ohne Zeilenende"))

(write-text! (path "not.eml") "Subject: x\n\nFrom here\n")

(define messages
  (reverse (mbox-fold (lambda (m acc) (cons (utf8->string m) acc))
                      '()
                      (path "test.mbox"))))

(test-equal 3 (length messages))
(test-equal (string-append
             "From: a@b.ch\nSubject: one\n\nbody one\nFrom the start\n"
             ">From two\nFrom inside without empty line\n")
            (car messages))
;; the empty line before a separator is not part of the message
(test-equal "Subject: two\r\n\r\nbody two\r\n\r\n" (cadr messages))
(test-equal "Subject: drei\n\nletzte Zeile ohne Zeilenende\n"
            (caddr messages))

(let ((n 0))
  (test-equal 3
              (mbox-for-each (lambda (m) (set! n (+ n 1)))
                             (path "test.mbox")))
  (test-equal 3 n))

;; a port, and a message longer than one block
(let ((big (make-string 200000 #\x)))
  (write-text! (path "big.mbox")
               (string-append "From x\nSubject: big\n\n" big "\n" big "\n"))
  (let* ((port (open-binary-input-file (path "big.mbox")))
         (sizes (mbox-fold (lambda (m acc) (cons (bytevector-length m) acc))
                           '()
                           port)))
    (close-port port)
    (test-equal (list (+ 14 400002)) sizes)))

(test-equal #t (mbox-file? (path "test.mbox")))
(test-equal #f (mbox-file? (path "not.eml")))
(test-equal 0 (mbox-fold (lambda (m n) (+ n 1)) 0 (path "not.eml")))

(for-each (lambda (f) (delete-file (path f)))
          '("test.mbox" "not.eml" "big.mbox"))
(delete-directory dir)

(test-end "scm mbox")
