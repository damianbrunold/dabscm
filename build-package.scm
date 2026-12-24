;; Packages of dabscm for Debian and Ubuntu (.deb) and for RHEL, AlmaLinux and
;; Fedora (.rpm), in dist/:
;;
;;   java -jar scm-java/scm.jar build-package.scm [--java] [--native] [--docs]
;;        [--deb] [--rpm] [--out <dir>] [--allow-dirty]
;;        [--zig <dir>] [--no-build]        (--native)
;;        [--root <dir>]                    (--docs)
;;
;;   --java     the Java implementation (default): dabscm_<version>_all.deb,
;;              dabscm-<version>-1.noarch.rpm
;;   --native   the native compiler and scm: dabscm-native_<version>_amd64.deb,
;;              dabscm-native-<version>-1.x86_64.rpm
;;   --docs     the HTML documentation: dabscm-docs_<version>_all.deb,
;;              dabscm-docs-<version>-1.noarch.rpm
;;   --deb      a Debian package (default)
;;   --rpm      an RPM package; several of these options build several packages
;;
;; Runs on the scm.jar just built, not on scm-bootstrap.jar, whose libraries
;; are older. Pure Scheme (see (scm deb) and (scm rpm)): no dpkg-deb or
;; rpmbuild needed. Install with `sudo apt install ./<file>.deb` or
;; `sudo dnf install ./<file>.rpm`.
;;
;; --java packages the scm-java/scm.jar already built
;; (build-and-test-scm-java.scm first):
;;   /usr/bin/scm                   launcher (JVM options via SCM_JAVA_OPTS)
;;   /usr/share/dabscm/scm.jar
;;   /usr/share/doc/dabscm/         copyright, README.md, ACKNOWLEDGMENTS.md,
;;                                  html/ (documentation/site)
;;
;; --native builds scmc, the native scm and scmc-package stripped
;; (scm-native/build/package, with the compiler on the JVM; --no-build
;; packages those already there) and bundles the pinned Zig (--zig, default
;; ~/zig-x86_64-linux-0.17.1), which scmc runs to compile. It can be
;; installed next to the Java package:
;;   /usr/bin/scmc                         the compiler
;;   /usr/bin/scm-native                   the native scm (REPL, scripts, fmt, lint)
;;   /usr/bin/scmc-package                 packages compiled programs (.deb, .rpm)
;;   /usr/bin/scmc-deb                     its former name
;;   /usr/lib/dabscm-native/scm-native/    bin/ and the runtime, lib, compiler and
;;                                         vendor sources (compiled into every program)
;;   /usr/lib/dabscm-native/scm-lib/       the Scheme libraries
;;   /usr/lib/dabscm-native/zig/           Zig 0.17.1
;;   /usr/share/doc/dabscm-native/         copyright, README.md (scm-native's)
;; scmc keeps its objects in ~/.cache/dabscm-native (SCM_NATIVE_BUILD).
;;
;; --docs packages documentation/site as it is committed (run
;; ./builder.sh update-documentation.scm and commit first):
;;   /var/www/dabscm/                the site (index.html, tutorials.html, ...;
;;                                   --root sets another directory)
;;   /usr/share/doc/dabscm-docs/     copyright
;; An upgrade replaces the site and removes pages that no longer exist. The
;; package only installs the files; the web server is configured separately,
;; e.g. in nginx:
;;   location /dabscm/ { alias /var/www/dabscm/; }
;;
;; Version: the VERSION file; a dirty tree (only with --allow-dirty) gets
;; "+dirty" and the build time instead of the commit time.

(import (scheme base)
        (scheme file)
        (scheme process-context)
        (scheme write)
        (srfi 1)
        (srfi 13)
        (scm crypto)
        (scm datetime)
        (scm deb)
        (scm fs)
        (scm rpm)
        (scm system)
        (build tools))

(define maintainer "Damian Brunold <damian.brunold@bluewin.ch>")
(define zig-version "0.17.1")

(define (say . xs)
  (for-each display xs)
  (newline))

(define (fail . xs)
  (apply say "build-package: " xs)
  (exit 1))

(define (repo . parts) (apply join-path base-dir parts))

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

;; trimmed output of a program run in the repository
(define (run . args)
  (let ((r (run-program/capture args `((work-dir ,base-dir)))))
    (unless (and (pair? r) (eqv? (car r) 0))
      (fail "failed: " args "\n"
            (if (pair? r) (string-append (cadr r) (caddr r)) "")))
    (string-trim-both (cadr r))))

;; Recursive file list under dir, relative "/"-joined paths.
(define (tree-files dir)
  (let walk ((rel ""))
    (let ((os (if (string=? rel "") dir (join-path dir rel)))
          (join (lambda (n)
                  (if (string=? rel "") n (string-append rel "/" n)))))
      (append (map join (directory-files os))
              (append-map (lambda (d) (walk (join d)))
                          (directory-directories os))))))

;; files under dir as entries under prefix; mode 755 for those in exec
(define (tree-entries dir prefix . exec)
  (map (lambda (f)
         (list (string-append prefix f)
               (if (member f exec) #o755 #o644)
               (read-bytes (join-path dir f))))
       (tree-files dir)))

(define (file-entry name . path)
  (list name #o644 (read-bytes (apply repo path))))

;; --- arguments ---------------------------------------------------------------

(define (usage)
  (say "usage: build-package.scm [--java] [--native] [--docs] [--deb] [--rpm]"
       " [--out <dir>] [--allow-dirty]\n"
       "       --native: [--zig <dir>] [--no-build]   --docs: [--root <dir>]")
  (exit 2))

(define out-dir (repo "dist"))
(define zig-dir
  (join-path (or (get-environment-variable "HOME") ".")
             (string-append "zig-x86_64-linux-" zig-version)))
(define root "/var/www/dabscm")
(define build? #t)
(define allow-dirty? #f)
(define contents '()) ; java native docs
(define formats '()) ; deb rpm

(define (adjoin x l) (if (memq x l) l (append l (list x))))

(let loop ((args (cdr (command-line))))
  (unless (null? args)
    (let ((arg (car args)))
      (cond ((member arg '("--java" "--native" "--docs"))
             (set! contents
                   (adjoin (string->symbol
                            (substring arg 2 (string-length arg)))
                           contents))
             (loop (cdr args)))
            ((member arg '("--deb" "--rpm"))
             (set! formats
                   (adjoin (string->symbol
                            (substring arg 2 (string-length arg)))
                           formats))
             (loop (cdr args)))
            ((string=? arg "--no-build") (set! build? #f) (loop (cdr args)))
            ((string=? arg "--allow-dirty")
             (set! allow-dirty? #t)
             (loop (cdr args)))
            ((null? (cdr args)) (usage))
            ((string=? arg "--out")
             (set! out-dir (cadr args))
             (loop (cddr args)))
            ((string=? arg "--zig")
             (set! zig-dir (cadr args))
             (loop (cddr args)))
            ((string=? arg "--root")
             (set! root (cadr args))
             (loop (cddr args)))
            (else (usage))))))

(when (null? contents) (set! contents '(java)))
(when (null? formats) (set! formats '(deb)))

;; --- version -------------------------------------------------------------------

(define base-version (string-trim-both (read-text (repo "VERSION"))))
(define dirty? (not (string=? (run "git" "status" "--porcelain") "")))

(when (and dirty? (not allow-dirty?))
  (fail
   "the working tree has uncommitted changes; commit them or pass --allow-dirty"))

(define version
  (if dirty? (string-append base-version "+dirty") base-version))
(define epoch
  (if dirty?
      (quotient (timestamp) 1000)
      (string->number (run "git" "log" "-1" "--format=%ct"))))
(define hash (run "git" "rev-parse" "--short=8" "HEAD"))

;; --- writing -------------------------------------------------------------------

(define (write-package name bytes files)
  (let ((path (join-path out-dir name)))
    (call-with-port (open-binary-output-file path)
      (lambda (out) (write-bytevector bytes out)))
    (say path " (commit " hash ", " files " files)")))

(define (write-deb name arch fields data)
  (let* ((installed-kib (+ (fold (lambda (e acc)
                                   (+ acc
                                      (quotient
                                       (+
                                        (bytevector-length (entry-content e))
                                        1023)
                                       1024)))
                                 0
                                 data)
                           (- (length (add-parent-dirs data)) (length data))))
         (control (string-append "Package: " name "\n" "Version: " version
                                 "\n"
                                 "Architecture: "
                                 arch
                                 "\n"
                                 "Maintainer: "
                                 maintainer
                                 "\n"
                                 "Installed-Size: "
                                 (number->string installed-kib)
                                 "\n"
                                 fields))
         (md5sums (apply string-append
                         (map (lambda (e)
                                (string-append (md5-hash (entry-content e))
                                               "  "
                                               (entry-name e)
                                               "\n"))
                              data))))
    (write-package (string-append name "_" version "_" arch ".deb")
                   (deb-bytevector (list
                                    (list "control" #o644
                                          (string->utf8 control))
                                    (list "md5sums" #o644
                                          (string->utf8 md5sums)))
                                   data
                                   epoch)
                   (length data))))

(define (write-rpm name arch fields data)
  (let
      ((info (append `((name . ,name)
                       (version . ,version)
                       (arch . ,arch)
                       (license . "MIT")
                       (packager . ,maintainer))
                     fields)))
    (write-package (rpm-file-name info)
                   (rpm-bytevector info data epoch)
                   (length data))))

;; deb-fields: the rest of the control file; rpm-fields: see rpm-bytevector
(define (write-packages name arch deb-fields rpm-fields data)
  (for-each (lambda (format)
              (if (eq? format 'deb)
                  (write-deb name arch deb-fields data)
                  (write-rpm name arch rpm-fields data)))
            formats))

;; --- the Java implementation -----------------------------------------------------

(define (package-java)
  (define jar (repo "scm-java" "scm.jar"))
  (define doc "usr/share/doc/dabscm/")
  (define launcher
    (string-append "#!/bin/sh\n" "# dabscm " version
                   " (Java). Extra JVM options via SCM_JAVA_OPTS, e.g.\n"
                   "#   SCM_JAVA_OPTS='-Xmx4g -Dscm.jit=off' scm script.scm\n"
                   "exec java $SCM_JAVA_OPTS -jar /usr/share/dabscm/scm.jar \"$@\"\n"))
  (unless (file-exists? jar)
    (fail jar
          " not found; run ./builder.sh build-and-test-scm-java.scm first"))
  ;; The jar must be built from this VERSION (its version.txt is copied from it).
  (let ((jar-version (run java-cmd "-jar" jar "--version")))
    (unless (string=? jar-version base-version)
      (fail "scm.jar reports version " jar-version " but VERSION is "
            base-version "; rebuild it")))
  (write-packages "dabscm" "all"
                  ;; Debian's own "scm" package (Aubrey Jaffer's SCM) also installs /usr/bin/scm.
                  (string-append
                   "Depends: default-jre-headless | java11-runtime-headless\n"
                   "Conflicts: scm\n" "Section: interpreters\n"
                   "Priority: optional\n"
                   "Description: R7RS Scheme interpreter (Java implementation)\n"
                   " dabscm is an R7RS-small Scheme with a bytecode VM, a JIT to JVM\n"
                   " bytecode, a sets-of-scopes hygienic macro expander, 22 SRFIs and the\n"
                   " scm extension libraries (files, processes, HTTP, databases, archives).\n"
                   " Installs the scm command.\n")
                  '((summary .
                     "R7RS Scheme interpreter (Java implementation)")
                    (description .
                     "dabscm is an R7RS-small Scheme with a bytecode VM, a JIT to JVM
bytecode, a sets-of-scopes hygienic macro expander, 22 SRFIs and the
scm extension libraries (files, processes, HTTP, databases, archives).
Installs the scm command.")
                    ;; the unversioned name belongs to one JDK of each release only
                    (requires
                     "(java-headless >= 1:11 or java-21-headless or java-25-headless)"))
                  (append (list (list "usr/bin/scm" #o755
                                      (string->utf8 launcher))
                                (list "usr/share/dabscm/scm.jar" #o644
                                      (read-bytes jar))
                                (file-entry (string-append doc "copyright")
                                            "LICENSE")
                                (file-entry (string-append doc "README.md")
                                            "README.md")
                                (file-entry
                                 (string-append doc "ACKNOWLEDGMENTS.md")
                                 "ACKNOWLEDGMENTS.md"))
                          (tree-entries (repo "documentation" "site")
                                        (string-append doc "html/")))))

;; --- the native implementation -----------------------------------------------------

(define (package-native)
  (define lib "usr/lib/dabscm-native/")
  (define native-dir "/usr/lib/dabscm-native/scm-native")
  (define doc "usr/share/doc/dabscm-native/")
  (define package-dir (repo "scm-native" "build" "package"))
  (define tools
    '(("scmc" "scm-native/scmc.scm" "-I" "scm-native/compiler")
      ("scm" "scm-native/tools/scm.scm")
      ("build-package" "scm-native/tools/build-package.scm")))
  (define (wrapper command exe)
    (list (string-append "usr/bin/" command)
          #o755
          (string->utf8 (string-append "#!/bin/sh\n" "# dabscm native "
                                       version "\n" "SCM_NATIVE_DIR="
                                       native-dir "\n"
                                       "export SCM_NATIVE_DIR\n" "exec "
                                       native-dir "/bin/" exe " \"$@\"\n"))))
  (let ((zig (join-path zig-dir "zig")))
    (unless (file-exists? zig) (fail zig " not found (pass --zig <dir>)"))
    (let ((v (run zig "version")))
      (unless (string=? v zig-version)
        (fail zig " is version " v ", not " zig-version))))
  (when build?
    (unless (directory-exists? package-dir) (make-directory package-dir))
    (for-each (lambda (t)
                (say "building " (car t) " ...")
                (apply run java-cmd "-jar"
                       (repo "scm-java" "scm.jar")
                       "scm-native/scmc.scm"
                       (cadr t)
                       "-o"
                       (join-path package-dir (car t))
                       "--strip"
                       (cddr t)))
              tools))
  (for-each (lambda (t)
              (unless (file-exists? (join-path package-dir (car t)))
                (fail (join-path package-dir (car t))
                      " not found (build without --no-build)")))
            tools)
  (write-packages "dabscm-native" "amd64"
                  (string-append "Section: devel\n" "Priority: optional\n"
                                 "Description: R7RS Scheme compiler to native executables (dabscm native)\n"
                                 " scmc compiles dabscm Scheme programs, with every library they use, to\n"
                                 " Zig and links one static executable (Linux x86-64 and arm64, macOS,\n"
                                 " Windows). The runtime has a generational collector, threads (SRFI 18),\n"
                                 " TLS, HTTP and the scm extension libraries. Bundles Zig "
                                 zig-version ".\n"
                                 " Installs scmc, scm-native (a REPL and interpreter) and scmc-package.\n")
                  `((summary .
                     "R7RS Scheme compiler to native executables (dabscm native)")
                    (description .
                                 ,(string-append "scmc compiles dabscm Scheme programs, with every library they use, to
Zig and links one static executable (Linux x86-64 and arm64, macOS,
Windows). The runtime has a generational collector, threads (SRFI 18),
TLS, HTTP and the scm extension libraries. Bundles Zig " zig-version
                                                 ".\nInstalls scmc, scm-native (a REPL and interpreter) and scmc-package.")))
                  (append (list (wrapper "scmc" "scmc")
                                (wrapper "scm-native" "scm")
                                (wrapper "scmc-package" "build-package")
                                (wrapper "scmc-deb" "build-package")
                                (file-entry (string-append doc "copyright")
                                            "LICENSE")
                                (file-entry (string-append doc "README.md")
                                            "scm-native"
                                            "README.md"))
                          (map (lambda (t)
                                 (list (string-append lib "scm-native/bin/"
                                                      (car t))
                                       #o755
                                       (read-bytes
                                        (join-path package-dir (car t)))))
                               tools)
                          (append-map (lambda (d)
                                        (tree-entries
                                         (repo "scm-native" d)
                                         (string-append lib "scm-native/" d
                                                        "/")))
                                      '("runtime" "lib" "compiler" "vendor"
                                        "tools"))
                          (list (file-entry
                                 (string-append lib "scm-lib/library.scm")
                                 "scm-lib"
                                 "library.scm"))
                          (tree-entries
                           (repo "scm-lib" "libraries")
                           (string-append lib "scm-lib/libraries/"))
                          (tree-entries zig-dir
                                        (string-append lib "zig/")
                                        "zig"))))

;; --- the documentation -----------------------------------------------------------

;; "/var/www/dabscm/" -> "var/www/dabscm/" (archive paths have no leading /)
(define (archive-dir dir)
  (let* ((trimmed (string-trim-right (string-trim dir #\/) #\/)))
    (if (string=? trimmed "")
        (fail "--root must not be /")
        (string-append trimmed "/"))))

(define (package-docs)
  (define site (repo "documentation" "site"))
  (define www (archive-dir root))
  (unless (file-exists? (join-path site "index.html"))
    (fail site
          "/index.html not found; run ./builder.sh update-documentation.scm first"))
  (write-packages "dabscm-docs" "all"
                  (string-append "Section: doc\n" "Priority: optional\n"
                                 "Description: dabscm documentation as a static web site\n"
                                 " The HTML documentation of dabscm, an R7RS Scheme: the library\n"
                                 " reference, the tutorials and the search index, installed under\n"
                                 " /" www " for a web server to publish.\n")
                  `((summary . "dabscm documentation as a static web site")
                    (description .
                                 ,(string-append "The HTML documentation of dabscm, an R7RS Scheme: the library
reference, the tutorials and the search index, installed under
/" www " for a web server to publish.")))
                  (cons (file-entry "usr/share/doc/dabscm-docs/copyright"
                                    "LICENSE")
                        (tree-entries site www))))

;; --- main ------------------------------------------------------------------------

(unless (directory-exists? out-dir) (make-directory out-dir))

(for-each (lambda (c)
            (case c
              ((java) (package-java))
              ((native) (package-native))
              (else (package-docs))))
          contents)
