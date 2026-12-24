;; (scm rpm) — a pure-Scheme writer for RPM packages (format version 4, as
;; RHEL, AlmaLinux and Fedora install them): lead, signature header, header
;; and a gzip-compressed cpio payload. No rpmbuild, so packages build on
;; Linux and native Windows alike and the bytes are reproducible.
;;
;; The files are entries (name mode content) as in (scm deb): name is the
;; path without a leading "/" (directories end in "/"), mode an integer
;; (#o755), content a bytevector (#f for a directory). Everything belongs
;; to root:root and one mtime is used for all entries and the build time.
;;
;; Packages are not signed; they carry digests (SHA-256 of the files, the
;; header and the payload) that rpm checks. rpmsign can sign a finished file.

(define-library (scm rpm)
  (export cpio-bytevector
          rpm-arch
          rpm-bytevector
          rpm-file-name)
  (import (scheme base)
          (scheme char)
          (srfi 1)
          (srfi 13)
          (srfi 95)
          (scm compression)
          (scm crypto)
          (scm deb))
  (begin

    ;; --- byte helpers -------------------------------------------------------

    ;; n as size big-endian bytes; negative numbers in two's complement
    (define (write-int n size port)
      (let loop ((shift (expt 256 (- size 1))))
        (when (>= shift 1)
          (write-u8 (modulo (floor-quotient n shift) 256) port)
          (loop (quotient shift 256)))))

    (define (write-zeros n port)
      (when (> n 0) (write-bytevector (make-bytevector n 0) port)))

    ;; bytes missing from n to a multiple of size
    (define (padding n size) (modulo (- n) size))

    (define (call-with-bytes proc)
      (let ((port (open-output-bytevector)))
        (proc port)
        (get-output-bytevector port)))

    (define (dir-entry? e) (string-suffix? "/" (entry-name e)))

    ;; the path without the "/" at the end of directory names
    (define (entry-path e)
      (let ((name (entry-name e)))
        (if (dir-entry? e)
            (substring name 0 (- (string-length name) 1))
            name)))

    ;; the mode with the file type, as in stat
    (define (full-mode e)
      (+ (if (dir-entry? e) #o040000 #o100000) (entry-mode e)))

    (define (entry-size e)
      (if (dir-entry? e) 0 (bytevector-length (entry-content e))))

    ;; --- cpio ---------------------------------------------------------------

    (define (hex8 n)
      (let ((s (number->string n 16)))
        (string-append (make-string (- 8 (string-length s)) #\0) s)))

    (define (write-cpio-member name inode mode nlink mtime content port)
      (let* ((name-bytes (string->utf8 name))
             (name-size (+ (bytevector-length name-bytes) 1))
             (size (if content (bytevector-length content) 0)))
        (write-bytevector (string->utf8
                           (apply string-append "070701"
                                  (map hex8
                                       ;; uid, gid, device and check sum fields are 0
                                       (list inode mode 0 0 nlink mtime size 0
                                             0 0 0 name-size 0))))
                          port)
        (write-bytevector name-bytes port)
        (write-zeros (+ 1 (padding (+ 110 name-size) 4)) port)
        (when content
          (write-bytevector content port)
          (write-zeros (padding size 4) port))))

    (define (cpio-bytevector entries mtime)
      "Syntax: (cpio-bytevector entries mtime)
Library: (scm rpm)
Description: An uncompressed cpio archive (format newc, the payload of an
  .rpm) of entries (name mode content) as a bytevector: names get a \"./\"
  prefix, owner root, every entry with mtime (seconds since the epoch).
  Entries are written in the given order.
Example:
  (bytevector-length (cpio-bytevector (list (list \"a.txt\" #o644 (string->utf8 \"hi\"))) 0))
  => 248"
      (call-with-bytes (lambda (port)
                         (let loop ((es entries) (inode 1))
                           (unless (null? es)
                             (let ((e (car es)))
                               (write-cpio-member
                                (string-append "./" (entry-path e))
                                inode
                                (full-mode e)
                                (if (dir-entry? e) 2 1)
                                mtime
                                (and (not (dir-entry? e)) (entry-content e))
                                port))
                             (loop (cdr es) (+ inode 1))))
                         (write-cpio-member "TRAILER!!!" 0 0 1 0 #f port))))

    ;; --- headers ------------------------------------------------------------

    ;; A tag is (number type value); the value of the numeric types and of
    ;; string-array is a list, of string and i18n a string, of bin a
    ;; bytevector.
    (define (type-code type)
      (case type
        ((int16) 3)
        ((int32) 4)
        ((string) 6)
        ((bin) 7)
        ((string-array) 8)
        ((i18n) 9)
        (else (error "rpm: unknown header type" type))))

    (define (write-c-string s port)
      (write-bytevector (string->utf8 s) port)
      (write-u8 0 port))

    ;; A header structure: region is the tag (62 signature, 63 header) that
    ;; marks its entries as the ones covered by digests.
    (define (header-bytevector region tags)
      (let* ((tags (sort tags (lambda (a b) (< (car a) (car b)))))
             (count (+ (length tags) 1))
             (index (open-output-bytevector))
             (data (open-output-bytevector))
             (size 0))
        (define (add-index! tag type offset n)
          (write-int tag 4 index)
          (write-int type 4 index)
          (write-int offset 4 index)
          (write-int n 4 index))
        (define (add! tag type value)
          (let* ((align (case type
                          ((int16) 2)
                          ((int32) 4)
                          (else 1)))
                 (pad (padding size align))
                 (bytes (call-with-bytes
                            (lambda (port)
                              (case type
                                ((int16)
                                 (for-each (lambda (n) (write-int n 2 port))
                                           value))
                                ((int32)
                                 (for-each (lambda (n) (write-int n 4 port))
                                           value))
                                ((string-array)
                                 (for-each
                                  (lambda (s) (write-c-string s port))
                                  value))
                                ((bin) (write-bytevector value port))
                                (else (write-c-string value port)))))))
            (write-zeros pad data)
            (add-index! tag
                        (type-code type)
                        (+ size pad)
                        (case type
                          ((string i18n) 1)
                          ((bin) (bytevector-length value))
                          (else (length value))))
            (write-bytevector bytes data)
            (set! size (+ size pad (bytevector-length bytes)))))
        ;; the tags first, to know where the region's trailer goes
        (for-each (lambda (t) (apply add! t)) tags)
        (call-with-bytes (lambda (port)
                           (write-bytevector
                            (bytevector #x8e #xad #xe8 1 0 0 0 0)
                            port)
                           (write-int count 4 port)
                           (write-int (+ size 16) 4 port)
                           (for-each (lambda (n) (write-int n 4 port))
                                     (list region 7 size 16))
                           (write-bytevector (get-output-bytevector index)
                                             port)
                           (write-bytevector (get-output-bytevector data)
                                             port)
                           (for-each (lambda (n) (write-int n 4 port))
                                     (list region 7 (* -16 count) 16))))))

    ;; --- dependencies -------------------------------------------------------

    (define flag-less 2)
    (define flag-greater 4)
    (define flag-equal 8)
    (define flag-script-pre 512)
    (define flag-rpmlib 16777216)

    (define (split-blanks s) (string-tokenize s))

    ;; "curl", "glibc >= 2.31" or "(a or b)" -> (name flags version)
    (define (parse-dependency s extra)
      (let ((words (split-blanks s)))
        (cond ((null? words) (error "rpm: empty dependency"))
              ((string-prefix? "(" (car words))
               (list (string-join words " ") extra ""))
              ((= (length words) 1) (list (car words) extra ""))
              ((= (length words) 3)
               (list (car words)
                     (+ extra
                        (let ((op (cadr words)))
                          (cond ((string=? op "=") flag-equal)
                                ((string=? op "<") flag-less)
                                ((string=? op ">") flag-greater)
                                ((string=? op "<=") (+ flag-less flag-equal))
                                ((string=? op ">=")
                                 (+ flag-greater flag-equal))
                                (else (error "rpm: unknown comparison" s)))))
                     (caddr words)))
              (else (error
                     "rpm: a dependency is \"name\", \"name >= version\" or \"(a or b)\""
                     s)))))

    (define (sort-dependencies deps)
      (sort deps
            (lambda (a b)
              (or (string<? (car a) (car b))
                  (and (string=? (car a) (car b)) (< (cadr a) (cadr b)))))))

    ;; the three parallel arrays of a kind of dependency, no tags for none
    (define (dependency-tags deps name-tag flags-tag version-tag)
      (if (null? deps)
          '()
          (let ((deps (sort-dependencies deps)))
            (list (list name-tag 'string-array (map car deps))
                  (list flags-tag 'int32 (map cadr deps))
                  (list version-tag 'string-array (map caddr deps))))))

    ;; --- directories --------------------------------------------------------

    ;; Directories of the system (packages filesystem, systemd, httpd, ...).
    ;; A package that lists one of them with another mode than its owner
    ;; does not install, so missing parents among these are not added.
    (define shared-dirs
      '("bin/" "boot/" "dev/" "etc/" "etc/cron.d/" "etc/cron.daily/"
        "etc/default/" "etc/httpd/" "etc/httpd/conf.d/" "etc/ld.so.conf.d/"
        "etc/logrotate.d/" "etc/nginx/" "etc/nginx/conf.d/" "etc/pki/"
        "etc/profile.d/" "etc/skel/" "etc/sudoers.d/" "etc/sysconfig/"
        "etc/sysctl.d/" "etc/systemd/" "etc/systemd/system/"
        "etc/systemd/user/" "etc/tmpfiles.d/" "etc/xdg/" "home/" "lib/"
        "lib64/" "media/" "mnt/" "opt/" "proc/" "root/" "run/" "sbin/" "srv/"
        "sys/" "tmp/" "usr/" "usr/bin/" "usr/games/" "usr/include/" "usr/lib/"
        "usr/lib/firewalld/" "usr/lib/firewalld/services/" "usr/lib/sysctl.d/"
        "usr/lib/systemd/" "usr/lib/systemd/system/" "usr/lib/systemd/user/"
        "usr/lib/sysusers.d/" "usr/lib/tmpfiles.d/" "usr/lib/udev/"
        "usr/lib/udev/rules.d/" "usr/lib64/" "usr/libexec/" "usr/local/"
        "usr/local/bin/" "usr/local/etc/" "usr/local/lib/" "usr/local/sbin/"
        "usr/local/share/" "usr/sbin/" "usr/share/" "usr/share/applications/"
        "usr/share/bash-completion/" "usr/share/bash-completion/completions/"
        "usr/share/doc/" "usr/share/fonts/" "usr/share/icons/"
        "usr/share/info/" "usr/share/licenses/" "usr/share/locale/"
        "usr/share/man/" "usr/share/metainfo/" "usr/share/mime/"
        "usr/share/mime/packages/" "usr/share/pixmaps/" "usr/share/zsh/"
        "usr/share/zsh/site-functions/" "usr/src/" "var/" "var/cache/"
        "var/lib/" "var/log/" "var/opt/" "var/spool/" "var/tmp/" "var/www/"
        "var/www/html/"))

    (define (shared-dir? name)
      (or (member name shared-dirs)
          (string-prefix? "usr/share/icons/hicolor/" name)
          (string-prefix? "usr/share/man/man" name)))

    ;; entries with their missing parent directories, except the shared ones
    (define (package-entries entries)
      (let ((given (length entries)))
        (sort (let* ((all (add-parent-dirs entries))
                     (added (- (length all) given)))
                ;; add-parent-dirs puts the added ones first
                (append (remove (lambda (e) (shared-dir? (entry-name e)))
                                (take all added))
                        (drop all added)))
              (lambda (a b) (string<? (entry-path a) (entry-path b))))))

    ;; --- names --------------------------------------------------------------

    (define (rpm-arch arch)
      "Syntax: (rpm-arch arch)
Library: (scm rpm)
Description: The RPM name of a Debian architecture (all, amd64, arm64,
  i386, armhf, riscv64); other names are returned unchanged.
Example:
  (rpm-arch \"amd64\") => \"x86_64\"
  (rpm-arch \"all\") => \"noarch\""
      (let
          ((e (assoc arch
                     '(("all" . "noarch")
                       ("amd64" . "x86_64")
                       ("arm64" . "aarch64")
                       ("i386" . "i686")
                       ("armhf" . "armv7hl")))))
        (if e (cdr e) arch)))

    (define (info-ref info key . default)
      (let ((e (assq key info)))
        (cond (e (cdr e))
              ((pair? default) (car default))
              (else (error "rpm: missing in the package description" key)))))

    ;; Checks the characters: a "-" separates name, version and release.
    (define (checked info key default)
      (let ((s (if default (info-ref info key default) (info-ref info key)))
            (allowed (if (eq? key 'name) "-._+" "._+~^")))
        (unless
            (and (> (string-length s) 0)
                 (every (lambda (c)
                          (or (and (char<? c #\x7f)
                                   (or (char-alphabetic? c)
                                       (char-numeric? c)))
                              (string-index allowed c)))
                        (string->list s)))
          (error (string-append "rpm: invalid "
                                (symbol->string key)
                                " (letters, digits and "
                                allowed
                                ")")
                 s))
        s))

    (define (rpm-file-name info)
      "Syntax: (rpm-file-name info)
Library: (scm rpm)
Description: The usual file name <name>-<version>-<release>.<arch>.rpm of
  the package described by info (see rpm-bytevector).
Example:
  (rpm-file-name '((name . \"hello\") (version . \"1.2\") (arch . \"amd64\")))
  => \"hello-1.2-1.x86_64.rpm\""
      (string-append (checked info 'name #f)
                     "-"
                     (checked info 'version #f)
                     "-"
                     (checked info 'release "1")
                     "."
                     (rpm-arch (info-ref info 'arch))
                     ".rpm"))

    ;; --- the package --------------------------------------------------------

    ;; key, tag of the script, tag of its interpreter, dependency flag
    (define scripts
      '((pre 1023 1085 512)
        (post 1024 1086 1024)
        (preun 1025 1087 2048)
        (postun 1026 1088 4096)
        (posttrans 1152 1154 32)))

    (define (lead name arch)
      (let ((bv (make-bytevector 96 0))
            (bytes (string->utf8 name)))
        (bytevector-copy! bv 0 (bytevector #xed #xab #xee #xdb 3 0))
        (bytevector-u8-set! bv 9
                            (cond ((string=? arch "x86_64") 1)
                                  ((string=? arch "aarch64") 19)
                                  (else 0)))
        (bytevector-copy! bv 10 bytes 0 (min 65 (bytevector-length bytes)))
        (bytevector-u8-set! bv 77 1) ; Linux
        (bytevector-u8-set! bv 79 5) ; a signature header follows
        bv))

    ;; "./usr/bin/x" is stored as directory "/usr/bin/" and base name "x"
    (define (split-path path)
      (let ((i (string-index-right path #\/)))
        (if i
            (cons (string-append "/" (substring path 0 (+ i 1)))
                  (substring path (+ i 1) (string-length path)))
            (cons "/" path))))

    ;; items are sorted, equal ones follow each other
    (define (unique-sorted items)
      (let loop ((l items) (acc '()))
        (cond ((null? l) (reverse acc))
              ((and (pair? acc) (string=? (car l) (car acc)))
               (loop (cdr l) acc))
              (else (loop (cdr l) (cons (car l) acc))))))

    (define (index-in vec s)
      (let loop ((lo 0)
                 (hi (- (vector-length vec) 1)))
        (let* ((mid (quotient (+ lo hi) 2))
               (x (vector-ref vec mid)))
          (cond ((string=? x s) mid)
                ((string<? x s) (loop (+ mid 1) hi))
                (else (loop lo (- mid 1)))))))

    (define (file-tags entries mtime config-files)
      (if (null? entries)
          '()
          (let* ((n (length entries))
                 (same (lambda (x) (make-list n x)))
                 (paths (map (lambda (e) (split-path (entry-path e)))
                             entries))
                 (dirs (unique-sorted (sort (map car paths) string<?)))
                 (dir-vector (list->vector dirs)))
            (list (list 1028 'int32 (map entry-size entries))
                  (list 1030 'int16 (map full-mode entries))
                  (list 1033 'int16 (same 0)) ; device numbers
                  (list 1034 'int32 (same mtime))
                  (list 1035
                        'string-array
                        (map (lambda (e)
                               (if (dir-entry? e)
                                   ""
                                   (bytevector->hex
                                    (sha256-hash (entry-content e)))))
                             entries))
                  (list 1036 'string-array (same "")) ; link targets
                  (list 1037
                        'int32
                        (map (lambda (e)
                               ;; %config(noreplace)
                               (if (member (entry-name e) config-files) 17 0))
                             entries))
                  (list 1039 'string-array (same "root"))
                  (list 1040 'string-array (same "root"))
                  (list 1045 'int32 (same -1)) ; verify everything
                  (list 1095 'int32 (same 1))
                  (list 1096 'int32 (iota n 1))
                  (list 1097 'string-array (same "")) ; languages
                  (list 1116
                        'int32
                        (map (lambda (p) (index-in dir-vector (car p)))
                             paths))
                  (list 1117 'string-array (map cdr paths))
                  (list 1118 'string-array dirs)
                  (list 5011 'int32 '(8)))))) ; file digests are SHA-256

    (define (rpm-bytevector info entries mtime)
      "Syntax: (rpm-bytevector info entries mtime)
Library: (scm rpm)
Description: A complete binary .rpm package as a bytevector. entries are
  the files, (name mode content) as for deb-bytevector; missing parent
  directories are added, except those of the system such as usr/bin/, which
  belong to other packages. mtime (seconds since the epoch) is the time of
  all entries and the build time. info is an alist:
    (name . \"hello\") (version . \"1.2\") (arch . \"amd64\")   Debian or RPM name
    (summary . \"...\") (license . \"MIT\")
  optional:
    (release . \"1\") (description . \"text\") (url . \"...\") (packager . \"...\")
    (requires \"curl\" \"glibc >= 2.31\" \"(a or b)\" ...)
    (requires-pre \"shadow-utils\" ...)  needed when the pre script runs
    (recommends ...) (suggests ...) (conflicts ...) (provides ...)
    (obsoletes ...)
    (config-files \"etc/hello.conf\" ...)  entries whose changes are kept
    (pre . script) (post . script) (preun . script) (postun . script)
    (posttrans . script)              text of /bin/sh scripts
  Scripts get the number of installed versions as $1: post 1 on the first
  install and 2 on an upgrade, preun and postun 0 on removal and 1 on an
  upgrade. On an upgrade the new version's pre and post run before the old
  one's preun and postun; posttrans runs last. Write the result with
  write-bytevector to a file named by rpm-file-name.
Example:
  (rpm-bytevector '((name . \"hello\") (version . \"1.2\") (arch . \"all\")
                    (summary . \"Says hello\") (license . \"MIT\"))
                  (list (list \"usr/bin/hello\" #o755 script-bytes))
                  1700000000)"
      (let* ((name (checked info 'name #f))
             (version (checked info 'version #f))
             (release (checked info 'release "1"))
             (arch (rpm-arch (info-ref info 'arch)))
             (evr (string-append version "-" release))
             (summary (info-ref info 'summary))
             (files (package-entries entries))
             (config-files (info-ref info 'config-files '()))
             (names (map entry-name files))
             (payload (cpio-bytevector files mtime))
             (packed (gzip-compress payload))
             (used-scripts (filter (lambda (s) (assq (car s) info)) scripts))
             (deps (lambda (key)
                     (map (lambda (s) (parse-dependency s 0))
                          (info-ref info key '()))))
             (rich? (any (lambda (key)
                           (any (lambda (d) (string-prefix? "(" (car d)))
                                (deps key)))
                         '(requires requires-pre recommends suggests
                           conflicts)))
             (rpmlib (lambda (feature version)
                       (list (string-append "rpmlib(" feature ")")
                             (+ flag-rpmlib flag-less flag-equal)
                             version)))
             (requires (append (deps 'requires)
                               (map (lambda (s)
                                      (parse-dependency s flag-script-pre))
                                    (info-ref info 'requires-pre '()))
                               ;; 256: the interpreter of a script
                               (map (lambda (s)
                                      (list "/bin/sh"
                                            (+ 256 (list-ref s 3))
                                            ""))
                                    used-scripts)
                               (list (rpmlib "CompressedFileNames" "3.0.4-1")
                                     (rpmlib "FileDigests" "4.6.0-1")
                                     (rpmlib "PayloadFilesHavePrefix"
                                             "4.0-1"))
                               (if rich?
                                   (list
                                    (rpmlib "RichDependencies" "4.12.0-1"))
                                   '())))
             (provides (append (list (list name flag-equal evr))
                               (cond ((assoc
                                       arch
                                       '(("x86_64" . "(x86-64)")
                                         ("aarch64" . "(aarch-64)")))
                                      =>
                                      (lambda (isa)
                                        (list
                                         (list (string-append name (cdr isa))
                                               flag-equal
                                               evr))))
                                     (else '()))
                               (deps 'provides)))
             (optional (lambda (key tag type)
                         (let ((e (assq key info)))
                           (if e (list (list tag type (cdr e))) '())))))
        (for-each (lambda (f)
                    (unless (member f names)
                      (error "rpm: a config file is not in the package" f)))
                  config-files)
        (let* ((header (header-bytevector
                        63
                        (append (list (list 100 'string-array '("C"))
                                      (list 1000 'string name)
                                      (list 1001 'string version)
                                      (list 1002 'string release)
                                      (list 1004 'i18n summary)
                                      (list
                                       1005
                                       'i18n
                                       (info-ref info 'description summary))
                                      (list 1006 'int32 (list mtime))
                                      (list
                                       1009
                                       'int32
                                       (list
                                        (fold
                                         (lambda (e acc)
                                           (+ acc (entry-size e)))
                                         0
                                         files)))
                                      (list 1014
                                            'string
                                            (info-ref info 'license))
                                      (list 1016 'i18n "Unspecified")
                                      (list 1021 'string "linux")
                                      (list 1022 'string arch)
                                      ;; without the name of a source package, rpm takes
                                      ;; the file for a source package itself
                                      (list
                                       1044
                                       'string
                                       (string-append name "-" evr
                                                      ".src.rpm"))
                                      (list 1064 'string "4.14.0")
                                      (list 1124 'string "cpio")
                                      (list 1125 'string "gzip")
                                      (list 1126 'string "9")
                                      (list 5062 'string "utf-8")
                                      (list
                                       5092
                                       'string-array
                                       (list
                                        (bytevector->hex
                                         (sha256-hash packed))))
                                      (list 5093 'int32 '(8))
                                      (list
                                       5097
                                       'string-array
                                       (list
                                        (bytevector->hex
                                         (sha256-hash payload)))))
                                (optional 'packager 1015 'string)
                                (optional 'url 1020 'string)
                                (append-map
                                 (lambda (s)
                                   (list
                                    (list (list-ref s 1)
                                          'string
                                          (cdr (assq (car s) info)))
                                    (list (list-ref s 2) 'string "/bin/sh")))
                                 used-scripts)
                                (file-tags files mtime config-files)
                                (dependency-tags provides 1047 1112 1113)
                                (dependency-tags requires 1049 1048 1050)
                                (dependency-tags (deps 'conflicts)
                                                 1054
                                                 1053
                                                 1055)
                                (dependency-tags (deps 'obsoletes)
                                                 1090
                                                 1114
                                                 1115)
                                (dependency-tags (deps 'recommends)
                                                 5046
                                                 5048
                                                 5047)
                                (dependency-tags (deps 'suggests)
                                                 5049
                                                 5051
                                                 5050))))
               (signed (bytevector-append header packed))
               (signature (header-bytevector
                           62
                           (list (list 269 'string (sha1-hash header))
                                 (list 273
                                       'string
                                       (bytevector->hex (sha256-hash header)))
                                 (list 1000
                                       'int32
                                       (list (bytevector-length signed)))
                                 (list 1004
                                       'bin
                                       (hex->bytevector (md5-hash signed)))
                                 (list 1007
                                       'int32
                                       (list (bytevector-length payload)))))))
          (call-with-bytes (lambda (port)
                             (write-bytevector
                              (lead (string-append name "-" evr) arch)
                              port)
                             (write-bytevector signature port)
                             (write-zeros
                              (padding (bytevector-length signature) 8)
                              port)
                             (write-bytevector signed port))))))))
