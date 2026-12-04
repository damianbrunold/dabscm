;; Generate runtime/normalization.zig from the Unicode Character Database.
;;
;; Usage: scm scm-native/tools/gen-normalization.scm [ucd-dir]   (default /usr/share/unicode)
;;
;; Reads UnicodeData.txt (canonical combining classes, decomposition
;; mappings) and DerivedNormalizationProps.txt (Full_Composition_Exclusion),
;; and writes the sorted tables that runtime/normalize.zig searches: the
;; combining classes that are not 0, the decompositions (canonical or
;; compatibility), and the canonical compositions (pairs of the canonical
;; decompositions of two characters, without the exclusions). Hangul is
;; computed, not tabled.

(import (scheme base)
        (scheme char)
        (scheme file)
        (scheme process-context)
        (scheme write)
        (srfi 1)
        (srfi 132)
        (scm fs)
        (scm string))

(define ucd-dir (if (pair? (cdr (command-line))) (cadr (command-line)) "/usr/share/unicode"))
(define native-dir (directory-name (directory-name (normalized-path (absolute-path (car (command-line)))))))
(define out-file (join-path native-dir "runtime" "normalization.zig"))

(define (ucd name) (join-path ucd-dir name))

(define (read-lines file)
  (call-with-input-file file
    (lambda (p)
      (let loop ((acc '()))
        (let ((l (read-line p)))
          (if (eof-object? l) (reverse acc) (loop (cons l acc))))))))

(define (trim s)
  (let* ((n (string-length s))
         (a (let loop ((i 0)) (if (and (< i n) (char-whitespace? (string-ref s i))) (loop (+ i 1)) i)))
         (b (let loop ((j n)) (if (and (> j a) (char-whitespace? (string-ref s (- j 1)))) (loop (- j 1)) j))))
    (substring s a b)))

(define (hex s) (string->number (trim s) 16))

(define (split s c)
  (let loop ((i 0) (start 0) (acc '()))
    (cond ((= i (string-length s)) (reverse (cons (substring s start i) acc)))
          ((char=? (string-ref s i) c) (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
          (else (loop (+ i 1) start acc)))))

(define (string-index s c)
  (let loop ((i 0)) (if (char=? (string-ref s i) c) i (loop (+ i 1)))))

(define (string-index* s c)
  (let loop ((i 0))
    (cond ((= i (string-length s)) #f)
          ((char=? (string-ref s i) c) i)
          (else (loop (+ i 1))))))

(define data-lines
  (filter (lambda (l) (> (string-length l) 0)) (read-lines (ucd "UnicodeData.txt"))))

;; (code ccc decomposition-field)
(define records
  (map (lambda (l)
         (let ((f (split l #\;)))
           (list (hex (list-ref f 0)) (string->number (list-ref f 3)) (list-ref f 5))))
       data-lines))

(define ccc-entries
  (list-sort (lambda (a b) (< (car a) (car b)))
             (filter-map (lambda (r) (and (> (cadr r) 0) (cons (car r) (cadr r)))) records)))

;; (code compat? (cp ...))
(define decompositions
  (list-sort (lambda (a b) (< (car a) (car b)))
             (filter-map (lambda (r)
                           (let ((d (trim (caddr r))))
                             (and (> (string-length d) 0)
                                  (let* ((compat? (char=? (string-ref d 0) #\<))
                                         (d (if compat?
                                                (trim (substring d (+ 1 (string-index d #\>)) (string-length d)))
                                                d)))
                                    (list (car r) compat?
                                          (map hex (filter (lambda (x) (> (string-length x) 0))
                                                           (split d #\space))))))))
                         records)))

;; Full_Composition_Exclusion code points
(define exclusions
  (let ((h (make-vector #x110000 #f)))
    (for-each (lambda (l)
                (let ((l (let ((c (string-index* l #\#))) (if c (substring l 0 c) l))))
                  (when (> (string-length (trim l)) 0)
                    (let ((f (split l #\;)))
                      (when (string=? (trim (cadr f)) "Full_Composition_Exclusion")
                        (let* ((r (trim (car f)))
                               (dots (string-index* r #\.)))
                          (let ((lo (hex (if dots (substring r 0 dots) r)))
                                (hi (hex (if dots (substring r (+ dots 2) (string-length r)) r))))
                            (do ((c lo (+ c 1))) ((> c hi)) (vector-set! h c #t)))))))))
              (read-lines (ucd "DerivedNormalizationProps.txt")))
    h))

;; ((first . second) . composite), sorted by first then second
(define compositions
  (list-sort (lambda (a b) (or (< (caar a) (caar b))
                               (and (= (caar a) (caar b)) (< (cdar a) (cdar b)))))
             (filter-map (lambda (d)
                           (and (not (cadr d))
                                (= (length (caddr d)) 2)
                                (not (vector-ref exclusions (car d)))
                                (cons (cons (car (caddr d)) (cadr (caddr d))) (car d))))
                         decompositions)))

(define (hex-string n) (string-append "0x" (string-upcase (number->string n 16))))

(define (write-array p name type items item->string)
  (write-string (string-append "pub const " name " = [_]" type "{\n") p)
  (let loop ((items items) (col 0))
    (unless (null? items)
      (let ((s (string-append (item->string (car items)) ",")))
        (cond ((= col 0) (write-string "    " p) (write-string s p) (loop (cdr items) (+ 4 (string-length s))))
              ((> (+ col 1 (string-length s)) 100)
               (write-string "\n    " p) (write-string s p) (loop (cdr items) (+ 4 (string-length s))))
              (else (write-string " " p) (write-string s p) (loop (cdr items) (+ col 1 (string-length s))))))))
  (write-string "\n};\n\n" p))

(call-with-output-file out-file
  (lambda (p)
    (write-string "//! Generated by tools/gen-normalization.scm from the Unicode Character\n" p)
    (write-string "//! Database; do not edit. Sorted tables, searched by runtime/normalize.zig.\n\n" p)
    (write-string "/// canonical combining classes that are not 0\n" p)
    (write-array p "ccc_code" "u21" (map car ccc-entries) hex-string)
    (write-array p "ccc_value" "u8" (map cdr ccc-entries) number->string)
    (write-string "/// decompositions: code, its mapping at decomp_data[start .. start + len],\n" p)
    (write-string "/// and whether it is a compatibility one\n" p)
    (write-array p "decomp_code" "u21" (map car decompositions) hex-string)
    (let loop ((ds decompositions) (pos 0) (starts '()))
      (if (null? ds)
          (write-array p "decomp_start" "u16" (reverse starts) number->string)
          (loop (cdr ds) (+ pos (length (caddr (car ds)))) (cons pos starts))))
    (write-array p "decomp_len" "u8" (map (lambda (d) (length (caddr d))) decompositions) number->string)
    (write-array p "decomp_compat" "bool" (map cadr decompositions) (lambda (b) (if b "true" "false")))
    (write-array p "decomp_data" "u21" (append-map caddr decompositions) hex-string)
    (write-string "/// canonical compositions: first, second, composite (sorted by first, second)\n" p)
    (write-array p "comp_first" "u21" (map caar compositions) hex-string)
    (write-array p "comp_second" "u21" (map cdar compositions) hex-string)
    (write-array p "comp_result" "u21" (map cdr compositions) hex-string)))

(display (string-append "wrote " out-file ": "
                        (number->string (length ccc-entries)) " combining classes, "
                        (number->string (length decompositions)) " decompositions, "
                        (number->string (length compositions)) " compositions\n"))
