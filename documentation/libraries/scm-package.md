# `(scm package)`

Installing and publishing packages: scm install, scm pkg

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


## Exports

### `build-package`

```
Syntax: (build-package dir out-dir)
Library: (scm package)
Description: Makes the archive <name>-<version>.slz in out-dir of the
  package in the directory dir and returns its path. dir has package.scm
  (the description), lib (the .sld files, and a directory with the package's
  name for other files) and if wanted README.md, LICENSE, docs and examples;
  these four are installed in lib/<name> with the other files. Raises an error
  if a library is missing, is built into dabscm, uses %primitive, or imports
  a library that is neither built in nor in the package or its
  dependencies (found in the directories next to dir, or installed).
Example:
  (build-package "packages/geo" "dist") => "dist/geo-1.0.0.slz"
```

### `generate-signing-key`

```
Syntax: (generate-signing-key file passphrase)
Library: (scm package)
Description: Makes a key pair for signing a package repository, writes it
  to file, the private key encrypted with passphrase, and returns the
  public key in base64. Raises an error if file exists.
Example:
  (generate-signing-key "signing-key" "correct horse battery")
```

### `install-command`

```
Syntax: (install-command args)
Library: (scm package)
Description: Runs `scm install` with the list of argument strings args and
  returns the exit code. See `scm install --help`.
Example:
  (install-command '("geo")) => 0
```

### `install-packages`

```
Syntax: (install-packages root specs [option ...])
Library: (scm package)
Description: Installs packages, with those they depend on, into the
  directory root. specs is a list of strings: "name" (the newest version,
  unless it is installed), "name@1.2.3" or a library, "(geo shapes)".
  Options are pairs: (repo . name) takes the packages from one repository,
  (dry-run . #t) changes nothing. Returns the list of changes, each
  (action package [old-version]) with action install, update, downgrade or
  remove. If it raises an error, nothing has changed.
Example:
  (install-packages (package-root) '("geo"))
```

### `installed-packages`

```
Syntax: (installed-packages root)
Library: (scm package)
Description: The packages installed in the directory root (such as
  (package-root)), a list to use with package-field.
Example:
  (map (lambda (p) (package-field p 'name)) (installed-packages (package-root)))
```

### `make-repository`

```
Syntax: (make-repository name url keys)
Library: (scm package)
Description: A package repository. url is an https URL or the path of a
  local directory (http only for this computer); keys is the list of public
  keys, in base64 as `scm pkg keygen` prints them, one of which must have
  signed the repository's index.
Example:
  (make-repository "mine" "/srv/scm-packages" (list public-key))
```

### `package-field`

```
Syntax: (package-field package key [default])
Library: (scm package)
Description: The value of the field key (a symbol such as name, version,
  description, size, sha256, repository) of a package, or default (#f).
Example:
  (package-field '(package (name "geo") (version "1.0.0")) 'version)
    => "1.0.0"
```

### `package-field-list`

```
Syntax: (package-field-list package key)
Library: (scm package)
Description: All values of a field of a package that has several, such as
  libraries or depends; the empty list if it has none.
Example:
  (package-field-list '(package (libraries (geo) (geo shapes))) 'libraries)
    => ((geo) (geo shapes))
```

### `package-repositories`

```
Syntax: (package-repositories [repositories thunk])
Library: (scm package)
Description: Without arguments, the list of repositories packages come from:
  the default one and those `scm pkg repo add` added. With arguments, calls
  thunk with the list repositories in their place.
Example:
  (package-repositories (list my-repository)
    (lambda () (install-packages "vendor" '("geo"))))
```

### `pkg-command`

```
Syntax: (pkg-command args)
Library: (scm package)
Description: Runs `scm pkg` with the list of argument strings args and
  returns the exit code. See `scm pkg --help`.
Example:
  (pkg-command '("list")) => 0
```

### `publish-package`

```
Syntax: (publish-package archive repo-dir key-file passphrase [key ...])
Library: (scm package)
Description: Adds a package archive (from build-package) to the repository
  in the local directory repo-dir, which is made if there is none, and signs
  its index with the key in key-file. Raises an error if this version is
  published already, with other content, or if a package it depends on is
  not in the repository. More public keys may be given that the present
  index can be signed with. Returns the package.
Example:
  (publish-package "dist/geo-1.0.0.slz" "site" "signing-key" passphrase)
```

### `read-repository`

```
Syntax: (read-repository repository [min-serial])
Library: (scm package)
Description: Fetches the index of a repository (see make-repository),
  verifies its signature and returns its packages, all versions. Raises an
  error if no key of the repository signed it, or if it is older than
  min-serial, the serial number of an index seen before. Warns if the index
  has expired, which hides new versions but does not make it wrong.
Example:
  (length (read-repository (car (package-repositories)))) => 12
```

### `refresh-repository`

```
Syntax: (refresh-repository repo-dir key-file passphrase [key ...])
Library: (scm package)
Description: Signs the index of the repository in the local directory
  repo-dir again, with a new date: an index expires after 180 days. With
  another key than before, give the old public key as well. Returns the
  index's new serial number.
Example:
  (refresh-repository "site" "signing-key" passphrase) => 13
```

### `remove-command`

```
Syntax: (remove-command args)
Library: (scm package)
Description: Runs `scm remove` with the list of argument strings args and
  returns the exit code. See `scm install --help`.
Example:
  (remove-command '("geo")) => 0
```

### `remove-packages`

```
Syntax: (remove-packages root names [option ...])
Library: (scm package)
Description: Removes the named packages installed in root, and the packages
  that were installed only because these needed them. Raises an error if
  another package needs one of them. Options and result as for
  install-packages.
Example:
  (remove-packages (package-root) '("geo"))
```

### `restore-packages`

```
Syntax: (restore-packages root [option ...])
Library: (scm package)
Description: Installs into root exactly what its lock file packages.lock
  says, fetching the archives that are not there, and returns the packages.
  Use it after checking out a project that has the lock file under version
  control.
Example:
  (restore-packages "vendor")
```

### `signing-key-public`

```
Syntax: (signing-key-public file)
Library: (scm package)
Description: The public key, in base64, of a key file that
  generate-signing-key wrote.
Example:
  (signing-key-public "signing-key")
```

### `update-command`

```
Syntax: (update-command args)
Library: (scm package)
Description: Runs `scm update` with the list of argument strings args and
  returns the exit code. See `scm install --help`.
Example:
  (update-command '()) => 0
```

### `update-packages`

```
Syntax: (update-packages root names [option ...])
Library: (scm package)
Description: Updates the named packages (all, for the empty list) installed
  in root to the newest version with the same major version, from the
  repository they came from, with what they depend on. Options and result
  as for install-packages.
Example:
  (update-packages (package-root) '())
```

### `verify-packages`

```
Syntax: (verify-packages root)
Library: (scm package)
Description: Compares the installed libraries in root with the archives
  they came from, and the archives with the lock file. Returns a list of
  strings, the problems found; empty if everything is as installed.
Example:
  (verify-packages (package-root)) => ()
```

### `withdraw-package`

```
Syntax: (withdraw-package name version repo-dir key-file passphrase)
Library: (scm package)
Description: Marks a published version as withdrawn: it is no longer
  chosen by install and update, but lock files that have it still work.
  Returns the index's new serial number.
Example:
  (withdraw-package "geo" "1.0.0" "site" "signing-key" passphrase)
```

