# `(scm mbox)`

Reading mbox mail folders, one message at a time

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


## Exports

### `mbox-file?`

```
Syntax: (mbox-file? path)
Library: (scm mbox)
Description: Returns #t if the file path begins like an mbox folder: with
  a "From " line followed by a line that looks like a header field.
Example:
  (mbox-file? "Inbox") => #t
```

### `mbox-fold`

```
Syntax: (mbox-fold proc seed source)
Library: (scm mbox)
Description: Reads the messages of the mbox folder source (a file name or
  a binary input port) in order and folds proc over them: (proc message
  acc) is called with each message as a bytevector (without its "From "
  separator line, the >From quoting removed, line ends as in the file)
  and the value of the previous call, seed for the first. Empty messages
  are skipped. Returns the
  last value. The file is read in blocks, one message at a time.
Example:
  (mbox-fold (lambda (msg n) (+ n 1)) 0 "Inbox.mbox") => 1342
```

### `mbox-for-each`

```
Syntax: (mbox-for-each proc source)
Library: (scm mbox)
Description: Calls proc on each message of the mbox folder source (a
  file name or a binary input port), in order, as a bytevector (see
  mbox-fold), and returns the number of messages. Parse a message with
  parse-mime-message from (scm mime).
Example:
  (mbox-for-each
   (lambda (msg)
     (display (mime-part-header (parse-mime-message msg) "subject"))
     (newline))
   "Inbox.mbox")
```

