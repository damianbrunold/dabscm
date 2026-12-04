## Overview

`(scm log)` is structured single-line logging. Each entry is one line of the form
`YYYY-MM-DD HH:MM:SS LEVEL [module] message key=value ...`, written to the port
returned by the `log-port` parameter (the current error port by default), or to
a log file that rotates. Lines from several threads do not mix.

## Common uses

```scheme
(import (scm log))

(log-info  "auth"  "login ok for user 42")
(log-warn  "feeds" "fetch timed out, will retry")
(log-error "db"    "connection refused")
```

The first argument is a short module/category tag, the second the message.
`log-access` writes access-log style entries. Redirect output by parameterizing
`log-port` — handy for tests or for sending logs to a file:

```scheme
(parameterize ((log-port (current-output-port)))
  (log-info "demo" "hello"))
```

## Levels, fields and formats

`log-debug`, `log-info`, `log-warn` and `log-error` take an optional alist
of fields. Messages below `log-level` (`'info` by default) are dropped:

```scheme
(parameterize ((log-level 'debug))
  (log-debug "cache" "miss" '((key . "user:42") (ms . 3))))
;; 2026-01-05 10:00:00 DEBUG [cache] miss key=user:42 ms=3
```

`log-format` chooses the line: `'text` (above), `'journald` for services
under systemd (`<6>[cache] miss key=user:42`, the time left to journald) or
`'json` (one object per line with time, level, module, msg and the fields).

## Log files

```scheme
(log-port (open-log-file "/var/log/app.log" '((max-size . 10000000) (keep . 5))))
```

`(max-size . bytes)` rotates `app.log` into `app.log.1` … `app.log.5`;
`(daily . #t)` rotates at the first line of a new day into
`app.log.YYYY-MM-DD` and deletes the oldest beyond `keep`. Each line is
flushed.
