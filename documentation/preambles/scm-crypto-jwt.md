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
