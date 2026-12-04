## Overview

`(scm archive)` works with whole-file archives and compressed files: it creates,
extracts, and lists tar archives and compresses/decompresses individual files
with gzip, bzip2, and xz. It also re-exports the in-memory ZIP and compression
helpers from `(scm zip)` and `(scm compression)`. The tar procedures use the
`tar` program when there is one and otherwise do the work themselves for
`.tar` and `.tar.gz`; bzip2 and xz need their programs.

## Common uses

Create, list, and extract a tar archive:

```scheme
(import (scm archive))

(tar-create "backup.tar.gz" '("src" "docs"))
(tar-list "backup.tar.gz")                      ;; => list of entry names
(tar-extract "backup.tar.gz" '(work-dir . "/tmp/restore"))
```

Compress and decompress a single file:

```scheme
(gzip "big.log")        ;; => big.log.gz
(gunzip "big.log.gz")   ;; => big.log
```

`bzip2` / `bunzip2` and `xz` / `unxz` work the same way for those formats.

## tar without the tar program

With the option `'pure`, or when no `tar` program is installed (Windows,
small containers), the tar procedures work in Scheme: ustar, pax and GNU
archives are read, including long names, symbolic and hard links;
permissions and times are kept. Extraction refuses entries that would land
outside the target directory (`..`, paths through a link of the archive);
a leading `/` is dropped, as `tar` does.

`tar-write` and `tar-read` do the same in memory. Entries are alists with
`name`, `type` (`file`, `directory`, `symlink`, `hardlink`), `data`, `mode`,
`mtime` and `link`:

```scheme
(define bv (tar-write '(((name . "notes/hello.txt") (data . "hi")))
                      '((gzip . #t))))
(map (lambda (e) (cdr (assq 'name e))) (tar-read bv))   ;; => ("notes/hello.txt")
```
