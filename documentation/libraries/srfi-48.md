# `(srfi 48)`

SRFI-48 — Intermediate format strings: display, write, numeric bases, pretty-print

## Overview

SRFI-48 provides intermediate format strings — a richer `format` than SRFI-28. The
first argument is a destination (`#f` for a string, `#t` for the current output
port, or a port). Directives include `~a`/`~s`, numeric bases (`~d`, `~x`, `~o`,
`~b`), `~%` (newline), and pretty-printing.

## Common uses

```scheme
(import (srfi 48))

(format #f "~a + ~a = ~a" 1 2 3)    ;; => "1 + 2 = 3"
(format #f "hex: ~x" 255)           ;; => "hex: ff"
(format #t "to stdout~%")           ;; writes directly to stdout
```

Use `#f` to build a string, or a port/`#t` to write directly.


## Exports

### `format`

```
Syntax: (format fmt obj ...)
Syntax: (format dest fmt obj ...)
Library: (srfi 48)
Description: Formats objects as SRFI 48 says (intermediate format strings),
  as its reference implementation does. When dest is omitted or #f, returns the
  formatted string; when dest is #t, writes to the current output port; when
  dest is an output port, writes to that port.
  Directives (case does not matter): ~a (display), ~s (write), ~w (write, with
  datum labels for shared structure), ~d ~x ~o ~b (the number in radix 10, 16,
  8, 2), ~c (a character), ~y (pretty-print), ~? and ~k (the next two
  arguments are a format string and its arguments), ~% (newline), ~& (newline
  unless the output so far ends with one), ~_ (space), ~t (tab), ~~ (tilde),
  ~h (a help text), and ~F, ~wF, ~w,dF: a number or string, padded on the left
  to width w; with d, the number with d digits after the decimal point (an
  exponent is kept, as number->string writes it). Without d, a number is
  written as number->string writes it.
  An unknown directive, a missing argument and an unused argument are errors.
  (scm io)'s format, which is the same procedure in dabscm otherwise, has
  printf-like ~F and widths for ~a and ~s.
Example:
  (format "~a is ~d" "answer" 42) => "answer is 42"
  (format "~8,3F" 12.3456) => "  12.346"
  (format "~1,0F" 123) => "123."
  (format "~F" 1/2) => "1/2"
  (format "~8F" 32e45) => "  3.2e46"
```

