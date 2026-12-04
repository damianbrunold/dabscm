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
