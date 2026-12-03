# `(scm tnef)`

TNEF (winmail.dat) reading — the attachments and text Outlook packs inside

## Overview

`(scm tnef)` reads TNEF (MS-OXTNEF), the `winmail.dat` that Outlook and
Exchange attach to mails for other mail programs. The real attachments of
such a mail are inside it, and often its formatted text too.

`read-tnef` takes the bytes of a `winmail.dat` and gives the message:
`tnef-subject`, `tnef-message-class`, `tnef-body` (the plain text, else the
HTML as text, else the text of the compressed RTF body, see `(scm rtf)`),
`tnef-html`, any MAPI property with `tnef-property`, and
`tnef-attachments`: each with `tnef-attachment-filename` (the long name
where there is one), `-mime-type`, `-content-id`, `-hidden?`, `-data` and
`-message` (an attached Outlook item, read as TNEF). A stream that was cut
short gives what was read up to there.

## Common uses

```scheme
(import (scm tnef) (scm mime))

;; the attachments inside a winmail.dat attached to a mail
(for-each (lambda (part)
            (when (tnef-bytes? (mime-part-body part))
              (for-each (lambda (a)
                          (display (tnef-attachment-filename a)) (newline))
                        (tnef-attachments (read-tnef (mime-part-body part))))))
          (mime-message-attachments msg))
```


## Exports

### `read-tnef`

```
Syntax: (read-tnef bytevector)
Library: (scm tnef)
Description: Reads the TNEF stream in bytevector (a winmail.dat) and
  returns it: the message's subject, class, bodies and MAPI properties,
  and its attachments. Raises an error if bytevector is not TNEF; a
  stream cut short gives what was read up to there.
Example:
  (map tnef-attachment-filename (tnef-attachments (read-tnef bytes)))
  => ("Offerte.pdf" "Plan.xlsx")
```

### `tnef-attachment-content-id`

```
Syntax: (tnef-attachment-content-id attachment)
Library: (scm tnef)
Description: Returns the content id of the attachment (an image shown in
  the HTML body), or #f.
Example:
  (tnef-attachment-content-id a) => "image001.png@01DA"
```

### `tnef-attachment-data`

```
Syntax: (tnef-attachment-data attachment)
Library: (scm tnef)
Description: Returns the contents of the attachment as a bytevector
  (attAttachData, else PR_ATTACH_DATA_BIN), or #f for an attached
  message (see tnef-attachment-message).
Example:
  (bytevector-length (tnef-attachment-data a)) => 48213
```

### `tnef-attachment-filename`

```
Syntax: (tnef-attachment-filename attachment)
Library: (scm tnef)
Description: Returns the file name of the attachment: the long name from
  its properties, else the short one, else its title; or #f.
Example:
  (tnef-attachment-filename a) => "Offerte 2027.pdf"
```

### `tnef-attachment-hidden?`

```
Syntax: (tnef-attachment-hidden? attachment)
Library: (scm tnef)
Description: Returns #t if Outlook hides the attachment (an image shown
  inside the body), else #f.
Example:
  (tnef-attachment-hidden? a) => #f
```

### `tnef-attachment-message`

```
Syntax: (tnef-attachment-message attachment)
Library: (scm tnef)
Description: Returns the attached message of an attachment that is an
  Outlook item stored as TNEF, read as a tnef, or #f.
Example:
  (tnef-subject (tnef-attachment-message a)) => "Vorgeschichte"
```

### `tnef-attachment-mime-type`

```
Syntax: (tnef-attachment-mime-type attachment)
Library: (scm tnef)
Description: Returns the MIME type of the attachment, or #f.
Example:
  (tnef-attachment-mime-type a) => "application/pdf"
```

### `tnef-attachment?`

*(no documentation)*

### `tnef-attachments`

```
Syntax: (tnef-attachments tnef)
Library: (scm tnef)
Description: Returns the attachments of the message, in order.
Example:
  (map tnef-attachment-filename (tnef-attachments t)) => ("Offerte.pdf")
```

### `tnef-body`

```
Syntax: (tnef-body tnef)
Library: (scm tnef)
Description: Returns the text of the message: its plain body, else its
  HTML body as text, else the text of its compressed RTF body, else the
  legacy attBody; "" if it has none.
Example:
  (tnef-body t) => "Grüezi Anna\n\nAnbei ..."
```

### `tnef-bytes?`

```
Syntax: (tnef-bytes? bytevector)
Library: (scm tnef)
Description: Returns #t if bytevector begins with the TNEF signature (as
  a winmail.dat does).
Example:
  (tnef-bytes? (read-file-bytes "winmail.dat")) => #t
```

### `tnef-html`

```
Syntax: (tnef-html tnef)
Library: (scm tnef)
Description: Returns the HTML body of the message: PR_HTML, else the
  HTML encapsulated in its compressed RTF, or #f.
Example:
  (tnef-html t) => "<html>...</html>"
```

### `tnef-message-class`

```
Syntax: (tnef-message-class tnef)
Library: (scm tnef)
Description: Returns the message class (such as "IPM.Note"), or #f.
Example:
  (tnef-message-class t) => "IPM.Microsoft Mail.Note"
```

### `tnef-property`

```
Syntax: (tnef-property tnef id)
Library: (scm tnef)
Description: Returns the MAPI property id of the message (as
  msg-property of (scm outlook msg) does: a string, bytevector, number,
  Unix seconds or boolean), or #f.
Example:
  (tnef-property t #x0037) => "Offerte"
```

### `tnef-subject`

```
Syntax: (tnef-subject tnef)
Library: (scm tnef)
Description: Returns the subject of the message, or #f.
Example:
  (tnef-subject t) => "Offerte"
```

### `tnef?`

*(no documentation)*

