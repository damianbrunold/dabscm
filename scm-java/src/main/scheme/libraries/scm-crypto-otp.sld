(define-library (scm crypto otp)
  (import (scheme base)
          (scheme char)
          (scheme time)
          (srfi 151)
          (scm crypto)
          (scm uri))
  (export base32-decode
          base32-encode
          hotp
          otp-secret
          otpauth-uri
          totp
          totp-verify)
  (begin
    ;; One-time passwords of authenticator apps: HOTP (RFC 4226) and TOTP
    ;; (RFC 6238), their secrets in base32 (RFC 4648), and otpauth:// URIs
    ;; for QR codes.

    (define alphabet "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    (define (base32-encode bv)
      "Syntax: (base32-encode bytevector)
Library: (scm crypto otp)
Description: Returns the base32 encoding (RFC 4648) of bytevector, without
  padding, as authenticator apps take secrets.
Example:
  (base32-encode (string->utf8 \"foobar\")) => \"MZXW6YTBOI\""
      (let ((n (bytevector-length bv))
            (out (open-output-string)))
        (let loop ((i 0) (acc 0) (bits 0))
          (cond ((>= bits 5)
                 (write-char (string-ref
                              alphabet
                              (bitwise-and (arithmetic-shift acc (- 5 bits))
                                           31))
                             out)
                 (loop i
                       (bitwise-and acc (- (arithmetic-shift 1 (- bits 5)) 1))
                       (- bits 5)))
                ((< i n)
                 (loop (+ i 1)
                       (bitwise-ior (arithmetic-shift acc 8)
                                    (bytevector-u8-ref bv i))
                       (+ bits 8)))
                ((> bits 0)
                 (write-char (string-ref
                              alphabet
                              (bitwise-and (arithmetic-shift acc (- 5 bits))
                                           31))
                             out))))
        (get-output-string out)))

    (define (base32-decode s)
      "Syntax: (base32-decode string)
Library: (scm crypto otp)
Description: Decodes base32 (RFC 4648) and returns a bytevector. Lower case,
  spaces, hyphens and padding are accepted, as secrets are written down;
  other characters are an error.
Example:
  (utf8->string (base32-decode \"mzxw 6ytb oi\")) => \"foobar\""
      (let ((out (open-output-bytevector)))
        (let loop ((i 0) (acc 0) (bits 0))
          (if (= i (string-length s))
              (get-output-bytevector out)
              (let* ((c (char-upcase (string-ref s i)))
                     (v (cond ((char<=? #\A c #\Z) (- (char->integer c) 65))
                              ((char<=? #\2 c #\7)
                               (+ 26 (- (char->integer c) 50)))
                              ((memv c '(#\space #\- #\=)) #f)
                              (else (error "base32-decode: not base32" s)))))
                (if (not v)
                    (loop (+ i 1) acc bits)
                    (let ((acc (bitwise-ior (arithmetic-shift acc 5) v))
                          (bits (+ bits 5)))
                      (if (>= bits 8)
                          (begin
                            (write-u8 (bitwise-and
                                       (arithmetic-shift acc (- 8 bits))
                                       255)
                                      out)
                            (loop (+ i 1)
                                  (bitwise-and
                                   acc
                                   (- (arithmetic-shift 1 (- bits 8)) 1))
                                  (- bits 8)))
                          (loop (+ i 1) acc bits)))))))))

    (define (secret-bytes who secret)
      (cond ((bytevector? secret) secret)
            ((string? secret) (base32-decode secret))
            (else (error (string-append who
                                        ": expected a base32 string or a bytevector")
                         secret))))

    (define (option options name default)
      (let ((p (assq name options))) (if p (cdr p) default)))

    (define (mac-of who algorithm)
      (case algorithm
        ((sha1) hmac-sha1)
        ((sha256) hmac-sha256)
        ((sha512) hmac-sha512)
        (else (error (string-append who
                                    ": expected 'sha1, 'sha256 or 'sha512")
                     algorithm))))

    (define (pad-digits n digits)
      (let ((s (number->string n)))
        (string-append (make-string (max 0 (- digits (string-length s))) #\0)
                       s)))

    (define (counter-bytes c)
      (let ((bv (make-bytevector 8 0)))
        (let loop ((i 7) (c c))
          (if (< i 0)
              bv
              (begin
                (bytevector-u8-set! bv i (modulo c 256))
                (loop (- i 1) (quotient c 256)))))))

    (define (hotp-code key counter digits mac)
      (let* ((h (mac key (counter-bytes counter)))
             (offset (bitwise-and (bytevector-u8-ref
                                   h
                                   (- (bytevector-length h) 1))
                                  15))
             (code (+ (* (bitwise-and (bytevector-u8-ref h offset) #x7f)
                         16777216)
                      (* (bytevector-u8-ref h (+ offset 1)) 65536)
                      (* (bytevector-u8-ref h (+ offset 2)) 256)
                      (bytevector-u8-ref h (+ offset 3)))))
        (pad-digits (modulo code (expt 10 digits)) digits)))

    (define (check-digits who digits)
      (unless (and (exact-integer? digits) (<= 6 digits 10))
        (error (string-append who ": digits must be 6 to 10") digits)))

    (define (hotp secret counter . options)
      "Syntax: (hotp secret counter [options])
Library: (scm crypto otp)
Description: Returns the HOTP code (RFC 4226) for counter, a string of
  digits. secret is a base32 string or a bytevector. options is an alist:
  (digits . 6) and (algorithm . sha1), or sha256 or sha512.
Example:
  (hotp (string->utf8 \"12345678901234567890\") 1) => \"287082\""
      (let ((options (if (pair? options) (car options) '())))
        (let ((digits (option options 'digits 6)))
          (check-digits "hotp" digits)
          (hotp-code (secret-bytes "hotp" secret)
                     counter
                     digits
                     (mac-of "hotp" (option options 'algorithm 'sha1))))))

    (define (now-seconds) (exact (floor (current-second))))

    (define (totp secret . options)
      "Syntax: (totp secret [options])
Library: (scm crypto otp)
Description: Returns the TOTP code (RFC 6238) of now, as an authenticator
  app shows it: a string of digits. secret is a base32 string or a
  bytevector. options is an alist: (time . seconds) instead of now,
  (period . 30), (digits . 6) and (algorithm . sha1), or sha256 or sha512.
Example:
  (totp \"JBSWY3DPEHPK3PXP\" '((time . 1700000000))) => \"324550\"
  (totp \"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ\" '((time . 59) (digits . 8)))
    => \"94287082\""
      (let* ((options (if (pair? options) (car options) '()))
             (period (option options 'period 30))
             (t (option options 'time (now-seconds))))
        (apply hotp secret (floor-quotient t period) (list options))))

    (define (totp-verify secret code . options)
      "Syntax: (totp-verify secret code [options])
Library: (scm crypto otp)
Description: Checks a TOTP code entered by a user. Returns the time step it
  belongs to (an integer: store it and refuse a code of the same or an
  earlier step again), or #f if it is wrong. Options as for totp, and
  (window . 1): codes of so many steps before and after now are accepted
  too, for clocks that are a little off. The comparison takes the same time
  whatever the code.
Example:
  (totp-verify \"JBSWY3DPEHPK3PXP\" \"324550\" '((time . 1700000010)))
    => 56666666"
      (let* ((options (if (pair? options) (car options) '()))
             (key (secret-bytes "totp-verify" secret))
             (period (option options 'period 30))
             (digits (option options 'digits 6))
             (window (option options 'window 1))
             (mac (mac-of "totp-verify" (option options 'algorithm 'sha1)))
             (step (floor-quotient (option options 'time (now-seconds))
                                   period))
             (given (if (string? code) (string->utf8 code) (bytevector))))
        (check-digits "totp-verify" digits)
        (let loop ((s (- step window))
                   (found #f))
          (if (> s (+ step window))
              found
              (loop (+ s 1)
                    (if (constant-time-bytevector=?
                         given
                         (string->utf8 (hotp-code key s digits mac)))
                        (or found s)
                        found))))))

    (define (otp-secret . size)
      "Syntax: (otp-secret [bytes])
Library: (scm crypto otp)
Description: Returns a new random secret of bytes (default 20, 160 bits)
  bytes, in base32: to give to the user (as text or as a QR code of
  otpauth-uri) and to store with the account.
Example:
  (string-length (otp-secret)) => 32"
      (base32-encode (random-bytes (if (pair? size) (car size) 20))))

    (define (otpauth-uri secret account issuer . options)
      "Syntax: (otpauth-uri secret account issuer [options])
Library: (scm crypto otp)
Description: Returns the otpauth:// URI of a TOTP secret (base32 string or
  bytevector) for an authenticator app, usually shown as a QR code. account
  names the user (an e-mail address), issuer the service. Options as for
  totp: values that are not the defaults are put in the URI.
Example:
  (otpauth-uri \"JBSWY3DPEHPK3PXP\" \"ada@example.com\" \"Example\")
    => \"otpauth://totp/Example:ada%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example\""
      (let* ((options (if (pair? options) (car options) '()))
             (secret (if (bytevector? secret) (base32-encode secret) secret))
             (algorithm (option options 'algorithm 'sha1))
             (digits (option options 'digits 6))
             (period (option options 'period 30)))
        (string-append "otpauth://totp/"
                       (percent-encode issuer)
                       ":"
                       (percent-encode account)
                       "?secret="
                       (base32-encode (base32-decode secret))
                       "&issuer="
                       (percent-encode issuer)
                       (if (eq? algorithm 'sha1)
                           ""
                           (string-append
                            "&algorithm="
                            (string-upcase (symbol->string algorithm))))
                       (if (= digits 6)
                           ""
                           (string-append "&digits=" (number->string digits)))
                       (if (= period 30)
                           ""
                           (string-append "&period="
                                          (number->string period))))))))
