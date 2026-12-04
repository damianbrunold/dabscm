;; Tests for (scm pdf edit).

(import (scheme base)
        (scheme file)
        (scm crypto)
        (scm fs)
        (prefix (scm pdf) w:)
        (scm pdf edit)
        (scm pdf reader)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm pdf edit")

(define dir (mktempdir '(prefix . "scm-pdf-edit-test")))
(define (path name) (string-append dir "/" name))

;; --- sources --------------------------------------------------------------

;; A document whose page i (from 1) is i*100 points wide, with a
;; bookmark per page and the text "<prefix><i>" on each.
(define (make-source prefix n)
  (let ((doc (w:make-pdf)))
    (let ((font (w:pdf-use-font doc 'helvetica)))
      (do ((i 1 (+ i 1))) ((> i n))
        (let ((p (w:pdf-add-page! doc (* i 100) 500)))
          (w:pdf-draw-text p font 10 10 10
                           (string-append prefix (number->string i)))
          (w:pdf-add-outline! doc p
                              (string-append prefix " page "
                                             (number->string i))))))
    (w:pdf-set-metadata! doc 'title (string-append "Doc " prefix))
    (w:pdf->bytevector doc)))

(define a (make-source "A" 3))
(define b (make-source "B" 2))

(define (widths x)
  (map pdf-page-width (pdf-pages (read-pdf-from-bytevector x))))

(define (outline x)
  (let walk ((items (pdf-outline (read-pdf-from-bytevector x))))
    (map (lambda (i)
           (let ((children (walk (pdf-outline-item-children i))))
             (if (null? children)
                 (list (pdf-outline-item-title i) (pdf-outline-item-page i))
                 (list (pdf-outline-item-title i)
                       (pdf-outline-item-page i)
                       children))))
         items)))

(define (title x) (cdr (assq 'Title (pdf-info (read-pdf-from-bytevector x)))))

;; the operators of the content of page i (from 0) of x
(define (operators x i)
  (let ((d (read-pdf-from-bytevector x)))
    (map car
         (pdf-content-operations (apply
                                  bytevector-append
                                  (map pdf-stream-data
                                       (pdf-page-contents
                                        (list-ref (pdf-pages d) i))))))))

(define (file-bytes f)
  (let* ((p (open-binary-input-file f))
         (bv (read-bytevector 10000000 p)))
    (close-port p)
    bv))

;; the number of distinct elements of a list of numbers
(define (delete-duplicates* l)
  (let loop ((l l) (acc '()))
    (cond ((null? l) (reverse acc))
          ((memv (car l) acc) (loop (cdr l) acc))
          (else (loop (cdr l) (cons (car l) acc))))))

(define (filter-do ops)
  (let loop ((ops ops))
    (cond ((null? ops) '())
          ((string=? (car ops) "Do") (cons (car ops) (loop (cdr ops))))
          (else (loop (cdr ops))))))

;; --- page numbers -----------------------------------------------------------

(test-equal '(1 2 3 7 10 11 12) (pdf-page-numbers "1-3,7,10-" 12))
(test-equal '(3 2 1) (pdf-page-numbers "last-1" 3))
(test-equal '(5 4 3) (pdf-page-numbers "5-3" 6))
(test-equal '(1 2 3) (pdf-page-numbers "-3" 6))
(test-equal '(2 2) (pdf-page-numbers " 2 , 2 " 6))
(test-equal '(1 2 3) (pdf-page-numbers #t 3))
(test-equal '(2) (pdf-page-numbers 2 3))
(test-equal '(3 1) (pdf-page-numbers '(3 1) 3))
(test-error (pdf-page-numbers "4" 3))
(test-error (pdf-page-numbers "0" 3))
(test-error (pdf-page-numbers "x" 3))
(test-error (pdf-page-numbers '(1 9) 3))

;; --- merge ------------------------------------------------------------------

(let ((m (pdf-merge (list a b) #f)))
  (test-equal '(100 200 300 100 200) (widths m))
  (test-equal "Doc A" (title m))
  (test-equal '(("A page 1" 0)
                ("A page 2" 1)
                ("A page 3" 2)
                ("B page 1" 3)
                ("B page 2" 4))
              (outline m))
  (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q") (operators m 3)))

;; page selections, a document and a bytevector as inputs
(let
    ((m (pdf-merge (list (cons a "3,1") (read-pdf-from-bytevector b))
                   #f
                   '((bookmarks . files) (info . ((Title . "Merged")))))))
  (test-equal '(300 100 100 200) (widths m))
  (test-equal "Merged" (title m))
  (test-equal '(("Doc A" 0 (("A page 1" 1) ("A page 3" 0)))
                ("Doc B" 2 (("B page 1" 2) ("B page 2" 3))))
              (outline m)))

(test-equal '() (outline (pdf-merge (list a b) #f '((bookmarks . none)))))

;; files
(let ((fa (path "a.pdf"))
      (out (path "ab.pdf")))
  ;; a without its title
  (let ((p (open-binary-output-file fa)))
    (write-bytevector (pdf-merge (list a) #f '((info . ((Title . #f))))) p)
    (close-port p))
  (test-equal out (pdf-merge (list fa fa) out))
  (test-equal '(100 200 300 100 200 300) (widths (file-bytes out)))
  ;; a file name titles a bookmark when the document has no title
  (test-equal '("a.pdf")
              (map car
                   (outline (pdf-merge (list fa)
                                       #f
                                       '((bookmarks . files)))))))

;; --- extract, delete, rotate, blank pages ------------------------------------

(let ((x (pdf-extract-pages a "3,1,1" #f)))
  (test-equal '(300 100 100) (widths x))
  (test-equal "Doc A" (title x))
  (test-equal '(("A page 1" 1) ("A page 3" 0)) (outline x))
  ;; the font is copied once and shared
  (let* ((d (read-pdf-from-bytevector x))
         (fonts (map (lambda (p)
                       (pdf-ref-number (pdf-dict-ref
                                        (pdf-resolve
                                         d
                                         (pdf-dict-ref (pdf-page-resources p)
                                                       'Font))
                                        'F1)))
                     (pdf-pages d))))
    (test-equal 1 (length (delete-duplicates* fonts)))))

(test-equal '(100 300) (widths (pdf-delete-pages a "2" #f)))
(test-equal '(("A page 1" 0) ("A page 3" 1))
            (outline (pdf-delete-pages a "2" #f)))
(test-error (pdf-delete-pages a #t #f))

(let ((r (pdf-rotate-pages a "1,3" 90 #f)))
  (test-equal '(90 0 90)
              (map pdf-page-rotation
                   (pdf-pages (read-pdf-from-bytevector r))))
  (test-equal '(500 200 500) (widths r))
  (test-equal '(180 0 180)
              (map pdf-page-rotation
                   (pdf-pages (read-pdf-from-bytevector
                               (pdf-rotate-pages r "1,3" -270 #f))))))
(test-error (pdf-rotate-pages a #t 45 #f))

(let ((x (pdf-insert-blank-pages a '(0 2 3 3) #f)))
  (test-equal '(100 100 200 200 300 300 300) (widths x))
  (test-equal '() (operators x 0))
  (test-equal '(("A page 1" 1) ("A page 2" 2) ("A page 3" 4)) (outline x)))
(test-error (pdf-insert-blank-pages a '(4) #f))

;; --- split --------------------------------------------------------------------

(test-equal '((100 200) (300)) (map widths (pdf-split a 2)))
(test-equal '((300 200) (100)) (map widths (pdf-split a '("3-2" "1"))))
(test-equal '((100) (200) (300)) (map widths (pdf-split a 'bookmarks)))
(test-equal '((100 200 300))
            (map widths
                 (pdf-split (pdf-merge (list a) #f '((bookmarks . none)))
                            'bookmarks)))
(let ((files (pdf-split a 1 (path "part"))))
  (test-equal (list (path "part-1.pdf")
                    (path "part-2.pdf")
                    (path "part-3.pdf"))
              files)
  (test-equal '(300) (widths (file-bytes (path "part-3.pdf"))))
  (for-each delete-file files))

;; --- overlay, underlay, stamps, n-up ------------------------------------------

(let ((o (pdf-overlay a b "2-3" #f)))
  (test-equal '(100 200 300) (widths o))
  ;; page 1 untouched, page 2 gets page 2 of b drawn after its content
  (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q") (operators o 0))
  (test-equal '("q" "q" "BT" "Tf" "Td" "Tj" "ET" "Q" "Q" "q" "cm" "Do" "Q")
              (operators o 1))
  ;; b has no page 3
  (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q") (operators o 2))
  (let* ((d (read-pdf-from-bytevector o))
         (xobjects (pdf-resolve d
                                (pdf-dict-ref
                                 (pdf-page-resources (cadr (pdf-pages d)))
                                 'XObject)))
         (form (pdf-resolve d (cdar (pdf-dict-entries xobjects)))))
    (test-equal 'Form (pdf-dict-ref form 'Subtype))
    (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q")
                (map car (pdf-content-operations (pdf-stream-data form))))))

;; a one-page underlay goes below every page
(let ((u (pdf-underlay a (pdf-extract-pages b "1" #f) #t #f)))
  (test-equal '("q" "cm" "Do" "Q" "q" "BT" "Tf" "Td" "Tj" "ET" "Q")
              (operators u 2)))

(let
    ((s (pdf-stamp-pages (pdf-rotate-pages a "2" 90 #f)
                         (lambda (doc page number count)
                           (when (> number 1)
                             (w:pdf-draw-text
                              page
                              (w:pdf-use-font doc 'courier)
                              8
                              5
                              5
                              (string-append (number->string number)
                                             "/"
                                             (number->string count)))))
                         #f)))
  (test-equal '(100 500 300) (widths s))
  (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q") (operators s 0))
  (test-equal "Q" (car (reverse (operators s 1))))
  (test-equal "Do" (cadr (reverse (operators s 2))))
  ;; page 2 is turned: the stamp is turned back to stay upright
  (let*
      ((ops (pdf-content-operations (apply
                                     bytevector-append
                                     (map
                                      pdf-stream-data
                                      (pdf-page-contents
                                       (cadr
                                        (pdf-pages
                                         (read-pdf-from-bytevector s)))))))))
    (test-equal '("cm" 0 1 -1 0 200 0) (assoc "cm" ops))))

(let ((n (pdf-n-up (pdf-merge (list a b) #f) 4 #f)))
  (test-equal '(100 100) (widths n))
  (test-equal 4 (length (filter-do (operators n 0))))
  (test-equal 1 (length (filter-do (operators n 1)))))
(let ((n (pdf-n-up a 2 #f '((size . (400 . 600)) (margin . 10)))))
  (test-equal '(600 600) (widths n)))
(test-error (pdf-n-up a 3 #f))

;; --- the builder ----------------------------------------------------------------

(let ((bld (make-pdf-builder))
      (da (read-pdf-from-bytevector a))
      (db (read-pdf-from-bytevector b)))
  (test-assert (pdf-builder? bld))
  (test-equal 0 (pdf-builder-add-page! bld da 2))
  (test-equal 1 (pdf-builder-add-page! bld db (car (pdf-pages db)) 270))
  (test-equal 2 (pdf-builder-add-blank-page! bld 50 60))
  (pdf-builder-rotate-page! bld 2 180)
  (test-equal 3 (pdf-builder-page-count bld))
  (pdf-builder-overlay! bld 2 db 1 '((matrix . (0.5 0 0 0.5 0 0))))
  (pdf-builder-set-info! bld '((Title . "Grüße") (Author . "Anna")))
  (pdf-builder-set-info! bld '((Author . #f) (Subject . "Test")))
  (let ((top (pdf-builder-add-outline! bld "Top" 0)))
    (pdf-builder-add-outline! bld "Child" 2 top)
    (pdf-builder-add-outline! bld "Second child" #f top))
  (let ((x (pdf-builder->bytevector bld)))
    (test-equal '(300 500 50) (widths x))
    (test-equal '(0 270 180)
                (map pdf-page-rotation
                     (pdf-pages (read-pdf-from-bytevector x))))
    (test-equal '((Title . "Grüße") (Subject . "Test"))
                (pdf-info (read-pdf-from-bytevector x)))
    (test-equal '(("Top" 0 (("Child" 2) ("Second child" #f)))) (outline x))
    (test-equal '("q" "cm" "Do" "Q") (operators x 2)))
  ;; writing leaves the builder as it was
  (pdf-builder-add-page! bld da 0)
  (let ((x (pdf-builder->bytevector bld)))
    (test-equal '(300 500 50 100) (widths x))
    (test-equal '(("Top" 0 (("Child" 2) ("Second child" #f)))) (outline x)))
  (pdf-builder-save bld (path "built.pdf"))
  (test-equal 4 (pdf-page-count (read-pdf (path "built.pdf"))))
  (delete-file (path "built.pdf"))
  (test-error (pdf-builder-add-page! bld da 7))
  (test-error (pdf-builder-rotate-page! bld 9 90)))
(test-error (pdf-builder->bytevector (make-pdf-builder)))

;; --- links between pages ------------------------------------------------------------

(define (pad10 n)
  (let ((s (number->string n)))
    (string-append (make-string (- 10 (string-length s)) #\0) s)))

(define linked
  (let loop ((objs (list "<< /Type /Catalog /Pages 2 0 R /Dests 7 0 R >>"
                         "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>"
                         "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [5 0 R 6 0 R] >>"
                         "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>"
                         "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] /Dest [4 0 R /Fit] >>"
                         "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] /A << /S /GoTo /D /two >> >>"
                         "<< /two [4 0 R /XYZ 0 200 0] >>"))
             (num 1)
             (acc "%PDF-1.4\n")
             (offsets '()))
    (if (null? objs)
        (string->utf8 (string-append acc "xref\n0 8\n0000000000 65535 f \n"
                                     (apply
                                      string-append
                                      (map
                                       (lambda (o)
                                         (string-append (pad10 o)
                                                        " 00000 n \n"))
                                       (reverse offsets)))
                                     "trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n"
                                     (number->string (string-length acc))
                                     "\n%%EOF\n"))
        (loop (cdr objs)
              (+ num 1)
              (string-append acc
                             (number->string num)
                             " 0 obj\n"
                             (car objs)
                             "\nendobj\n")
              (cons (string-length acc) offsets)))))

;; the targets of the two links on the first page
(define (link-targets x)
  (let* ((d (read-pdf-from-bytevector x))
         (annots (pdf-resolve d
                              (pdf-dict-ref
                               (pdf-page-dict (car (pdf-pages d)))
                               'Annots))))
    (map (lambda (r)
           (let* ((annot (pdf-resolve d r))
                  (dest (or (pdf-dict-ref annot 'Dest)
                            (pdf-dict-ref
                             (pdf-resolve d (pdf-dict-ref annot 'A))
                             'D)))
                  (target (pdf-resolve d
                                       (vector-ref
                                        (pdf-resolve-destination d dest)
                                        0))))
             (if (pdf-dict? target) (pdf-dict-ref target 'MediaBox) target)))
         (vector->list annots))))

(test-equal (list (vector 0 0 200 200) (vector 0 0 200 200))
            (link-targets (pdf-extract-pages linked #t #f)))
;; without the target page the links go nowhere
(test-equal (list pdf-null pdf-null)
            (link-targets (pdf-extract-pages linked "1" #f)))

;; --- an encrypted source is written decrypted ---------------------------------------

(define fx-rc4-40
  (base64-decode (string-append
                  "JVBERi0xLjQKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIg"
                  "MCBSL091dGxpbmVzIDcgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4KZW5kb2Jq"
                  "CgoyIDAgb2JqCjw8L1R5cGUvUGFnZXMvS2lkc1szIDAgUiA0IDAgUl0vQ291bnQg"
                  "Mj4+CmVuZG9iagoKMyAwIG9iago8PC9UeXBlL1BhZ2UvUGFyZW50IDIgMCBSL01l"
                  "ZGlhQm94WzAgMCAyMDAgMTAwXS9SZXNvdXJjZXM8PC9Gb250PDwvRjEgNSAwIFI+"
                  "Pj4+L0NvbnRlbnRzIDkgMCBSPj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFn"
                  "ZS9QYXJlbnQgMiAwIFIvTWVkaWFCb3hbMCAwIDEwMCAyMDBdL1Jlc291cmNlczw8"
                  "L0ZvbnQ8PC9GMSA1IDAgUj4+Pj4+PgplbmRvYmoKCjUgMCBvYmoKPDwvVHlwZS9G"
                  "b250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbnQvSGVsdmV0aWNhL0VuY29kaW5nL1dp"
                  "bkFuc2lFbmNvZGluZz4+CmVuZG9iagoKNiAwIG9iago8PC9UaXRsZTw5OTI3NjQ4"
                  "MzNCNjU+L1BhcmVudCA3IDAgUi9EZXN0WzQgMCBSL1hZWiAwIDIwMCBudWxsXT4+"
                  "CmVuZG9iagoKNyAwIG9iago8PC9UeXBlL091dGxpbmVzL0ZpcnN0IDYgMCBSL0xh"
                  "c3QgNiAwIFIvQ291bnQgMT4+CmVuZG9iagoKOCAwIG9iago8PC9UaXRsZTwwOThB"
                  "NzNFMTQzOThBMj4vQXV0aG9yPDFCODY3OEUxNTM5OD4+PgplbmRvYmoKCjkgMCBv"
                  "YmoKPDwvRmlsdGVyL0ZsYXRlRGVjb2RlL0xlbmd0aCA1Mj4+CnN0cmVhbQpGF24J"
                  "mvUgV50FqSUJFPNmaNbQJhRCraAJf++MssGb8gCQC/ppyn/Vsup1pRqODf2JaqAc"
                  "CmVuZHN0cmVhbQplbmRvYmoKCnhyZWYKMCAxMAowMDAwMDAwMDAwIDY1NTM2IGYg"
                  "CjAwMDAwMDAwMTYgMDAwMDAgbiAKMDAwMDAwMDA5OCAwMDAwMCBuIAowMDAwMDAw"
                  "MTU2IDAwMDAwIG4gCjAwMDAwMDAyNjkgMDAwMDAgbiAKMDAwMDAwMDM2NyAwMDAw"
                  "MCBuIAowMDAwMDAwNDU2IDAwMDAwIG4gCjAwMDAwMDA1MzcgMDAwMDAgbiAKMDAw"
                  "MDAwMDYwMyAwMDAwMCBuIAowMDAwMDAwNjY3IDAwMDAwIG4gCgp0cmFpbGVyCjw8"
                  "L1NpemUgMTAvSW5mbyA4IDAgUi9Sb290IDEgMCBSL0lEWzwwQzA2RDg0NzRFOTgx"
                  "N0M0MThCQUQ2QjE0OUMyNTgzQz48QTE0NzE2NEI1MERGNTcxMzE4MDM2OENBMjEw"
                  "Rjc5NzQ+XS9FbmNyeXB0PDwvRmlsdGVyL1N0YW5kYXJkL1IgMi9WIDEvTGVuZ3Ro"
                  "IDQwL1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvTzxDOTI0MjI2ODdGQUNFRTY4"
                  "NkUzNzNGMTBCNUM3RDA0NzM4MDUzMTUyRjdFMkVFMzBFMTFDNjlFQzQ0MjU3NkFC"
                  "Pi9VPDU5MjExRjlFODkyNDgwNDg5MjMyQjFGRDM1RkNDMTUwRDY3NzJDNTJCOUI4"
                  "RkUxNDhERTRCNjQyQ0U5QUI5MEQ+Pj4+PgpzdGFydHhyZWYKNzg3CiUlRU9GCg==")))

(let ((x (pdf-extract-pages fx-rc4-40 #t #f)))
  (test-assert (pdf-encrypted? (read-pdf-from-bytevector fx-rc4-40)))
  (test-equal #f (pdf-encrypted? (read-pdf-from-bytevector x)))
  (test-equal "Fixture" (title x))
  (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q") (operators x 0)))

(delete-file (path "a.pdf"))
(delete-file (path "ab.pdf"))
(delete-directory dir)

(test-end "scm pdf edit")
