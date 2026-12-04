# `(scm crypto)`

Hashes, HMAC, ciphers, signatures (RSA, ECDSA), random bytes, Base64 and hex

## Overview

`(scm crypto)` collects cryptographic and encoding primitives: hashing (MD5,
SHA-1, SHA-2), HMAC and PBKDF2, symmetric ciphers (AES in CBC/GCM/ECB,
ChaCha20-Poly1305), RSA encryption, signatures (RSA PKCS#1 v1.5 and PSS,
ECDSA on P-256 and P-384), secure random bytes, and Base64, base64url and
hex helpers. Hash and cipher functions operate on bytevectors.

## Common uses

Hash some bytes and render the digest as hex:

```scheme
(import (scm crypto))

(bytevector->hex (sha256-hash (string->utf8 "abc")))
;; => "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

(bytevector->hex #u8(0 15 255))   ;; => "000fff"
(hex->bytevector "deadbeef")      ;; => #u8(222 173 190 239)
```

Base64 encode and decode (both work in terms of bytevectors):

```scheme
(base64-encode (string->utf8 "hi"))      ;; => "aGk="
(utf8->string (base64-decode "aGk="))    ;; => "hi"
```

Sign and verify; keys are DER bytevectors (see `(scm crypto keys)` for PEM
and JWK):

```scheme
(define keys (ecdsa-generate-keypair))                    ; (public private)
(define sig (ecdsa-sign (cadr keys) (string->utf8 "hi")))
(ecdsa-verify (car keys) (string->utf8 "hi") sig)         ;; => #t

(define rsa-keys (rsa-generate-keypair 2048))
(rsa-verify (car rsa-keys) (string->utf8 "hi")
            (rsa-sign (cadr rsa-keys) (string->utf8 "hi") 'ps256) 'ps256)  ;; => #t
```

Password hashing and constant-time comparison are available via
`pbkdf2-sha256` and `constant-time-bytevector=?`; `random-bytes` provides
cryptographically secure randomness.


## Exports

### `aes-cbc-decrypt`

```
Syntax: (aes-cbc-decrypt key iv ciphertext)
Library: (scm crypto)
Description: Decrypts ciphertext using AES-CBC with PKCS7 padding. key must be 16, 24, or 32 bytes; iv must be 16 bytes. Returns a bytevector.
Example:
  (aes-cbc-decrypt key iv ciphertext) => #u8(...)
```

### `aes-cbc-encrypt`

```
Syntax: (aes-cbc-encrypt key iv plaintext)
Library: (scm crypto)
Description: Encrypts plaintext using AES-CBC with PKCS7 padding. key must be 16, 24, or 32 bytes; iv must be 16 bytes. Returns a bytevector.
Example:
  (aes-cbc-encrypt key iv plaintext) => #u8(...)
```

### `aes-ecb-decrypt`

```
Syntax: (aes-ecb-decrypt key ciphertext)
Library: (scm crypto)
Description: Decrypts ciphertext using AES-ECB with PKCS7 padding. key must be 16, 24, or 32 bytes. Returns a bytevector.
Example:
  (aes-ecb-decrypt key ciphertext) => #u8(...)
```

### `aes-ecb-encrypt`

```
Syntax: (aes-ecb-encrypt key plaintext)
Library: (scm crypto)
Description: Encrypts plaintext using AES-ECB with PKCS7 padding. key must be 16, 24, or 32 bytes. Note: ECB mode is not semantically secure; prefer AES-CBC or AES-GCM. Returns a bytevector.
Example:
  (aes-ecb-encrypt key plaintext) => #u8(...)
```

### `aes-gcm-decrypt`

```
Syntax: (aes-gcm-decrypt key nonce ciphertext [aad])
Library: (scm crypto)
Description: Decrypts ciphertext using AES-GCM. key must be 16, 24, or 32 bytes; nonce must be 12 bytes. The ciphertext argument must include the 16-byte authentication tag appended at the end. Raises an error if authentication fails.
Example:
  (aes-gcm-decrypt key nonce ciphertext-with-tag) => #u8(...)
```

### `aes-gcm-encrypt`

```
Syntax: (aes-gcm-encrypt key nonce plaintext [aad])
Library: (scm crypto)
Description: Encrypts plaintext using AES-GCM. key must be 16, 24, or 32 bytes; nonce must be 12 bytes. Optional aad is additional authenticated data. Returns ciphertext concatenated with 16-byte authentication tag.
Example:
  (aes-gcm-encrypt key nonce plaintext) => #u8(...)
```

### `base64-decode`

```
Syntax: (base64-decode string)
Library: (scm crypto)
Description: Decodes a base64-encoded string and returns a bytevector.
Example:
  (base64-decode "SGVsbG8=") => #u8(72 101 108 108 111)
```

### `base64-encode`

```
Syntax: (base64-encode bytevector)
Library: (scm crypto)
Description: Returns the base64-encoded string of a bytevector.
Example:
  (base64-encode #u8(72 101 108 108 111)) => "SGVsbG8="
```

### `base64url-decode`

```
Syntax: (base64url-decode string)
Library: (scm crypto)
Description: Decodes base64url (RFC 4648, section 5), with or without padding,
  and returns a bytevector. Characters outside the alphabet are an error.
Example:
  (base64url-decode "-_-_") => #u8(251 255 191)
```

### `base64url-encode`

```
Syntax: (base64url-encode bytevector)
Library: (scm crypto)
Description: Returns the base64url encoding (RFC 4648, section 5) of bytevector,
  without padding, as JWT and JWK use it: - and _ instead of + and /.
Example:
  (base64url-encode #u8(251 255 191)) => "-_-_"
```

### `bytevector->hex`

```
Syntax: (bytevector->hex bv)
Library: (scm crypto)
Description: Returns the lowercase hexadecimal string representation of the
  bytevector bv (two hex digits per byte, no separators).
Example:
  (bytevector->hex #u8(0 15 255)) => "000fff"
```

### `chacha20poly1305-decrypt`

```
Syntax: (chacha20poly1305-decrypt key nonce ciphertext [aad])
Library: (scm crypto)
Description: Decrypts ciphertext using ChaCha20-Poly1305. key must be 32 bytes; nonce must be 12 bytes. The ciphertext argument must include the 16-byte authentication tag appended at the end. Raises an error if authentication fails.
Example:
  (chacha20poly1305-decrypt key nonce ciphertext-with-tag) => #u8(...)
```

### `chacha20poly1305-encrypt`

```
Syntax: (chacha20poly1305-encrypt key nonce plaintext [aad])
Library: (scm crypto)
Description: Encrypts plaintext using ChaCha20-Poly1305. key must be 32 bytes; nonce must be 12 bytes. Optional aad is additional authenticated data. Returns ciphertext concatenated with 16-byte authentication tag.
Example:
  (chacha20poly1305-encrypt key nonce plaintext) => #u8(...)
```

### `constant-time-bytevector=?`

```
Syntax: (constant-time-bytevector=? a b)
Library: (scm crypto)
Description: Compares two bytevectors in constant time relative to their
  length when equal-length. Returns #f for different lengths (this does
  leak length, just not content). Use for comparing MACs, password hashes,
  or any secret-derived bytes.
Example:
  (constant-time-bytevector=? #u8(1 2 3) #u8(1 2 3)) => #t
  (constant-time-bytevector=? #u8(1 2 3) #u8(1 2 4)) => #f
```

### `ecdsa-generate-keypair`

```
Syntax: (ecdsa-generate-keypair [curve])
Library: (scm crypto)
Description: Generates an ECDSA key pair on curve 'p256 (default) or 'p384 and
  returns (public-key private-key): bytevectors in SubjectPublicKeyInfo and
  PKCS#8 DER.
Example:
  (define keys (ecdsa-generate-keypair))
```

### `ecdsa-sign`

```
Syntax: (ecdsa-sign private-key data)
Library: (scm crypto)
Description: Signs the bytevector data with an ECDSA private key (PKCS#8 DER):
  SHA-256 on P-256, SHA-384 on P-384. Returns r || s, a bytevector of 64 or
  96 bytes (as JWS uses it).
Example:
  (bytevector-length (ecdsa-sign (cadr keys) (string->utf8 "hello"))) => 64
```

### `ecdsa-verify`

```
Syntax: (ecdsa-verify public-key data signature)
Library: (scm crypto)
Description: Returns #t if signature (r || s) is the signature of data by the
  private key of public-key (SubjectPublicKeyInfo DER), else #f. A key that
  cannot be read is an error.
Example:
  (ecdsa-verify (car keys) (string->utf8 "hello") sig) => #t
```

### `hex->bytevector`

```
Syntax: (hex->bytevector s)
Library: (scm crypto)
Description: Parses a hexadecimal string (case-insensitive, no separators)
  into a bytevector. Raises an error on odd length or non-hex characters.
Example:
  (hex->bytevector "000fff") => #u8(0 15 255)
  (hex->bytevector "DEADBEEF") => #u8(222 173 190 239)
```

### `hmac-sha1`

```
Syntax: (hmac-sha1 key data)
Library: (scm crypto)
Description: Returns the HMAC-SHA1 (RFC 2104) of the bytevector data with the
  bytevector key, a bytevector of 20 bytes. For old protocols (TOTP, some
  webhooks); prefer hmac-sha256 elsewhere.
Example:
  (bytevector->hex (hmac-sha1 (string->utf8 "key") (string->utf8 "msg")))
    => "102900b72b7bf1031eec76b4804b66052376896b"
```

### `hmac-sha256`

```
Syntax: (hmac-sha256 key data)
Library: (scm crypto)
Description: Computes HMAC-SHA256 of data using key. Both key and data must be bytevectors. Returns a bytevector.
Example:
  (hmac-sha256 key-bv data-bv) => #u8(...)
```

### `hmac-sha384`

```
Syntax: (hmac-sha384 key data)
Library: (scm crypto)
Description: Returns the HMAC-SHA384 (RFC 2104) of the bytevector data with the
  bytevector key, a bytevector of 48 bytes.
Example:
  (bytevector-length (hmac-sha384 (string->utf8 "key") (string->utf8 "msg"))) => 48
```

### `hmac-sha512`

```
Syntax: (hmac-sha512 key data)
Library: (scm crypto)
Description: Returns the HMAC-SHA512 (RFC 2104) of the bytevector data with the
  bytevector key, a bytevector of 64 bytes.
Example:
  (bytevector-length (hmac-sha512 (string->utf8 "key") (string->utf8 "msg"))) => 64
```

### `md5-hash`

```
Syntax: (md5-hash obj)
Library: (scm crypto)
Description: Returns the MD5 hash of obj as a lowercase hex string. Accepts strings, symbols, or bytevectors.
Example:
  (md5-hash "hello") => "5d41402abc4b2a76b9719d911017c592"
```

### `pbkdf2-sha256`

```
Syntax: (pbkdf2-sha256 password salt iterations length)
Library: (scm crypto)
Description: Derives a key using PBKDF2-HMAC-SHA256. Password is a string or bytevector, salt is a bytevector. Returns a bytevector of given length.
Example:
  (pbkdf2-sha256 "password" salt-bv 4096 32) => #u8(...)
```

### `random-bytes`

```
Syntax: (random-bytes n)
Library: (scm crypto)
Description: Returns a fresh bytevector of n cryptographically random bytes.
Example:
  (random-bytes 16) => #u8(...)
```

### `random-string`

```
Syntax: (random-string charset length)
Library: (scm crypto)
Description: Returns a random string of the given length drawn from charset,
  using random-bytes as the entropy source. Each output character is the
  byte taken modulo (string-length charset); for cryptographic uses prefer
  a charset length that is a power of two to avoid modulo bias, or a
  charset of length ≤ 64 (the bias is then ≲ 1 in 4 billion per char).
Example:
  (random-string "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" 6) ; e.g. "K3Z9PA"
  (random-string "0123456789abcdef" 32) ; 128 random bits as hex
```

### `rsa-decrypt`

```
Syntax: (rsa-decrypt private-key ciphertext)
Library: (scm crypto)
Description: Decrypts ciphertext using RSA with OAEP-SHA256 padding. private-key must be a bytevector in PKCS#8 DER format (as returned by rsa-generate-keypair). Returns a bytevector.
Example:
  (rsa-decrypt priv ciphertext) => #u8(...)
```

### `rsa-encrypt`

```
Syntax: (rsa-encrypt public-key plaintext)
Library: (scm crypto)
Description: Encrypts plaintext using RSA with OAEP-SHA256 padding. public-key must be a bytevector in SubjectPublicKeyInfo DER format (as returned by rsa-generate-keypair). Returns a bytevector.
Example:
  (rsa-encrypt pub plaintext) => #u8(...)
```

### `rsa-generate-keypair`

```
Syntax: (rsa-generate-keypair bits)
Library: (scm crypto)
Description: Generates an RSA key pair of the given bit size (e.g. 2048, 4096). Returns a list of two bytevectors: (list public-key private-key). The public key is in SubjectPublicKeyInfo DER format; the private key is in PKCS#8 DER format.
Example:
  (define kp (rsa-generate-keypair 2048))
  (define pub (car kp))
  (define priv (cadr kp))
```

### `rsa-sign`

```
Syntax: (rsa-sign private-key data [algorithm])
Library: (scm crypto)
Description: Signs the bytevector data with an RSA private key (PKCS#8 DER, as
  rsa-generate-keypair returns it) and returns the signature, a bytevector as
  long as the key's modulus. algorithm is 'rs256 (default), 'rs384 or 'rs512
  (PKCS#1 v1.5 with SHA-256, -384, -512), or 'ps256, 'ps384 or 'ps512 (PSS).
Example:
  (define keys (rsa-generate-keypair 2048))
  (define sig (rsa-sign (cadr keys) (string->utf8 "hello")))
  (rsa-verify (car keys) (string->utf8 "hello") sig) => #t
```

### `rsa-verify`

```
Syntax: (rsa-verify public-key data signature [algorithm])
Library: (scm crypto)
Description: Returns #t if signature is the signature of data by the private
  key of public-key (SubjectPublicKeyInfo DER), with algorithm as for
  rsa-sign (default 'rs256), else #f. A key that cannot be read is an error.
Example:
  (rsa-verify (car keys) (string->utf8 "hello") sig) => #t
```

### `scrypt`

```
Syntax: (scrypt password salt n r p length)
Library: (scm crypto)
Description: Derives a key using scrypt (RFC 7914). Password is a string (UTF-8) or bytevector, salt is a bytevector. n is the CPU/memory cost (a power of 2 greater than 1), r the block size, p the parallelization. Returns a bytevector of given length.
Example:
  (scrypt "password" salt-bv 32768 8 1 64) => #u8(...)
```

### `sha1-hash`

```
Syntax: (sha1-hash obj)
Library: (scm crypto)
Description: Returns the SHA-1 hash of obj as a lowercase hex string. Accepts strings, symbols, or bytevectors.
Example:
  (sha1-hash "hello") => "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d"
```

### `sha224-hash`

```
Syntax: (sha224-hash obj)
Library: (scm crypto)
Description: Returns the SHA-224 hash of obj as a bytevector. Accepts strings
  (hashed as UTF-8), symbols, or bytevectors.
Example:
  (bytevector->hex (sha224-hash "abc")) => "..."
```

### `sha256-file`

```
Syntax: (sha256-file path)
Library: (scm crypto)
Description: Returns the SHA-256 hash of the contents of the file at path as a bytevector. The file
  is read in pieces, so it may be larger than memory.
Example:
  (bytevector->hex (sha256-file "upload.bin")) => "9f86d0..."
```

### `sha256-hash`

```
Syntax: (sha256-hash obj)
Library: (scm crypto)
Description: Returns the SHA-256 hash of obj as a bytevector. Accepts strings, symbols, or bytevectors.
Example:
  (sha256-hash "hello") => #u8(...)
```

### `sha384-hash`

```
Syntax: (sha384-hash obj)
Library: (scm crypto)
Description: Returns the SHA-384 hash of obj as a bytevector. Accepts strings
  (hashed as UTF-8), symbols, or bytevectors.
Example:
  (bytevector->hex (sha384-hash "abc")) => "..."
```

### `sha512-hash`

```
Syntax: (sha512-hash obj)
Library: (scm crypto)
Description: Returns the SHA-512 hash of obj as a bytevector. Accepts strings
  (hashed as UTF-8), symbols, or bytevectors.
Example:
  (bytevector->hex (sha512-hash "abc")) => "..."
```

### `xor-key`

```
Syntax: (xor-key bv key)
Library: (scm crypto)
Description: Returns a new bytevector produced by XORing each byte of bv with the corresponding byte of key, cycling through key as needed.
Example:
  (xor-key data-bv key-bv) => #u8(...)
```

