# `(scm crypto jwt)`

JSON Web Tokens — HS, RS, PS and ES algorithms, claims checks, JWKS

## Overview

`(scm crypto jwt)` makes and checks JSON Web Tokens (RFC 7519): claims as an
alist, signed with HMAC (HS256, HS384, HS512), RSA (RS256 to RS512, PS256
to PS512) or ECDSA (ES256, ES384). `jwt-decode` checks the signature, `exp`
and `nbf`, and, when asked, the audience, the issuer and required claims; a
token that fails is an error that says why.

## Common uses

```scheme
(import (scm crypto) (scm crypto jwt))

(define secret (random-bytes 32))
(define token (jwt-encode '(("sub" . "ada")) secret '((expires-in . 3600))))

(cdr (assoc "sub" (jwt-decode token secret)))   ;; => "ada"
(cdr (assoc "alg" (jwt-header token)))           ;; => "HS256"
```

Tokens of an identity provider are checked against its JWKS (the JSON of
its `jwks_uri`, read with `(scm json simple)`):

```scheme
(jwt-decode id-token jwks '((audience . "my-client-id")
                            (issuer . "https://accounts.google.com")))
```

The algorithm must fit the key: a secret allows only HS*, an RSA key only
RS* and PS*, an EC key only the ES* of its curve, and `none` is never
accepted. That closes the known attacks where a token chooses a weaker
check for itself.


## Exports

### `jwt-decode`

```
Syntax: (jwt-decode token keys [options])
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
    (audience . "my-app")       aud must contain it (a string or a list)
    (issuer . "https://...")    iss must be it
    (required . ("exp" ...))    claims that must be present
    (leeway . 60)               seconds of tolerance for exp and nbf
    (time . seconds)            instead of now
  exp and nbf are checked when present.
Example:
  (jwt-decode token (jwk->key jwk) '((audience . "my-app") (required . ("exp"))))
```

### `jwt-encode`

```
Syntax: (jwt-encode claims key [options])
Library: (scm crypto jwt)
Description: Returns a signed JWT with the claims, an alist such as
  (("sub" . "ada") ("admin" . #t)). key is a secret (a bytevector of
  at least 32 bytes, for HS256; a string is taken as its UTF-8 bytes) or
  a private key (PKCS#8 DER, from
  rsa-generate-keypair, ecdsa-generate-keypair or pem->key). options is
  an alist:
    (algorithm . hs256)  the algorithm, by default HS256 for a secret,
                         RS256 for an RSA key, ES256 or ES384 for an EC key;
                         also hs384 hs512 rs384 rs512 ps256 ps384 ps512
    (expires-in . secs)  adds iat (now) and exp (now + secs)
    (kid . "key-1")     the key's id in the header, for key rotation
    (header . alist)     more header members
Example:
  (define secret (random-bytes 32))
  (define token (jwt-encode '(("sub" . "ada")) secret '((expires-in . 3600))))
  (cdr (assoc "sub" (jwt-decode token secret))) => "ada"
```

### `jwt-header`

```
Syntax: (jwt-header token)
Library: (scm crypto jwt)
Description: Returns the header of a JWT as an alist, without checking the
  signature: to see its alg and kid before choosing the key.
Example:
  (cdr (assoc "alg" (jwt-header token))) => "HS256"
```

### `jwt-payload`

```
Syntax: (jwt-payload token)
Library: (scm crypto jwt)
Description: Returns the claims of a JWT as an alist WITHOUT checking the
  signature or the times: for logs and debugging only. Use jwt-decode
  for everything else.
Example:
  (cdr (assoc "sub" (jwt-payload token))) => "ada"
```

