(define-library (scm net imap)
  (import (scheme base)
          (scheme char)
          (scm crypto)
          (scm mime)
          (scm net sockets))
  (export imap-append
          imap-capabilities
          imap-command
          imap-connect
          imap-copy
          imap-examine
          imap-expunge
          imap-fetch
          imap-fetch-message
          imap-has-capability?
          imap-list
          imap-login
          imap-login-oauth2
          imap-logout
          imap-move
          imap-search
          imap-select
          imap-session?
          imap-store-flags
          imap-utf7-decode
          imap-utf7-encode)
  (begin
    ;; An IMAP4rev1 client (RFC 3501, with UIDPLUS-free MOVE fallback):
    ;; reading mailboxes on a mail server, over TLS. Messages are addressed
    ;; by UID. Responses are parsed into Scheme data: atoms as strings,
    ;; numbers, quoted strings, literals (bytevectors), NIL as #f, lists.

    (define-record-type <imap-session>
      (make-session socket host tag capabilities)
      imap-session?
      (socket session-socket)
      (host session-host)
      (tag session-tag set-session-tag!)
      (capabilities session-capabilities set-session-capabilities!))

    (define (imap-error msg . irritants)
      (apply error (string-append "imap: " msg) irritants))

    ;; --- reading responses ---------------------------------------------------------
    ;; A response is a list of parts: strings (the text of lines, without
    ;; CRLF) and bytevectors (literals); a line ending in {n} is followed by
    ;; a literal of n bytes and the rest of the response.

    (define (in-port s) (socket-binary-input-port (session-socket s)))
    (define (out-port s) (socket-binary-output-port (session-socket s)))

    (define (read-line-bytes s)
      (let ((in (in-port s))
            (out (open-output-bytevector)))
        (let loop ((prev #f))
          (let ((b (read-u8 in)))
            (cond ((eof-object? b)
                   (if prev
                       (get-output-bytevector out)
                       (imap-error "the server closed the connection")))
                  ((= b 10) (get-output-bytevector out))
                  (else (when (and prev (= prev 13)) (write-u8 13 out))
                        (unless (= b 13) (write-u8 b out))
                        (loop b)))))))

    (define (bytes->text bv)
      ;; UTF-8, or Latin-1 when it is not
      (guard
          (e (else (list->string (map integer->char (bytevector->list bv)))))
        (utf8->string bv)))

    (define (bytevector->list bv)
      (let loop ((i (- (bytevector-length bv) 1))
                 (acc '()))
        (if (< i 0) acc (loop (- i 1) (cons (bytevector-u8-ref bv i) acc)))))

    ;; the literal size a line ends with, or #f
    (define (literal-size line)
      (let ((n (string-length line)))
        (and (> n 2)
             (char=? (string-ref line (- n 1)) #\})
             (let loop ((i (- n 2)))
               (cond ((< i 0) #f)
                     ((char=? (string-ref line i) #\{)
                      (string->number (let
                                          ((digits
                                            (substring line (+ i 1) (- n 1))))
                                        (if
                                         (and
                                          (> (string-length digits) 0)
                                          (char=?
                                           (string-ref
                                            digits
                                            (- (string-length digits) 1))
                                           #\+))
                                         (substring
                                          digits
                                          0
                                          (- (string-length digits) 1))
                                         digits))))
                     ((or (char-numeric? (string-ref line i))
                          (char=? (string-ref line i) #\+))
                      (loop (- i 1)))
                     (else #f))))))

    (define (read-response s)
      (let loop ((parts '()))
        (let* ((line (bytes->text (read-line-bytes s)))
               (k (literal-size line)))
          (if k
              (let ((lit (read-bytevector k (in-port s))))
                (when (or (eof-object? lit) (< (bytevector-length lit) k))
                  (imap-error "the server closed the connection"))
                (loop (cons lit (cons line parts))))
              (reverse (cons line parts))))))

    ;; --- parsing ---------------------------------------------------------------------

    ;; tokens of a response: strings for atoms, numbers, (quoted . "s"),
    ;; bytevectors, #\( #\) #\[ #\]
    (define (parse-items parts)
      ;; returns the list of values of the response
      (let ((tokens (tokenize parts)))
        (let loop ((ts tokens) (stack '()) (acc '()))
          (cond ((null? ts)
                 (unless (null? stack) (imap-error "unbalanced parentheses"))
                 (reverse acc))
                ((eqv? (car ts) #\() (loop (cdr ts) (cons acc stack) '()))
                ((eqv? (car ts) #\))
                 (when (null? stack) (imap-error "unbalanced parentheses"))
                 (loop (cdr ts) (cdr stack) (cons (reverse acc) (car stack))))
                (else (loop (cdr ts) stack (cons (car ts) acc)))))))

    (define (tokenize parts)
      (let loop ((parts parts) (acc '()))
        (cond ((null? parts) (reverse acc))
              ((bytevector? (car parts))
               (loop (cdr parts) (cons (car parts) acc)))
              (else (let* ((line (car parts))
                           (lit? (and (pair? (cdr parts))
                                      (bytevector? (cadr parts))))
                           ;; the {n} marker is not a token
                           (line (if lit?
                                     (substring
                                      line
                                      0
                                      (let find
                                          ((i (- (string-length line) 1)))
                                        (if (char=? (string-ref line i) #\{)
                                            i
                                            (find (- i 1)))))
                                     line)))
                      (loop (cdr parts)
                            (append (reverse (tokenize-line line)) acc)))))))

    (define (atom-char? c)
      (not (or (char-whitespace? c) (memv c '(#\( #\) #\" #\{)))))

    (define (tokenize-line line)
      (let ((n (string-length line)))
        (let loop ((i 0) (acc '()))
          (cond ((>= i n) (reverse acc))
                ((char=? (string-ref line i) #\space) (loop (+ i 1) acc))
                ((memv (string-ref line i) '(#\( #\)))
                 (loop (+ i 1) (cons (string-ref line i) acc)))
                ((char=? (string-ref line i) #\")
                 (let ((out (open-output-string)))
                   (let q ((j (+ i 1)))
                     (cond ((>= j n)
                            (imap-error "an unterminated string" line))
                           ((char=? (string-ref line j) #\\)
                            (when (< (+ j 1) n)
                              (write-char (string-ref line (+ j 1)) out))
                            (q (+ j 2)))
                           ((char=? (string-ref line j) #\")
                            (loop (+ j 1)
                                  (cons (cons 'quoted (get-output-string out))
                                        acc)))
                           (else (write-char (string-ref line j) out)
                                 (q (+ j 1)))))))
                (else
                 ;; an atom; brackets belong to it (BODY[HEADER], [UIDVALIDITY 3])
                 (let scan ((j i) (depth 0))
                   (if (and (< j n)
                            (or (> depth 0) (atom-char? (string-ref line j))))
                       (scan (+ j 1)
                             (case (string-ref line j)
                               ((#\[) (+ depth 1))
                               ((#\]) (max 0 (- depth 1)))
                               (else depth)))
                       (let ((a (substring line i j)))
                         (loop j
                               (cons (cond
                                      ((string->number a)
                                       =>
                                       (lambda (x)
                                         (if (exact-integer? x) x a)))
                                      ((string-ci=? a "NIL") #f)
                                      (else a))
                                     acc))))))))))

    ;; a value as a string: atoms, quoted strings, literals
    (define (value->string v)
      (cond ((string? v) v)
            ((and (pair? v) (eq? (car v) 'quoted)) (cdr v))
            ((bytevector? v) (bytes->text v))
            ((number? v) (number->string v))
            (else v)))

    ;; --- commands -------------------------------------------------------------------------

    (define (next-tag! s)
      (let ((t (+ 1 (session-tag s))))
        (set-session-tag! s t)
        (string-append "A" (number->string t))))

    (define (send-line! s text)
      (let ((out (out-port s)))
        (write-bytevector (string->utf8 text) out)
        (write-bytevector (bytevector 13 10) out)
        (flush-output-port out)))

    ;; untagged responses go to on-untagged; returns the tagged status line
    (define (read-until-tagged s tag on-untagged)
      (let loop ()
        (let* ((parts (read-response s))
               (first (car parts)))
          (cond ((and (>= (string-length first) (+ 1 (string-length tag)))
                      (string=? (string-append tag " ")
                                (substring first 0
                                           (+ 1 (string-length tag)))))
                 (substring first
                            (+ 1 (string-length tag))
                            (string-length first)))
                ((and (> (string-length first) 1)
                      (char=? (string-ref first 0) #\*))
                 (on-untagged (parse-items
                               (cons (substring first 2 (string-length first))
                                     (cdr parts))))
                 (loop))
                ;; a continuation request nobody asked for
                (else (loop))))))

    (define (check-status who status)
      (unless
          (and (>= (string-length status) 2)
               (string-ci=? (substring status 0 2) "OK"))
        (imap-error (string-append who " failed: " status))))

    (define (imap-command s command)
      "Syntax: (imap-command session command)
Library: (scm net imap)
Description: Sends one IMAP command (without tag) and returns two values:
  the untagged responses, each a list of parsed items (atoms as strings,
  numbers, quoted strings as (quoted . string), literals as bytevectors,
  NIL as #f, parenthesized lists as lists), and the status line after
  the tag (\"OK ...\", \"NO ...\" or \"BAD ...\"). For what the other
  procedures do not cover.
Example:
  (imap-command s \"NOOP\") => () \"OK NOOP completed\""
      (let ((tag (next-tag! s))
            (untagged '()))
        (send-line! s (string-append tag " " command))
        (let
            ((status (read-until-tagged
                      s
                      tag
                      (lambda (u) (set! untagged (cons u untagged))))))
          (values (reverse untagged) status))))

    (define (command! s who command)
      (let-values (((untagged status) (imap-command s command)))
        (check-status who status)
        (update-capabilities! s untagged status)
        untagged))

    (define (update-capabilities! s untagged status)
      (for-each (lambda (u)
                  (when
                      (and (pair? u)
                           (string? (car u))
                           (string-ci=? (car u) "CAPABILITY"))
                    (set-session-capabilities! s
                                               (map value->string (cdr u)))))
                untagged)
      ;; [CAPABILITY ...] in a status line
      (let ((i (string-search "[CAPABILITY " status)))
        (when i
          (let ((end (string-index status #\] i)))
            (when end
              (set-session-capabilities!
               s
               (split-spaces (substring status (+ i 12) end))))))))

    (define (string-search needle s)
      (let ((n (string-length needle)))
        (let loop ((i 0))
          (cond ((> (+ i n) (string-length s)) #f)
                ((string-ci=? needle (substring s i (+ i n))) i)
                (else (loop (+ i 1)))))))

    (define (string-index s c from)
      (let loop ((i from))
        (cond ((>= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (split-spaces s)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (if (> i start)
                            (cons (substring s start i) acc)
                            acc)))
              ((char=? (string-ref s i) #\space)
               (loop (+ i 1)
                     (+ i 1)
                     (if (> i start) (cons (substring s start i) acc) acc)))
              (else (loop (+ i 1) start acc)))))

    ;; --- arguments ----------------------------------------------------------------------

    (define (quote-string str)
      ;; a quoted string, or #f when it needs a literal (line breaks)
      (and (not (string-index str #\newline 0))
           (not (string-index str #\return 0))
           (let ((out (open-output-string)))
             (write-char #\" out)
             (string-for-each (lambda (c)
                                (when (memv c '(#\" #\\))
                                  (write-char #\\ out))
                                (write-char c out))
                              str)
             (write-char #\" out)
             (get-output-string out))))

    (define (arg->text x who)
      (cond ((symbol? x) (string-upcase (symbol->string x)))
            ((exact-integer? x) (number->string x))
            ((string? x)
             (or (quote-string x)
                 (imap-error (string-append who ": a line break in a string")
                             x)))
            ((list? x)
             (string-append "("
                            (join (map (lambda (y) (arg->text y who)) x) " ")
                            ")"))
            (else (imap-error (string-append who ": not a search item") x))))

    (define (join strings sep)
      (if (null? strings)
          ""
          (apply string-append
                 (car strings)
                 (map (lambda (s) (string-append sep s)) (cdr strings)))))

    (define (uid-set uids)
      (cond ((exact-integer? uids) (number->string uids))
            ((and (pair? uids) (not (null? uids)))
             (join (map (lambda (u)
                          (unless (exact-integer? u)
                            (imap-error "not a UID" u))
                          (number->string u))
                        uids)
                   ","))
            ((string? uids) uids)
            (else (imap-error "expected a UID or a list of UIDs" uids))))

    (define (mailbox-arg name) (quote-string (imap-utf7-encode name)))

    ;; --- modified UTF-7 (RFC 3501, 5.1.3) ------------------------------------------------

    (define b64-chars
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+,")

    (define (imap-utf7-encode name)
      "Syntax: (imap-utf7-encode string)
Library: (scm net imap)
Description: Returns a mailbox name in IMAP's modified UTF-7 (RFC 3501,
  5.1.3), as it is sent to the server: & becomes &-, characters outside
  printable ASCII are base64 of their UTF-16 between & and -.
Example:
  (imap-utf7-encode \"Entwürfe\") => \"Entw&APw-rfe\""
      (let ((out (open-output-string)))
        (let loop ((cs (string->list name))
                   (run '()))
          (define (flush!)
            (unless (null? run)
              (write-char #\& out)
              (write-string (base64-modified (utf16be (reverse run))) out)
              (write-char #\- out)))
          (cond ((null? cs) (flush!) (get-output-string out))
                ((let ((n (char->integer (car cs))))
                   (and (>= n #x20) (<= n #x7e)))
                 (flush!)
                 (if (char=? (car cs) #\&)
                     (write-string "&-" out)
                     (write-char (car cs) out))
                 (loop (cdr cs) '()))
                (else (loop (cdr cs) (cons (car cs) run)))))))

    (define (utf16be chars)
      (let ((out (open-output-bytevector)))
        (for-each (lambda (c)
                    (let ((n (char->integer c)))
                      (if (> n #xffff)
                          (let* ((m (- n #x10000))
                                 (hi (+ #xd800 (quotient m 1024)))
                                 (lo (+ #xdc00 (remainder m 1024))))
                            (write-u8 (quotient hi 256) out)
                            (write-u8 (remainder hi 256) out)
                            (write-u8 (quotient lo 256) out)
                            (write-u8 (remainder lo 256) out))
                          (begin
                            (write-u8 (quotient n 256) out)
                            (write-u8 (remainder n 256) out)))))
                  chars)
        (get-output-bytevector out)))

    (define (base64-modified bv)
      ;; base64 with , for /, without padding
      (let ((out (open-output-string))
            (n (bytevector-length bv)))
        (let loop ((i 0))
          (when (< i n)
            (let* ((b0 (bytevector-u8-ref bv i))
                   (b1 (if (< (+ i 1) n) (bytevector-u8-ref bv (+ i 1)) 0))
                   (b2 (if (< (+ i 2) n) (bytevector-u8-ref bv (+ i 2)) 0))
                   (v (+ (* b0 65536) (* b1 256) b2))
                   (k (min 3 (- n i))))
              (write-char (string-ref b64-chars (quotient v 262144)) out)
              (write-char (string-ref b64-chars
                                      (remainder (quotient v 4096) 64))
                          out)
              (when (> k 1)
                (write-char (string-ref b64-chars
                                        (remainder (quotient v 64) 64))
                            out))
              (when (> k 2)
                (write-char (string-ref b64-chars (remainder v 64)) out))
              (loop (+ i 3)))))
        (get-output-string out)))

    (define (imap-utf7-decode name)
      "Syntax: (imap-utf7-decode string)
Library: (scm net imap)
Description: Decodes a mailbox name from IMAP's modified UTF-7, as servers
  send them. Malformed sequences are left as they are.
Example:
  (imap-utf7-decode \"Entw&APw-rfe\") => \"Entwürfe\""
      (let ((n (string-length name))
            (out (open-output-string)))
        (let loop ((i 0))
          (cond ((>= i n) (get-output-string out))
                ((char=? (string-ref name i) #\&)
                 (let ((end (string-index name #\- (+ i 1))))
                   (cond ((not end)
                          (write-string (substring name i n) out)
                          (get-output-string out))
                         ((= end (+ i 1))
                          (write-char #\& out)
                          (loop (+ end 1)))
                         (else (let
                                   ((decoded
                                     (guard (e (else #f))
                                       (from-utf16be
                                        (unbase64-modified
                                         (substring name (+ i 1) end))))))
                                 (write-string
                                  (or decoded (substring name i (+ end 1)))
                                  out)
                                 (loop (+ end 1)))))))
                (else (write-char (string-ref name i) out) (loop (+ i 1)))))))

    (define (unbase64-modified s)
      (let ((out (open-output-bytevector)))
        (let loop ((i 0) (acc 0) (bits 0))
          (if (= i (string-length s))
              (get-output-bytevector out)
              (let ((v (string-index b64-chars (string-ref s i) 0)))
                (unless v (error "not base64"))
                (let ((acc (+ (* acc 64) v))
                      (bits (+ bits 6)))
                  (if (>= bits 8)
                      (let ((byte (quotient acc (expt 2 (- bits 8)))))
                        (write-u8 byte out)
                        (loop (+ i 1)
                              (- acc (* byte (expt 2 (- bits 8))))
                              (- bits 8)))
                      (loop (+ i 1) acc bits))))))))

    (define (from-utf16be bv)
      (let ((n (bytevector-length bv))
            (out (open-output-string)))
        (when (odd? n) (error "odd"))
        (let loop ((i 0))
          (if (>= i n)
              (get-output-string out)
              (let
                  ((u (+ (* 256 (bytevector-u8-ref bv i))
                         (bytevector-u8-ref bv (+ i 1)))))
                (if (and (>= u #xd800) (< u #xdc00) (< (+ i 3) n))
                    (let
                        ((lo (+ (* 256 (bytevector-u8-ref bv (+ i 2)))
                                (bytevector-u8-ref bv (+ i 3)))))
                      (write-char (integer->char
                                   (+ #x10000
                                      (* (- u #xd800) 1024)
                                      (- lo #xdc00)))
                                  out)
                      (loop (+ i 4)))
                    (begin
                      (write-char (integer->char u) out)
                      (loop (+ i 2)))))))))

    ;; --- the session ------------------------------------------------------------------------

    (define (option options name default)
      (let ((p (assq name options))) (if p (cdr p) default)))

    (define (imap-connect host . options)
      "Syntax: (imap-connect host [options])
Library: (scm net imap)
Description: Connects to the IMAP server host and returns a session, not
  yet logged in. options is an alist: (security . tls) (default, port
  993), starttls (port 143, upgraded before anything else is sent) or
  plaintext (only for tests); (port . n); (verify . #f) to accept any
  certificate (insecure).
Example:
  (define s (imap-connect \"imap.example.com\"))
  (imap-login s \"ada@example.com\" password)"
      (let* ((options (if (pair? options) (car options) '()))
             (security (option options 'security 'tls))
             (port (option options 'port (if (eq? security 'tls) 993 143)))
             (verify (option options 'verify #t))
             (sock (case security
                     ((tls) (tls-connect host port verify))
                     ((starttls plaintext) (tcp-connect host port))
                     (else (imap-error
                            "security must be 'tls, 'starttls or 'plaintext"
                            security))))
             (s (make-session sock host 0 '())))
        (if (eq? security 'starttls)
            ;; the plaintext part is read without buffering ahead
            (let ((greeting (socket-read-line sock)))
              (unless
                  (and (string? greeting)
                       (>= (string-length greeting) 4)
                       (string-ci=? (substring greeting 0 4) "* OK"))
                (imap-error "unexpected greeting" greeting))
              (let ((w (socket-binary-output-port sock)))
                (write-bytevector (string->utf8
                                   (string-append (next-tag! s)
                                                  " STARTTLS\r\n"))
                                  w)
                (flush-output-port w))
              (let loop ()
                (let ((line (socket-read-line sock)))
                  (cond ((eof-object? line)
                         (imap-error "the server closed the connection"))
                        ((and (>= (string-length line) 1)
                              (char=? (string-ref line 0) #\*))
                         (loop))
                        ((string-search " OK" line) #t)
                        (else (imap-error "STARTTLS refused" line)))))
              (socket-starttls! sock host verify)
              (command! s "CAPABILITY" "CAPABILITY"))
            (let ((greeting (bytes->text (read-line-bytes s))))
              (cond ((string-search "* PREAUTH" greeting) #t)
                    ((not (string-search "* OK" greeting))
                     (imap-error "unexpected greeting" greeting)))
              (update-capabilities! s '() greeting)
              (when (null? (session-capabilities s))
                (command! s "CAPABILITY" "CAPABILITY"))))
        s))

    (define (imap-capabilities s)
      "Syntax: (imap-capabilities session)
Library: (scm net imap)
Description: Returns the server's capabilities as a list of strings, as it
  last announced them (they change after login).
Example:
  (imap-capabilities s) => (\"IMAP4rev1\" \"IDLE\" \"MOVE\" ...)"
      (session-capabilities s))

    (define (imap-has-capability? s name)
      "Syntax: (imap-has-capability? session name)
Library: (scm net imap)
Description: Returns #t if the server announced capability name (case is
  ignored).
Example:
  (imap-has-capability? s \"MOVE\") => #t"
      (let loop ((l (session-capabilities s)))
        (and (pair? l) (or (string-ci=? (car l) name) (loop (cdr l))))))

    (define (imap-login s user password)
      "Syntax: (imap-login session user password)
Library: (scm net imap)
Description: Logs in with user name and password (LOGIN). Signals an error
  with the server's message when they are refused. Returns #t.
Example:
  (imap-login s \"ada@example.com\" (get-environment-variable \"IMAP_PASSWORD\"))"
      (command! s "login"
                (string-append "LOGIN "
                               (arg->text user "imap-login")
                               " "
                               (arg->text password "imap-login")))
      #t)

    (define (imap-login-oauth2 s user token)
      "Syntax: (imap-login-oauth2 session user access-token)
Library: (scm net imap)
Description: Logs in with an OAuth 2.0 access token (AUTHENTICATE
  XOAUTH2), as Gmail and Microsoft 365 want it. Returns #t.
Example:
  (imap-login-oauth2 s \"ada@gmail.com\" token)"
      (let ((tag (next-tag! s))
            (blob (base64-encode (string->utf8
                                  (string-append "user=" user
                                                 "\x1;auth=Bearer " token
                                                 "\x1;\x1;")))))
        (send-line! s (string-append tag " AUTHENTICATE XOAUTH2 " blob))
        (let loop ()
          (let ((first (car (read-response s))))
            (cond ((and (> (string-length first) 0)
                        (char=? (string-ref first 0) #\+))
                   ;; an error challenge: answer empty, the status follows
                   (send-line! s "")
                   (loop))
                  ((and (> (string-length first) 0)
                        (char=? (string-ref first 0) #\*))
                   (loop))
                  ((string-search (string-append tag " ") first)
                   (let
                       ((status (substring first
                                           (+ 1 (string-length tag))
                                           (string-length first))))
                     (check-status "login" status)
                     (update-capabilities! s '() status)
                     #t))
                  (else (loop)))))))

    (define (imap-list s . pattern)
      "Syntax: (imap-list session [pattern])
Library: (scm net imap)
Description: Returns the mailboxes matching pattern (default \"*\": all) as
  a list of (name flags delimiter): the name decoded from modified UTF-7,
  the flags as strings such as \"\\\\HasNoChildren\" or \"\\\\Sent\".
Example:
  (map car (imap-list s)) => (\"INBOX\" \"Archiv\" \"Entwürfe\" ...)"
      (let
          ((untagged (command! s "list"
                               (string-append
                                "LIST \"\" "
                                (quote-string
                                 (if (pair? pattern) (car pattern) "*"))))))
        (filter-map-list (lambda (u)
                           (and (pair? u)
                                (string? (car u))
                                (string-ci=? (car u) "LIST")
                                (= (length u) 4)
                                (list (imap-utf7-decode
                                       (value->string (list-ref u 3)))
                                      (map value->string (or (cadr u) '()))
                                      (and (caddr u)
                                           (value->string (caddr u))))))
                         untagged)))

    (define (filter-map-list f l)
      (cond ((null? l) '())
            ((f (car l)) => (lambda (x) (cons x (filter-map-list f (cdr l)))))
            (else (filter-map-list f (cdr l)))))

    (define (select-like s verb mailbox)
      (let ((untagged (command! s
                                (string-downcase verb)
                                (string-append verb " "
                                               (mailbox-arg mailbox))))
            (info '()))
        (for-each (lambda (u)
                    (cond ((and (= (length u) 2)
                                (exact-integer? (car u))
                                (string? (cadr u)))
                           (cond ((string-ci=? (cadr u) "EXISTS")
                                  (set! info
                                        (cons (cons 'exists (car u)) info)))
                                 ((string-ci=? (cadr u) "RECENT")
                                  (set! info
                                        (cons (cons 'recent (car u)) info)))))
                          ((and (pair? u)
                                (string? (car u))
                                (string-ci=? (car u) "FLAGS")
                                (pair? (cdr u)))
                           (set! info
                                 (cons (cons
                                        'flags
                                        (map value->string (or (cadr u) '())))
                                       info)))
                          ((and (pair? u)
                                (string? (car u))
                                (string-ci=? (car u) "OK")
                                (pair? (cdr u))
                                (string? (cadr u)))
                           ;; [UIDVALIDITY n] [UIDNEXT n] [UNSEEN n]
                           (let ((code (cadr u)))
                             (for-each (lambda (key sym)
                                         (let
                                             ((i
                                               (string-search
                                                (string-append "[" key " ")
                                                code)))
                                           (when i
                                             (let*
                                                 ((rest
                                                   (substring
                                                    code
                                                    (+ i 2
                                                       (string-length key))
                                                    (string-length code)))
                                                  (end
                                                   (or
                                                    (string-index rest #\] 0)
                                                    (string-length rest)))
                                                  (n
                                                   (string->number
                                                    (substring rest 0 end))))
                                               (when n
                                                 (set!
                                                  info
                                                  (cons (cons sym n)
                                                        info)))))))
                                       '("UIDVALIDITY" "UIDNEXT" "UNSEEN")
                                       '(uidvalidity uidnext unseen))))))
                  untagged)
        (reverse info)))

    (define (imap-select s mailbox)
      "Syntax: (imap-select session mailbox)
Library: (scm net imap)
Description: Selects mailbox for reading and changing, and returns what
  the server says about it, an alist: exists (the number of messages),
  recent, flags, uidvalidity, uidnext and unseen, as far as given.
Example:
  (cdr (assq 'exists (imap-select s \"INBOX\"))) => 42"
      (select-like s "SELECT" mailbox))

    (define (imap-examine s mailbox)
      "Syntax: (imap-examine session mailbox)
Library: (scm net imap)
Description: As imap-select, but read-only: fetching does not set \\\\Seen.
Example:
  (imap-examine s \"Archiv\")"
      (select-like s "EXAMINE" mailbox))

    (define (imap-search s . criteria)
      "Syntax: (imap-search session criterion ...)
Library: (scm net imap)
Description: Returns the UIDs of the messages of the selected mailbox that
  match all criteria (UID SEARCH, RFC 3501 6.4.4). A symbol is a keyword
  (unseen, from, since, larger ...), a string is sent quoted (so values
  from users are safe), an integer as it is, a list in parentheses. No
  criteria means all messages.
Example:
  (imap-search s 'unseen 'from \"billing@example.com\" 'since \"1-Jan-2025\")
    => (1203 1207)"
      (let* ((text (if (null? criteria)
                       "ALL"
                       (join (map (lambda (c) (arg->text c "imap-search"))
                                  criteria)
                             " ")))
             (untagged (command! s "search"
                                 (string-append "UID SEARCH " text))))
        (apply append
               (map (lambda (u)
                      (if (and (pair? u)
                               (string? (car u))
                               (string-ci=? (car u) "SEARCH"))
                          (filter-map-list
                           (lambda (x) (and (exact-integer? x) x))
                           (cdr u))
                          '()))
                    untagged))))

    ;; the attributes of a FETCH response as an alist with keys such as
    ;; uid, flags, size, internaldate, header, body
    (define (fetch-alist items)
      (let loop ((l items) (acc '()))
        (if (or (null? l) (null? (cdr l)))
            (reverse acc)
            (let ((key (and (string? (car l)) (string-upcase (car l))))
                  (v (cadr l)))
              (loop (cddr l)
                    (cond ((not key) acc)
                          ((string=? key "UID") (cons (cons 'uid v) acc))
                          ((string=? key "FLAGS")
                           (cons (cons 'flags (map value->string (or v '())))
                                 acc))
                          ((string=? key "RFC822.SIZE")
                           (cons (cons 'size v) acc))
                          ((string=? key "INTERNALDATE")
                           (cons (cons 'internaldate (value->string v)) acc))
                          ((member key '("BODY[HEADER]" "RFC822.HEADER"))
                           (cons (cons 'header (to-bytes v)) acc))
                          ((member key '("BODY[]" "RFC822"))
                           (cons (cons 'body (to-bytes v)) acc))
                          (else (cons (cons
                                       (string->symbol (string-downcase key))
                                       v)
                                      acc))))))))

    (define (to-bytes v)
      (cond ((bytevector? v) v)
            ((string? v) (string->utf8 v))
            ((and (pair? v) (eq? (car v) 'quoted)) (string->utf8 (cdr v)))
            (else (bytevector))))

    (define (imap-fetch s uids . items)
      "Syntax: (imap-fetch session uids [items])
Library: (scm net imap)
Description: Fetches messages of the selected mailbox by UID (a UID, a list
  of UIDs, or a set such as \"1:*\") and returns a list of alists, one per
  message: uid, flags, size, internaldate and header (the raw header
  bytes, for (scm mime)'s parse-mime-message) by default; items is a
  string of IMAP fetch items for others (BODY.PEEK[] gives body). The
  \\\\Seen flag is not set.
Example:
  (map (lambda (m) (cdr (assq 'uid m))) (imap-fetch s (imap-search s 'unseen)))"
      (if (null? uids)
          '()
          (let* ((what (if (pair? items)
                           (car items)
                           "(UID FLAGS RFC822.SIZE INTERNALDATE BODY.PEEK[HEADER])"))
                 (untagged (command! s "fetch"
                                     (string-append "UID FETCH "
                                                    (uid-set uids)
                                                    " "
                                                    what))))
            (filter-map-list (lambda (u)
                               ;; FETCH responses without a UID are updates the server
                               ;; sends on its own (flags changed elsewhere)
                               (and (= (length u) 3)
                                    (exact-integer? (car u))
                                    (string? (cadr u))
                                    (string-ci=? (cadr u) "FETCH")
                                    (list? (caddr u))
                                    (let ((a (fetch-alist (caddr u))))
                                      (and (assq 'uid a) a))))
                             untagged))))

    (define (imap-fetch-message s uid)
      "Syntax: (imap-fetch-message session uid)
Library: (scm net imap)
Description: Fetches the whole message uid of the selected mailbox and
  returns it parsed by (scm mime) (parse-mime-message), or #f if there is
  no such message. The \\\\Seen flag is not set.
Example:
  (mime-part-header (imap-fetch-message s 1203) \"subject\") => \"Invoice\""
      (let ((r (imap-fetch s uid "(UID BODY.PEEK[])")))
        (let loop ((r r))
          (cond ((null? r) #f)
                ((and (eqv? (cdr (or (assq 'uid (car r)) '(uid . #f))) uid)
                      (assq 'body (car r)))
                 =>
                 (lambda (p) (parse-mime-message (cdr p))))
                (else (loop (cdr r)))))))

    (define (imap-store-flags s uids how flags)
      "Syntax: (imap-store-flags session uids how flags)
Library: (scm net imap)
Description: Changes the flags of messages: how is 'add, 'remove or 'set,
  flags a list of strings such as (\"\\\\Seen\" \"\\\\Flagged\") or keywords
  (\"$Label1\"). Returns #t.
Example:
  (imap-store-flags s '(1203) 'add '(\"\\\\Seen\"))"
      (let ((op (case how
                  ((add) "+FLAGS.SILENT")
                  ((remove) "-FLAGS.SILENT")
                  ((set) "FLAGS.SILENT")
                  (else (imap-error
                         "imap-store-flags: how is 'add, 'remove or 'set"
                         how)))))
        (for-each (lambda (f)
                    (unless
                        (and (string? f)
                             (> (string-length f) 0)
                             (let loop ((i 0))
                               (or (= i (string-length f))
                                   (and
                                    (or (char=? (string-ref f i) #\\)
                                        (atom-char? (string-ref f i)))
                                    (not
                                     (memv (string-ref f i)
                                           '(#\[ #\] #\% #\*)))
                                    (loop (+ i 1))))))
                      (imap-error "not a flag" f)))
                  flags)
        (command! s "store"
                  (string-append "UID STORE "
                                 (uid-set uids)
                                 " "
                                 op
                                 " ("
                                 (join flags " ")
                                 ")"))
        #t))

    (define (imap-copy s uids mailbox)
      "Syntax: (imap-copy session uids mailbox)
Library: (scm net imap)
Description: Copies messages to mailbox. Returns #t.
Example:
  (imap-copy s '(1203) \"Archiv\")"
      (command! s "copy"
                (string-append "UID COPY "
                               (uid-set uids)
                               " "
                               (mailbox-arg mailbox)))
      #t)

    (define (imap-move s uids mailbox)
      "Syntax: (imap-move session uids mailbox)
Library: (scm net imap)
Description: Moves messages to mailbox: with MOVE (RFC 6851) when the
  server has it, else by copying, flagging them \\\\Deleted and expunging
  them (UID EXPUNGE with UIDPLUS, so only these). Returns #t.
Example:
  (imap-move s (imap-search s 'from \"newsletter@example.com\") \"Newsletters\")"
      (cond ((null? uids) #t)
            ((imap-has-capability? s "MOVE")
             (command! s "move"
                       (string-append "UID MOVE "
                                      (uid-set uids)
                                      " "
                                      (mailbox-arg mailbox)))
             #t)
            (else (imap-copy s uids mailbox)
                  (imap-store-flags s uids 'add '("\\Deleted"))
                  (if (imap-has-capability? s "UIDPLUS")
                      (command! s "expunge"
                                (string-append "UID EXPUNGE " (uid-set uids)))
                      (command! s "expunge" "EXPUNGE"))
                  #t)))

    (define (imap-expunge s)
      "Syntax: (imap-expunge session)
Library: (scm net imap)
Description: Removes the messages flagged \\\\Deleted from the selected
  mailbox. Returns #t.
Example:
  (imap-expunge s)"
      (command! s "expunge" "EXPUNGE")
      #t)

    (define (imap-append s mailbox message . flags)
      "Syntax: (imap-append session mailbox message [flags])
Library: (scm net imap)
Description: Adds message (a bytevector or string with CRLF line ends, as
  email->string of (scm net email) makes it) to mailbox, with flags (a
  list of strings, such as (\"\\\\Seen\")): to keep a copy of sent mail or
  to import messages. Returns #t.
Example:
  (imap-append s \"Sent\" (email->string msg) '(\"\\\\Seen\"))"
      (let* ((bytes (if (bytevector? message) message (string->utf8 message)))
             (tag (next-tag! s))
             (flag-text (if (and (pair? flags) (pair? (car flags)))
                            (string-append " (" (join (car flags) " ") ")")
                            "")))
        (send-line! s
                    (string-append tag " APPEND "
                                   (mailbox-arg mailbox)
                                   flag-text
                                   " {"
                                   (number->string (bytevector-length bytes))
                                   "}"))
        ;; wait for the continuation
        (let loop ()
          (let ((first (car (read-response s))))
            (cond ((and (> (string-length first) 0)
                        (char=? (string-ref first 0) #\+))
                   #t)
                  ((and (> (string-length first) 0)
                        (char=? (string-ref first 0) #\*))
                   (loop))
                  (else (imap-error "append refused" first)))))
        (let ((out (out-port s)))
          (write-bytevector bytes out)
          (write-bytevector (bytevector 13 10) out)
          (flush-output-port out))
        (check-status "append" (read-until-tagged s tag (lambda (u) #f)))
        #t))

    (define (imap-logout s)
      "Syntax: (imap-logout session)
Library: (scm net imap)
Description: Logs out and closes the connection; errors on the way are
  ignored. Returns #t.
Example:
  (imap-logout s)"
      (guard (e (else #f)) (imap-command s "LOGOUT"))
      (guard (e (else #f)) (socket-close (session-socket s)))
      #t)))
