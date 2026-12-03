;; Tests for (scm zip): writing and reading archives, files in pieces.

(import (scheme base)
        (scheme file)
        (scm bytevector)
        (scm compression)
        (scm fs)
        (scm test)
        (scm zip))

(test-runner-factory scm-test-runner)
(test-begin "scm zip")

(define dir (mktempdir '(prefix . "scm-zip-test")))
(define (path name) (string-append dir "/" name))

(define (write-bytes! file bv)
  (let ((p (open-binary-output-file file)))
    (write-bytevector bv p)
    (close-port p)))

(define (read-bytes file)
  (let* ((p (open-binary-input-file file))
         (bv (read-bytevector (file-size file) p)))
    (close-port p)
    (if (eof-object? bv) (bytevector) bv)))

;; 300 kB that compress well, and 1 kB of varied bytes
(define big (make-bytevector 300000 65))
(define small
  (let ((bv (make-bytevector 1000)))
    (do ((i 0 (+ i 1))) ((= i 1000) bv)
      (bytevector-u8-set! bv i (modulo (* i 7) 256)))))
(write-bytes! (path "big.bin") big)
(write-bytes! (path "small.bin") small)

(test-group "writing"
  (call-with-output-zip (path "a.zip")
    (lambda (z)
      (let ((p (zip-add-text-entry z "readme.txt")))
        (write-string "Hallo" p)
        (flush-output-port p)) ; before the next entry, as with all text entries
      (zip-add-file-entry z "data/big.bin" (path "big.bin") #t)
      (zip-add-file-entry z "data/small.bin" (path "small.bin"))
      (zip-add-stored-entry z "stored.txt" (string->utf8 "abc"))))
  ;; the big file was deflated, the small one stored
  (test-assert (< (file-size (path "a.zip")) 100000)))

(test-group "reading"
  (call-with-input-zip (path "a.zip")
    (lambda (z)
      (test-equal '("readme.txt" "data/big.bin" "data/small.bin" "stored.txt")
                  (zip-entry-names z))
      (test-equal 300000 (zip-entry-size z "data/big.bin"))
      (test-equal 1000 (zip-entry-size z "data/small.bin"))
      (test-equal small (zip-read-entry-bytevector z "data/small.bin"))
      (test-equal "Hallo"
                  (utf8->string (zip-read-entry-bytevector z "readme.txt")))
      (test-equal 300000
                  (zip-extract-entry z "data/big.bin" (path "out.bin")))
      (test-equal big (read-bytes (path "out.bin")))
      (test-equal 1000
                  (zip-extract-entry z "data/small.bin"
                                     (path "out2.bin")
                                     1000))
      ;; over the limit: an error, and no file left behind
      (test-error (zip-extract-entry z "data/big.bin" (path "out3.bin") 1000))
      (test-assert (not (file-exists? (path "out3.bin"))))
      (test-error (zip-entry-size z "missing"))
      (test-error (zip-extract-entry z "missing" (path "x"))))))

(test-group "entry ports"
  ;; what an entry port holds goes into its entry without a flush; closing an
  ;; entry port leaves the zip open for the next entries
  (let ((z (open-output-zip-bytevector)))
    (write-bytevector (bytevector 1 2 3) (zip-add-binary-entry z "a.bin"))
    (let ((p (zip-add-binary-entry z "b.bin")))
      (write-bytevector (bytevector 4 5) p)
      (close-port p))
    (write-string "text" (zip-add-text-entry z "c.txt"))
    (zip-add-stored-entry z "d.txt" (string->utf8 "d"))
    (close-output-zip z)
    (let ((file (path "ports.zip")))
      (write-bytes! file (get-output-zip-bytevector z))
      (call-with-input-zip file
        (lambda (zin)
          (test-equal '("a.bin" "b.bin" "c.txt" "d.txt")
                      (zip-entry-names zin))
          (test-equal (bytevector 1 2 3)
                      (zip-read-entry-bytevector zin "a.bin"))
          (test-equal (bytevector 4 5)
                      (zip-read-entry-bytevector zin "b.bin"))
          (test-equal "text"
                      (utf8->string (zip-read-entry-bytevector zin "c.txt")))
          (test-equal "d"
                      (utf8->string (zip-read-entry-bytevector zin
                                                               "d.txt")))))
      (delete-file file))))

;; The central directory records of an archive, as (name host . unix-mode):
;; host is the high byte of "version made by" (0 MS-DOS, 3 Unix), unix-mode
;; the high 16 bits of the external attributes
(define (central-records zip)
  (define (u16 i)
    (+ (bytevector-u8-ref zip i) (* 256 (bytevector-u8-ref zip (+ i 1)))))
  (define (u32 i) (+ (u16 i) (* 65536 (u16 (+ i 2)))))
  (let* ((eocd (let loop ((i (- (bytevector-length zip) 22)))
                 (if (= (u32 i) #x06054b50) i (loop (- i 1)))))
         (count (u16 (+ eocd 10))))
    (let loop ((p (u32 (+ eocd 16)))
               (n 0)
               (acc '()))
      (if (= n count)
          (reverse acc)
          (let ((name-len (u16 (+ p 28))))
            (loop (+ p 46 name-len (u16 (+ p 30)) (u16 (+ p 32)))
                  (+ n 1)
                  (cons (cons (utf8->string
                               (bytevector-copy zip
                                                (+ p 46)
                                                (+ p 46 name-len)))
                              (cons (bytevector-u8-ref zip (+ p 5))
                                    (u16 (+ p 40))))
                        acc)))))))

;; the records of entries given a mode as they are; the others only by whether
;; they are executable: they are made by MS-DOS without a mode (JVM, native),
;; but .NET on Unix gives every entry the mode 0644 itself
(define (plain-or-unix records)
  (map (lambda (r)
         (let ((host (cadr r))
               (mode (cddr r)))
           (cond ((and (= host 3) (not (memv mode '(0 #o100644)))) r)
                 ((or (odd? mode)
                      (odd? (quotient mode 8))
                      (odd? (quotient mode 64)))
                  (list (car r) 'executable))
                 (else (list (car r) 'plain)))))
       records))

(test-group "unix modes"
  ;; a mode makes the entry made by Unix with that (regular file) mode, on
  ;; whatever platform the zip is written
  (define expected
    '(("bin/run" 3 . #o100755)
      ("bin/run-stored" 3 . #o100750)
      ("data/small.bin" plain)
      ("bin/über" 3 . #o100700)
      ("stored.txt" plain)))
  (define (fill! z)
    (zip-add-file-entry z "bin/run" (path "small.bin") #t #o755)
    (zip-add-file-entry z "bin/run-stored" (path "small.bin") #f #o750)
    (zip-add-file-entry z "data/small.bin" (path "small.bin") #t)
    (zip-add-file-entry z "bin/über" (path "small.bin") #t #o700)
    (zip-add-stored-entry z "stored.txt" (string->utf8 "abc")))
  (call-with-output-zip (path "modes.zip") fill!)
  (test-equal expected
              (plain-or-unix (central-records
                              (read-bytes (path "modes.zip")))))
  (let ((z (open-output-zip-bytevector)))
    (fill! z)
    (close-output-zip z)
    (test-equal expected
                (plain-or-unix (central-records
                                (get-output-zip-bytevector z)))))
  ;; the archive still reads back
  (call-with-input-zip (path "modes.zip")
    (lambda (z)
      (test-equal small (zip-read-entry-bytevector z "bin/run"))
      (test-equal small (zip-read-entry-bytevector z "bin/run-stored"))
      (test-equal small (zip-read-entry-bytevector z "bin/über"))))
  ;; #f is no mode; out of range is an error
  (call-with-output-zip (path "modes.zip")
    (lambda (z)
      (zip-add-file-entry z "x" (path "small.bin") #t #f)
      (test-error (zip-add-file-entry z "y" (path "small.bin") #t #o10000))
      (test-error (zip-add-file-entry z "y" (path "small.bin") #t -1))))
  (test-equal '(("x" plain))
              (plain-or-unix (central-records
                              (read-bytes (path "modes.zip"))))))

(for-each (lambda (f) (when (file-exists? (path f)) (delete-file (path f))))
          '("big.bin" "small.bin" "a.zip" "out.bin" "out2.bin" "modes.zip"))
;; an archive from Windows: file names in code page 437, without the UTF-8
;; flag, one entry stored and one deflated
(define (le16 n)
  (let ((b (make-bytevector 2)))
    (bytevector-u16-set! b 0 n 'little)
    b))
(define (le32 n)
  (let ((b (make-bytevector 4)))
    (bytevector-u32-set! b 0 n 'little)
    b))
(define (dos-zip entries) ; ((name-bytes method data stored) ...)
  (let loop ((l entries)
             (local (bytevector))
             (central (bytevector)))
    (if (null? l)
        (bytevector-append local central
                           (le32 #x06054b50)
                           (le16 0)
                           (le16 0)
                           (le16 (length entries))
                           (le16 (length entries))
                           (le32 (bytevector-length central))
                           (le32 (bytevector-length local))
                           (le16 0))
        (let* ((name (list-ref (car l) 0))
               (method (list-ref (car l) 1))
               (data (list-ref (car l) 2))
               (stored (list-ref (car l) 3))
               (offset (bytevector-length local))
               (fields (bytevector-append (le16 20)
                                          (le16 0)
                                          (le16 method)
                                          (le16 0)
                                          (le16 0)
                                          (le32 0)
                                          (le32 (bytevector-length stored))
                                          (le32 (bytevector-length data))
                                          (le16 (bytevector-length name)))))
          (loop (cdr l)
                (bytevector-append local
                                   (le32 #x04034b50)
                                   fields
                                   (le16 0)
                                   name
                                   stored)
                (bytevector-append central
                                   (le32 #x02014b50)
                                   (le16 20)
                                   fields
                                   (le16 0)
                                   (le16 0)
                                   (le16 0)
                                   (le16 0)
                                   (le32 0)
                                   (le32 offset)
                                   name))))))
(define dos-name
  (bytevector-append (string->utf8 "Kursbest")
                     (bytevector #x84)
                     (string->utf8 "tigung.txt")))
(define text (string->utf8 "Bestätigung für den Kurs"))
(write-bytes! (path "dos.zip")
              (dos-zip (list (list dos-name 0 text text)
                             (list (bytevector-append
                                    (string->utf8 "Gr")
                                    (bytevector #x81)
                                    (string->utf8 "sse.txt"))
                                   8
                                   text
                                   (deflate-compress text)))))
(let ((z (open-input-zip-file (path "dos.zip"))))
  (test-equal '("Kursbestätigung.txt" "Grüsse.txt") (zip-entry-names z))
  (test-equal text (zip-read-entry-bytevector z "Kursbestätigung.txt"))
  (test-equal text (zip-read-entry-bytevector z "Grüsse.txt"))
  (test-equal (bytevector-length text) (zip-entry-size z "Grüsse.txt"))
  (test-equal (bytevector-length text)
              (zip-extract-entry z "Grüsse.txt" (path "out.txt")))
  (test-equal text (read-bytes (path "out.txt")))
  (test-error (zip-read-entry-bytevector z "missing"))
  (close-input-zip z))
(test-equal '("Kursbestätigung.txt" "Grüsse.txt")
            (call-with-input-zip (path "dos.zip") zip-entry-names))
(write-bytes! (path "not.zip") (string->utf8 "no zip at all"))
(test-error (open-input-zip-file (path "not.zip")))

(delete-directory dir)

(test-end "scm zip")
