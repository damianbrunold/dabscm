;; Tests for (scm package): packages are built, published to repositories in
;; a temporary directory, installed, updated and removed; and indexes and
;; archives made to do harm are refused and change nothing.

(import (scheme base)
        (scheme eval)
        (scheme file)
        (scheme write)
        (srfi 1)
        (scm crypto)
        (except (scm fs) delete-file file-exists?)
        (scm module)
        (scm package)
        (scm string)
        (scm test)
        (scm zip))

(test-runner-factory scm-test-runner)
(test-begin "scm package")

(define base (mktempdir '(prefix . "scm-package-test")))
(define (in . parts) (apply join-path base parts))

(define (write-text file text)
  (make-directory (directory-name file))
  (call-with-output-file file (lambda (p) (write-string text p))))

(define (read-bytes file)
  (call-with-port (open-binary-input-file file)
    (lambda (p)
      (let ((bv (read-bytevector 10000000 p)))
        (if (eof-object? bv) (bytevector) bv)))))

(define (write-bytes file bytes)
  (call-with-port (open-binary-output-file file)
    (lambda (p) (write-bytevector bytes p))))

(define (text x)
  (let ((o (open-output-string)))
    (write x o)
    (get-output-string o)))

;; the message of the error thunk raises, or #f
(define (message-of thunk)
  (guard (e ((error-object? e) (error-object-message e))
            (else "?"))
    (thunk)
    #f))

(define (fails-with? part thunk)
  (let ((m (message-of thunk)))
    (if (and m (string-contains-from m part 0))
        #t
        (begin
          (display "    message: ")
          (write m)
          (newline)
          #f))))

;; --- sources -----------------------------------------------------------------

;; libs: ((name-parts import-set ... value) ...): a library exporting value-of-<file>
(define (source! name version deps libs)
  (let ((dir (in "src" name)))
    (when (directory-exists? dir) (delete-directory dir))
    (write-text (join-path dir "package.scm")
                (text `(package (name ,name)
                                (version ,version)
                                (description ,(string-append "Test " name))
                                (depends ,@deps)
                                (libraries ,@(map car libs)))))
    (write-text (join-path dir "README.md") "# read me\n")
    (for-each (lambda (l)
                (write-text (join-path dir "lib"
                                       (string-append
                                        (string-replace-all
                                         (symbol->string (caar l))
                                         "/"
                                         "-")
                                        (apply
                                         string-append
                                         (map
                                          (lambda (p)
                                            (string-append
                                             "-"
                                             (symbol->string p)))
                                          (cdar l)))
                                        ".sld"))
                            (text `(define-library
                                    ,(car l)
                                    (import (scheme base) ,@(cadr l))
                                    (export ,(caddr l))
                                    (begin
                                     (define (,(caddr l)) ,(cadddr l)))))))
              libs)
    dir))

(define key-file (in "signing-key"))
(define public (generate-signing-key key-file "secret"))
(define site (in "site"))

(define (release! name version deps libs)
  (publish-package (build-package (source! name version deps libs)
                                  (in "dist"))
                   site
                   key-file
                   "secret"))

(define repo (make-repository "test" site (list public)))
(define-syntax with-repos
  (syntax-rules ()
    ((_ repos body ...) (package-repositories repos (lambda () body ...)))))

(define root (in "root"))
(define (versions r)
  (map (lambda (p) (cons (package-field p 'name) (package-field p 'version)))
       (installed-packages r)))
(define (actions changes)
  (map (lambda (c)
         (list (car c)
               (package-field (cadr c) 'name)
               (package-field (cadr c) 'version)))
       changes))

;; --- keys --------------------------------------------------------------------

(test-equal public (signing-key-public key-file))
(test-assert "a key file is not overwritten"
             (fails-with? "exists already"
                          (lambda () (generate-signing-key key-file "x"))))
(test-assert "the private key is not readable in the file"
             (not (string-contains-from (utf8->string (read-bytes key-file))
                                        "MIG"
                                        0)))

;; --- building ----------------------------------------------------------------

;; README.md, docs and examples are installed below lib/<package>
(let
    ((dir (source! "documented" "1.0.0"
                   '()
                   '(((documented) () documented "yes")))))
  (write-text (join-path dir "docs" "tutorial.md") "# learn\n")
  (write-text (join-path dir "docs" "images" "a.txt") "picture\n")
  (write-text (join-path dir "examples" "show.scm") "(display 1)\n")
  (write-text (join-path dir "tests" "test.scm") "(display 2)\n")
  (publish-package (build-package dir (in "dist"))
                   (in "docsite")
                   key-file
                   "secret")
  (with-repos (list (make-repository "test" (in "docsite") (list public)))
    (install-packages (in "docroot") '("documented")))
  (let
      ((there? (lambda parts
                 (file-exists? (apply in "docroot" "lib" "documented"
                                      parts)))))
    (test-equal '(#t #t #t #t #f)
                (list (there? "README.md")
                      (there? "docs" "tutorial.md")
                      (there? "docs" "images" "a.txt")
                      (there? "examples" "show.scm")
                      (there? "tests" "test.scm"))))
  (test-equal '() (verify-packages (in "docroot"))))

(define geo-libs '(((pkgt geo) () geo "geo 1.0.0")))
(release! "geo" "1.0.0" '() geo-libs)
(release! "maps" "1.0.0"
          '(("geo" "1.0.0"))
          '(((pkgt maps) ((pkgt geo)) maps (list "maps" (geo)))
            ((pkgt maps util) () util 1)))

(test-assert "the same sources give the same archive"
             (let ((a (read-bytes (in "dist" "geo-1.0.0.slz"))))
               (build-package (in "src" "geo") (in "dist2"))
               (equal? a (read-bytes (in "dist2" "geo-1.0.0.slz")))))

(test-assert "a published version does not change"
             (fails-with? "published already"
                          (lambda () (release! "geo" "1.0.0" '() geo-libs))))
(test-assert "a wrong passphrase"
             (fails-with? "wrong passphrase"
                          (lambda ()
                            (refresh-repository site key-file "guess"))))
(define (build-fails? part name deps libs)
  (fails-with? part
               (lambda ()
                 (build-package (source! name "1.0.0" deps libs)
                                (in "dist")))))
(test-assert "a built-in library"
             (build-fails? "built into" "bad" '() '(((scm uri) () f 1))))
(test-assert "%primitive"
             (build-fails? "%primitive" "bad"
                           '()
                           '(((pkgt bad) () f (%primitive "car")))))
(test-assert "an undeclared dependency"
             (build-fails? "imports (pkgt geo)" "bad"
                           '()
                           '(((pkgt bad) ((pkgt geo)) f 1))))
(test-assert "an unlisted library"
             (begin
               (source! "bad" "1.0.0" '() '(((pkgt bad) () f 1)))
               (write-text (in "src" "bad" "lib" "pkgt-other.sld") "()")
               (fails-with? "not those of its libraries"
                            (lambda ()
                              (build-package (in "src" "bad") (in "dist"))))))

;; --- install -----------------------------------------------------------------

(with-repos (list repo)
  (test-equal "dry run"
              '((install "geo" "1.0.0") (install "maps" "1.0.0"))
              (actions (install-packages root '("maps") '(dry-run . #t))))
  (test-equal '() (versions root))
  (test-equal '((install "geo" "1.0.0") (install "maps" "1.0.0"))
              (actions (install-packages root '("maps"))))
  (test-equal '(("geo" . "1.0.0") ("maps" . "1.0.0")) (versions root))
  (test-equal "installing again" '() (install-packages root '("maps")))
  (test-equal '() (verify-packages root))
  (test-assert "other files go below the package's name"
               (file-exists? (join-path root "lib" "geo" "README.md")))
  (test-assert "unknown package"
               (fails-with? "no such package"
                            (lambda () (install-packages root '("nothing")))))
  (test-assert "unknown version"
               (fails-with? "no version"
                            (lambda ()
                              (install-packages root '("geo@1.5.0")))))
  (test-assert "a built-in library"
               (fails-with? "built in"
                            (lambda ()
                              (install-packages root '("(scm uri)")))))
  (test-equal "a library's package"
              '((install "geo" "1.0.0"))
              (actions (install-packages (in "root2") '("(pkgt geo)")))))

;; the libraries are found, after everything else
(define old-package-path (package-search-path))
(package-search-path! (list (join-path root "lib")))
;; (at run time: the library does not exist when this program is compiled)
(test-equal '("maps" "geo 1.0.0")
            (eval '(maps) (environment '(scheme base) '(pkgt maps))))
(package-search-path! old-package-path)

;; --- update ------------------------------------------------------------------

(release! "geo" "1.2.0" '() '(((pkgt geo) () geo "geo 1.2.0")))
(release! "geo" "1.10.0" '() '(((pkgt geo) () geo "geo 1.10.0")))
(release! "geo" "2.0.0" '() '(((pkgt geo) () geo "geo 2.0.0")))

(with-repos (list repo)
  (test-equal "installing something keeps the other versions"
              '()
              (install-packages root '("maps")))
  (test-equal "update within the major version"
              '((update "geo" "1.10.0"))
              (actions (update-packages root '())))
  (test-equal '() (update-packages root '()))
  (test-equal "a version asked for"
              '((downgrade "geo" "1.2.0"))
              (actions (install-packages root '("geo@1.2.0"))))
  (test-assert "a version a dependent cannot use"
               (fails-with? "no version"
                            (lambda ()
                              (install-packages root '("geo@2.0.0")))))
  (test-equal '(("geo" . "1.2.0") ("maps" . "1.0.0")) (versions root))
  (withdraw-package "geo" "1.10.0" site key-file "secret")
  (test-equal "withdrawn versions are not chosen"
              '()
              (update-packages root '()))
  (test-equal '((install "geo" "2.0.0"))
              (actions (install-packages (in "root3") '("geo"))))
  ;; a dependency's update comes along
  (release! "maps" "1.1.0"
            '(("geo" "1.3.0"))
            '(((pkgt maps) ((pkgt geo)) maps 1)))
  (release! "geo" "1.11.0" '() geo-libs)
  (test-equal '((update "geo" "1.11.0") (update "maps" "1.1.0"))
              (actions (update-packages root '("maps")))))

;; --- lock file ---------------------------------------------------------------

(define vendor (in "vendor"))
(with-repos (list repo)
  (make-directory vendor)
  (copy-file (join-path root "packages.lock")
             (join-path vendor "packages.lock"))
  (restore-packages vendor)
  (test-equal (versions root) (versions vendor))
  (test-equal '() (verify-packages vendor))
  (test-equal "the lock file stays as it was"
              (read-bytes (join-path root "packages.lock"))
              (read-bytes (join-path vendor "packages.lock"))))

(define (damage! file)
  (let ((bytes (bytevector-copy (read-bytes file))))
    (let ((i (quotient (bytevector-length bytes) 2)))
      (bytevector-u8-set! bytes i
                          (modulo (+ 1 (bytevector-u8-ref bytes i)) 256)))
    (write-bytes file bytes)))

(write-text (join-path vendor "lib" "pkgt-geo.sld") "changed")
(write-text (join-path vendor "lib" "extra.sld") "added")
(test-equal 2 (length (verify-packages vendor)))
(with-repos (list repo)
  (damage! (join-path vendor "archives" "geo-1.11.0.slz"))
  (restore-packages vendor)
  (test-equal "damaged files are fetched again" '() (verify-packages vendor)))

;; --- interrupted changes -----------------------------------------------------

(with-repos (list repo)
  ;; between moving lib away and writing the lock file
  (move-directory (join-path vendor "lib") (join-path vendor "lib.old"))
  (write-text (join-path vendor "lib" "half.sld") "()")
  (write-text (join-path vendor "lib.new" "half.sld") "()")
  (test-equal '() (update-packages vendor '() '(dry-run . #t)))
  (test-equal "undone" '() (verify-packages vendor))
  ;; after writing the lock file
  (write-text (join-path vendor "lib.old" "old.sld") "()")
  (update-packages vendor '() '(dry-run . #t))
  (test-assert "finished"
               (not (directory-exists? (join-path vendor "lib.old"))))
  (test-equal '() (verify-packages vendor)))

;; --- remove ------------------------------------------------------------------

(with-repos (list repo)
  (test-assert "still needed"
               (fails-with? "needed by maps"
                            (lambda () (remove-packages root '("geo")))))
  (test-assert "not installed"
               (fails-with? "not installed"
                            (lambda () (remove-packages root '("nothing")))))
  (test-equal "geo was asked for too, so it stays"
              '((remove "maps" "1.1.0"))
              (actions (remove-packages root '("maps"))))
  (install-packages (in "root4") '("maps"))
  (test-equal "what nobody needs any more goes too"
              '((remove "geo" "1.11.0") (remove "maps" "1.1.0"))
              (actions (remove-packages (in "root4") '("maps"))))
  (test-equal '() (versions (in "root4"))))

;; --- attacks -----------------------------------------------------------------

(define attacker (ecdsa-generate-keypair 'p256))
(define keys (ecdsa-generate-keypair 'p256))
(define evil (in "evil"))
(define evil-repo
  (make-repository "evil" evil (list (base64-encode (car keys)))))
(define victim (in "victim"))

(define (key-id pub) (substring (bytevector->hex (sha256-hash pub)) 0 16))

(define (write-index! signer serial expires packages)
  (let
      ((body (string->utf8 (text `(package-index (format 1)
                                                 (serial ,serial)
                                                 (expires ,expires)
                                                 (packages ,@packages))))))
    (make-directory (join-path evil "packages"))
    (write-bytes (join-path evil "index")
                 (bytevector-append (string->utf8
                                     (string-append
                                      "dabscm-package-index 1\nsignature "
                                      (key-id (car keys))
                                      " "
                                      (base64-encode
                                       (ecdsa-sign (cadr signer) body))
                                      "\n\n"))
                                    body))))

;; an archive with these entries, (name . text), and its package description
;; for the index
(define (evil-package! name libs entries)
  (let* ((p `(package (name ,name) (version "1.0.0") (libraries ,@libs)))
         (file (join-path evil "packages" (string-append name "-1.0.0.slz"))))
    (make-directory (join-path evil "packages"))
    (call-with-output-zip file
      (lambda (zip)
        (for-each (lambda (e)
                    (let ((port (zip-add-binary-entry zip (car e))))
                      (write-bytevector (string->utf8 (cdr e)) port)
                      (flush-output-port port)))
                  (cons (cons "package.scm" (text p)) entries))))
    (append p
            `((size ,(file-size file))
              (sha256 ,(bytevector->hex (sha256-hash (read-bytes file))))))))

(define (lib-text name) (text `(define-library ,name (import (scheme base)))))
(define good
  (evil-package! "good" '((good)) `(("good.sld" . ,(lib-text '(good))))))
(define later "2999-01-01T00:00:00Z")

;; Is installing name refused with this message, and nothing changed?
(define (refused? part name)
  (let ((before (read-bytes (join-path victim "packages.lock"))))
    (and (fails-with? part
                      (lambda ()
                        (with-repos (list evil-repo)
                          (install-packages victim (list name)))))
         (equal? before (read-bytes (join-path victim "packages.lock")))
         (null? (verify-packages victim))
         (not (directory-exists? (join-path victim "lib.new"))))))

(write-index! keys 10 later (list good))
(with-repos (list evil-repo) (install-packages victim '("good")))
(test-equal '(("good" . "1.0.0")) (versions victim))

(define other
  (evil-package! "other" '((other)) `(("other.sld" . ,(lib-text '(other))))))

(write-index! attacker 11 later (list good other))
(test-assert "signed with another key" (refused? "signature" "other"))
(write-index! keys 11 later (list good other))
(damage! (join-path evil "index"))
(test-assert "a changed index" (refused? "signature" "other"))
(write-index! keys 9 later (list good other))
(test-assert "an older index" (refused? "older" "other"))
(write-text (join-path evil "index") "nothing\n\n()")
(test-assert "not an index" (refused? "not a package index" "other"))

(write-index! keys 12 later (list good other))
(define other-file (join-path evil "packages" "other-1.0.0.slz"))
(define other-bytes (read-bytes other-file))
(damage! other-file)
(test-assert "a changed archive" (refused? "not the one" "other"))
(write-bytes other-file (bytevector-append other-bytes (bytevector 0)))
(test-assert "a longer archive" (refused? "not the one" "other"))
(write-bytes other-file other-bytes)

(test-assert "a repository without a key"
             (fails-with? "no public key"
                          (lambda ()
                            (read-repository
                             (make-repository "x" evil '())))))

(define (evil-refused? part name libs entries)
  (write-index! keys 13 later (list good (evil-package! name libs entries)))
  (refused? part name))

(define ok (cons "bad.sld" (lib-text '(bad))))
(for-each (lambda (entry)
            (test-assert entry
                         (evil-refused? "may not have" "bad"
                                        '((bad))
                                        (list ok (cons entry "x")))))
          '("../escape.sld" "/escape.sld" "bad/../../escape" "bad/.hidden"
            "bad\\..\\escape" "other/file" "script.sh" "bad/nul.txt"
            "c:x.sld"))
(test-assert "nothing got out" (not (file-exists? (in "escape.sld"))))
(test-assert "names that differ in case only"
             (evil-refused? "file twice" "bad"
                            '((bad))
                            (list ok '("bad/a" . "1") '("bad/A" . "2"))))
(test-assert "a library that is not declared"
             (evil-refused? "not those" "bad"
                            '((bad))
                            (list ok '("good-too.sld" . "()"))))
(test-assert "a built-in library"
             (evil-refused? "built into" "bad"
                            '((scm yaml))
                            (list (cons "scm-yaml.sld"
                                        (lib-text '(scm yaml))))))
(test-assert "a (scm ...) library of another repository"
             (evil-refused? "may provide" "bad"
                            '((scm nothing))
                            (list (cons "scm-nothing.sld"
                                        (lib-text '(scm nothing))))))
(test-assert "a library of another package"
             (evil-refused? "same file" "bad"
                            '((good))
                            (list (cons "good.sld" (lib-text '(good))))))
(test-assert "the index describes something else"
             (begin
               (evil-package! "other" '((else)) `(("else.sld" . "()")))
               (let* ((file (read-bytes other-file)))
                 (write-index! keys 14 later
                               (list good
                                     `(package
                                       (name "other")
                                       (version "1.0.0")
                                       (libraries (other))
                                       (size ,(bytevector-length file))
                                       (sha256
                                        ,(bytevector->hex
                                          (sha256-hash file))))))
                 (refused? "does not have the package" "other"))))

;; a megabyte of zeros packs to about a kilobyte
(test-assert "an archive that unpacks to too much"
             (let ((zeros (make-string 1000000 #\0)))
               (evil-refused? "too much" "bad"
                              '((bad))
                              (cons ok
                                    (map
                                     (lambda (i)
                                       (cons
                                        (string-append "bad/z"
                                                       (number->string i))
                                        zeros))
                                     (iota 210))))))

;; the same name in two repositories
(write-index! keys 15 later
              (list good
                    (evil-package! "geo" '((geo)) `(("geo.sld" . "()")))))
(with-repos (list repo evil-repo)
  (test-assert "ambiguous"
               (fails-with? "more than one"
                            (lambda ()
                              (install-packages (in "root5") '("geo")))))
  (test-equal '((install "geo" "2.0.0"))
              (actions (install-packages (in "root5")
                                         '("geo")
                                         '(repo . "test"))))
  (test-assert "an installed package keeps its repository"
               (fails-with? "remove it first"
                            (lambda ()
                              (install-packages (in "root5")
                                                '("geo")
                                                '(repo . "evil")))))
  (test-equal "also when updating" '() (update-packages (in "root5") '())))

(for-each (lambda (url)
            (test-assert url
                         (fails-with? "https"
                                      (lambda ()
                                        (make-repository "x" url '())))))
          '("http://example.com/" "ftp://example.com/"
            "http://localhost.example.com/"))

;; an expired index warns, but works
(write-index! keys 16 "2001-01-01T00:00:00Z" (list good))
(test-assert "expired"
             (let ((err (open-output-string)))
               (parameterize ((current-error-port err))
                 (read-repository evil-repo))
               (string-contains-from (get-output-string err) "expired" 0)))

;; --- a new key ---------------------------------------------------------------

(define key-file2 (in "signing-key2"))
(define public2 (generate-signing-key key-file2 "secret2"))
(test-assert "the old key must be named"
             (fails-with? "signature"
                          (lambda ()
                            (refresh-repository site key-file2 "secret2"))))
(refresh-repository site key-file2 "secret2" public)
(test-assert "the old key is not enough any more"
             (fails-with? "signature" (lambda () (read-repository repo))))
(test-assert "one of the known keys is enough"
             (pair? (read-repository (make-repository
                                      "test"
                                      site
                                      (list public public2)))))

;; --- the default repository ----------------------------------------------------

;; its active key and the reserve key; scm pkg repo list shows their ids
(let* ((out (open-output-string))
       (code (parameterize ((current-output-port out))
               (pkg-command '("repo" "list"))))
       (listed (get-output-string out)))
  (test-equal 0 code)
  (for-each (lambda (id) (test-assert id (string-contains-from listed id 0)))
            '("e41be09cd98d1022" "66a825ef7cb92f0f")))

;; when its server cannot be reached, the error names SCM_PACKAGE_URL
(define (unreachable-irritants name)
  (guard (e ((error-object? e) (error-object-irritants e)))
    (read-repository (make-repository name "http://127.0.0.1:1"
                                      (list public)))
    'reached))
(test-assert "a hint for the default repository"
             (let ((irritants (unreachable-irritants "dabscm")))
               (and (= 2 (length irritants))
                    (string-contains-from (cadr irritants)
                                          "SCM_PACKAGE_URL"
                                          0))))
(test-equal "no hint for others"
            '("http://127.0.0.1:1/index")
            (unreachable-irritants "mine"))

(delete-directory base)
(test-end "scm package")
