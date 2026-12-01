;; Zip archives read from their file, as Java's ZipFile (the central
;; directory at open, an entry when it is read); entries extracted and
;; files added 64 KB at a time. The archive's bytes are the JVM's, and a
;; too large entry's file is not left behind
(import (scheme base) (scheme write) (scheme file) (scm crypto) (scm fs) (scm zip))

(define src "zipinput-src.txt")
(call-with-output-file src
  (lambda (p)
    (let loop ((i 0))
      (when (< i 100000)
        (write-string "Zürich;" p) (write i p) (write-string ";A01.1;B02.2\n" p)
        (loop (+ i 1))))))

(call-with-output-file "zipinput-empty.txt" (lambda (p) #t))
(set-file-modification-time! src 1700000000000)
(set-file-modification-time! "zipinput-empty.txt" 1700000000000)

(define path "zipinput-test.zip")
(call-with-output-zip path
  (lambda (z)
    (zip-add-file-entry z "stored.txt" src)
    (zip-add-file-entry z "deflated.txt" src #t)
    (let ((p (zip-add-text-entry z "small.txt" 1700000000)))
      (write-string "hello" p))
    (zip-add-file-entry z "empty.txt" "zipinput-empty.txt" #t)))
(display (sha256-file path)) (newline)

(call-with-input-zip path
  (lambda (z)
    (write (zip-entry-names z)) (newline)
    (for-each
     (lambda (n)
       (display (list n (zip-entry-size z n)
                      (sha256-hash (zip-read-entry-bytevector z n))))
       (newline))
     (zip-entry-names z))
    (for-each
     (lambda (n)
       (let ((k (zip-extract-entry z n "zipinput-out.txt")))
         (display (list 'extracted n k (equal? (sha256-file "zipinput-out.txt") (sha256-file src))))
         (newline)))
     '("stored.txt" "deflated.txt"))
    (display (guard (e (#t (error-object-message e)))
               (zip-extract-entry z "deflated.txt" "zipinput-big.txt" 100000)))
    (newline)
    (display (list 'left-behind (file-exists? "zipinput-big.txt"))) (newline)))
(for-each (lambda (f) (when (file-exists? f) (delete-file f)))
          (list src path "zipinput-out.txt" "zipinput-empty.txt"))
