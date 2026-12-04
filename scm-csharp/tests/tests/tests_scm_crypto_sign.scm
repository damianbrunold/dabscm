;; Tests for signatures in (scm crypto) (rsa-sign, rsa-verify, ecdsa-*), HMAC
;; with SHA-1/384/512, base64url, and the keys of (scm crypto keys). The fixed
;; keys and expected values were made with OpenSSL and Python's cryptography.

(import (scheme base)
        (scm crypto)
        (scm crypto keys)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm crypto sign")

(define msg (string->utf8 "test message"))

(define rsa-pem
  "-----BEGIN RSA PRIVATE KEY-----
MIICXAIBAAKBgQDatNX9qjgELVq3zs54UK6RbqCC+HN6LTETTg5dxs1gPvEHEU1x
3YlwSQ+8/0Ny3qxUaLAfbWoATFt1E45MkfQf5Q1SkTLDi48ZUBjIL0Xe1+toFidI
8jDK8BkMlVyEvB5mqA7kNyXVoWoM4S0uO4JItagOzL2fw340RqLcV1qAWwIDAQAB
AoGBALL3ugjayv34Ez1IWUKxWzidG3IxV2XKJ1eRz0XD0foJZ3kOGp6r17TvxJY3
GH2eY8yq4jzFbzGRSmHyv8Y+xVH0lfPgbUneBZ1E7DTO+C7tG7F39/DfiC7I+7JE
NaCzuvA9D7NA17vQcZRoKFqL1f66hUWGTVaxHrGtvxc342kBAkEA97/blmFVFdPp
1z3nGuDZ7AkNAzmMRpEbXSA1dhmifdPxqus0AziL07iiSmz+FCISmjFGq3VrJ5ZV
vrTXur1YgQJBAOH9YH6dWc2l3FQusvO/mPsW+MFI76i4oET0sOCCRGeVan3n5fNE
+GKcdhR8oTC0nAxog3DbiTVNLwtLN3qKytsCQBr/t4ht1v3n+CXSwyq0skr8uYRO
czEFgzvk1K6oIIMh48ZCl4p6URKjnlwKAK5lAC35jMAGrcTEp1d/EbtyAwECQBcK
mH4QWQmosZA7uq8zh8uCChba8uSG/oBJWodpgMP27gasUDu/envDbB6mnmCy6X4y
YcRt/c1bc0J5hsyNviUCQAR9m0KAhZGJ9DkATfAmr5Jj7VIBb5ylFCM6KiATihAE
zh+PVNRu3zMcuXpjqv7vBHQgMeENjIlPen6x2p7dHjk=
-----END RSA PRIVATE KEY-----
")
(define rsa-pub-pem
  "-----BEGIN PUBLIC KEY-----
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDatNX9qjgELVq3zs54UK6RbqCC
+HN6LTETTg5dxs1gPvEHEU1x3YlwSQ+8/0Ny3qxUaLAfbWoATFt1E45MkfQf5Q1S
kTLDi48ZUBjIL0Xe1+toFidI8jDK8BkMlVyEvB5mqA7kNyXVoWoM4S0uO4JItagO
zL2fw340RqLcV1qAWwIDAQAB
-----END PUBLIC KEY-----
")
(define ec-pem
  "-----BEGIN EC PRIVATE KEY-----
MHcCAQEEILn1DjcKRzWiCnvC46ExWHRx5jhNtNFCUcgbLuzNKYzkoAoGCCqGSM49
AwEHoUQDQgAEErCgnA4ZCWHesy0BJOb0v+i3Af+qXbLMkQ7rFvwMDNovGE7a2DlB
VTBrA4OFBS694ECj4eTBLfco/TIOoGqT7Q==
-----END EC PRIVATE KEY-----
")
(define ec-pub-pem
  "-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEErCgnA4ZCWHesy0BJOb0v+i3Af+q
XbLMkQ7rFvwMDNovGE7a2DlBVTBrA4OFBS694ECj4eTBLfco/TIOoGqT7Q==
-----END PUBLIC KEY-----
")

(define rsa-jwk
  '(("kty" . "RSA")
    ("n" .
     "2rTV_ao4BC1at87OeFCukW6ggvhzei0xE04OXcbNYD7xBxFNcd2JcEkPvP9Dct6sVGiwH21qAExbdROOTJH0H-UNUpEyw4uPGVAYyC9F3tfraBYnSPIwyvAZDJVchLweZqgO5Dcl1aFqDOEtLjuCSLWoDsy9n8N-NEai3FdagFs")
    ("e" . "AQAB")
    ("d" .
     "sve6CNrK_fgTPUhZQrFbOJ0bcjFXZconV5HPRcPR-glneQ4anqvXtO_EljcYfZ5jzKriPMVvMZFKYfK_xj7FUfSV8-BtSd4FnUTsNM74Lu0bsXf38N-ILsj7skQ1oLO68D0Ps0DXu9BxlGgoWovV_rqFRYZNVrEesa2_FzfjaQE")
    ("p" .
     "97_blmFVFdPp1z3nGuDZ7AkNAzmMRpEbXSA1dhmifdPxqus0AziL07iiSmz-FCISmjFGq3VrJ5ZVvrTXur1YgQ")
    ("q" .
     "4f1gfp1ZzaXcVC6y87-Y-xb4wUjvqLigRPSw4IJEZ5Vqfefl80T4Ypx2FHyhMLScDGiDcNuJNU0vC0s3eorK2w")
    ("dp" .
     "Gv-3iG3W_ef4JdLDKrSySvy5hE5zMQWDO-TUrqgggyHjxkKXinpREqOeXAoArmUALfmMwAatxMSnV38Ru3IDAQ")
    ("dq" .
     "FwqYfhBZCaixkDu6rzOHy4IKFtry5Ib-gElah2mAw_buBqxQO796e8NsHqaeYLLpfjJhxG39zVtzQnmGzI2-JQ")
    ("qi" .
     "BH2bQoCFkYn0OQBN8CavkmPtUgFvnKUUIzoqIBOKEATOH49U1G7fMxy5emOq_u8EdCAx4Q2MiU96frHant0eOQ")))
(define ec-jwk
  '(("kty" . "EC")
    ("crv" . "P-256")
    ("x" . "ErCgnA4ZCWHesy0BJOb0v-i3Af-qXbLMkQ7rFvwMDNo")
    ("y" . "LxhO2tg5QVUwawODhQUuveBAo-HkwS33KP0yDqBqk-0")
    ("d" . "ufUONwpHNaIKe8LjoTFYdHHmOE200UJRyBsu7M0pjOQ")))

;; --- HMAC and base64url (RFC 4231 test case 2; RFC 2202) -------------------------

(test-equal "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"
            (bytevector->hex (hmac-sha1
                              (string->utf8 "Jefe")
                              (string->utf8 "what do ya want for nothing?"))))
(test-equal
 "af45d2e376484031617f78d2b58a6b1b9c7ef464f5a01b47e42ec3736322445e8e2240ca5e69e2c78b3239ecfab21649"
 (bytevector->hex (hmac-sha384 (string->utf8 "Jefe")
                               (string->utf8
                                "what do ya want for nothing?"))))
(test-equal
 "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737"
 (bytevector->hex (hmac-sha512 (string->utf8 "Jefe")
                               (string->utf8
                                "what do ya want for nothing?"))))
;; a key longer than the block is hashed first (RFC 4231 test case 6)
(test-equal
 "4ece084485813e9088d2c63a041bc5b44f9ef1012a2b588f3cd11f05033ac4c60c2ef6ab4030fe8296248df163f44952"
 (bytevector->hex (hmac-sha384 (make-bytevector 131 #xaa)
                               (string->utf8
                                "Test Using Larger Than Block-Size Key - Hash Key First"))))

(test-equal "-_-_" (base64url-encode (bytevector 251 255 191)))
(test-equal (bytevector 251 255 191) (base64url-decode "-_-_"))
(test-equal '("" "YQ" "YWI" "YWJj")
            (map (lambda (s) (base64url-encode (string->utf8 s)))
                 '("" "a" "ab" "abc")))
(test-equal (string->utf8 "ab") (base64url-decode "YWI="))
(test-error (base64url-decode "a+b"))
(test-error (base64url-decode "abcde"))

;; --- RSA -------------------------------------------------------------------------

(define rsa-priv (pem->key rsa-pem))
(define rsa-pub (pem->key rsa-pub-pem))

;; PKCS#1 v1.5 is deterministic: OpenSSL's signature
(test-equal
 "b8db3da3bd1df1705cbede64ded696c2967f94283dd64ddbbc4533381eebf9b439996bfc07efe072f18eefe7c9b8a0bd8fb63a6e92737b76ddc40666b8ccd000a87d991b211ec0ab16c6a08ef24bc0076a6f1895c2cf17340eca8b95f9c2c25dc68690524c2993cf95929b38f552025765998c60fd7029b7eca94384de6e2a41"
 (bytevector->hex (rsa-sign rsa-priv msg)))
(test-assert (rsa-verify rsa-pub msg
                         (hex->bytevector
                          "b8db3da3bd1df1705cbede64ded696c2967f94283dd64ddbbc4533381eebf9b439996bfc07efe072f18eefe7c9b8a0bd8fb63a6e92737b76ddc40666b8ccd000a87d991b211ec0ab16c6a08ef24bc0076a6f1895c2cf17340eca8b95f9c2c25dc68690524c2993cf95929b38f552025765998c60fd7029b7eca94384de6e2a41")))
(for-each (lambda (alg)
            (let ((sig (rsa-sign rsa-priv msg alg)))
              (test-equal 128 (bytevector-length sig))
              (test-assert (rsa-verify rsa-pub msg sig alg))
              (test-assert (not (rsa-verify rsa-pub
                                            (string->utf8 "test messagE")
                                            sig
                                            alg)))))
          '(rs256 rs384 rs512 ps256 ps384))
;; PSS with SHA-512 needs a key of 1040 bits or more
(test-error (rsa-sign rsa-priv msg 'ps512))
;; PSS is randomized
(test-assert (not (equal? (rsa-sign rsa-priv msg 'ps256)
                          (rsa-sign rsa-priv msg 'ps256))))
;; the algorithm is part of the signature
(test-assert (not (rsa-verify rsa-pub msg
                              (rsa-sign rsa-priv msg 'rs256)
                              'rs384)))
(test-assert (not (rsa-verify rsa-pub msg
                              (rsa-sign rsa-priv msg 'ps256)
                              'rs256)))
(test-assert (not (rsa-verify rsa-pub msg (bytevector 1 2 3))))
(test-error (rsa-sign rsa-priv msg 'hs256))
(test-error (rsa-sign (bytevector 1 2 3) msg))
(test-error (rsa-verify (bytevector 1 2 3) msg (bytevector 1)))

(let ((keys (rsa-generate-keypair 1024)))
  (test-assert (rsa-verify (car keys)
                           msg
                           (rsa-sign (cadr keys) msg 'ps384)
                           'ps384)))

;; --- ECDSA -------------------------------------------------------------------------

(define ec-priv (pem->key ec-pem))
(define ec-pub (pem->key ec-pub-pem))

(test-assert (ecdsa-verify ec-pub msg
                           (hex->bytevector
                            "b724f06efe9aac3e744702cb6ac367952a5837889561bb724bcd0a6a66b41db9d690d1e8644292ac78b14e36e606426382479bca7d67ae2d6a1e29d85d6da2e3")))
(let ((sig (ecdsa-sign ec-priv msg)))
  (test-equal 64 (bytevector-length sig))
  (test-assert (ecdsa-verify ec-pub msg sig))
  (test-assert (not (ecdsa-verify ec-pub (string->utf8 "other") sig)))
  (test-assert (not (ecdsa-verify ec-pub msg (bytevector-copy sig 0 63)))))
(for-each (lambda (curve size)
            (let* ((keys (ecdsa-generate-keypair curve))
                   (sig (ecdsa-sign (cadr keys) msg)))
              (test-equal size (bytevector-length sig))
              (test-assert (ecdsa-verify (car keys) msg sig))
              (test-equal curve (cdr (assq 'curve (key-info (car keys)))))
              (test-equal curve (cdr (assq 'curve (key-info (cadr keys)))))))
          '(p256 p384)
          '(64 96))
(test-error (ecdsa-generate-keypair 'p521))
(test-error (ecdsa-sign rsa-priv msg))
(test-error (ecdsa-verify rsa-pub msg (make-bytevector 64 0)))

;; --- keys --------------------------------------------------------------------------

(test-equal '((type . rsa) (kind . private) (bits . 1024))
            (key-info rsa-priv))
(test-equal '((type . rsa) (kind . public) (bits . 1024)) (key-info rsa-pub))
(test-equal '((type . ec) (kind . private) (curve . p256)) (key-info ec-priv))
(test-equal rsa-pub (private-key->public-key rsa-priv))
(test-equal ec-pub (private-key->public-key ec-priv))
(test-equal rsa-pub (private-key->public-key rsa-pub))

;; PEM: the older forms are converted, the new ones kept
(test-equal rsa-priv (pem->key (key->pem rsa-priv)))
(test-equal "-----BEGIN PRIVATE KEY-----"
            (substring (key->pem rsa-priv) 0 27))
(test-equal "-----BEGIN PUBLIC KEY-----\n" (substring (key->pem ec-pub) 0 27))
;; the PKCS#1 key inside the SubjectPublicKeyInfo
(test-equal rsa-pub
            (pem->key (pem-encode "RSA PUBLIC KEY"
                                  (bytevector-copy rsa-pub 22))))
(test-equal '(("A" . #u8(1 2)) ("B" . #u8(3)))
            (pem-decode (string-append "text\n"
                                       (pem-encode "A" (bytevector 1 2))
                                       "between\n"
                                       (pem-encode "B" (bytevector 3)))))
(test-equal "-----BEGIN X-----\nAQI=\n-----END X-----\n"
            (pem-encode "X" (bytevector 1 2)))
;; lines of 64 characters
(test-equal '(17 64 64 8 15)
            (let loop ((l (string->list
                           (pem-encode "X" (make-bytevector 100 0))))
                       (n 0)
                       (acc '()))
              (cond ((null? l) (reverse acc))
                    ((char=? (car l) #\newline) (loop (cdr l) 0 (cons n acc)))
                    (else (loop (cdr l) (+ n 1) acc)))))
(test-error (pem->key "no key here"))
(test-error (pem->key (pem-encode "CERTIFICATE" (bytevector 48 0))))
(test-error (pem-decode "-----BEGIN X-----\nAQI=\n"))

;; JWK: the same keys as OpenSSL's
(test-equal rsa-priv (jwk->key rsa-jwk))
(test-equal rsa-pub
            (jwk->key (list (assoc "kty" rsa-jwk)
                            (assoc "n" rsa-jwk)
                            (assoc "e" rsa-jwk))))
(test-equal ec-pub
            (jwk->key (list (assoc "kty" ec-jwk)
                            (assoc "crv" ec-jwk)
                            (assoc "x" ec-jwk)
                            (assoc "y" ec-jwk))))
(test-equal ec-priv (jwk->key ec-jwk))
(test-equal rsa-jwk (key->jwk rsa-priv))
(test-equal ec-jwk (key->jwk ec-priv))
(test-equal '("kty" "n" "e") (map car (key->jwk rsa-pub)))
(test-error (jwk->key '(("kty" . "oct") ("k" . "AAAA"))))
(test-error (jwk->key '(("kty" . "EC")
                        ("crv" . "P-521")
                        ("x" . "AA")
                        ("y" . "AA"))))
(test-error (key-info (bytevector 1 2 3)))

(test-end "scm crypto sign")
