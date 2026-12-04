## Overview

`(scm crypto otp)` implements the one-time passwords of authenticator apps:
TOTP (RFC 6238), the six digits that change every 30 seconds, and HOTP (RFC
4226), the counter-based codes underneath. Secrets are base32 text, as the
apps take them, and `otpauth-uri` makes the link for the QR code.

## Common uses

Setting up two-factor login for a user:

```scheme
(import (scm crypto otp))

(define secret (otp-secret))     ; store it with the account
(otpauth-uri secret "ada@example.com" "Example")
;; => "otpauth://totp/Example:ada%40example.com?secret=...&issuer=Example"
```

Checking a code at login. `totp-verify` returns the time step of a right
code; refuse a code whose step is not newer than the last one used:

```scheme
(totp-verify "JBSWY3DPEHPK3PXP" "324550" '((time . 1700000010)))  ;; => 56666666
(totp-verify "JBSWY3DPEHPK3PXP" "123456" '((time . 1700000010)))  ;; => #f
(totp "JBSWY3DPEHPK3PXP" '((time . 1700000000)))                  ;; => "324550"
```
