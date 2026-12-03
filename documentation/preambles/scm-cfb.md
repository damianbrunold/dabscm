## Overview

`(scm cfb)` reads Compound File Binary files (MS-CFB, also called OLE2 or
structured storage), the container of Outlook `.msg` mails and of Word, Excel
and PowerPoint 97–2003 files. A compound file is a small file system:
storages (directories) and streams (files) in a tree.

`open-cfb` reads the file (or a bytevector) into memory and checks its
structure; `cfb-root`, `cfb-children`, `cfb-child` and `cfb-ref` walk the
tree, and `cfb-read-stream` returns a stream's bytes, whether it is stored in
regular sectors or in the mini stream. Both versions of the format are read
(512- and 4096-byte sectors). Writing is not supported.

`(scm outlook msg)` reads Outlook items on top of it.

## Common uses

```scheme
(import (scm cfb))

(define c (open-cfb "mail.msg"))
(cfb-walk (lambda (path entry)
            (display path) (display " ")
            (display (cfb-entry-size entry)) (newline))
          c)
(cfb-read-stream c (cfb-ref c "__substg1.0_0037001F"))   ; UTF-16 subject
(cfb-file? "Bericht.doc")                                 ; => #t
```
