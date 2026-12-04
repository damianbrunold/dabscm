# `(scm timezone)`

Time zones of the tz database (TZif) and POSIX rules — offsets, DST, local times to UTC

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


## Exports

### `date-in-timezone`

```
Syntax: (date-in-timezone date zone)
Library: (scm timezone)
Description: Returns the SRFI 19 date that is the same moment as date on
  zone's clocks.
Example:
  (date->string (date-in-timezone (make-date 0 0 0 9 1 7 2024 7200)
                                  (timezone "Asia/Tokyo"))
                "~H:~M")                            => "16:00"
```

### `local-timezone`

```
Syntax: (local-timezone)
Library: (scm timezone)
Description: Returns the time zone of this computer: the one named by the
  environment variable TZ (a name, a POSIX rule, or :name), else
  /etc/localtime (named after the zone it links to), else UTC.
Example:
  (timezone-name (local-timezone))                => "Europe/Zurich"
```

### `timezone`

```
Syntax: (timezone name)
Library: (scm timezone)
Description: Returns the time zone called name: a name of the tz database
  ("Europe/Zurich", "America/New_York", "UTC"), read from the system's
  TZif files ($TZDIR, else /usr/share/zoneinfo), or a POSIX TZ rule
  ("CET-1CEST,M3.5.0,M10.5.0/3", "<+0530>-5:30"), or the absolute path
  of a TZif file. Zones are read once and kept. An unknown name is an error.
  Windows has no tz database of its own: there, set TZDIR to one.
Example:
  (timezone-name (timezone "Europe/Zurich"))     => "Europe/Zurich"
  (timezone-offset (timezone "EST5EDT") 0)       => -18000
```

### `timezone-abbreviation`

```
Syntax: (timezone-abbreviation zone seconds)
Library: (scm timezone)
Description: Returns the abbreviation of zone's time at seconds (Unix
  seconds, UTC), such as "CET", "CEST", "EDT" or "+0530".
Example:
  (timezone-abbreviation (timezone "Europe/Zurich") 1719835200) => "CEST"
```

### `timezone-date`

```
Syntax: (timezone-date zone seconds)
Library: (scm timezone)
Description: Returns the SRFI 19 date of the time seconds (Unix seconds,
  UTC; may be a fraction) on zone's clocks, with zone's offset at that time.
Example:
  (date->string (timezone-date (timezone "America/New_York") 1719835200)
                "~Y-~m-~d ~H:~M ~z")              => "2024-07-01 08:00 -0400"
```

### `timezone-dst?`

```
Syntax: (timezone-dst? zone seconds)
Library: (scm timezone)
Description: Returns #t if zone has daylight saving time at the time
  seconds (Unix seconds, UTC).
Example:
  (timezone-dst? (timezone "Europe/Zurich") 1719835200) => #t
```

### `timezone-local->utc`

```
Syntax: (timezone-local->utc zone year month day hour minute second [which])
Library: (scm timezone)
Description: Returns the Unix seconds (UTC) of a time on zone's clocks.
  Twice a year that is not one moment: when the clocks go back, a time of
  the repeated hour happens twice, which says which: 'earlier (default) or
  'later; when they go forward, a time of the skipped hour does not exist,
  and is read with the offset before (02:30 becomes 03:30). With 'error
  both are errors.
Example:
  (timezone-local->utc (timezone "Europe/Zurich") 2024 7 1 12 0 0)
    => 1719828000
  (timezone-local->utc (timezone "Europe/Zurich") 2024 10 27 2 30 0 'later)
    => 1729992600
```

### `timezone-name`

*(no documentation)*

### `timezone-names`

```
Syntax: (timezone-names)
Library: (scm timezone)
Description: Returns the sorted names of the zones of the tz database on
  this system ("Africa/Abidjan" ... "Pacific/Wallis", also the old names
  such as "US/Eastern"), '() without one.
Example:
  (and (member "Europe/Zurich" (timezone-names)) #t) => #t
```

### `timezone-next-transition`

```
Syntax: (timezone-next-transition zone seconds)
Library: (scm timezone)
Description: Returns the time (Unix seconds, UTC) of zone's next change of
  offset, abbreviation or daylight saving time after seconds, or #f if
  there is none.
Example:
  (timezone-next-transition (timezone "Europe/Zurich") 1704110400)
    => 1711846800   ; 2024-03-31 01:00 UTC
```

### `timezone-offset`

```
Syntax: (timezone-offset zone seconds)
Library: (scm timezone)
Description: Returns the offset from UTC, in seconds east, of zone at the
  time seconds (Unix seconds, UTC): what the clocks there differ from UTC.
Example:
  (timezone-offset (timezone "Europe/Zurich") 1719835200) => 7200  ; July
  (timezone-offset (timezone "Europe/Zurich") 1704110400) => 3600  ; January
```

### `timezone?`

*(no documentation)*

### `tzif->timezone`

```
Syntax: (tzif->timezone bytevector [name])
Library: (scm timezone)
Description: Reads a time zone from the contents of a TZif file (RFC 8536,
  versions 1 to 4), as in /usr/share/zoneinfo. name (default "") is the
  name timezone-name returns.
Example:
  (tzif->timezone (file->bytevector "/usr/share/zoneinfo/Europe/Zurich")
                  "Europe/Zurich")
```

