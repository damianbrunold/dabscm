(import (scheme base)
        (scheme file)
        (scheme write)
        (srfi 1)
        (srfi 132)
        (scm archive)
        (scm fs)
        (scm fs-find)
        (scm system)
        (scm test))

(test-runner-factory scm-test-runner)

(define (windows?)
  (let ((p (sys-platform)))
    (or (eq? p 'windows)
        (and (symbol? p)
             (let ((s (symbol->string p)))
               (and (>= (string-length s) 3)
                    (string=? (substring s 0 3) "win")))))))

(define base (mktempdir '(prefix . "arch-test")))

(define (file-contents path)
  (call-with-port (open-input-file path)
    (lambda (p)
      (let loop ((acc '()))
        (let ((c (read-char p)))
          (if (eof-object? c)
              (list->string (reverse acc))
              (loop (cons c acc))))))))

(test-begin "scm-archive")

(let ((src (string-append base "/src")))
  (make-directory src)
  (call-with-port (open-output-file (string-append src "/one.txt"))
    (lambda (p) (display "hello\n" p)))
  (call-with-port (open-output-file (string-append src "/two.txt"))
    (lambda (p) (display "world\n" p)))

  (test-group "tar roundtrip"
    (cond ((which "tar")
           (let ((tgz (string-append base "/archive.tar.gz")))
             (test-equal #t (tar-create tgz (list src)))
             (test-equal #t (>= (length (tar-list tgz)) 2))
             (let ((out (string-append base "/out")))
               (make-directory out)
               (test-equal #t (tar-extract tgz `(work-dir . ,out)))
               (test-equal 2 (length (find-file out '(type . file)))))))
          (else (test-equal #t #t))))

  ;; The 'pure option forces the built-in pure-Scheme USTAR implementation,
  ;; so these run regardless of whether a native tar is present.
  (test-group "tar pure fallback"
    ;; .tar.gz round-trip
    (let ((tgz (string-append base "/pure.tar.gz"))
          (out (string-append base "/pure-out")))
      (test-equal #t (tar-create tgz (list src) 'pure))
      (test-equal #t (>= (length (tar-list tgz 'pure)) 2))
      (make-directory out)
      (test-equal #t (tar-extract tgz 'pure `(work-dir . ,out)))
      (let ((files (find-file out '(type . file))))
        (test-equal 2 (length files))
        ;; contents preserved byte-for-byte
        (test-equal '("hello\n" "world\n")
                    (list-sort string<? (map file-contents files)))))
    ;; plain .tar (no compression)
    (let ((tar (string-append base "/pure.tar"))
          (out (string-append base "/pure-out-plain")))
      (test-equal #t (tar-create tar (list src) 'pure))
      (test-equal #t (>= (length (tar-list tar 'pure)) 2))
      (make-directory out)
      (test-equal #t (tar-extract tar 'pure `(work-dir . ,out)))
      (test-equal 2 (length (find-file out '(type . file)))))
    ;; bzip2/xz require native tar even in pure mode
    (test-equal 'errored
                (guard (e (#t 'errored))
                  (tar-create (string-append base "/x.tar.bz2")
                              (list src)
                              'pure)))
    ;; cross-compatibility with native tar when it is available
    (when (which "tar")
      (let ((from-pure (string-append base "/cross-pure.tar.gz"))
            (from-native (string-append base "/cross-native.tar.gz")))
        ;; native tar reads a pure-created archive
        (test-equal #t (tar-create from-pure (list src) 'pure))
        (test-equal #t (>= (length (tar-list from-pure)) 2))
        ;; the pure reader reads a native-created archive
        (test-equal #t (tar-create from-native (list src)))
        (test-equal #t (>= (length (tar-list from-native 'pure)) 2)))))

  (test-group "gzip / gunzip"
    (cond ((windows?)
           ;; Native gzip on Windows behaves inconsistently across distributions
           ;; (Git-for-Windows, MSYS, etc.) — skip rather than gate on which.
           (test-equal #t #t))
          (else (let ((f (string-append base "/big")))
                  (call-with-port (open-output-file f)
                    (lambda (p) (display "abcabcabc" p)))
                  (test-equal #t (gzip f 'keep))
                  (test-equal #t (file-exists? (string-append f ".gz")))
                  (test-equal #t (file-exists? f)))))))

;; --- tar-read and tar-write ---------------------------------------------------

(define (entry-ref e key) (let ((p (assq key e))) (and p (cdr p))))

(test-group "tar-write and tar-read"
  (let* ((long (string-append "dir/" (make-string 120 #\x) ".txt"))
         (deep (string-append (make-string 90 #\a)
                              "/"
                              (make-string 90 #\b)
                              "/c.txt"))
         (entries `(((name . "hello.txt") (data . "hi"))
                    ((name . "bin/") (mode . #o750) (mtime . 1700000000))
                    ((name . "bin/run.sh")
                     (data . "#!/bin/sh\n")
                     (mode . #o755))
                    ((name . "link") (type . symlink) (link . "hello.txt"))
                    ((name . "hard") (type . hardlink) (link . "hello.txt"))
                    ((name . ,long) (data . ,(make-bytevector 1000 7)))
                    ((name . ,deep) (data . "deep"))
                    ((name . "big.dat") (data . ,(make-bytevector 70000 1)))
                    ((name . "grüße.txt") (data . "é"))))
         (bv (tar-write entries))
         (back (tar-read bv)))
    (test-equal 0 (modulo (bytevector-length bv) 512))
    (test-equal (map (lambda (e) (entry-ref e 'name)) entries)
                (map (lambda (e) (entry-ref e 'name)) back))
    (test-equal '(file directory file symlink hardlink file file file file)
                (map (lambda (e) (entry-ref e 'type)) back))
    (test-equal '(#o644 #o750 #o755)
                (map (lambda (e) (entry-ref e 'mode)) (take back 3)))
    (test-equal 1700000000 (entry-ref (cadr back) 'mtime))
    (test-equal (string->utf8 "hi") (entry-ref (car back) 'data))
    (test-equal "hello.txt" (entry-ref (list-ref back 3) 'link))
    (test-equal (make-bytevector 1000 7) (entry-ref (list-ref back 5) 'data))
    (test-equal 70000 (entry-ref (list-ref back 7) 'size))
    (test-equal (string->utf8 "é") (entry-ref (list-ref back 8) 'data))
    ;; gzip, found by its magic bytes
    (let ((gz (tar-write entries '((gzip . #t)))))
      (test-assert (< (bytevector-length gz) (bytevector-length bv)))
      (test-equal back (tar-read gz)))
    ;; a damaged header
    (let ((bad (bytevector-copy bv)))
      (bytevector-u8-set! bad 0 (+ 1 (bytevector-u8-ref bad 0)))
      (test-error (tar-read bad))))
  (test-equal '() (tar-read (tar-write '())))
  (test-error (tar-write '(((data . "no name")))))
  (test-error (tar-write '(((name . "l") (type . symlink)))))
  (test-error (tar-write '(((name . "x") (type . fifo))))))

(test-group "tar pure: modes, links, unsafe entries"
  (let ((dir (string-append base "/meta")))
    (make-directory (string-append dir "/src"))
    (call-with-port (open-output-file (string-append dir "/src/run.sh"))
      (lambda (p) (display "#!/bin/sh\n" p)))
    (unless (windows?)
      (set-file-mode! (string-append dir "/src/run.sh") #o755)
      (make-symlink "run.sh" (string-append dir "/src/link")))
    (set-file-modification-time! (string-append dir "/src/run.sh")
                                 1577934245000)
    (test-equal #t
                (tar-create (string-append dir "/m.tar")
                            '("src")
                            'pure
                            `(work-dir . ,dir)))
    (make-directory (string-append dir "/out"))
    (test-equal #t
                (tar-extract (string-append dir "/m.tar")
                             'pure
                             `(work-dir . ,(string-append dir "/out"))))
    (test-equal "#!/bin/sh\n"
                (file-contents (string-append dir "/out/src/run.sh")))
    (test-equal 1577934245000
                (file-modification-timestamp
                 (string-append dir "/out/src/run.sh")))
    (unless (windows?)
      (test-equal #o755 (file-mode (string-append dir "/out/src/run.sh")))
      (test-equal "run.sh"
                  (read-symlink (string-append dir "/out/src/link")))))
  ;; entries that would land outside the target are refused, before
  ;; anything is written
  (for-each (lambda (entries)
              (let ((dir (string-append base "/unsafe"))
                    (tar (string-append base "/unsafe.tar")))
                (when (file-exists? dir) (rm dir 'recursive))
                (make-directory dir)
                (call-with-port (open-binary-output-file tar)
                  (lambda (p) (write-bytevector (tar-write entries) p)))
                (test-error (tar-extract tar 'pure `(work-dir . ,dir)))
                (test-equal '() (directory-entries dir))))
            (append '((((name . "ok.txt") (data . "x"))
                       ((name . "../evil.txt") (data . "x")))
                      (((name . "a/../../evil.txt") (data . "x")))
                      (((name . "h")
                        (type . hardlink)
                        (link . "../../etc/passwd"))))
                    (if (windows?)
                        '()
                        '((((name . "lnk") (type . symlink) (link . "/tmp"))
                           ((name . "lnk/evil.txt") (data . "x")))))))
  ;; a leading / is dropped, as native tar does
  (let ((dir (string-append base "/abs"))
        (tar (string-append base "/abs.tar")))
    (make-directory dir)
    (call-with-port (open-binary-output-file tar)
      (lambda (p)
        (write-bytevector (tar-write '(((name . "/top.txt") (data . "t"))))
                          p)))
    (test-equal #t (tar-extract tar 'pure `(work-dir . ,dir)))
    (test-equal "t" (file-contents (string-append dir "/top.txt")))))

(rm base 'recursive)

(test-end "scm-archive")
