;; (scm mime) — reading e-mail: RFC 5322 messages with MIME bodies, as
;; saved in .eml files, mbox folders and the transport headers of
;; Outlook .msg files. (scm net email) is the writer.
;;
;; A message parses into a tree of parts. Every part has its headers
;; (unfolded, raw), a content type with parameters (RFC 2231 continuations
;; and charsets decoded) and either a body (the bytes with the transfer
;; encoding removed) or child parts (multipart/*). A message/rfc822 part
;; also carries the parsed message it contains.
;;
;; Mail is often broken, so parsing never raises on content: header lines
;; without a colon are skipped, a multipart without its boundary is read as
;; text, unknown charsets and transfer encodings are read as they are.
(define-library (scm mime)
  (import (scheme base)
          (scheme char)
          (scm charset)
          (scm codec)
          (scm datetime)
          (scm html parser))
  (export decode-encoded-words
          mime-message-addresses
          mime-message-attachments
          mime-message-date
          mime-message-html-body
          mime-message-text-body
          mime-part-body
          mime-part-charset
          mime-part-content-id
          mime-part-content-type
          mime-part-disposition
          mime-part-filename
          mime-part-for-each
          mime-part-header
          mime-part-header-all
          mime-part-headers
          mime-part-message
          mime-part-multipart?
          mime-part-parameter
          mime-part-parameters
          mime-part-parts
          mime-part-text
          mime-part?
          parse-address-list
          parse-header-parameters
          parse-headers
          parse-mail-date
          parse-message-ids
          parse-mime-message)
  (begin

    ;; --- small string helpers ---------------------------------------

    (define (ws? c)
      (or (char=? c #\space)
          (char=? c #\tab)
          (char=? c #\newline)
          (char=? c #\return)))

    (define (trim s)
      (let* ((n (string-length s))
             (a (let loop ((i 0))
                  (if (and (< i n) (ws? (string-ref s i))) (loop (+ i 1)) i)))
             (b (let loop ((i n))
                  (if (and (> i a) (ws? (string-ref s (- i 1))))
                      (loop (- i 1))
                      i))))
        (substring s a b)))

    (define (string-index-of s c start)
      (let loop ((i start))
        (cond ((>= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (string-contains* s sub)
      (let ((n (string-length s))
            (m (string-length sub)))
        (let loop ((i 0))
          (cond ((> (+ i m) n) #f)
                ((string=? (substring s i (+ i m)) sub) i)
                (else (loop (+ i 1)))))))

    (define (string-prefix-ci? prefix s)
      (and (<= (string-length prefix) (string-length s))
           (string-ci=? prefix (substring s 0 (string-length prefix)))))

    (define (collapse-spaces s)
      (let ((out (open-output-string)))
        (let loop ((i 0) (space? #f) (start? #t))
          (if (= i (string-length s))
              (get-output-string out)
              (let ((c (string-ref s i)))
                (if (ws? c)
                    (loop (+ i 1) #t start?)
                    (begin
                      (when (and space? (not start?))
                        (write-char #\space out))
                      (write-char c out)
                      (loop (+ i 1) #f #f))))))))

    ;; --- encoded words (RFC 2047) -----------------------------------

    ;; Parses an encoded word starting at i: returns (charset bytes end)
    ;; or #f.
    (define (read-encoded-word s i)
      (let ((n (string-length s)))
        (and (< (+ i 1) n)
             (char=? (string-ref s i) #\=)
             (char=? (string-ref s (+ i 1)) #\?)
             (let* ((q1 (string-index-of s #\? (+ i 2)))
                    (q2 (and q1 (string-index-of s #\? (+ q1 1))))
                    (end (and q2
                              (let loop ((j (+ q2 1)))
                                (cond ((>= (+ j 1) n) #f)
                                      ((and
                                        (char=? (string-ref s j) #\?)
                                        (char=? (string-ref s (+ j 1)) #\=))
                                       j)
                                      ((ws? (string-ref s j)) #f)
                                      (else (loop (+ j 1))))))))
               (and end
                    (= q2 (+ q1 2))
                    (let ((charset (substring s (+ i 2) q1))
                          (enc (char-upcase (string-ref s (+ q1 1))))
                          (text (substring s (+ q2 1) end)))
                      (and (memv enc '(#\B #\Q))
                           (list charset
                                 (if (char=? enc #\B)
                                     (base64-decode/lenient text)
                                     (quoted-printable-decode text 'header))
                                 (+ end 2)))))))))

    (define (decode-encoded-words s)
      "Syntax: (decode-encoded-words string)
Library: (scm mime)
Description: Decodes the RFC 2047 encoded words (=?charset?B?...?= and
  =?charset?Q?...?=) in a header value and returns the string. White
  space between two encoded words is dropped, and the bytes of
  neighbouring words in the same charset are joined before decoding, so a
  character split across two words comes out whole. Text that is not an
  encoded word is kept as it is.
Example:
  (decode-encoded-words \"=?UTF-8?Q?Gr=C3=BC=C3=9Fe?= aus =?ISO-8859-1?B?WvxyaWNo?=\")
  => \"Grüße aus Zürich\""
      (let ((n (string-length s))
            (out (open-output-string)))
        ;; pending: charset and bytes of encoded words not yet written
        (define pending-charset #f)
        (define pending (open-output-bytevector))
        (define (flush-pending)
          (when pending-charset
            (write-string (bytevector->string/charset
                           (get-output-bytevector pending)
                           (if (charset-known? pending-charset)
                               pending-charset
                               'auto))
                          out)
            (set! pending-charset #f)
            (set! pending (open-output-bytevector))))
        (let loop ((i 0) (after-word? #f))
          (if (>= i n)
              (begin
                (flush-pending)
                (get-output-string out))
              (let
                  ((w (and (char=? (string-ref s i) #\=)
                           (read-encoded-word s i))))
                (cond (w (let ((cs (car w)))
                           (unless
                               (and pending-charset
                                    (string-ci=?
                                     (strip-language cs)
                                     (strip-language pending-charset)))
                             (flush-pending)
                             (set! pending-charset (strip-language cs)))
                           (write-bytevector (cadr w) pending)
                           (loop (caddr w) #t)))
                      ;; white space between encoded words is dropped
                      ((and after-word? (ws? (string-ref s i)))
                       (let skip ((j i))
                         (cond ((and (< j n) (ws? (string-ref s j)))
                                (skip (+ j 1)))
                               ((and (< j n) (read-encoded-word s j))
                                (loop j #t))
                               (else (flush-pending)
                                     (write-string (substring s i j) out)
                                     (loop j #f)))))
                      (else (flush-pending)
                            (write-char (string-ref s i) out)
                            (loop (+ i 1) #f))))))))

    (define (strip-language cs)
      (let ((star (string-index-of cs #\* 0)))
        (if star (substring cs 0 star) cs)))

    ;; --- headers ----------------------------------------------------

    (define (split-lines s)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (if (< start i)
                            (cons (substring s start i) acc)
                            acc)))
              ((char=? (string-ref s i) #\newline)
               (let
                   ((end (if (and (> i start)
                                  (char=? (string-ref s (- i 1)) #\return))
                             (- i 1)
                             i)))
                 (loop (+ i 1) (+ i 1) (cons (substring s start end) acc))))
              (else (loop (+ i 1) start acc)))))

    (define (parse-headers text)
      "Syntax: (parse-headers string)
Library: (scm mime)
Description: Parses a header block (the lines before the first empty
  line of a message, CRLF or LF line ends) and returns its fields in
  order as a list of (name . value) pairs: names in lower case, values
  unfolded and trimmed but not decoded (see decode-encoded-words). Lines
  that are neither a field nor a continuation are skipped, as is a
  leading mbox \"From \" line.
Example:
  (parse-headers \"Subject: Hello\\r\\n world\\r\\nTo: a@b.ch\\r\\n\")
  => ((\"subject\" . \"Hello world\") (\"to\" . \"a@b.ch\"))"
      (let loop ((lines (split-lines text))
                 (acc '()))
        (cond ((null? lines) (reverse acc))
              ((string=? (car lines) "") (reverse acc))
              ((and (ws? (string-ref (car lines) 0)) (pair? acc))
               ;; continuation: unfolding keeps the white space
               (loop (cdr lines)
                     (cons (cons (caar acc)
                                 (string-append (cdar acc)
                                                " "
                                                (trim (car lines))))
                           (cdr acc))))
              (else (let ((colon (string-index-of (car lines) #\: 0)))
                      (if (and colon
                               (> colon 0)
                               (not (string-index-of
                                     (substring (car lines) 0 colon)
                                     #\space
                                     0)))
                          (loop (cdr lines)
                                (cons (cons
                                       (string-downcase
                                        (substring (car lines) 0 colon))
                                       (trim
                                        (substring
                                         (car lines)
                                         (+ colon 1)
                                         (string-length (car lines)))))
                                      acc))
                          (loop (cdr lines) acc)))))))

    ;; --- header parameters (RFC 2045, RFC 2231) ---------------------

    ;; Splits at top-level semicolons, quotes respected.
    (define (split-params s)
      (let loop ((i 0) (start 0) (quoted? #f) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((and quoted? (char=? (string-ref s i) #\\))
               (loop (min (+ i 2) (string-length s)) start quoted? acc))
              ((char=? (string-ref s i) #\")
               (loop (+ i 1) start (not quoted?) acc))
              ((and (not quoted?) (char=? (string-ref s i) #\;))
               (loop (+ i 1) (+ i 1) #f (cons (substring s start i) acc)))
              (else (loop (+ i 1) start quoted? acc)))))

    (define (unquote-string s)
      (let ((s (trim s)))
        (if (and (>= (string-length s) 2)
                 (char=? (string-ref s 0) #\")
                 (char=? (string-ref s (- (string-length s) 1)) #\"))
            (let ((out (open-output-string)))
              (let loop ((i 1))
                (cond ((>= i (- (string-length s) 1)) (get-output-string out))
                      ((and (char=? (string-ref s i) #\\)
                            (< (+ i 1) (- (string-length s) 1)))
                       (write-char (string-ref s (+ i 1)) out)
                       (loop (+ i 2)))
                      (else (write-char (string-ref s i) out)
                            (loop (+ i 1))))))
            s)))

    (define (percent-decode-bytes s)
      (let ((out (open-output-bytevector)))
        (define (hex c)
          (let ((i (char->integer c)))
            (cond ((and (>= i 48) (<= i 57)) (- i 48))
                  ((and (>= i 65) (<= i 70)) (- i 55))
                  ((and (>= i 97) (<= i 102)) (- i 87))
                  (else #f))))
        (let loop ((i 0))
          (if (>= i (string-length s))
              (get-output-bytevector out)
              (let ((c (string-ref s i)))
                (if (and (char=? c #\%)
                         (< (+ i 2) (string-length s))
                         (hex (string-ref s (+ i 1)))
                         (hex (string-ref s (+ i 2))))
                    (begin
                      (write-u8 (+ (* 16 (hex (string-ref s (+ i 1))))
                                   (hex (string-ref s (+ i 2))))
                                out)
                      (loop (+ i 3)))
                    (begin
                      (write-bytevector (string->utf8 (string c)) out)
                      (loop (+ i 1)))))))))

    ;; RFC 2231: name*=charset'lang'%XX, name*0=..., name*1*=...
    ;; raw: list of (name . value) as written; returns them combined
    (define (combine-rfc2231 raw)
      (let loop ((raw raw) (acc '()))
        (if (null? raw)
            (reverse acc)
            (let* ((name (caar raw))
                   (star (string-index-of name #\* 0)))
              (if (not star)
                  (loop (cdr raw)
                        (if (assoc name acc) acc (cons (car raw) acc)))
                  (let* ((base (substring name 0 star))
                         (sections (filter-sections base raw))
                         (value (decode-sections sections)))
                    ;; the extended form wins over a plain one
                    (loop (remove-base base (cdr raw))
                          (cons (cons base value)
                                (remove-base base acc)))))))))

    ;; ((index extended? value) ...) of base's sections, sorted
    (define (filter-sections base raw)
      (let loop ((raw raw) (acc '()))
        (if (null? raw)
            (sort-sections acc)
            (let* ((name (caar raw))
                   (star (string-index-of name #\* 0)))
              (if (and star (string=? (substring name 0 star) base))
                  (let* ((rest (substring name
                                          (+ star 1)
                                          (string-length name)))
                         (ext? (and (> (string-length rest) 0)
                                    (char=?
                                     (string-ref rest
                                                 (- (string-length rest) 1))
                                     #\*)))
                         (num (if ext?
                                  (substring rest 0
                                             (- (string-length rest) 1))
                                  rest))
                         (index (if (string=? num "")
                                    0
                                    (or (string->number num) 0)))
                         ;; name* alone (no section number) is extended
                         (ext? (or ext? (string=? rest ""))))
                    (loop (cdr raw) (cons (list index ext? (cdar raw)) acc)))
                  (loop (cdr raw) acc))))))

    (define (sort-sections l)
      ;; insertion sort: few sections
      (let insert-all ((l l) (sorted '()))
        (if (null? l)
            sorted
            (insert-all (cdr l)
                        (let ins ((s sorted))
                          (cond ((null? s) (list (car l)))
                                ((< (caar l) (caar s)) (cons (car l) s))
                                (else (cons (car s) (ins (cdr s))))))))))

    (define (decode-sections sections)
      (let* ((first (and (pair? sections) (car sections)))
             (charset #f)
             (bytes (open-output-bytevector)))
        (for-each (lambda (sec)
                    (let ((ext? (cadr sec))
                          (v (caddr sec)))
                      (if ext?
                          (let* ((v (if
                                     (and (eq? sec first)
                                          (string-index-of v #\' 0))
                                     (let*
                                         ((q1 (string-index-of v #\' 0))
                                          (q2
                                           (string-index-of v #\' (+ q1 1))))
                                       (set! charset (substring v 0 q1))
                                       (if
                                        q2
                                        (substring v
                                                   (+ q2 1)
                                                   (string-length v))
                                        (substring v
                                                   (+ q1 1)
                                                   (string-length v))))
                                     v)))
                            (write-bytevector (percent-decode-bytes v) bytes))
                          (write-bytevector (string->utf8 v) bytes))))
                  sections)
        (bytevector->string/charset (get-output-bytevector bytes)
                                    (if (and charset (charset-known? charset))
                                        charset
                                        'auto))))

    (define (remove-base base l)
      (let loop ((l l) (acc '()))
        (cond ((null? l) (reverse acc))
              ((let* ((name (caar l))
                      (star (string-index-of name #\* 0)))
                 (string=? (if star (substring name 0 star) name) base))
               (loop (cdr l) acc))
              (else (loop (cdr l) (cons (car l) acc))))))

    (define (parse-header-parameters s)
      "Syntax: (parse-header-parameters string)
Library: (scm mime)
Description: Parses a header value with parameters, such as Content-Type
  or Content-Disposition, and returns (value . params): value is the
  part before the first ; in lower case, params a list of (name . value)
  pairs with names in lower case and values unquoted. RFC 2231 extended
  and continued parameters (filename*=UTF-8''%C3%A4.pdf, name*0=...) are
  joined and decoded, and encoded words in quoted values, which many
  mailers write, are decoded too.
Example:
  (parse-header-parameters \"text/plain; charset=\\\"UTF-8\\\"; format=flowed\")
  => (\"text/plain\" (\"charset\" . \"UTF-8\") (\"format\" . \"flowed\"))
  (parse-header-parameters \"attachment; filename*=UTF-8''%C3%A4.pdf\")
  => (\"attachment\" (\"filename\" . \"ä.pdf\"))"
      (let* ((pieces (split-params s))
             (value (string-downcase (trim (car pieces))))
             (raw (let loop ((ps (cdr pieces))
                             (acc '()))
                    (if (null? ps)
                        (reverse acc)
                        (let ((eq (string-index-of (car ps) #\= 0)))
                          (if eq
                              (loop (cdr ps)
                                    (cons
                                     (cons
                                      (string-downcase
                                       (trim (substring (car ps) 0 eq)))
                                      (unquote-string
                                       (substring (car ps)
                                                  (+ eq 1)
                                                  (string-length (car ps)))))
                                     acc))
                              (loop (cdr ps) acc)))))))
        (cons value
              (map (lambda (p)
                     (if (and (not (string-index-of (car p) #\* 0))
                              (string-contains* (cdr p) "=?"))
                         (cons (car p) (decode-encoded-words (cdr p)))
                         p))
                   (combine-rfc2231 raw)))))

    ;; --- addresses ----------------------------------------------------

    ;; Splits an address list at top-level commas and semicolons (Outlook
    ;; writes ;), outside quotes, comments and angle brackets. A group's
    ;; "name:" is dropped.
    (define (split-addresses s)
      (let ((n (string-length s)))
        (let loop
            ((i 0) (start 0) (quoted? #f) (depth 0) (angle? #f) (acc '()))
          (define (piece) (substring s start i))
          (cond ((= i n) (reverse (cons (piece) acc)))
                (else (let ((c (string-ref s i)))
                        (cond ((and quoted? (char=? c #\\))
                               (loop (min n (+ i 2))
                                     start
                                     quoted?
                                     depth
                                     angle?
                                     acc))
                              (quoted? (loop (+ i 1)
                                             start
                                             (not (char=? c #\"))
                                             depth
                                             angle?
                                             acc))
                              ((char=? c #\")
                               (loop (+ i 1) start #t depth angle? acc))
                              ((char=? c #\()
                               (loop (+ i 1) start #f (+ depth 1) angle? acc))
                              ((and (char=? c #\)) (> depth 0))
                               (loop (+ i 1) start #f (- depth 1) angle? acc))
                              ((> depth 0)
                               (loop (+ i 1) start #f depth angle? acc))
                              ((char=? c #\<)
                               (loop (+ i 1) start #f depth #t acc))
                              ((char=? c #\>)
                               (loop (+ i 1) start #f depth #f acc))
                              (angle? (loop (+ i 1)
                                            start
                                            #f
                                            depth
                                            angle?
                                            acc))
                              ((or (char=? c #\,) (char=? c #\;))
                               (loop (+ i 1)
                                     (+ i 1)
                                     #f
                                     depth
                                     #f
                                     (cons (piece) acc)))
                              ;; group name: "Team: a@b, c@d;"
                              ((and (char=? c #\:)
                                    (not
                                     (string-index-of (substring s start i)
                                                      #\@
                                                      0)))
                               (loop (+ i 1) (+ i 1) #f depth #f acc))
                              (else (loop (+ i 1)
                                          start
                                          #f
                                          depth
                                          angle?
                                          acc)))))))))

    ;; Removes comments, returning (text . comments).
    (define (strip-comments s)
      (let ((text (open-output-string))
            (comment (open-output-string)))
        (let loop ((i 0) (depth 0) (quoted? #f))
          (if (= i (string-length s))
              (cons (get-output-string text)
                    (trim (get-output-string comment)))
              (let ((c (string-ref s i)))
                (cond ((and quoted?
                            (char=? c #\\)
                            (< (+ i 1) (string-length s)))
                       (write-char c text)
                       (write-char (string-ref s (+ i 1)) text)
                       (loop (+ i 2) depth quoted?))
                      (quoted? (write-char c text)
                               (loop (+ i 1) depth (not (char=? c #\"))))
                      ((and (= depth 0) (char=? c #\"))
                       (write-char c text)
                       (loop (+ i 1) depth #t))
                      ((char=? c #\()
                       (when (> depth 0) (write-char c comment))
                       (loop (+ i 1) (+ depth 1) #f))
                      ((and (char=? c #\)) (> depth 0))
                       (when (> depth 1) (write-char c comment))
                       (loop (+ i 1) (- depth 1) #f))
                      ((> depth 0)
                       (write-char c comment)
                       (loop (+ i 1) depth #f))
                      (else (write-char c text) (loop (+ i 1) depth #f))))))))

    (define (clean-address a)
      (let* ((a (trim a))
             (a (if (string-prefix-ci? "mailto:" a)
                    (substring a 7 (string-length a))
                    a))
             (n (string-length a)))
        (if (and (>= n 2)
                 (memv (string-ref a 0) '(#\' #\"))
                 (char=? (string-ref a 0) (string-ref a (- n 1))))
            (trim (substring a 1 (- n 1)))
            a)))

    (define (clean-name s)
      (let* ((s (trim s))
             (s (unquote-string s))
             (s (if (string-contains* s "=?") (decode-encoded-words s) s))
             (s (collapse-spaces s))
             (n (string-length s)))
        ;; 'Name' as some clients write it
        (if (and (>= n 2)
                 (char=? (string-ref s 0) #\')
                 (char=? (string-ref s (- n 1)) #\'))
            (trim (substring s 1 (- n 1)))
            s)))

    (define (parse-one-address piece)
      (let ((lt (let loop ((i 0) (quoted? #f))
                  (cond ((= i (string-length piece)) #f)
                        ((char=? (string-ref piece i) #\")
                         (loop (+ i 1) (not quoted?)))
                        ((and (not quoted?) (char=? (string-ref piece i) #\<))
                         i)
                        (else (loop (+ i 1) quoted?))))))
        (if lt
            (let* ((gt (or (string-index-of piece #\> lt)
                           (string-length piece)))
                   (addr (clean-address (substring piece (+ lt 1) gt)))
                   (name (clean-name (car
                                      (strip-comments
                                       (substring piece 0 lt))))))
              (cons (if (string=? name "") #f name) addr))
            (let* ((sc (strip-comments piece))
                   (addr (clean-address (collapse-spaces (car sc))))
                   (name (clean-name (cdr sc))))
              (cond ((string-index-of addr #\@ 0)
                     (cons (if (string=? name "") #f name) addr))
                    ;; no address at all: only a name
                    (else (cons (clean-name
                                 (string-append (car sc) " " (cdr sc)))
                                #f)))))))

    (define (parse-address-list s)
      "Syntax: (parse-address-list string)
Library: (scm mime)
Description: Parses an address header value (From, To, Cc, Reply-To ...)
  and returns a list of (name . address) pairs in order. name is the
  display name, unquoted and with encoded words decoded, or #f; address
  is the addr-spec as written (case kept), or #f when an entry has only a
  name. Groups (\"team: a@x, b@y;\"), comments, Outlook's ; separator,
  quoted and unquoted \"Last, First\" names are handled.
Example:
  (parse-address-list \"\\\"Muster, Anna\\\" <anna@example.ch>, bob@example.ch (Bob)\")
  => ((\"Muster, Anna\" . \"anna@example.ch\") (\"Bob\" . \"bob@example.ch\"))"
      (let* ((pieces (filter-blank (split-addresses s)))
             (parsed (map parse-one-address pieces)))
        ;; Last, First <a@b> without quotes: join a name-only entry to the
        ;; entry that follows it
        (let loop ((l parsed) (acc '()))
          (cond ((null? l) (reverse acc))
                ((and (not (cdar l)) (pair? (cdr l)) (cdadr l) (car (cadr l)))
                 (loop (cddr l)
                       (cons (cons (string-append (caar l)
                                                  ", "
                                                  (car (cadr l)))
                                   (cdadr l))
                             acc)))
                ((and (not (cdar l))
                      (or (not (caar l)) (string=? (caar l) "")))
                 (loop (cdr l) acc))
                (else (loop (cdr l) (cons (car l) acc)))))))

    (define (filter-blank l)
      (let loop ((l l) (acc '()))
        (cond ((null? l) (reverse acc))
              ((string=? (trim (car l)) "") (loop (cdr l) acc))
              (else (loop (cdr l) (cons (car l) acc))))))

    (define (parse-message-ids s)
      "Syntax: (parse-message-ids string)
Library: (scm mime)
Description: Returns the message ids in a Message-ID, In-Reply-To or
  References header value as a list of strings without the angle
  brackets. Without any <...>, the value's words are taken.
Example:
  (parse-message-ids \"<a@x> <b@y>\") => (\"a@x\" \"b@y\")"
      (let loop ((i 0) (acc '()))
        (let ((lt (string-index-of s #\< i)))
          (if lt
              (let ((gt (string-index-of s #\> lt)))
                (if gt
                    (loop (+ gt 1)
                          (let ((id (trim (substring s (+ lt 1) gt))))
                            (if (string=? id "") acc (cons id acc))))
                    (reverse acc)))
              (if (null? acc)
                  (filter-blank (split-words s))
                  (reverse acc))))))

    (define (split-words s)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((ws? (string-ref s i))
               (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
              (else (loop (+ i 1) start acc)))))

    ;; --- dates --------------------------------------------------------

    (define (parse-mail-date s)
      "Syntax: (parse-mail-date string)
Library: (scm mime)
Description: Parses the date of a Date or Received header and returns
  Unix seconds, or #f. Folding, tabs, comments such as (CET) and a
  missing zone (read as UTC) are accepted; for Received, the date after
  the last ; is used. ISO 8601 dates are accepted as well.
Example:
  (parse-mail-date \"Tue, 1 Dec 2026 09:15:00 +0100 (CET)\") => 1796112900"
      (and (string? s)
           (let* ((s (let ((semi (let loop ((i (- (string-length s) 1)))
                                   (cond ((< i 0) #f)
                                         ((char=? (string-ref s i) #\;) i)
                                         (else (loop (- i 1)))))))
                       (if semi
                           (substring s (+ semi 1) (string-length s))
                           s)))
                  (s (collapse-spaces (car (strip-comments s))))
                  (words (filter-blank (split-words s)))
                  ;; the weekday is optional
                  (n (length (if (and (pair? words)
                                      (char=?
                                       (string-ref
                                        (car words)
                                        (- (string-length (car words)) 1))
                                       #\,))
                                 (cdr words)
                                 words)))
                  (s (if (= n 4) (string-append s " +0000") s)))
             (or (parse-rfc822 s) (guard (e (else #f)) (parse-iso8601 s))))))

    ;; --- the part tree ----------------------------------------------

    (define-record-type mime-part
      (make-mime-part headers content-type params body parts message)
      mime-part?
      (headers mime-part-headers)
      (content-type mime-part-content-type)
      (params mime-part-parameters)
      (body mime-part-body)
      (parts mime-part-parts)
      (message mime-part-message))

    (define (mime-part-header-all part name)
      "Syntax: (mime-part-header-all part name)
Library: (scm mime)
Description: Returns the raw values of all header fields named name (case
  ignored) of part, in order, as a list of strings (Received headers come
  several times).
Example:
  (mime-part-header-all msg \"received\") => (\"from a ...\" \"from b ...\")"
      (let ((name (string-downcase name)))
        (let loop ((h (mime-part-headers part))
                   (acc '()))
          (cond ((null? h) (reverse acc))
                ((string=? (caar h) name) (loop (cdr h) (cons (cdar h) acc)))
                (else (loop (cdr h) acc))))))

    (define (mime-part-header part name)
      "Syntax: (mime-part-header part name)
Library: (scm mime)
Description: Returns the value of the first header field named name (case
  ignored) of part with encoded words decoded and white space collapsed,
  or #f if there is none. Use mime-part-headers for raw values.
Example:
  (mime-part-header msg \"Subject\") => \"Grüße aus Zürich\""
      (let ((all (mime-part-header-all part name)))
        (and (pair? all) (collapse-spaces (decode-encoded-words (car all))))))

    (define (mime-part-multipart? part)
      "Syntax: (mime-part-multipart? part)
Library: (scm mime)
Description: Returns #t if part is a multipart/* part with child parts
  (mime-part-parts), #f if it is a leaf with a body.
Example:
  (mime-part-multipart? msg) => #t"
      (and (not (mime-part-body part)) #t))

    (define (mime-part-parameter part name)
      "Syntax: (mime-part-parameter part name)
Library: (scm mime)
Description: Returns the value of the Content-Type parameter name (lower
  case) of part, or #f.
Example:
  (mime-part-parameter part \"charset\") => \"utf-8\""
      (let ((p (assoc name (mime-part-parameters part)))) (and p (cdr p))))

    (define (mime-part-charset part)
      "Syntax: (mime-part-charset part)
Library: (scm mime)
Description: Returns the charset parameter of part's Content-Type in
  lower case, or #f.
Example:
  (mime-part-charset part) => \"iso-8859-1\""
      (let ((cs (mime-part-parameter part "charset")))
        (and cs (string-downcase (trim cs)))))

    (define (disposition-params part)
      (let ((d (assoc "content-disposition" (mime-part-headers part))))
        (and d (parse-header-parameters (cdr d)))))

    (define (mime-part-disposition part)
      "Syntax: (mime-part-disposition part)
Library: (scm mime)
Description: Returns the Content-Disposition of part in lower case
  (\"inline\" or \"attachment\" usually), or #f if it has none.
Example:
  (mime-part-disposition part) => \"attachment\""
      (let ((d (disposition-params part)))
        (and d (not (string=? (car d) "")) (car d))))

    ;; the last path component: some mailers send C:\dir\x.pdf
    (define (base-file-name s)
      (let loop ((i (- (string-length s) 1)))
        (cond ((< i 0) s)
              ((memv (string-ref s i) '(#\/ #\\))
               (substring s (+ i 1) (string-length s)))
              (else (loop (- i 1))))))

    (define (mime-part-filename part)
      "Syntax: (mime-part-filename part)
Library: (scm mime)
Description: Returns the file name of part, from the Content-Disposition
  filename parameter or else the Content-Type name parameter, decoded
  and without any directory, or #f.
Example:
  (mime-part-filename part) => \"Offerte 2026.pdf\""
      (let* ((d (disposition-params part))
             (f (or (and d
                         (let ((p (assoc "filename" (cdr d))))
                           (and p (cdr p))))
                    (mime-part-parameter part "name"))))
        (and f
             (let ((f (trim (base-file-name f))))
               (and (not (string=? f "")) f)))))

    (define (mime-part-content-id part)
      "Syntax: (mime-part-content-id part)
Library: (scm mime)
Description: Returns the Content-ID of part without angle brackets (what
  cid: URLs in an HTML body refer to), or #f.
Example:
  (mime-part-content-id part) => \"image001.png@01DA\""
      (let ((all (mime-part-header-all part "content-id")))
        (and (pair? all)
             (let ((ids (parse-message-ids (car all))))
               (and (pair? ids) (car ids))))))

    (define (text-charset part)
      (let ((cs (mime-part-charset part)))
        (cond ((not cs) 'auto)
              ((member cs '("us-ascii" "ascii")) 'auto)
              ;; mail readers read latin-1 as its superset windows-1252
              ((member cs '("iso-8859-1" "latin1" "iso_8859-1"))
               "windows-1252")
              ((charset-known? cs) cs)
              (else 'auto))))

    (define (mime-part-text part)
      "Syntax: (mime-part-text part)
Library: (scm mime)
Description: Returns the body of the leaf part decoded as text with its
  charset (none, us-ascii and unknown charsets: UTF-8 if the bytes are
  valid UTF-8, else windows-1252; iso-8859-1 is read as windows-1252),
  with CRLF line ends turned into LF. Returns #f for a multipart part.
Example:
  (mime-part-text part) => \"Grüezi\\n\""
      (let ((body (mime-part-body part)))
        (and body
             (remove-cr (bytevector->string/charset body
                                                    (text-charset part))))))

    (define (remove-cr s)
      (if (not (string-index-of s #\return 0))
          s
          (let ((out (open-output-string)))
            (let loop ((i 0))
              (if (= i (string-length s))
                  (get-output-string out)
                  (let ((c (string-ref s i)))
                    (cond ((and (char=? c #\return)
                                (< (+ i 1) (string-length s))
                                (char=? (string-ref s (+ i 1)) #\newline))
                           (loop (+ i 1)))
                          ((char=? c #\return)
                           (write-char #\newline out)
                           (loop (+ i 1)))
                          (else (write-char c out) (loop (+ i 1))))))))))

    (define (mime-part-for-each proc part)
      "Syntax: (mime-part-for-each proc part)
Library: (scm mime)
Description: Calls proc on part and on all parts below it, depth first,
  in order. The parts of a message/rfc822 part's own message are not
  visited (see mime-part-message).
Example:
  (mime-part-for-each (lambda (p) (display (mime-part-content-type p))) msg)"
      (proc part)
      (for-each (lambda (p) (mime-part-for-each proc p))
                (mime-part-parts part)))

    ;; --- parsing bytes ----------------------------------------------

    ;; Finds the end of the header block in bv[start, end): returns the
    ;; header end and the body start.
    (define (find-header-end bv start end)
      (let loop ((i start))
        (let ((lf (let scan ((j i))
                    (cond ((>= j end) #f)
                          ((= (bytevector-u8-ref bv j) 10) j)
                          (else (scan (+ j 1)))))))
          (cond ((not lf) (values end end))
                ;; an empty line: LF alone or CR LF
                ((or (= lf i)
                     (and (= lf (+ i 1)) (= (bytevector-u8-ref bv i) 13)))
                 (values i (+ lf 1)))
                (else (loop (+ lf 1)))))))

    (define (decode-transfer cte bytes)
      (cond ((string=? cte "base64") (base64-decode/lenient bytes))
            ((string=? cte "quoted-printable")
             (quoted-printable-decode bytes))
            (else bytes)))

    ;; Returns the list of (start . end) ranges of the parts of a multipart
    ;; body in bv[start, end), or #f if the boundary does not occur.
    (define (split-multipart bv start end boundary)
      (let* ((delim (string->utf8 (string-append "--" boundary)))
             (dn (bytevector-length delim)))
        (define (delim-at? i)
          (and (<= (+ i dn) end)
               (let loop ((k 0))
                 (or (= k dn)
                     (and (= (bytevector-u8-ref bv (+ i k))
                             (bytevector-u8-ref delim k))
                          (loop (+ k 1)))))))
        (define (line-end-after i) ; index after the line's LF
          (let loop ((j i))
            (cond ((>= j end) end)
                  ((= (bytevector-u8-ref bv j) 10) (+ j 1))
                  (else (loop (+ j 1))))))
        ;; the content before a delimiter at i ends before its line break
        (define (content-end i from)
          (cond ((and (>= (- i 2) from)
                      (= (bytevector-u8-ref bv (- i 1)) 10)
                      (= (bytevector-u8-ref bv (- i 2)) 13))
                 (- i 2))
                ((and (>= (- i 1) from) (= (bytevector-u8-ref bv (- i 1)) 10))
                 (- i 1))
                (else i)))
        (let loop ((i start) (part-start #f) (acc '()))
          (cond ((>= i end)
                 (cond ((not part-start) (and (pair? acc) (reverse acc)))
                       (else (reverse (cons (cons part-start end) acc)))))
                ((delim-at? i)
                 (let* ((after (+ i dn))
                        (close? (and (< (+ after 1) end)
                                     (= (bytevector-u8-ref bv after) 45)
                                     (= (bytevector-u8-ref bv (+ after 1))
                                        45)))
                        (acc (if part-start
                                 (cons (cons part-start
                                             (content-end i part-start))
                                       acc)
                                 acc)))
                   (if close?
                       (reverse acc)
                       (let ((next (line-end-after after)))
                         (loop next next acc)))))
                (else
                 ;; on to the start of the next line
                 (let ((next (line-end-after i)))
                   (loop next part-start acc)))))))

    (define (parse-part bv start end default-type)
      (let-values (((hend bstart) (find-header-end bv start end)))
        (let* ((headers (parse-headers (bytevector->string/charset bv
                                                                   'auto
                                                                   start
                                                                   hend)))
               (ct-raw (assoc "content-type" headers))
               (ct (if ct-raw
                       (parse-header-parameters (cdr ct-raw))
                       (list default-type)))
               (type (if (or (string=? (car ct) "")
                             (not (string-index-of (car ct) #\/ 0)))
                         default-type
                         (car ct)))
               (params (cdr ct))
               (cte-raw (assoc "content-transfer-encoding" headers))
               (cte (if cte-raw
                        (string-downcase (trim (cdr cte-raw)))
                        "7bit")))
          (cond ((and (string-prefix-ci? "multipart/" type)
                      (assoc "boundary" params))
                 (let ((ranges (split-multipart
                                bv
                                bstart
                                end
                                (cdr (assoc "boundary" params))))
                       (child-type (if (string=? type "multipart/digest")
                                       "message/rfc822"
                                       "text/plain")))
                   (if ranges
                       (make-mime-part headers type params #f
                                       (map
                                        (lambda (r)
                                          (parse-part bv
                                                      (car r)
                                                      (cdr r)
                                                      child-type))
                                        ranges)
                                       #f)
                       ;; boundary missing: the body as text
                       (make-mime-part headers "text/plain" params
                                       (bytevector-copy bv bstart end)
                                       '()
                                       #f))))
                ((string-prefix-ci? "multipart/" type)
                 (make-mime-part headers "text/plain" params
                                 (bytevector-copy bv bstart end)
                                 '()
                                 #f))
                (else (let
                          ((body (decode-transfer
                                  cte
                                  (bytevector-copy bv bstart end))))
                        (make-mime-part
                         headers
                         type
                         params
                         body
                         '()
                         (and (string=? type "message/rfc822")
                              (parse-part body 0
                                          (bytevector-length body)
                                          "text/plain")))))))))

    (define (parse-mime-message x)
      "Syntax: (parse-mime-message bytevector-or-string)
Library: (scm mime)
Description: Parses an e-mail message (RFC 5322 with MIME, as in an .eml
  file; a string is taken as UTF-8) and returns its root part. Leaf parts
  carry their body with the transfer encoding (base64, quoted-printable)
  removed, multipart parts their child parts, message/rfc822 parts also
  the parsed inner message (mime-part-message). Header values stay raw;
  mime-part-header decodes them.
Example:
  (define msg (parse-mime-message (read-file-bytes \"mail.eml\")))
  (mime-part-header msg \"subject\")   => \"Offerte\"
  (mime-part-content-type msg)       => \"multipart/mixed\""
      (let ((bv (if (string? x) (string->utf8 x) x)))
        (parse-part bv 0 (bytevector-length bv) "text/plain")))

    ;; --- the message as a reader sees it ------------------------------

    (define (leaf-attachment? part)
      (let ((type (mime-part-content-type part))
            (disp (mime-part-disposition part)))
        (or (equal? disp "attachment")
            (string=? type "message/rfc822")
            (and (mime-part-filename part) (not (equal? disp "inline")))
            (and (mime-part-filename part)
                 (not (member type '("text/plain" "text/html"))))
            (not (member type '("text/plain" "text/html"))))))

    ;; The parts that make up the readable body: a list of leaf parts.
    ;; prefer: "text/plain" or "text/html", the choice in alternatives.
    (define (body-parts part prefer)
      (cond ((not (mime-part-multipart? part))
             (if (leaf-attachment? part) '() (list part)))
            ((string=? (mime-part-content-type part) "multipart/alternative")
             (let* ((kids (mime-part-parts part))
                    (choices (map (lambda (k) (body-parts k prefer)) kids))
                    (has (lambda (ps type)
                           (let loop ((ps ps))
                             (and (pair? ps)
                                  (or (string=?
                                       (mime-part-content-type (car ps))
                                       type)
                                      (loop (cdr ps)))))))
                    (best (or (let loop ((cs choices))
                                (cond ((null? cs) #f)
                                      ((has (car cs) prefer) (car cs))
                                      (else (loop (cdr cs)))))
                              ;; else the last non-empty one (the richest)
                              (let loop ((cs (reverse choices)))
                                (cond ((null? cs) '())
                                      ((pair? (car cs)) (car cs))
                                      (else (loop (cdr cs))))))))
               best))
            ((string=? (mime-part-content-type part) "multipart/related")
             (if (pair? (mime-part-parts part))
                 (body-parts (car (mime-part-parts part)) prefer)
                 '()))
            (else (apply append
                         (map (lambda (k) (body-parts k prefer))
                              (mime-part-parts part))))))

    (define (part->text part)
      (let ((t (mime-part-text part)))
        (if (string=? (mime-part-content-type part) "text/html")
            (html->text t)
            t)))

    (define (join-texts texts)
      (let loop ((ts texts) (acc ""))
        (cond ((null? ts) acc)
              ((string=? (trim (car ts)) "") (loop (cdr ts) acc))
              ((string=? acc "") (loop (cdr ts) (car ts)))
              (else (loop (cdr ts) (string-append acc "\n\n" (car ts)))))))

    (define (mime-message-text-body msg)
      "Syntax: (mime-message-text-body msg)
Library: (scm mime)
Description: Returns the readable text of the message msg (a part from
  parse-mime-message): of each multipart/alternative the text/plain
  version is taken if there is one, else the HTML turned into text with
  html->text; the inline text parts of a multipart/mixed are joined with
  blank lines; attachments are left out. Returns \"\" if there is no text.
Example:
  (mime-message-text-body msg) => \"Hallo Anna\\n\\nAnbei die Offerte.\\n\""
      (join-texts (map part->text (body-parts msg "text/plain"))))

    (define (mime-message-html-body msg)
      "Syntax: (mime-message-html-body msg)
Library: (scm mime)
Description: Returns the HTML body of the message msg as a string (the
  first text/html part that is not an attachment, as chosen from
  alternatives), or #f if the message has none.
Example:
  (mime-message-html-body msg) => \"<html>...</html>\""
      (let loop ((ps (body-parts msg "text/html")))
        (cond ((null? ps) #f)
              ((string=? (mime-part-content-type (car ps)) "text/html")
               (mime-part-text (car ps)))
              (else (loop (cdr ps))))))

    (define (mime-message-attachments msg)
      "Syntax: (mime-message-attachments msg)
Library: (scm mime)
Description: Returns the attachments of the message msg as a list of
  leaf parts, in order: parts marked as attachment, parts with a file
  name, parts that are not text (images of an HTML body included) and
  attached messages (message/rfc822, with mime-part-message). The text
  and HTML versions of the body are not attachments.
Example:
  (map mime-part-filename (mime-message-attachments msg))
  => (\"Offerte.pdf\" \"image001.png\")"
      (let loop ((part msg) (in-alternative? #f))
        (cond ((not (mime-part-multipart? part))
               (if (leaf-attachment? part)
                   (if (and in-alternative?
                            (not (equal? (mime-part-disposition part)
                                         "attachment"))
                            (not (mime-part-filename part)))
                       '() ; e.g. a text/calendar alternative
                       (list part))
                   '()))
              (else (apply append
                           (map (lambda (k)
                                  (loop
                                   k
                                   (or (string=? (mime-part-content-type part)
                                                 "multipart/alternative")
                                       (and
                                        in-alternative?
                                        (not
                                         (string=?
                                          (mime-part-content-type part)
                                          "multipart/mixed"))))))
                                (mime-part-parts part)))))))

    (define (mime-message-addresses msg name)
      "Syntax: (mime-message-addresses msg name)
Library: (scm mime)
Description: Returns the addresses of the header fields named name (such
  as \"from\", \"to\", \"cc\", \"bcc\", \"reply-to\") of msg as a list of
  (display-name . address) pairs, from all fields of that name, as
  parse-address-list gives them.
Example:
  (mime-message-addresses msg \"to\") => ((\"Anna Muster\" . \"anna@example.ch\"))"
      (apply append (map parse-address-list (mime-part-header-all msg name))))

    (define (mime-message-date msg)
      "Syntax: (mime-message-date msg)
Library: (scm mime)
Description: Returns the Date of the message msg as Unix seconds, or #f
  if it has none or it cannot be read.
Example:
  (mime-message-date msg) => 1796112900"
      (let ((d (mime-part-header-all msg "date")))
        (and (pair? d) (parse-mail-date (car d)))))))
