## Overview

`(scm webapp package)` packages a dabscm web application as a `.deb` for Debian
and Ubuntu or as an `.rpm` for RHEL and AlmaLinux: the application and its
runtime (`scm.jar`, or programs compiled with dabscm native) in `/opt`, the
configuration in `/etc`, the data in `/var/lib`, a system user and the systemd
units. Until 3.3.0 it was called `(scm deb webapp)`.

## Common uses

The application's `build-package.scm`:

```scheme
(import (scheme base) (scheme process-context) (scm webapp package))

(webapp-package-main
 '((pkg . "myapp")
   (summary . "My application")
   (description "What it is for.")
   (services "myapp.service")
   (timers "myapp-health.timer")
   (depends "postgresql-client")
   (rpm-depends "postgresql"))
 (cdr (command-line)))
```

```sh
scm build-package.scm                  # a .deb
scm build-package.scm --rpm --native   # an .rpm, compiled
```
