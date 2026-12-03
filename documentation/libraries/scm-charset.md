# `(scm charset)`

Character sets of mail and older documents — windows-1252, iso-8859-x, utf-16

## Overview

`(scm charset)` turns bytes into text, and text into bytes, in the character
sets that e-mail and older documents use:

- `utf-8` (decoded leniently: invalid bytes become U+FFFD), `us-ascii`
- `iso-8859-1`, `iso-8859-2`, `iso-8859-15`, `cp437` (DOS, file names in zips), `windows-1250` (Central European),
  `windows-1251` (Cyrillic), `windows-1252`
- `utf-16` (byte order mark, else big-endian), `utf-16le`, `utf-16be`

Names are matched without regard to case, with the usual aliases (`latin1`,
`cp1252`, `ucs-2` …), and Windows code page numbers as Outlook and Office
files give them (1252, 28591, 65001, 1200 …) are accepted too.

Decoding never raises an error. An unknown charset is read as windows-1252,
which maps every byte to a character, as mail readers and browsers do for
unlabeled or mislabeled 8-bit text. The charset `'auto` (or `#f`) reads the
bytes as UTF-8 when they are valid UTF-8 and as windows-1252 otherwise, which
is right for most text files and unlabeled mail.

## Common uses

```scheme
(import (scm charset))

(bytevector->string/charset #u8(#x80 #x20 #xE4) "windows-1252") ; => "€ ä"
(bytevector->string/charset bytes 'auto)        ; a text file of unknown origin
(bytevector->string/charset bytes (codepage->charset 1252))

(string->bytevector/charset "Grüße" "iso-8859-15")
(charset-canonical-name "Latin1")               ; => "iso-8859-1"
```


## Exports

### `bytevector->string/charset`

```
Syntax: (bytevector->string/charset bv charset [start [end]])
Library: (scm charset)
Description: Decodes the bytes of bv (from start to end) in the charset
  named by charset (a string or symbol, case ignored, or a Windows code
  page number) and returns the string. Supported: utf-8, us-ascii,
  iso-8859-1, iso-8859-2, iso-8859-15, windows-1250, windows-1251,
  windows-1252, cp437 (DOS, as in the file names of zips), utf-16 (byte order mark, else big-endian), utf-16le and
  utf-16be, with their usual aliases.
  The symbol auto, or #f, decodes as UTF-8 if the bytes are valid UTF-8
  and as windows-1252 otherwise. Decoding never raises: invalid sequences
  become U+FFFD, and unknown charsets are read as windows-1252.
Example:
  (bytevector->string/charset #u8(#x80 #x20 #xE4) "windows-1252")
  => "€ ä"
  (bytevector->string/charset #u8(#xC3 #xA4) 'auto) => "ä"
  (bytevector->string/charset #u8(#xE4) 'auto)      => "ä"
```

### `charset-canonical-name`

```
Syntax: (charset-canonical-name name)
Library: (scm charset)
Description: Returns the canonical lower-case name of the charset name
  (a string, a symbol or a Windows code page number), such as
  "windows-1252" for "CP1252", or #f if the charset is unknown. An
  RFC 2231 language suffix ("utf-8*de") is ignored.
Example:
  (charset-canonical-name "Latin1") => "iso-8859-1"
  (charset-canonical-name 65001)    => "utf-8"
```

### `charset-known?`

```
Syntax: (charset-known? name)
Library: (scm charset)
Description: Returns #t if name (a string or symbol, case ignored, or a
  Windows code page number) names a charset this library decodes, and
  #f otherwise. Unknown charsets are still decoded, as windows-1252.
Example:
  (charset-known? "ISO-8859-15") => #t
  (charset-known? 'cp1252)         => #t
  (charset-known? "big5")         => #f
```

### `codepage->charset`

```
Syntax: (codepage->charset n)
Library: (scm charset)
Description: Returns the canonical charset name for the Windows code page
  number n (as found in Outlook .msg and Office files), or #f if the code
  page is not supported.
Example:
  (codepage->charset 1252)  => "windows-1252"
  (codepage->charset 65001) => "utf-8"
```

### `string->bytevector/charset`

```
Syntax: (string->bytevector/charset string charset)
Library: (scm charset)
Description: Encodes string in the charset named by charset (as for
  bytevector->string/charset) and returns the bytevector. Characters the
  charset cannot represent become ?. utf-16 is written big-endian with a
  byte order mark. Raises an error if the charset is unknown.
Example:
  (string->bytevector/charset "€ ä" "windows-1252") => #u8(128 32 228)
  (string->bytevector/charset "Ł" "iso-8859-2")     => #u8(163)
```

