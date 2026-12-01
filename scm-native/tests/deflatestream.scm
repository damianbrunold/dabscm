;; 'deflate output file ports compress their text as it is flushed (64 KB
;; at a time), as Java's DeflaterOutputStream: the file's bytes are the
;; JVM's (in each encoding, with flushes between), and it reads back
(import (scheme base) (scheme write) (scheme file) (scm crypto) (scm fs))

(define path "deflatestream-test.z")
(for-each
 (lambda (enc)
   (let ((p (apply open-output-file path 'deflate enc)))
     (let loop ((i 0))
       (when (< i 60000)
         (write-string "Zürich ¤ " p) (write i p) (write-string " A01.1 B02.2\n" p)
         (when (= 0 (modulo i 7777)) (flush-output-port p))
         (loop (+ i 1))))
     (close-port p))
   (display enc) (display " ") (display (file-size path)) (display " ")
   (display (sha256-file path)) (newline)
   (let ((p (apply open-input-file path 'deflate enc)))
     (let loop ((lines 0) (chars 0))
       (let ((l (read-line p)))
         (if (eof-object? l)
             (begin (display (list lines chars)) (newline) (close-port p))
             (loop (+ lines 1) (+ chars (string-length l))))))))
 '(() (latin-1) (utf-16)))
(delete-file path)
