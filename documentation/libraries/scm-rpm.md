# `(scm rpm)`

RPM packages in pure Scheme — .rpm and cpio writers

## Overview

`(scm rpm)` writes `.rpm` packages, as RHEL, AlmaLinux and Fedora install them,
in pure Scheme: no `rpmbuild` is needed, so packages can be built on any
machine, and the same input gives the same bytes. The files are the entries
`(name mode content)` of `(scm deb)`; the description is an association list.

The packages are not signed. They carry SHA-256 digests, which `rpm -K` checks;
`rpmsign` can sign a finished file. Tested with AlmaLinux 9 and 10.

## Common uses

```scheme
(import (scheme base) (scheme file) (scm rpm))

(define info
  '((name . "hello") (version . "1.2") (arch . "all")
    (summary . "Says hello") (license . "MIT")
    (requires "bash >= 4")))

(call-with-port (open-binary-output-file (rpm-file-name info)) ; hello-1.2-1.noarch.rpm
  (lambda (port)
    (write-bytevector
     (rpm-bytevector info
                     (list (list "usr/bin/hello" #o755
                                 (string->utf8 "#!/bin/sh\necho hello\n")))
                     1735689600)
     port)))
```


## Exports

### `cpio-bytevector`

```
Syntax: (cpio-bytevector entries mtime)
Library: (scm rpm)
Description: An uncompressed cpio archive (format newc, the payload of an
  .rpm) of entries (name mode content) as a bytevector: names get a "./"
  prefix, owner root, every entry with mtime (seconds since the epoch).
  Entries are written in the given order.
Example:
  (bytevector-length (cpio-bytevector (list (list "a.txt" #o644 (string->utf8 "hi"))) 0))
  => 248
```

### `rpm-arch`

```
Syntax: (rpm-arch arch)
Library: (scm rpm)
Description: The RPM name of a Debian architecture (all, amd64, arm64,
  i386, armhf, riscv64); other names are returned unchanged.
Example:
  (rpm-arch "amd64") => "x86_64"
  (rpm-arch "all") => "noarch"
```

### `rpm-bytevector`

```
Syntax: (rpm-bytevector info entries mtime)
Library: (scm rpm)
Description: A complete binary .rpm package as a bytevector. entries are
  the files, (name mode content) as for deb-bytevector; missing parent
  directories are added, except those of the system such as usr/bin/, which
  belong to other packages. mtime (seconds since the epoch) is the time of
  all entries and the build time. info is an alist:
    (name . "hello") (version . "1.2") (arch . "amd64")   Debian or RPM name
    (summary . "...") (license . "MIT")
  optional:
    (release . "1") (description . "text") (url . "...") (packager . "...")
    (requires "curl" "glibc >= 2.31" "(a or b)" ...)
    (requires-pre "shadow-utils" ...)  needed when the pre script runs
    (recommends ...) (suggests ...) (conflicts ...) (provides ...)
    (obsoletes ...)
    (config-files "etc/hello.conf" ...)  entries whose changes are kept
    (pre . script) (post . script) (preun . script) (postun . script)
    (posttrans . script)              text of /bin/sh scripts
  Scripts get the number of installed versions as $1: post 1 on the first
  install and 2 on an upgrade, preun and postun 0 on removal and 1 on an
  upgrade. On an upgrade the new version's pre and post run before the old
  one's preun and postun; posttrans runs last. Write the result with
  write-bytevector to a file named by rpm-file-name.
Example:
  (rpm-bytevector '((name . "hello") (version . "1.2") (arch . "all")
                    (summary . "Says hello") (license . "MIT"))
                  (list (list "usr/bin/hello" #o755 script-bytes))
                  1700000000)
```

### `rpm-file-name`

```
Syntax: (rpm-file-name info)
Library: (scm rpm)
Description: The usual file name <name>-<version>-<release>.<arch>.rpm of
  the package described by info (see rpm-bytevector).
Example:
  (rpm-file-name '((name . "hello") (version . "1.2") (arch . "amd64")))
  => "hello-1.2-1.x86_64.rpm"
```

