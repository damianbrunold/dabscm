(define-library (scm crypto)
  (import (scheme base)
          (srfi 151)
          (scm core))
  (export aes-cbc-decrypt
          aes-cbc-encrypt
          aes-ecb-decrypt
          aes-ecb-encrypt
          aes-gcm-decrypt
          aes-gcm-encrypt
          base64-decode
          base64-encode
          base64url-decode
          base64url-encode
          bytevector->hex
          chacha20poly1305-decrypt
          chacha20poly1305-encrypt
          constant-time-bytevector=?
          ecdsa-generate-keypair
          ecdsa-sign
          ecdsa-verify
          hex->bytevector
          hmac-sha1
          hmac-sha256
          hmac-sha384
          hmac-sha512
          md5-hash
          pbkdf2-sha256
          random-bytes
          random-string
          rsa-decrypt
          rsa-encrypt
          rsa-generate-keypair
          rsa-sign
          rsa-verify
          scrypt
          sha1-hash
          sha224-hash
          sha256-file
          sha256-hash
          sha384-hash
          sha512-hash
          xor-key)
  (begin
    (define sha1-hash (%primitive "sha1-hash"))
    (define md5-hash (%primitive "md5-hash"))
    (define sha256-hash (%primitive "sha256-hash"))
    (define sha224-hash (%primitive "sha224-hash"))
    (define sha384-hash (%primitive "sha384-hash"))
    (define sha512-hash (%primitive "sha512-hash"))
    (define sha256-file (%primitive "sha256-file"))
    (define hmac-sha256 (%primitive "hmac-sha256"))
    (define pbkdf2-sha256 (%primitive "pbkdf2-sha256"))
    (define scrypt (%primitive "scrypt"))
    (define base64-encode (%primitive "base64-encode"))
    (define base64-decode (%primitive "base64-decode"))
    (define random-bytes (%primitive "random-bytes"))
    (define xor-key (%primitive "xor-key"))
    (define aes-cbc-encrypt (%primitive "aes-cbc-encrypt"))
    (define aes-cbc-decrypt (%primitive "aes-cbc-decrypt"))
    (define aes-gcm-encrypt (%primitive "aes-gcm-encrypt"))
    (define aes-gcm-decrypt (%primitive "aes-gcm-decrypt"))
    (define aes-ecb-encrypt (%primitive "aes-ecb-encrypt"))
    (define aes-ecb-decrypt (%primitive "aes-ecb-decrypt"))
    (define chacha20poly1305-encrypt (%primitive "chacha20poly1305-encrypt"))
    (define chacha20poly1305-decrypt (%primitive "chacha20poly1305-decrypt"))
    (define rsa-generate-keypair (%primitive "rsa-generate-keypair"))
    (define rsa-encrypt (%primitive "rsa-encrypt"))
    (define rsa-decrypt (%primitive "rsa-decrypt"))
    (define rsa-sign (%primitive "rsa-sign"))
    (define rsa-verify (%primitive "rsa-verify"))
    (define ecdsa-generate-keypair (%primitive "ecdsa-generate-keypair"))
    (define ecdsa-sign (%primitive "ecdsa-sign"))
    (define ecdsa-verify (%primitive "ecdsa-verify"))

    ;; HMAC (RFC 2104) over a hash procedure (sha1-hash returns hex, the
    ;; SHA-2 ones a bytevector)
    (define (hmac hash* block-size key data)
      (let* ((hash (lambda (bv)
                     (let ((h (hash* bv)))
                       (if (string? h) h (bytevector->hex h)))))
             (key (if (> (bytevector-length key) block-size)
                      (hex->bytevector (hash key))
                      key))
             (pad (lambda (x)
                    (let ((b (make-bytevector block-size x)))
                      (do ((i 0 (+ i 1))) ((= i (bytevector-length key)) b)
                        (bytevector-u8-set!
                         b
                         i
                         (bitwise-xor (bytevector-u8-ref key i) x)))))))
        (hex->bytevector (hash (bytevector-append
                                (pad #x5c)
                                (hex->bytevector
                                 (hash (bytevector-append (pad #x36)
                                                          data))))))))

    (define (hmac-sha1 key data)
      "Syntax: (hmac-sha1 key data)
Library: (scm crypto)
Description: Returns the HMAC-SHA1 (RFC 2104) of the bytevector data with the
  bytevector key, a bytevector of 20 bytes. For old protocols (TOTP, some
  webhooks); prefer hmac-sha256 elsewhere.
Example:
  (bytevector->hex (hmac-sha1 (string->utf8 \"key\") (string->utf8 \"msg\")))
    => \"102900b72b7bf1031eec76b4804b66052376896b\""
      (hmac sha1-hash 64 key data))

    (define (hmac-sha384 key data)
      "Syntax: (hmac-sha384 key data)
Library: (scm crypto)
Description: Returns the HMAC-SHA384 (RFC 2104) of the bytevector data with the
  bytevector key, a bytevector of 48 bytes.
Example:
  (bytevector-length (hmac-sha384 (string->utf8 \"key\") (string->utf8 \"msg\"))) => 48"
      (hmac sha384-hash 128 key data))

    (define (hmac-sha512 key data)
      "Syntax: (hmac-sha512 key data)
Library: (scm crypto)
Description: Returns the HMAC-SHA512 (RFC 2104) of the bytevector data with the
  bytevector key, a bytevector of 64 bytes.
Example:
  (bytevector-length (hmac-sha512 (string->utf8 \"key\") (string->utf8 \"msg\"))) => 64"
      (hmac sha512-hash 128 key data))

    (define (base64url-encode bv)
      "Syntax: (base64url-encode bytevector)
Library: (scm crypto)
Description: Returns the base64url encoding (RFC 4648, section 5) of bytevector,
  without padding, as JWT and JWK use it: - and _ instead of + and /.
Example:
  (base64url-encode #u8(251 255 191)) => \"-_-_\""
      (let* ((s (base64-encode bv))
             (n (let loop ((n (string-length s)))
                  (if (and (> n 0) (char=? (string-ref s (- n 1)) #\=))
                      (loop (- n 1))
                      n))))
        (string-map (lambda (c)
                      (case c
                        ((#\+) #\-)
                        ((#\/) #\_)
                        (else c)))
                    (substring s 0 n))))

    (define (base64url-decode s)
      "Syntax: (base64url-decode string)
Library: (scm crypto)
Description: Decodes base64url (RFC 4648, section 5), with or without padding,
  and returns a bytevector. Characters outside the alphabet are an error.
Example:
  (base64url-decode \"-_-_\") => #u8(251 255 191)"
      (let ((n (string-length s)))
        (do ((i 0 (+ i 1))) ((= i n))
          (let ((c (string-ref s i)))
            (unless
                (or (char<=? #\A c #\Z)
                    (char<=? #\a c #\z)
                    (char<=? #\0 c #\9)
                    (memv c '(#\- #\_ #\=)))
              (error "base64url-decode: not base64url" s))))
        (let* ((t (string-map (lambda (c)
                                (case c
                                  ((#\-) #\+)
                                  ((#\_) #\/)
                                  (else c)))
                              s))
               (t (let loop ((t t))
                    (if (and (> (string-length t) 0)
                             (char=? (string-ref t (- (string-length t) 1))
                                     #\=))
                        (loop (substring t 0 (- (string-length t) 1)))
                        t))))
          (when (= (modulo (string-length t) 4) 1)
            (error "base64url-decode: not base64url" s))
          (base64-decode (string-append
                          t
                          (make-string (modulo
                                        (- 4 (modulo (string-length t) 4))
                                        4)
                                       #\=))))))

    (define hex-digits "0123456789abcdef")

    (define (bytevector->hex bv)
      "Syntax: (bytevector->hex bv)
Library: (scm crypto)
Description: Returns the lowercase hexadecimal string representation of the
  bytevector bv (two hex digits per byte, no separators).
Example:
  (bytevector->hex #u8(0 15 255)) => \"000fff\""
      (let* ((n (bytevector-length bv))
             (out (open-output-string)))
        (let loop ((i 0))
          (cond ((= i n) (get-output-string out))
                (else (let ((b (bytevector-u8-ref bv i)))
                        (write-char (string-ref hex-digits (quotient b 16))
                                    out)
                        (write-char (string-ref hex-digits (modulo b 16)) out)
                        (loop (+ i 1))))))))

    (define (hex-value c)
      (cond ((and (char>=? c #\0) (char<=? c #\9))
             (- (char->integer c) (char->integer #\0)))
            ((and (char>=? c #\a) (char<=? c #\f))
             (+ 10 (- (char->integer c) (char->integer #\a))))
            ((and (char>=? c #\A) (char<=? c #\F))
             (+ 10 (- (char->integer c) (char->integer #\A))))
            (else (error "hex->bytevector: not a hex digit" c))))

    (define (hex->bytevector s)
      "Syntax: (hex->bytevector s)
Library: (scm crypto)
Description: Parses a hexadecimal string (case-insensitive, no separators)
  into a bytevector. Raises an error on odd length or non-hex characters.
Example:
  (hex->bytevector \"000fff\") => #u8(0 15 255)
  (hex->bytevector \"DEADBEEF\") => #u8(222 173 190 239)"
      (let* ((n (string-length s))
             (bv (make-bytevector (quotient n 2) 0)))
        (when (odd? n) (error "hex->bytevector: odd-length hex string"))
        (let loop ((i 0) (j 0))
          (cond ((= i n) bv)
                (else (bytevector-u8-set!
                       bv
                       j
                       (+ (* 16 (hex-value (string-ref s i)))
                          (hex-value (string-ref s (+ i 1)))))
                      (loop (+ i 2) (+ j 1)))))))

    (define (constant-time-bytevector=? a b)
      "Syntax: (constant-time-bytevector=? a b)
Library: (scm crypto)
Description: Compares two bytevectors in constant time relative to their
  length when equal-length. Returns #f for different lengths (this does
  leak length, just not content). Use for comparing MACs, password hashes,
  or any secret-derived bytes.
Example:
  (constant-time-bytevector=? #u8(1 2 3) #u8(1 2 3)) => #t
  (constant-time-bytevector=? #u8(1 2 3) #u8(1 2 4)) => #f"
      (cond ((not (= (bytevector-length a) (bytevector-length b))) #f)
            (else (let ((n (bytevector-length a)))
                    (let loop ((i 0) (acc 0))
                      (cond ((= i n) (= acc 0))
                            (else (loop
                                   (+ i 1)
                                   (bitwise-ior
                                    acc
                                    (bitwise-xor
                                     (bytevector-u8-ref a i)
                                     (bytevector-u8-ref b i)))))))))))

    (define (random-string charset length)
      "Syntax: (random-string charset length)
Library: (scm crypto)
Description: Returns a random string of the given length drawn from charset,
  using random-bytes as the entropy source. Each output character is the
  byte taken modulo (string-length charset); for cryptographic uses prefer
  a charset length that is a power of two to avoid modulo bias, or a
  charset of length ≤ 64 (the bias is then ≲ 1 in 4 billion per char).
Example:
  (random-string \"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\" 6) ; e.g. \"K3Z9PA\"
  (random-string \"0123456789abcdef\" 32) ; 128 random bits as hex"
      (let* ((cs-len (string-length charset))
             (bv (random-bytes length))
             (out (open-output-string)))
        (when (= cs-len 0) (error "random-string: empty charset"))
        (let loop ((i 0))
          (cond ((= i length) (get-output-string out))
                (else (write-char (string-ref
                                   charset
                                   (modulo (bytevector-u8-ref bv i) cs-len))
                                  out)
                      (loop (+ i 1)))))))))
