# `(scm cfb)`

Compound File Binary (OLE2) reading — the container of .msg, .doc, .xls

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


## Exports

### `cfb-child`

```
Syntax: (cfb-child cfb storage name)
Library: (scm cfb)
Description: Returns the entry named name (case ignored, as in compound
  files) in the storage entry storage, or #f.
Example:
  (cfb-child msg (cfb-root msg) "__properties_version1.0")
```

### `cfb-children`

```
Syntax: (cfb-children cfb entry)
Library: (scm cfb)
Description: Returns the entries in the storage entry (the root or a
  storage) as a list, in the order of the directory's tree (by name
  length, then name). A stream has no children.
Example:
  (map cfb-entry-name (cfb-children msg (cfb-root msg)))
```

### `cfb-entry-name`

*(no documentation)*

### `cfb-entry-size`

*(no documentation)*

### `cfb-entry-type`

*(no documentation)*

### `cfb-entry?`

*(no documentation)*

### `cfb-file?`

```
Syntax: (cfb-file? path)
Library: (scm cfb)
Description: Returns #t if the file at path begins with the signature of
  a compound file (an Outlook .msg, a .doc, .xls or .ppt ...).
Example:
  (cfb-file? "mail.msg") => #t
```

### `cfb-read-stream`

```
Syntax: (cfb-read-stream cfb entry)
Library: (scm cfb)
Description: Returns the contents of the stream entry as a bytevector.
  Small streams are read from the mini stream, larger ones from their
  sectors.
Example:
  (cfb-read-stream msg (cfb-ref msg "__substg1.0_0037001F"))
```

### `cfb-ref`

```
Syntax: (cfb-ref cfb path [storage])
Library: (scm cfb)
Description: Returns the entry at path, names separated by /, below
  storage (default: the root), or #f if there is none.
Example:
  (cfb-ref msg "__recip_version1.0_#00000000/__substg1.0_3001001F")
```

### `cfb-root`

```
Syntax: (cfb-root cfb)
Library: (scm cfb)
Description: Returns the root storage entry of the compound file cfb.
Example:
  (cfb-entry-type (cfb-root msg)) => root
```

### `cfb-walk`

```
Syntax: (cfb-walk proc cfb)
Library: (scm cfb)
Description: Calls (proc path entry) for every storage and stream of the
  compound file, depth first, with path the names from the root joined
  by /.
Example:
  (cfb-walk (lambda (path e) (display path) (newline)) msg)
```

### `cfb?`

*(no documentation)*

### `open-cfb`

```
Syntax: (open-cfb source)
Library: (scm cfb)
Description: Reads a compound file from source, a file name or a
  bytevector, and returns a cfb object to read its storages and streams
  with. Raises an error if source is not a compound file or its
  structure is broken.
Example:
  (define msg (open-cfb "mail.msg"))
  (map cfb-entry-name (cfb-children msg (cfb-root msg)))
  => ("__nameid_version1.0" "__substg1.0_0037001F" ...)
```

