(define-library (scm crypto keys)
  (import (scheme base)
          (scheme char)
          (scheme cxr)
          (scm crypto))
  (export jwk->key
          key->jwk
          key->pem
          key-info
          pem->key
          pem-decode
          pem-encode
          private-key->public-key)
  (begin
    ;; Keys of (scm crypto) are DER bytevectors: public keys as
    ;; SubjectPublicKeyInfo, private keys as PKCS#8. This library reads and
    ;; writes them as PEM text (also the older PKCS#1 and SEC1 forms OpenSSL
    ;; writes) and as JWK (RFC 7517, 7518), the form of OpenID Connect and
    ;; JWKS endpoints. RSA and EC (P-256, P-384) keys.

    ;; --- DER --------------------------------------------------------------------------

    ;; the element at i: (values tag content-start content-end)
    (define (der-at bv i)
      (let ((n (bytevector-length bv)))
        (when (> (+ i 2) n) (error "key: bad DER"))
        (let* ((tag (bytevector-u8-ref bv i))
               (l0 (bytevector-u8-ref bv (+ i 1))))
          (if (< l0 #x80)
              (begin
                (when (> (+ i 2 l0) n) (error "key: bad DER"))
                (values tag (+ i 2) (+ i 2 l0)))
              (let ((k (- l0 #x80)))
                (when (or (= k 0) (> k 4) (> (+ i 2 k) n))
                  (error "key: bad DER"))
                (let loop ((j 0) (len 0))
                  (if (< j k)
                      (loop (+ j 1)
                            (+ (* len 256) (bytevector-u8-ref bv (+ i 2 j))))
                      (let ((start (+ i 2 k)))
                        (when (> (+ start len) n) (error "key: bad DER"))
                        (values tag start (+ start len))))))))))

    ;; the elements of a constructed element's content: a list of
    ;; (tag . bytevector-of-content)
    (define (der-children bv start end)
      (let loop ((i start) (acc '()))
        (if (>= i end)
            (reverse acc)
            (let-values (((tag s e) (der-at bv i)))
              (loop e (cons (cons tag (bytevector-copy bv s e)) acc))))))

    (define (der-parse bv)
      (let-values (((tag s e) (der-at bv 0)))
        (cons tag (bytevector-copy bv s e))))

    (define (expect tag el)
      (unless (and (pair? el) (= (car el) tag)) (error "key: bad DER"))
      (cdr el))

    (define (seq-items el)
      (let ((c (expect #x30 el))) (der-children c 0 (bytevector-length c))))

    (define (der-length n)
      (cond ((< n #x80) (bytevector n))
            ((< n #x100) (bytevector #x81 n))
            ((< n #x10000) (bytevector #x82 (quotient n 256) (modulo n 256)))
            (else (bytevector #x83
                              (quotient n 65536)
                              (modulo (quotient n 256) 256)
                              (modulo n 256)))))

    (define (tlv tag content)
      (bytevector-append (bytevector tag)
                         (der-length (bytevector-length content))
                         content))

    (define (der-seq . items) (tlv #x30 (apply bytevector-append items)))

    ;; unsigned big-endian bytes <-> exact integers
    (define (bytes->integer bv)
      (let loop ((i 0) (n 0))
        (if (= i (bytevector-length bv))
            n
            (loop (+ i 1) (+ (* n 256) (bytevector-u8-ref bv i))))))

    (define (integer->bytes n . size)
      (let* ((bytes (let loop ((n n) (acc '()))
                      (if (= n 0)
                          acc
                          (loop (quotient n 256) (cons (modulo n 256) acc)))))
             (bytes (if (null? bytes) '(0) bytes))
             (pad (if (pair? size) (max 0 (- (car size) (length bytes))) 0)))
        (apply bytevector (append (make-list pad 0) bytes))))

    (define (der-int n)
      (let ((b (integer->bytes n)))
        (tlv #x02
             (if (>= (bytevector-u8-ref b 0) #x80)
                 (bytevector-append (bytevector 0) b)
                 b))))

    (define (int-value el) (bytes->integer (expect #x02 el)))

    ;; OIDs, as their DER content
    (define oid-rsa (bytevector #x2a #x86 #x48 #x86 #xf7 #x0d #x01 #x01 #x01))
    (define oid-ec (bytevector #x2a #x86 #x48 #xce #x3d #x02 #x01))
    (define oid-p256 (bytevector #x2a #x86 #x48 #xce #x3d #x03 #x01 #x07))
    (define oid-p384 (bytevector #x2b #x81 #x04 #x00 #x22))

    (define (curve-of-oid oid)
      (cond ((equal? oid oid-p256) 'p256)
            ((equal? oid oid-p384) 'p384)
            (else (error "key: unsupported curve"))))

    (define (curve-oid curve) (if (eq? curve 'p384) oid-p384 oid-p256))
    (define (curve-size curve) (if (eq? curve 'p384) 48 32))

    (define rsa-algorithm
      (der-seq (tlv #x06 oid-rsa) (tlv #x05 (bytevector))))
    (define (ec-algorithm curve)
      (der-seq (tlv #x06 oid-ec) (tlv #x06 (curve-oid curve))))

    (define (bit-string bv) (tlv #x03 (bytevector-append (bytevector 0) bv)))

    (define (bit-string-value el)
      (let ((c (expect #x03 el)))
        (when
            (or (= (bytevector-length c) 0)
                (not (= (bytevector-u8-ref c 0) 0)))
          (error "key: bad DER"))
        (bytevector-copy c 1)))

    ;; --- the parts of keys ---------------------------------------------------------------
    ;; RSA public: (rsa public n e); RSA private: (rsa private n e d p q dp dq qi);
    ;; EC public: (ec public curve point); EC private: (ec private curve d point-or-#f)

    (define (parse-spki der)
      (let* ((items (seq-items (der-parse der)))
             (alg (seq-items (car items)))
             (oid (expect #x06 (car alg)))
             (key (bit-string-value (cadr items))))
        (cond ((equal? oid oid-rsa)
               (let ((rsa (seq-items (der-parse key))))
                 (list 'rsa
                       'public
                       (int-value (car rsa))
                       (int-value (cadr rsa)))))
              ((equal? oid oid-ec)
               (list 'ec 'public (curve-of-oid (expect #x06 (cadr alg))) key))
              (else (error "key: unsupported key type")))))

    (define (parse-rsa-private items)
      ;; RSAPrivateKey: version n e d p q dp dq qi
      (cons* 'rsa 'private (map int-value (list-head (cdr items) 8))))

    (define (parse-sec1 items curve)
      ;; ECPrivateKey: 1, d, [0] parameters, [1] public key
      (let* ((d (bytes->integer (expect #x04 (cadr items))))
             (params (assv #xa0 (cddr items)))
             (pub (assv #xa1 (cddr items)))
             (curve (or curve
                        (and params
                             (curve-of-oid
                              (expect #x06 (der-parse (cdr params)))))
                        (error "key: EC key without its curve"))))
        (list 'ec
              'private
              curve
              d
              (and pub (bit-string-value (der-parse (cdr pub)))))))

    (define (parse-pkcs8 der)
      (let* ((items (seq-items (der-parse der)))
             (alg (seq-items (cadr items)))
             (oid (expect #x06 (car alg)))
             (inner (seq-items (der-parse (expect #x04 (caddr items))))))
        (cond ((equal? oid oid-rsa) (parse-rsa-private inner))
              ((equal? oid oid-ec)
               (parse-sec1 inner (curve-of-oid (expect #x06 (cadr alg)))))
              (else (error "key: unsupported key type")))))

    ;; the parts of a DER key, SPKI or PKCS#8
    (define (key-parts der)
      (unless (bytevector? der) (error "key: expected a DER bytevector" der))
      (let ((items (seq-items (der-parse der))))
        (if (and (pair? items) (= (caar items) #x02))
            (parse-pkcs8 der)
            (parse-spki der))))

    (define (cons* x . rest) (if (null? rest) x (cons x (apply cons* rest))))

    (define (list-head l k)
      (if (= k 0) '() (cons (car l) (list-head (cdr l) (- k 1)))))

    (define (parts->der p)
      (case (car p)
        ((rsa)
         (if (eq? (cadr p) 'public)
             (der-seq rsa-algorithm
                      (bit-string (der-seq (der-int (caddr p))
                                           (der-int (cadddr p)))))
             (der-seq (der-int 0)
                      rsa-algorithm
                      (tlv #x04
                           (apply der-seq
                                  (der-int 0)
                                  (map der-int (cddr p)))))))
        (else (let ((curve (caddr p)))
                (if (eq? (cadr p) 'public)
                    (der-seq (ec-algorithm curve) (bit-string (cadddr p)))
                    (let ((point (list-ref p 4)))
                      (der-seq (der-int 0)
                               (ec-algorithm curve)
                               (tlv #x04
                                    (apply
                                     der-seq
                                     (der-int 1)
                                     (tlv
                                      #x04
                                      (integer->bytes (cadddr p)
                                                      (curve-size curve)))
                                     (if point
                                         (list (tlv #xa1 (bit-string point)))
                                         '()))))))))))

    ;; --- public procedures -------------------------------------------------------------

    (define (key-info der)
      "Syntax: (key-info key)
Library: (scm crypto keys)
Description: Returns an alist describing a key (a DER bytevector as (scm
  crypto) uses it): type (rsa or ec), kind (public or private), and bits
  for RSA or curve (p256, p384) for EC.
Example:
  (key-info (car (ecdsa-generate-keypair)))
    => ((type . ec) (kind . public) (curve . p256))"
      (let ((p (key-parts der)))
        (list (cons 'type (car p))
              (cons 'kind (cadr p))
              (if (eq? (car p) 'rsa)
                  (cons 'bits
                        (let loop ((n (caddr p))
                                   (b 0))
                          (if (= n 0) b (loop (quotient n 2) (+ b 1)))))
                  (cons 'curve (caddr p))))))

    (define (private-key->public-key der)
      "Syntax: (private-key->public-key key)
Library: (scm crypto keys)
Description: Returns the public key (SubjectPublicKeyInfo DER) of a private
  key (PKCS#8 DER); a public key is returned as it is. An EC private key
  must contain its public key, as those of ecdsa-generate-keypair on .NET
  and natively, of OpenSSL and of JWK do; the JVM's do not.
Example:
  (equal? (private-key->public-key (cadr keys)) (car keys)) => #t"
      (let ((p (key-parts der)))
        (cond ((eq? (cadr p) 'public) der)
              ((eq? (car p) 'rsa)
               (parts->der (list 'rsa 'public (caddr p) (cadddr p))))
              ((list-ref p 4)
               (parts->der (list 'ec 'public (caddr p) (list-ref p 4))))
              (else (error "private-key->public-key: no EC point")))))

    ;; --- PEM ---------------------------------------------------------------------------

    (define (pem-decode text)
      "Syntax: (pem-decode string)
Library: (scm crypto keys)
Description: Returns the PEM blocks of string (RFC 7468) as a list of
  (label . bytevector), such as (\"PUBLIC KEY\" . #u8(48 ...)); text
  around the blocks is ignored.
Example:
  (pem-decode \"-----BEGIN X-----\\nAQI=\\n-----END X-----\\n\") => ((\"X\" . #u8(1 2)))"
      (let ((n (string-length text)))
        (define (find s from)
          (let ((k (string-length s)))
            (let loop ((i from))
              (cond ((> (+ i k) n) #f)
                    ((string=? s (substring text i (+ i k))) i)
                    (else (loop (+ i 1)))))))
        (let loop ((from 0) (acc '()))
          (let ((b (find "-----BEGIN " from)))
            (if (not b)
                (reverse acc)
                (let* ((le (find "-----" (+ b 11)))
                       (label (and le (substring text (+ b 11) le)))
                       (end-marker (and
                                    label
                                    (string-append "-----END " label
                                                   "-----")))
                       (e (and end-marker (find end-marker (+ le 5)))))
                  (unless e
                    (error "pem-decode: a block without its end" label))
                  (let
                      ((body (list->string
                              (filter-chars
                               (lambda (c) (not (char-whitespace? c)))
                               (string->list (substring text (+ le 5) e))))))
                    (loop (+ e (string-length end-marker))
                          (cons (cons label (base64-decode body)) acc)))))))))

    (define (filter-chars keep? l)
      (cond ((null? l) '())
            ((keep? (car l)) (cons (car l) (filter-chars keep? (cdr l))))
            (else (filter-chars keep? (cdr l)))))

    (define (pem-encode label bv)
      "Syntax: (pem-encode label bytevector)
Library: (scm crypto keys)
Description: Returns bytevector as a PEM block with label: base64 in lines
  of 64 characters between -----BEGIN label----- and -----END label-----.
Example:
  (pem-encode \"X\" #u8(1 2)) => \"-----BEGIN X-----\\nAQI=\\n-----END X-----\\n\""
      (let ((b64 (base64-encode bv)))
        (let loop ((i 0) (lines '()))
          (if (< i (string-length b64))
              (loop (+ i 64)
                    (cons (substring b64 i (min (string-length b64) (+ i 64)))
                          lines))
              (string-append "-----BEGIN " label "-----\n"
                             (apply string-append
                                    (map (lambda (l) (string-append l "\n"))
                                         (reverse lines)))
                             "-----END "
                             label
                             "-----\n")))))

    (define (pem->key text)
      "Syntax: (pem->key string)
Library: (scm crypto keys)
Description: Returns the first key of the PEM text string as a DER
  bytevector for (scm crypto): PUBLIC KEY and PRIVATE KEY as they are, and
  the older RSA PUBLIC KEY, RSA PRIVATE KEY (PKCS#1) and EC PRIVATE KEY
  (SEC1) converted. Encrypted keys and certificates are an error.
Example:
  (key-info (pem->key text))  => ((type . rsa) (kind . public) (bits . 2048))"
      (let loop ((blocks (pem-decode text)))
        (if (null? blocks)
            (error "pem->key: no key in the text")
            (let ((label (caar blocks))
                  (der (cdar blocks)))
              (cond ((member label '("PUBLIC KEY" "PRIVATE KEY"))
                     (key-parts der)
                     der)
                    ((string=? label "RSA PUBLIC KEY")
                     (let ((items (seq-items (der-parse der))))
                       (parts->der (list 'rsa
                                         'public
                                         (int-value (car items))
                                         (int-value (cadr items))))))
                    ((string=? label "RSA PRIVATE KEY")
                     (parts->der (parse-rsa-private
                                  (seq-items (der-parse der)))))
                    ((string=? label "EC PRIVATE KEY")
                     (parts->der (parse-sec1 (seq-items (der-parse der)) #f)))
                    ((member label '("EC PARAMETERS")) (loop (cdr blocks)))
                    (else (error "pem->key: not a key" label)))))))

    (define (key->pem der)
      "Syntax: (key->pem key)
Library: (scm crypto keys)
Description: Returns a key (a DER bytevector) as PEM text, labelled PUBLIC KEY
  or PRIVATE KEY, as OpenSSL writes them today.
Example:
  (key->pem (car (rsa-generate-keypair 2048))) => \"-----BEGIN PUBLIC KEY-----\\n...\""
      (pem-encode (if (eq? (cadr (key-parts der)) 'public)
                      "PUBLIC KEY"
                      "PRIVATE KEY")
                  der))

    ;; --- JWK ---------------------------------------------------------------------------

    (define (jwk-ref jwk name)
      (let ((p (assoc name jwk))) (and p (string? (cdr p)) (cdr p))))

    (define (jwk-int jwk name)
      (let ((s (jwk-ref jwk name)))
        (unless s (error "jwk->key: missing member" name))
        (bytes->integer (base64url-decode s))))

    (define (jwk->key jwk)
      "Syntax: (jwk->key jwk)
Library: (scm crypto keys)
Description: Returns the key of a JWK (RFC 7517), an alist as (scm json)
  reads it, as a DER bytevector: kty RSA (n, e; with d, p, q, dp, dq, qi a
  private key) or EC (crv P-256 or P-384, x, y; with d a private key).
Example:
  (rsa-verify (jwk->key '((\"kty\" . \"RSA\") (\"n\" . \"...\") (\"e\" . \"AQAB\")))
              data signature)"
      (let ((kty (jwk-ref jwk "kty")))
        (cond ((equal? kty "RSA")
               (if (jwk-ref jwk "d")
                   (parts->der (cons* 'rsa
                                      'private
                                      (map
                                       (lambda (m) (jwk-int jwk m))
                                       '("n" "e" "d" "p" "q" "dp" "dq"
                                         "qi"))))
                   (parts->der (list 'rsa
                                     'public
                                     (jwk-int jwk "n")
                                     (jwk-int jwk "e")))))
              ((equal? kty "EC")
               (let* ((curve (cond ((equal? (jwk-ref jwk "crv") "P-256")
                                    'p256)
                                   ((equal? (jwk-ref jwk "crv") "P-384")
                                    'p384)
                                   (else
                                    (error "jwk->key: unsupported curve"
                                           (jwk-ref jwk "crv")))))
                      (size (curve-size curve))
                      (point (bytevector-append
                              (bytevector 4)
                              (integer->bytes (jwk-int jwk "x") size)
                              (integer->bytes (jwk-int jwk "y") size))))
                 (if (jwk-ref jwk "d")
                     (parts->der (list 'ec
                                       'private
                                       curve
                                       (jwk-int jwk "d")
                                       point))
                     (parts->der (list 'ec 'public curve point)))))
              (else (error "jwk->key: unsupported kty" kty)))))

    (define (key->jwk der)
      "Syntax: (key->jwk key)
Library: (scm crypto keys)
Description: Returns a key (a DER bytevector) as a JWK alist (RFC 7517), to
  be written with (scm json): kty, n and e or crv, x and y, and the
  private members of a private key. An EC private key without its public
  key is an error (see private-key->public-key).
Example:
  (cdr (assoc \"kty\" (key->jwk (car (ecdsa-generate-keypair))))) => \"EC\""
      (let* ((p (key-parts der))
             (b64 (lambda (n . size)
                    (base64url-encode (apply integer->bytes n size)))))
        (if (eq? (car p) 'rsa)
            (append (list (cons "kty" "RSA")
                          (cons "n" (b64 (caddr p)))
                          (cons "e" (b64 (cadddr p))))
                    (if (eq? (cadr p) 'private)
                        (map (lambda (name v) (cons name (b64 v)))
                             '("d" "p" "q" "dp" "dq" "qi")
                             (cddddr p))
                        '()))
            (let* ((curve (caddr p))
                   (size (curve-size curve))
                   (point (if (eq? (cadr p) 'public)
                              (cadddr p)
                              (or (list-ref p 4)
                                  (error "key->jwk: no EC point")))))
              (unless
                  (and (= (bytevector-length point) (+ 1 (* 2 size)))
                       (= (bytevector-u8-ref point 0) 4))
                (error "key->jwk: compressed EC points are not supported"))
              (append (list (cons "kty" "EC")
                            (cons "crv"
                                  (if (eq? curve 'p384) "P-384" "P-256"))
                            (cons "x"
                                  (base64url-encode
                                   (bytevector-copy point 1 (+ 1 size))))
                            (cons "y"
                                  (base64url-encode
                                   (bytevector-copy point (+ 1 size)))))
                      (if (eq? (cadr p) 'private)
                          (list (cons "d" (b64 (cadddr p) size)))
                          '()))))))))
