(define-library (scm archive)
  (import (scm core)
          (scheme base)
          (scheme char)
          (scheme file)
          (scm fs)
          (scm system)
          (scm compression)
          (scm zip)
          (srfi 1)
          (srfi 151))
  (export bunzip2
          bzip2
          gunzip
          gzip
          tar-create
          tar-extract
          tar-list
          tar-read
          tar-write
          unxz
          xz
          ;; re-exports from (scm zip)
          close-input-zip
          close-output-zip
          open-input-zip-file
          open-output-zip-file
          zip-add-binary-entry
          zip-add-stored-entry
          zip-add-text-entry
          zip-entry-names
          zip-files-equal?
          zip-read-entry-bytevector
          ;; re-exports from (scm compression)
          deflate-compress
          deflate-decompress
          gzip-compress
          gzip-decompress
          zlib-compress
          zlib-decompress)
  (begin

    (define (%has-flag? opts sym)
      (let loop ((o opts))
        (cond ((null? o) #f)
              ((eq? (car o) sym) #t)
              (else (loop (cdr o))))))

    (define (%opt-value opts sym default)
      (let loop ((o opts))
        (cond ((null? o) default)
              ((and (pair? (car o)) (eq? (car (car o)) sym)) (cdr (car o)))
              (else (loop (cdr o))))))

    (define (%require-native name)
      (let ((p (which name)))
        (or p
            (error (string-append name
                                  ": native command not found on PATH")))))

    ;; GNU tar takes an archive name with a colon (C:/x.tar on Windows) as
    ;; host:path of a remote archive unless given --force-local; bsdtar
    ;; (Windows' tar.exe, macOS) has no such option. Cached per tar path.
    (define %gnu-tar-cache '())

    (define (%gnu-tar? native)
      (let ((hit (assoc native %gnu-tar-cache)))
        (if hit
            (cdr hit)
            (let* ((r (guard (e (#t #f))
                        (run-program/capture (list native "--version"))))
                   (gnu? (and (pair? r)
                              (zero? (car r))
                              (%contains? (cadr r) "GNU tar"))))
              (set! %gnu-tar-cache (cons (cons native gnu?) %gnu-tar-cache))
              gnu?))))

    (define (%contains? s sub)
      (let ((n (string-length s)) (m (string-length sub)))
        (let loop ((i 0))
          (and (<= (+ i m) n)
               (or (string=? (substring s i (+ i m)) sub) (loop (+ i 1)))))))

    ;; the native tar command line: bundled flags (e.g. "czf"), the archive
    ;; and the member paths. GNU tar on Windows (MSYS, Cygwin) cannot stat
    ;; members written with backslashes, so it gets forward slashes.
    (define (%tar-command native flags archive paths)
      (if (%gnu-tar? native)
          (let ((fix (if (eq? (sys-platform) 'windows)
                         (lambda (p)
                           (string-map (lambda (c) (if (char=? c #\\) #\/ c)) p))
                         (lambda (p) p))))
            (append (list native "--force-local" (string-append "-" flags) (fix archive))
                    (map fix paths)))
          (append (list native flags archive) paths)))

    (define (tar-create archive paths . opts)
      "Syntax: (tar-create archive paths [option ...])
Library: (scm archive)
Description: Creates a tar archive at path archive containing the listed
  paths. archive's extension determines compression: .tar.gz/.tgz uses
  gzip; .tar.bz2/.tbz uses bzip2; otherwise plain tar.
  Options: 'gzip (force -z), 'bzip2 (force -j), 'verbose (-v),
  '(work-dir . dir) (run as if cwd = dir), 'pure (force the built-in
  implementation even when native tar is present).
  Uses the native tar command when available. If no native tar is found,
  the built-in implementation (tar-write) writes plain .tar and .tar.gz
  archives with files, directories and symlinks, their permissions and
  times; .tar.bz2/.tar.xz still require native tools.
Example:
  (tar-create \"backup.tar.gz\" '(\"src\" \"docs\"))"
      (let* ((ext-gz? (or (%has-flag? opts 'gzip)
                          (tar-suffix? archive '(".tar.gz" ".tgz"))))
             (ext-bz? (or (%has-flag? opts 'bzip2)
                          (tar-suffix? archive '(".tar.bz2" ".tbz"))))
             (work-dir (%opt-value opts 'work-dir #f))
             (verbose? (%has-flag? opts 'verbose))
             (native (and (not (%has-flag? opts 'pure)) (which "tar"))))
        (if native
            (let* ((flags (string-append
                           "c"
                           (if verbose? "v" "")
                           (cond (ext-gz? "z")
                                 (ext-bz? "j")
                                 (else ""))
                           "f"))
                   (cmd-list (%tar-command native flags archive paths))
                   (r (if work-dir
                          (run-program/capture
                           cmd-list
                           (list (list 'work-dir work-dir)))
                          (run-program/capture cmd-list))))
              (and (pair? r) (zero? (car r))))
            (if (%needs-native-compression? archive opts)
                (error
                 "tar: native tar required for bzip2/xz archives; only plain tar and tar.gz are supported without it")
                (%tar-create-fallback archive paths ext-gz? work-dir)))))

    (define (tar-extract archive . opts)
      "Syntax: (tar-extract archive [option ...])
Library: (scm archive)
Description: Extracts archive into the current directory (or 'work-dir).
  Compression is auto-detected from extension or forced via 'gzip / 'bzip2.
  Options: '(work-dir . dir), 'verbose, 'pure (force the built-in
  implementation even when native tar is present).
  Uses the native tar command when available; otherwise the built-in
  implementation (tar-read) extracts plain .tar and .tar.gz archives with
  permissions, times, symlinks and hard links, and refuses entries that
  would land outside the target directory (absolute paths, .., paths
  through a link of the archive); .tar.bz2/.tar.xz still require native
  tools.
Example:
  (tar-extract \"backup.tar.gz\" '(work-dir . \"/tmp/restore\"))"
      (let* ((ext-gz? (or (%has-flag? opts 'gzip)
                          (tar-suffix? archive '(".tar.gz" ".tgz"))))
             (ext-bz? (or (%has-flag? opts 'bzip2)
                          (tar-suffix? archive '(".tar.bz2" ".tbz"))))
             (work-dir (%opt-value opts 'work-dir #f))
             (verbose? (%has-flag? opts 'verbose))
             (native (and (not (%has-flag? opts 'pure)) (which "tar"))))
        (if native
            (let* ((flags (string-append
                           "x"
                           (if verbose? "v" "")
                           (cond (ext-gz? "z")
                                 (ext-bz? "j")
                                 (else ""))
                           "f"))
                   (cmd-list (%tar-command native flags archive '()))
                   (r (if work-dir
                          (run-program/capture
                           cmd-list
                           (list (list 'work-dir work-dir)))
                          (run-program/capture cmd-list))))
              (and (pair? r) (zero? (car r))))
            (if (%needs-native-compression? archive opts)
                (error
                 "tar: native tar required for bzip2/xz archives; only plain tar and tar.gz are supported without it")
                (%tar-extract-fallback archive ext-gz? work-dir)))))

    (define (tar-list archive . opts)
      "Syntax: (tar-list archive [option ...])
Library: (scm archive)
Description: Returns a list of entry names contained in archive.
  Compression is auto-detected; force with 'gzip or 'bzip2.
  Options: 'gzip, 'bzip2, 'pure (force the built-in implementation even
  when native tar is present).
  Uses the native tar command when available; otherwise the built-in
  implementation (tar-read) lists plain .tar and .tar.gz archives
  (.tar.bz2/.tar.xz still require native tools).
Example:
  (tar-list \"backup.tar.gz\")"
      (let* ((ext-gz? (or (%has-flag? opts 'gzip)
                          (tar-suffix? archive '(".tar.gz" ".tgz"))))
             (ext-bz? (or (%has-flag? opts 'bzip2)
                          (tar-suffix? archive '(".tar.bz2" ".tbz"))))
             (native (and (not (%has-flag? opts 'pure)) (which "tar"))))
        (if native
            (let* ((flags (string-append
                           "t"
                           (cond (ext-gz? "z")
                                 (ext-bz? "j")
                                 (else ""))
                           "f"))
                   (r (run-program/capture (%tar-command native flags archive '()))))
              (if (and (pair? r) (zero? (car r))) (split-lines (cadr r)) '()))
            (if (%needs-native-compression? archive opts)
                (error
                 "tar: native tar required for bzip2/xz archives; only plain tar and tar.gz are supported without it")
                (%tar-list-fallback archive ext-gz?)))))

    (define (gzip path . opts)
      "Syntax: (gzip path [option ...])
Library: (scm archive)
Description: Compresses path into path.gz using the native gzip command
  when available; falls back to gzip-compress on the file bytes.
  Option 'keep retains the original file (-k).
Example:
  (gzip \"big.log\")"
      (let ((native (which "gzip"))
            (keep? (%has-flag? opts 'keep)))
        (if native
            (let* ((args (if keep?
                             (list native "-k" path)
                             (list native path)))
                   (r (run-program/capture args)))
              (and (pair? r) (zero? (car r))))
            (gzip-fallback path keep?))))

    (define (gunzip path . opts)
      "Syntax: (gunzip path [option ...])
Library: (scm archive)
Description: Decompresses path (which should end in .gz) in place.
  Option 'keep retains the .gz original (-k).
Example:
  (gunzip \"big.log.gz\")"
      (let ((native (which "gunzip"))
            (keep? (%has-flag? opts 'keep)))
        (if native
            (let* ((args (if keep?
                             (list native "-k" path)
                             (list native path)))
                   (r (run-program/capture args)))
              (and (pair? r) (zero? (car r))))
            (gunzip-fallback path keep?))))

    (define (bzip2 path . opts)
      "Syntax: (bzip2 path [option ...])
Library: (scm archive)
Description: Compresses path into path.bz2 using the native bzip2 command.
  Option 'keep retains the original file (-k).
Example:
  (bzip2 \"big.log\")"
      (%simple-compress "bzip2" path opts))

    (define (bunzip2 path . opts)
      "Syntax: (bunzip2 path [option ...])
Library: (scm archive)
Description: Decompresses path (which should end in .bz2) in place via
  the native bunzip2 command. Option 'keep retains the .bz2 original.
Example:
  (bunzip2 \"big.log.bz2\")"
      (%simple-decompress "bunzip2" path opts))

    (define (xz path . opts)
      "Syntax: (xz path [option ...])
Library: (scm archive)
Description: Compresses path into path.xz using the native xz command.
  Option 'keep retains the original file (-k).
Example:
  (xz \"big.log\")"
      (%simple-compress "xz" path opts))

    (define (unxz path . opts)
      "Syntax: (unxz path [option ...])
Library: (scm archive)
Description: Decompresses path (which should end in .xz) in place via
  the native unxz command. Option 'keep retains the .xz original.
Example:
  (unxz \"big.log.xz\")"
      (%simple-decompress "unxz" path opts))

    (define (%simple-compress cmd path opts)
      (let* ((native (%require-native cmd))
             (keep? (%has-flag? opts 'keep))
             (args (if keep? (list native "-k" path) (list native path)))
             (r (run-program/capture args)))
        (and (pair? r) (zero? (car r)))))

    (define (%simple-decompress cmd path opts)
      (let* ((native (%require-native cmd))
             (keep? (%has-flag? opts 'keep))
             (args (if keep? (list native "-k" path) (list native path)))
             (r (run-program/capture args)))
        (and (pair? r) (zero? (car r)))))

    ;; --- internals ---

    ;; --- pure-Scheme tar ----------------------------------------------------------
    ;;
    ;; tar-read and tar-write work on bytevectors; the fallback of tar-create,
    ;; tar-extract and tar-list (no native tar, or 'pure) is built on them.
    ;; Entries are alists: (name . "a/b") (type . file|directory|symlink|
    ;; hardlink|other) (size . n) (mode . n) (mtime . seconds) (link . "t")
    ;; (data . bytevector). Read: ustar (with its name prefix), pax extended
    ;; headers (x, g), GNU long names (L, K), base-256 numbers, checked
    ;; header checksums, gzip found by its magic bytes. Written: ustar, with
    ;; pax records for what does not fit.

    (define (%needs-native-compression? archive opts)
      (or (%has-flag? opts 'bzip2)
          (tar-suffix? archive '(".tar.bz2" ".tbz" ".tar.xz" ".txz"))))

    (define (%join a b)
      (cond ((or (not a) (string=? a "")) b)
            ((char=? (string-ref a (- (string-length a) 1)) #\/)
             (string-append a b))
            (else (string-append a "/" b))))

    (define (%ensure-slash s)
      (if (and (> (string-length s) 0)
               (char=? (string-ref s (- (string-length s) 1)) #\/))
          s
          (string-append s "/")))

    (define (%strip-slash s)
      (let ((n (string-length s)))
        (if (and (> n 1) (char=? (string-ref s (- n 1)) #\/))
            (substring s 0 (- n 1))
            s)))

    (define (%backslashes->slashes s)
      (string-map (lambda (c) (if (char=? c #\\) #\/ c)) s))

    (define (%strip-leading-slashes s)
      (let ((n (string-length s)))
        (let loop ((i 0))
          (cond ((>= i n) "")
                ((char=? (string-ref s i) #\/) (loop (+ i 1)))
                (else (substring s i n))))))

    (define (%tar-entry-name path)
      ;; an OS path as a relative entry name: forward slashes, no drive
      ;; letter, no leading slash (as native tar: "Removing leading /")
      (let* ((s (%backslashes->slashes path))
             (s (if (and (>= (string-length s) 2)
                         (char=? (string-ref s 1) #\:)
                         (char-alphabetic? (string-ref s 0)))
                    (substring s 2 (string-length s))
                    s)))
        (%strip-leading-slashes s)))

    (define (%parent-dir path)
      (let loop ((i (- (string-length path) 1)))
        (cond ((< i 0) #f)
              ((char=? (string-ref path i) #\/)
               (if (= i 0) "/" (substring path 0 i)))
              (else (loop (- i 1))))))

    (define (%safe-mtime path)
      (guard (e (#t 0))
        (let ((ts (file-modification-timestamp path)))
          (if (and (integer? ts) (> ts 0)) (quotient ts 1000) 0))))

    ;; --- headers ---

    (define (%put-bytes! bv off bytes) (bytevector-copy! bv off bytes))

    (define (%put-octal! bv off width n)
      ;; width-1 octal digits and a NUL; base-256 when it does not fit
      (let ((s (number->string n 8)))
        (if (<= (string-length s) (- width 1))
            (%put-bytes! bv off
                         (string->utf8 (string-append
                                        (make-string
                                         (- width 1 (string-length s))
                                         #\0)
                                        s)))
            (let loop ((i (- width 1))
                       (n n))
              (if (= i 0)
                  (bytevector-u8-set! bv off #x80)
                  (begin
                    (bytevector-u8-set! bv (+ off i) (modulo n 256))
                    (loop (- i 1) (quotient n 256))))))))

    (define (%checksum bv off)
      ;; the sum of the header's bytes, the checksum field taken as spaces
      (let loop ((i 0) (sum 0))
        (if (= i 512)
            sum
            (loop (+ i 1)
                  (+ sum
                     (if (and (>= i 148) (< i 156))
                         32
                         (bytevector-u8-ref bv (+ off i))))))))

    (define (%ustar-split nb)
      ;; split the name's bytes at a / so that the end fits 100 and the
      ;; start 155 bytes: (prefix . name), or #f
      (let ((len (bytevector-length nb)))
        (let loop ((i (- len 1)))
          (cond ((< i 1) #f)
                ((and (= (bytevector-u8-ref nb i) 47)
                      (<= (- len i 1) 100)
                      (> (- len i 1) 0)
                      (<= i 155))
                 (cons (bytevector-copy nb 0 i)
                       (bytevector-copy nb (+ i 1) len)))
                (else (loop (- i 1)))))))

    (define
        (%header name-bytes prefix-bytes link-bytes size mode mtime typeflag)
      (let ((bv (make-bytevector 512 0)))
        (%put-bytes! bv 0 name-bytes)
        (%put-octal! bv 100 8 mode)
        (%put-octal! bv 108 8 0)
        (%put-octal! bv 116 8 0)
        (%put-octal! bv 124 12 size)
        (%put-octal! bv 136 12 mtime)
        (bytevector-u8-set! bv 156 (char->integer typeflag))
        (%put-bytes! bv 157 link-bytes)
        (%put-bytes! bv 257 (string->utf8 "ustar"))
        (bytevector-u8-set! bv 263 48)
        (bytevector-u8-set! bv 264 48)
        (%put-bytes! bv 345 prefix-bytes)
        (let ((sum (number->string (%checksum bv 0) 8)))
          (%put-bytes! bv 148
                       (string->utf8 (string-append
                                      (make-string (- 6 (string-length sum))
                                                   #\0)
                                      sum)))
          (bytevector-u8-set! bv 154 0)
          (bytevector-u8-set! bv 155 32))
        bv))

    (define (%pax-record key value)
      ;; "len key=value\n", len counting itself
      (let* ((body (string-append " " key "=" value "\n"))
             (blen (bytevector-length (string->utf8 body))))
        (let loop ((digits 1))
          (let ((total (+ blen digits)))
            (if (= (string-length (number->string total)) digits)
                (string-append (number->string total) body)
                (loop (+ digits 1)))))))

    (define (%padding size)
      (make-bytevector (modulo (- 512 (modulo size 512)) 512) 0))

    (define (%entry-ref e key default)
      (let ((p (assq key e))) (if p (cdr p) default)))

    (define (%entry-bytes e)
      (let ((data (%entry-ref e 'data #f)))
        (cond ((not data) (bytevector))
              ((bytevector? data) data)
              ((string? data) (string->utf8 data))
              (else (error "tar-write: data must be a bytevector or a string"
                           data)))))

    (define (tar-write entries . options)
      "Syntax: (tar-write entries [options])
Library: (scm archive)
Description: Returns a tar archive (ustar, with pax records for long names
  and link targets) of entries as a bytevector. An entry is an alist:
  (name . \"dir/file\") and (data . bytevector-or-string) for a file;
  (type . directory), (type . symlink) or (type . hardlink) with
  (link . \"target\"); optional (mode . #o755) (default 644 for files, 755
  for directories) and (mtime . seconds) (default 0). A name ending in /
  is a directory. options: (gzip . #t) compresses the result (.tar.gz).
Example:
  (tar-read (tar-write '(((name . \"hello.txt\") (data . \"hi\")))))
    => (((name . \"hello.txt\") (type . file) (size . 2) (mode . 420)
         (mtime . 0) (data . #u8(104 105))))"
      (let ((out (open-output-bytevector))
            (gzip? (%entry-ref (if (pair? options) (car options) '())
                               'gzip
                               #f)))
        (for-each (lambda (e)
                    (let* ((name (%entry-ref e 'name #f))
                           (_ (unless
                                  (and (string? name)
                                       (> (string-length name) 0))
                                (error "tar-write: an entry needs a name" e)))
                           (type (%entry-ref
                                  e
                                  'type
                                  (if (char=?
                                       (string-ref name
                                                   (- (string-length name) 1))
                                       #\/)
                                      'directory
                                      'file)))
                           (name (if (eq? type 'directory)
                                     (%ensure-slash name)
                                     name))
                           (typeflag (case type
                                       ((file) #\0)
                                       ((directory) #\5)
                                       ((symlink) #\2)
                                       ((hardlink) #\1)
                                       (else
                                        (error "tar-write: unknown entry type"
                                               type))))
                           (data (if (eq? type 'file)
                                     (%entry-bytes e)
                                     (bytevector)))
                           (size (bytevector-length data))
                           (mode (%entry-ref
                                  e
                                  'mode
                                  (if (eq? type 'directory) #o755 #o644)))
                           (mtime (%entry-ref e 'mtime 0))
                           (link (%entry-ref e 'link ""))
                           (_ (when
                                  (and (memq type '(symlink hardlink))
                                       (string=? link ""))
                                (error "tar-write: a link needs its target"
                                       name)))
                           (nb (string->utf8 name))
                           (lb (string->utf8 link))
                           (split (and (> (bytevector-length nb) 100)
                                       (%ustar-split nb)))
                           (pax (append
                                 (if (and (> (bytevector-length nb) 100)
                                          (not split))
                                     (list (%pax-record "path" name))
                                     '())
                                 (if (> (bytevector-length lb) 100)
                                     (list (%pax-record "linkpath" link))
                                     '())))
                           (short (lambda (b)
                                    (if (> (bytevector-length b) 100)
                                        (bytevector-copy b 0 100)
                                        b))))
                      (unless (null? pax)
                        (let ((pb (string->utf8 (apply string-append pax))))
                          (write-bytevector
                           (%header (short
                                     (string->utf8
                                      (string-append "PaxHeaders/" name)))
                                    (bytevector)
                                    (bytevector)
                                    (bytevector-length pb)
                                    #o644
                                    mtime
                                    #\x)
                           out)
                          (write-bytevector pb out)
                          (write-bytevector (%padding (bytevector-length pb))
                                            out)))
                      (write-bytevector
                       (%header (if split (cdr split) (short nb))
                                (if split (car split) (bytevector))
                                (short lb)
                                size
                                mode
                                mtime
                                typeflag)
                       out)
                      (write-bytevector data out)
                      (write-bytevector (%padding size) out)))
                  entries)
        (write-bytevector (make-bytevector 1024 0) out)
        (let ((bv (get-output-bytevector out)))
          (if gzip? (gzip-compress bv) bv))))

    ;; --- reading ---

    (define (%zero-block? bv off)
      (let loop ((i 0))
        (cond ((>= i 512) #t)
              ((zero? (bytevector-u8-ref bv (+ off i))) (loop (+ i 1)))
              (else #f))))

    (define (%cstring bv off maxlen)
      (let loop ((i 0))
        (if (or (>= i maxlen) (zero? (bytevector-u8-ref bv (+ off i))))
            (utf8->string (bytevector-copy bv off (+ off i)))
            (loop (+ i 1)))))

    (define (%number bv off len)
      ;; octal digits (spaces and NULs around them), or base-256
      (if (>= (bytevector-u8-ref bv off) #x80)
          (let loop ((i 1)
                     (acc (- (bytevector-u8-ref bv off) #x80)))
            (if (= i len)
                acc
                (loop (+ i 1)
                      (+ (* acc 256) (bytevector-u8-ref bv (+ off i))))))
          (let loop ((i 0) (acc 0) (started #f))
            (if (>= i len)
                acc
                (let ((b (bytevector-u8-ref bv (+ off i))))
                  (cond ((and (>= b 48) (<= b 55))
                         (loop (+ i 1) (+ (* acc 8) (- b 48)) #t))
                        ((and started (or (= b 0) (= b 32))) acc)
                        ((or (= b 0) (= b 32)) (loop (+ i 1) acc #f))
                        (else (error "tar: a bad number in a header"))))))))

    (define (%pax-records bytes)
      ;; ((key . value) ...) of a pax header's data
      (let ((n (bytevector-length bytes)))
        (let loop ((i 0) (acc '()))
          (if (>= i n)
              (reverse acc)
              (let* ((sp (let f ((k i))
                           (cond ((>= k n) #f)
                                 ((= (bytevector-u8-ref bytes k) 32) k)
                                 (else (f (+ k 1))))))
                     (len (and sp
                               (string->number
                                (utf8->string
                                 (bytevector-copy bytes i sp))))))
                (if (or (not len) (<= len 0) (> (+ i len) n))
                    (reverse acc)
                    (let* ((rec (utf8->string
                                 (bytevector-copy bytes
                                                  (+ sp 1)
                                                  (+ i len -1))))
                           (eq (let f ((k 0))
                                 (cond ((>= k (string-length rec)) #f)
                                       ((char=? (string-ref rec k) #\=) k)
                                       (else (f (+ k 1)))))))
                      (loop (+ i len)
                            (if eq
                                (cons (cons
                                       (substring rec 0 eq)
                                       (substring rec
                                                  (+ eq 1)
                                                  (string-length rec)))
                                      acc)
                                acc)))))))))

    (define (%maybe-gunzip bv)
      (if (and (>= (bytevector-length bv) 2)
               (= (bytevector-u8-ref bv 0) #x1f)
               (= (bytevector-u8-ref bv 1) #x8b))
          (gzip-decompress bv)
          bv))

    (define (tar-read source)
      "Syntax: (tar-read bytevector)
Library: (scm archive)
Description: Returns the entries of a tar archive (gzip-compressed or not,
  told by its first bytes) as a list of alists: name, type (file,
  directory, symlink, hardlink or other), size, mode, mtime (seconds), link
  (for links) and data (a bytevector, for files). Reads ustar, pax and GNU
  archives, also long names; pax global headers are left out. A header
  with a wrong checksum is an error.
Example:
  (map (lambda (e) (cdr (assq 'name e))) (tar-read (file->bytevector \"x.tar.gz\")))"
      (let* ((bv (%maybe-gunzip source))
             (len (bytevector-length bv)))
        (let loop ((off 0) (acc '()) (pax '()) (long-name #f) (long-link #f))
          (if (or (> (+ off 512) len) (%zero-block? bv off))
              (reverse acc)
              (let ((sum (%number bv (+ off 148) 8)))
                (unless (= sum (%checksum bv off))
                  (error "tar: a header with a bad checksum, at byte" off))
                (let* ((tf (integer->char (bytevector-u8-ref bv (+ off 156))))
                       (size (%number bv (+ off 124) 12))
                       (size (let ((p (assoc "size" pax)))
                               (if p (string->number (cdr p)) size)))
                       (data-off (+ off 512))
                       (next (+ data-off
                                (* 512 (quotient (+ size 511) 512)))))
                  (when (> (+ data-off size) len)
                    (error "tar: the archive is cut short"))
                  (case tf
                    ((#\x)
                     (loop next acc
                           (%pax-records
                            (bytevector-copy bv data-off (+ data-off size)))
                           long-name
                           long-link))
                    ((#\g) (loop next acc pax long-name long-link))
                    ((#\L #\K)
                     (let* ((raw (bytevector-copy bv data-off
                                                  (+ data-off size)))
                            (s (%cstring raw 0 size)))
                       (if (char=? tf #\L)
                           (loop next acc pax s long-link)
                           (loop next acc pax long-name s))))
                    (else (let* ((ustar?
                                  (equal?
                                   (bytevector-copy bv
                                                    (+ off 257)
                                                    (+ off 262))
                                   (string->utf8 "ustar")))
                                 (prefix
                                  (if ustar?
                                      (%cstring bv (+ off 345) 155)
                                      ""))
                                 (base (%cstring bv off 100))
                                 (name (or
                                        (let ((p (assoc "path" pax)))
                                          (and p (cdr p)))
                                        long-name
                                        (if (string=? prefix "")
                                            base
                                            (string-append prefix "/" base))))
                                 (link (or
                                        (let ((p (assoc "linkpath" pax)))
                                          (and p (cdr p)))
                                        long-link
                                        (%cstring bv (+ off 157) 100)))
                                 (type (case tf
                                         ((#\0 #\null #\7)
                                          (if
                                           (and
                                            (> (string-length name) 0)
                                            (char=?
                                             (string-ref
                                              name
                                              (- (string-length name) 1))
                                             #\/))
                                           'directory
                                           'file))
                                         ((#\5) 'directory)
                                         ((#\2) 'symlink)
                                         ((#\1) 'hardlink)
                                         (else 'other)))
                                 (mtime
                                  (let ((p (assoc "mtime" pax)))
                                    (if
                                     p
                                     (exact (floor (string->number (cdr p))))
                                     (%number bv (+ off 136) 12))))
                                 (entry
                                  (append
                                   (list
                                    (cons 'name name)
                                    (cons 'type type)
                                    (cons 'size (if (eq? type 'file) size 0))
                                    (cons 'mode (%number bv (+ off 100) 8))
                                    (cons 'mtime mtime))
                                   (if (memq type '(symlink hardlink))
                                       (list (cons 'link link))
                                       '())
                                   (if (eq? type 'file)
                                       (list
                                        (cons
                                         'data
                                         (bytevector-copy bv data-off
                                                          (+ data-off size))))
                                       '()))))
                            (loop next (cons entry acc) '() #f #f))))))))))

    ;; --- the fallback of tar-create, tar-extract and tar-list ---

    (define (%collect-entries entry os-path)
      ;; entries of a path: directories recursively, symlinks as links
      (cond ((file-symlink? os-path)
             (list (list (cons 'name entry)
                         (cons 'type 'symlink)
                         (cons 'link (read-symlink os-path))
                         (cons 'mode #o777)
                         (cons 'mtime (%safe-mtime os-path)))))
            ((directory-exists? os-path)
             (cons (list (cons 'name (%ensure-slash entry))
                         (cons 'type 'directory)
                         (cons 'mode (or (file-mode os-path) #o755))
                         (cons 'mtime (%safe-mtime os-path)))
                   (append-map (lambda (child)
                                 (%collect-entries (%join entry child)
                                                   (%join os-path child)))
                               (append (directory-directories os-path)
                                       (directory-files os-path)))))
            (else (list (list (cons 'name entry)
                              (cons 'type 'file)
                              (cons 'data (slurp-bytes os-path))
                              (cons 'mode (or (file-mode os-path) #o644))
                              (cons 'mtime (%safe-mtime os-path)))))))

    (define (%tar-create-fallback archive paths ext-gz? work-dir)
      (dump-bytes archive
                  (tar-write (append-map
                              (lambda (top)
                                (%collect-entries
                                 (%tar-entry-name top)
                                 (if work-dir (%join work-dir top) top)))
                              paths)
                             (list (cons 'gzip ext-gz?))))
      #t)

    (define (%tar-list-fallback archive ext-gz?)
      (map (lambda (e) (cdr (assq 'name e)))
           (tar-read (slurp-bytes archive))))

    ;; the path of an entry inside the target directory: no leading /, no
    ;; drive letter, no .. component
    (define (%safe-entry-path name)
      (let* ((rel (%tar-entry-name name))
             (parts (let split ((s rel) (acc '()))
                      (let ((i (let f ((k 0))
                                 (cond ((>= k (string-length s)) #f)
                                       ((char=? (string-ref s k) #\/) k)
                                       (else (f (+ k 1)))))))
                        (if i
                            (split (substring s (+ i 1) (string-length s))
                                   (cons (substring s 0 i) acc))
                            (reverse (cons s acc)))))))
        (when (member ".." parts)
          (error "tar: an entry outside the target directory" name))
        (%strip-slash rel)))

    (define (%under-link? path links)
      ;; whether a link made by this extraction is a proper prefix of path
      (let loop ((l links))
        (and (pair? l)
             (or (let ((p (string-append (car l) "/")))
                   (and (> (string-length path) (string-length p))
                        (string=? p (substring path 0 (string-length p)))))
                 (loop (cdr l))))))

    (define (%tar-extract-fallback archive ext-gz? work-dir)
      (let ((entries (tar-read (slurp-bytes archive)))
            (target (lambda (rel) (if work-dir (%join work-dir rel) rel))))
        ;; all names are checked before anything is written
        (let check ((es entries) (links '()))
          (unless (null? es)
            (let* ((e (car es))
                   (rel (%safe-entry-path (cdr (assq 'name e))))
                   (type (cdr (assq 'type e))))
              (when (%under-link? rel links)
                (error "tar: an entry inside a link of the archive" rel))
              (when (eq? type 'hardlink)
                (%safe-entry-path (cdr (assq 'link e))))
              (check (cdr es)
                     (if (eq? type 'symlink) (cons rel links) links)))))
        (let loop ((es entries) (links '()) (dirs '()))
          (if (null? es)
              ;; directory times last, deepest first, as files change them
              (for-each (lambda (d)
                          (guard (e (else #f))
                            (set-file-modification-time! (car d)
                                                         (* 1000 (cdr d)))))
                        dirs)
              (let* ((e (car es))
                     (rel (%safe-entry-path (cdr (assq 'name e))))
                     (type (cdr (assq 'type e)))
                     (path (target rel))
                     (mode (cdr (assq 'mode e)))
                     (mtime (cdr (assq 'mtime e))))
                (when (%under-link? rel links)
                  (error "tar: an entry inside a link of the archive" rel))
                (if (or (string=? rel "") (string=? rel "."))
                    (loop (cdr es) links dirs)
                    (let ((parent (%parent-dir path)))
                      (when parent (make-directory parent))
                      (case type
                        ((directory)
                         (make-directory path)
                         (guard (x (else #f))
                           (set-file-mode! path (bitwise-and mode #o7777)))
                         (loop (cdr es) links (cons (cons path mtime) dirs)))
                        ((file)
                         (when (file-symlink? path) (delete-file path))
                         (dump-bytes path (cdr (assq 'data e)))
                         (guard (x (else #f))
                           (set-file-mode! path (bitwise-and mode #o7777)))
                         (guard (x (else #f))
                           (set-file-modification-time! path (* 1000 mtime)))
                         (loop (cdr es) links dirs))
                        ((symlink)
                         (when (or (file-exists? path) (file-symlink? path))
                           (delete-file path))
                         (make-symlink (cdr (assq 'link e)) path)
                         (loop (cdr es) (cons rel links) dirs))
                        ((hardlink)
                         (let
                             ((from (target
                                     (%safe-entry-path
                                      (cdr (assq 'link e))))))
                           (dump-bytes path (slurp-bytes from))
                           (guard (x (else #f))
                             (set-file-mode! path (bitwise-and mode #o7777)))
                           (loop (cdr es) links dirs)))
                        (else (loop (cdr es) links dirs))))))))
        #t))

    (define (tar-suffix? path suffixes)
      (let ((plen (string-length path)))
        (let loop ((s suffixes))
          (cond ((null? s) #f)
                ((let* ((suf (car s))
                        (slen (string-length suf)))
                   (and (>= plen slen)
                        (string=? (substring path (- plen slen) plen) suf)))
                 #t)
                (else (loop (cdr s)))))))

    (define (split-lines s)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((>= i (string-length s))
               (reverse (if (= start i)
                            acc
                            (cons (substring s start i) acc))))
              ((char=? (string-ref s i) #\newline)
               (loop (+ i 1)
                     (+ i 1)
                     (if (= start i) acc (cons (substring s start i) acc))))
              (else (loop (+ i 1) start acc)))))

    (define %slurp-chunk-size 1048576) ; 1 MiB

    (define (slurp-bytes path)
      ;; Read the whole file in bulk chunks and concatenate once. The
      ;; previous implementation read one byte at a time with read-u8 into
      ;; a list, then reversed it and copied element-by-element into a
      ;; bytevector — O(n) boxed allocations and VM dispatches per byte,
      ;; which dominated tar/gzip runtime on large files even though the
      ;; underlying binary port is already buffered. read-bytevector does a
      ;; single bulk read per chunk, and bytevector-copy! a single bulk copy.
      (call-with-port (open-binary-input-file path)
        (lambda (p)
          (let loop ((chunks '()) (total 0))
            (let ((chunk (read-bytevector %slurp-chunk-size p)))
              (if (eof-object? chunk)
                  (let ((out (make-bytevector total 0)))
                    (let fill ((cs (reverse chunks))
                               (off 0))
                      (if (null? cs)
                          out
                          (let* ((c (car cs))
                                 (n (bytevector-length c)))
                            (bytevector-copy! out off c 0 n)
                            (fill (cdr cs) (+ off n))))))
                  (loop (cons chunk chunks)
                        (+ total (bytevector-length chunk)))))))))

    (define (dump-bytes path bv)
      (call-with-port (open-binary-output-file path)
        (lambda (p) (write-bytevector bv p))))

    (define (gzip-fallback path keep?)
      (let ((bytes (slurp-bytes path)))
        (dump-bytes (string-append path ".gz") (gzip-compress bytes))
        (when (not keep?) (delete-file path))
        #t))

    (define (gunzip-fallback path keep?)
      (let* ((n (string-length path))
             (out (if (and (> n 3)
                           (string=? (substring path (- n 3) n) ".gz"))
                      (substring path 0 (- n 3))
                      (string-append path ".out")))
             (bytes (slurp-bytes path)))
        (dump-bytes out (gzip-decompress bytes))
        (when (not keep?) (delete-file path))
        #t))))
