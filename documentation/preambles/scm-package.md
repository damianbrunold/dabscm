## Overview

`(scm package)` installs, updates and removes packages: pure Scheme libraries
that are not part of dabscm. The command line runs it:

```sh
scm install geo                 # the newest version, with what it needs
scm install geo@1.2.0           # this version
scm install "(geo shapes)"      # the package that has this library
scm update                      # everything, within the same major version
scm remove geo
scm pkg list                    # also: search, info, outdated, verify, repo
scm install --help
```

An installed library is imported like any other, by Java, C# and native dabscm
and by `scmc`. Libraries are looked up in this order: built in, on
`(module-search-path)`, installed. So a package can never take the place of a
built-in library.

## Security

- The index of a repository is signed; dabscm has the public keys of the
  default repository, and `scm pkg repo add` asks for the key of another one.
  The index has the SHA-256 of every archive. A changed index or archive, an
  index older than one seen before, and archives with unexpected files are
  refused, and the installation stays as it was.
- Installing runs no code of a package. But **a program that imports a package
  runs it with all your rights**: Scheme libraries are not in a sandbox. Install
  only what you trust.

## A project's own packages

`--dir` installs into a directory of the project instead of the user's:

```sh
scm install --dir vendor geo
scm install --dir vendor        # after a checkout: exactly what the lock file says
```

Put `vendor/packages.lock` under version control, and let the program find the
libraries (this is also how to deploy it):

```scheme
(import (scheme base) (scm module))
(module-search-path! (cons "vendor/lib" (module-search-path)))
```

## Making packages

A package is a directory with a description, `package.scm`, the libraries in
`lib`, and if wanted `README.md`, `LICENSE`, `docs/` and `examples/`:

```scheme
(package (name "geo")
         (version "1.0.0")                ; major.minor.patch
         (description "Shapes and distances")
         (license "MIT")
         (dabscm "2.64.0")                ; the oldest dabscm it works with
         (depends ("vectors" "1.2.0"))    ; at least this, same major version
         (libraries (geo) (geo shapes)))  ; lib/geo.sld, lib/geo-shapes.sld
```

Other files go below `lib/geo/`, for example for `include`. An installation has
`README.md`, `LICENSE`, `docs/` and `examples/` there, too. A repository is a
directory of static files that any web server can serve:

```sh
scm pkg keygen                                       # once
scm pkg build geo --out dist                         # dist/geo-1.0.0.slz
scm pkg publish dist/geo-1.0.0.slz --to site         # copies it, signs the index
scm pkg refresh site                                 # within 180 days
```

The private key is encrypted with a passphrase and never belongs on the web
server. Only the repository `dabscm` may have libraries named `(scm ...)`,
`(srfi ...)` or `(scheme ...)`.

## Files and settings

- Installed packages: `(package-root)`, on Linux `~/.local/share/dabscm/packages`.
- `SCM_PACKAGE_PATH`: more directories with libraries, searched before it.
- Other repositories: `dabscm/packages.toml` in the user's configuration folder.
- `SCM_PACKAGE_URL`: a mirror of the default repository, or a directory with a
  copy of it; its index must have the same signature.
