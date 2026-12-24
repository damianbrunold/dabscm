---
title: "Packages: scm install, and making your own"
part: libraries
order: 1046
libraries: (scm package) (scm module)
summary: Installing, updating and removing packages of Scheme libraries; packages of a project with a lock file; building a package, signing and publishing it in a repository of your own; what the signatures protect against and what they do not.
---
# Packages

Libraries that are not part of dabscm come in packages. A package has pure
Scheme libraries only, so it works with every dabscm: Java, C# and native.

## Installing

```sh
scm pkg search shapefile        # what is there
scm install geo                 # install it, with the packages it needs
scm install "(scm geo)"         # or by the library a program wants to import
scm pkg list
scm update                      # newer versions of everything installed
scm remove geo
```

After that, `(import (scm geo))` works in every program. `scm update` stays
within the major version (1.4.0 to 1.9.2, not to 2.0.0), since a new major
version may break programs; `scm pkg outdated` shows both, and
`scm install geo@2.0.0` takes the step.

**Install only packages you trust.** A program that imports a package runs it
with all your rights. Signatures make sure you get what the repository's owner
published; they say nothing about whether it is harmless.

## Packages to install

These were part of dabscm before 3.0.0:

| package | libraries |
|---|---|
| [`data`](https://scm-packages.dabr.ch/docs/package-data.html) | `(scm data)` and 12 more: data frames, statistics, tests, clustering, charts, reports, R translation |
| [`geo`](https://scm-packages.dabr.ch/docs/package-geo.html) | `(scm geo)`, `(scm geo shapefile)`, `(scm geo topology)`, `(scm geo topojson)` |
| [`font-inter`](https://scm-packages.dabr.ch/docs/package-font-inter.html) | `(scm fonts inter)` |
| [`font-roboto-slab`](https://scm-packages.dabr.ch/docs/package-font-roboto-slab.html) | `(scm fonts roboto-slab)` |

`scm pkg search ""` lists all packages, `scm pkg info data` shows one.

## Documentation of packages

The documentation of a package is not part of dabscm's, since it changes with the
package. It is in two places:

- **On the web**: <https://scm-packages.dabr.ch/> lists the packages, each with a
  page of its own, its tutorials and the reference of its libraries.
- **Installed**: the folder `lib/<package>` of `(package-root)`, on Linux
  `~/.local/share/dabscm/packages/lib/<package>`, has the `README.md` and, if the
  package has them, the tutorials in `docs/` and programs in `examples/`.

Procedures have docstrings as in dabscm: after `(import (scm geo))`, the REPL shows
one with `(doc name)`.

## The packages of a project

A project that others build, or that runs on a server, should not depend on what
a user has installed. `--dir` installs into the project:

```sh
scm install --dir vendor geo
```

`vendor/packages.lock` has the exact versions and SHA-256 sums. Put it under
version control and leave `vendor/lib` and `vendor/archives` out;
`scm install --dir vendor` then restores the same files everywhere. The program
adds the directory to its search path, before it imports from it:

```scheme no-test
(import (scheme base) (scm module))
(module-search-path! (cons "vendor/lib" (module-search-path)))
(import (scm geo))
```

The Debian package of a [web application](scm-deb.md#packaging-a-web-application)
includes the packages of `vendor/packages.lock` by itself.

## Without internet access

Only fetching packages needs a repository; programs that use installed packages
never do. A repository is a directory of static files, so a copy of it on a USB
stick or a network share works as well. `SCM_PACKAGE_URL` names the copy, a
directory or an `https` URL:

```sh
export SCM_PACKAGE_URL=/media/usb/scm-packages
scm install geo
```

The copy has the file `index` and the folder `packages` of the repository. It
need not be trusted: the index must have the signature of the repository's owner,
and the archives the SHA-256 sums in the index. A copy older than an index `scm`
has already seen is refused, and one whose index has expired gives a warning.

Without any repository:

- **A project**: `vendor/archives` has the packages themselves. With this folder
  next to `vendor/packages.lock`, `scm install --dir vendor` fetches nothing. Copy
  it along, or put it under version control too.
- **A user**: copy the folder `(package-root)`, on Linux
  `~/.local/share/dabscm/packages`, to the other computer. `scm pkg verify` checks
  that it arrived intact.
- **A server**: the Debian package of a web application has its packages in it.

## Making a package

The rest of this tutorial makes a package and a repository in a temporary
directory, with the procedures behind the commands.

```scheme
(import (scheme base) (scheme file) (scheme write)
        (except (scm fs) file-exists? delete-file)
        (scm module) (scm package))

(define dir (mktempdir))
(define (in . names) (apply join-path dir names))

(define (write-to file datum)
  (make-directory (directory-name file))
  (call-with-output-file file (lambda (port) (write datum port))))
```

A package is a directory with a description, `package.scm`, and its libraries in
`lib`, each in the file the module system expects: `(tut greeting)` is
`tut-greeting.sld`. If there are a `README.md`, a `LICENSE` and the directories
`docs` and `examples`, they go into the package as well.

```scheme
(write-to (in "greeting" "package.scm")
          '(package (name "greeting")
                    (version "1.0.0")
                    (description "Greets people")
                    (license "MIT")
                    (libraries (tut greeting))))

(write-to (in "greeting" "lib" "tut-greeting.sld")
          '(define-library (tut greeting)
             (import (scheme base))
             (export greet)
             (begin (define (greet who) (string-append "Hello, " who "!")))))
```

`scm pkg build` checks it and makes one archive of it. It refuses libraries that
are built into dabscm, that use `%primitive`, or that import something the
package does not declare.

```scheme
(define archive (build-package (in "greeting") (in "dist")))
(base-name archive) ;; => "greeting-1.0.0.slz"
```

## Publishing it

A repository is a directory of static files, for any web server, with a signed
index. Its owner makes a key once (`scm pkg keygen`). The private key stays with
the owner, encrypted with a passphrase; whoever breaks into the web server cannot
sign a changed index.

```scheme
(define key-file (in "signing-key"))
(define public-key (generate-signing-key key-file "a long passphrase"))

(define published
  (publish-package archive (in "site") key-file "a long passphrase"))
(package-field published 'version) ;; => "1.0.0"

;; a published version never changes
(publish-package archive (in "site") key-file "a long passphrase") ;; => error
```

On the command line these are `scm pkg publish dist/greeting-1.0.0.slz --to site`,
and `scm pkg refresh site` at least every 180 days: after that the index counts as
expired, and `scm` warns that newer packages may be hidden from it.

## Using the repository

Users add it with its public key, which they should get from you, not from the
server: `scm pkg repo add mine https://example.com/packages --key ...`

```scheme
(define mine (make-repository "mine" (in "site") (list public-key)))

(define (names packages)
  (map (lambda (p) (package-field p 'name)) packages))

(names (read-repository mine)) ;; => ("greeting")

(define changes
  (package-repositories (list mine)
    (lambda () (install-packages (in "vendor") '("greeting")))))
(map car changes) ;; => (install)
(names (installed-packages (in "vendor"))) ;; => ("greeting")
(verify-packages (in "vendor")) ;; => ()
```

With another key the index is refused:

```scheme
(define other-key (generate-signing-key (in "other-key") "x"))
(read-repository (make-repository "mine" (in "site") (list other-key))) ;; => error
```

```scheme
(delete-directory dir)
```

## See also

- [Developer tools](scm-tooling.md): `scm lint` finds the libraries of installed
  packages.
- [Libraries](basics-10-libraries.md): how a library is found.
