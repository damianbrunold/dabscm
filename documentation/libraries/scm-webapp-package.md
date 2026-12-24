# `(scm webapp package)`

Debian and RPM packages of a dabscm web application (systemd, /opt + /etc + /var/lib)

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


## Exports

### `package-webapp`

```
Syntax: (package-webapp spec [option ...])
Library: (scm webapp package)
Description: Builds <out>/<pkg>_<version>_all.deb or, with the option
  (formats rpm), <out>/<pkg>-<version>-1.noarch.rpm for the web application
  described by spec and returns the list of the paths. spec is an alist:
    (pkg . "myapp")              package, system user and unit prefix
    (summary . "...")            one-line description
    (description "line" ...)     long description
    (services "myapp.service")   started after install when configured
    (timers "myapp-health.timer" ...)
  optional:
    (app-dir . ".")              the app (a git checkout)
    (trees "src" "static")       directories copied to /opt/<pkg>/app
    (bin-exclude "dev-server.scm") bin/ scripts left out
    (data-subdirs "files")       created under /var/lib/<pkg>
    (config-settings ("name" . "value") ...)  see webapp-default-config
    (setup-hints "line" ...)     printed while the config is unfinished
    (depends "postgresql-client")  extra Depends
    (recommends "postgresql")    Recommends
    (rpm-depends "postgresql")   Requires of an RPM package; must be there
                                 (perhaps empty) if there are depends
    (rpm-recommends "postgresql-server")  the same for recommends
    (license . "MIT")          License of an RPM package (default: a
                                 pointer to the copyright file)
    (default-port . 8080)        health probe port if the config has none
    (copyright-notes "line" ...) appended to the copyright file (bundled
                                 third-party material, attributions)
    (maintainer . "Name <mail>")
    (native-include "src")      library directories for scmc (native)
  If the app has a lock file vendor/packages.lock (written by `scm install
  --dir vendor <package> ...`), the packages it lists are included.
  Options, each a pair: (formats deb rpm), the packages to build (default
  deb), (out . dir) (default "dist" in app-dir),
  (jar . path) (default ../dabscm/scm-java/scm.jar next to app-dir),
  (allow-dirty . #t) to package uncommitted changes. (native . #t) builds
  a native package instead: every bin/ program compiled by dabscm native's
  scmc, no scm.jar, no Java dependency, the architecture of the
  executables; (scmc . path) is the scmc to run (default: scm with
  scm-native/scmc.scm of the dabscm checkout), (dabscm . dir) that
  checkout (default ../dabscm next to app-dir), (target . triple) the
  target (default x86_64-linux-gnu.2.31, glibc: the package depends on
  glibc 2.31 or later; aarch64-linux-musl and other musl targets are
  static). The version comes from
  the last commit (webapp-package-version), so the same commit gives the same
  bytes.
Example:
  (package-webapp
    '((pkg . "myapp") (summary . "My app") (description "My app.")
      (services "myapp.service") (timers "myapp-health.timer"))
    '(out . "dist"))
```

### `webapp-default-config`

```
Syntax: (webapp-default-config example-text pkg settings)
Library: (scm webapp package)
Description: The config a package installs as /etc/<pkg>/config.scm:
  example-text (the app's config.example.scm) with a header comment and
  every (define name value) listed in settings, an alist of
  (name . value-source), replaced by (define name value-source). Each
  name must have a single-line define in the example; an error otherwise,
  so a renamed setting cannot silently keep its development value.
Example:
  (webapp-default-config text "myapp"
    '(("files-dir" . "\"/var/lib/myapp/files\"")
      ("secure-cookies?" . "#t")))
```

### `webapp-package-main`

```
Syntax: (webapp-package-main spec args)
Library: (scm webapp package)
Description: Command-line front end for package-webapp, for an app's
  build-package.scm: args (usually (cdr (command-line))) may hold
  --deb (the default) and --rpm, the packages to build, --java (the
  default) or --native, the runtime (the last one wins), --out <dir>,
  --jar <scm.jar>, --dabscm <checkout> (uses its scm-java/scm.jar, or for
  a native package its scm-native/scmc.scm), --allow-dirty, and for a
  native package (compiled with dabscm native) --scmc <scmc> (implies
  --native) and --target <triple> (implies --native). Prints the paths of
  the packages and returns them as a list; prints the error and exits with
  status 1 on failure.
Example:
  ;; build-package.scm
  (import (scheme base) (scheme process-context) (scm webapp package))
  (webapp-package-main '((pkg . "myapp") ...) (cdr (command-line)))
```

### `webapp-package-version`

```
Syntax: (webapp-package-version epoch hash dirty?)
Library: (scm webapp package)
Description: The package version for a build of commit hash made at epoch
  (seconds, UTC): YYYY.MM.DD.HHMMSS+g<hash>, with a ".dirty" suffix for
  uncommitted changes. Versions of later commits sort higher.
Example:
  (webapp-package-version 1792241802 "1056360d" #f) => "2026.10.17.125642+g1056360d"
```

