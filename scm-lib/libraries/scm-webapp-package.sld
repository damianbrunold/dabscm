;; (scm webapp package) — a Debian or RPM package for a dabscm web application,
;; in pure Scheme (see (scm deb) and (scm rpm)):
;; `apt install ./<pkg>_<version>_all.deb`, or on RHEL and AlmaLinux
;; `dnf install ./<pkg>-<version>-1.noarch.rpm`, installs the app, the
;; runtime it was built with, its systemd units, a config in /etc and a
;; system user. The app follows the usual dabscm webapp layout:
;;
;;   bin/server.scm [config]     starts the app
;;   bin/gen-secret.scm          optional: prints a fresh base64 secret
;;   src/ static/ migrations/    code and assets (the spec's trees)
;;   config.example.scm          (define name value) settings
;;   deploy/systemd/*.service|*.timer   units for the installed layout
;;   deploy/debian/README.Debian        admin notes
;;   deploy/rpm/README.rpm              optional: what differs on RHEL (only in
;;                                      the RPM package)
;;   deploy/*.example                   optional proxy examples (e.g.
;;                                      nginx.conf.example), to the docs
;;   LICENSE                            becomes the copyright file
;;
;; Installed layout for package P:
;;   /opt/P/app/...          bin/, the trees, a config.scm stub loading
;;                           /etc/P/config.scm
;;   /opt/P/bin/scm          java $JAVA_OPTS -jar /opt/P/lib/scm.jar
;;   /opt/P/bin/healthcheck  GET /healthz on the configured host/port, two
;;                           strikes, then restarts the unit given as argument
;;   /opt/P/lib/scm.jar, /opt/P/VERSION
;;   /usr/bin/P-admin        runs app/bin/<script>.scm
;;   /usr/lib/systemd/system the units
;;   /usr/share/P/config.default.scm   copied to /etc/P/config.scm on the
;;                           first install (gen-secret.scm output replaces
;;                           REPLACE_WITH_BASE64_SECRET)
;;   /usr/share/doc/P/       README.Debian, README.rpm, copyright, proxy
;;                           examples
;;   /var/lib/P              data, owned by the system user P
;; The services start once no setting in /etc/P/config.scm still holds
;; "change-me" or a REPLACE_WITH_... placeholder.
;;
;; Packages of Scheme libraries (scm install) that the app needs: those in the
;; lock file vendor/packages.lock, which `scm install --dir vendor <name> ...`
;; writes. The build restores exactly these versions (their archives are
;; checked against the lock file) and installs them as /opt/P/app/vendor/lib;
;; /opt/P/bin/scm sets SCM_PACKAGE_PATH to it. A native package has them
;; compiled in. Their licences are added to the copyright file.
;;
;; Native packages (the native option, or --native): dabscm native's scmc
;; compiles each bin/<name>.scm into /opt/P/app/bin/<name> (stripped, with
;; the app's src/ as library directory); there is no scm.jar and no Java,
;; and /opt/P/bin/scm runs the native program for bin/<name>.scm, so the
;; app's units and P-admin work unchanged. The architecture comes from the
;; executables: <pkg>_<version>_amd64.deb or <pkg>-<version>-1.x86_64.rpm
;; (arm64 with --target aarch64-linux-musl). By default they are built for glibc 2.31
;; (x86_64-linux-gnu.2.31: Debian 11, Ubuntu 20.04, RHEL 9 and later) and
;; the package depends on that glibc: a long-running server fragments
;; memory less with glibc's allocator than with musl's (static).
;;
;; The formats differ in the scripts and dependencies. Package names are not
;; the same everywhere (postgresql-client is postgresql on RHEL), so the spec
;; names those of RPM packages separately. On an upgrade, rpm runs the new
;; package's pre and post before the old one's preun and postun; the services
;; therefore stop in pre and start in posttrans. rpm has no purge: removing
;; the package keeps /etc/P and /var/lib/P.

(define-library (scm webapp package)
  (export package-webapp
          webapp-default-config
          webapp-package-main
          webapp-package-version)
  (import (scheme base)
          (scheme char)
          (scheme file)
          (scheme process-context)
          (scheme time)
          (scheme write)
          (srfi 1)
          (srfi 13)
          (srfi 95)
          (scm crypto)
          (scm datetime)
          (scm deb)
          (scm fs)
          (scm package)
          (scm rpm)
          (scm string)
          (scm system))
  (begin

    ;; --- spec ---------------------------------------------------------------

    (define (spec-opt spec key default)
      (let ((e (assq key spec))) (if e (cdr e) default)))

    (define (spec-ref spec key)
      (let ((e (assq key spec)))
        (unless e (error "webapp package spec: missing key" key))
        (cdr e)))

    ;; --- small helpers ------------------------------------------------------

    (define (read-bytes path)
      (call-with-port (open-binary-input-file path)
        (lambda (in)
          (let ((out (open-output-bytevector)))
            (let loop ()
              (let ((chunk (read-bytevector 65536 in)))
                (unless (eof-object? chunk)
                  (write-bytevector chunk out)
                  (loop))))
            (get-output-bytevector out)))))

    (define (read-text path) (utf8->string (read-bytes path)))

    ;; Shell scripts and units must be LF-only even from a CRLF checkout.
    (define (lf-only s)
      (list->string (remove (lambda (c) (char=? c #\return))
                            (string->list s))))

    (define (substitute text pairs)
      (fold (lambda (kv acc) (string-replace-all acc (car kv) (cdr kv)))
            text
            pairs))

    (define (skip-name? name)
      (or (string-suffix? "~" name)
          (string-prefix? ".#" name)
          (string=? name "__pycache__")
          (string-suffix? ".swp" name)))

    ;; Files under dir as sorted "/"-joined relative paths.
    (define (tree-files dir)
      (if (directory-exists? dir) (tree-files-in dir) '()))
    (define (tree-files-in dir)
      (sort-strings (let walk ((rel ""))
                      (let ((os (if (string=? rel "")
                                    dir
                                    (join-path dir rel)))
                            (join (lambda (n)
                                    (if (string=? rel "")
                                        n
                                        (string-append rel "/" n)))))
                        (append (filter-map
                                 (lambda (f)
                                   (and (not (skip-name? f)) (join f)))
                                 (directory-files os))
                                (append-map
                                 (lambda (d)
                                   (if (skip-name? d) '() (walk (join d))))
                                 (directory-directories os)))))))

    ;; The names of the files in dir, none if there is no such directory
    (define (files-in dir)
      (if (directory-exists? dir) (directory-files dir) '()))

    (define (sort-strings l) (sort l string<?))

    (define (git dir . args)
      (let ((r (run-program/capture (cons "git" args) `((work-dir ,dir)))))
        (unless (and (pair? r) (eqv? (car r) 0)) (error "git failed" args))
        (string-trim-both (cadr r))))

    ;; --- version ------------------------------------------------------------

    (define (webapp-package-version epoch hash dirty?)
      "Syntax: (webapp-package-version epoch hash dirty?)
Library: (scm webapp package)
Description: The package version for a build of commit hash made at epoch
  (seconds, UTC): YYYY.MM.DD.HHMMSS+g<hash>, with a \".dirty\" suffix for
  uncommitted changes. Versions of later commits sort higher.
Example:
  (webapp-package-version 1792241802 \"1056360d\" #f) => \"2026.10.17.125642+g1056360d\""
      (let* ((iso (format-iso8601 epoch)) ; YYYY-MM-DDTHH:MM:SSZ
             (stamp (string-append (substring iso 0 4)
                                   "."
                                   (substring iso 5 7)
                                   "."
                                   (substring iso 8 10)
                                   "."
                                   (substring iso 11 13)
                                   (substring iso 14 16)
                                   (substring iso 17 19))))
        (string-append stamp "+g" hash (if dirty? ".dirty" ""))))

    ;; --- config -------------------------------------------------------------

    ;; The line holding the single-line form (define name ...), or #f.
    (define (define-line? line name)
      (let ((t (string-trim line)))
        (and (string-prefix? (string-append "(define " name) t)
             (let
                 ((rest (substring t
                                   (+ 8 (string-length name))
                                   (string-length t))))
               (and (> (string-length rest) 0)
                    (char-whitespace? (string-ref rest 0)))))))

    (define (balanced? s)
      (let loop ((cs (string->list s))
                 (depth 0)
                 (in-string? #f))
        (cond ((null? cs) (= depth 0))
              (in-string? (cond ((char=? (car cs) #\\)
                                 (loop (if (pair? (cdr cs)) (cddr cs) '())
                                       depth
                                       #t))
                                ((char=? (car cs) #\")
                                 (loop (cdr cs) depth #f))
                                (else (loop (cdr cs) depth #t))))
              ((char=? (car cs) #\;) (= depth 0))
              ((char=? (car cs) #\") (loop (cdr cs) depth #t))
              ((char=? (car cs) #\() (loop (cdr cs) (+ depth 1) #f))
              ((char=? (car cs) #\)) (loop (cdr cs) (- depth 1) #f))
              (else (loop (cdr cs) depth #f)))))

    (define (webapp-default-config example pkg settings)
      "Syntax: (webapp-default-config example-text pkg settings)
Library: (scm webapp package)
Description: The config a package installs as /etc/<pkg>/config.scm:
  example-text (the app's config.example.scm) with a header comment and
  every (define name value) listed in settings, an alist of
  (name . value-source), replaced by (define name value-source). Each
  name must have a single-line define in the example; an error otherwise,
  so a renamed setting cannot silently keep its development value.
Example:
  (webapp-default-config text \"myapp\"
    '((\"files-dir\" . \"\\\"/var/lib/myapp/files\\\"\")
      (\"secure-cookies?\" . \"#t\")))"
      (let* ((lines (string-split example "\n"))
             (out (fold (lambda (setting lines)
                          (let ((name (car setting))
                                (value (cdr setting))
                                (found #f))
                            (let ((new (map
                                        (lambda (l)
                                          (cond
                                           ((and (not found)
                                                 (define-line? l name))
                                            (unless (balanced? l)
                                              (error
                                               "config.example.scm: define spans several lines"
                                               name))
                                            (set! found #t)
                                            (string-append "(define " name " "
                                                           value ")"))
                                           (else l)))
                                        lines)))
                              (unless found
                                (error
                                 "config.example.scm: no (define ...) for setting"
                                 name))
                              new)))
                        lines
                        settings)))
        (string-append ";; Installed by the " pkg " package as /etc/" pkg
                       "/config.scm on the first\n"
                       ";; install; never overwritten afterwards. Relative paths resolve against\n"
                       ";; /opt/"
                       pkg
                       "/app. The services start once no setting holds \"change-me\"\n"
                       ";; or a REPLACE_WITH_... placeholder any more.\n\n"
                       (string-join out "\n"))))

    ;; --- templates ------------------------------------------------------------

    (define control-template
      "Package: @PKG@
Version: @VERSION@
Architecture: @ARCH@
Maintainer: @MAINTAINER@
Installed-Size: @INSTALLED_SIZE@
Depends: @RUNTIME_DEPENDS@curl, adduser@DEPENDS@
@RECOMMENDS@Suggests: nginx | apache2
Section: web
Priority: optional
Description: @SUMMARY@
@DESCRIPTION@
")

    ;; Shell code of the Debian and RPM scripts
    (define script-settings
      "PKG=@PKG@
APP=/opt/@PKG@
CONF=/etc/@PKG@/config.scm
DATA=/var/lib/@PKG@
DATA_SUBDIRS=\"@DATA_SUBDIRS@\"
SERVICES=\"@SERVICES@\"
TIMERS=\"@TIMERS@\"

have_systemd() { [ -d /run/systemd/system ]; }

# Placeholders from the example config left in a setting (comments do not
# count): the admin has not filled it in yet, so the services stay stopped.
configured() {
  [ -e \"$CONF\" ] &&
    ! grep -v '^[[:space:]]*;' \"$CONF\" | grep -q -e '\"change-me\"' -e 'REPLACE_WITH_'
}

")

    ;; the data directories, and /etc/<pkg>/config.scm on the first install
    (define setup-files-code
      "    mkdir -p \"$DATA\"
    chown \"$PKG:$PKG\" \"$DATA\"
    chmod 0750 \"$DATA\"
    for d in $DATA_SUBDIRS; do
      mkdir -p \"$DATA/$d\"
      chown \"$PKG:$PKG\" \"$DATA/$d\"
    done

    mkdir -p \"/etc/$PKG\"
    if [ ! -e \"$CONF\" ]; then
      # a failing gen-secret leaves the placeholder: the services then stay
      # stopped until the admin sets the secret
      secret=\"\"
      if [ -e \"$APP/app/bin/gen-secret.scm\" ]; then
        secret=$(\"$APP/bin/scm\" \"$APP/app/bin/gen-secret.scm\") || secret=\"\"
      fi
      if [ -n \"$secret\" ]; then
        sed \"s|REPLACE_WITH_BASE64_SECRET|$secret|\" \\
            \"/usr/share/$PKG/config.default.scm\" > \"$CONF.new\"
        note=\" (with a fresh secret)\"
      else
        cp \"/usr/share/$PKG/config.default.scm\" \"$CONF.new\"
        note=\"\"
      fi
      chown \"root:$PKG\" \"$CONF.new\"
      chmod 0640 \"$CONF.new\"
      mv \"$CONF.new\" \"$CONF\"
      echo \"$PKG: created $CONF$note.\"
    fi

")

    (define start-services-code
      "    if have_systemd; then
      systemctl daemon-reload
      systemctl enable $SERVICES $TIMERS >/dev/null 2>&1 || true
      if configured; then
        for s in $SERVICES; do
          systemctl restart \"$s\" || echo \"$PKG: could not start $s (see journalctl -u $s)\"
        done
        for t in $TIMERS; do systemctl start \"$t\" || true; done
      else
        echo \"$PKG: fill in every \\\"change-me\\\" and REPLACE_WITH_... setting in $CONF,\"
@SETUP_HINTS@        echo \"$PKG: then: systemctl start $SERVICES $TIMERS\"
      fi
    fi
")

    (define postinst-template
      (string-append "#!/bin/sh
# postinst for @PKG@ (generated by dabscm (scm deb webapp)).
set -e

" script-settings
                     "case \"$1\" in
  configure)
    if ! getent passwd \"$PKG\" >/dev/null; then
      adduser --system --group --home \"$DATA\" --no-create-home \\
              --gecos \"$PKG service\" --quiet \"$PKG\"
    fi

" setup-files-code start-services-code
                     "    ;;
esac

exit 0
"))

    (define prerm-template
      "#!/bin/sh
# prerm for @PKG@ (generated by dabscm (scm deb webapp)). Stops the
# services before their files are replaced or removed.
set -e

SERVICES=\"@SERVICES_REVERSED@\"
TIMERS=\"@TIMERS@\"

if [ -d /run/systemd/system ]; then
  case \"$1\" in
    remove|deconfigure)
      systemctl stop $TIMERS $SERVICES >/dev/null 2>&1 || true
      systemctl disable $TIMERS $SERVICES >/dev/null 2>&1 || true
      ;;
    upgrade|failed-upgrade)
      systemctl stop $TIMERS $SERVICES >/dev/null 2>&1 || true
      ;;
  esac
fi

exit 0
")

    (define postrm-template
      "#!/bin/sh
# postrm for @PKG@ (generated by dabscm (scm deb webapp)). Purge removes the
# config; the data in /var/lib/@PKG@ and the system user are kept.
set -e

case \"$1\" in
  remove|purge)
    if [ -d /run/systemd/system ]; then
      systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    ;;
esac

if [ \"$1\" = purge ]; then
  rm -rf /etc/@PKG@
  if [ -d /var/lib/@PKG@ ]; then
    echo \"@PKG@: kept /var/lib/@PKG@; delete it by hand if no longer needed.\"
  fi
fi

exit 0
")

    ;; --- RPM scripts ----------------------------------------------------------

    (define rpm-pre-template
      "# pre for @PKG@ (generated by dabscm (scm webapp package)). $1: the
# number of versions installed afterwards, 2 on an upgrade.
PKG=@PKG@

if ! getent passwd \"$PKG\" >/dev/null; then
  if getent group \"$PKG\" >/dev/null; then
    group=\"--gid $PKG\"
  else
    group=--user-group
  fi
  useradd --system $group --home-dir \"/var/lib/$PKG\" --no-create-home \\
          --shell /sbin/nologin --comment \"$PKG service\" \"$PKG\" || exit 1
fi

# stop the old version before its files are replaced
if [ \"$1\" -gt 1 ] && [ -d /run/systemd/system ]; then
  systemctl stop @TIMERS@ @SERVICES_REVERSED@ >/dev/null 2>&1 || true
fi

exit 0
")

    (define rpm-post-template
      (string-append "# post for @PKG@ (generated by dabscm (scm webapp package)).
set -e

" script-settings
                     "setup_files() {
" setup-files-code
                     "}

setup_files
exit 0
"))

    ;; after the old version's files are gone
    (define rpm-posttrans-template
      (string-append "# posttrans for @PKG@ (generated by dabscm (scm webapp package)).
" script-settings
                     "start_services() {
" start-services-code
                     "}

start_services
exit 0
"))

    (define rpm-preun-template
      "# preun for @PKG@ (generated by dabscm (scm webapp package)). $1 is 0 on
# removal; on an upgrade the new version is already in place.
if [ \"$1\" -eq 0 ] && [ -d /run/systemd/system ]; then
  systemctl stop @TIMERS@ @SERVICES_REVERSED@ >/dev/null 2>&1 || true
  systemctl disable @TIMERS@ @SERVICES_REVERSED@ >/dev/null 2>&1 || true
fi

exit 0
")

    (define rpm-postun-template
      "# postun for @PKG@ (generated by dabscm (scm webapp package)). The config,
# the data and the system user are kept.
if [ \"$1\" -eq 0 ]; then
  if [ -d /run/systemd/system ]; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  echo \"@PKG@: kept /etc/@PKG@ and /var/lib/@PKG@; delete them by hand if no longer needed.\"
fi

exit 0
")

    (define scm-template
      "#!/bin/sh
# Scheme runtime for @PKG@: the dabscm build this package was made with.
# Extra JVM options (e.g. -Xmx1g) via JAVA_OPTS, see /etc/default/@PKG@.
@PACKAGE_PATH@exec java $JAVA_OPTS -jar /opt/@PKG@/lib/scm.jar \"$@\"
")

    (define native-scm-template
      "#!/bin/sh
# Programs of @PKG@, compiled with dabscm native: scm bin/<name>.scm args...
# runs /opt/@PKG@/app/bin/<name> args..., so that the units and tools
# written for the JVM runtime work unchanged.
if [ $# -eq 0 ]; then
  echo \"usage: $0 bin/<program>.scm [args...]\" >&2
  exit 2
fi
name=$(basename \"$1\" .scm)
shift
exe=/opt/@PKG@/app/bin/$name
if [ ! -x \"$exe\" ]; then
  echo \"$0: no native program $name\" >&2
  exit 127
fi
exec \"$exe\" \"$@\"
")

    (define admin-template
      "#!/bin/sh
# @PKG@-admin <script> [args...]: run one of the app's bin/<script>.scm
# tools with the installed runtime, from /opt/@PKG@/app.
set -e
APP=/opt/@PKG@/app
if [ $# -eq 0 ]; then
  echo \"usage: @PKG@-admin <script> [args...]\"
  echo \"scripts:\"
  for f in \"$APP\"/bin/*.scm; do echo \"  $(basename \"$f\" .scm)\"; done
  exit 2
fi
script=$1
shift
[ -f /etc/default/@PKG@ ] && . /etc/default/@PKG@ && export JAVA_OPTS
cd \"$APP\"
exec /opt/@PKG@/bin/scm \"bin/$script.scm\" \"$@\"
")

    (define healthcheck-template
      "#!/bin/sh
# Health probe for @PKG@ (run by the health unit): GET /healthz on the
# port/host from /etc/@PKG@/config.scm. Two strikes: on failure wait 5s and
# probe again; only then restart the unit, so one slow request can't
# bounce the daemon.
conf=/etc/@PKG@/config.scm
unit=$1

value() {
  sed -n \"s/^[[:space:]]*(define[[:space:]][[:space:]]*$1[[:space:]][[:space:]]*\\\"\\{0,1\\}\\([^\\\" )]*\\).*/\\1/p\" \"$conf\" | head -n 1
}

port=$(value http-port)
host=$(value http-host)
case \"$host\" in ''|0.0.0.0|::) host=127.0.0.1 ;; esac
url=\"http://$host:${port:-@DEFAULT_PORT@}/healthz\"

probe() { curl -fsS --max-time 5 \"$url\" >/dev/null; }

if ! probe; then
  sleep 5
  if ! probe; then
    echo \"$unit: $url failed twice; restarting\"
    systemctl restart \"$unit\"
  fi
fi
")

    ;; --- building -------------------------------------------------------------

    ;; The copyright file: the app's LICENSE, the spec's copyright-notes
    ;; (third-party material the app ships, e.g. data and its attribution)
    ;; and the bundled dabscm runtime with its licence (from the checkout
    ;; the jar was built in, when it has one).
    (define
        (copyright-text pkg license notes dabscm-dir dabscm-version native?)
      (let ((dabscm-license (join-path dabscm-dir "LICENSE")))
        (string-append license
                       (if (pair? notes)
                           (string-append
                            "\n\nBundled third-party material:\n\n"
                            (string-join notes "\n")
                            "\n")
                           "")
                       (if native?
                           (string-append
                            "\n\nScheme runtime, compiled into the programs in /opt/"
                            pkg "/app/bin: dabscm native ")
                           (string-append "\n\nScheme runtime /opt/" pkg
                                          "/lib/scm.jar: dabscm "))
                       dabscm-version
                       (if (file-exists? dabscm-license)
                           (string-append ", under this licence:\n\n"
                                          (read-text dabscm-license))
                           ".\n"))))

    ;; --- packages -----------------------------------------------------------

    (define vendor-dir "vendor")

    ;; The packages of the app in dir: () without vendor/packages.lock,
    ;; else installs what it says into vendor/lib.
    (define (app-packages dir)
      (let ((vendor (join-path dir vendor-dir)))
        (if (file-exists? (join-path vendor "packages.lock"))
            (restore-packages vendor)
            '())))

    ;; What the copyright file says about them: name, version and the text of
    ;; the package's LICENSE.
    (define (package-notes dir packages)
      (map (lambda (p)
             (let* ((name (package-field p 'name))
                    (license (join-path dir vendor-dir "lib" name "LICENSE")))
               (string-append "Scheme package " name " "
                              (package-field p 'version)
                              (if (file-exists? license)
                                  (string-append ", under this licence:\n\n"
                                                 (read-text license))
                                  " (it has no licence file)"))))
           packages))

    ;; --- native programs ----------------------------------------------------

    ;; The Debian architecture of a Linux executable (its ELF header).
    (define (elf-arch bytes path)
      (unless
          (and (> (bytevector-length bytes) 20)
               (= (bytevector-u8-ref bytes 0) #x7f)
               (= (bytevector-u8-ref bytes 1) 69)
               (= (bytevector-u8-ref bytes 2) 76)
               (= (bytevector-u8-ref bytes 3) 70))
        (error "package-webapp: not a Linux executable (ELF)" path))
      (case
          (+ (bytevector-u8-ref bytes 18)
             (* 256 (bytevector-u8-ref bytes 19)))
        ((#x3e) "amd64")
        ((#xb7) "arm64")
        ((#x03) "i386")
        ((#x28) "armhf")
        ((#xf3) "riscv64")
        (else (error "package-webapp: unknown ELF machine" path))))

    ;; Compiles each program bin/<name>.scm of the app in dir with scmc (a
    ;; command: a list of strings) into build-dir; returns ((name . path) ...).
    (define (compile-native-programs dir names scmc target includes build-dir)
      (unless (directory-exists? build-dir) (make-directory build-dir))
      (map (lambda (name)
             (let* ((exe (join-path build-dir name))
                    (r (run-program/capture
                        (append scmc
                                (list (join-path dir "bin"
                                                 (string-append name ".scm"))
                                      "-o"
                                      exe
                                      "--strip")
                                (if target (list "--target" target) '())
                                (append-map
                                 (lambda (i) (list "-I" (join-path dir i)))
                                 includes))
                        `((work-dir ,dir)))))
               (unless (and (pair? r) (eqv? (car r) 0) (file-exists? exe))
                 (error "package-webapp: scmc failed"
                        (string-append name ".scm: "
                                       (if (pair? r)
                                           (string-append (cadr r) (caddr r))
                                           "could not run scmc"))))
               (cons name exe)))
           names))

    (define default-native-target "x86_64-linux-gnu.2.31")

    ;; The glibc version in target: "2.31" for x86_64-linux-gnu.2.31, "" for
    ;; a glibc target without version, #f for musl (static)
    (define (glibc-version target)
      (let ((i (string-contains target "-gnu")))
        (and i
             (let ((rest (substring target (+ i 4) (string-length target))))
               (if (string-prefix? "." rest)
                   (substring rest 1 (string-length rest))
                   "")))))

    ;; The Depends entry for the C library, with a ", " to continue
    (define (libc-depends target)
      (let ((v (glibc-version target)))
        (cond ((not v) "")
              ((string=? v "") "libc6, ")
              (else (string-append "libc6 (>= " v "), ")))))

    (define (rpm-runtime-requires target)
      (let ((v (and target (glibc-version target))))
        (cond ((not target)
               ;; the unversioned name belongs to one JDK of each release only
               '("(java-headless >= 1:11 or java-21-headless or java-25-headless)"))
              ((not v) '())
              ((string=? v "") '("glibc"))
              (else (list (string-append "glibc >= " v))))))

    ;; The rpm-depends or rpm-recommends of spec. Names of Debian packages
    ;; without a counterpart are an error: the package would install and then
    ;; miss something.
    (define (rpm-names spec key deb-key)
      (let ((e (assq key spec)))
        (cond (e (cdr e))
              ((pair? (spec-opt spec deb-key '()))
               (error (string-append "package-webapp: the spec has "
                                     (symbol->string deb-key)
                                     " (Debian names) but no "
                                     (symbol->string key))
                      (spec-opt spec deb-key '())))
              (else '()))))

    ;; In Debian's descriptions a line "." is an empty one.
    (define (rpm-description lines)
      (string-join (map (lambda (l) (if (string=? l ".") "" l)) lines) "\n"))

    (define (shell-quote s)
      (string-append "'" (string-replace-all s "'" "'\\''") "'"))

    (define (package-webapp spec . opts)
      "Syntax: (package-webapp spec [option ...])
Library: (scm webapp package)
Description: Builds <out>/<pkg>_<version>_all.deb or, with the option
  (formats rpm), <out>/<pkg>-<version>-1.noarch.rpm for the web application
  described by spec and returns the list of the paths. spec is an alist:
    (pkg . \"myapp\")              package, system user and unit prefix
    (summary . \"...\")            one-line description
    (description \"line\" ...)     long description
    (services \"myapp.service\")   started after install when configured
    (timers \"myapp-health.timer\" ...)
  optional:
    (app-dir . \".\")              the app (a git checkout)
    (trees \"src\" \"static\")       directories copied to /opt/<pkg>/app
    (bin-exclude \"dev-server.scm\") bin/ scripts left out
    (data-subdirs \"files\")       created under /var/lib/<pkg>
    (config-settings (\"name\" . \"value\") ...)  see webapp-default-config
    (setup-hints \"line\" ...)     printed while the config is unfinished
    (depends \"postgresql-client\")  extra Depends
    (recommends \"postgresql\")    Recommends
    (rpm-depends \"postgresql\")   Requires of an RPM package; must be there
                                 (perhaps empty) if there are depends
    (rpm-recommends \"postgresql-server\")  the same for recommends
    (license . \"MIT\")          License of an RPM package (default: a
                                 pointer to the copyright file)
    (default-port . 8080)        health probe port if the config has none
    (copyright-notes \"line\" ...) appended to the copyright file (bundled
                                 third-party material, attributions)
    (maintainer . \"Name <mail>\")
    (native-include \"src\")      library directories for scmc (native)
  If the app has a lock file vendor/packages.lock (written by `scm install
  --dir vendor <package> ...`), the packages it lists are included.
  Options, each a pair: (formats deb rpm), the packages to build (default
  deb), (out . dir) (default \"dist\" in app-dir),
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
    '((pkg . \"myapp\") (summary . \"My app\") (description \"My app.\")
      (services \"myapp.service\") (timers \"myapp-health.timer\"))
    '(out . \"dist\"))"
      (let* ((opt (lambda (k d) (let ((e (assq k opts))) (if e (cdr e) d))))
             (formats (opt 'formats '(deb)))
             (rpm? (memq 'rpm formats))
             (rpm-depends (if rpm?
                              (rpm-names spec 'rpm-depends 'depends)
                              '()))
             (rpm-recommends (if rpm?
                                 (rpm-names spec 'rpm-recommends 'recommends)
                                 '()))
             (pkg (spec-ref spec 'pkg))
             (dir (normalized-path (absolute-path
                                    (spec-opt spec 'app-dir "."))))
             (out-dir (opt 'out (join-path dir "dist")))
             (jar (opt 'jar
                       (join-path (directory-name dir)
                                  "dabscm"
                                  "scm-java"
                                  "scm.jar")))
             (dabscm-dir (opt 'dabscm
                              (join-path (directory-name dir) "dabscm")))
             (target (opt 'target #f))
             (native? (or (opt 'native #f) (assq 'scmc opts) target))
             ;; native: glibc unless a target is given (see above)
             (build-target (and native? (or target default-native-target)))
             (dirty? (not (string=? (git dir "status" "--porcelain") ""))))
        (when (and dirty? (not (opt 'allow-dirty #f)))
          (error
           "package-webapp: uncommitted changes; commit them or allow-dirty"
           dir))
        (unless (or native? (file-exists? jar))
          (error "package-webapp: scm.jar not found (build dabscm first)"
                 jar))
        (let* ((hash (git dir "rev-parse" "--short=8" "HEAD"))
               (epoch (if dirty?
                          (exact (floor (current-second)))
                          (string->number
                           (git dir "log" "-1" "--format=%ct"))))
               (version (webapp-package-version epoch hash dirty?))
               (services (spec-ref spec 'services))
               (timers (spec-ref spec 'timers))
               (runtime-dir (if native?
                                dabscm-dir
                                (directory-name (directory-name jar))))
               (dabscm-version (let ((f (join-path runtime-dir "VERSION")))
                                 (if (file-exists? f)
                                     (string-trim-both (read-text f))
                                     "unknown")))
               (packages (app-packages dir))
               (package-tree (string-append vendor-dir "/lib"))
               (bin-exclude (spec-opt spec 'bin-exclude '("dev-server.scm")))
               (bin-scripts (filter (lambda (f)
                                      (and (string-suffix? ".scm" f)
                                           (not (member f bin-exclude))))
                                    (sort-strings
                                     (files-in (join-path dir "bin")))))
               (programs (if native?
                             (compile-native-programs
                              dir
                              (map (lambda (f)
                                     (substring f 0 (- (string-length f) 4)))
                                   bin-scripts)
                              (cond ((assq 'scmc opts)
                                     =>
                                     (lambda (e) (list (cdr e))))
                                    (else
                                     (list
                                      "scm"
                                      (join-path dabscm-dir "scm-native"
                                                 "scmc.scm"))))
                              build-target
                              (append (spec-opt spec 'native-include '("src"))
                                      (if (pair? packages)
                                          (list package-tree)
                                          '()))
                              (join-path (special-folder-temp)
                                         (string-append "dabscm-deb-" pkg)))
                             '()))
               (program-bytes (map (lambda (p)
                                     (cons (car p) (read-bytes (cdr p))))
                                   programs))
               (arch (if (pair? program-bytes)
                         (elf-arch (cdar program-bytes) (cdar programs))
                         "all"))
               (subst `(("@PKG@" . ,pkg)
                        ("@VERSION@" . ,version)
                        ("@MAINTAINER@"
                         .
                         ,(spec-opt spec
                                    'maintainer
                                    "unknown <root@localhost>"))
                        ("@SERVICES@" . ,(string-join services " "))
                        ("@SERVICES_REVERSED@"
                         .
                         ,(string-join (reverse services) " "))
                        ("@TIMERS@" . ,(string-join timers " "))
                        ("@ARCH@" . ,arch)
                        ("@RUNTIME_DEPENDS@"
                         .
                         ,(if native?
                              (libc-depends build-target)
                              "default-jre-headless | java11-runtime-headless, "))
                        ("@PACKAGE_PATH@"
                         .
                         ,(if (pair? packages)
                              (string-append "export SCM_PACKAGE_PATH=/opt/"
                                             pkg "/app/" package-tree "\n")
                              ""))
                        ("@DATA_SUBDIRS@"
                         .
                         ,(string-join (spec-opt spec 'data-subdirs '()) " "))
                        ("@DEFAULT_PORT@"
                         .
                         ,(number->string (spec-opt spec 'default-port 8080)))
                        ("@SETUP_HINTS@"
                         .
                         ,(apply string-append
                                 (map (lambda (l)
                                        (string-append
                                         "        echo "
                                         (shell-quote
                                          (string-append pkg ": " l))
                                         "\n"))
                                      (spec-opt spec 'setup-hints '()))))))
               (fill (lambda (t) (lf-only (substitute t subst))))
               (opt-dir (string-append "opt/" pkg "/"))
               (app (string-append opt-dir "app/"))
               (text (lambda (name mode s) (list name mode (string->utf8 s))))
               (from (lambda (name mode path)
                       (list name mode (read-bytes path))))
               (app-files (append (map (lambda (f)
                                         (from (string-append app "bin/" f)
                                               #o644
                                               (join-path dir "bin" f)))
                                       bin-scripts)
                                  (map (lambda (p)
                                         (list
                                          (string-append app "bin/" (car p))
                                          #o755
                                          (cdr p)))
                                       program-bytes)
                                  (append-map
                                   (lambda (tree)
                                     (map
                                      (lambda (f)
                                        (from (string-append app tree "/" f)
                                              #o644
                                              (join-path dir tree f)))
                                      (tree-files (join-path dir tree))))
                                   (append
                                    (spec-opt spec 'trees '("src" "static"))
                                    (if (and (pair? packages) (not native?))
                                        (list package-tree)
                                        '())))
                                  (list
                                   (text
                                    (string-append app "config.scm")
                                    #o644
                                    (string-append
                                     ";; Tools under bin/ load this; the real config is\n"
                                     "(load \"/etc/" pkg
                                     "/config.scm\")\n")))))
               (units-dir (join-path dir "deploy" "systemd"))
               (unit-files (map (lambda (u)
                                  (text
                                   (string-append "usr/lib/systemd/system/" u)
                                   #o644
                                   (lf-only
                                    (read-text (join-path units-dir u)))))
                                (filter
                                 (lambda (f)
                                   (or (string-suffix? ".service" f)
                                       (string-suffix? ".timer" f)))
                                 (sort-strings (files-in units-dir)))))
               (doc (string-append "usr/share/doc/" pkg "/"))
               (doc-file (lambda (name . path)
                           (from (string-append doc name)
                                 #o644
                                 (apply join-path dir path))))
               ;; the RPM package has both: README.rpm need only say what
               ;; differs on RHEL
               (readme (lambda (format)
                         (let ((debian?
                                (file-exists?
                                 (join-path dir "deploy" "debian"
                                            "README.Debian")))
                               (rpm? (file-exists?
                                      (join-path dir "deploy" "rpm"
                                                 "README.rpm"))))
                           (append (if (or debian? (eq? format 'deb))
                                       (list
                                        (doc-file "README.Debian" "deploy"
                                                  "debian" "README.Debian"))
                                       '())
                                   (if (and rpm? (eq? format 'rpm))
                                       (list
                                        (doc-file "README.rpm" "deploy" "rpm"
                                                  "README.rpm"))
                                       '())))))
               (doc-files (append (list
                                   (text
                                    (string-append doc "copyright")
                                    #o644
                                    (copyright-text
                                     pkg
                                     (read-text (join-path dir "LICENSE"))
                                     (append
                                      (spec-opt spec 'copyright-notes '())
                                      (package-notes dir packages))
                                     runtime-dir
                                     dabscm-version
                                     native?)))
                                  ;; every deploy/*.example (proxy examples:
                                  ;; nginx.conf.example, apache.conf.example, ...)
                                  (map (lambda (f)
                                         (from (string-append doc f)
                                               #o644
                                               (join-path dir "deploy" f)))
                                       (sort-strings
                                        (filter
                                         (lambda (f)
                                           (string-suffix? ".example" f))
                                         (files-in
                                          (join-path dir "deploy")))))))
               (runtime-files (append (if
                                       native?
                                       (list
                                        (text
                                         (string-append opt-dir "bin/scm")
                                         #o755
                                         (fill native-scm-template)))
                                       (list
                                        (from
                                         (string-append opt-dir "lib/scm.jar")
                                         #o644
                                         jar)
                                        (text
                                         (string-append opt-dir "bin/scm")
                                         #o755
                                         (fill scm-template))))
                                      (list
                                       (text
                                        (string-append opt-dir
                                                       "bin/healthcheck")
                                        #o755
                                        (fill healthcheck-template))
                                       (text
                                        (string-append "usr/bin/" pkg
                                                       "-admin")
                                        #o755
                                        (fill admin-template))
                                       (text
                                        (string-append opt-dir "VERSION")
                                        #o644
                                        (string-append
                                         pkg
                                         " "
                                         version
                                         "\ncommit "
                                         hash
                                         (if native?
                                             "\ndabscm native "
                                             "\ndabscm ")
                                         dabscm-version
                                         "\n"))
                                       (text
                                        (string-append "usr/share/" pkg
                                                       "/config.default.scm")
                                        #o644
                                        (webapp-default-config
                                         (read-text
                                          (join-path dir
                                                     "config.example.scm"))
                                         pkg
                                         (spec-opt spec
                                                   'config-settings
                                                   '()))))))
               (data (lambda (format)
                       (append app-files unit-files
                               (readme format)
                               doc-files
                               runtime-files)))
               (write-package (lambda (name bytes)
                                (let ((path (join-path out-dir name)))
                                  (call-with-port
                                      (open-binary-output-file path)
                                    (lambda (port)
                                      (write-bytevector bytes port)))
                                  path)))
               (build-deb (lambda ()
                            (let* ((data (data 'deb))
                                   (installed-kib
                                    (+ (fold
                                        (lambda (e acc)
                                          (+
                                           acc
                                           (quotient
                                            (+
                                             (bytevector-length
                                              (entry-content e))
                                             1023)
                                            1024)))
                                        0
                                        data)
                                       (- (length (add-parent-dirs data))
                                          (length data))))
                                   (control
                                    (fill
                                     (substitute
                                      control-template
                                      `(("@INSTALLED_SIZE@"
                                         .
                                         ,(number->string installed-kib))
                                        ("@SUMMARY@"
                                         .
                                         ,(spec-ref spec 'summary))
                                        ("@DESCRIPTION@"
                                         .
                                         ,(string-join
                                           (map
                                            (lambda (l) (string-append " " l))
                                            (spec-ref spec 'description))
                                           "\n"))
                                        ("@DEPENDS@"
                                         .
                                         ,(apply
                                           string-append
                                           (map
                                            (lambda (d)
                                              (string-append ", " d))
                                            (spec-opt spec 'depends '()))))
                                        ("@RECOMMENDS@"
                                         .
                                         ,(if
                                           (pair?
                                            (spec-opt spec 'recommends '()))
                                           (string-append
                                            "Recommends: "
                                            (string-join
                                             (spec-opt spec 'recommends '())
                                             ", ")
                                            "\n")
                                           ""))))))
                                   (md5sums
                                    (apply
                                     string-append
                                     (map
                                      (lambda (e)
                                        (string-append
                                         (md5-hash (entry-content e))
                                         "  "
                                         (entry-name e)
                                         "\n"))
                                      data)))
                                   (control-entries
                                    (list
                                     (text "control" #o644 control)
                                     (text "md5sums" #o644 md5sums)
                                     (text "postinst" #o755
                                           (fill postinst-template))
                                     (text "prerm" #o755
                                           (fill prerm-template))
                                     (text "postrm" #o755
                                           (fill postrm-template)))))
                              (write-package
                               (string-append pkg "_" version "_" arch ".deb")
                               (deb-bytevector control-entries data epoch)))))
               (build-rpm (lambda ()
                            (let
                                ((info `((name . ,pkg)
                                         (version . ,version)
                                         (arch . ,arch)
                                         (summary . ,(spec-ref spec 'summary))
                                         (description
                                          .
                                          ,(rpm-description
                                            (spec-ref spec 'description)))
                                         (license
                                          .
                                          ,(spec-opt
                                            spec
                                            'license
                                            (string-append "See /" doc
                                                           "copyright")))
                                         (packager
                                          .
                                          ,(spec-opt
                                            spec
                                            'maintainer
                                            "unknown <root@localhost>"))
                                         (requires
                                          ,@(rpm-runtime-requires
                                             build-target)
                                          "curl"
                                          ,@rpm-depends)
                                         (requires-pre "shadow-utils")
                                         (recommends ,@rpm-recommends)
                                         (pre . ,(fill rpm-pre-template))
                                         (post . ,(fill rpm-post-template))
                                         (preun . ,(fill rpm-preun-template))
                                         (postun .
                                                 ,(fill rpm-postun-template))
                                         (posttrans
                                          .
                                          ,(fill rpm-posttrans-template)))))
                              (write-package
                               (rpm-file-name info)
                               (rpm-bytevector info (data 'rpm) epoch))))))
          (unless (directory-exists? out-dir) (make-directory out-dir))
          (map (lambda (format)
                 (case format
                   ((deb) (build-deb))
                   ((rpm) (build-rpm))
                   (else (error "package-webapp: unknown format" format))))
               formats))))

    (define (webapp-package-main spec args)
      "Syntax: (webapp-package-main spec args)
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
  (webapp-package-main '((pkg . \"myapp\") ...) (cdr (command-line)))"
      (define (without keys opts)
        (remove (lambda (o) (memq (car o) keys)) opts))
      ;; formats: those asked for, the last first
      (let loop ((as args) (opts '()) (formats '()))
        (cond ((null? as)
               (guard (e (#t
                          (display "build-package: ")
                          (display (if (error-object? e)
                                       (error-object-message e)
                                       e))
                          (when
                              (and (error-object? e)
                                   (pair? (error-object-irritants e)))
                            (display " ")
                            (write (car (error-object-irritants e))))
                          (newline)
                          (exit 1)))
                 (let
                     ((paths (apply package-webapp spec
                                    (cons
                                     'formats
                                     (if (null? formats)
                                         '(deb)
                                         (reverse formats)))
                                    opts)))
                   (for-each (lambda (p)
                               (display p)
                               (newline))
                             paths)
                   paths)))
              ((member (car as) '("--deb" "--rpm"))
               (let ((format (if (string=? (car as) "--deb") 'deb 'rpm)))
                 (loop (cdr as)
                       opts
                       (if (memq format formats)
                           formats
                           (cons format formats)))))
              ((string=? (car as) "--allow-dirty")
               (loop (cdr as) (cons '(allow-dirty . #t) opts) formats))
              ((string=? (car as) "--java")
               (loop (cdr as) (without '(native scmc target) opts) formats))
              ((string=? (car as) "--native")
               (loop (cdr as) (cons '(native . #t) opts) formats))
              ((and (member (car as)
                            '("--out" "--jar" "--dabscm" "--scmc" "--target"))
                    (pair? (cdr as)))
               (let ((v (cadr as)))
                 (loop (cddr as)
                       (append (cond ((string=? (car as) "--out")
                                      (list (cons 'out v)))
                                     ((string=? (car as) "--jar")
                                      (list (cons 'jar v)))
                                     ((string=? (car as) "--scmc")
                                      (list (cons 'scmc v)))
                                     ((string=? (car as) "--target")
                                      (list (cons 'target v)))
                                     (else
                                      (list
                                       (cons
                                        'jar
                                        (join-path v "scm-java" "scm.jar"))
                                       (cons 'dabscm v))))
                               opts)
                       formats)))
              (else (display
                     "usage: scm build-package.scm [--deb] [--rpm] [--java | --native] [--out DIR]\n       [--jar SCM.JAR | --dabscm DIR] [--allow-dirty]\n       native: [--scmc SCMC] [--target TRIPLE]")
                    (newline)
                    (exit 2)))))))
