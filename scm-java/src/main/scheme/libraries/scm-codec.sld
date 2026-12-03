;; (scm codec) — the content transfer encodings of MIME: quoted-printable
;; (RFC 2045, and the Q encoding of RFC 2047 header words) and a base64
;; decoder that takes text as mail carries it, broken into lines.
;;
;; The decoders are forgiving, as mail readers are: a malformed escape is
;; kept as it is, characters outside the base64 alphabet are skipped and
;; missing padding is supplied.
(define-library (scm codec)
  (import (scheme base)
          (scm crypto))
  (export base64-decode/lenient
          quoted-printable-decode
          quoted-printable-encode)
  (begin

    (define (hex-value b)
      (cond ((and (>= b 48) (<= b 57)) (- b 48))
            ((and (>= b 65) (<= b 70)) (- b 55))
            ((and (>= b 97) (<= b 102)) (- b 87))
            (else #f)))

    (define (->bytes x)
      (cond ((bytevector? x) x)
            ((string? x) (string->utf8 x))
            (else (error "expected a string or bytevector" x))))

    (define (space-or-tab? b) (or (= b 32) (= b 9)))

    (define (quoted-printable-decode x . options)
      "Syntax: (quoted-printable-decode string-or-bytevector ['header])
Library: (scm codec)
Description: Decodes quoted-printable text (RFC 2045) and returns the
  bytes as a bytevector; decode them with the part's charset. =XX
  becomes the byte XX, a soft line break (= at the end of a line) is
  removed, and white space at the end of a line is dropped. A malformed
  escape is kept as it is. With 'header, the Q encoding of RFC 2047
  encoded words is decoded, where _ stands for a space.
Example:
  (utf8->string (quoted-printable-decode \"Gr=C3=BC=C3=9Fe, =\\r\\nWelt\"))
  => \"Grüße, Welt\"
  (utf8->string (quoted-printable-decode \"a_b=3F\" 'header)) => \"a b?\""
      (let* ((bv (->bytes x))
             (n (bytevector-length bv))
             (header? (memq 'header options))
             (out (open-output-bytevector)))
        ;; index of the end of trailing blanks starting at i, if only
        ;; blanks follow up to the end of the line
        (define (blank-run-to-eol i)
          (let loop ((j i))
            (cond ((= j n) j)
                  ((space-or-tab? (bytevector-u8-ref bv j)) (loop (+ j 1)))
                  ((or (= (bytevector-u8-ref bv j) 13)
                       (= (bytevector-u8-ref bv j) 10))
                   j)
                  (else #f))))
        (let loop ((i 0))
          (if (>= i n)
              (get-output-bytevector out)
              (let ((b (bytevector-u8-ref bv i)))
                (cond ((= b 61) ; =
                       (let ((h1 (and (< (+ i 1) n)
                                      (hex-value
                                       (bytevector-u8-ref bv (+ i 1)))))
                             (h2 (and (< (+ i 2) n)
                                      (hex-value
                                       (bytevector-u8-ref bv (+ i 2))))))
                         (cond ((and h1 h2)
                                (write-u8 (+ (* h1 16) h2) out)
                                (loop (+ i 3)))
                               ;; soft line break, blanks before it allowed
                               ((blank-run-to-eol (+ i 1))
                                =>
                                (lambda (j)
                                  (cond
                                   ((= j n) (loop j))
                                   ((and
                                     (= (bytevector-u8-ref bv j) 13)
                                     (< (+ j 1) n)
                                     (= (bytevector-u8-ref bv (+ j 1)) 10))
                                    (loop (+ j 2)))
                                   (else (loop (+ j 1))))))
                               (else (write-u8 b out) (loop (+ i 1))))))
                      ((and header? (= b 95)) ; _
                       (write-u8 32 out)
                       (loop (+ i 1)))
                      ((and (space-or-tab? b) (not header?))
                       ;; trailing white space before a line end is dropped
                       (let ((j (blank-run-to-eol i)))
                         (if j
                             (loop j)
                             (begin
                               (write-u8 b out)
                               (loop (+ i 1))))))
                      (else (write-u8 b out) (loop (+ i 1)))))))))

    (define hex-chars "0123456789ABCDEF")

    (define (quoted-printable-encode x . options)
      "Syntax: (quoted-printable-encode string-or-bytevector ['binary])
Library: (scm codec)
Description: Encodes bytes (a string is taken as UTF-8) as
  quoted-printable text (RFC 2045) with lines of at most 76 characters,
  and returns the string. Line breaks in the input are kept as CRLF line
  breaks; with 'binary, CR and LF bytes are encoded as =0D and =0A
  instead. Space and tab at the end of a line are encoded.
Example:
  (quoted-printable-encode \"Grüße\") => \"Gr=C3=BC=C3=9Fe\""
      (let* ((bv (->bytes x))
             (n (bytevector-length bv))
             (binary? (memq 'binary options))
             (out (open-output-string))
             (col 0))
        (define (emit s)
          (when (> (+ col (string-length s)) 75)
            (write-string "=\r\n" out)
            (set! col 0))
          (write-string s out)
          (set! col (+ col (string-length s))))
        (define (escape b)
          (string #\=
                  (string-ref hex-chars (quotient b 16))
                  (string-ref hex-chars (remainder b 16))))
        (define (line-end-at? i)
          (or (= i n)
              (= (bytevector-u8-ref bv i) 10)
              (and (= (bytevector-u8-ref bv i) 13)
                   (< (+ i 1) n)
                   (= (bytevector-u8-ref bv (+ i 1)) 10))))
        (let loop ((i 0))
          (if (>= i n)
              (get-output-string out)
              (let ((b (bytevector-u8-ref bv i)))
                (cond ((and (not binary?)
                            (= b 13)
                            (< (+ i 1) n)
                            (= (bytevector-u8-ref bv (+ i 1)) 10))
                       (write-string "\r\n" out)
                       (set! col 0)
                       (loop (+ i 2)))
                      ((and (not binary?) (= b 10))
                       (write-string "\r\n" out)
                       (set! col 0)
                       (loop (+ i 1)))
                      ((and (space-or-tab? b)
                            (or binary? (not (line-end-at? (+ i 1))))
                            (not (= (+ i 1) n)))
                       (emit (string (integer->char b)))
                       (loop (+ i 1)))
                      ((and (>= b 33) (<= b 126) (not (= b 61)))
                       (emit (string (integer->char b)))
                       (loop (+ i 1)))
                      (else (emit (escape b)) (loop (+ i 1)))))))))

    (define (base64-char? c)
      (or (and (char>=? c #\A) (char<=? c #\Z))
          (and (char>=? c #\a) (char<=? c #\z))
          (and (char>=? c #\0) (char<=? c #\9))
          (char=? c #\+)
          (char=? c #\/)))

    (define (base64-decode/lenient x)
      "Syntax: (base64-decode/lenient string-or-bytevector)
Library: (scm codec)
Description: Decodes base64 text as it appears in mail and returns the
  bytes as a bytevector. Line breaks and any other characters outside the
  base64 alphabet are skipped, decoding stops at the first =, and missing
  padding is supplied; a dangling single character is ignored. The
  URL-safe alphabet (- and _) is accepted as well.
Example:
  (utf8->string (base64-decode/lenient \"aGVs\\r\\nbG8\")) => \"hello\""
      (let* ((s (if (bytevector? x) (utf8->string* x) x))
             (out (open-output-string)))
        (let loop ((i 0))
          (when (< i (string-length s))
            (let ((c (string-ref s i)))
              (cond ((char=? c #\=) #t)
                    ((base64-char? c) (write-char c out) (loop (+ i 1)))
                    ((char=? c #\-) (write-char #\+ out) (loop (+ i 1)))
                    ((char=? c #\_) (write-char #\/ out) (loop (+ i 1)))
                    (else (loop (+ i 1)))))))
        (let* ((clean (get-output-string out))
               (len (string-length clean))
               (rem (remainder len 4))
               (clean (cond ((= rem 1) (substring clean 0 (- len 1)))
                            ((= rem 2) (string-append clean "=="))
                            ((= rem 3) (string-append clean "="))
                            (else clean))))
          (if (string=? clean "") (bytevector) (base64-decode clean)))))

    ;; bytes outside ASCII are not base64 anyway: read them as Latin-1
    (define (utf8->string* bv)
      (let ((s (make-string (bytevector-length bv))))
        (do ((i 0 (+ i 1))) ((= i (bytevector-length bv)) s)
          (string-set! s i (integer->char (bytevector-u8-ref bv i))))))))
