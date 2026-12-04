;; Tests for (scm net imap) against a scripted IMAP server on a local port,
;; and for the modified UTF-7 of mailbox names.

(import (scheme base)
        (scheme char)
        (srfi 18)
        (scm mime)
        (scm net imap)
        (scm net sockets)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm net imap")

;; --- modified UTF-7 ---------------------------------------------------------------

(test-equal "Entw&APw-rfe" (imap-utf7-encode "Entwürfe"))
(test-equal "Entwürfe" (imap-utf7-decode "Entw&APw-rfe"))
(test-equal "Tom &- Jerry" (imap-utf7-encode "Tom & Jerry"))
(test-equal "Tom & Jerry" (imap-utf7-decode "Tom &- Jerry"))
;; RFC 3501's example
(test-equal "~peter/mail/&U,BTFw-/&ZeVnLIqe-"
            (imap-utf7-encode "~peter/mail/台北/日本語"))
(test-equal "~peter/mail/台北/日本語"
            (imap-utf7-decode "~peter/mail/&U,BTFw-/&ZeVnLIqe-"))
(test-equal "INBOX" (imap-utf7-encode "INBOX"))
(test-equal "&broken" (imap-utf7-decode "&broken"))

;; --- a scripted server ------------------------------------------------------------------

(define port 15993)

(define header
  "From: Ada <ada@example.com>\r\nSubject: Invoice\r\nDate: Mon, 6 Jan 2025 10:00:00 +0000\r\n\r\n")
(define message
  (string-append header "Hello Bob,\r\nthe invoice is attached.\r\n"))

(define (bytes s) (string->utf8 s))

(define (read-line-bytes in)
  (let ((out (open-output-bytevector)))
    (let loop ()
      (let ((b (read-u8 in)))
        (cond ((eof-object? b) #f)
              ((= b 10) (utf8->string (get-output-bytevector out)))
              ((= b 13) (loop))
              (else (write-u8 b out) (loop)))))))

(define (words s)
  (let loop ((i 0) (start 0) (acc '()))
    (cond ((= i (string-length s))
           (reverse (if (> i start) (cons (substring s start i) acc) acc)))
          ((char=? (string-ref s i) #\space)
           (loop (+ i 1)
                 (+ i 1)
                 (if (> i start) (cons (substring s start i) acc) acc)))
          (else (loop (+ i 1) start acc)))))

(define (contains? s part)
  (let loop ((i 0))
    (and (<= (+ i (string-length part)) (string-length s))
         (or (string=? part (substring s i (+ i (string-length part))))
             (loop (+ i 1))))))

;; serves one connection; returns the command lines it got (without tags)
(define (fake-server listener capabilities)
  (let ((t (make-thread (lambda ()
                          (let* ((s (tcp-accept listener))
                                 (in (socket-binary-input-port s))
                                 (out (socket-binary-output-port s))
                                 (seen '()))
                            (define (say . lines)
                              (for-each
                               (lambda (l)
                                 (write-bytevector
                                  (if (bytevector? l)
                                      l
                                      (bytes (string-append l "\r\n")))
                                  out))
                               lines)
                              (flush-output-port out))
                            (say (string-append "* OK [CAPABILITY "
                                                capabilities "] ready"))
                            (let loop ()
                              (let ((line (read-line-bytes in)))
                                (when line
                                  (let*
                                      ((w (words line))
                                       (tag (car w))
                                       (cmd (string-upcase (cadr w)))
                                       (rest
                                        (let
                                            ((start
                                              (min
                                               (string-length line)
                                               (+ 2
                                                  (string-length tag)
                                                  (string-length (cadr w))))))
                                          (substring line start
                                                     (string-length line)))))
                                    (set!
                                     seen
                                     (cons
                                      (substring line
                                                 (+ 1 (string-length tag))
                                                 (string-length line))
                                      seen))
                                    (cond
                                     ((string=? cmd "LOGIN")
                                      (if
                                       (contains? rest "\"secret\"")
                                       (say
                                        (string-append tag
                                                       " OK [CAPABILITY IMAP4rev1 MOVE UIDPLUS] Logged in"))
                                       (say
                                        (string-append tag
                                                       " NO [AUTHENTICATIONFAILED] Invalid credentials"))))
                                     ((string=? cmd "AUTHENTICATE")
                                      (say
                                       (string-append tag
                                                      " OK Authenticated")))
                                     ((string=? cmd "CAPABILITY")
                                      (say
                                       (string-append "* CAPABILITY "
                                                      capabilities)
                                       (string-append tag " OK done")))
                                     ((string=? cmd "LIST")
                                      (say
                                       "* LIST (\\HasNoChildren) \"/\" INBOX"
                                       "* LIST (\\HasNoChildren \\Drafts) \"/\" \"Entw&APw-rfe\""
                                       "* LIST (\\Sent) \"/\" {9}"
                                       (bytes "Sent Mail")
                                       ""
                                       "* LIST (\\Noselect) NIL Shared"
                                       (string-append tag " OK LIST done")))
                                     ((member cmd '("SELECT" "EXAMINE"))
                                      (say
                                       "* 3 EXISTS"
                                       "* 0 RECENT"
                                       "* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)"
                                       "* OK [UIDVALIDITY 3857529045] UIDs valid"
                                       "* OK [UIDNEXT 104] Predicted next UID"
                                       "* OK [UNSEEN 2] first unseen"
                                       (string-append tag
                                                      " OK [READ-WRITE] done")))
                                     ((string=? cmd "UID")
                                      (let ((sub (string-upcase (caddr w))))
                                        (cond
                                         ((string=? sub "SEARCH")
                                          (say
                                           "* SEARCH 101 103"
                                           (string-append tag
                                                          " OK search done")))
                                         ((string=? sub "FETCH")
                                          (let
                                              ((full?
                                                (contains? line
                                                           "BODY.PEEK[]")))
                                            (for-each
                                             (lambda (uid n)
                                               (if
                                                full?
                                                (say
                                                 (string-append
                                                  "* "
                                                  (number->string n)
                                                  " FETCH (UID "
                                                  (number->string uid)
                                                  " BODY[] {"
                                                  (number->string
                                                   (bytevector-length
                                                    (bytes message)))
                                                  "}")
                                                 (bytes message)
                                                 ")")
                                                (say
                                                 (string-append
                                                  "* "
                                                  (number->string n)
                                                  " FETCH (UID "
                                                  (number->string uid)
                                                  " FLAGS (\\Seen $Label1) RFC822.SIZE "
                                                  (number->string
                                                   (bytevector-length
                                                    (bytes message)))
                                                  " INTERNALDATE \"06-Jan-2025 10:00:00 +0000\" BODY[HEADER] {"
                                                  (number->string
                                                   (bytevector-length
                                                    (bytes header)))
                                                  "}")
                                                 (bytes header)
                                                 ")")))
                                             '(101 103)
                                             '(1 3))
                                            (say
                                             "* 2 FETCH (FLAGS (\\Seen))" ; an unasked update
                                             (string-append tag
                                                            " OK fetch done"))))
                                         (else
                                          (say
                                           (string-append tag " OK " sub
                                                          " done"))))))
                                     ((string=? cmd "APPEND")
                                      (let*
                                          ((n
                                            (string->number
                                             (let
                                                 ((i
                                                   (let find
                                                       ((k
                                                         (-
                                                          (string-length line)
                                                          1)))
                                                     (if
                                                      (char=?
                                                       (string-ref line k)
                                                       #\{)
                                                      k
                                                      (find (- k 1))))))
                                               (substring
                                                line
                                                (+ i 1)
                                                (- (string-length line) 1)))))
                                           (_
                                            (say "+ Ready for literal data"))
                                           (data (read-bytevector n in)))
                                        (read-line-bytes in)
                                        (set! seen
                                              (cons (utf8->string data) seen))
                                        (say
                                         (string-append tag
                                                        " OK [APPENDUID 3857529045 104] done"))))
                                     ((string=? cmd "LOGOUT")
                                      (say "* BYE bye"
                                           (string-append tag " OK done")))
                                     (else
                                      (say
                                       (string-append tag
                                                      " BAD unknown command"))))
                                    (if (string=? cmd "LOGOUT")
                                        (socket-close s)
                                        (loop))))))
                            (reverse seen))))))
    (thread-start! t)
    t))

(define (with-server capabilities proc)
  (let* ((listener (tcp-listen port))
         (server (fake-server listener capabilities))
         (s (imap-connect "127.0.0.1"
                          `((security . plaintext) (port . ,port)))))
    (proc s)
    (imap-logout s)
    (let ((seen (thread-join! server)))
      (socket-close listener)
      seen)))

(define seen
  (with-server "IMAP4rev1 AUTH=PLAIN"
    (lambda (s)
      (test-assert (imap-session? s))
      (test-equal '("IMAP4rev1" "AUTH=PLAIN") (imap-capabilities s))
      (test-error (imap-login s "ada" "wrong"))
      (test-equal #t (imap-login s "ada@example.com" "secret"))
      ;; capabilities after login
      (test-assert (imap-has-capability? s "move"))
      (test-equal '(("INBOX" ("\\HasNoChildren") "/")
                    ("Entwürfe" ("\\HasNoChildren" "\\Drafts") "/")
                    ("Sent Mail" ("\\Sent") "/")
                    ("Shared" ("\\Noselect") #f))
                  (imap-list s))
      (let ((info (imap-select s "Entwürfe")))
        (test-equal 3 (cdr (assq 'exists info)))
        (test-equal 3857529045 (cdr (assq 'uidvalidity info)))
        (test-equal 104 (cdr (assq 'uidnext info)))
        (test-equal 2 (cdr (assq 'unseen info)))
        (test-equal '("\\Answered" "\\Flagged" "\\Deleted" "\\Seen" "\\Draft")
                    (cdr (assq 'flags info))))
      (test-equal '(101 103)
                  (imap-search s
                               'unseen
                               'from
                               "Ada \"the\" Lovelace"
                               'since
                               "1-Jan-2025"))
      (let ((ms (imap-fetch s '(101 103))))
        (test-equal '(101 103) (map (lambda (m) (cdr (assq 'uid m))) ms))
        (test-equal '("\\Seen" "$Label1") (cdr (assq 'flags (car ms))))
        (test-equal (bytevector-length (bytes message))
                    (cdr (assq 'size (car ms))))
        (test-equal "06-Jan-2025 10:00:00 +0000"
                    (cdr (assq 'internaldate (car ms))))
        (test-equal "Invoice"
                    (mime-part-header (parse-mime-message
                                       (cdr (assq 'header (car ms))))
                                      "subject")))
      (test-equal '() (imap-fetch s '()))
      (let ((m (imap-fetch-message s 103)))
        (test-equal "Invoice" (mime-part-header m "subject"))
        (test-assert (contains? (mime-part-text m) "invoice is attached")))
      (test-equal #f (imap-fetch-message s 999))
      (test-equal #t (imap-store-flags s '(101 103) 'add '("\\Seen" "$Done")))
      (test-error (imap-store-flags s '(101) 'add '("bad flag")))
      (test-error (imap-store-flags s '(101) 'toggle '("\\Seen")))
      (test-equal #t (imap-move s '(101) "Archiv"))
      (test-equal #t (imap-append s "Sent Mail" message '("\\Seen")))
      (test-error (imap-search s 'subject "two\nlines")))))

;; no CAPABILITY command: the greeting has them
(test-equal `("LOGIN \"ada\" \"wrong\""
              "LOGIN \"ada@example.com\" \"secret\""
              "LIST \"\" \"*\""
              "SELECT \"Entw&APw-rfe\""
              "UID SEARCH UNSEEN FROM \"Ada \\\"the\\\" Lovelace\" SINCE \"1-Jan-2025\""
              "UID FETCH 101,103 (UID FLAGS RFC822.SIZE INTERNALDATE BODY.PEEK[HEADER])"
              "UID FETCH 103 (UID BODY.PEEK[])"
              "UID FETCH 999 (UID BODY.PEEK[])"
              "UID STORE 101,103 +FLAGS.SILENT (\\Seen $Done)"
              "UID MOVE 101 \"Archiv\""
              ,(string-append "APPEND \"Sent Mail\" (\\Seen) {"
                              (number->string
                               (bytevector-length (string->utf8 message)))
                              "}"))
            (let loop ((l seen) (acc '()))
              ;; up to the appended message
              (if (or (null? l) (string=? (car l) message))
                  (reverse acc)
                  (loop (cdr l) (cons (car l) acc)))))
(test-assert (member message seen))
(test-equal "LOGOUT" (car (reverse seen)))

;; without MOVE: copy, flag, expunge
(define seen2
  (with-server "IMAP4rev1 UIDPLUS"
    (lambda (s)
      (imap-select s "INBOX")
      (imap-move s '(101 103) "Archiv")
      (test-equal #t (imap-login-oauth2 s "ada@gmail.com" "ya29.token")))))

(test-equal '("UID COPY 101,103 \"Archiv\""
              "UID STORE 101,103 +FLAGS.SILENT (\\Deleted)"
              "UID EXPUNGE 101,103")
            (list (list-ref seen2 1) (list-ref seen2 2) (list-ref seen2 3)))
(test-assert (contains? (list-ref seen2 4) "AUTHENTICATE XOAUTH2 "))

(test-end "scm net imap")
