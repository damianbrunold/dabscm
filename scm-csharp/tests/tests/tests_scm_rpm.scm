(import (scheme base)
        (srfi 1)
        (srfi 13)
        (scm bytevector)
        (scm compression)
        (scm crypto)
        (scm rpm)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm-rpm")

;; --- a small reader, to check the package against the format ---------------

(define (u32 bv i) (bytevector-u32-ref bv i 'big))
(define (s32 bv i) (bytevector-s32-ref bv i 'big))

(define (c-string bv i)
  (let loop ((j i))
    (if (= (bytevector-u8-ref bv j) 0)
        (cons (utf8->string (bytevector-copy bv i j)) (+ j 1))
        (loop (+ j 1)))))

(define (c-strings bv i n)
  (if (= n 0)
      '()
      (let ((s (c-string bv i)))
        (cons (car s) (c-strings bv (cdr s) (- n 1))))))

;; The header structure at offset at: (size tag ...), a tag is
;; (number . value); bin values are bytevectors, the others lists.
(define (read-header bv at)
  (let* ((n (u32 bv (+ at 8)))
         (data (+ at 16 (* 16 n))))
    (cons (+ 16 (* 16 n) (u32 bv (+ at 12)))
          (map (lambda (k)
                 (let* ((e (+ at 16 (* 16 k)))
                        (i (+ data (u32 bv (+ e 8))))
                        (count (u32 bv (+ e 12))))
                   (cons (u32 bv e)
                         (case (u32 bv (+ e 4))
                           ((3)
                            (map (lambda (j)
                                   (bytevector-u16-ref bv (+ i (* 2 j)) 'big))
                                 (iota count)))
                           ((4)
                            (map (lambda (j) (s32 bv (+ i (* 4 j))))
                                 (iota count)))
                           ((7) (bytevector-copy bv i (+ i count)))
                           (else (c-strings bv i count))))))
               (iota n)))))

(define (tag header number)
  (let ((e (assv number (cdr header)))) (and e (cdr e))))

;; ((name mode . content) ...) of a cpio archive
(define (cpio-members bv)
  (let loop ((at 0) (acc '()))
    (let* ((field (lambda (k)
                    (string->number (utf8->string
                                     (bytevector-copy bv
                                                      (+ at 6 (* 8 k))
                                                      (+ at 14 (* 8 k))))
                                    16)))
           (round4 (lambda (n) (* 4 (quotient (+ n 3) 4))))
           (size (field 6))
           (name (car (c-string bv (+ at 110))))
           (data (round4 (+ at 110 (field 11)))))
      (if (string=? name "TRAILER!!!")
          (reverse acc)
          (loop (round4 (+ data size))
                (cons (cons* name
                             (field 1)
                             (bytevector-copy bv data (+ data size)))
                      acc))))))

(define info
  '((name . "hello")
    (version . "1.2")
    (arch . "amd64")
    (summary . "Says hello")
    (license . "MIT")
    (requires "curl" "glibc >= 2.31" "(wget or curl)")
    (requires-pre "shadow-utils")
    (recommends "vim")
    (conflicts "bye < 2")
    (config-files "etc/hello.conf")
    (post . "echo $1\n")
    (posttrans . "echo done\n")))

(define script (string->utf8 "#!/bin/sh\necho hello\n"))

(define entries
  (list (list "usr/bin/hello" #o755 script)
        (list "opt/hello/a/b" #o644 (bytevector 1 2 3))
        (list "opt/hello-x" #o600 (bytevector))
        (list "etc/hello.conf" #o644 (string->utf8 "x\n"))))

(define rpm (rpm-bytevector info entries 1700000000))
(define signature (read-header rpm 96))
(define header-at (* 8 (quotient (+ 96 (car signature) 7) 8)))
(define header (read-header rpm header-at))
(define payload-at (+ header-at (car header)))
(define packed (bytevector-copy rpm payload-at))
(define payload (gzip-decompress packed))

(define (sha256 bv) (bytevector->hex (sha256-hash bv)))

(test-group "layout"
  (test-equal "lead"
              (bytevector #xed #xab #xee #xdb 3 0 0 0 0 1)
              (bytevector-copy rpm 0 10))
  (test-equal "header magic"
              (bytevector #x8e #xad #xe8 1)
              (bytevector-copy rpm header-at (+ header-at 4)))
  (test-assert "tags in ascending order"
               (every (lambda (h)
                        (let ((tags (map car (cddr h))))
                          (every < tags (cdr tags))))
                      (list signature header)))
  (test-equal "regions" '(62 63) (list (caadr signature) (caadr header)))
  (test-equal "the region's trailer covers all entries"
              (list 63 7 (* -16 (length (cdr header))) 16)
              (map (lambda (i) (s32 (tag header 63) i)) '(0 4 8 12)))
  (test-equal "gzip payload"
              '("cpio" "gzip")
              (append (tag header 1124) (tag header 1125))))

(test-group "digests"
  (let ((header-bytes (bytevector-copy rpm header-at payload-at)))
    (test-equal "header SHA-256"
                (list (sha256 header-bytes))
                (tag signature 273))
    (test-equal "header SHA-1"
                (list (sha1-hash header-bytes))
                (tag signature 269)))
  (test-equal "header and payload MD5"
              (md5-hash (bytevector-copy rpm header-at))
              (bytevector->hex (tag signature 1004)))
  (test-equal "header and payload size"
              (list (- (bytevector-length rpm) header-at))
              (tag signature 1000))
  (test-equal "payload" (list (sha256 packed)) (tag header 5092))
  (test-equal "uncompressed payload"
              (list (sha256 payload))
              (tag header 5097)))

(test-group "files"
  (test-equal "sorted, without the system's directories"
              '("./etc/hello.conf" "./opt/hello" "./opt/hello-x"
                "./opt/hello/a" "./opt/hello/a/b" "./usr/bin/hello")
              (map car (cpio-members payload)))
  (test-equal "the header lists the same"
              (map car (cpio-members payload))
              (map (lambda (dir base)
                     (string-append "."
                                    (list-ref (tag header 1118) dir)
                                    base))
                   (tag header 1116)
                   (tag header 1117)))
  (test-equal "modes with file types"
              '(#o100644 #o040755 #o100600 #o040755 #o100644 #o100755)
              (tag header 1030))
  (test-equal "same modes in the payload"
              (tag header 1030)
              (map cadr (cpio-members payload)))
  (test-equal "content" script (cddr (last (cpio-members payload))))
  (test-equal "file digest" (sha256 script) (last (tag header 1035)))
  (test-equal "sizes" '(2 0 0 0 3 21) (tag header 1028))
  (test-equal "installed size" '(26) (tag header 1009))
  (test-equal "config file" '(17 0 0 0 0 0) (tag header 1037))
  (test-equal "a system directory that is listed is kept"
              '("./usr/bin")
              (let* ((bv (rpm-bytevector
                          '((name . "x")
                            (version . "1")
                            (arch . "all")
                            (summary . "x")
                            (license . "MIT"))
                          (list (list "usr/bin/" #o755 #f))
                          0))
                     (sig (read-header bv 96))
                     (at (* 8 (quotient (+ 96 (car sig) 7) 8)))
                     (h (read-header bv at)))
                (map car
                     (cpio-members (gzip-decompress
                                    (bytevector-copy bv (+ at (car h))))))))
  (test-equal "one file: a header, name, data, the trailer" 248
              (bytevector-length (cpio-bytevector
                                  (list
                                   (list "a.txt" #o644 (string->utf8 "hi")))
                                  0))))

(define (dependencies names flags versions)
  (map list (tag header names) (tag header flags) (tag header versions)))

(test-group "metadata"
  (test-equal "name, version, release, architecture"
              '("hello" "1.2" "1" "x86_64")
              (append-map (lambda (t) (tag header t)) '(1000 1001 1002 1022)))
  (test-equal "not a source package"
              '("hello-1.2-1.src.rpm")
              (tag header 1044))
  (test-equal "no build host" #f (tag header 1007))
  (test-equal "build time" '(1700000000) (tag header 1006))
  (test-equal "requires"
              '(("(wget or curl)" 0 "")
                ("curl" 0 "")
                ("glibc" 12 "2.31")
                ("shadow-utils" 512 ""))
              (remove (lambda (d)
                        (or (string-prefix? "rpmlib(" (car d))
                            (string=? (car d) "/bin/sh")))
                      (dependencies 1049 1048 1050)))
  (test-equal "the scripts' interpreter"
              '(288 1280)
              (filter-map (lambda (d)
                            (and (string=? (car d) "/bin/sh") (cadr d)))
                          (dependencies 1049 1048 1050)))
  (test-assert "conditions need a newer rpm"
               (member "rpmlib(RichDependencies)" (tag header 1049)))
  (test-equal "provides"
              '(("hello" 8 "1.2-1") ("hello(x86-64)" 8 "1.2-1"))
              (dependencies 1047 1112 1113))
  (test-equal "conflicts" '(("bye" 2 "2")) (dependencies 1054 1053 1055))
  (test-equal "recommends" '(("vim" 0 "")) (dependencies 5046 5048 5047))
  (test-equal "scripts"
              '("echo $1\n" "/bin/sh" "echo done\n" "/bin/sh")
              (append-map (lambda (t) (tag header t))
                          '(1024 1086 1152 1154))))

(test-group "names and errors"
  (test-equal "hello-1.2-1.x86_64.rpm" (rpm-file-name info))
  (test-equal "hello-1.2-3.noarch.rpm"
              (rpm-file-name '((name . "hello")
                               (version . "1.2")
                               (release . "3")
                               (arch . "all"))))
  (test-equal '("noarch" "x86_64" "aarch64" "riscv64")
              (map rpm-arch '("all" "amd64" "arm64" "riscv64")))
  (test-error "a - in the version" #t
              (rpm-file-name '((name . "x")
                               (version . "1-2")
                               (arch . "all"))))
  (test-error "no licence" #t
              (rpm-bytevector '((name . "x")
                                (version . "1")
                                (arch . "all")
                                (summary . "x"))
                              '()
                              0))
  (test-error "a dependency in Debian's form" #t
              (rpm-bytevector (cons '(requires "libc6 (>= 2.31)") info)
                              entries
                              0))
  (test-error "a config file that is not packaged" #t
              (rpm-bytevector (cons '(config-files "etc/other") info)
                              entries
                              0))
  (test-equal "same input, same bytes" #t
              (equal? rpm (rpm-bytevector info entries 1700000000))))

(test-end "scm-rpm")
