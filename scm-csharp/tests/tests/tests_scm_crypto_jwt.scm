;; Tests for (scm crypto jwt). The fixed tokens: jwt.io's HS256 example, and
;; an RS256 token made with Python's cryptography from the key below.

(import (scheme base)
        (scm crypto)
        (scm crypto jwt)
        (scm crypto keys)
        (scm json simple)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm crypto jwt")

(define (message thunk)
  (guard (e ((error-object? e) (error-object-message e)))
    (thunk)
    'no-error))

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
(define rsa-priv (pem->key rsa-pem))
(define rsa-pub (private-key->public-key rsa-priv))

(define t0 1700000000)
(define claims '(("sub" . "ada") ("admin" . #t)))

;; --- fixed tokens ------------------------------------------------------------------

(define jwt-io
  "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c")
(test-equal '(("sub" . "1234567890")
              ("name" . "John Doe")
              ("iat" . 1516239022))
            (jwt-decode jwt-io "your-256-bit-secret"))
(test-equal '(("alg" . "HS256") ("typ" . "JWT")) (jwt-header jwt-io))
(test-equal "John Doe" (cdr (assoc "name" (jwt-payload jwt-io))))

(define python-rs256
  "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCIsImtpZCI6ImsxIn0.eyJzdWIiOiJhZGEiLCJhZG1pbiI6dHJ1ZSwiaWF0IjoxNzAwMDAwMDAwLCJleHAiOjE3MDAwMDM2MDB9.oWhKdtPJQumwWUn6vpSijXI8P7-a0RtH_T8jxT6mzLZkq8t0UtwRKojL_QjS_8jM-13DCkR9hfXiMu6L9iNFYCDHAcj-RJPTku3g7h9VIByXYGhzQfNuC9W8ClQArMBTw98xIk3i3mcwpG1d5q525IWMuXyyri0uxeBUny6bdew")
;; PKCS#1 v1.5 signatures are deterministic: the same token
(test-equal python-rs256
            (jwt-encode claims rsa-priv
                        (list '(kid . "k1")
                              '(expires-in . 3600)
                              (cons 'time t0))))
(test-equal '(("sub" . "ada")
              ("admin" . #t)
              ("iat" . 1700000000)
              ("exp" . 1700003600))
            (jwt-decode python-rs256 rsa-pub (list (cons 'time (+ t0 10)))))

;; --- algorithms ----------------------------------------------------------------------

(define secret (random-bytes 32))
(define ec256 (ecdsa-generate-keypair 'p256))
(define ec384 (ecdsa-generate-keypair 'p384))

(define (round-trip key-priv key-pub alg)
  (let ((t (jwt-encode claims key-priv (list (cons 'algorithm alg)))))
    (and (equal? (cdr (assoc "alg" (jwt-header t)))
                 (string-upcase* (symbol->string alg)))
         (jwt-decode t key-pub))))

(define (string-upcase* s)
  (list->string (map (lambda (c)
                       (if (char<=? #\a c #\z)
                           (integer->char (- (char->integer c) 32))
                           c))
                     (string->list s))))

(for-each (lambda (alg) (test-equal claims (round-trip secret secret alg)))
          '(hs256 hs384 hs512))
(for-each (lambda (alg) (test-equal claims (round-trip rsa-priv rsa-pub alg)))
          '(rs256 rs384 rs512 ps256 ps384))
(test-equal claims (round-trip (cadr ec256) (car ec256) 'es256))
(test-equal claims (round-trip (cadr ec384) (car ec384) 'es384))
;; the default algorithm follows the key
(test-equal "ES384"
            (cdr (assoc "alg" (jwt-header (jwt-encode claims (cadr ec384))))))
(test-equal "RS256"
            (cdr (assoc "alg" (jwt-header (jwt-encode claims rsa-priv)))))
(test-equal "HS256"
            (cdr (assoc "alg" (jwt-header (jwt-encode claims secret)))))
;; a string secret is its UTF-8 bytes
(test-equal claims
            (jwt-decode (jwt-encode claims "a string secret of 32 characters")
                        (string->utf8 "a string secret of 32 characters")))

(test-error (jwt-encode claims (random-bytes 16)))
(test-error (jwt-encode claims secret '((algorithm . rs256))))
(test-error (jwt-encode claims rsa-priv '((algorithm . es256))))
(test-error (jwt-encode claims rsa-pub))
(test-error (jwt-encode claims (cadr ec256) '((algorithm . es384))))
(test-error (jwt-encode claims secret '((algorithm . none))))

;; header members
(let
    ((t (jwt-encode claims secret
                    '((kid . "2024-01") (header . (("cty" . "x")))))))
  (test-equal '(("alg" . "HS256")
                ("typ" . "JWT")
                ("kid" . "2024-01")
                ("cty" . "x"))
              (jwt-header t)))

;; --- rejected tokens -------------------------------------------------------------------

(define good (jwt-encode claims secret))

(test-equal "jwt: bad signature"
            (message (lambda () (jwt-decode good (random-bytes 32)))))
;; payload changed
(let* ((parts (let loop ((s good) (acc '()) (start 0) (i 0))
                (cond ((= i (string-length s))
                       (reverse (cons (substring s start i) acc)))
                      ((char=? (string-ref s i) #\.)
                       (loop s
                             (cons (substring s start i) acc)
                             (+ i 1)
                             (+ i 1)))
                      (else (loop s acc start (+ i 1))))))
       (forged (string-append (car parts)
                              "."
                              (base64url-encode
                               (string->utf8 "{\"sub\":\"root\"}"))
                              "."
                              (caddr parts))))
  (test-equal "jwt: bad signature"
              (message (lambda () (jwt-decode forged secret)))))
(test-equal "jwt: not a signed JWT (three parts separated by dots)"
            (message (lambda () (jwt-decode "abc.def" secret))))
(test-equal "jwt: not a signed JWT (three parts separated by dots)"
            (message (lambda ()
                       (jwt-decode (string-append good ".x") secret))))
(test-equal "jwt: the header is not base64url JSON"
            (message (lambda () (jwt-decode "a!b.c.d" secret))))

;; "none" and algorithms that do not fit the key
(define (unsigned header payload)
  (string-append (base64url-encode (string->utf8 header))
                 "."
                 (base64url-encode (string->utf8 payload))
                 "."))
(test-equal "jwt: unsupported alg"
            (message (lambda ()
                       (jwt-decode (unsigned "{\"alg\":\"none\"}" "{}")
                                   secret))))
;; an HS256 token whose secret is the RSA public key: refused for an RSA key
(let* ((input (string-append (base64url-encode
                              (string->utf8 "{\"alg\":\"HS256\"}"))
                             "."
                             (base64url-encode
                              (string->utf8 "{\"sub\":\"root\"}"))))
       (forged (string-append input "."
                              (base64url-encode
                               (hmac-sha256 rsa-pub (string->utf8 input))))))
  (test-equal "jwt: no key fits the token"
              (message (lambda () (jwt-decode forged rsa-pub)))))
(test-equal "jwt: no key fits the token"
            (message (lambda ()
                       (jwt-decode (jwt-encode claims (cadr ec384))
                                   (car ec256)))))
(test-equal "jwt: the algorithm is not accepted"
            (message (lambda ()
                       (jwt-decode good secret '((algorithms . (hs512)))))))
(test-equal claims (jwt-decode good secret '((algorithms . (hs256 rs256)))))
(test-equal "jwt: unsupported critical header members"
            (message (lambda ()
                       (jwt-decode (jwt-encode
                                    claims
                                    secret
                                    '((header . (("crit" . #("x"))))))
                                   secret))))

;; --- times and claims -----------------------------------------------------------------------

(define timed
  (jwt-encode '(("sub" . "ada")
                ("nbf" . 1700000100)
                ("iss" . "https://id.example")
                ("aud" . #("app" "api")))
              secret
              (list '(expires-in . 600) (cons 'time t0))))
(define (at t . more) (cons (cons 'time t) more))

(test-equal "jwt: the token is not valid yet"
            (message (lambda () (jwt-decode timed secret (at t0)))))
(test-equal "ada"
            (cdr (assoc "sub" (jwt-decode timed secret (at (+ t0 100))))))
(test-equal "jwt: the token has expired"
            (message (lambda () (jwt-decode timed secret (at (+ t0 600))))))
(test-equal "ada"
            (cdr (assoc "sub"
                        (jwt-decode timed secret
                                    (at (+ t0 650) '(leeway . 60))))))
(test-equal "ada"
            (cdr (assoc "sub"
                        (jwt-decode timed secret
                                    (at (+ t0 50) '(leeway . 60))))))
(test-equal "ada"
            (cdr (assoc "sub"
                        (jwt-decode timed secret
                                    (at (+ t0 200)
                                        '(audience . "api")
                                        '(issuer . "https://id.example"))))))
(test-equal "ada"
            (cdr (assoc "sub"
                        (jwt-decode timed secret
                                    (at (+ t0 200)
                                        '(audience . ("x" "app")))))))
(test-equal "jwt: wrong audience"
            (message (lambda ()
                       (jwt-decode timed secret
                                   (at (+ t0 200) '(audience . "web"))))))
(test-equal "jwt: wrong issuer"
            (message (lambda ()
                       (jwt-decode timed secret
                                   (at (+ t0 200)
                                       '(issuer . "https://evil"))))))
(test-equal "jwt: a required claim is missing"
            (message (lambda ()
                       (jwt-decode good secret '((required . ("exp")))))))
(test-equal "jwt: wrong audience"
            (message (lambda ()
                       (jwt-decode good secret '((audience . "app"))))))

;; --- keys: lists, JWK, JWKS ---------------------------------------------------------------

(define jwks
  (json-parse (json->string (list (cons
                                   "keys"
                                   (vector
                                    (append
                                     '(("kid" . "rsa-1")
                                       ("use" . "sig")
                                       ("alg" . "RS256"))
                                     (key->jwk rsa-pub))
                                    (append '(("kid" . "ec-1"))
                                            (key->jwk (car ec256)))
                                    (append '(("kid" . "enc") ("use" . "enc"))
                                            (key->jwk rsa-pub))))))))

(test-equal claims
            (jwt-decode (jwt-encode claims rsa-priv '((kid . "rsa-1"))) jwks))
(test-equal claims
            (jwt-decode (jwt-encode claims (cadr ec256) '((kid . "ec-1")))
                        jwks))
;; without kid, every key that fits is tried
(test-equal claims (jwt-decode (jwt-encode claims (cadr ec256)) jwks))
;; the JWK's alg restricts the key
(test-equal "jwt: no key fits the token"
            (message (lambda ()
                       (jwt-decode (jwt-encode
                                    claims
                                    rsa-priv
                                    '((kid . "rsa-1") (algorithm . ps256)))
                                   jwks))))
;; a key for encryption is not used
(test-equal "jwt: no key fits the token"
            (message (lambda ()
                       (jwt-decode (jwt-encode claims rsa-priv
                                               '((kid . "enc")))
                                   jwks))))
(test-equal "jwt: no key fits the token"
            (message (lambda ()
                       (jwt-decode (jwt-encode claims rsa-priv
                                               '((kid . "other")))
                                   jwks))))
;; a single JWK, and a list of keys (rotation)
(test-equal claims
            (jwt-decode (jwt-encode claims rsa-priv) (key->jwk rsa-pub)))
(test-equal claims (jwt-decode good (list (random-bytes 32) secret)))
(test-error (jwt-decode good 42))

(test-end "scm crypto jwt")
