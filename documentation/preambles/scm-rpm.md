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
