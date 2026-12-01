;; open-json-file reads the file as it parses it, and each object read
;; has its own memory: a large file is not held whole. Objects across the
;; file's 64 KB pieces (nested objects, lists, escapes, characters of
;; several bytes), and an object kept while the reader goes on
(import (scheme base) (scheme write) (scheme file) (scm fs) (scm json))

(define path "jsonstream-test.json")
(define n 50000)

(call-with-output-file path
  (lambda (p)
    (write-string "{\"data\": [\n" p)
    (let loop ((i 0))
      (when (< i n)
        (when (> i 0) (write-string ",\n" p))
        (write-string "{\"id\": " p)
        (write i p)
        (write-string ", \"name\": \"Zürich \\\"" p)
        (write i p)
        (write-string "\\\" €\", \"cw\": 1.5, \"ok\": true, \"none\": null, " p)
        (write-string "\"codes\": [\"A01\", \"B02\", 3], \"sub\": {\"x\": " p)
        (write (* i 2) p)
        (write-string ", \"t\": \"line\\nbreak\"}}" p)
        (loop (+ i 1))))
    (write-string "\n]}\n" p)))

(define r (open-json-file path))
(define first (json-next-object r))
(let loop ((k 1) (ids 0) (xs 0) (chars 0) (last first))
  (let ((o (json-next-object r)))
    (if o
        (loop (+ k 1)
              (+ ids (json-attribute o 'id))
              (+ xs (json-attribute (json-attribute o 'sub) 'x))
              (+ chars (string-length (json-attribute o 'name)))
              o)
        (begin
          (write (list k ids xs chars)) (newline)
          (write (json-attribute last 'name)) (newline)
          (write (json-attribute last 'codes)) (newline)))))
;; the first object, after the reader read all the others
(write (list (json-attribute first 'id) (json-attribute first 'name)
             (json-attribute (json-attribute first 'sub) 't)
             (json-attribute first 'cw) (json-attribute first 'ok)
             (json-attribute first 'none)))
(newline)
(close-json r)
(delete-file path)
