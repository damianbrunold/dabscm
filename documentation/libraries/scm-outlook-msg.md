# `(scm outlook msg)`

Outlook .msg reading — mails with recipients, bodies, attachments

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


## Exports

### `msg-attachment-content-id`

```
Syntax: (msg-attachment-content-id att)
Library: (scm outlook msg)
Description: Returns the content id of the attachment (what cid: URLs
  in the HTML body refer to), or #f.
Example:
  (msg-attachment-content-id a) => "image001.png@01DA"
```

### `msg-attachment-data`

```
Syntax: (msg-attachment-data att)
Library: (scm outlook msg)
Description: Returns the contents of a file attachment as a bytevector,
  or #f for an attached message (see msg-attachment-message) or an
  embedded OLE object.
Example:
  (bytevector-length (msg-attachment-data a)) => 48213
```

### `msg-attachment-filename`

```
Syntax: (msg-attachment-filename att)
Library: (scm outlook msg)
Description: Returns the file name of the attachment (the long name,
  else the short one, else its display name), or #f.
Example:
  (msg-attachment-filename a) => "Offerte 2027.pdf"
```

### `msg-attachment-hidden?`

```
Syntax: (msg-attachment-hidden? att)
Library: (scm outlook msg)
Description: Returns #t if Outlook hides the attachment (an image shown
  inside the body), else #f.
Example:
  (msg-attachment-hidden? a) => #f
```

### `msg-attachment-message`

```
Syntax: (msg-attachment-message att)
Library: (scm outlook msg)
Description: Returns the attached message of an attachment that is an
  Outlook item (a forwarded mail), read as a message, or #f.
Example:
  (msg-subject (msg-attachment-message a)) => "Vorgeschichte"
```

### `msg-attachment-mime-type`

```
Syntax: (msg-attachment-mime-type att)
Library: (scm outlook msg)
Description: Returns the MIME type of the attachment, or #f.
Example:
  (msg-attachment-mime-type a) => "application/pdf"
```

### `msg-attachment?`

*(no documentation)*

### `msg-attachments`

```
Syntax: (msg-attachments msg)
Library: (scm outlook msg)
Description: Returns the attachments of the message, in order.
Example:
  (map msg-attachment-filename (msg-attachments m)) => ("Offerte.pdf")
```

### `msg-body`

```
Syntax: (msg-body msg)
Library: (scm outlook msg)
Description: Returns the text of the message: the plain text body if
  it has one, else its HTML body as text (html->text), else the text of
  its RTF body; "" if it has none. Line ends are LF.
Example:
  (msg-body m) => "Hallo Anna\n\nAnbei die Offerte."
```

### `msg-class`

```
Syntax: (msg-class msg)
Library: (scm outlook msg)
Description: Returns the message class, such as "IPM.Note" for a mail
  or "IPM.Schedule.Meeting.Request", or #f.
Example:
  (msg-class m) => "IPM.Note"
```

### `msg-file?`

```
Syntax: (msg-file? path)
Library: (scm outlook msg)
Description: Returns #t if the file at path is a compound file with the
  properties of an Outlook item (a __properties_version1.0 stream and a
  message class).
Example:
  (msg-file? "mail.msg") => #t
```

### `msg-headers`

```
Syntax: (msg-headers msg)
Library: (scm outlook msg)
Description: Returns the internet headers the message was received with
  (PR_TRANSPORT_MESSAGE_HEADERS) as parse-headers of (scm mime) gives
  them: a list of (name . raw value), names in lower case; () for a
  mail that was written, not received.
Example:
  (assoc "received" (msg-headers m)) => ("received" . "from ...")
```

### `msg-html`

```
Syntax: (msg-html msg)
Library: (scm outlook msg)
Description: Returns the HTML body of the message: PR_HTML, else the
  HTML encapsulated in its compressed RTF, or #f if it has none.
Example:
  (msg-html m) => "<html>...</html>"
```

### `msg-in-reply-to`

```
Syntax: (msg-in-reply-to msg)
Library: (scm outlook msg)
Description: Returns the Message-ID the message replies to, without
  angle brackets, or #f.
Example:
  (msg-in-reply-to m) => "abc122@example.ch"
```

### `msg-message-id`

```
Syntax: (msg-message-id msg)
Library: (scm outlook msg)
Description: Returns the internet Message-ID without angle brackets, or
  #f.
Example:
  (msg-message-id m) => "abc123@example.ch"
```

### `msg-property`

```
Syntax: (msg-property msg id)
Library: (scm outlook msg)
Description: Returns the MAPI property id (a number such as #x0037 for
  the subject) of the message msg: a string for text, a bytevector for
  binary data, an integer for numbers, Unix seconds for times, #t or #f
  for flags, or #f if the message does not have it.
Example:
  (msg-property msg #x0037)  => "Offerte"
  (msg-property msg #x0E06)  => 1796112905
```

### `msg-received-time`

```
Syntax: (msg-received-time msg)
Library: (scm outlook msg)
Description: Returns when the message was delivered
  (PR_MESSAGE_DELIVERY_TIME) as Unix seconds, or #f.
Example:
  (msg-received-time m) => 1796112905
```

### `msg-recipients`

```
Syntax: (msg-recipients msg)
Library: (scm outlook msg)
Description: Returns the recipients as a list of (kind name address):
  kind is the symbol to, cc or bcc, name the display name or #f, address
  the SMTP address where the file has one, else the address as stored.
  When the file has no recipient storages, the To and Cc of the
  transport headers are used.
Example:
  (msg-recipients m) => ((to "Anna Muster" "anna@example.ch") (cc #f "b@x.ch"))
```

### `msg-references`

```
Syntax: (msg-references msg)
Library: (scm outlook msg)
Description: Returns the Message-IDs of the References header (the
  conversation so far, oldest first), as a list.
Example:
  (msg-references m) => ("a1@example.ch" "a2@example.ch")
```

### `msg-sender`

```
Syntax: (msg-sender msg)
Library: (scm outlook msg)
Description: Returns the sender as (name . address): the SMTP address
  where the file has one (the sender's SMTP property, the sent-
  representing one, or the From of the transport headers), else the
  address as stored (an X.500 address for Exchange users). Either part
  may be #f.
Example:
  (msg-sender m) => ("Anna Muster" . "anna@example.ch")
```

### `msg-sent-time`

```
Syntax: (msg-sent-time msg)
Library: (scm outlook msg)
Description: Returns when the message was sent (PR_CLIENT_SUBMIT_TIME,
  else the Date header) as Unix seconds, or #f.
Example:
  (msg-sent-time m) => 1796112900
```

### `msg-subject`

```
Syntax: (msg-subject msg)
Library: (scm outlook msg)
Description: Returns the subject of the message, "" if it has none.
Example:
  (msg-subject m) => "AW: Offerte"
```

### `msg?`

*(no documentation)*

### `read-msg`

```
Syntax: (read-msg source)
Library: (scm outlook msg)
Description: Reads an Outlook .msg file from source (a file name or a
  bytevector) and returns the message. Raises an error if source is not
  a compound file.
Example:
  (define m (read-msg "Offerte.msg"))
  (msg-subject m) => "Offerte"
```

