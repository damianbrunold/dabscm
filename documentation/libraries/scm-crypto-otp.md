# `(scm crypto otp)`

One-time passwords — TOTP and HOTP for authenticator apps, base32, otpauth URIs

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


## Exports

### `base32-decode`

```
Syntax: (base32-decode string)
Library: (scm crypto otp)
Description: Decodes base32 (RFC 4648) and returns a bytevector. Lower case,
  spaces, hyphens and padding are accepted, as secrets are written down;
  other characters are an error.
Example:
  (utf8->string (base32-decode "mzxw 6ytb oi")) => "foobar"
```

### `base32-encode`

```
Syntax: (base32-encode bytevector)
Library: (scm crypto otp)
Description: Returns the base32 encoding (RFC 4648) of bytevector, without
  padding, as authenticator apps take secrets.
Example:
  (base32-encode (string->utf8 "foobar")) => "MZXW6YTBOI"
```

### `hotp`

```
Syntax: (hotp secret counter [options])
Library: (scm crypto otp)
Description: Returns the HOTP code (RFC 4226) for counter, a string of
  digits. secret is a base32 string or a bytevector. options is an alist:
  (digits . 6) and (algorithm . sha1), or sha256 or sha512.
Example:
  (hotp (string->utf8 "12345678901234567890") 1) => "287082"
```

### `otp-secret`

```
Syntax: (otp-secret [bytes])
Library: (scm crypto otp)
Description: Returns a new random secret of bytes (default 20, 160 bits)
  bytes, in base32: to give to the user (as text or as a QR code of
  otpauth-uri) and to store with the account.
Example:
  (string-length (otp-secret)) => 32
```

### `otpauth-uri`

```
Syntax: (otpauth-uri secret account issuer [options])
Library: (scm crypto otp)
Description: Returns the otpauth:// URI of a TOTP secret (base32 string or
  bytevector) for an authenticator app, usually shown as a QR code. account
  names the user (an e-mail address), issuer the service. Options as for
  totp: values that are not the defaults are put in the URI.
Example:
  (otpauth-uri "JBSWY3DPEHPK3PXP" "ada@example.com" "Example")
    => "otpauth://totp/Example:ada%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example"
```

### `totp`

```
Syntax: (totp secret [options])
Library: (scm crypto otp)
Description: Returns the TOTP code (RFC 6238) of now, as an authenticator
  app shows it: a string of digits. secret is a base32 string or a
  bytevector. options is an alist: (time . seconds) instead of now,
  (period . 30), (digits . 6) and (algorithm . sha1), or sha256 or sha512.
Example:
  (totp "JBSWY3DPEHPK3PXP" '((time . 1700000000))) => "324550"
  (totp "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ" '((time . 59) (digits . 8)))
    => "94287082"
```

### `totp-verify`

```
Syntax: (totp-verify secret code [options])
Library: (scm crypto otp)
Description: Checks a TOTP code entered by a user. Returns the time step it
  belongs to (an integer: store it and refuse a code of the same or an
  earlier step again), or #f if it is wrong. Options as for totp, and
  (window . 1): codes of so many steps before and after now are accepted
  too, for clocks that are a little off. The comparison takes the same time
  whatever the code.
Example:
  (totp-verify "JBSWY3DPEHPK3PXP" "324550" '((time . 1700000010)))
    => 56666666
```

