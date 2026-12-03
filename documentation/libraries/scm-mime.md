# `(scm mime)`

Reading e-mail — headers, addresses, MIME parts, body text, attachments

## Overview

`(scm mime)` reads e-mail: RFC 5322 messages with MIME bodies, as saved in
`.eml` files and mbox folders (see `(scm mbox)`). `(scm net email)` is the
writer.

`parse-mime-message` turns the bytes of a message into a tree of parts. Every
part has

- its headers: `(name . value)` pairs in order, names in lower case, values
  unfolded but raw; `mime-part-header` gives a value with its RFC 2047 encoded
  words decoded
- a content type (`"text/plain"`, `"multipart/mixed"` …) and its parameters,
  with RFC 2231 continuations and charsets decoded (`mime-part-parameter`,
  `mime-part-charset`, `mime-part-filename`, `mime-part-disposition`)
- either a body, the bytes with the transfer encoding removed
  (`mime-part-body`, or `mime-part-text` decoded with its charset), or child
  parts (`mime-part-parts`) for `multipart/*`. A `message/rfc822` part also
  carries the message it contains, parsed (`mime-part-message`).

On top of the tree, the message as a mail reader shows it:

- `mime-message-text-body`: the readable text — text/plain where there is a
  choice, else the HTML as text (`html->text` from `(scm html parser)`)
- `mime-message-html-body`, `mime-message-attachments`
- `mime-message-addresses` (`(name . address)` pairs of From, To, Cc …) and
  `mime-message-date` (Unix seconds)

The header helpers work on their own too: `parse-headers`,
`decode-encoded-words`, `parse-address-list`, `parse-header-parameters`,
`parse-message-ids` and `parse-mail-date`.

Mail is often broken, and parsing never raises on content: header lines
without a colon are skipped, a multipart without its boundary is read as text,
and unknown charsets and transfer encodings are read as they are. Text without
a charset, or in an unknown one, is read as UTF-8 when it is valid UTF-8 and
as windows-1252 otherwise; iso-8859-1 is read as its superset windows-1252.

## Common uses

```scheme
(import (scm mime))

(define msg (parse-mime-message (read-file-bytes "Offerte.eml")))

(mime-part-header msg "subject")              ; => "Offerte Müller"
(mime-message-addresses msg "from")           ; => (("Jürg Müller" . "jm@example.ch"))
(mime-message-date msg)                       ; => 1796112900
(parse-message-ids (mime-part-header msg "references"))
(mime-message-text-body msg)                  ; => "Grüezi Anna\n\n..."

(for-each (lambda (a)
            (if (mime-part-message a)          ; an attached e-mail
                (display (mime-part-header (mime-part-message a) "subject"))
                (display (mime-part-filename a)))
            (newline))
          (mime-message-attachments msg))
```


## Exports

### `decode-encoded-words`

```
Syntax: (decode-encoded-words string)
Library: (scm mime)
Description: Decodes the RFC 2047 encoded words (=?charset?B?...?= and
  =?charset?Q?...?=) in a header value and returns the string. White
  space between two encoded words is dropped, and the bytes of
  neighbouring words in the same charset are joined before decoding, so a
  character split across two words comes out whole. Text that is not an
  encoded word is kept as it is.
Example:
  (decode-encoded-words "=?UTF-8?Q?Gr=C3=BC=C3=9Fe?= aus =?ISO-8859-1?B?WvxyaWNo?=")
  => "Grüße aus Zürich"
```

### `mime-message-addresses`

```
Syntax: (mime-message-addresses msg name)
Library: (scm mime)
Description: Returns the addresses of the header fields named name (such
  as "from", "to", "cc", "bcc", "reply-to") of msg as a list of
  (display-name . address) pairs, from all fields of that name, as
  parse-address-list gives them.
Example:
  (mime-message-addresses msg "to") => (("Anna Muster" . "anna@example.ch"))
```

### `mime-message-attachments`

```
Syntax: (mime-message-attachments msg)
Library: (scm mime)
Description: Returns the attachments of the message msg as a list of
  leaf parts, in order: parts marked as attachment, parts with a file
  name, parts that are not text (images of an HTML body included) and
  attached messages (message/rfc822, with mime-part-message). The text
  and HTML versions of the body are not attachments.
Example:
  (map mime-part-filename (mime-message-attachments msg))
  => ("Offerte.pdf" "image001.png")
```

### `mime-message-date`

```
Syntax: (mime-message-date msg)
Library: (scm mime)
Description: Returns the Date of the message msg as Unix seconds, or #f
  if it has none or it cannot be read.
Example:
  (mime-message-date msg) => 1796112900
```

### `mime-message-html-body`

```
Syntax: (mime-message-html-body msg)
Library: (scm mime)
Description: Returns the HTML body of the message msg as a string (the
  first text/html part that is not an attachment, as chosen from
  alternatives), or #f if the message has none.
Example:
  (mime-message-html-body msg) => "<html>...</html>"
```

### `mime-message-text-body`

```
Syntax: (mime-message-text-body msg)
Library: (scm mime)
Description: Returns the readable text of the message msg (a part from
  parse-mime-message): of each multipart/alternative the text/plain
  version is taken if there is one, else the HTML turned into text with
  html->text; the inline text parts of a multipart/mixed are joined with
  blank lines; attachments are left out. Returns "" if there is no text.
Example:
  (mime-message-text-body msg) => "Hallo Anna\n\nAnbei die Offerte.\n"
```

### `mime-part-body`

*(no documentation)*

### `mime-part-charset`

```
Syntax: (mime-part-charset part)
Library: (scm mime)
Description: Returns the charset parameter of part's Content-Type in
  lower case, or #f.
Example:
  (mime-part-charset part) => "iso-8859-1"
```

### `mime-part-content-id`

```
Syntax: (mime-part-content-id part)
Library: (scm mime)
Description: Returns the Content-ID of part without angle brackets (what
  cid: URLs in an HTML body refer to), or #f.
Example:
  (mime-part-content-id part) => "image001.png@01DA"
```

### `mime-part-content-type`

*(no documentation)*

### `mime-part-disposition`

```
Syntax: (mime-part-disposition part)
Library: (scm mime)
Description: Returns the Content-Disposition of part in lower case
  ("inline" or "attachment" usually), or #f if it has none.
Example:
  (mime-part-disposition part) => "attachment"
```

### `mime-part-filename`

```
Syntax: (mime-part-filename part)
Library: (scm mime)
Description: Returns the file name of part, from the Content-Disposition
  filename parameter or else the Content-Type name parameter, decoded
  and without any directory, or #f.
Example:
  (mime-part-filename part) => "Offerte 2026.pdf"
```

### `mime-part-for-each`

```
Syntax: (mime-part-for-each proc part)
Library: (scm mime)
Description: Calls proc on part and on all parts below it, depth first,
  in order. The parts of a message/rfc822 part's own message are not
  visited (see mime-part-message).
Example:
  (mime-part-for-each (lambda (p) (display (mime-part-content-type p))) msg)
```

### `mime-part-header`

```
Syntax: (mime-part-header part name)
Library: (scm mime)
Description: Returns the value of the first header field named name (case
  ignored) of part with encoded words decoded and white space collapsed,
  or #f if there is none. Use mime-part-headers for raw values.
Example:
  (mime-part-header msg "Subject") => "Grüße aus Zürich"
```

### `mime-part-header-all`

```
Syntax: (mime-part-header-all part name)
Library: (scm mime)
Description: Returns the raw values of all header fields named name (case
  ignored) of part, in order, as a list of strings (Received headers come
  several times).
Example:
  (mime-part-header-all msg "received") => ("from a ..." "from b ...")
```

### `mime-part-headers`

*(no documentation)*

### `mime-part-message`

*(no documentation)*

### `mime-part-multipart?`

```
Syntax: (mime-part-multipart? part)
Library: (scm mime)
Description: Returns #t if part is a multipart/* part with child parts
  (mime-part-parts), #f if it is a leaf with a body.
Example:
  (mime-part-multipart? msg) => #t
```

### `mime-part-parameter`

```
Syntax: (mime-part-parameter part name)
Library: (scm mime)
Description: Returns the value of the Content-Type parameter name (lower
  case) of part, or #f.
Example:
  (mime-part-parameter part "charset") => "utf-8"
```

### `mime-part-parameters`

*(no documentation)*

### `mime-part-parts`

*(no documentation)*

### `mime-part-text`

```
Syntax: (mime-part-text part)
Library: (scm mime)
Description: Returns the body of the leaf part decoded as text with its
  charset (none, us-ascii and unknown charsets: UTF-8 if the bytes are
  valid UTF-8, else windows-1252; iso-8859-1 is read as windows-1252),
  with CRLF line ends turned into LF. Returns #f for a multipart part.
Example:
  (mime-part-text part) => "Grüezi\n"
```

### `mime-part?`

*(no documentation)*

### `parse-address-list`

```
Syntax: (parse-address-list string)
Library: (scm mime)
Description: Parses an address header value (From, To, Cc, Reply-To ...)
  and returns a list of (name . address) pairs in order. name is the
  display name, unquoted and with encoded words decoded, or #f; address
  is the addr-spec as written (case kept), or #f when an entry has only a
  name. Groups ("team: a@x, b@y;"), comments, Outlook's ; separator,
  quoted and unquoted "Last, First" names are handled.
Example:
  (parse-address-list "\"Muster, Anna\" <anna@example.ch>, bob@example.ch (Bob)")
  => (("Muster, Anna" . "anna@example.ch") ("Bob" . "bob@example.ch"))
```

### `parse-header-parameters`

```
Syntax: (parse-header-parameters string)
Library: (scm mime)
Description: Parses a header value with parameters, such as Content-Type
  or Content-Disposition, and returns (value . params): value is the
  part before the first ; in lower case, params a list of (name . value)
  pairs with names in lower case and values unquoted. RFC 2231 extended
  and continued parameters (filename*=UTF-8''%C3%A4.pdf, name*0=...) are
  joined and decoded, and encoded words in quoted values, which many
  mailers write, are decoded too.
Example:
  (parse-header-parameters "text/plain; charset=\"UTF-8\"; format=flowed")
  => ("text/plain" ("charset" . "UTF-8") ("format" . "flowed"))
  (parse-header-parameters "attachment; filename*=UTF-8''%C3%A4.pdf")
  => ("attachment" ("filename" . "ä.pdf"))
```

### `parse-headers`

```
Syntax: (parse-headers string)
Library: (scm mime)
Description: Parses a header block (the lines before the first empty
  line of a message, CRLF or LF line ends) and returns its fields in
  order as a list of (name . value) pairs: names in lower case, values
  unfolded and trimmed but not decoded (see decode-encoded-words). Lines
  that are neither a field nor a continuation are skipped, as is a
  leading mbox "From " line.
Example:
  (parse-headers "Subject: Hello\r\n world\r\nTo: a@b.ch\r\n")
  => (("subject" . "Hello world") ("to" . "a@b.ch"))
```

### `parse-mail-date`

```
Syntax: (parse-mail-date string)
Library: (scm mime)
Description: Parses the date of a Date or Received header and returns
  Unix seconds, or #f. Folding, tabs, comments such as (CET) and a
  missing zone (read as UTC) are accepted; for Received, the date after
  the last ; is used. ISO 8601 dates are accepted as well.
Example:
  (parse-mail-date "Tue, 1 Dec 2026 09:15:00 +0100 (CET)") => 1796112900
```

### `parse-message-ids`

```
Syntax: (parse-message-ids string)
Library: (scm mime)
Description: Returns the message ids in a Message-ID, In-Reply-To or
  References header value as a list of strings without the angle
  brackets. Without any <...>, the value's words are taken.
Example:
  (parse-message-ids "<a@x> <b@y>") => ("a@x" "b@y")
```

### `parse-mime-message`

```
Syntax: (parse-mime-message bytevector-or-string)
Library: (scm mime)
Description: Parses an e-mail message (RFC 5322 with MIME, as in an .eml
  file; a string is taken as UTF-8) and returns its root part. Leaf parts
  carry their body with the transfer encoding (base64, quoted-printable)
  removed, multipart parts their child parts, message/rfc822 parts also
  the parsed inner message (mime-part-message). Header values stay raw;
  mime-part-header decodes them.
Example:
  (define msg (parse-mime-message (read-file-bytes "mail.eml")))
  (mime-part-header msg "subject")   => "Offerte"
  (mime-part-content-type msg)       => "multipart/mixed"
```

