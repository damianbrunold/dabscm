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
