## Overview

`(scm outlook msg)` reads Outlook `.msg` files (MS-OXMSG): a mail, meeting
request or other item saved from Outlook, with its recipients and
attachments, attached mails included. It is built on `(scm cfb)`.

- `msg-subject`, `msg-sender` (`(name . address)`), `msg-recipients`
  (`(kind name address)` with kind `to`, `cc` or `bcc`), `msg-sent-time`
  and `msg-received-time` (Unix seconds), `msg-message-id`,
  `msg-in-reply-to`, `msg-references`
- `msg-body`: the plain text body, else the HTML body as text, else the text
  of the compressed RTF body (see `(scm rtf)`); `msg-html`
- `msg-headers`: the internet headers the mail was received with, parsed by
  `(scm mime)`
- `msg-attachments`, with `msg-attachment-filename`, `-mime-type`,
  `-content-id`, `-hidden?`, `-data` (the bytes) and `-message` (an attached
  Outlook item, read as a message)
- `msg-property` reads any MAPI property by its id

Text is decoded from UTF-16 or, for older files, from the message's code
page. For Exchange users Outlook may store only an X.500 address
(`/O=ORG/OU=.../CN=RECIPIENTS/CN=...`); the SMTP address is used wherever the
file has one (the SMTP properties, the transport headers).

## Common uses

```scheme
(import (scm outlook msg))

(define m (read-msg "Offerte.msg"))
(msg-subject m)               ; => "AW: Offerte"
(msg-sender m)                ; => ("Anna Muster" . "anna@example.ch")
(msg-recipients m)            ; => ((to "Bob" "bob@example.ch"))
(msg-body m)                  ; => "Hallo Bob\n\n..."
(for-each (lambda (a)
            (cond ((msg-attachment-message a)
                   => (lambda (inner) (display (msg-subject inner))))
                  (else (display (msg-attachment-filename a))))
            (newline))
          (msg-attachments m))
```
