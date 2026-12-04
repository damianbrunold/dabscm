(define-library (scm crypto jwt)
  (import (scheme base)
          (scheme time)
          (scm crypto)
          (scm crypto keys)
          (scm json simple))
  (export jwt-decode
          jwt-encode
          jwt-header
          jwt-payload)
  (begin
    ;; JSON Web Tokens (RFC 7519) signed as JWS (RFC 7515) with the
    ;; algorithms of RFC 7518: HS256/384/512 (HMAC), RS256/384/512 (RSA
    ;; PKCS#1 v1.5), PS256/384/512 (RSA PSS), ES256/384 (ECDSA). Claims are
    ;; alists as (scm json simple) reads JSON objects.
    ;;
    ;; A token says which algorithm signed it; a verifier must not believe
    ;; that alone. jwt-decode accepts only algorithms that fit the key: a
    ;; secret (a bytevector that is not a DER key) only HS*, an RSA key only
    ;; RS* and PS*, an EC key only the ES* of its curve; never "none".

    (define (jwt-error msg . irritants)
      (apply error (string-append "jwt: " msg) irritants))

    (define algorithms
      ;; name kind hash/curve
      '((hs256 . "HS256")
        (hs384 . "HS384")
        (hs512 . "HS512")
        (rs256 . "RS256")
        (rs384 . "RS384")
        (rs512 . "RS512")
        (ps256 . "PS256")
        (ps384 . "PS384")
        (ps512 . "PS512")
        (es256 . "ES256")
        (es384 . "ES384")))

    (define (alg-name alg)
      (cond ((assq alg algorithms) => cdr)
            (else (jwt-error "unknown algorithm" alg))))

    (define (alg-symbol name)
      (let loop ((l algorithms))
        (cond ((null? l) #f)
              ((equal? (cdar l) name) (caar l))
              (else (loop (cdr l))))))

    ;; the kind of a key: (rsa), (ec . curve) or (secret)
    (define (key-kind key)
      (unless (bytevector? key) (jwt-error "a key must be a bytevector" key))
      (let ((info (guard (e (else #f)) (key-info key))))
        (cond ((not info) '(secret))
              ((eq? (cdr (assq 'type info)) 'rsa)
               (cons 'rsa (cdr (assq 'kind info))))
              (else (cons 'ec (cdr (assq 'curve info)))))))

    (define (fits? alg kind)
      (case (car kind)
        ((secret) (memq alg '(hs256 hs384 hs512)))
        ((rsa) (memq alg '(rs256 rs384 rs512 ps256 ps384 ps512)))
        (else (eq? alg (if (eq? (cdr kind) 'p384) 'es384 'es256)))))

    (define (hmac-of alg)
      (case alg
        ((hs256) hmac-sha256)
        ((hs384) hmac-sha384)
        (else hmac-sha512)))

    (define (sign alg key input)
      (case alg
        ((hs256 hs384 hs512) ((hmac-of alg) key input))
        ((es256 es384) (ecdsa-sign key input))
        (else (rsa-sign key input alg))))

    (define (verify alg key input sig)
      (case alg
        ((hs256 hs384 hs512)
         (constant-time-bytevector=? ((hmac-of alg) key input) sig))
        ((es256 es384) (ecdsa-verify key input sig))
        (else (rsa-verify key input sig alg))))

    (define (option options name default)
      (let ((p (assq name options))) (if p (cdr p) default)))

    (define (now-seconds) (exact (floor (current-second))))

    (define (b64-json x) (base64url-encode (string->utf8 (json->string x))))

    (define (jwt-encode claims key . options)
      "Syntax: (jwt-encode claims key [options])
Library: (scm crypto jwt)
Description: Returns a signed JWT with the claims, an alist such as
  ((\"sub\" . \"ada\") (\"admin\" . #t)). key is a secret (a bytevector of
  at least 32 bytes, for HS256; a string is taken as its UTF-8 bytes) or
  a private key (PKCS#8 DER, from
  rsa-generate-keypair, ecdsa-generate-keypair or pem->key). options is
  an alist:
    (algorithm . hs256)  the algorithm, by default HS256 for a secret,
                         RS256 for an RSA key, ES256 or ES384 for an EC key;
                         also hs384 hs512 rs384 rs512 ps256 ps384 ps512
    (expires-in . secs)  adds iat (now) and exp (now + secs)
    (kid . \"key-1\")     the key's id in the header, for key rotation
    (header . alist)     more header members
Example:
  (define secret (random-bytes 32))
  (define token (jwt-encode '((\"sub\" . \"ada\")) secret '((expires-in . 3600))))
  (cdr (assoc \"sub\" (jwt-decode token secret))) => \"ada\""
      (let* ((options (if (pair? options) (car options) '()))
             (key (if (string? key) (string->utf8 key) key))
             (kind (key-kind key))
             (alg (option options
                          'algorithm
                          (case (car kind)
                            ((secret) 'hs256)
                            ((rsa) 'rs256)
                            (else (if (eq? (cdr kind) 'p384)
                                      'es384
                                      'es256))))))
        (alg-name alg)
        (unless (fits? alg kind)
          (jwt-error "the algorithm does not fit the key" alg))
        (when (and (eq? (car kind) 'secret) (< (bytevector-length key) 32))
          (jwt-error "an HMAC secret needs at least 32 bytes"))
        (when (and (memq (car kind) '(rsa)) (not (eq? (cdr kind) 'private)))
          (jwt-error "signing needs a private key"))
        (let* ((now (option options 'time (now-seconds)))
               (exp (option options 'expires-in #f))
               (claims (if exp
                           (append (remove-keys claims '("iat" "exp"))
                                   (list (cons "iat" now)
                                         (cons "exp" (+ now exp))))
                           claims))
               (header (append (list (cons "alg" (alg-name alg))
                                     (cons "typ" "JWT"))
                               (let ((kid (option options 'kid #f)))
                                 (if kid (list (cons "kid" kid)) '()))
                               (option options 'header '())))
               (input (string-append (b64-json header)
                                     "."
                                     (b64-json claims))))
          (string-append input "."
                         (base64url-encode
                          (sign alg key (string->utf8 input)))))))

    (define (remove-keys alist names)
      (cond ((null? alist) '())
            ((member (caar alist) names) (remove-keys (cdr alist) names))
            (else (cons (car alist) (remove-keys (cdr alist) names)))))

    ;; (header-b64 payload-b64 signature-b64)
    (define (split-token token)
      (unless (string? token) (jwt-error "a token must be a string" token))
      (let* ((n (string-length token))
             (d1 (let loop ((i 0))
                   (cond ((= i n) #f)
                         ((char=? (string-ref token i) #\.) i)
                         (else (loop (+ i 1))))))
             (d2 (and d1
                      (let loop ((i (+ d1 1)))
                        (cond ((= i n) #f)
                              ((char=? (string-ref token i) #\.) i)
                              (else (loop (+ i 1))))))))
        (unless
            (and d2
                 (not (let loop ((i (+ d2 1)))
                        (and (< i n)
                             (or (char=? (string-ref token i) #\.)
                                 (loop (+ i 1)))))))
          (jwt-error "not a signed JWT (three parts separated by dots)"))
        (list (substring token 0 d1)
              (substring token (+ d1 1) d2)
              (substring token (+ d2 1) n))))

    (define (decode-json part what)
      (define (bad why)
        (jwt-error (string-append "the " what " is not " why)))
      (let
          ((v (guard (e (else (bad "base64url JSON")))
                (json-parse (utf8->string (base64url-decode part))))))
        (unless (and (list? v) (every-pair? v)) (bad "a JSON object"))
        v))

    (define (json-object? x) (and (pair? x) (list? x) (every-pair? x)))

    (define (every-pair? l)
      (or (null? l)
          (and (pair? (car l)) (string? (caar l)) (every-pair? (cdr l)))))

    (define (jwt-header token)
      "Syntax: (jwt-header token)
Library: (scm crypto jwt)
Description: Returns the header of a JWT as an alist, without checking the
  signature: to see its alg and kid before choosing the key.
Example:
  (cdr (assoc \"alg\" (jwt-header token))) => \"HS256\""
      (decode-json (car (split-token token)) "header"))

    (define (jwt-payload token)
      "Syntax: (jwt-payload token)
Library: (scm crypto jwt)
Description: Returns the claims of a JWT as an alist WITHOUT checking the
  signature or the times: for logs and debugging only. Use jwt-decode
  for everything else.
Example:
  (cdr (assoc \"sub\" (jwt-payload token))) => \"ada\""
      (decode-json (cadr (split-token token)) "payload"))

    (define (ref alist name) (let ((p (assoc name alist))) (and p (cdr p))))

    ;; the candidate keys: a list of (key kid alg-or-#f)
    (define (candidate-keys keys)
      (cond ((bytevector? keys) (list (list keys #f #f)))
            ((string? keys) (list (list (string->utf8 keys) #f #f)))
            ((and (json-object? keys) (assoc "keys" keys))
             ;; a JWKS
             (let ((ks (ref keys "keys")))
               (unless (vector? ks) (jwt-error "a JWKS needs an array keys"))
               (let loop ((l (vector->list ks))
                          (acc '()))
                 (if (null? l)
                     (reverse acc)
                     (let* ((jwk (car l))
                            (use (ref jwk "use"))
                            (key (and (or (not use) (equal? use "sig"))
                                      (guard (e (else #f)) (jwk->key jwk)))))
                       (loop (cdr l)
                             (if key
                                 (cons (list
                                        key
                                        (ref jwk "kid")
                                        (let ((a (ref jwk "alg")))
                                          (and (string? a) (alg-symbol a))))
                                       acc)
                                 acc)))))))
            ((and (json-object? keys) (assoc "kty" keys))
             (candidate-keys (list (cons "keys" (vector keys)))))
            ((list? keys) (apply append (map candidate-keys keys)))
            (else (jwt-error
                   "keys must be a key, a list of keys, a JWK or a JWKS"
                   keys))))

    (define (jwt-decode token keys . options)
      "Syntax: (jwt-decode token keys [options])
Library: (scm crypto jwt)
Description: Checks a JWT and returns its claims, an alist; a token that
  does not pass is an error, whose message says why (bad signature,
  expired, wrong audience ...). keys is a secret (bytevector or string), a
  public key
  (SubjectPublicKeyInfo DER), a JWK or a JWKS (an alist as (scm json
  simple) reads them, as from an OpenID provider's jwks_uri), or a list
  of these; with a kid in the token, only keys with that kid are tried.
  The algorithm must fit the key (see the library's description). options
  is an alist:
    (algorithms . (rs256 ...))  accept only these
    (audience . \"my-app\")       aud must contain it (a string or a list)
    (issuer . \"https://...\")    iss must be it
    (required . (\"exp\" ...))    claims that must be present
    (leeway . 60)               seconds of tolerance for exp and nbf
    (time . seconds)            instead of now
  exp and nbf are checked when present.
Example:
  (jwt-decode token (jwk->key jwk) '((audience . \"my-app\") (required . (\"exp\"))))"
      (let* ((options (if (pair? options) (car options) '()))
             (parts (split-token token))
             (header (decode-json (car parts) "header"))
             (claims (decode-json (cadr parts) "payload"))
             (alg (let ((a (ref header "alg")))
                    (or (and (string? a) (alg-symbol a))
                        (jwt-error "unsupported alg" a))))
             (allowed (option options 'algorithms #f))
             (kid (ref header "kid"))
             (sig (let
                      ((bv (guard (e (else #f))
                             (base64url-decode (caddr parts)))))
                    ;; one encoding per signature: no unused bits set
                    (unless
                        (and bv
                             (string=? (base64url-encode bv) (caddr parts)))
                      (jwt-error "the signature is not base64url"))
                    bv))
             (input (string->utf8 (string-append (car parts)
                                                 "."
                                                 (cadr parts)))))
        (when (ref header "crit")
          (jwt-error "unsupported critical header members"))
        (when (and allowed (not (memq alg allowed)))
          (jwt-error "the algorithm is not accepted" (alg-name alg)))
        (let* ((cands (candidate-keys keys))
               (cands (if (string? kid)
                          (let
                              ((with-kid
                                (filter-list
                                 (lambda (c) (equal? (cadr c) kid))
                                 cands)))
                            ;; keys without ids still serve tokens with one
                            (if (null? with-kid)
                                (filter-list (lambda (c) (not (cadr c)))
                                             cands)
                                with-kid))
                          cands))
               (cands (filter-list (lambda (c)
                                     (and
                                      (or (not (caddr c)) (eq? (caddr c) alg))
                                      (fits? alg (key-kind (car c)))))
                                   cands)))
          (when (null? cands)
            (jwt-error "no key fits the token" (alg-name alg) kid))
          (unless
              (let loop ((l cands))
                (and (pair? l)
                     (or (guard (e (else #f)) (verify alg (caar l) input sig))
                         (loop (cdr l)))))
            (jwt-error "bad signature")))
        (check-claims claims options)
        claims))

    (define (filter-list keep? l)
      (cond ((null? l) '())
            ((keep? (car l)) (cons (car l) (filter-list keep? (cdr l))))
            (else (filter-list keep? (cdr l)))))

    (define (check-claims claims options)
      (let ((now (option options 'time (now-seconds)))
            (leeway (option options 'leeway 0))
            (exp (ref claims "exp"))
            (nbf (ref claims "nbf"))
            (audience (option options 'audience #f))
            (issuer (option options 'issuer #f)))
        (for-each (lambda (name)
                    (unless (assoc name claims)
                      (jwt-error "a required claim is missing" name)))
                  (option options 'required '()))
        (when exp
          (unless (real? exp) (jwt-error "exp is not a number"))
          (when (>= now (+ exp leeway)) (jwt-error "the token has expired")))
        (when nbf
          (unless (real? nbf) (jwt-error "nbf is not a number"))
          (when (< (+ now leeway) nbf)
            (jwt-error "the token is not valid yet")))
        (when issuer
          (unless (equal? (ref claims "iss") issuer)
            (jwt-error "wrong issuer" (ref claims "iss"))))
        (when audience
          (let ((aud (ref claims "aud"))
                (wanted (if (list? audience) audience (list audience))))
            (unless (let ((have (cond ((string? aud) (list aud))
                                      ((vector? aud) (vector->list aud))
                                      (else '()))))
                      (let loop ((w wanted))
                        (and (pair? w)
                             (or (member (car w) have) (loop (cdr w))))))
              (jwt-error "wrong audience" aud))))))))
