;; Tests for (scm crypto otp): base32, HOTP (RFC 4226) and TOTP (RFC 6238) with
;; the test vectors of the RFCs, and otpauth:// URIs.

(import (scheme base)
        (scm crypto)
        (scm crypto otp)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm crypto otp")

;; --- base32 (RFC 4648, section 10) ---------------------------------------------------

(test-equal '("" "MY" "MZXQ" "MZXW6" "MZXW6YQ" "MZXW6YTB" "MZXW6YTBOI")
            (map (lambda (s) (base32-encode (string->utf8 s)))
                 '("" "f" "fo" "foo" "foob" "fooba" "foobar")))
(test-equal "foobar" (utf8->string (base32-decode "MZXW6YTBOI")))
(test-equal "foobar" (utf8->string (base32-decode "mzxw 6ytb oi======")))
(test-equal "foob" (utf8->string (base32-decode "MZXW-6YQ=")))
(test-error (base32-decode "MZXW1"))
(let ((bv (random-bytes 37)))
  (test-equal bv (base32-decode (base32-encode bv))))

;; --- HOTP (RFC 4226, appendix D) -------------------------------------------------------

(define rfc-key (string->utf8 "12345678901234567890"))

(test-equal '("755224" "287082" "359152" "969429" "338314" "254676" "287922"
              "162583" "399871" "520489")
            (map (lambda (c) (hotp rfc-key c)) '(0 1 2 3 4 5 6 7 8 9)))
;; the key as base32
(test-equal "287082" (hotp (base32-encode rfc-key) 1))
(test-equal "94287082" (hotp rfc-key 1 '((digits . 8))))
(test-error (hotp rfc-key 1 '((digits . 4))))
(test-error (hotp rfc-key 1 '((algorithm . md5))))
(test-error (hotp 42 1))

;; --- TOTP (RFC 6238, appendix B) --------------------------------------------------------

(define key256 (string->utf8 "12345678901234567890123456789012"))
(define key512
  (string->utf8
   "1234567890123456789012345678901234567890123456789012345678901234"))

(define (totp8 key alg t)
  (totp key (list (cons 'time t) '(digits . 8) (cons 'algorithm alg))))

(test-equal '("94287082" "07081804" "14050471" "89005924" "69279037"
              "65353130")
            (map (lambda (t) (totp8 rfc-key 'sha1 t))
                 '(59 1111111109 1111111111 1234567890 2000000000
                   20000000000)))
(test-equal '("46119246" "68084774" "67062674" "91819424" "90698825"
              "77737706")
            (map (lambda (t) (totp8 key256 'sha256 t))
                 '(59 1111111109 1111111111 1234567890 2000000000
                   20000000000)))
(test-equal '("90693936" "25091201" "99943326" "93441116" "38618901"
              "47863826")
            (map (lambda (t) (totp8 key512 'sha512 t))
                 '(59 1111111109 1111111111 1234567890 2000000000
                   20000000000)))
(test-equal "324550" (totp "JBSWY3DPEHPK3PXP" '((time . 1700000000))))
;; another period
(test-equal (hotp rfc-key 20) (totp rfc-key '((time . 1200) (period . 60))))
(test-equal 6 (string-length (totp (otp-secret))))

;; --- verifying ----------------------------------------------------------------------------

(define secret "JBSWY3DPEHPK3PXP")
(test-equal 56666666 (totp-verify secret "324550" '((time . 1700000010))))
;; one step before and after by default, not two
(test-equal 56666666 (totp-verify secret "324550" '((time . 1700000030))))
(test-equal 56666666 (totp-verify secret "324550" '((time . 1699999970))))
(test-equal #f (totp-verify secret "324550" '((time . 1700000060))))
(test-equal 56666666
            (totp-verify secret "324550" '((time . 1700000060) (window . 2))))
(test-equal #f
            (totp-verify secret "324550" '((time . 1700000030) (window . 0))))
(test-equal #f (totp-verify secret "324551" '((time . 1700000010))))
(test-equal #f (totp-verify secret "" '((time . 1700000010))))
(test-equal #f (totp-verify secret 324550 '((time . 1700000010))))
(test-equal 56666666
            (totp-verify (base32-decode secret)
                         "324550"
                         '((time . 1700000010))))

;; --- secrets and URIs ----------------------------------------------------------------------

(test-equal 32 (string-length (otp-secret)))
(test-equal 16 (string-length (otp-secret 10)))
(test-assert (not (equal? (otp-secret) (otp-secret))))
(test-equal 20 (bytevector-length (base32-decode (otp-secret))))

(test-equal
 "otpauth://totp/Example:ada%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example"
 (otpauth-uri "jbsw y3dp ehpk 3pxp" "ada@example.com" "Example"))
(test-equal
 "otpauth://totp/My%20App:ada?secret=MZXW6YTBOI&issuer=My%20App&algorithm=SHA256&digits=8&period=60"
 (otpauth-uri (string->utf8 "foobar")
              "ada"
              "My App"
              '((algorithm . sha256) (digits . 8) (period . 60))))

(test-end "scm crypto otp")
