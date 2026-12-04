# `(scm net imap)`

IMAP client — mailboxes, search, fetch, flags, move, append; TLS and OAuth 2.0

## Overview

`(scm net imap)` is an IMAP client (RFC 3501): it connects to a mail server
over TLS, logs in (with a password or an OAuth 2.0 token), lists and
selects mailboxes, searches, fetches headers and whole messages, sets
flags, copies, moves, appends and deletes messages. Messages are addressed
by UID; whole messages come back parsed by `(scm mime)`.

## Common uses

```scheme
(import (scm net imap) (scm mime))

(define s (imap-connect "imap.example.com"))       ; TLS on port 993
(imap-login s "ada@example.com" password)
(imap-select s "INBOX")                            ; => ((exists . 42) ...)

(define uids (imap-search s 'unseen 'since "1-Jan-2025"))
(imap-fetch s uids)          ; => (((uid . 1203) (flags ...) (size . 4200) (header . #u8(...))) ...)
(mime-part-header (imap-fetch-message s (car uids)) "subject")

(imap-store-flags s uids 'add '("\\Seen"))
(imap-move s uids "Archive")
(imap-logout s)
```

`imap-connect` takes `'((security . starttls))` for port 143 with STARTTLS.
Search criteria are symbols (keywords such as `unseen`, `from`, `since`,
`subject`, `larger`), strings (sent quoted, so user input is safe) and
numbers. Mailbox names are Unicode strings; the modified UTF-7 of IMAP is
done by `imap-utf7-encode` and `imap-utf7-decode`. `imap-command` sends any
other command and returns the parsed responses.


## Exports

### `imap-append`

```
Syntax: (imap-append session mailbox message [flags])
Library: (scm net imap)
Description: Adds message (a bytevector or string with CRLF line ends, as
  email->string of (scm net email) makes it) to mailbox, with flags (a
  list of strings, such as ("\\Seen")): to keep a copy of sent mail or
  to import messages. Returns #t.
Example:
  (imap-append s "Sent" (email->string msg) '("\\Seen"))
```

### `imap-capabilities`

```
Syntax: (imap-capabilities session)
Library: (scm net imap)
Description: Returns the server's capabilities as a list of strings, as it
  last announced them (they change after login).
Example:
  (imap-capabilities s) => ("IMAP4rev1" "IDLE" "MOVE" ...)
```

### `imap-command`

```
Syntax: (imap-command session command)
Library: (scm net imap)
Description: Sends one IMAP command (without tag) and returns two values:
  the untagged responses, each a list of parsed items (atoms as strings,
  numbers, quoted strings as (quoted . string), literals as bytevectors,
  NIL as #f, parenthesized lists as lists), and the status line after
  the tag ("OK ...", "NO ..." or "BAD ..."). For what the other
  procedures do not cover.
Example:
  (imap-command s "NOOP") => () "OK NOOP completed"
```

### `imap-connect`

```
Syntax: (imap-connect host [options])
Library: (scm net imap)
Description: Connects to the IMAP server host and returns a session, not
  yet logged in. options is an alist: (security . tls) (default, port
  993), starttls (port 143, upgraded before anything else is sent) or
  plaintext (only for tests); (port . n); (verify . #f) to accept any
  certificate (insecure).
Example:
  (define s (imap-connect "imap.example.com"))
  (imap-login s "ada@example.com" password)
```

### `imap-copy`

```
Syntax: (imap-copy session uids mailbox)
Library: (scm net imap)
Description: Copies messages to mailbox. Returns #t.
Example:
  (imap-copy s '(1203) "Archiv")
```

### `imap-examine`

```
Syntax: (imap-examine session mailbox)
Library: (scm net imap)
Description: As imap-select, but read-only: fetching does not set \\Seen.
Example:
  (imap-examine s "Archiv")
```

### `imap-expunge`

```
Syntax: (imap-expunge session)
Library: (scm net imap)
Description: Removes the messages flagged \\Deleted from the selected
  mailbox. Returns #t.
Example:
  (imap-expunge s)
```

### `imap-fetch`

```
Syntax: (imap-fetch session uids [items])
Library: (scm net imap)
Description: Fetches messages of the selected mailbox by UID (a UID, a list
  of UIDs, or a set such as "1:*") and returns a list of alists, one per
  message: uid, flags, size, internaldate and header (the raw header
  bytes, for (scm mime)'s parse-mime-message) by default; items is a
  string of IMAP fetch items for others (BODY.PEEK[] gives body). The
  \\Seen flag is not set.
Example:
  (map (lambda (m) (cdr (assq 'uid m))) (imap-fetch s (imap-search s 'unseen)))
```

### `imap-fetch-message`

```
Syntax: (imap-fetch-message session uid)
Library: (scm net imap)
Description: Fetches the whole message uid of the selected mailbox and
  returns it parsed by (scm mime) (parse-mime-message), or #f if there is
  no such message. The \\Seen flag is not set.
Example:
  (mime-part-header (imap-fetch-message s 1203) "subject") => "Invoice"
```

### `imap-has-capability?`

```
Syntax: (imap-has-capability? session name)
Library: (scm net imap)
Description: Returns #t if the server announced capability name (case is
  ignored).
Example:
  (imap-has-capability? s "MOVE") => #t
```

### `imap-list`

```
Syntax: (imap-list session [pattern])
Library: (scm net imap)
Description: Returns the mailboxes matching pattern (default "*": all) as
  a list of (name flags delimiter): the name decoded from modified UTF-7,
  the flags as strings such as "\\HasNoChildren" or "\\Sent".
Example:
  (map car (imap-list s)) => ("INBOX" "Archiv" "Entwürfe" ...)
```

### `imap-login`

```
Syntax: (imap-login session user password)
Library: (scm net imap)
Description: Logs in with user name and password (LOGIN). Signals an error
  with the server's message when they are refused. Returns #t.
Example:
  (imap-login s "ada@example.com" (get-environment-variable "IMAP_PASSWORD"))
```

### `imap-login-oauth2`

```
Syntax: (imap-login-oauth2 session user access-token)
Library: (scm net imap)
Description: Logs in with an OAuth 2.0 access token (AUTHENTICATE
  XOAUTH2), as Gmail and Microsoft 365 want it. Returns #t.
Example:
  (imap-login-oauth2 s "ada@gmail.com" token)
```

### `imap-logout`

```
Syntax: (imap-logout session)
Library: (scm net imap)
Description: Logs out and closes the connection; errors on the way are
  ignored. Returns #t.
Example:
  (imap-logout s)
```

### `imap-move`

```
Syntax: (imap-move session uids mailbox)
Library: (scm net imap)
Description: Moves messages to mailbox: with MOVE (RFC 6851) when the
  server has it, else by copying, flagging them \\Deleted and expunging
  them (UID EXPUNGE with UIDPLUS, so only these). Returns #t.
Example:
  (imap-move s (imap-search s 'from "newsletter@example.com") "Newsletters")
```

### `imap-search`

```
Syntax: (imap-search session criterion ...)
Library: (scm net imap)
Description: Returns the UIDs of the messages of the selected mailbox that
  match all criteria (UID SEARCH, RFC 3501 6.4.4). A symbol is a keyword
  (unseen, from, since, larger ...), a string is sent quoted (so values
  from users are safe), an integer as it is, a list in parentheses. No
  criteria means all messages.
Example:
  (imap-search s 'unseen 'from "billing@example.com" 'since "1-Jan-2025")
    => (1203 1207)
```

### `imap-select`

```
Syntax: (imap-select session mailbox)
Library: (scm net imap)
Description: Selects mailbox for reading and changing, and returns what
  the server says about it, an alist: exists (the number of messages),
  recent, flags, uidvalidity, uidnext and unseen, as far as given.
Example:
  (cdr (assq 'exists (imap-select s "INBOX"))) => 42
```

### `imap-session?`

*(no documentation)*

### `imap-store-flags`

```
Syntax: (imap-store-flags session uids how flags)
Library: (scm net imap)
Description: Changes the flags of messages: how is 'add, 'remove or 'set,
  flags a list of strings such as ("\\Seen" "\\Flagged") or keywords
  ("$Label1"). Returns #t.
Example:
  (imap-store-flags s '(1203) 'add '("\\Seen"))
```

### `imap-utf7-decode`

```
Syntax: (imap-utf7-decode string)
Library: (scm net imap)
Description: Decodes a mailbox name from IMAP's modified UTF-7, as servers
  send them. Malformed sequences are left as they are.
Example:
  (imap-utf7-decode "Entw&APw-rfe") => "Entwürfe"
```

### `imap-utf7-encode`

```
Syntax: (imap-utf7-encode string)
Library: (scm net imap)
Description: Returns a mailbox name in IMAP's modified UTF-7 (RFC 3501,
  5.1.3), as it is sent to the server: & becomes &-, characters outside
  printable ASCII are base64 of their UTF-16 between & and -.
Example:
  (imap-utf7-encode "Entwürfe") => "Entw&APw-rfe"
```

