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
