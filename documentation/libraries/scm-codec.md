# `(scm codec)`

MIME transfer encodings — quoted-printable, lenient base64

## Overview

`(scm codec)` has the content transfer encodings of MIME that `(scm crypto)`
does not cover:

- `quoted-printable-decode` and `quoted-printable-encode` (RFC 2045); with
  `'header`, the decoder reads the Q encoding of RFC 2047 encoded words,
  where `_` stands for a space
- `base64-decode/lenient`, for base64 as mail carries it: broken into lines,
  sometimes without padding. Characters outside the alphabet are skipped.

The decoders return bytevectors; decode them to text with the charset of the
part, for example with `bytevector->string/charset` from `(scm charset)`.
They are forgiving, as mail readers are: a malformed escape is kept as it is.

## Common uses

```scheme
(import (scm codec) (scm charset))

(bytevector->string/charset (quoted-printable-decode "Gr=FCezi") "iso-8859-1")
;; => "Grüezi"

(base64-decode/lenient "JVBERi0x\r\nLjQK")      ; => the bytes of "%PDF-1.4\n"

(quoted-printable-encode "Grüße")               ; => "Gr=C3=BC=C3=9Fe"
```


## Exports

### `base64-decode/lenient`

```
Syntax: (base64-decode/lenient string-or-bytevector)
Library: (scm codec)
Description: Decodes base64 text as it appears in mail and returns the
  bytes as a bytevector. Line breaks and any other characters outside the
  base64 alphabet are skipped, decoding stops at the first =, and missing
  padding is supplied; a dangling single character is ignored. The
  URL-safe alphabet (- and _) is accepted as well. The cleaning is done
  by native string operations, so large attachments decode quickly.
Example:
  (utf8->string (base64-decode/lenient "aGVs\r\nbG8")) => "hello"
```

### `quoted-printable-decode`

```
Syntax: (quoted-printable-decode string-or-bytevector ['header])
Library: (scm codec)
Description: Decodes quoted-printable text (RFC 2045) and returns the
  bytes as a bytevector; decode them with the part's charset. =XX
  becomes the byte XX, a soft line break (= at the end of a line) is
  removed, and white space at the end of a line is dropped. A malformed
  escape is kept as it is. With 'header, the Q encoding of RFC 2047
  encoded words is decoded, where _ stands for a space.
Example:
  (utf8->string (quoted-printable-decode "Gr=C3=BC=C3=9Fe, =\r\nWelt"))
  => "Grüße, Welt"
  (utf8->string (quoted-printable-decode "a_b=3F" 'header)) => "a b?"
```

### `quoted-printable-encode`

```
Syntax: (quoted-printable-encode string-or-bytevector ['binary])
Library: (scm codec)
Description: Encodes bytes (a string is taken as UTF-8) as
  quoted-printable text (RFC 2045) with lines of at most 76 characters,
  and returns the string. Line breaks in the input are kept as CRLF line
  breaks; with 'binary, CR and LF bytes are encoded as =0D and =0A
  instead. Space and tab at the end of a line are encoded.
Example:
  (quoted-printable-encode "Grüße") => "Gr=C3=BC=C3=9Fe"
```

