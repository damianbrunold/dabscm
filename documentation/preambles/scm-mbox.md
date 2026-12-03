## Overview

`(scm mbox)` reads mbox mail folders, as Thunderbird, mutt and Google Takeout
write them. A message starts with a `From ` line at the beginning of the file
or after an empty line; lines quoted when the folder was written (`>From `,
`>>From ` …) lose one `>`, which reads both the mboxo and the mboxrd variant.

The folder is read in blocks and only one message is in memory at a time, so
folders of any size can be walked. Each message is passed on as a bytevector,
ready for `parse-mime-message` from `(scm mime)`.

## Common uses

```scheme
(import (scm mbox) (scm mime))

(mbox-for-each
 (lambda (bytes)
   (let ((msg (parse-mime-message bytes)))
     (display (mime-part-header msg "subject"))
     (newline)))
 "Inbox.mbox")                                ; => the number of messages

(mbox-fold (lambda (bytes n) (+ n 1)) 0 "Inbox.mbox")
(mbox-file? "Inbox")                          ; => #t
```
