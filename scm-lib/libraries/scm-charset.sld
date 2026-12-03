;; (scm charset) — decoding and encoding text in the character sets found
;; in e-mail and older documents.
;;
;; Decoding never raises: bytes a charset cannot represent become U+FFFD,
;; and an unknown charset name is read as windows-1252, which maps every
;; byte to a character (the choice of mail readers and browsers for
;; unlabeled or mislabeled 8-bit text). The single-byte tables are plain
;; Scheme, so the library behaves the same on every implementation.
(define-library (scm charset)
  (import (scheme base)
          (scheme char)
          (srfi 151)
          (scm bytevector))
  (export bytevector->string/charset
          charset-canonical-name
          charset-known?
          codepage->charset
          string->bytevector/charset)
  (begin

    ;; --- names ------------------------------------------------------

    ;; alias -> canonical name; canonical names map to themselves
    (define aliases
      '(("utf-8" . "utf-8")
        ("utf8" . "utf-8")
        ("unicode-1-1-utf-8" . "utf-8")
        ("us-ascii" . "us-ascii")
        ("ascii" . "us-ascii")
        ("ansi_x3.4-1968" . "us-ascii")
        ("iso646-us" . "us-ascii")
        ("iso-8859-1" . "iso-8859-1")
        ("iso8859-1" . "iso-8859-1")
        ("iso_8859-1" . "iso-8859-1")
        ("latin1" . "iso-8859-1")
        ("latin-1" . "iso-8859-1")
        ("l1" . "iso-8859-1")
        ("iso-ir-100" . "iso-8859-1")
        ("cp819" . "iso-8859-1")
        ("iso-8859-2" . "iso-8859-2")
        ("iso8859-2" . "iso-8859-2")
        ("iso_8859-2" . "iso-8859-2")
        ("latin2" . "iso-8859-2")
        ("l2" . "iso-8859-2")
        ("iso-8859-15" . "iso-8859-15")
        ("iso8859-15" . "iso-8859-15")
        ("iso_8859-15" . "iso-8859-15")
        ("latin9" . "iso-8859-15")
        ("latin-9" . "iso-8859-15")
        ("windows-1252" . "windows-1252")
        ("cp1252" . "windows-1252")
        ("x-cp1252" . "windows-1252")
        ("ms-ansi" . "windows-1252")
        ("ibm437" . "cp437")
        ("cp437" . "cp437")
        ("windows-1250" . "windows-1250")
        ("cp1250" . "windows-1250")
        ("x-cp1250" . "windows-1250")
        ("windows-1251" . "windows-1251")
        ("cp1251" . "windows-1251")
        ("x-cp1251" . "windows-1251")
        ("utf-16" . "utf-16")
        ("utf16" . "utf-16")
        ("utf-16le" . "utf-16le")
        ("utf-16be" . "utf-16be")
        ("ucs-2" . "utf-16le")
        ("unicode" . "utf-16le")))

    ;; Windows code page numbers, as Outlook and Office files give them
    (define codepages
      '((1252 . "windows-1252")
        (1250 . "windows-1250")
        (437 . "cp437")
        (1251 . "windows-1251")
        (28591 . "iso-8859-1")
        (28592 . "iso-8859-2")
        (28605 . "iso-8859-15")
        (65001 . "utf-8")
        (20127 . "us-ascii")
        (1200 . "utf-16le")
        (1201 . "utf-16be")))

    (define (name->string name)
      (string-downcase (cond ((symbol? name) (symbol->string name))
                             ((string? name) name)
                             (else ""))))

    (define (lookup name)
      (cond ((integer? name)
             (let ((p (assv name codepages))) (and p (cdr p))))
            (else (let* ((s (name->string name))
                         ;; "utf-8*de": RFC 2231 language suffix
                         (star (let loop ((i 0))
                                 (cond ((= i (string-length s)) #f)
                                       ((char=? (string-ref s i) #\*) i)
                                       (else (loop (+ i 1))))))
                         (s (if star (substring s 0 star) s))
                         (p (assoc s aliases)))
                    (and p (cdr p))))))

    (define (charset-known? name)
      "Syntax: (charset-known? name)
Library: (scm charset)
Description: Returns #t if name (a string or symbol, case ignored, or a
  Windows code page number) names a charset this library decodes, and
  #f otherwise. Unknown charsets are still decoded, as windows-1252.
Example:
  (charset-known? \"ISO-8859-15\") => #t
  (charset-known? 'cp1252)         => #t
  (charset-known? \"big5\")         => #f"
      (and (lookup name) #t))

    (define (charset-canonical-name name)
      "Syntax: (charset-canonical-name name)
Library: (scm charset)
Description: Returns the canonical lower-case name of the charset name
  (a string, a symbol or a Windows code page number), such as
  \"windows-1252\" for \"CP1252\", or #f if the charset is unknown. An
  RFC 2231 language suffix (\"utf-8*de\") is ignored.
Example:
  (charset-canonical-name \"Latin1\") => \"iso-8859-1\"
  (charset-canonical-name 65001)    => \"utf-8\""
      (lookup name))

    (define (codepage->charset n)
      "Syntax: (codepage->charset n)
Library: (scm charset)
Description: Returns the canonical charset name for the Windows code page
  number n (as found in Outlook .msg and Office files), or #f if the code
  page is not supported.
Example:
  (codepage->charset 1252)  => \"windows-1252\"
  (codepage->charset 65001) => \"utf-8\""
      (let ((p (assv n codepages))) (and p (cdr p))))

    ;; --- single-byte tables -----------------------------------------

    (define replacement (integer->char #xFFFD))

    ;; Characters beyond U+FFFF: the JVM keeps them as two surrogate
    ;; chars and its integer->char refuses them, so they are made by
    ;; utf8->string, which every implementation represents its own way.
    (define (write-code-point cp out)
      (if (< cp #x10000)
          (write-char (integer->char cp) out)
          (write-string (utf8->string (bytevector
                                       (+ #xF0 (quotient cp 262144))
                                       (+ #x80
                                          (remainder (quotient cp 4096) 64))
                                       (+ #x80
                                          (remainder (quotient cp 64) 64))
                                       (+ #x80 (remainder cp 64))))
                        out)))

    ;; windows-1252 0x80..0x9F; the five unassigned bytes map to the C1
    ;; control of the same number, as browsers do
    (define cp1252-high
      #(#x20AC #x81 #x201A #x0192 #x201E #x2026 #x2020 #x2021 #x02C6 #x2030
        #x0160 #x2039 #x0152 #x8D #x017D #x8F #x90 #x2018 #x2019 #x201C #x201D
        #x2022 #x2013 #x2014 #x02DC #x2122 #x0161 #x203A #x0153 #x9D #x017E
        #x0178))

    ;; windows-1250 0x80..0xFF (unassigned bytes map to themselves)
    (define cp1250-high
      #(#x20AC #x0081 #x201A #x0083 #x201E #x2026 #x2020 #x2021 #x0088 #x2030
        #x0160 #x2039 #x015A #x0164 #x017D #x0179 #x0090 #x2018 #x2019 #x201C
        #x201D #x2022 #x2013 #x2014 #x0098 #x2122 #x0161 #x203A #x015B #x0165
        #x017E #x017A #x00A0 #x02C7 #x02D8 #x0141 #x00A4 #x0104 #x00A6 #x00A7
        #x00A8 #x00A9 #x015E #x00AB #x00AC #x00AD #x00AE #x017B #x00B0 #x00B1
        #x02DB #x0142 #x00B4 #x00B5 #x00B6 #x00B7 #x00B8 #x0105 #x015F #x00BB
        #x013D #x02DD #x013E #x017C #x0154 #x00C1 #x00C2 #x0102 #x00C4 #x0139
        #x0106 #x00C7 #x010C #x00C9 #x0118 #x00CB #x011A #x00CD #x00CE #x010E
        #x0110 #x0143 #x0147 #x00D3 #x00D4 #x0150 #x00D6 #x00D7 #x0158 #x016E
        #x00DA #x0170 #x00DC #x00DD #x0162 #x00DF #x0155 #x00E1 #x00E2 #x0103
        #x00E4 #x013A #x0107 #x00E7 #x010D #x00E9 #x0119 #x00EB #x011B #x00ED
        #x00EE #x010F #x0111 #x0144 #x0148 #x00F3 #x00F4 #x0151 #x00F6 #x00F7
        #x0159 #x016F #x00FA #x0171 #x00FC #x00FD #x0163 #x02D9))

    ;; windows-1251 0x80..0xFF (unassigned bytes map to themselves)
    (define cp1251-high
      #(#x0402 #x0403 #x201A #x0453 #x201E #x2026 #x2020 #x2021 #x20AC #x2030
        #x0409 #x2039 #x040A #x040C #x040B #x040F #x0452 #x2018 #x2019 #x201C
        #x201D #x2022 #x2013 #x2014 #x0098 #x2122 #x0459 #x203A #x045A #x045C
        #x045B #x045F #x00A0 #x040E #x045E #x0408 #x00A4 #x0490 #x00A6 #x00A7
        #x0401 #x00A9 #x0404 #x00AB #x00AC #x00AD #x00AE #x0407 #x00B0 #x00B1
        #x0406 #x0456 #x0491 #x00B5 #x00B6 #x00B7 #x0451 #x2116 #x0454 #x00BB
        #x0458 #x0405 #x0455 #x0457 #x0410 #x0411 #x0412 #x0413 #x0414 #x0415
        #x0416 #x0417 #x0418 #x0419 #x041A #x041B #x041C #x041D #x041E #x041F
        #x0420 #x0421 #x0422 #x0423 #x0424 #x0425 #x0426 #x0427 #x0428 #x0429
        #x042A #x042B #x042C #x042D #x042E #x042F #x0430 #x0431 #x0432 #x0433
        #x0434 #x0435 #x0436 #x0437 #x0438 #x0439 #x043A #x043B #x043C #x043D
        #x043E #x043F #x0440 #x0441 #x0442 #x0443 #x0444 #x0445 #x0446 #x0447
        #x0448 #x0449 #x044A #x044B #x044C #x044D #x044E #x044F))

    ;; IBM code page 437 0x80..0xFF (DOS; the file names of zips)
    (define cp437-high
      #(#x00C7 #x00FC #x00E9 #x00E2 #x00E4 #x00E0 #x00E5 #x00E7 #x00EA #x00EB
        #x00E8 #x00EF #x00EE #x00EC #x00C4 #x00C5 #x00C9 #x00E6 #x00C6 #x00F4
        #x00F6 #x00F2 #x00FB #x00F9 #x00FF #x00D6 #x00DC #x00A2 #x00A3 #x00A5
        #x20A7 #x0192 #x00E1 #x00ED #x00F3 #x00FA #x00F1 #x00D1 #x00AA #x00BA
        #x00BF #x2310 #x00AC #x00BD #x00BC #x00A1 #x00AB #x00BB #x2591 #x2592
        #x2593 #x2502 #x2524 #x2561 #x2562 #x2556 #x2555 #x2563 #x2551 #x2557
        #x255D #x255C #x255B #x2510 #x2514 #x2534 #x252C #x251C #x2500 #x253C
        #x255E #x255F #x255A #x2554 #x2569 #x2566 #x2560 #x2550 #x256C #x2567
        #x2568 #x2564 #x2565 #x2559 #x2558 #x2552 #x2553 #x256B #x256A #x2518
        #x250C #x2588 #x2584 #x258C #x2590 #x2580 #x03B1 #x00DF #x0393 #x03C0
        #x03A3 #x03C3 #x00B5 #x03C4 #x03A6 #x0398 #x03A9 #x03B4 #x221E #x03C6
        #x03B5 #x2229 #x2261 #x00B1 #x2265 #x2264 #x2320 #x2321 #x00F7 #x2248
        #x00B0 #x2219 #x00B7 #x221A #x207F #x00B2 #x25A0 #x00A0))

    ;; iso-8859-2 0xA0..0xFF
    (define latin2-high
      #(#x00A0 #x0104 #x02D8 #x0141 #x00A4 #x013D #x015A #x00A7 #x00A8 #x0160
        #x015E #x0164 #x0179 #x00AD #x017D #x017B #x00B0 #x0105 #x02DB #x0142
        #x00B4 #x013E #x015B #x02C7 #x00B8 #x0161 #x015F #x0165 #x017A #x02DD
        #x017E #x017C #x0154 #x00C1 #x00C2 #x0102 #x00C4 #x0139 #x0106 #x00C7
        #x010C #x00C9 #x0118 #x00CB #x011A #x00CD #x00CE #x010E #x0110 #x0143
        #x0147 #x00D3 #x00D4 #x0150 #x00D6 #x00D7 #x0158 #x016E #x00DA #x0170
        #x00DC #x00DD #x0162 #x00DF #x0155 #x00E1 #x00E2 #x0103 #x00E4 #x013A
        #x0107 #x00E7 #x010D #x00E9 #x0119 #x00EB #x011B #x00ED #x00EE #x010F
        #x0111 #x0144 #x0148 #x00F3 #x00F4 #x0151 #x00F6 #x00F7 #x0159 #x016F
        #x00FA #x0171 #x00FC #x00FD #x0163 #x02D9))

    ;; iso-8859-15 differs from iso-8859-1 in eight places
    (define latin9-changes
      '((#xA4 . #x20AC)
        (#xA6 . #x0160)
        (#xA8 . #x0161)
        (#xB4 . #x017D)
        (#xB8 . #x017E)
        (#xBC . #x0152)
        (#xBD . #x0153)
        (#xBE . #x0178)))

    ;; a byte -> code point procedure for a single-byte charset
    (define (byte-decoder charset)
      (cond ((string=? charset "windows-1252")
             (lambda (b)
               (if (and (>= b #x80) (< b #xA0))
                   (vector-ref cp1252-high (- b #x80))
                   b)))
            ((string=? charset "windows-1250")
             (lambda (b)
               (if (>= b #x80) (vector-ref cp1250-high (- b #x80)) b)))
            ((string=? charset "cp437")
             (lambda (b)
               (if (>= b #x80) (vector-ref cp437-high (- b #x80)) b)))
            ((string=? charset "windows-1251")
             (lambda (b)
               (if (>= b #x80) (vector-ref cp1251-high (- b #x80)) b)))
            ((string=? charset "iso-8859-2")
             (lambda (b)
               (if (>= b #xA0) (vector-ref latin2-high (- b #xA0)) b)))
            ((string=? charset "iso-8859-15")
             (lambda (b)
               (let ((p (assv b latin9-changes))) (if p (cdr p) b))))
            ((string=? charset "us-ascii")
             (lambda (b) (if (< b #x80) b #xFFFD)))
            (else (lambda (b) b))))

    (define (decode-single-byte bv start end charset)
      (let* ((dec (byte-decoder charset))
             (s (make-string (- end start))))
        (do ((i start (+ i 1))) ((= i end) s)
          (string-set! s
                       (- i start)
                       (integer->char (dec (bytevector-u8-ref bv i)))))))

    ;; --- UTF-8 ------------------------------------------------------

    ;; Lenient: each byte that does not start a well-formed sequence (as
    ;; well as surrogates and overlong forms) becomes U+FFFD.
    (define (decode-utf8-lenient bv start end)
      (let ((out (open-output-string)))
        (define (cont? i)
          (and (< i end)
               (= (bitwise-and (bytevector-u8-ref bv i) #xC0) #x80)))
        (define (cbits i) (bitwise-and (bytevector-u8-ref bv i) #x3F))
        (let loop ((i start))
          (if (>= i end)
              (get-output-string out)
              (let ((b (bytevector-u8-ref bv i)))
                (cond ((< b #x80)
                       (write-char (integer->char b) out)
                       (loop (+ i 1)))
                      ((and (>= b #xC2) (< b #xE0) (cont? (+ i 1)))
                       (write-char (integer->char
                                    (+ (* (- b #xC0) 64) (cbits (+ i 1))))
                                   out)
                       (loop (+ i 2)))
                      ((and (>= b #xE0)
                            (< b #xF0)
                            (cont? (+ i 1))
                            (cont? (+ i 2)))
                       (let
                           ((cp (+ (* (- b #xE0) 4096)
                                   (* (cbits (+ i 1)) 64)
                                   (cbits (+ i 2)))))
                         (if (or (< cp #x800)
                                 (and (>= cp #xD800) (< cp #xE000)))
                             (begin
                               (write-char replacement out)
                               (loop (+ i 1)))
                             (begin
                               (write-char (integer->char cp) out)
                               (loop (+ i 3))))))
                      ((and (>= b #xF0)
                            (< b #xF5)
                            (cont? (+ i 1))
                            (cont? (+ i 2))
                            (cont? (+ i 3)))
                       (let
                           ((cp (+ (* (- b #xF0) 262144)
                                   (* (cbits (+ i 1)) 4096)
                                   (* (cbits (+ i 2)) 64)
                                   (cbits (+ i 3)))))
                         (if (or (< cp #x10000) (> cp #x10FFFF))
                             (begin
                               (write-char replacement out)
                               (loop (+ i 1)))
                             (begin
                               (write-code-point cp out)
                               (loop (+ i 4))))))
                      (else (write-char replacement out) (loop (+ i 1)))))))))

    (define (decode-utf8 bv start end)
      (let
          ((part (if (and (= start 0) (= end (bytevector-length bv)))
                     bv
                     (bytevector-copy bv start end))))
        (if (utf8-valid? part)
            (utf8->string part)
            (decode-utf8-lenient part 0 (bytevector-length part)))))

    ;; --- UTF-16 -----------------------------------------------------

    (define (decode-utf16 bv start end big?)
      (let ((out (open-output-string))
            (end (- end (remainder (- end start) 2))))
        (define (unit i)
          (let ((a (bytevector-u8-ref bv i))
                (b (bytevector-u8-ref bv (+ i 1))))
            (if big? (+ (* a 256) b) (+ (* b 256) a))))
        (let loop ((i start))
          (if (>= i end)
              (get-output-string out)
              (let ((u (unit i)))
                (cond ((and (>= u #xD800)
                            (< u #xDC00)
                            (< (+ i 2) end)
                            (let ((v (unit (+ i 2))))
                              (and (>= v #xDC00) (< v #xE000))))
                       (let ((v (unit (+ i 2))))
                         (write-code-point
                          (+ #x10000 (* (- u #xD800) 1024) (- v #xDC00))
                          out)
                         (loop (+ i 4))))
                      ((and (>= u #xD800) (< u #xE000))
                       (write-char replacement out)
                       (loop (+ i 2)))
                      (else (write-char (integer->char u) out)
                            (loop (+ i 2)))))))))

    ;; "utf-16": a byte order mark decides, big-endian without one
    (define (decode-utf16-bom bv start end)
      (if (>= (- end start) 2)
          (let ((a (bytevector-u8-ref bv start))
                (b (bytevector-u8-ref bv (+ start 1))))
            (cond ((and (= a #xFF) (= b #xFE))
                   (decode-utf16 bv (+ start 2) end #f))
                  ((and (= a #xFE) (= b #xFF))
                   (decode-utf16 bv (+ start 2) end #t))
                  (else (decode-utf16 bv start end #t))))
          (decode-utf16 bv start end #t)))

    ;; --- decoding ---------------------------------------------------

    (define (bytevector->string/charset bv charset . range)
      "Syntax: (bytevector->string/charset bv charset [start [end]])
Library: (scm charset)
Description: Decodes the bytes of bv (from start to end) in the charset
  named by charset (a string or symbol, case ignored, or a Windows code
  page number) and returns the string. Supported: utf-8, us-ascii,
  iso-8859-1, iso-8859-2, iso-8859-15, windows-1250, windows-1251,
  windows-1252, cp437 (DOS, as in the file names of zips), utf-16 (byte order mark, else big-endian), utf-16le and
  utf-16be, with their usual aliases.
  The symbol auto, or #f, decodes as UTF-8 if the bytes are valid UTF-8
  and as windows-1252 otherwise. Decoding never raises: invalid sequences
  become U+FFFD, and unknown charsets are read as windows-1252.
Example:
  (bytevector->string/charset #u8(#x80 #x20 #xE4) \"windows-1252\")
  => \"€ ä\"
  (bytevector->string/charset #u8(#xC3 #xA4) 'auto) => \"ä\"
  (bytevector->string/charset #u8(#xE4) 'auto)      => \"ä\""
      (let* ((start (if (pair? range) (car range) 0))
             (end (if (and (pair? range) (pair? (cdr range)))
                      (cadr range)
                      (bytevector-length bv)))
             (auto? (or (not charset)
                        (eq? charset 'auto)
                        (and (string? charset) (string-ci=? charset "auto"))))
             (cs (if auto? #f (or (lookup charset) "windows-1252"))))
        (cond (auto? (let ((part (bytevector-copy bv start end)))
                       (if (utf8-valid? part)
                           (utf8->string part)
                           (decode-single-byte part 0
                                               (bytevector-length part)
                                               "windows-1252"))))
              ((string=? cs "utf-8") (decode-utf8 bv start end))
              ((string=? cs "iso-8859-1")
               (latin1->string (bytevector-copy bv start end)))
              ((string=? cs "utf-16le") (decode-utf16 bv start end #f))
              ((string=? cs "utf-16be") (decode-utf16 bv start end #t))
              ((string=? cs "utf-16") (decode-utf16-bom bv start end))
              (else (decode-single-byte bv start end cs)))))

    ;; --- encoding ---------------------------------------------------

    ;; code point -> byte for a single-byte charset, #f if not encodable
    (define (byte-encoder charset)
      (cond ((string=? charset "windows-1252")
             (lambda (cp)
               (cond ((or (< cp #x80) (and (>= cp #xA0) (< cp #x100))) cp)
                     (else (let loop ((i 0))
                             (cond ((= i 32) #f)
                                   ((= (vector-ref cp1252-high i) cp)
                                    (+ #x80 i))
                                   (else (loop (+ i 1)))))))))
            ((member charset '("windows-1250" "windows-1251" "cp437"))
             (let
                 ((table (cond ((string=? charset "windows-1250") cp1250-high)
                               ((string=? charset "windows-1251") cp1251-high)
                               (else cp437-high))))
               (lambda (cp)
                 (if (< cp #x80)
                     cp
                     (let loop ((i 0))
                       (cond ((= i 128) #f)
                             ((= (vector-ref table i) cp) (+ #x80 i))
                             (else (loop (+ i 1)))))))))
            ((string=? charset "iso-8859-2")
             (lambda (cp)
               (if (< cp #xA0)
                   cp
                   (let loop ((i 0))
                     (cond ((= i 96) #f)
                           ((= (vector-ref latin2-high i) cp) (+ #xA0 i))
                           (else (loop (+ i 1))))))))
            ((string=? charset "iso-8859-15")
             (lambda (cp)
               (let ((back (let loop ((l latin9-changes))
                             (cond ((null? l) #f)
                                   ((= (cdar l) cp) (caar l))
                                   (else (loop (cdr l)))))))
                 (cond (back back)
                       ((assv cp latin9-changes) #f)
                       ((< cp #x100) cp)
                       (else #f)))))
            ((string=? charset "us-ascii") (lambda (cp) (and (< cp #x80) cp)))
            (else (lambda (cp) (and (< cp #x100) cp)))))

    (define (encode-utf16 s big? bom?)
      (let ((out (open-output-bytevector)))
        (define (unit u)
          (let ((hi (quotient u 256))
                (lo (remainder u 256)))
            (if big?
                (begin
                  (write-u8 hi out)
                  (write-u8 lo out))
                (begin
                  (write-u8 lo out)
                  (write-u8 hi out)))))
        (when bom? (unit #xFEFF))
        (string-for-each (lambda (c)
                           (let ((cp (char->integer c)))
                             (if (>= cp #x10000)
                                 (let ((v (- cp #x10000)))
                                   (unit (+ #xD800 (quotient v 1024)))
                                   (unit (+ #xDC00 (remainder v 1024))))
                                 (unit cp))))
                         s)
        (get-output-bytevector out)))

    (define (string->bytevector/charset s charset)
      "Syntax: (string->bytevector/charset string charset)
Library: (scm charset)
Description: Encodes string in the charset named by charset (as for
  bytevector->string/charset) and returns the bytevector. Characters the
  charset cannot represent become ?. utf-16 is written big-endian with a
  byte order mark. Raises an error if the charset is unknown.
Example:
  (string->bytevector/charset \"€ ä\" \"windows-1252\") => #u8(128 32 228)
  (string->bytevector/charset \"Ł\" \"iso-8859-2\")     => #u8(163)"
      (let ((cs (lookup charset)))
        (cond ((not cs)
               (error "string->bytevector/charset: unknown charset" charset))
              ((string=? cs "utf-8") (string->utf8 s))
              ((string=? cs "utf-16le") (encode-utf16 s #f #f))
              ((string=? cs "utf-16be") (encode-utf16 s #t #f))
              ((string=? cs "utf-16") (encode-utf16 s #t #t))
              (else (let ((enc (byte-encoder cs))
                          (bv (make-bytevector (string-length s))))
                      (do ((i 0 (+ i 1))) ((= i (string-length s)) bv)
                        (bytevector-u8-set!
                         bv
                         i
                         (or (enc (char->integer (string-ref s i)))
                             63))))))))))
