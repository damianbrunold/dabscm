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
