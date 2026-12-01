;; Zip output as the JVM's ZipOutputStream: entries written through ports
;; are compressed piece by piece and the archive goes to its file as it is
;; written; the bytes are the JVM's however the data is split (the SHA-256
;; of the archives), and they read back
(import (scheme base) (scheme write) (scheme file) (scm crypto) (scm fs)
        (scm zip))

(define ts 1700000000)

;; a text entry of a few MB in many writes (several 64 KB pieces), and
;; small, empty, binary and stored entries around it
(define (fill! z)
  (let ((p (zip-add-text-entry z "small.txt" ts)))
    (write-string "hello, zip" p))
  (let ((p (zip-add-text-entry z "big/sheet.xml" ts)))
    (write-string "<sheetData>" p)
    (let loop ((i 0))
      (when (< i 60000)
        (write-string "<row r=\"" p)
        (write i p)
        (write-string "\"><c t=\"inlineStr\"><is><t>Zürich " p)
        (write (modulo (* i 7919) 1000) p)
        (write-string "</t></is></c></row>" p)
        (when (= 0 (modulo i 9999)) (flush-output-port p))
        (loop (+ i 1))))
    (write-string (make-string 100000 #\x) p)
    (write-string "</sheetData>" p))
  (zip-add-text-entry z "empty.txt" ts)
  (let ((p (zip-add-binary-entry z "data.bin" ts)))
    (let loop ((i 0))
      (when (< i 200000)
        (write-u8 (modulo (* i i) 251) p)
        (loop (+ i 1)))))
  (zip-add-stored-entry z "stored.bin" (bytevector 1 2 3 4 5) ts))

(define path "zipstream-test.zip")
(call-with-output-zip path fill!)
(define bv (call-with-output-zip-bytevector fill!))

(display (sha256-file path)) (newline)
(display (sha256-hash bv)) (newline)
(call-with-input-zip path
  (lambda (z)
    (for-each (lambda (n)
                (display n) (display " ")
                (display (zip-entry-size z n)) (display " ")
                (display (sha256-hash (zip-read-entry-bytevector z n)))
                (newline))
              (zip-entry-names z))))
(delete-file path)
