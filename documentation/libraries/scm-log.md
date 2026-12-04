# `(scm log)`

Structured single-line logging — levels, fields, journald and JSON, rotating files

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


## Exports

### `close-log-file`

```
Syntax: (close-log-file log-file)
Library: (scm log)
Description: Closes a log file of open-log-file.
Example:
  (close-log-file (log-port))
```

### `log-access`

```
Syntax: (log-access method url status duration-ms)
Library: (scm log)
Description: Writes a single access log line: an INFO line in the http
  module of the form 'METHOD URL -> STATUS (Nms)'. status and duration-ms
  are integers.
Example:
  (log-access "GET" "/notes/42" 200 14)
```

### `log-debug`

```
Syntax: (log-debug module msg [fields])
Library: (scm log)
Description: Writes a DEBUG-level log line tagged with module, if
  (log-level) is 'debug. fields as for log-message.
Example:
  (parameterize ((log-level 'debug)) (log-debug "cache" "miss" '((key . "a"))))
```

### `log-error`

```
Syntax: (log-error module msg [fields])
Library: (scm log)
Description: Writes a single ERROR-level log line tagged with module.
Example:
  (log-error "db" "connection refused")
```

### `log-format`

*(no documentation)*

### `log-info`

```
Syntax: (log-info module msg [fields])
Library: (scm log)
Description: Writes a single INFO-level log line tagged with module to
  (log-port). module and msg are strings; fields as for log-message.
Example:
  (log-info "auth" "login ok" '((user . 42)))
```

### `log-level`

*(no documentation)*

### `log-message`

```
Syntax: (log-message level module msg [fields])
Library: (scm log)
Description: Writes one log line of level ('debug, 'info, 'warn or 'error)
  tagged with module, if level is not below (log-level). fields is an
  alist of more data, such as ((user . 42) (ms . 17)): key=value at the
  end of a text line, members of a JSON line. Line breaks in the message
  are written as \n, so that a line stays one entry.
Example:
  (log-message 'warn "db" "slow query" '((ms . 1200) (table . "orders")))
```

### `log-port`

*(no documentation)*

### `log-warn`

```
Syntax: (log-warn module msg [fields])
Library: (scm log)
Description: Writes a single WARN-level log line tagged with module.
Example:
  (log-warn "feeds" "fetch timed out, will retry")
```

### `open-log-file`

```
Syntax: (open-log-file path [options])
Library: (scm log)
Description: Opens path for logging (appending) and returns a log file to
  put in log-port. options is an alist:
    (max-size . bytes)  rotate when the file would grow past bytes: path
                        becomes path.1, path.1 path.2 ..., up to keep files
    (daily . #t)        rotate when the day changes: path becomes
                        path.YYYY-MM-DD, the oldest beyond keep are deleted
    (keep . 7)          how many old files to keep
  Every line is flushed, so a crash loses nothing written.
Example:
  (log-port (open-log-file "/var/log/app.log" '((max-size . 10000000) (keep . 5))))
  (log-info "app" "started")
```

