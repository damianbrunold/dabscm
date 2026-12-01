;; open-xml-file reads the file as it parses it: a large file is not held
;; whole. Events across the file's 64 KB pieces (attributes, references,
;; CDATA sections, comments, processing instructions), files in UTF-8,
;; Latin-1 and UTF-16, and an error's position deep in a file
(import (scheme base) (scheme write) (scheme file) (scm fs) (scm xml))

(define n 20000)

(define (write-doc path decl . enc)
  (let ((p (apply open-output-file path enc)))
    (write-string decl p)
    (write-string "<cases>\n" p)
    (let loop ((i 0))
      (when (< i n)
        (write-string "  <case id=\"" p)
        (write i p)
        (write-string "\" name=\"Zürich &amp; Bern\"><!-- c --><?pi x?>" p)
        (write-string "<cw>1.5</cw><t>a &lt; b <![CDATA[<raw> & ]]> ä</t></case>\n" p)
        (loop (+ i 1))))
    (write-string "</cases>\n" p)
    (close-port p)))

;; events by type, the sum of the ids, the characters of the texts
(define (summary path)
  (let ((r (open-xml-file path)))
    (let loop ((elements 0) (ends 0) (texts 0) (comments 0) (pis 0) (ids 0) (chars 0) (vals 0))
      (if (xml-read r)
          (let ((ty (xml-node-type r)))
            (cond ((and (eq? ty 'element) (member (xml-name r) '("cw" "t")))
                   ;; xml-value reads to the element's end
                   (loop (+ elements 1) (+ ends 1) texts comments pis ids chars
                         (+ vals (string-length (xml-value r)))))
                  ((eq? ty 'element)
                   (let ((id (xml-attribute r "id")))
                     (loop (+ elements 1) ends texts comments pis
                           (+ ids (if id (string->number id) 0))
                           (+ chars (let ((a (xml-attribute r "name"))) (if a (string-length a) 0)))
                           vals)))
                  ((eq? ty 'end-element) (loop elements (+ ends 1) texts comments pis ids chars vals))
                  ((eq? ty 'text) (loop elements ends (+ texts 1) comments pis ids chars vals))
                  ((eq? ty 'comment) (loop elements ends texts (+ comments 1) pis ids chars vals))
                  ((eq? ty 'pi) (loop elements ends texts comments (+ pis 1) ids chars vals))
                  (else (loop elements ends texts comments pis ids chars vals))))
          (begin
            (close-xml r)
            (list elements ends texts comments pis ids chars vals))))))

(for-each
 (lambda (spec)
   (let ((path "xmlstream-test.xml"))
     (apply write-doc path spec)
     (write (summary path)) (newline)
     (delete-file path)))
 '(("")
   ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
   ("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?>\n" latin-1)
   ("<?xml version=\"1.0\" encoding=\"UTF-16\"?>\n" utf-16)))

;; an error far into the file: its row and column
(let ((p (open-output-file "xmlstream-bad.xml")))
  (write-string "<a>\n" p)
  (let loop ((i 0))
    (when (< i 30000)
      (write-string "<b x=\"1\">text ä</b>\n" p)
      (loop (+ i 1))))
  (write-string "<b>bad</c></a>\n" p)
  (close-port p))
(let ((r (open-xml-file "xmlstream-bad.xml")))
  (write (guard (e (#t (error-object-message e)))
           (let loop ((k 0)) (if (xml-read r) (loop (+ k 1)) k))))
  (newline))
(delete-file "xmlstream-bad.xml")
