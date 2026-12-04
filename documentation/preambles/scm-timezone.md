## Overview

`(scm timezone)` knows the time zones of the world: their offsets from UTC,
abbreviations and daylight saving time, now, in the past and in the future.
It reads the tz database of the system (TZif files, RFC 8536, in
`/usr/share/zoneinfo` or `$TZDIR`) in pure Scheme, so it works the same on
the JVM, .NET and natively. A zone can also be a POSIX TZ rule such as
`"CET-1CEST,M3.5.0,M10.5.0/3"`, which needs no database. Times are Unix
seconds; dates are those of `(srfi 19)`.

## Common uses

```scheme
(import (srfi 19) (scm timezone))

(define zurich (timezone "Europe/Zurich"))

(timezone-offset zurich 1719835200)          ;; => 7200
(timezone-abbreviation zurich 1719835200)    ;; => "CEST"
(timezone-dst? zurich 1704110400)            ;; => #f
(timezone-next-transition zurich 1704110400) ;; => 1711846800

(date->string (timezone-date (timezone "America/New_York") 1719835200)
              "~Y-~m-~d ~H:~M ~z")            ;; => "2024-07-01 08:00 -0400"
```

From the clocks of a place to UTC, choosing the earlier or the later of a
repeated hour:

```scheme
(timezone-local->utc zurich 2024 7 1 12 0 0)            ;; => 1719828000
(timezone-local->utc zurich 2024 10 27 2 30 0 'later)   ;; => 1729992600
```

`local-timezone` is the zone of this computer (from `TZ` or
`/etc/localtime`), and `timezone-names` lists the zones there are. Windows
has no tz database of its own: set `TZDIR` to a copy of one, or use POSIX
rules.
