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
