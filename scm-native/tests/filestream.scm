;; File input ports read their file as they are read (64 KB at a time),
;; as the JVM's streams: text across the pieces' boundaries in every
;; encoding (characters of several bytes, UTF-16 surrogate pairs, a byte
;; order mark), 'deflate files, the reader going back a character at a
;; boundary, port-position after the start is dropped, binary files
(import (scheme base) (scheme write) (scheme read) (scheme file) (scm fs)
        (only (scm io) port-position))

;; (no characters outside the BMP in what is counted: the JVM counts them
;; as two, its UTF-16 units)
(define line "Zürich ¤ € a.b #|x|# (1 . 2) ; ok\n")

(define (write-lines path n . opts)
  (let ((p (apply open-output-file path opts)))
    (let loop ((i 0))
      (when (< i n)
        (write-string (number->string i) p)
        (write-string " " p)
        (write-string line p)
        (loop (+ i 1))))
    (close-port p)))

;; lines, characters and a checksum of the text read line by line
(define (summary path . opts)
  (let ((p (apply open-input-file path opts)))
    (let loop ((lines 0) (chars 0) (sum 0))
      (let ((l (read-line p)))
        (if (eof-object? l)
            (begin
              (close-port p)
              (list lines chars sum))
            (loop (+ lines 1)
                  (+ chars (string-length l))
                  (modulo (+ (* sum 31)
                             (let s ((i 0) (a 0))
                               (if (= i (string-length l))
                                   a
                                   (s (+ i 1) (+ a (char->integer (string-ref l i)))))))
                          1000000007)))))))

(define n 20000)
(for-each
 (lambda (enc)
   (let ((path (string-append "filestream-" (if (null? enc) "default" (symbol->string (car enc))) ".txt")))
     (apply write-lines path n enc)
     (display enc) (display " ") (write (apply summary path enc)) (newline)
     (delete-file path)))
 '(() (utf8) (utf8bom) (latin-1) (utf-16) (utf-16-be) (utf-16-le) (deflate)))

;; read-char and peek-char, port-position in the middle (no characters
;; outside the BMP: the JVM counts columns in UTF-16 units)
(set! line "Zürich ¤ a.b (1 . 2) ; ok\n")
(write-lines "filestream-chars.txt" n)
(let ((p (open-input-file "filestream-chars.txt")))
  (let loop ((k 0) (sum 0))
    (if (= k 400000)
        (begin (display (list 'chars sum (port-position p) (peek-char p))) (newline))
        (let ((c (read-char p)))
          (loop (+ k 1) (modulo (+ sum (char->integer c)) 1000003)))))
  (close-port p))
(delete-file "filestream-chars.txt")

;; data for read: dotted pairs, #| |# and #; across the boundaries
(let ((p (open-output-file "filestream-data.scm")))
  (let loop ((i 0))
    (when (< i 30000)
      (write-string "(a . b) #|c|# #;(skip) (\"Zür\" . 𝄞) " p)
      (when (= 0 (modulo i 7)) (newline p))
      (loop (+ i 1))))
  (close-port p))
(let ((p (open-input-file "filestream-data.scm")))
  (let loop ((k 0) (last #f))
    (let ((d (read p)))
      (if (eof-object? d)
          (begin (display (list 'data k last (cadr (port-position p)))) (newline))
          (loop (+ k 1) d))))
  (close-port p))
(delete-file "filestream-data.scm")

;; a binary file
(let ((p (open-binary-output-file "filestream.bin")))
  (let loop ((i 0))
    (when (< i 300000)
      (write-u8 (modulo (* i 31) 256) p)
      (loop (+ i 1))))
  (close-port p))
(let ((p (open-binary-input-file "filestream.bin")))
  (let loop ((n 0) (sum 0))
    (let ((bv (read-bytevector 1000 p)))
      (if (eof-object? bv)
          (begin (display (list 'binary n sum)) (newline))
          (loop (+ n (bytevector-length bv))
                (let s ((i 0) (a sum))
                  (if (= i (bytevector-length bv)) a (s (+ i 1) (modulo (+ a (* (+ i 1) (bytevector-u8-ref bv i))) 1000003))))))))
  (close-port p))
(delete-file "filestream.bin")
