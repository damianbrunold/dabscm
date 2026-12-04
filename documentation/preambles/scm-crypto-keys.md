## Overview

`(scm crypto keys)` reads and writes the keys of `(scm crypto)`'s
signatures and RSA encryption. Those are bytevectors in the standard DER
forms: SubjectPublicKeyInfo for public keys, PKCS#8 for private keys. Here
they become PEM text (as OpenSSL writes them, also the older PKCS#1 and SEC1
forms) and JSON Web Keys (RFC 7517), the form of OpenID Connect and JWKS
endpoints. RSA keys and EC keys on P-256 and P-384.

## Common uses

```scheme
(import (scm crypto) (scm crypto keys))

(define keys (ecdsa-generate-keypair))
(key-info (car keys))       ;; => ((type . ec) (kind . public) (curve . p256))

(key->pem (car keys))       ;; => "-----BEGIN PUBLIC KEY-----\nMFkw..."
(equal? (pem->key (key->pem (car keys))) (car keys))   ;; => #t

(key->jwk (car keys))       ;; => (("kty" . "EC") ("crv" . "P-256") ("x" . ...) ("y" . ...))
(equal? (jwk->key (key->jwk (car keys))) (car keys))   ;; => #t
```

`pem->key` takes the first key of a PEM text: `PUBLIC KEY` and `PRIVATE
KEY` as they are, `RSA PUBLIC KEY`, `RSA PRIVATE KEY` and `EC PRIVATE KEY`
converted. `private-key->public-key` derives the public key; `pem-decode`
and `pem-encode` handle PEM blocks of any kind.
