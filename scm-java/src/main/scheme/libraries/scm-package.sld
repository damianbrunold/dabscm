(define-library (scm package)
  (import (scheme base)
          (scheme char)
          (scheme cxr)
          (scheme file)
          (scheme process-context)
          (scheme read)
          (scheme time)
          (scheme write)
          (srfi 1)
          (srfi 95)
          (scm crypto)
          (scm datetime)
          (except (scm fs) delete-file file-exists?)
          (scm module)
          (scm net http client)
          (scm net http response)
          (scm string)
          (scm system)
          (scm terminal)
          (scm toml)
          (scm uri)
          (scm zip))
  (export build-package
          generate-signing-key
          install-command
          install-packages
          installed-packages
          make-repository
          package-field
          package-field-list
          package-repositories
          pkg-command
          publish-package
          read-repository
          refresh-repository
          remove-command
          remove-packages
          restore-packages
          signing-key-public
          update-command
          update-packages
          verify-packages
          withdraw-package)
  (begin

    ;; ================================================================
    ;; (scm package) — installs, updates and removes packages of pure
    ;; Scheme libraries, and makes them: scm install, scm update,
    ;; scm remove and scm pkg.
    ;;
    ;; A repository is a directory of static files:
    ;;   index                       what there is, signed
    ;;   packages/<name>-<version>.slz
    ;; The index is text: the line "dabscm-package-index 1", lines
    ;; "signature <key id> <base64>", an empty line, and the signed bytes,
    ;; an s-expression with the size and SHA-256 of every archive. Trust
    ;; comes from that signature only (ECDSA P-256), not from the server
    ;; or from TLS: nothing of an index is parsed before its signature is
    ;; verified, and nothing of an archive is opened before its hash is.
    ;;
    ;; A root is a directory with installed packages:
    ;;   packages.lock               the installed packages, exactly
    ;;   archives/                   their archives
    ;;   lib/                        the libraries of all of them
    ;; lib is made from the archives as a whole and swapped in, so a
    ;; failure leaves the old state. No code of a package runs here.
    ;;
    ;; A package, in package.scm, the index and the lock file, is
    ;;   (package (name "geo") (version "1.0.0") (depends ("x" "1.2.0"))
    ;;            (libraries (geo) (geo shapes)) ...)
    ;; read with package-field and package-field-list.
    ;; ================================================================

    (define default-repository-name "dabscm")
    (define default-repository-url "https://scm-packages.dabr.ch/")

    ;; The public keys whose signatures the default repository's index may
    ;; have: the active one and the reserve (`scm pkg keygen` prints them).
    (define default-repository-keys
      '("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE8Gr5OhL3n04E+H/FE6U0NuVj93pLR15VU393mUiYpb8BUfNC2wbvlqP3X92kbz8sGDerSJ0UtRVDkN0XLwTy1A=="
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquyIqRkTHgKaVYPLdkD/vFFVqEVoRBGujh9UfZFh4lNT0q0PKIO4HemwUY8ZC8r8q0c+nEUxfKW5Oih8k0i3yg=="))

    (define index-magic "dabscm-package-index 1")
    (define valid-days 180)

    ;; limits on what is unpacked
    (define max-index-bytes (* 20 1024 1024))
    (define max-archive-bytes (* 50 1024 1024))
    (define max-unpacked-bytes (* 200 1024 1024))
    (define max-entries 5000)

    ;; --- small helpers --------------------------------------------------

    (define (package-field p key . default)
      "Syntax: (package-field package key [default])
Library: (scm package)
Description: The value of the field key (a symbol such as name, version,
  description, size, sha256, repository) of a package, or default (#f).
Example:
  (package-field '(package (name \"geo\") (version \"1.0.0\")) 'version)
    => \"1.0.0\""
      (let ((f (assq key (cdr p))))
        (cond ((and f (pair? (cdr f))) (cadr f))
              ((pair? default) (car default))
              (else #f))))

    (define (package-field-list p key)
      "Syntax: (package-field-list package key)
Library: (scm package)
Description: All values of a field of a package that has several, such as
  libraries or depends; the empty list if it has none.
Example:
  (package-field-list '(package (libraries (geo) (geo shapes))) 'libraries)
    => ((geo) (geo shapes))"
      (let ((f (assq key (cdr p)))) (if f (cdr f) '())))

    (define (name-of p) (package-field p 'name))
    (define (version-of p) (package-field p 'version))

    (define (with-field p key . values)
      (cons 'package
            (append (remove (lambda (f) (eq? (car f) key)) (cdr p))
                    (list (cons key values)))))

    (define (without-fields p . keys)
      (cons 'package (remove (lambda (f) (memq (car f) keys)) (cdr p))))

    (define (id p) (string-append (name-of p) " " (version-of p)))

    (define (find-package name ps)
      (find (lambda (p) (string=? (name-of p) name)) ps))

    (define (path . parts)
      (let loop ((s (car parts))
                 (ps (cdr parts)))
        (if (null? ps) s (loop (string-append s "/" (car ps)) (cdr ps)))))

    (define (text x)
      (let ((o (open-output-string)))
        (write x o)
        (get-output-string o)))

    (define (join strings sep)
      (if (null? strings)
          ""
          (fold (lambda (s acc) (string-append acc sep s))
                (car strings)
                (cdr strings))))

    (define (prefix? p s)
      (and (<= (string-length p) (string-length s))
           (string=? p (substring s 0 (string-length p)))))

    (define (suffix? p s)
      (let ((k (- (string-length s) (string-length p))))
        (and (>= k 0) (string=? p (substring s k (string-length s))))))

    (define (every-char? ok? s) (every ok? (string->list s)))

    (define (ascii-between? c a b) (and (char>=? c a) (char<=? c b)))
    (define (lower? c) (ascii-between? c #\a #\z))
    (define (digit? c) (ascii-between? c #\0 #\9))
    (define (alnum? c) (or (lower? c) (digit? c) (ascii-between? c #\A #\Z)))

    (define (read-file-bytes file)
      (call-with-port (open-binary-input-file file)
        (lambda (in)
          (let ((out (open-output-bytevector)))
            (let loop ()
              (let ((chunk (read-bytevector 65536 in)))
                (unless (eof-object? chunk)
                  (write-bytevector chunk out)
                  (loop))))
            (get-output-bytevector out)))))

    ;; the file has the old content or the new one, never a part of it
    (define (write-file-bytes file bytes)
      (let ((new (string-append file ".new")))
        (call-with-port (open-binary-output-file new)
          (lambda (out) (write-bytevector bytes out)))
        (move-file new file)))

    (define (sha256-hex bytes) (bytevector->hex (sha256-hash bytes)))

    ;; exactly one datum
    (define (read-datum string what)
      (let* ((in (open-input-string string))
             (x (guard
                    (e ((error-object? e)
                        (error (string-append what ": "
                                              (error-object-message e)))))
                  (read in))))
        (when (eof-object? x) (error (string-append what ": empty")))
        (unless (eof-object? (read in))
          (error (string-append what ": more than one datum")))
        x))

    (define (now-seconds) (exact (floor (current-second))))

    ;; --- versions -------------------------------------------------------

    ;; "1.20.3" -> (1 20 3), or #f
    (define (parse-version s)
      (and (string? s)
           (<= (string-length s) 40)
           (let ((parts (string-split-char s #\.)))
             (and (= (length parts) 3)
                  (every (lambda (p)
                           (and (> (string-length p) 0)
                                (every-char? digit? p)
                                (or (= (string-length p) 1)
                                    (not (char=? (string-ref p 0) #\0)))))
                         parts)
                  (map string->number parts)))))

    (define (version<? a b)
      (let loop ((a (parse-version a))
                 (b (parse-version b)))
        (cond ((null? a) #f)
              ((< (car a) (car b)) #t)
              ((> (car a) (car b)) #f)
              (else (loop (cdr a) (cdr b))))))

    (define (same-major? a b)
      (= (car (parse-version a)) (car (parse-version b))))

    ;; at least version min, and no incompatible later one
    (define (compatible? version min)
      (and (same-major? version min) (not (version<? version min))))

    ;; this dabscm, without a suffix such as +dirty
    (define (dabscm-version)
      (let* ((s (sys-scm-version))
             (n (string-length s)))
        (let loop ((i 0))
          (if (and (< i n)
                   (let ((c (string-ref s i)))
                     (or (digit? c) (char=? c #\.))))
              (loop (+ i 1))
              (let ((v (substring s 0 i)))
                (if (parse-version v) v "0.0.0"))))))

    (define (runs-here? p)
      (let ((min (package-field p 'dabscm)))
        (or (not min) (not (version<? (dabscm-version) min)))))

    ;; --- checking packages ----------------------------------------------

    (define (valid-name? s)
      (and (string? s)
           (<= 1 (string-length s) 64)
           (lower? (string-ref s 0))
           (every-char? (lambda (c) (or (lower? c) (digit? c) (char=? c #\-)))
                        s)))

    (define (library-name? x)
      (and (pair? x)
           (list? x)
           (every (lambda (part)
                    (or (symbol? part)
                        (and (exact-integer? part) (>= part 0))))
                  x)))

    ;; the file of a library, as the module loaders name it
    (define (library-file name)
      (string-append (join (map (lambda (x)
                                  (if (symbol? x)
                                      (symbol->string x)
                                      (number->string x)))
                                name)
                           "-")
                     ".sld"))

    ;; A name that is a plain file name on every system
    (define (safe-component? s)
      (and (<= 1 (string-length s) 120)
           (not (memv (string-ref s 0) '(#\. #\-)))
           (not (char=? (string-ref s (- (string-length s) 1)) #\.))
           (every-char? (lambda (c)
                          (or (alnum? c) (memv c '(#\. #\- #\_ #\+))))
                        s)
           (not (member (string-downcase (car (string-split-char s #\.)))
                        '("con" "prn" "aux" "nul" "com1" "com2" "com3" "com4"
                          "com5" "com6" "com7" "com8" "com9" "lpt1" "lpt2"
                          "lpt3" "lpt4" "lpt5" "lpt6" "lpt7" "lpt8"
                          "lpt9")))))

    ;; Raises an error unless p is a well-formed package; returns p.
    (define (check-package p where)
      (define (bad what)
        (error (string-append where ": bad package description: " what)))
      (unless
          (and (pair? p)
               (eq? (car p) 'package)
               (list? p)
               (every (lambda (f) (and (pair? f) (list? f) (symbol? (car f))))
                      (cdr p)))
        (bad "expected (package (name ...) ...)"))
      (unless (valid-name? (name-of p))
        (bad "name (small letters, digits and -)"))
      (unless (parse-version (version-of p)) (bad "version (as \"1.2.3\")"))
      (let ((min (package-field p 'dabscm)))
        (when (and min (not (parse-version min))) (bad "dabscm")))
      (for-each (lambda (d)
                  (unless
                      (and (list? d)
                           (= (length d) 2)
                           (valid-name? (car d))
                           (parse-version (cadr d)))
                    (bad "depends (as (\"name\" \"1.2.3\"))")))
                (package-field-list p 'depends))
      (let ((libs (package-field-list p 'libraries)))
        (when (null? libs) (bad "no libraries"))
        (for-each (lambda (l)
                    (unless
                        (and (library-name? l)
                             (safe-component? (library-file l)))
                      (bad (string-append "library name " (text l)))))
                  libs))
      p)

    ;; What the index and the lock file add
    (define (check-released-package p where)
      (check-package p where)
      (let ((size (package-field p 'size))
            (sha (package-field p 'sha256)))
        (unless (and (exact-integer? size) (< 0 size max-archive-bytes))
          (error (string-append where ": bad size of " (id p))))
        (unless
            (and (string? sha)
                 (= (string-length sha) 64)
                 (every-char? (lambda (c)
                                (or (digit? c) (ascii-between? c #\a #\f)))
                              sha))
          (error (string-append where ": bad sha256 of " (id p)))))
      p)

    (define (archive-name p)
      (string-append (name-of p) "-" (version-of p) ".slz"))

    ;; Is name built into this dabscm? Only the built-in libraries are
    ;; looked at: no library file is loaded, and no code of a package runs.
    (define (builtin-library? name)
      (and (memq (car name) '(scheme srfi scm))
           (let ((modules (module-search-path))
                 (packages (package-search-path)))
             (dynamic-wind
               (lambda ()
                 (module-search-path! '())
                 (package-search-path! '()))
               (lambda ()
                 (guard (e (else #f))
                   (%load-module name)
                   #t))
               (lambda ()
                 (module-search-path! modules)
                 (package-search-path! packages))))))

    ;; May the repository provide these libraries?
    (define (check-library-names p)
      (for-each (lambda (l)
                  (when (builtin-library? l)
                    (error (string-append (id p)
                                          " has the library "
                                          (text l)
                                          ", which is built into dabscm")))
                  (when
                      (and (memq (car l) '(scheme srfi scm))
                           (not (equal? (package-field p 'repository)
                                        default-repository-name)))
                    (error (string-append
                            (id p)
                            " has the library "
                            (text l)
                            "; only the repository "
                            default-repository-name
                            " may provide (scheme ...), (srfi ...) and (scm ...)"))))
                (package-field-list p 'libraries)))

    ;; --- archives -------------------------------------------------------

    ;; The entry names of an archive are package.scm, <library>.sld and
    ;; files below <package>/, all plain names.
    (define (check-entry-name name package)
      (let ((parts (string-split-char name #\/)))
        (unless
            (and (every safe-component? parts)
                 (<= (length parts) 10)
                 (if (null? (cdr parts))
                     (or (string=? name "package.scm") (suffix? ".sld" name))
                     (string=? (car parts) package)))
          (error (string-append "the archive of " package
                                " has a file it may not have")
                 name))))

    ;; Calls (proc zip names package) with the open archive in file, after
    ;; checking its names, sizes and package description.
    (define (call-with-package-archive file proc)
      (let ((zip (open-input-zip-file file)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (let ((names (zip-entry-names zip)))
              (when (> (length names) max-entries)
                (error "the archive has too many files" file))
              (unless (member "package.scm" names)
                (error "the archive has no package.scm" file))
              (let
                  ((total (fold (lambda (n sum)
                                  (+ sum (or (zip-entry-size zip n) 0)))
                                0
                                names)))
                (when (> total max-unpacked-bytes)
                  (error "the archive unpacks to too much" file)))
              (when (> (or (zip-entry-size zip "package.scm") 0) 1000000)
                (error "package.scm is too large" file))
              (let
                  ((p (check-package (read-datum
                                      (utf8->string
                                       (zip-read-entry-bytevector zip
                                                                  "package.scm"))
                                      "package.scm")
                                     "package.scm")))
                (for-each (lambda (n) (check-entry-name n (name-of p))) names)
                (check-distinct! (map (lambda (n) (cons n (name-of p)))
                                      names))
                (let ((slds (filter (lambda (n) (suffix? ".sld" n))
                                    (remove
                                     (lambda (n)
                                       (string-contains-from n "/" 0))
                                     names)))
                      (files (map library-file
                                  (package-field-list p 'libraries))))
                  (unless (lset= string=? slds files)
                    (error (string-append "the .sld files of "
                                          (id p)
                                          " are not those of its libraries")
                           (append (lset-difference string=? slds files)
                                   (lset-difference string=? files slds)))))
                (proc zip names p))))
          (lambda () (close-input-zip zip)))))

    ;; files: alist file name -> package name. Two files that are one on a
    ;; file system without upper and lower case are an error.
    (define (check-distinct! files)
      (let loop
          ((fs (sort (map (lambda (f)
                            (cons (string-downcase (car f)) (cdr f)))
                          files)
                     (lambda (a b) (string<? (car a) (car b))))))
        (when (and (pair? fs) (pair? (cdr fs)))
          (when (string=? (caar fs) (caadr fs))
            (error (if (string=? (cdar fs) (cdadr fs))
                       (string-append "the archive of "
                                      (cdar fs)
                                      " has a file twice")
                       (string-append "the packages "
                                      (cdar fs)
                                      " and "
                                      (cdadr fs)
                                      " have the same file"))
                   (caar fs)))
          (loop (cdr fs)))))

    ;; --- repositories ---------------------------------------------------

    (define-record-type repository
      (%make-repository name url keys)
      repository?
      (name repository-name)
      (url repository-url) ; without a / at the end
      (keys repository-keys)) ; public keys, bytevectors

    (define (local-url? url) (not (string-contains-from url "://" 0)))

    (define (make-repository name url keys)
      "Syntax: (make-repository name url keys)
Library: (scm package)
Description: A package repository. url is an https URL or the path of a
  local directory (http only for this computer); keys is the list of public
  keys, in base64 as `scm pkg keygen` prints them, one of which must have
  signed the repository's index.
Example:
  (make-repository \"mine\" \"/srv/scm-packages\" (list public-key))"
      (unless (valid-name? name) (error "bad repository name" name))
      (unless
          (or (local-url? url)
              (prefix? "https://" url)
              (and (prefix? "http://" url)
                   (member (uri-host (uri-parse url))
                           '("localhost" "127.0.0.1" "[::1]" "::1"))))
        (error "a repository needs an https URL or a local directory" url))
      (%make-repository name
                        (let loop ((u url))
                          (if (and (> (string-length u) 1) (suffix? "/" u))
                              (loop (substring u 0 (- (string-length u) 1)))
                              u))
                        (map (lambda (k)
                               (guard
                                   (e (else
                                       (error "a repository key is not base64"
                                              k)))
                                 (base64-decode k)))
                             keys)))

    (define (key-id public) (substring (sha256-hex public) 0 16))

    ;; more for the error message when the server cannot be reached
    (define (offline-hint repo)
      (if (string=? (repository-name repo) default-repository-name)
          '("(without internet access, set SCM_PACKAGE_URL to a copy of the repository)")
          '()))

    (define (fetch repo file)
      (let ((from (string-append (repository-url repo) "/" file)))
        (if (local-url? from)
            (if (file-exists? from)
                (read-file-bytes from)
                (error "not found" from))
            (let* ((r (guard
                          (e ((error-object? e)
                              (apply error
                                     (string-append "cannot fetch: "
                                                    (error-object-message e))
                                     from
                                     (offline-hint repo))))
                        (http-get-bytevector from '() 60)))
                   (status (http-response-status r)))
              (unless (= status 200)
                (error (string-append "the server answered "
                                      (number->string status))
                       from))
              (http-response-body r)))))

    ;; Splits an index into its signatures, (key-id . bytes) ..., and the
    ;; signed bytes.
    (define (split-index bytes)
      (define (bad) (error "this is not a package index"))
      (let* ((n (bytevector-length bytes))
             (end (let loop ((i 0))
                    (cond ((or (>= (+ i 1) n) (> i 10000)) (bad))
                          ((and (= (bytevector-u8-ref bytes i) 10)
                                (= (bytevector-u8-ref bytes (+ i 1)) 10))
                           i)
                          (else (loop (+ i 1))))))
             (lines (string-split-char (guard (e (else (bad)))
                                         (utf8->string bytes 0 end))
                                       #\newline)))
        (unless (string=? (car lines) index-magic) (bad))
        (values (filter-map (lambda (l)
                              (let ((ws (string-split-char l #\space)))
                                (and (= (length ws) 3)
                                     (string=? (car ws) "signature")
                                     (guard (e (else #f))
                                       (cons (cadr ws)
                                             (base64-decode (caddr ws)))))))
                            (cdr lines))
                (bytevector-copy bytes (+ end 2)))))

    (define (signed-by? keys signatures body)
      (any (lambda (key)
             (let ((s (assoc (key-id key) signatures)))
               (and s (guard (e (else #f)) (ecdsa-verify key body (cdr s))))))
           keys))

    (define (index-field index key)
      (let ((f (assq key (cdr index)))) (and f (cadr f))))

    ;; The packages of a verified index
    (define (index-packages index)
      (let ((f (assq 'packages (cdr index)))) (if f (cdr f) '())))

    ;; bytes -> index (package-index (format 1) (serial n) (date d)
    ;; (expires d) (packages (package ...) ...)), verified with keys
    (define (parse-index bytes keys where)
      (when (> (bytevector-length bytes) max-index-bytes)
        (error "the package index is too large" where))
      (let-values (((signatures body) (split-index bytes)))
        (unless (signed-by? keys signatures body)
          (error
           "the signature of the package index is not valid: not signed by a known key, or changed since"
           where))
        (let ((index (read-datum (utf8->string body) "package index")))
          (unless
              (and (list? index)
                   (pair? index)
                   (eq? (car index) 'package-index)
                   (every (lambda (f)
                            (and (pair? f) (list? f) (pair? (cdr f))))
                          (cdr index)))
            (error "bad package index" where))
          (unless (eqv? (index-field index 'format) 1)
            (error "the package index needs a newer dabscm" where))
          (unless (exact-integer? (index-field index 'serial))
            (error "bad package index" where))
          (for-each (lambda (p) (check-released-package p "package index"))
                    (index-packages index))
          index)))

    (define (warn . parts)
      (let ((err (current-error-port)))
        (write-string (apply string-append "warning: " parts) err)
        (newline err)))

    (define (no-key-error repo)
      (error
       "no public key is known for the package repository, so its index cannot be verified"
       (repository-url repo)))

    (define (read-repository repo . min-serial)
      "Syntax: (read-repository repository [min-serial])
Library: (scm package)
Description: Fetches the index of a repository (see make-repository),
  verifies its signature and returns its packages, all versions. Raises an
  error if no key of the repository signed it, or if it is older than
  min-serial, the serial number of an index seen before. Warns if the index
  has expired, which hides new versions but does not make it wrong.
Example:
  (length (read-repository (car (package-repositories)))) => 12"
      (index-packages (read-index repo
                                  (if (pair? min-serial)
                                      (car min-serial)
                                      0))))

    (define (read-index repo min-serial)
      (when (null? (repository-keys repo)) (no-key-error repo))
      (let* ((index (parse-index (fetch repo "index")
                                 (repository-keys repo)
                                 (repository-url repo)))
             (expires (index-field index 'expires))
             (end (and (string? expires) (parse-iso8601 expires))))
        (when (< (index-field index 'serial) min-serial)
          (error
           "the package index is older than one seen before (an attack, or a broken mirror)"
           (repository-url repo)))
        (when (or (not end) (> (now-seconds) end))
          (warn "the index of the repository "
                (repository-name repo)
                " has expired ("
                (if (string? expires) expires "no date")
                "); there may be newer packages it does not show"))
        index))

    ;; --- configuration --------------------------------------------------

    (define (config-dir) (path (special-folder-application-data) "dabscm"))
    (define (config-file) (path (config-dir) "packages.toml"))

    (define (read-config)
      (let ((file (config-file)))
        (if (file-exists? file)
            (toml-parse (utf8->string (read-file-bytes file)))
            '())))

    (define (config-tables)
      (vector->list (toml-ref (read-config) "repository" (vector))))

    ;; The default repository and those of packages.toml; one there with the
    ;; default's name replaces it. SCM_PACKAGE_URL names a mirror of the
    ;; default: other files would not have its signature.
    (define (configured-repositories)
      (let* ((own (map (lambda (t)
                         (let ((name (toml-ref t "name" ""))
                               (url (toml-ref t "url" ""))
                               (keys (toml-ref t "keys" (vector))))
                           (unless
                               (and (string? name)
                                    (string? url)
                                    (vector? keys)
                                    (every string? (vector->list keys)))
                             (error "bad [[repository]]" (config-file)))
                           (make-repository name url (vector->list keys))))
                       (config-tables)))
             (mirror (get-environment-variable "SCM_PACKAGE_URL"))
             (default (or (find (lambda (r)
                                  (string=? (repository-name r)
                                            default-repository-name))
                                own)
                          (make-repository default-repository-name
                                           default-repository-url
                                           default-repository-keys))))
        (cons (if (and mirror (not (string=? mirror "")))
                  (%make-repository default-repository-name
                                    (repository-url
                                     (make-repository "mirror" mirror '()))
                                    (repository-keys default))
                  default)
              (remove (lambda (r)
                        (string=? (repository-name r)
                                  default-repository-name))
                      own))))

    ;; #f: the configured ones
    (define package-repositories* (make-parameter #f))

    (define (package-repositories . args)
      "Syntax: (package-repositories [repositories thunk])
Library: (scm package)
Description: Without arguments, the list of repositories packages come from:
  the default one and those `scm pkg repo add` added. With arguments, calls
  thunk with the list repositories in their place.
Example:
  (package-repositories (list my-repository)
    (lambda () (install-packages \"vendor\" '(\"geo\"))))"
      (if (null? args)
          (or (package-repositories*) (configured-repositories))
          (parameterize ((package-repositories* (car args))) ((cadr args)))))

    (define (repository-named name)
      (or (find (lambda (r) (string=? (repository-name r) name))
                (package-repositories))
          (error "no such package repository" name)))

    ;; --- a root ---------------------------------------------------------

    (define (lock-file root) (path root "packages.lock"))

    (define empty-lock '(packages-lock (format 1) (serials) (packages)))

    (define (parse-lock bytes file)
      (let ((l (read-datum (utf8->string bytes) file)))
        (unless
            (and (list? l)
                 (pair? l)
                 (eq? (car l) 'packages-lock)
                 (every (lambda (f) (and (pair? f) (list? f))) (cdr l))
                 (equal? (assq 'format (cdr l)) '(format 1)))
          (error "bad lock file, or one of a newer dabscm" file))
        (for-each (lambda (p)
                    (check-released-package p file)
                    (unless (valid-name? (package-field p 'repository))
                      (error (string-append file ": no repository of "
                                            (id p)))))
                  (lock-packages l))
        l))

    (define (read-lock root)
      (let ((file (lock-file root)))
        (if (file-exists? file)
            (parse-lock (read-file-bytes file) file)
            empty-lock)))

    (define (lock-packages lock)
      (let ((f (assq 'packages (cdr lock)))) (if f (cdr f) '())))

    ;; alist repository name -> highest serial seen
    (define (lock-serials lock)
      (let ((f (assq 'serials (cdr lock))))
        (map (lambda (s) (cons (car s) (cadr s))) (if f (cdr f) '()))))

    (define (serial-of name serials)
      (cond ((assoc name serials) => cdr)
            (else 0)))

    ;; one line per package, so that changes read well in a diff
    (define (lock->bytes serials packages)
      (let ((o (open-output-string)))
        (write-string ";; Installed packages: written by scm install.\n" o)
        (write-string "(packages-lock\n (format 1)\n (serials" o)
        (for-each (lambda (s)
                    (write-string "\n  " o)
                    (write (list (car s) (cdr s)) o))
                  (sort serials (lambda (a b) (string<? (car a) (car b)))))
        (write-string ")\n (packages" o)
        (for-each (lambda (p)
                    (write-string "\n  " o)
                    (write p o))
                  (sort-packages packages))
        (write-string "))\n" o)
        (string->utf8 (get-output-string o))))

    (define (sort-packages ps)
      (sort ps
            (lambda (a b)
              (or (string<? (name-of a) (name-of b))
                  (and (string=? (name-of a) (name-of b))
                       (version<? (version-of a) (version-of b)))))))

    (define (installed-packages root)
      "Syntax: (installed-packages root)
Library: (scm package)
Description: The packages installed in the directory root (such as
  (package-root)), a list to use with package-field.
Example:
  (map (lambda (p) (package-field p 'name)) (installed-packages (package-root)))"
      (lock-packages (read-lock root)))

    ;; Runs thunk as the only process that changes root, after finishing or
    ;; undoing a change that was interrupted.
    (define (with-root root thunk)
      (make-directory root)
      (let ((lock (let loop ((tries 0))
                    (or (file-lock (path root ".lock"))
                        (if (< tries 50)
                            (begin
                              (sleep 0.1)
                              (loop (+ tries 1)))
                            (error
                             "another scm is changing the installed packages"
                             root))))))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (repair! root)
            (thunk))
          (lambda () (file-unlock lock)))))

    (define (delete-tree dir)
      (when (directory-exists? dir) (delete-directory dir)))

    ;; lib has a copy of the lock file it was made for. A change is: make
    ;; lib.new, lib -> lib.old, lib.new -> lib, write packages.lock (done!),
    ;; delete lib.old.
    (define (lib-current? root)
      (let ((copy (path root "lib" "packages.lock"))
            (lock (lock-file root)))
        (and (file-exists? copy)
             (file-exists? lock)
             (equal? (read-file-bytes copy) (read-file-bytes lock)))))

    (define (repair! root)
      (let ((lib (path root "lib"))
            (old (path root "lib.old")))
        (delete-tree (path root "lib.new"))
        (when (directory-exists? old)
          (unless (lib-current? root)
            (delete-tree lib)
            (move-directory old lib))
          (delete-tree old))))

    ;; The archive of the locked package p in root, fetched if it is not
    ;; there: its size and hash are checked either way.
    (define (ensure-archive! root p)
      (define (good? bytes)
        (and (= (bytevector-length bytes) (package-field p 'size))
             (string=? (sha256-hex bytes) (package-field p 'sha256))))
      (let ((file (path root "archives" (archive-name p))))
        (unless (and (file-exists? file) (good? (read-file-bytes file)))
          (let* ((repo (repository-named (package-field p 'repository)))
                 (bytes (fetch repo
                               (string-append "packages/" (archive-name p)))))
            (unless (good? bytes)
              (error (string-append "the archive of "
                                    (id p)
                                    " is not the one the index describes"
                                    " (wrong size or SHA-256)")
                     (repository-url repo)))
            (make-directory (path root "archives"))
            (write-file-bytes file bytes)))
        file))

    ;; Makes packages the installed ones of root.
    (define (commit! root serials packages)
      (let ((new (path root "lib.new"))
            (lib (path root "lib"))
            (old (path root "lib.old"))
            (bytes (lock->bytes serials packages))
            (owned '())
            (left max-unpacked-bytes))
        (for-each check-library-names packages)
        (delete-tree new)
        (make-directory new)
        (guard (e (else (delete-tree new) (raise e)))
          (for-each (lambda (p)
                      (call-with-package-archive (ensure-archive! root p)
                        (lambda (zip names inside)
                          (unless
                              (and (string=? (id inside) (id p))
                                   (equal?
                                    (package-field-list inside 'libraries)
                                    (package-field-list p 'libraries))
                                   (equal?
                                    (package-field-list inside 'depends)
                                    (package-field-list p 'depends)))
                            (error (string-append
                                    "the archive of "
                                    (id p)
                                    " does not have the package the index describes")))
                          (let ((files (delete "package.scm" names)))
                            (set! owned
                                  (append
                                   (map (lambda (n) (cons n (name-of p)))
                                        files)
                                   owned))
                            (check-distinct! owned)
                            (for-each (lambda (n)
                                        (let ((to (path new n)))
                                          (make-directory (directory-name to))
                                          (set!
                                           left
                                           (-
                                            left
                                            (zip-extract-entry zip n to
                                                               left)))))
                                      files)))))
                    packages)
          (write-file-bytes (path new "packages.lock") bytes))
        (when (directory-exists? lib) (move-directory lib old))
        (move-directory new lib)
        (write-file-bytes (lock-file root) bytes)
        (delete-tree old)
        (let ((dir (path root "archives"))
              (keep (map archive-name packages)))
          (when (directory-exists? dir)
            (for-each (lambda (f)
                        (unless (member f keep) (delete-file (path dir f))))
                      (directory-files dir))))))

    ;; --- choosing versions ----------------------------------------------

    ;; Indexes are fetched when first needed. (indexes repo-name) are the
    ;; packages of a repository; (indexes #f) the new serials.
    (define (make-indexes lock)
      (let ((read '())
            (serials (lock-serials lock)))
        (lambda (name)
          (cond ((not name) serials)
                ((assoc name read) => cdr)
                (else (let* ((index (read-index (repository-named name)
                                                (serial-of name serials)))
                             (ps (map (lambda (p)
                                        (with-field p 'repository name))
                                      (index-packages index))))
                        (set! serials
                              (cons (cons name (index-field index 'serial))
                                    (remove
                                     (lambda (s) (string=? (car s) name))
                                     serials)))
                        (set! read (cons (cons name ps) read))
                        ps))))))

    (define (has-library? p lib)
      (member lib (package-field-list p 'libraries)))

    ;; What the user asks for: (name exact-version-or-#f repository).
    ;; spec is "name", "name@1.2.3" or a library as "(scm data)".
    (define (resolve-spec spec only-repo indexes)
      (let* ((lib (and (prefix? "(" spec)
                       (let ((x (read-datum spec "library name")))
                         (unless (library-name? x)
                           (error "bad library name" spec))
                         x)))
             (parts (if lib (list spec) (string-split-char spec #\@)))
             (version (and (pair? (cdr parts)) (cadr parts))))
        (when
            (or (> (length parts) 2)
                (and version (not (parse-version version)))
                (and (not lib) (not (valid-name? (car parts)))))
          (error "bad package name (expected name or name@1.2.3)" spec))
        (when (and lib (builtin-library? lib))
          (error "this library is built in, there is nothing to install" lib))
        (let* ((repos (if only-repo
                          (list only-repo)
                          (map repository-name (package-repositories))))
               (found (append-map (lambda (r)
                                    (let
                                        ((ps
                                          (filter
                                           (lambda (p)
                                             (if
                                              lib
                                              (has-library? p lib)
                                              (string=? (name-of p)
                                                        (car parts))))
                                           (indexes r))))
                                      (delete-duplicates
                                       (map (lambda (p) (cons (name-of p) r))
                                            ps))))
                                  repos)))
          (cond ((null? found)
                 (error (if lib
                            "no package has this library"
                            "there is no such package")
                        spec))
                ((pair? (cdr found))
                 (error (string-append
                         "more than one package fits, name one of them and its --repo: "
                         (join (map (lambda (f)
                                      (string-append (car f)
                                                     " ("
                                                     (cdr f)
                                                     ")"))
                                    found)
                               ", "))
                        spec))
                (else (list (caar found) version (cdar found)))))))

    ;; The packages to install for roots, a list of (name exact repository),
    ;; with all they depend on. installed: those of the lock file, which keep
    ;; their version unless their name is in float or a dependency needs a
    ;; newer one. Repeats until the choice does not change.
    (define (choose roots installed float indexes)

      ;; requirements on one package: (min-version-or-#f . who)
      (define (needs name selected)
        (append-map (lambda (p)
                      (filter-map (lambda (d)
                                    (and (string=? (car d) name)
                                         (cons (cadr d) (id p))))
                                  (package-field-list p 'depends)))
                    selected))

      (define (conflict name reqs)
        (error (string-append "no version of " name " fits"
                              (if (null? reqs)
                                  (string-append " this dabscm ("
                                                 (dabscm-version)
                                                 ")")
                                  (string-append
                                   ": "
                                   (join
                                    (map
                                     (lambda (r)
                                       (string-append (cdr r)
                                                      " needs "
                                                      (car r)))
                                     reqs)
                                    ", ")
                                   " (or a later one of the same major version)")))))

      ;; the repository of a dependency: the one of the package that needs
      ;; it, else the default one
      (define (dependency-repository name selected)
        (let
            ((who (find (lambda (p)
                          (assoc name (package-field-list p 'depends)))
                        selected)))
          (or (find (lambda (r) (find-package name (indexes r)))
                    (delete-duplicates (list (package-field who 'repository)
                                             default-repository-name)))
              (error (string-append (id who)
                                    " needs a package that does not exist")
                     name))))

      (define (pick name selected)
        (let* ((root (assoc name roots))
               (exact (and root (cadr root)))
               (old (find-package name installed))
               (reqs (needs name selected))
               (fits? (lambda (p)
                        (and (or (not exact) (string=? (version-of p) exact))
                             (every (lambda (r)
                                      (compatible? (version-of p) (car r)))
                                    reqs)))))
          (if (and old (not (member name float)) (fits? old))
              old
              (let* ((repo (cond (old (package-field old 'repository))
                                 (root (caddr root))
                                 (else (dependency-repository name
                                                              selected))))
                     (all (filter (lambda (p) (string=? (name-of p) name))
                                  (indexes repo)))
                     (good (filter (lambda (p)
                                     (and
                                      (fits? p)
                                      (runs-here? p)
                                      (or exact
                                          (not (package-field p 'withdrawn)))
                                      ;; no surprise: a new major version only
                                      ;; when asked for
                                      (or
                                       exact
                                       (not old)
                                       (not root)
                                       (same-major? (version-of p)
                                                    (version-of old)))))
                                   all)))
                (cond ((pair? good) (last (sort-packages good)))
                      ;; nothing better than what is there
                      ((and old (fits? old)) old)
                      (exact (error (string-append "there is no version "
                                                   exact " that fits")
                                    name))
                      (else (conflict name reqs)))))))

      (let loop ((selected '()) (rounds 0))
        (when (> rounds 100)
          (error "the packages' requirements contradict each other"
                 (map id selected)))
        (let* ((names (delete-duplicates
                       (append (map car roots)
                               (append-map
                                (lambda (p)
                                  (map car (package-field-list p 'depends)))
                                selected))))
               (next (sort-packages (map (lambda (n) (pick n selected))
                                         names))))
          (if (equal? next selected)
              (map (lambda (p)
                     (if (assoc (name-of p) roots)
                         (with-field p 'explicit #t)
                         (without-fields p 'explicit)))
                   selected)
              (loop next (+ rounds 1))))))

    ;; --- install, update, remove ----------------------------------------

    (define (option options key default)
      (cond ((assq key options) => cdr)
            (else default)))

    (define (explicit-roots packages)
      (filter-map (lambda (p)
                    (and (package-field p 'explicit)
                         (list (name-of p) #f (package-field p 'repository))))
                  packages))

    ;; ((action . package) ...): install, update (or downgrade) and remove
    (define (changes before after)
      (append (filter-map (lambda (p)
                            (let ((old (find-package (name-of p) before)))
                              (cond ((not old) (list 'install p))
                                    ((string=? (version-of old)
                                               (version-of p))
                                     #f)
                                    ((version<? (version-of old)
                                                (version-of p))
                                     (list 'update p (version-of old)))
                                    (else
                                     (list 'downgrade p (version-of old))))))
                          after)
              (filter-map (lambda (p)
                            (and (not (find-package (name-of p) after))
                                 (list 'remove p)))
                          before)))

    ;; Only the fields that are needed again, and no texts
    (define (locked p) (without-fields p 'description 'license 'published))

    (define (apply-change root lock serials after options)
      (let ((before (lock-packages lock))
            (after (map locked after)))
        (unless (option options 'dry-run #f) (commit! root serials after))
        (changes before after)))

    (define (install-packages root specs . options)
      "Syntax: (install-packages root specs [option ...])
Library: (scm package)
Description: Installs packages, with those they depend on, into the
  directory root. specs is a list of strings: \"name\" (the newest version,
  unless it is installed), \"name@1.2.3\" or a library, \"(geo shapes)\".
  Options are pairs: (repo . name) takes the packages from one repository,
  (dry-run . #t) changes nothing. Returns the list of changes, each
  (action package [old-version]) with action install, update, downgrade or
  remove. If it raises an error, nothing has changed.
Example:
  (install-packages (package-root) '(\"geo\"))"
      (with-root root
        (lambda ()
          (let* ((lock (read-lock root))
                 (installed (lock-packages lock))
                 (indexes (make-indexes lock))
                 (asked (map (lambda (s)
                               (resolve-spec s
                                             (option options 'repo #f)
                                             indexes))
                             specs)))
            (for-each (lambda (a)
                        (let ((old (find-package (car a) installed)))
                          (when
                              (and old
                                   (not
                                    (string=? (package-field old 'repository)
                                              (caddr a))))
                            (error (string-append
                                    (car a)
                                    " is installed from the repository "
                                    (package-field old 'repository)
                                    "; remove it first to take it from "
                                    (caddr a))))))
                      asked)
            (let* ((roots (append asked
                                  (remove (lambda (r) (assoc (car r) asked))
                                          (explicit-roots installed))))
                   (after (choose roots installed '() indexes)))
              (apply-change root lock (indexes #f) after options))))))

    (define (update-packages root names . options)
      "Syntax: (update-packages root names [option ...])
Library: (scm package)
Description: Updates the named packages (all, for the empty list) installed
  in root to the newest version with the same major version, from the
  repository they came from, with what they depend on. Options and result
  as for install-packages.
Example:
  (update-packages (package-root) '())"
      (with-root root
        (lambda ()
          (let* ((lock (read-lock root))
                 (installed (lock-packages lock))
                 (indexes (make-indexes lock)))
            (for-each (lambda (n)
                        (unless (find-package n installed)
                          (error "this package is not installed" n)))
                      names)
            (let
                ((after (choose (explicit-roots installed)
                                installed
                                (if (null? names)
                                    (map name-of installed)
                                    names)
                                indexes)))
              (apply-change root lock (indexes #f) after options))))))

    (define (remove-packages root names . options)
      "Syntax: (remove-packages root names [option ...])
Library: (scm package)
Description: Removes the named packages installed in root, and the packages
  that were installed only because these needed them. Raises an error if
  another package needs one of them. Options and result as for
  install-packages.
Example:
  (remove-packages (package-root) '(\"geo\"))"
      (with-root root
        (lambda ()
          (let* ((lock (read-lock root))
                 (installed (lock-packages lock)))
            (for-each (lambda (n)
                        (unless (find-package n installed)
                          (error "this package is not installed" n)))
                      names)
            (let* ((roots (remove (lambda (r) (member (car r) names))
                                  (explicit-roots installed)))
                   (after (choose roots installed
                                  '()
                                  (lambda (name) (if name '() #f)))))
              (for-each (lambda (n)
                          (when (find-package n after)
                            (error (string-append
                                    n
                                    " is needed by "
                                    (join
                                     (filter-map
                                      (lambda (p)
                                        (and
                                         (assoc
                                          n
                                          (package-field-list p 'depends))
                                         (name-of p)))
                                      after)
                                     ", ")))))
                        names)
              (apply-change root lock (lock-serials lock) after options))))))

    (define (restore-packages root . options)
      "Syntax: (restore-packages root [option ...])
Library: (scm package)
Description: Installs into root exactly what its lock file packages.lock
  says, fetching the archives that are not there, and returns the packages.
  Use it after checking out a project that has the lock file under version
  control.
Example:
  (restore-packages \"vendor\")"
      (unless (file-exists? (lock-file root))
        (error "there is no lock file" (lock-file root)))
      (with-root root
        (lambda ()
          (let ((lock (read-lock root)))
            (unless (option options 'dry-run #f)
              (commit! root (lock-serials lock) (lock-packages lock)))
            (lock-packages lock)))))

    ;; relative paths of the files below dir
    (define (tree-files dir)
      (append (directory-files dir)
              (append-map (lambda (d)
                            (map (lambda (f) (path d f))
                                 (tree-files (path dir d))))
                          (directory-directories dir))))

    (define (verify-packages root)
      "Syntax: (verify-packages root)
Library: (scm package)
Description: Compares the installed libraries in root with the archives
  they came from, and the archives with the lock file. Returns a list of
  strings, the problems found; empty if everything is as installed.
Example:
  (verify-packages (package-root)) => ()"
      (let* ((packages (installed-packages root))
             (lib (path root "lib"))
             (problems '())
             (expected '("packages.lock")))
        (define (problem! . parts)
          (set! problems (cons (apply string-append parts) problems)))
        (for-each (lambda (p)
                    (let ((file (path root "archives" (archive-name p))))
                      (cond ((not (file-exists? file))
                             (problem! "the archive of "
                                       (id p)
                                       " is missing"))
                            ((not (string=?
                                   (sha256-hex (read-file-bytes file))
                                   (package-field p 'sha256)))
                             (problem! "the archive of "
                                       (id p)
                                       " was changed"))
                            (else (call-with-package-archive file
                                    (lambda (zip names inside)
                                      (for-each
                                       (lambda (n)
                                         (set! expected (cons n expected))
                                         (let ((f (path lib n)))
                                           (cond
                                            ((not (file-exists? f))
                                             (problem! n " of "
                                                       (id p)
                                                       " is missing"))
                                            ((not
                                              (equal?
                                               (read-file-bytes f)
                                               (zip-read-entry-bytevector zip
                                                                          n)))
                                             (problem! n " of "
                                                       (id p)
                                                       " was changed")))))
                                       (delete "package.scm" names)))))))
                    (for-each (lambda (l)
                                (when (builtin-library? l)
                                  (problem!
                                   (text l)
                                   " of "
                                   (id p)
                                   " is now built into dabscm, which uses its own")))
                              (package-field-list p 'libraries)))
                  packages)
        (when (directory-exists? lib)
          (for-each (lambda (f)
                      (unless (member f expected)
                        (problem! f " belongs to no installed package")))
                    (tree-files lib)))
        (reverse problems)))

    ;; --- signing keys ---------------------------------------------------

    ;; A key file has the public key and the private key, encrypted with
    ;; AES-256-GCM under a key scrypt derives from the passphrase.
    (define (passphrase-key passphrase salt)
      (scrypt passphrase salt 32768 8 1 32))

    (define (generate-signing-key file passphrase)
      "Syntax: (generate-signing-key file passphrase)
Library: (scm package)
Description: Makes a key pair for signing a package repository, writes it
  to file, the private key encrypted with passphrase, and returns the
  public key in base64. Raises an error if file exists.
Example:
  (generate-signing-key \"signing-key\" \"correct horse battery\")"
      (when (path-exists? file) (error "the key file exists already" file))
      (when (string=? passphrase "") (error "the passphrase is empty"))
      (let* ((keys (ecdsa-generate-keypair 'p256))
             (public (base64-encode (car keys)))
             (salt (random-bytes 16))
             (nonce (random-bytes 12))
             (secret (aes-gcm-encrypt (passphrase-key passphrase salt)
                                      nonce
                                      (cadr keys)
                                      (car keys)))
             (new (string-append file ".new")))
        (make-directory (directory-name (absolute-path file)))
        ;; readable for the owner only, before there is anything to read
        (call-with-output-file new (lambda (out) #f))
        (set-file-mode! new #o600)
        (call-with-output-file new
          (lambda (out)
            (write `(signing-key (format 1)
                                 (public ,public)
                                 (salt ,(base64-encode salt))
                                 (nonce ,(base64-encode nonce))
                                 (private ,(base64-encode secret)))
                   out)
            (newline out)))
        (set-file-mode! new #o600)
        (move-file new file)
        public))

    (define (read-key-file file)
      (unless (file-exists? file)
        (error "there is no signing key (make one with scm pkg keygen)" file))
      (let ((k (read-datum (utf8->string (read-file-bytes file)) file)))
        (unless
            (and (list? k)
                 (= (length k) 6)
                 (eq? (car k) 'signing-key)
                 (equal? (cadr k) '(format 1)))
          (error "bad signing key file" file))
        (lambda (field) (cadr (assq field (cdr k))))))

    (define (signing-key-public file)
      "Syntax: (signing-key-public file)
Library: (scm package)
Description: The public key, in base64, of a key file that
  generate-signing-key wrote.
Example:
  (signing-key-public \"signing-key\")"
      ((read-key-file file) 'public))

    ;; (public-key . private-key)
    (define (open-key-file file passphrase)
      (let* ((k (read-key-file file))
             (public (base64-decode (k 'public))))
        (cons public
              (guard
                  (e (else (error "wrong passphrase for the signing key"
                                  file)))
                (aes-gcm-decrypt (passphrase-key passphrase
                                                 (base64-decode (k 'salt)))
                                 (base64-decode (k 'nonce))
                                 (base64-decode (k 'private))
                                 public)))))

    ;; --- making packages ------------------------------------------------

    (define (mentions? x symbol)
      (cond ((pair? x)
             (or (mentions? (car x) symbol) (mentions? (cdr x) symbol)))
            ((vector? x) (mentions? (vector->list x) symbol))
            (else (eq? x symbol))))

    ;; the libraries the declarations of a library import, in every clause
    ;; of a cond-expand
    (define (imported-libraries decls)
      (define (base set)
        (if (and (memq (car set) '(only except prefix rename))
                 (pair? (cdr set))
                 (pair? (cadr set)))
            (base (cadr set))
            set))
      (append-map (lambda (d)
                    (cond ((not (and (pair? d) (list? d))) '())
                          ((eq? (car d) 'import) (map base (cdr d)))
                          ((eq? (car d) 'cond-expand)
                           (append-map (lambda (clause)
                                         (imported-libraries (cdr clause)))
                                       (cdr d)))
                          (else '())))
                  decls))

    (define (read-package-file file)
      (check-package (read-datum (utf8->string (read-file-bytes file)) file)
                     file))

    ;; the libraries of the package name, for checking imports: from the
    ;; source directory next to dir, or an installed package; #f: unknown
    (define (dependency-libraries name dir)
      (let* ((sibling (path (directory-name (absolute-path dir))
                            name
                            "package.scm"))
             (p (if (file-exists? sibling)
                    (read-package-file sibling)
                    (find-package name (installed-packages (package-root))))))
        (and p (package-field-list p 'libraries))))

    (define (check-library-source file name own others)
      (define (bad . parts)
        (error (string-append file ": " (apply string-append parts))))
      (let ((x (read-datum (utf8->string (read-file-bytes file)) file)))
        (unless
            (and (list? x)
                 (> (length x) 2)
                 (eq? (car x) 'define-library)
                 (equal? (cadr x) name))
          (bad "expected one (define-library " (text name) " ...)"))
        (when (mentions? x '%primitive)
          (bad
           "uses %primitive; a package can only use what libraries export"))
        (for-each (lambda (lib)
                    (unless
                        (or (member lib own)
                            (member lib others)
                            (equal? lib '(scm core))
                            (builtin-library? lib))
                      (bad "imports "
                           (text lib)
                           ", which is not built in, not in the package, and not in a package it depends on")))
                  (imported-libraries (cddr x)))))

    (define (build-package dir out-dir)
      "Syntax: (build-package dir out-dir)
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
  (build-package \"packages/geo\" \"dist\") => \"dist/geo-1.0.0.slz\""
      (let* ((p (read-package-file (path dir "package.scm")))
             (name (name-of p))
             (libs (package-field-list p 'libraries))
             (lib-dir (path dir "lib"))
             (deps (append-map (lambda (d)
                                 (or (dependency-libraries (car d) dir)
                                     (error
                                      "a package this one depends on is neither next to it nor installed"
                                      (car d))))
                               (package-field-list p 'depends)))
             (files (tree-files lib-dir))
             (out (path out-dir (archive-name p))))
        (for-each (lambda (l)
                    (let ((f (path lib-dir (library-file l))))
                      (unless (file-exists? f)
                        (error (string-append "the file of library "
                                              (text l)
                                              " is missing")
                               f))
                      (when (builtin-library? l)
                        (error "this library is built into dabscm" l))
                      (check-library-source f l libs deps)))
                  libs)
        (make-directory out-dir)
        ;; a fixed time, so the same sources give the same archive
        (call-with-output-zip out
          (lambda (zip)
            (define (add! entry file)
              (let ((port (zip-add-binary-entry zip entry 946684800)))
                (write-bytevector (read-file-bytes file) port)
                (flush-output-port port)))
            (add! "package.scm" (path dir "package.scm"))
            (for-each (lambda (f)
                        (when (file-exists? (path dir f))
                          (add! (path name f) (path dir f))))
                      '("LICENSE" "README.md"))
            (for-each (lambda (d)
                        (when (directory-exists? (path dir d))
                          (for-each (lambda (f)
                                      (add! (path name d f) (path dir d f)))
                                    (sort (tree-files (path dir d))
                                          string<?))))
                      '("docs" "examples"))
            (for-each (lambda (f) (add! f (path lib-dir f)))
                      (sort files string<?))))
        ;; what an installation will check
        (guard (e (else (delete-file out) (raise e)))
          (call-with-package-archive out (lambda (zip names p) #t)))
        out))

    ;; --- a repository's files -------------------------------------------

    (define (iso-date days-from-now)
      (format-iso8601 (+ (now-seconds) (* days-from-now 24 60 60))))

    (define (index->bytes serial packages key)
      (let* ((o (open-output-string))
             (body (begin
                     (write-string "(package-index\n (format 1)\n (serial " o)
                     (write serial o)
                     (write-string ")\n (date " o)
                     (write (iso-date 0) o)
                     (write-string ")\n (expires " o)
                     (write (iso-date valid-days) o)
                     (write-string ")\n (packages" o)
                     (for-each (lambda (p)
                                 (write-string "\n  " o)
                                 (write p o))
                               (sort-packages packages))
                     (write-string "))\n" o)
                     (string->utf8 (get-output-string o)))))
        (bytevector-append (string->utf8
                            (string-append
                             index-magic
                             "\nsignature "
                             (key-id (car key))
                             " "
                             (base64-encode (ecdsa-sign (cdr key) body))
                             "\n\n"))
                           body)))

    ;; Calls (change packages) with the packages of the repository in dir
    ;; and writes its index anew with the result. trusted: more public keys
    ;; that may have signed the old index (after a change of keys).
    (define (change-repository! dir key trusted change)
      (let* ((file (path dir "index"))
             (old (and (file-exists? file)
                       (parse-index (read-file-bytes file)
                                    (cons (car key)
                                          (map base64-decode trusted))
                                    dir)))
             (packages (change (if old (index-packages old) '())))
             (serial (+ 1 (if old (index-field old 'serial) 0))))
        (make-directory (path dir "packages"))
        (write-file-bytes file (index->bytes serial packages key))
        serial))

    (define (publish-package archive repo-dir key-file passphrase . trusted)
      "Syntax: (publish-package archive repo-dir key-file passphrase [key ...])
Library: (scm package)
Description: Adds a package archive (from build-package) to the repository
  in the local directory repo-dir, which is made if there is none, and signs
  its index with the key in key-file. Raises an error if this version is
  published already, with other content, or if a package it depends on is
  not in the repository. More public keys may be given that the present
  index can be signed with. Returns the package.
Example:
  (publish-package \"dist/geo-1.0.0.slz\" \"site\" \"signing-key\" passphrase)"
      (let* ((bytes (read-file-bytes archive))
             (p (call-with-package-archive archive (lambda (zip names p) p)))
             (key (open-key-file key-file passphrase))
             (new (with-field
                      (with-field
                          (with-field p 'size (bytevector-length bytes))
                        'sha256
                        (sha256-hex bytes))
                    'published
                    (iso-date 0))))
        (check-released-package new archive)
        (change-repository! repo-dir key trusted
                            (lambda (packages)
                              (when
                                  (find (lambda (q) (string=? (id q) (id p)))
                                        packages)
                                (error
                                 "this version is published already; a change needs a new version"
                                 (id p)))
                              (for-each
                               (lambda (d)
                                 (unless
                                     (any
                                      (lambda (q)
                                        (and
                                         (string=? (name-of q) (car d))
                                         (compatible? (version-of q)
                                                      (cadr d))))
                                      packages)
                                   (error
                                    (string-append
                                     (id p)
                                     " needs a package that is not in the repository")
                                    d)))
                               (package-field-list p 'depends))
                              (make-directory (path repo-dir "packages"))
                              (write-file-bytes
                               (path repo-dir "packages" (archive-name p))
                               bytes)
                              (cons new packages)))
        new))

    (define (refresh-repository repo-dir key-file passphrase . trusted)
      "Syntax: (refresh-repository repo-dir key-file passphrase [key ...])
Library: (scm package)
Description: Signs the index of the repository in the local directory
  repo-dir again, with a new date: an index expires after 180 days. With
  another key than before, give the old public key as well. Returns the
  index's new serial number.
Example:
  (refresh-repository \"site\" \"signing-key\" passphrase) => 13"
      (change-repository! repo-dir
                          (open-key-file key-file passphrase)
                          trusted
                          values))

    (define (withdraw-package name version repo-dir key-file passphrase)
      "Syntax: (withdraw-package name version repo-dir key-file passphrase)
Library: (scm package)
Description: Marks a published version as withdrawn: it is no longer
  chosen by install and update, but lock files that have it still work.
  Returns the index's new serial number.
Example:
  (withdraw-package \"geo\" \"1.0.0\" \"site\" \"signing-key\" passphrase)"
      (let
          ((hit? (lambda (p)
                   (and (string=? (name-of p) name)
                        (string=? (version-of p) version)))))
        (change-repository! repo-dir
                            (open-key-file key-file passphrase)
                            '()
                            (lambda (packages)
                              (unless (any hit? packages)
                                (error "there is no such package"
                                       (string-append name " " version)))
                              (map (lambda (p)
                                     (if (hit? p)
                                         (with-field p 'withdrawn #t)
                                         p))
                                   packages)))))

    ;; --- the commands ---------------------------------------------------

    (define usage
      "Usage: scm install [options] <package> ...
       scm install --dir <dir>       install what <dir>/packages.lock says
       scm update [options] [<package> ...]
       scm remove [options] <package> ...

A <package> is a name, name@1.2.3, or a library: \"(scm data)\".
Options:
  --dir <dir>     use the packages in <dir> (with <dir>/lib on the module
                  search path) instead of the user's
  --repo <name>   install from this repository
  --dry-run       only print what would change

       scm pkg list [--dir <dir>]    the installed packages
       scm pkg search [<text>]       packages with <text> in name,
                                     description or libraries
       scm pkg info <package>
       scm pkg outdated [--dir <dir>]
       scm pkg verify [--dir <dir>]  compare the files with what was installed
       scm pkg repo list
       scm pkg repo add <name> <url> --key <public key>
       scm pkg repo remove <name>

For publishers (--key-file <file>: default signing-key in the config folder):
       scm pkg keygen
       scm pkg build <dir> [--out <dir>]
       scm pkg publish <archive> ... --to <dir> [--old-key <public key>]
       scm pkg withdraw <name>@<version> --to <dir>
       scm pkg refresh <dir> [--old-key <public key>]

A package's code runs with all your rights once a program imports it.
Install only what you trust.
")

    ;; Splits args: (values positional options), options an alist by
    ;; symbol. valued and flags are the option names allowed.
    (define (parse-options args valued flags)
      (let loop ((as args) (rest '()) (options '()))
        (cond ((null? as) (values (reverse rest) (reverse options)))
              ((member (car as) valued)
               (when (null? (cdr as)) (error "missing value after" (car as)))
               (loop (cddr as)
                     rest
                     (cons (cons (option-key (car as)) (cadr as)) options)))
              ((member (car as) flags)
               (loop (cdr as)
                     rest
                     (cons (cons (option-key (car as)) #t) options)))
              ((prefix? "-" (car as)) (error "unknown option" (car as)))
              (else (loop (cdr as) (cons (car as) rest) options)))))

    (define (option-key s) (string->symbol (substring s 2 (string-length s))))

    (define (say . parts)
      (for-each display parts)
      (newline))

    ;; thunk's value is the exit code; an error is printed, and 1
    (define (run-command name args thunk)
      (if (or (member "--help" args) (member "-h" args))
          (begin
            (write-string usage)
            0)
          (guard (e ((or (error-object? e) (file-error? e) (read-error? e))
                     (let ((err (current-error-port)))
                       (write-string (string-append "scm " name ": "
                                                    (error-object-message e))
                                     err)
                       (for-each (lambda (x)
                                   (write-char #\space err)
                                   ((if (string? x) display write) x err))
                                 (error-object-irritants e))
                       (newline err)
                       1)))
            (thunk))))

    (define (usage-error)
      (write-string usage (current-error-port))
      2)

    (define (root-option options) (option options 'dir (package-root)))

    (define (report-changes changes options)
      (define dry? (option options 'dry-run #f))
      (for-each (lambda (c)
                  (let ((p (cadr c)))
                    (say (if dry? "would " "")
                         (case (car c)
                           ((install) "install ")
                           ((update) "update ")
                           ((downgrade) "downgrade ")
                           (else "remove "))
                         (name-of p)
                         " "
                         (if (pair? (cddr c))
                             (string-append (caddr c) " -> ")
                             "")
                         (version-of p)
                         (if (eq? (car c) 'remove)
                             ""
                             (string-append
                              "  ("
                              (join (map text
                                         (package-field-list p 'libraries))
                                    " ")
                              ")")))))
                changes)
      0)

    (define (install-command args)
      "Syntax: (install-command args)
Library: (scm package)
Description: Runs `scm install` with the list of argument strings args and
  returns the exit code. See `scm install --help`.
Example:
  (install-command '(\"geo\")) => 0"
      (run-command "install" args
                   (lambda ()
                     (let-values
                         (((specs options)
                           (parse-options args
                                          '("--dir" "--repo")
                                          '("--dry-run"))))
                       (cond ((pair? specs)
                              (let
                                  ((done
                                    (apply install-packages
                                           (root-option options)
                                           specs
                                           options)))
                                (when (null? done) (say "Already installed."))
                                (report-changes done options)))
                             ((assq 'dir options)
                              (let
                                  ((ps (apply restore-packages
                                              (root-option options)
                                              options)))
                                (report-changes
                                 (map (lambda (p) (list 'install p)) ps)
                                 options)))
                             (else (usage-error)))))))

    (define (update-command args)
      "Syntax: (update-command args)
Library: (scm package)
Description: Runs `scm update` with the list of argument strings args and
  returns the exit code. See `scm install --help`.
Example:
  (update-command '()) => 0"
      (run-command "update" args
                   (lambda ()
                     (let-values
                         (((names options)
                           (parse-options args '("--dir") '("--dry-run"))))
                       (let
                           ((done (apply update-packages
                                         (root-option options)
                                         names
                                         options)))
                         (when (null? done) (say "Everything is up to date."))
                         (report-changes done options))))))

    (define (remove-command args)
      "Syntax: (remove-command args)
Library: (scm package)
Description: Runs `scm remove` with the list of argument strings args and
  returns the exit code. See `scm install --help`.
Example:
  (remove-command '(\"geo\")) => 0"
      (run-command "remove" args
                   (lambda ()
                     (let-values
                         (((names options)
                           (parse-options args '("--dir") '("--dry-run"))))
                       (if (null? names)
                           (usage-error)
                           (report-changes
                            (apply remove-packages
                                   (root-option options)
                                   names
                                   options)
                            options))))))

    ;; the newest usable version of each package of every repository that
    ;; can be read
    (define (newest-packages lock)
      (let ((indexes (make-indexes lock)))
        (append-map (lambda (r)
                      (let
                          ((ps (sort-packages
                                (remove
                                 (lambda (p) (package-field p 'withdrawn))
                                 (guard
                                     (e
                                      ((error-object? e)
                                       (warn "skipping the repository "
                                             (repository-name r)
                                             ": "
                                             (error-object-message e))
                                       '()))
                                   (indexes (repository-name r)))))))
                        (map (lambda (n)
                               (last (filter
                                      (lambda (p) (string=? (name-of p) n))
                                      ps)))
                             (delete-duplicates (map name-of ps)))))
                    (package-repositories))))

    (define (contains-text? p s)
      (let ((s (string-downcase s)))
        (any (lambda (x) (string-contains-from (string-downcase x) s 0))
             (append (list (name-of p) (package-field p 'description ""))
                     (map text (package-field-list p 'libraries))))))

    (define (list-packages root)
      (let ((ps (sort-packages (installed-packages root))))
        (when (null? ps) (say "No packages are installed."))
        (for-each (lambda (p)
                    (say (id p)
                         (if (package-field p 'explicit) "" "  (dependency)")
                         "  "
                         (join (map text (package-field-list p 'libraries))
                               " ")))
                  ps)
        0))

    (define (search-packages s)
      (let
          ((ps (filter (lambda (p) (contains-text? p s))
                       (newest-packages empty-lock))))
        (when (null? ps) (say "No package found."))
        (for-each (lambda (p)
                    (say (id p) "  " (package-field p 'description "")))
                  ps)
        (if (null? ps) 1 0)))

    (define (show-package name)
      (let ((ps (filter (lambda (p) (string=? (name-of p) name))
                        (newest-packages empty-lock)))
            (installed (find-package name
                                     (installed-packages (package-root)))))
        (when (null? ps) (error "there is no such package" name))
        (for-each (lambda (p)
                    (define (line label value)
                      (when (and value (not (equal? value "")))
                        (say label value)))
                    (say (id p) "  " (package-field p 'description ""))
                    (line "  libraries:  "
                          (join (map text (package-field-list p 'libraries))
                                " "))
                    (line "  depends on: "
                          (join (map (lambda (d)
                                       (string-append (car d) " " (cadr d)))
                                     (package-field-list p 'depends))
                                ", "))
                    (line "  dabscm:     " (package-field p 'dabscm))
                    (line "  license:    " (package-field p 'license))
                    (line "  published:  " (package-field p 'published))
                    (line "  repository: " (package-field p 'repository))
                    (line "  installed:  "
                          (and installed (version-of installed))))
                  ps)
        0))

    (define (show-outdated root)
      (let* ((lock (read-lock root))
             (newest (newest-packages lock))
             (old (filter-map (lambda (p)
                                (let
                                    ((n
                                      (find
                                       (lambda (q)
                                         (and
                                          (string=? (name-of q) (name-of p))
                                          (string=?
                                           (package-field q 'repository)
                                           (package-field p 'repository))))
                                       newest)))
                                  (and n
                                       (version<? (version-of p)
                                                  (version-of n))
                                       (cons p n))))
                              (lock-packages lock))))
        (when (null? old) (say "Everything is up to date."))
        (for-each (lambda (o)
                    (say (id (car o))
                         " -> "
                         (version-of (cdr o))
                         (if (same-major? (version-of (car o))
                                          (version-of (cdr o)))
                             ""
                             (string-append
                              "  (new major version: scm install "
                              (name-of (cdr o))
                              "@"
                              (version-of (cdr o))
                              ")"))))
                  old)
        0))

    (define (write-config-tables tables)
      (make-directory (config-dir))
      (write-file-bytes (config-file)
                        (string->utf8 (toml->string
                                       (append
                                        (remove
                                         (lambda (e)
                                           (string=? (car e) "repository"))
                                         (read-config))
                                        (if
                                         (null? tables)
                                         '()
                                         (list
                                          (cons "repository"
                                                (list->vector tables)))))))))

    (define (table-name t) (toml-ref t "name" ""))

    (define (repo-command args)
      (let-values (((args options) (parse-options args '("--key") '())))
        (cond ((or (null? args) (equal? args '("list")))
               (for-each (lambda (r)
                           (say (repository-name r)
                                "  "
                                (repository-url r)
                                (if (null? (repository-keys r))
                                    "  (no key: cannot be used)"
                                    (string-append
                                     "  key "
                                     (join (map key-id (repository-keys r))
                                           ", ")))))
                         (package-repositories))
               0)
              ((and (= (length args) 3) (string=? (car args) "add"))
               (let ((keys (filter-map (lambda (o)
                                         (and (eq? (car o) 'key) (cdr o)))
                                       options))
                     (name (cadr args)))
                 (when (null? keys)
                   (error
                    "a repository needs --key <public key>; ask its owner for it"))
                 (when
                     (any (lambda (t) (string=? (table-name t) name))
                          (config-tables))
                   (error "there is a repository of this name" name))
                 (let
                     ((r (make-repository
                          name
                          (if (local-url? (caddr args))
                              (absolute-path (caddr args))
                              (caddr args))
                          keys)))
                   ;; is it there, and signed with the key?
                   (read-index r 0)
                   (write-config-tables
                    (append (config-tables)
                            (list (list (cons "name" name)
                                        (cons "url" (repository-url r))
                                        (cons "keys" (list->vector keys))))))
                   (say "Added " name ".")
                   0)))
              ((and (= (length args) 2) (string=? (car args) "remove"))
               (let
                   ((keep (remove (lambda (t)
                                    (string=? (table-name t) (cadr args)))
                                  (config-tables))))
                 (when (= (length keep) (length (config-tables)))
                   (error "no such repository in" (config-file)))
                 (write-config-tables keep)
                 0))
              (else (usage-error)))))

    (define (ask-passphrase prompt)
      (or (get-environment-variable "SCM_PACKAGE_PASSPHRASE")
          (let ((s (console-read-password prompt)))
            (if (string? s) s (error "no passphrase given")))))

    (define (key-file-option options)
      (option options 'key-file (path (config-dir) "signing-key")))

    (define (old-keys options)
      (filter-map (lambda (o) (and (eq? (car o) 'old-key) (cdr o))) options))

    (define (to-option options)
      (or (option options 'to #f)
          (error "missing --to <repository directory>")))

    (define (publisher-command command args)
      (let-values
          (((args options)
            (parse-options args
                           '("--key-file" "--out" "--to" "--old-key")
                           '())))
        (case command
          ((keygen)
           (let* ((file (key-file-option options))
                  (_ (when (path-exists? file)
                       (error "the key file exists already" file)))
                  (p1 (ask-passphrase "New passphrase: "))
                  (p2 (ask-passphrase "Again: ")))
             (unless (string=? p1 p2) (error "the passphrases differ"))
             (let ((public (generate-signing-key file p1)))
               (say "Wrote " file ". Keep a copy offline; without it and its")
               (say "passphrase the repository cannot be changed any more.")
               (say "Public key " (key-id (base64-decode public)) ":")
               (say public)
               0)))
          ((build)
           (if (null? args)
               (usage-error)
               (begin
                 (for-each (lambda (dir)
                             (say (build-package dir
                                                 (option options 'out "."))))
                           args)
                 0)))
          ((publish)
           (if (null? args)
               (usage-error)
               (let ((to (to-option options))
                     (pass (ask-passphrase "Passphrase: ")))
                 (for-each (lambda (a)
                             (say "Published "
                                  (id (apply publish-package a to
                                             (key-file-option options)
                                             pass
                                             (old-keys options)))))
                           args)
                 0)))
          ((withdraw)
           (let
               ((parts (if (pair? args)
                           (string-split-char (car args) #\@)
                           '())))
             (if (not (= (length parts) 2))
                 (usage-error)
                 (begin
                   (withdraw-package (car parts)
                                     (cadr parts)
                                     (to-option options)
                                     (key-file-option options)
                                     (ask-passphrase "Passphrase: "))
                   (say "Withdrew " (car args) ".")
                   0))))
          (else (if (not (= (length args) 1))
                    (usage-error)
                    (let ((dir (car args)))
                      (unless (file-exists? (path dir "index"))
                        (error "there is no package index in" dir))
                      (say "Index "
                           (apply refresh-repository dir
                                  (key-file-option options)
                                  (ask-passphrase "Passphrase: ")
                                  (old-keys options))
                           ", valid until "
                           (iso-date valid-days))
                      0))))))

    (define (pkg-command args)
      "Syntax: (pkg-command args)
Library: (scm package)
Description: Runs `scm pkg` with the list of argument strings args and
  returns the exit code. See `scm pkg --help`.
Example:
  (pkg-command '(\"list\")) => 0"
      (run-command "pkg" args
                   (lambda ()
                     (let ((command (if (pair? args)
                                        (string->symbol (car args))
                                        'help))
                           (rest (if (pair? args) (cdr args) '())))
                       (case command
                         ((install) (install-command rest))
                         ((update) (update-command rest))
                         ((remove) (remove-command rest))
                         ((list outdated verify)
                          (let-values
                              (((more options)
                                (parse-options rest '("--dir") '())))
                            (let ((root (root-option options)))
                              (cond ((pair? more) (usage-error))
                                    ((eq? command 'list) (list-packages root))
                                    ((eq? command 'outdated)
                                     (show-outdated root))
                                    (else
                                     (let ((problems (verify-packages root)))
                                       (for-each say problems)
                                       (when (null? problems)
                                         (say
                                          "All installed packages are intact."))
                                       (if (null? problems) 0 1)))))))
                         ((search) (search-packages (join rest " ")))
                         ((info)
                          (if (= (length rest) 1)
                              (show-package (car rest))
                              (usage-error)))
                         ((repo) (repo-command rest))
                         ((keygen build publish withdraw refresh)
                          (publisher-command command rest))
                         ((help) (write-string usage) 0)
                         (else (usage-error)))))))))
