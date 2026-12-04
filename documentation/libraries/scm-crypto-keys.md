# `(scm crypto keys)`

Keys as PEM and JWK — reading OpenSSL keys, JWKS, key information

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


## Exports

### `jwk->key`

```
Syntax: (jwk->key jwk)
Library: (scm crypto keys)
Description: Returns the key of a JWK (RFC 7517), an alist as (scm json)
  reads it, as a DER bytevector: kty RSA (n, e; with d, p, q, dp, dq, qi a
  private key) or EC (crv P-256 or P-384, x, y; with d a private key).
Example:
  (rsa-verify (jwk->key '(("kty" . "RSA") ("n" . "...") ("e" . "AQAB")))
              data signature)
```

### `key->jwk`

```
Syntax: (key->jwk key)
Library: (scm crypto keys)
Description: Returns a key (a DER bytevector) as a JWK alist (RFC 7517), to
  be written with (scm json): kty, n and e or crv, x and y, and the
  private members of a private key. An EC private key without its public
  key is an error (see private-key->public-key).
Example:
  (cdr (assoc "kty" (key->jwk (car (ecdsa-generate-keypair))))) => "EC"
```

### `key->pem`

```
Syntax: (key->pem key)
Library: (scm crypto keys)
Description: Returns a key (a DER bytevector) as PEM text, labelled PUBLIC KEY
  or PRIVATE KEY, as OpenSSL writes them today.
Example:
  (key->pem (car (rsa-generate-keypair 2048))) => "-----BEGIN PUBLIC KEY-----\n..."
```

### `key-info`

```
Syntax: (key-info key)
Library: (scm crypto keys)
Description: Returns an alist describing a key (a DER bytevector as (scm
  crypto) uses it): type (rsa or ec), kind (public or private), and bits
  for RSA or curve (p256, p384) for EC.
Example:
  (key-info (car (ecdsa-generate-keypair)))
    => ((type . ec) (kind . public) (curve . p256))
```

### `pem->key`

```
Syntax: (pem->key string)
Library: (scm crypto keys)
Description: Returns the first key of the PEM text string as a DER
  bytevector for (scm crypto): PUBLIC KEY and PRIVATE KEY as they are, and
  the older RSA PUBLIC KEY, RSA PRIVATE KEY (PKCS#1) and EC PRIVATE KEY
  (SEC1) converted. Encrypted keys and certificates are an error.
Example:
  (key-info (pem->key text))  => ((type . rsa) (kind . public) (bits . 2048))
```

### `pem-decode`

```
Syntax: (pem-decode string)
Library: (scm crypto keys)
Description: Returns the PEM blocks of string (RFC 7468) as a list of
  (label . bytevector), such as ("PUBLIC KEY" . #u8(48 ...)); text
  around the blocks is ignored.
Example:
  (pem-decode "-----BEGIN X-----\nAQI=\n-----END X-----\n") => (("X" . #u8(1 2)))
```

### `pem-encode`

```
Syntax: (pem-encode label bytevector)
Library: (scm crypto keys)
Description: Returns bytevector as a PEM block with label: base64 in lines
  of 64 characters between -----BEGIN label----- and -----END label-----.
Example:
  (pem-encode "X" #u8(1 2)) => "-----BEGIN X-----\nAQI=\n-----END X-----\n"
```

### `private-key->public-key`

```
Syntax: (private-key->public-key key)
Library: (scm crypto keys)
Description: Returns the public key (SubjectPublicKeyInfo DER) of a private
  key (PKCS#8 DER); a public key is returned as it is. An EC private key
  must contain its public key, as those of ecdsa-generate-keypair on .NET
  and natively, of OpenSSL and of JWK do; the JVM's do not.
Example:
  (equal? (private-key->public-key (cadr keys)) (car keys)) => #t
```

