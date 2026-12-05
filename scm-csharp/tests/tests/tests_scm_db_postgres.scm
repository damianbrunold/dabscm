(import (scheme base)
        (srfi 18)
        (scm database postgres)
        (scm fs)
        (scm net sockets)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm-db-postgres")

;; Network-dependent functionality (pg-connect, queries) is not tested
;; here. These tests cover the quoting helpers, which are pure and
;; safety-critical: every caller that builds SQL strings depends on
;; them to neutralise user-controlled input.

(test-group "pg-quote-literal"
  (test-equal "''" (pg-quote-literal ""))
  (test-equal "'hello'" (pg-quote-literal "hello"))
  ;; The classic injection target: O'Brien.
  (test-equal "'O''Brien'" (pg-quote-literal "O'Brien"))
  ;; Multiple single quotes.
  (test-equal "''''''" (pg-quote-literal "''"))
  ;; Backslash stays literal (standard_conforming_strings=on assumption).
  (test-equal "'a\\nb'" (pg-quote-literal "a\\nb"))
  ;; Newlines, semicolons, comment markers pass through as-is.
  (test-equal "'a;b--c'" (pg-quote-literal "a;b--c"))
  (test-equal "'a\nb'" (pg-quote-literal "a\nb")))

(test-group "pg-quote-int"
  (test-equal "42" (pg-quote-int 42))
  (test-equal "0" (pg-quote-int 0))
  (test-equal "-7" (pg-quote-int -7))
  ;; Numeric strings are accepted and normalised.
  (test-equal "42" (pg-quote-int "42"))
  (test-equal "-7" (pg-quote-int "-7"))
  ;; Non-integer string is rejected (would otherwise enable injection).
  (test-equal #t
              (guard (exn (#t #t))
                (pg-quote-int "1; DROP TABLE users--")
                #f))
  (test-equal #t
              (guard (exn (#t #t))
                (pg-quote-int "1.5")
                #f))
  (test-equal #t
              (guard (exn (#t #t))
                (pg-quote-int 'symbol)
                #f)))

(test-group "pg-format-sql: value→literal conversion"
  (test-equal "WHERE x = 42" (pg-format-sql "WHERE x = $1" '(42)))
  (test-equal "WHERE x = -7" (pg-format-sql "WHERE x = $1" '(-7)))
  ;; Strings are quoted; embedded single quotes doubled.
  (test-equal "WHERE name = 'O''Brien'"
              (pg-format-sql "WHERE name = $1" '("O'Brien")))
  ;; Booleans are encoded honestly so INSERTs into boolean columns
  ;; work. SQL NULL is the explicit symbol 'null instead of #f.
  (test-equal "WHERE enabled = FALSE"
              (pg-format-sql "WHERE enabled = $1" '(#f)))
  (test-equal "WHERE enabled = TRUE"
              (pg-format-sql "WHERE enabled = $1" '(#t)))
  (test-equal "WHERE x IS NULL OR y = NULL"
              (pg-format-sql "WHERE x IS NULL OR y = $1" '(null)))
  ;; Real numbers convert via inexact.
  (test-equal "INSERT VALUES (0.5)"
              (pg-format-sql "INSERT VALUES ($1)" '(1/2)))
  ;; Bytevectors as bytea hex literals.
  (test-equal "INSERT VALUES ('\\x00ff'::bytea)"
              (pg-format-sql "INSERT VALUES ($1)" '(#u8(0 255))))
  ;; Unsupported types raise. (The symbol 'null is handled above; any
  ;; other symbol is unsupported.)
  (test-equal #t
              (guard (exn (#t #t))
                (pg-format-sql "$1" '(some-other-symbol))
                #f)))

(test-group "pg-format-sql: IN-lists from list params"
  ;; A list expands to a parenthesised IN-list. Elements use the same
  ;; conversion rules.
  (test-equal "WHERE id IN (1, 2, 3)"
              (pg-format-sql "WHERE id IN $1" '((1 2 3))))
  (test-equal "WHERE name IN ('a', 'O''Brien')"
              (pg-format-sql "WHERE name IN $1" '(("a" "O'Brien"))))
  ;; Mixed types, including NULL via 'null. (#f would now mean boolean
  ;; FALSE, not SQL NULL — see the encoding rules in %pg-sql-literal.)
  (test-equal "(1, NULL, 'x')" (pg-format-sql "$1" '((1 null "x"))))
  ;; Empty list → (NULL) so `x IN $1` is always false rather than a
  ;; SQL syntax error.
  (test-equal "WHERE id IN (NULL)" (pg-format-sql "WHERE id IN $1" '(())))
  ;; List works as one positional param among others.
  (test-equal "a = 'x' AND b IN (1, 2)"
              (pg-format-sql "a = $1 AND b IN $2" '("x" (1 2))))
  ;; Vectors are accepted with the same semantics.
  (test-equal "WHERE id IN (1, 2, 3)"
              (pg-format-sql "WHERE id IN $1" '(#(1 2 3))))
  (test-equal "WHERE id IN (NULL)" (pg-format-sql "WHERE id IN $1" '(#()))))

(test-group "pg-format-sql: multiple params, reuse, ordering"
  (test-equal "a = 'foo' AND b = 'bar' AND a = 'foo'"
              (pg-format-sql "a = $1 AND b = $2 AND a = $1" '("foo" "bar")))
  (test-equal "10 + 20 = 30" (pg-format-sql "$1 + $2 = $3" '(10 20 30)))
  ;; Multi-digit placeholder numbers.
  (test-equal "x=10, y=11"
              (pg-format-sql "x=$10, y=$11" '(0 0 0 0 0 0 0 0 0 10 11))))

(test-group "pg-format-sql: substitution skipped inside strings/idents"
  ;; A '$1' inside a single-quoted SQL literal is verbatim, not a placeholder.
  (test-equal "WHERE name = '$1 literal'"
              (pg-format-sql "WHERE name = '$1 literal'" '("unused")))
  ;; Doubled single quotes ('') inside a string literal don't terminate it.
  (test-equal "WHERE x = 'O''Brien $1'"
              (pg-format-sql "WHERE x = 'O''Brien $1'" '("unused")))
  ;; Inside a quoted identifier — same.
  (test-equal "SELECT \"col $1\" FROM t"
              (pg-format-sql "SELECT \"col $1\" FROM t" '("unused")))
  ;; Inside line comment, then real substitution on next line.
  (test-equal "-- $1 ignored\nWHERE x = 42"
              (pg-format-sql "-- $1 ignored\nWHERE x = $2" '("unused" 42)))
  ;; Inside block comment.
  (test-equal "/* $1 */ WHERE x = 'y'"
              (pg-format-sql "/* $1 */ WHERE x = $2" '("unused" "y")))
  ;; Inside dollar-quoted string (the seed format used by the migrations).
  (test-equal "INSERT $seed$body has $1 in it$seed$ HERE 'y'"
              (pg-format-sql "INSERT $seed$body has $1 in it$seed$ HERE $1"
                             '("y")))
  ;; Empty-tag dollar quote.
  (test-equal "$$contains $1$$ and 'y'"
              (pg-format-sql "$$contains $1$$ and $1" '("y"))))

(test-group "pg-format-sql: errors"
  ;; $0 is not a valid placeholder (params are 1-indexed).
  (test-equal #t
              (guard (exn (#t #t))
                (pg-format-sql "$0" '("x"))
                #f))
  ;; $N where N > param count.
  (test-equal #t
              (guard (exn (#t #t))
                (pg-format-sql "$3" '("only-one"))
                #f))
  ;; Unterminated single-quoted string.
  (test-equal #t
              (guard (exn (#t #t))
                (pg-format-sql "WHERE x = 'unclosed" '())
                #f)))

(test-group "pg-format-sql: empty / lone-$ edge cases"
  ;; No placeholders, no params.
  (test-equal "SELECT 1" (pg-format-sql "SELECT 1" '()))
  ;; Lone $ not followed by digit/letter passes through.
  (test-equal "money=$ value" (pg-format-sql "money=$ value" '()))
  ;; Empty template.
  (test-equal "" (pg-format-sql "" '())))

;; TLS negotiation against a fake server on a local port: it answers the
;; SSLRequest with N (no TLS) and the startup message with an error. sslmode
;; prefer goes on without TLS and gets the error; require gives up.
(define fake-port 15433)

(define (u32 bv i)
  (+ (* 16777216 (bytevector-u8-ref bv i))
     (* 65536 (bytevector-u8-ref bv (+ i 1)))
     (* 256 (bytevector-u8-ref bv (+ i 2)))
     (bytevector-u8-ref bv (+ i 3))))

;; serves connections times; returns the requests it saw
(define (fake-server listener times)
  (let ((seen '()))
    (let ((t (make-thread (lambda ()
                            (do ((k 0 (+ k 1))) ((= k times))
                              (let* ((s (tcp-accept listener))
                                     (in (socket-binary-input-port s))
                                     (out (socket-binary-output-port s))
                                     (req (read-bytevector 8 in)))
                                (set! seen (cons (u32 req 4) seen))
                                (write-u8 78 out) ; N
                                (flush-output-port out)
                                ;; the startup message, if the client goes on
                                (let ((len (read-bytevector 4 in)))
                                  (unless (eof-object? len)
                                    (read-bytevector (- (u32 len 0) 4) in)
                                    (let
                                        ((body
                                          (string->utf8
                                           "SFATAL\x0;C28000\x0;Mno such user\x0;\x0;")))
                                      (write-u8 69 out) ; E
                                      (write-bytevector
                                       (bytevector
                                        0
                                        0
                                        0
                                        (+ 4 (bytevector-length body)))
                                       out)
                                      (write-bytevector body out)
                                      (flush-output-port out))))
                                (socket-close s)))
                            seen))))
      (thread-start! t)
      t)))

(test-group "sslmode"
  (let* ((listener (tcp-listen fake-port))
         (server (fake-server listener 3))
         (err (lambda (thunk)
                (guard (e ((error-object? e) (error-object-message e)))
                  (thunk)
                  'connected))))
    ;; prefer: the server says no, the client goes on without TLS
    (test-assert (not (eq? 'connected
                           (err (lambda ()
                                  (pg-connect "127.0.0.1" fake-port "u" "p"
                                              "db"
                                              '((sslmode . prefer))))))))
    ;; the same with a URI
    (test-assert (not (eq? 'connected
                           (err (lambda ()
                                  (pg-connect
                                   "postgres://u:p@127.0.0.1:15433/db?sslmode=prefer"))))))
    (test-equal "pg-connect: the server does not offer SSL"
                (err (lambda ()
                       (pg-connect "127.0.0.1" fake-port "u" "p" "db"
                                   '((sslmode . require))))))
    ;; every client asked for TLS first (request code 80877103)
    (test-equal '(80877103 80877103 80877103) (thread-join! server))
    (socket-close listener))
  (test-error (pg-connect "127.0.0.1" fake-port "u" "p" "db"
                          '((sslmode . sometimes))))
  (test-error (pg-connect "127.0.0.1" fake-port)))

;; A Unix domain socket: a host that is a directory connects to the socket
;; .s.PGSQL.<port> in it, without asking for TLS. The fake server takes the
;; startup message, answers AuthenticationOk and ReadyForQuery, and returns
;; the protocol code and the parameters it was sent.
(define (startup-params bv)
  ;; name\0value\0 ... \0 from byte 8
  (let loop ((i 8) (acc '()) (cur '()))
    (cond ((>= i (bytevector-length bv)) (reverse acc))
          ((= 0 (bytevector-u8-ref bv i))
           (loop (+ i 1)
                 (if (null? cur) acc (cons (list->string (reverse cur)) acc))
                 '()))
          (else (loop (+ i 1) acc
                      (cons (integer->char (bytevector-u8-ref bv i)) cur))))))

(define (fake-unix-server listener times)
  (let ((t (make-thread
            (lambda ()
              (let loop ((k 0) (seen '()))
                (if (= k times)
                    (reverse seen)
                    (let* ((s (tcp-accept listener))
                           (in (socket-binary-input-port s))
                           (out (socket-binary-output-port s))
                           (len (u32 (read-bytevector 4 in) 0))
                           (rest (read-bytevector (- len 4) in))
                           (msg (bytevector-append (bytevector 0 0 0 0) rest)))
                      (write-bytevector (bytevector 82 0 0 0 8 0 0 0 0) out) ; R, ok
                      (write-bytevector (bytevector 90 0 0 0 5 73) out)    ; Z, idle
                      (flush-output-port out)
                      ;; until the client's Terminate (or the end)
                      (read-bytevector 5 in)
                      (socket-close s)
                      (loop (+ k 1)
                            (cons (cons (u32 msg 4) (startup-params msg))
                                  seen)))))))))
    (thread-start! t)
    t))

(test-group "unix domain socket"
  (let* ((dir (mktempdir))
         (listener (unix-listen (string-append dir "/.s.PGSQL.5432")))
         (server (fake-unix-server listener 3)))
    (let ((conn (pg-connect dir 5432 "app" "" "shop")))
      (test-equal #f (pg-connection-ssl? conn))
      (pg-close conn))
    (pg-close (pg-connect (string-append dir "/") 5432 "app" "" "shop"))
    (pg-close (pg-connect (string-append "postgres://app@/shop?host=" dir)))
    ;; protocol 3.0 at once (no SSLRequest), the user and the database
    (test-equal '((196608 "user" "app" "database" "shop")
                  (196608 "user" "app" "database" "shop")
                  (196608 "user" "app" "database" "shop"))
                (map (lambda (e)
                       (cons (car e)
                             (let keep ((l (cdr e)))
                               (cond ((or (null? l) (null? (cdr l))) '())
                                     ((member (car l) '("user" "database"))
                                      (cons (car l) (cons (cadr l) (keep (cddr l)))))
                                     (else (keep (cddr l)))))))
                     (thread-join! server)))
    (socket-close listener)
    (test-error (pg-connect dir 5432 "app" "" "shop"))
    (delete-directory dir)))

(test-end "scm-db-postgres")
