(define-library (scm pdf reader)
  (import (scheme base)
          (scheme file)
          (srfi 69)
          (srfi 151)
          (scm compression)
          (scm crypto))
  (export pdf-array-ref
          pdf-content-operations
          pdf-dict
          pdf-dict-entries
          pdf-dict-ref
          pdf-dict?
          pdf-document?
          pdf-encrypted?
          pdf-info
          pdf-null
          pdf-null?
          pdf-object
          pdf-object-numbers
          pdf-outline
          pdf-outline-item-children
          pdf-outline-item-page
          pdf-outline-item-title
          pdf-outline-item?
          pdf-page-contents
          pdf-page-count
          pdf-page-crop-box
          pdf-page-dict
          pdf-page-height
          pdf-page-index
          pdf-page-media-box
          pdf-page-ref
          pdf-page-resources
          pdf-page-rotation
          pdf-page-width
          pdf-page?
          pdf-pages
          pdf-ref
          pdf-ref-generation
          pdf-ref-number
          pdf-ref?
          pdf-resolve
          pdf-resolve-destination
          pdf-root
          pdf-stream
          pdf-stream-data
          pdf-stream-dict
          pdf-stream-filters
          pdf-stream-raw
          pdf-stream?
          pdf-string
          pdf-string->string
          pdf-string-bytes
          pdf-string?
          pdf-trailer
          pdf-version
          read-pdf
          read-pdf-from-bytevector
          read-pdf-meta)
  (begin

    ;; --------------------------------------------------------------
    ;; Reader for PDF files, pure Scheme on (scm compression) and
    ;; (scm crypto).
    ;;
    ;; - objects: the lexer and parser over the whole file in a
    ;;   bytevector; indirect objects load on first use and are cached
    ;; - cross references: classic tables, xref streams, hybrid files,
    ;;   incremental updates (/Prev), object streams; a damaged file is
    ;;   rebuilt by scanning for "N G obj"
    ;; - filters: Flate and LZW (with PNG and TIFF predictors),
    ;;   ASCIIHex, ASCII85, RunLength; image filters (DCT, JPX, JBIG2,
    ;;   CCITTFax) stay encoded
    ;; - the standard security handler: RC4 40-128 bit, AES-128 and
    ;;   AES-256 (R2 to R6), with the empty or a given password
    ;; - the page tree with inherited attributes, the document info and
    ;;   the outline
    ;;
    ;; Object model: names are symbols, strings are pdf-string records
    ;; holding bytes, arrays are vectors, dictionaries are pdf-dict
    ;; records (an alist with symbol keys), references are pdf-ref
    ;; records, streams are pdf-stream records, null is pdf-null.
    ;; Numbers and booleans are themselves.
    ;; --------------------------------------------------------------

    ;; --- object model ----------------------------------------------

    (define-record-type <pdf-ref>
      (pdf-ref number generation)
      pdf-ref?
      (number pdf-ref-number)
      (generation pdf-ref-generation))

    (define-record-type <pdf-string>
      (pdf-string bytes)
      pdf-string?
      (bytes pdf-string-bytes))

    (define-record-type <pdf-dict>
      (%make-pdf-dict entries)
      pdf-dict?
      (entries pdf-dict-entries))

    ;; raw: the bytes between "stream" and "endstream", decrypted but
    ;; not decoded. resolve: follows references in the dictionary.
    (define-record-type <pdf-stream>
      (%make-pdf-stream dict raw resolve)
      pdf-stream?
      (dict pdf-stream-dict)
      (raw pdf-stream-raw)
      (resolve pdf-stream-resolver))

    (define-record-type <pdf-null-type>
      (make-pdf-null)
      pdf-null?)

    (define pdf-null (make-pdf-null))

    ;; A keyword token (operator in content streams, obj, R, ...).
    (define-record-type <keyword>
      (make-keyword name)
      keyword?
      (name keyword-name))

    (define (pdf-dict . args)
      "Syntax: (pdf-dict key1 value1 key2 value2 ...)
Library: (scm pdf reader)
Description: Makes a PDF dictionary from alternating symbol keys and
  values, in the object model of (scm pdf reader): symbols are names,
  pdf-string records strings, vectors arrays.
Example:
  (pdf-dict-ref (pdf-dict 'Type 'Page 'Rotate 90) 'Rotate) => 90"
      (let loop ((args args) (acc '()))
        (cond ((null? args) (%make-pdf-dict (reverse acc)))
              ((null? (cdr args)) (error "pdf-dict: odd number of arguments"))
              (else (loop (cddr args)
                          (cons (cons (car args) (cadr args)) acc))))))

    (define (pdf-stream dict data)
      "Syntax: (pdf-stream dict bytevector)
Library: (scm pdf reader)
Description: Makes a PDF stream from a pdf-dict and its data as
  stored, that is encoded with the filters the dictionary names.
Example:
  (pdf-stream-data (pdf-stream (pdf-dict) (bytevector 113 32 81)))
    => #u8(113 32 81)"
      (%make-pdf-stream dict data (lambda (x) x)))

    (define (pdf-dict-ref dict key . default)
      "Syntax: (pdf-dict-ref dict key [default])
Library: (scm pdf reader)
Description: The value of the symbol key in the pdf-dict dict, or
  default (#f when not given) if the key is absent. A stream may be
  given for dict and stands for its dictionary. The value is returned
  as stored: an indirect value is a pdf-ref, see pdf-resolve.
Example:
  (pdf-dict-ref (pdf-page-dict page) 'Rotate 0) => 0"
      (let* ((d (if (pdf-stream? dict) (pdf-stream-dict dict) dict))
             (e (and (pdf-dict? d) (assq key (pdf-dict-entries d)))))
        (cond (e (cdr e))
              ((pair? default) (car default))
              (else #f))))

    (define (pdf-array-ref v i)
      "Syntax: (pdf-array-ref array index)
Library: (scm pdf reader)
Description: Element index of the PDF array (a vector), or #f when
  array is not a vector or index is out of range.
Example: (pdf-array-ref (vector 0 0 595 842) 2) => 595"
      (and (vector? v) (< -1 i (vector-length v)) (vector-ref v i)))

    ;; --- bytes and characters ---------------------------------------

    (define (white? b)
      (or (= b 32) (= b 10) (= b 13) (= b 9) (= b 12) (= b 0)))

    (define (delimiter? b)
      (or (= b 40)
          (= b 41)
          (= b 60)
          (= b 62)
          (= b 91)
          (= b 93)
          (= b 123)
          (= b 125)
          (= b 47)
          (= b 37)))

    (define (regular? b) (not (or (white? b) (delimiter? b))))

    (define (digit? b) (and (>= b 48) (<= b 57)))

    (define (hex-value b)
      (cond ((and (>= b 48) (<= b 57)) (- b 48))
            ((and (>= b 65) (<= b 70)) (- b 55))
            ((and (>= b 97) (<= b 102)) (- b 87))
            (else #f)))

    (define (bytes->latin1 bv start end)
      (let ((s (make-string (- end start))))
        (do ((i start (+ i 1))) ((= i end) s)
          (string-set! s
                       (- i start)
                       (integer->char (bytevector-u8-ref bv i))))))

    (define (string->bytes s)
      (let* ((n (string-length s))
             (bv (make-bytevector n)))
        (do ((i 0 (+ i 1))) ((= i n) bv)
          (bytevector-u8-set! bv i
                              (bitwise-and (char->integer (string-ref s i))
                                           255)))))

    ;; Position of the bytes of string pat in bv at or after start, or #f.
    (define (search-forward bv pat start)
      (let ((p (string->bytes pat))
            (n (bytevector-length bv)))
        (let ((m (bytevector-length p)))
          (let loop ((i start))
            (cond ((> (+ i m) n) #f)
                  ((let match ((j 0))
                     (or (= j m)
                         (and (= (bytevector-u8-ref bv (+ i j))
                                 (bytevector-u8-ref p j))
                              (match (+ j 1)))))
                   i)
                  (else (loop (+ i 1))))))))

    ;; Position of the last occurrence of pat that starts before end.
    (define (search-backward bv pat end)
      (let* ((p (string->bytes pat))
             (m (bytevector-length p)))
        (let loop ((i (- (min end (bytevector-length bv)) m)))
          (cond ((< i 0) #f)
                ((let match ((j 0))
                   (or (= j m)
                       (and (= (bytevector-u8-ref bv (+ i j))
                               (bytevector-u8-ref p j))
                            (match (+ j 1)))))
                 i)
                (else (loop (- i 1)))))))

    (define (bytes-at? bv pos pat)
      (let ((m (string-length pat)))
        (and (<= (+ pos m) (bytevector-length bv))
             (let loop ((j 0))
               (or (= j m)
                   (and (= (bytevector-u8-ref bv (+ pos j))
                           (char->integer (string-ref pat j)))
                        (loop (+ j 1))))))))

    (define (concat-bytevectors lst)
      (let* ((total (let loop ((l lst) (n 0))
                      (if (null? l)
                          n
                          (loop (cdr l) (+ n (bytevector-length (car l)))))))
             (out (make-bytevector total)))
        (let loop ((l lst) (pos 0))
          (if (null? l)
              out
              (begin
                (bytevector-copy! out pos (car l))
                (loop (cdr l) (+ pos (bytevector-length (car l)))))))))

    ;; A growable byte buffer.
    (define-record-type <buffer>
      (%make-buffer bytes length)
      buffer?
      (bytes buffer-bytes set-buffer-bytes!)
      (length buffer-length set-buffer-length!))

    (define (make-buffer) (%make-buffer (make-bytevector 256) 0))

    (define (buffer-add! b byte)
      (let ((n (buffer-length b)))
        (when (= n (bytevector-length (buffer-bytes b)))
          (let ((new (make-bytevector (* 2 n))))
            (bytevector-copy! new 0 (buffer-bytes b))
            (set-buffer-bytes! b new)))
        (bytevector-u8-set! (buffer-bytes b) n byte)
        (set-buffer-length! b (+ n 1))))

    (define (buffer-add-bytes! b bv start end)
      (do ((i start (+ i 1))) ((= i end))
        (buffer-add! b (bytevector-u8-ref bv i))))

    (define (buffer->bytevector b)
      (bytevector-copy (buffer-bytes b) 0 (buffer-length b)))

    ;; --- lexer ------------------------------------------------------

    ;; Position after white space and comments from pos.
    (define (skip-white bv pos)
      (let ((n (bytevector-length bv)))
        (let loop ((i pos))
          (cond ((>= i n) n)
                ((white? (bytevector-u8-ref bv i)) (loop (+ i 1)))
                ((= (bytevector-u8-ref bv i) 37) ; %
                 (let skip ((j i))
                   (cond ((>= j n) n)
                         ((memv (bytevector-u8-ref bv j) '(10 13)) (loop j))
                         (else (skip (+ j 1))))))
                (else i)))))

    ;; End of the run of regular characters from pos.
    (define (regular-end bv pos)
      (let ((n (bytevector-length bv)))
        (let loop ((i pos))
          (if (and (< i n) (regular? (bytevector-u8-ref bv i)))
              (loop (+ i 1))
              i))))

    ;; The number in bytes [start, end), or #f. Lenient about repeated
    ;; signs and a trailing point, as viewers are.
    (define (parse-number bv start end)
      (let loop ((i start) (neg? #f) (int 0) (frac #f) (scale 1) (digits 0))
        (if (= i end)
            (and (> digits 0)
                 (let ((v (if frac (+ int (/ frac scale)) int)))
                   (let ((v (if neg? (- v) v))) (if frac (inexact v) v))))
            (let ((b (bytevector-u8-ref bv i)))
              (cond ((digit? b)
                     (if frac
                         (loop (+ i 1)
                               neg?
                               int
                               (+ (* frac 10) (- b 48))
                               (* scale 10)
                               (+ digits 1))
                         (loop (+ i 1)
                               neg?
                               (+ (* int 10) (- b 48))
                               frac
                               scale
                               (+ digits 1))))
                    ((and (= b 46) (not frac))
                     (loop (+ i 1) neg? int 0 1 digits))
                    ((and (= b 45) (= digits 0) (not frac))
                     (loop (+ i 1) (not neg?) int frac scale digits))
                    ((and (= b 43) (= digits 0) (not frac))
                     (loop (+ i 1) neg? int frac scale digits))
                    (else #f))))))

    (define (number-start? b) (or (digit? b) (= b 43) (= b 45) (= b 46)))

    ;; A literal string starting after its "(" at pos: (values bytes pos').
    (define (read-literal-string bv pos)
      (let ((n (bytevector-length bv))
            (out (make-buffer)))
        (let loop ((i pos) (depth 1))
          (if (>= i n)
              (values (buffer->bytevector out) n)
              (let ((b (bytevector-u8-ref bv i)))
                (cond ((= b 92) ; backslash
                       (if (>= (+ i 1) n)
                           (loop (+ i 1) depth)
                           (let ((c (bytevector-u8-ref bv (+ i 1))))
                             (cond ((= c 110)
                                    (buffer-add! out 10)
                                    (loop (+ i 2) depth))
                                   ((= c 114)
                                    (buffer-add! out 13)
                                    (loop (+ i 2) depth))
                                   ((= c 116)
                                    (buffer-add! out 9)
                                    (loop (+ i 2) depth))
                                   ((= c 98)
                                    (buffer-add! out 8)
                                    (loop (+ i 2) depth))
                                   ((= c 102)
                                    (buffer-add! out 12)
                                    (loop (+ i 2) depth))
                                   ((and (>= c 48) (<= c 55))
                                    (let oct
                                        ((j (+ i 1))
                                         (v 0)
                                         (k 0))
                                      (if
                                       (and
                                        (< k 3)
                                        (< j n)
                                        (let ((d (bytevector-u8-ref bv j)))
                                          (and (>= d 48) (<= d 55))))
                                       (oct
                                        (+ j 1)
                                        (+ (* v 8)
                                           (- (bytevector-u8-ref bv j) 48))
                                        (+ k 1))
                                       (begin
                                         (buffer-add! out (bitwise-and v 255))
                                         (loop j depth)))))
                                   ((= c 13) ; line continuation
                                    (loop
                                     (if
                                      (and
                                       (< (+ i 2) n)
                                       (= (bytevector-u8-ref bv (+ i 2)) 10))
                                      (+ i 3)
                                      (+ i 2))
                                     depth))
                                   ((= c 10) (loop (+ i 2) depth))
                                   (else (buffer-add! out c)
                                         (loop (+ i 2) depth))))))
                      ((= b 40)
                       (buffer-add! out b)
                       (loop (+ i 1) (+ depth 1)))
                      ((= b 41)
                       (if (= depth 1)
                           (values (buffer->bytevector out) (+ i 1))
                           (begin
                             (buffer-add! out b)
                             (loop (+ i 1) (- depth 1)))))
                      ((= b 13) ; end of line becomes LF
                       (buffer-add! out 10)
                       (loop (if (and (< (+ i 1) n)
                                      (= (bytevector-u8-ref bv (+ i 1)) 10))
                                 (+ i 2)
                                 (+ i 1))
                             depth))
                      (else (buffer-add! out b) (loop (+ i 1) depth))))))))

    ;; A hex string starting after its "<" at pos: (values bytes pos').
    (define (read-hex-string bv pos)
      (let ((n (bytevector-length bv))
            (out (make-buffer)))
        (let loop ((i pos) (high #f))
          (cond ((or (>= i n) (= (bytevector-u8-ref bv i) 62))
                 (when high (buffer-add! out (* high 16)))
                 (values (buffer->bytevector out) (min n (+ i 1))))
                (else (let ((v (hex-value (bytevector-u8-ref bv i))))
                        (cond ((not v) (loop (+ i 1) high))
                              (high (buffer-add! out (+ (* high 16) v))
                                    (loop (+ i 1) #f))
                              (else (loop (+ i 1) v)))))))))

    ;; A name starting after its "/" at pos: (values symbol pos').
    ;; The bytes, after #xx escapes, become the symbol one char per byte.
    (define (read-name bv pos)
      (let ((end (regular-end bv pos))
            (out (make-buffer)))
        (let loop ((i pos))
          (if (>= i end)
              (values (string->symbol (bytes->latin1 (buffer-bytes out)
                                                     0
                                                     (buffer-length out)))
                      end)
              (let ((b (bytevector-u8-ref bv i)))
                (if (and (= b 35)
                         (< (+ i 2) (+ end 1))
                         (< (+ i 2) (bytevector-length bv))
                         (hex-value (bytevector-u8-ref bv (+ i 1)))
                         (hex-value (bytevector-u8-ref bv (+ i 2))))
                    (begin
                      (buffer-add! out
                                   (+ (*
                                       16
                                       (hex-value
                                        (bytevector-u8-ref bv (+ i 1))))
                                      (hex-value
                                       (bytevector-u8-ref bv (+ i 2)))))
                      (loop (+ i 3)))
                    (begin
                      (buffer-add! out b)
                      (loop (+ i 1)))))))))

    ;; The marker returned for the end of an array or dictionary.
    (define close-bracket (make-keyword "]"))
    (define close-dict (make-keyword ">>"))
    (define eof-token (make-keyword ""))

    ;; Reads one token or object at pos: (values object pos').
    ;; refs?: integers followed by "G R" become references.
    ;; stream: called with dict and the position after the dictionary to
    ;; read a following stream, or #f.
    (define (read-object bv pos refs? stream)
      (let* ((n (bytevector-length bv))
             (i (skip-white bv pos)))
        (if (>= i n)
            (values eof-token n)
            (let ((b (bytevector-u8-ref bv i)))
              (cond ((= b 47) (read-name bv (+ i 1)))
                    ((= b 40)
                     (let-values (((s j) (read-literal-string bv (+ i 1))))
                       (values (pdf-string s) j)))
                    ((= b 60)
                     (if (and (< (+ i 1) n)
                              (= (bytevector-u8-ref bv (+ i 1)) 60))
                         (read-dict bv (+ i 2) refs? stream)
                         (let-values (((s j) (read-hex-string bv (+ i 1))))
                           (values (pdf-string s) j))))
                    ((= b 62)
                     (if (and (< (+ i 1) n)
                              (= (bytevector-u8-ref bv (+ i 1)) 62))
                         (values close-dict (+ i 2))
                         (values (make-keyword ">") (+ i 1))))
                    ((= b 91) (read-array bv (+ i 1) refs? stream))
                    ((= b 93) (values close-bracket (+ i 1)))
                    ((or (= b 123) (= b 125) (= b 41))
                     (values (make-keyword (string (integer->char b)))
                             (+ i 1)))
                    (else (let* ((end (let ((e (regular-end bv i)))
                                        (if (= e i) (+ i 1) e)))
                                 (num (and (number-start? b)
                                           (parse-number bv i end))))
                            (cond (num (if
                                        (and refs?
                                             (exact-integer? num)
                                             (>= num 0))
                                        (let
                                            ((ref (try-reference bv end num)))
                                          (if ref
                                              (values (car ref) (cdr ref))
                                              (values num end)))
                                        (values num end)))
                                  ((bytes-at-token? bv i end "true")
                                   (values #t end))
                                  ((bytes-at-token? bv i end "false")
                                   (values #f end))
                                  ((bytes-at-token? bv i end "null")
                                   (values pdf-null end))
                                  (else
                                   (values
                                    (make-keyword (bytes->latin1 bv i end))
                                    end))))))))))

    (define (bytes-at-token? bv start end word)
      (and (= (- end start) (string-length word)) (bytes-at? bv start word)))

    ;; After the integer num ending at pos: "G R" makes a reference
    ;; (pair ref . pos'), otherwise #f.
    (define (try-reference bv pos num)
      (let* ((i (skip-white bv pos))
             (n (bytevector-length bv)))
        (and (< i n)
             (digit? (bytevector-u8-ref bv i))
             (let* ((gend (regular-end bv i))
                    (gen (parse-number bv i gend)))
               (and (exact-integer? gen)
                    (let ((j (skip-white bv gend)))
                      (and (< j n)
                           (= (bytevector-u8-ref bv j) 82) ; R
                           (or (= (+ j 1) n)
                               (not (regular?
                                     (bytevector-u8-ref bv (+ j 1)))))
                           (cons (pdf-ref num gen) (+ j 1)))))))))

    (define (read-array bv pos refs? stream)
      (let loop ((i pos) (acc '()))
        (let-values (((x j) (read-object bv i refs? stream)))
          (cond ((or (eq? x close-bracket) (eq? x eof-token))
                 (values (list->vector (reverse acc)) j))
                ((eq? x close-dict) (loop j acc))
                (else (loop j (cons x acc)))))))

    (define (read-dict bv pos refs? stream)
      (let loop ((i pos) (acc '()))
        (let-values (((k j) (read-object bv i refs? stream)))
          (cond ((or (eq? k close-dict) (eq? k eof-token))
                 (let ((d (%make-pdf-dict (reverse acc))))
                   (if stream (stream d j) (values d j))))
                ((symbol? k)
                 (let-values (((v j2) (read-object bv j refs? stream)))
                   (cond ((or (eq? v close-dict) (eq? v eof-token))
                          (loop j (cons (cons k pdf-null) acc)))
                         ((eq? v close-bracket) (loop j2 acc))
                         ;; a dictionary value is never a keyword: a key
                         ;; without value followed by the next key
                         ((keyword? v) (loop j2 acc))
                         (else (loop j2 (cons (cons k v) acc))))))
                (else (loop j acc))))))

    ;; --- the document ---------------------------------------------

    ;; xref: hash table object number -> entry
    ;;   (offset . generation)        object in the file at offset
    ;;   #(stream-number index)       object in an object stream
    ;; cache: hash table object number -> loaded object
    ;; crypt: the security handler, or #f
    (define-record-type <pdf-document>
      (%make-pdf-document bytes xref trailer cache crypt objstms pages version
                          repaired?)
      pdf-document?
      (bytes doc-bytes)
      (xref doc-xref set-doc-xref!)
      (trailer doc-trailer set-doc-trailer!)
      (cache doc-cache set-doc-cache!)
      (crypt doc-crypt set-doc-crypt!)
      (objstms doc-objstms set-doc-objstms!)
      (pages doc-pages set-doc-pages!)
      (version doc-version)
      (repaired? doc-repaired? set-doc-repaired!))

    (define (pdf-trailer doc)
      "Syntax: (pdf-trailer doc)
Library: (scm pdf reader)
Description: The trailer dictionary of doc (for a file with incremental
  updates the entries of all trailers, the newest winning; for an xref
  stream its dictionary).
Example: (pdf-dict-ref (pdf-trailer doc) 'Size) => 42"
      (doc-trailer doc))

    (define (pdf-root doc)
      "Syntax: (pdf-root doc)
Library: (scm pdf reader)
Description: The document catalog of doc, the dictionary the trailer's
  /Root refers to.
Example: (pdf-dict-ref (pdf-root doc) 'Type) => Catalog"
      (pdf-resolve doc (pdf-dict-ref (doc-trailer doc) 'Root)))

    (define (pdf-encrypted? doc)
      "Syntax: (pdf-encrypted? doc)
Library: (scm pdf reader)
Description: True if doc is encrypted. The reader decrypts what it
  reads, so strings and streams come out in the clear either way.
Example: (pdf-encrypted? (read-pdf \"plain.pdf\")) => #f"
      (and (doc-crypt doc) #t))

    (define (pdf-version doc)
      "Syntax: (pdf-version doc)
Library: (scm pdf reader)
Description: The PDF version of doc as a string such as \"1.7\": the
  catalog's /Version when it is newer than the file header's.
Example: (pdf-version doc) => \"1.4\""
      (let* ((v (pdf-resolve doc (pdf-dict-ref (pdf-root doc) 'Version)))
             (cat (and (symbol? v) (symbol->string v)))
             (head (doc-version doc)))
        (if (and cat head (string<? head cat)) cat (or head cat "1.4"))))

    (define (pdf-object-numbers doc)
      "Syntax: (pdf-object-numbers doc)
Library: (scm pdf reader)
Description: The numbers of the objects in use in doc, ascending.
Example: (pdf-object-numbers doc) => (1 2 3 4 5)"
      (let ((nums '()))
        (hash-table-walk (doc-xref doc)
                         (lambda (k v) (set! nums (cons k nums))))
        (list-sort-numbers nums)))

    (define (list-sort-numbers lst)
      ;; merge sort, ascending
      (define (merge a b)
        (cond ((null? a) b)
              ((null? b) a)
              ((< (car b) (car a)) (cons (car b) (merge a (cdr b))))
              (else (cons (car a) (merge (cdr a) b)))))
      (let sort ((l lst))
        (if (or (null? l) (null? (cdr l)))
            l
            (let split ((l l) (a '()) (b '()))
              (if (null? l)
                  (merge (sort a) (sort b))
                  (split (cdr l) (cons (car l) b) a))))))

    (define (pdf-resolve doc x)
      "Syntax: (pdf-resolve doc value)
Library: (scm pdf reader)
Description: value with references followed: a pdf-ref becomes the
  object it refers to (pdf-null if there is none), any other value is
  returned as it is. Values inside arrays and dictionaries are not
  resolved.
Example: (pdf-resolve doc (pdf-dict-ref (pdf-trailer doc) 'Root))"
      (let loop ((x x) (depth 0))
        (if (and (pdf-ref? x) (< depth 32))
            (loop (pdf-object doc (pdf-ref-number x)) (+ depth 1))
            x)))

    (define (pdf-object doc num)
      "Syntax: (pdf-object doc number)
Library: (scm pdf reader)
Description: The indirect object with the given number in doc, loaded
  and decrypted on first use; pdf-null if there is none.
Example: (pdf-object doc 1)"
      (let ((cached (hash-table-ref/default (doc-cache doc) num #f)))
        (or cached
            (let ((x (load-object doc num)))
              (hash-table-set! (doc-cache doc) num x)
              x))))

    (define (load-object doc num)
      (let ((entry (hash-table-ref/default (doc-xref doc) num #f)))
        (cond ((not entry) pdf-null)
              ((pair? entry)
               (or (guard (e (else #f)) (parse-indirect doc num (car entry)))
                   ;; a wrong offset: rebuild the cross references once
                   (if (doc-repaired? doc)
                       pdf-null
                       (begin
                         (repair! doc)
                         (hash-table-delete! (doc-cache doc) num)
                         (let
                             ((e2 (hash-table-ref/default (doc-xref doc)
                                                          num
                                                          #f)))
                           (if (and (pair? e2) (not (equal? e2 entry)))
                               (or (guard (e (else #f))
                                     (parse-indirect doc num (car e2)))
                                   pdf-null)
                               (if (vector? e2)
                                   (load-object doc num)
                                   pdf-null)))))))
              (else (or (guard (e (else #f))
                          (object-from-stream doc
                                              (vector-ref entry 0)
                                              (vector-ref entry 1)))
                        pdf-null)))))

    ;; The object "num gen obj ... endobj" at offset, decrypted.
    (define (parse-indirect doc num offset)
      (let ((bv (doc-bytes doc)))
        (let-values (((n1 p1) (read-object bv offset #f #f)))
          (let-values (((g p2) (read-object bv p1 #f #f)))
            (let-values (((kw p3) (read-object bv p2 #f #f)))
              (unless
                  (and (eqv? n1 num)
                       (exact-integer? g)
                       (keyword? kw)
                       (string=? (keyword-name kw) "obj"))
                (error "pdf: no object at offset" num offset))
              (let-values
                  (((x _p4) (read-object bv p3 #t (stream-reader doc))))
                (if (and (doc-crypt doc)
                         (not (eqv? num
                                    (crypt-encrypt-number (doc-crypt doc)))))
                    (decrypt-object doc x num g)
                    x)))))))

    ;; The procedure read-dict calls after a dictionary: reads the
    ;; stream that follows "stream", or returns the dictionary.
    (define (stream-reader doc)
      (let ((bv (doc-bytes doc)))
        (lambda (dict pos)
          (let ((i (skip-white-only bv pos)))
            (if (bytes-at? bv i "stream")
                (let* ((start (let ((j (+ i 6)))
                                (cond ((bytes-at? bv j "\r\n") (+ j 2))
                                      ((bytes-at? bv j "\n") (+ j 1))
                                      ((bytes-at? bv j "\r") (+ j 1))
                                      (else j))))
                       (len (let ((l (pdf-dict-ref dict 'Length)))
                              (if (pdf-ref? l)
                                  (guard (e (else #f)) (pdf-resolve doc l))
                                  l)))
                       (end (stream-end bv start len)))
                  (values (%make-pdf-stream dict
                                            (bytevector-copy bv start end)
                                            (lambda (x) (pdf-resolve doc x)))
                          (let ((e (search-forward bv "endstream" end)))
                            (if e (+ e 9) end))))
                (values dict pos))))))

    (define (skip-white-only bv pos)
      (let ((n (bytevector-length bv)))
        (let loop ((i pos))
          (if (and (< i n) (white? (bytevector-u8-ref bv i)))
              (loop (+ i 1))
              i))))

    ;; The end of the stream data starting at start: start + len when
    ;; "endstream" follows there, else found by searching (a missing or
    ;; wrong /Length).
    (define (stream-end bv start len)
      (let ((n (bytevector-length bv)))
        (if (and (exact-integer? len)
                 (>= len 0)
                 (<= (+ start len) n)
                 (bytes-at? bv
                            (skip-white-only bv (+ start len))
                            "endstream"))
            (+ start len)
            (let ((e (search-forward bv "endstream" start)))
              (if e
                  ;; drop the end of line before endstream
                  (let* ((e1 (if (and (> e start)
                                      (= (bytevector-u8-ref bv (- e 1)) 10))
                                 (- e 1)
                                 e))
                         (e2 (if (and (> e1 start)
                                      (= (bytevector-u8-ref bv (- e1 1)) 13))
                                 (- e1 1)
                                 e1)))
                    e2)
                  (if (and (exact-integer? len) (<= (+ start len) n))
                      (+ start len)
                      n))))))

    ;; Object index in object stream stream-num.
    (define (object-from-stream doc stream-num index)
      (let* ((offsets (objstm-offsets doc stream-num))
             (s (car offsets))
             (data (cdr offsets)))
        (let ((entry (and (< index (vector-length s)) (vector-ref s index))))
          (unless entry (error "pdf: object stream index out of range"))
          (let-values (((x _p) (read-object data (cdr entry) #t #f))) x))))

    ;; (vector of (num . offset) . decoded data) of an object stream.
    (define (objstm-offsets doc stream-num)
      (or (hash-table-ref/default (doc-objstms doc) stream-num #f)
          (let* ((s (pdf-object doc stream-num))
                 (_ (unless (pdf-stream? s)
                      (error "pdf: not an object stream")))
                 (data (pdf-stream-data s))
                 (n (pdf-resolve doc (pdf-dict-ref s 'N 0)))
                 (first (pdf-resolve doc (pdf-dict-ref s 'First 0)))
                 (v (make-vector n #f)))
            (let loop ((i 0) (pos 0))
              (when (< i n)
                (let-values (((num p1) (read-object data pos #f #f)))
                  (let-values (((off p2) (read-object data p1 #f #f)))
                    (when (and (exact-integer? num) (exact-integer? off))
                      (vector-set! v i (cons num (+ first off))))
                    (loop (+ i 1) p2)))))
            (let ((result (cons v data)))
              (hash-table-set! (doc-objstms doc) stream-num result)
              result))))

    ;; --- cross references ------------------------------------------

    (define (merge-trailer! doc d)
      (let ((t (doc-trailer doc)))
        (set-doc-trailer! doc
                          (if t
                              (%make-pdf-dict
                               (append (pdf-dict-entries t)
                                       (let loop ((es (pdf-dict-entries d)))
                                         (cond
                                          ((null? es) '())
                                          ((assq (caar es)
                                                 (pdf-dict-entries t))
                                           (loop (cdr es)))
                                          (else
                                           (cons (car es)
                                                 (loop (cdr es))))))))
                              d))))

    (define (add-xref! doc num entry)
      (unless (hash-table-exists? (doc-xref doc) num)
        (hash-table-set! (doc-xref doc) num entry)))

    ;; Reads the xref sections from the startxref offset back through
    ;; /Prev. Raises an error if a section is malformed.
    (define (load-xref! doc)
      (let* ((bv (doc-bytes doc))
             (sx (search-backward bv "startxref" (bytevector-length bv))))
        (unless sx (error "pdf: no startxref"))
        (let-values (((off _p) (read-object bv (+ sx 9) #f #f)))
          (unless (exact-integer? off) (error "pdf: bad startxref"))
          (let loop ((off off) (seen '()))
            (when (and off (not (memv off seen)))
              (let ((prev (load-xref-section! doc off)))
                (loop prev (cons off seen))))))))

    ;; Loads the section at off and returns the /Prev offset or #f.
    (define (load-xref-section! doc off)
      (let* ((bv (doc-bytes doc))
             (i (skip-white bv off)))
        (cond ((bytes-at? bv i "xref")
               (let ((trailer (read-xref-table! doc (+ i 4))))
                 (merge-trailer! doc trailer)
                 ;; a hybrid file: the xref stream holds the compressed objects
                 (let ((xs (pdf-dict-ref trailer 'XRefStm)))
                   (when (exact-integer? xs)
                     (guard (e (else #f)) (load-xref-section! doc xs))))
                 (let ((prev (pdf-dict-ref trailer 'Prev)))
                   (and (exact-integer? prev) prev))))
              (else (let-values (((n1 p1) (read-object bv i #f #f)))
                      (let-values (((_g p2) (read-object bv p1 #f #f)))
                        (let-values (((kw p3) (read-object bv p2 #f #f)))
                          (unless
                              (and (exact-integer? n1)
                                   (keyword? kw)
                                   (string=? (keyword-name kw) "obj"))
                            (error "pdf: no xref at offset" off))
                          (let-values
                              (((s _p4)
                                (read-object bv p3 #t (stream-reader doc))))
                            (unless
                                (and (pdf-stream? s)
                                     (eq? (pdf-dict-ref s 'Type) 'XRef))
                              (error "pdf: no xref stream at offset" off))
                            (read-xref-stream! doc s)
                            (merge-trailer! doc (pdf-stream-dict s))
                            (let ((prev (pdf-dict-ref s 'Prev)))
                              (and (exact-integer? prev) prev))))))))))

    ;; Reads the subsections of a classic xref table from pos and
    ;; returns the trailer dictionary.
    (define (read-xref-table! doc pos)
      (let ((bv (doc-bytes doc)))
        (let loop ((pos pos))
          (let-values (((x p) (read-object bv pos #f #f)))
            (cond ((and (keyword? x) (string=? (keyword-name x) "trailer"))
                   (let-values (((d _p2) (read-object bv p #t #f)))
                     (unless (pdf-dict? d) (error "pdf: bad trailer"))
                     d))
                  ((exact-integer? x)
                   (let-values (((count p2) (read-object bv p #f #f)))
                     (unless (exact-integer? count)
                       (error "pdf: bad xref subsection"))
                     (let entries ((k 0) (pos p2))
                       (if (= k count)
                           (loop pos)
                           (let*-values
                               (((o p3) (read-object bv pos #f #f))
                                ((g p4) (read-object bv p3 #f #f))
                                ((t p5) (read-object bv p4 #f #f)))
                             (unless
                                 (and (exact-integer? o)
                                      (exact-integer? g)
                                      (keyword? t))
                               (error "pdf: bad xref entry"))
                             (let ((num (+ x k)))
                               (if (string=? (keyword-name t) "n")
                                   (when (> o 0)
                                     (add-xref! doc num (cons o g)))
                                   ;; a free entry hides older ones
                                   (add-xref! doc num 'free)))
                             (entries (+ k 1) p5))))))
                  (else (error "pdf: bad xref table")))))))

    (define (read-xref-stream! doc s)
      (let* ((data (pdf-stream-data s))
             (w (pdf-dict-ref s 'W))
             (w1 (pdf-array-ref w 0))
             (w2 (pdf-array-ref w 1))
             (w3 (pdf-array-ref w 2))
             (size (pdf-dict-ref s 'Size 0))
             (index (let ((ix (pdf-dict-ref s 'Index)))
                      (if (vector? ix) (vector->list ix) (list 0 size))))
             (row (+ w1 w2 w3))
             (n (bytevector-length data)))
        (define (field pos width default)
          (if (= width 0)
              default
              (let loop ((i 0) (v 0))
                (if (= i width)
                    v
                    (loop (+ i 1)
                          (+ (* v 256)
                             (bytevector-u8-ref data (+ pos i))))))))
        (let loop ((ix index) (pos 0))
          (when (and (pair? ix) (pair? (cdr ix)))
            (let ((start (car ix))
                  (count (cadr ix)))
              (let entries ((k 0) (pos pos))
                (if (or (= k count) (> (+ pos row) n))
                    (loop (cddr ix) pos)
                    (let ((type (field pos w1 1))
                          (f2 (field (+ pos w1) w2 0))
                          (f3 (field (+ pos w1 w2) w3 0))
                          (num (+ start k)))
                      (case type
                        ((0) (add-xref! doc num 'free))
                        ((1) (add-xref! doc num (cons f2 f3)))
                        ((2) (add-xref! doc num (vector f2 f3))))
                      (entries (+ k 1) (+ pos row))))))))))

    ;; Rebuilds the cross references by scanning the file for objects;
    ;; later definitions win, as in an incremental update.
    (define (repair! doc)
      (let* ((bv (doc-bytes doc))
             (xref (make-hash-table eqv?)))
        (set-doc-repaired! doc #t)
        (let loop ((i 0))
          (let ((o (search-forward bv " obj" i)))
            (when o
              (let ((start (object-header-start bv o)))
                (when start
                  (let-values (((num p) (read-object bv start #f #f)))
                    (let-values (((gen _p2) (read-object bv p #f #f)))
                      (hash-table-set! xref num (cons start gen)))))
                (loop (+ o 4))))))
        (set-doc-xref! doc xref)
        (set-doc-cache! doc (make-hash-table eqv?))
        ;; the trailers, oldest first so newer entries win
        (set-doc-trailer! doc #f)
        (let loop ((i (bytevector-length bv))
                   (ts '()))
          (let ((t (search-backward bv "trailer" i)))
            (if t
                (loop t (cons t ts))
                (for-each (lambda (t)
                            (let-values
                                (((d _p)
                                  (guard (e (else (values #f 0)))
                                    (read-object bv (+ t 7) #t #f))))
                              (when (pdf-dict? d)
                                (set-doc-trailer!
                                 doc
                                 (let ((old (doc-trailer doc)))
                                   (if old
                                       (%make-pdf-dict
                                        (append
                                         (pdf-dict-entries d)
                                         (filter-entries
                                          (pdf-dict-entries old)
                                          (pdf-dict-entries d))))
                                       d))))))
                          ts))))
        ;; objects in object streams, and xref stream dictionaries as
        ;; trailers
        (let ((nums (pdf-object-numbers doc)))
          (for-each (lambda (num)
                      (let ((x (guard (e (else #f)) (pdf-object doc num))))
                        (when (pdf-stream? x)
                          (case (pdf-dict-ref x 'Type)
                            ((ObjStm)
                             (guard (e (else #f))
                               (let ((offs (car (objstm-offsets doc num))))
                                 (do ((k 0 (+ k 1)))
                                     ((= k (vector-length offs)))
                                   (let ((e (vector-ref offs k)))
                                     (when
                                         (and
                                          e
                                          (not
                                           (hash-table-exists? xref (car e))))
                                       (hash-table-set! xref
                                                        (car e)
                                                        (vector num k))))))))
                            ((XRef)
                             (unless
                                 (and (doc-trailer doc)
                                      (pdf-dict-ref (doc-trailer doc) 'Root))
                               (merge-trailer! doc (pdf-stream-dict x))))))))
                    nums))
        ;; no trailer with a /Root: look for the catalog
        (unless (and (doc-trailer doc) (pdf-dict-ref (doc-trailer doc) 'Root))
          (let ((cat (let loop ((nums (pdf-object-numbers doc)))
                       (cond ((null? nums) #f)
                             ((let
                                  ((x (guard (e (else #f))
                                        (pdf-object doc (car nums)))))
                                (and (pdf-dict? x)
                                     (eq? (pdf-dict-ref x 'Type) 'Catalog)))
                              (car nums))
                             (else (loop (cdr nums)))))))
            (unless cat (error "pdf: no document catalog found"))
            (merge-trailer! doc (pdf-dict 'Root (pdf-ref cat 0)))))
        (set-doc-cache! doc (make-hash-table eqv?))))

    (define (filter-entries old new)
      (let loop ((es old))
        (cond ((null? es) '())
              ((assq (caar es) new) (loop (cdr es)))
              (else (cons (car es) (loop (cdr es)))))))

    ;; Where the "num gen" before " obj" at o starts, or #f.
    (define (object-header-start bv o)
      (let* ((gen-end o)
             (gen-start (let loop ((i gen-end))
                          (if (and (> i 0)
                                   (digit? (bytevector-u8-ref bv (- i 1))))
                              (loop (- i 1))
                              i)))
             (sp (let loop ((i gen-start))
                   (if (and (> i 0)
                            (memv (bytevector-u8-ref bv (- i 1)) '(32 9 0)))
                       (loop (- i 1))
                       i)))
             (num-start (let loop ((i sp))
                          (if (and (> i 0)
                                   (digit? (bytevector-u8-ref bv (- i 1))))
                              (loop (- i 1))
                              i)))
             (after (+ o 4)))
        (and (< gen-start gen-end)
             (< sp gen-start)
             (< num-start sp)
             (or (= num-start 0)
                 (not (regular? (bytevector-u8-ref bv (- num-start 1)))))
             (or (>= after (bytevector-length bv))
                 (not (regular? (bytevector-u8-ref bv after))))
             num-start)))

    ;; --- filters ----------------------------------------------------

    (define (pdf-stream-filters s)
      "Syntax: (pdf-stream-filters stream)
Library: (scm pdf reader)
Description: The names of the filters of stream as a list of symbols,
  in the order they decode, such as (FlateDecode).
Example: (pdf-stream-filters s) => (FlateDecode)"
      (let* ((resolve (pdf-stream-resolver s))
             (f (resolve (pdf-dict-ref s 'Filter))))
        (cond ((symbol? f) (list f))
              ((vector? f) (map resolve (vector->list f)))
              (else '()))))

    (define (stream-decode-parms s)
      (let* ((resolve (pdf-stream-resolver s))
             (p (resolve (pdf-dict-ref s 'DecodeParms (pdf-dict-ref s 'DP)))))
        (cond ((pdf-dict? p) (list (resolve-dict resolve p)))
              ((vector? p)
               (map (lambda (x)
                      (let ((x (resolve x)))
                        (and (pdf-dict? x) (resolve-dict resolve x))))
                    (vector->list p)))
              (else '()))))

    (define (resolve-dict resolve d)
      (%make-pdf-dict (map (lambda (e) (cons (car e) (resolve (cdr e))))
                           (pdf-dict-entries d))))

    (define image-filters
      '(DCTDecode DCT JPXDecode JBIG2Decode CCITTFaxDecode CCF))

    (define (pdf-stream-data s)
      "Syntax: (pdf-stream-data stream)
Library: (scm pdf reader)
Description: The data of stream with its filters undone: Flate and LZW
  (with predictors), ASCIIHex, ASCII85 and RunLength. Decoding stops
  at an image filter (DCT, JPX, JBIG2, CCITTFax): the data comes out
  still encoded with that filter and the ones after it. Raises an
  error for a filter it does not know or data it cannot decode.
Example:
  (utf8->string (pdf-stream-data (car (pdf-page-contents page))))"
      (let loop ((data (pdf-stream-raw s))
                 (filters (pdf-stream-filters s))
                 (parms (stream-decode-parms s)))
        (if (or (null? filters) (memq (car filters) image-filters))
            data
            (loop (decode-filter (car filters)
                                 data
                                 (and (pair? parms) (car parms)))
                  (cdr filters)
                  (if (pair? parms) (cdr parms) '())))))

    (define (decode-filter f data parms)
      (case f
        ((FlateDecode Fl) (apply-predictor (inflate data) parms))
        ((LZWDecode LZW)
         (apply-predictor (lzw-decode data
                                      (if parms
                                          (pdf-dict-ref parms 'EarlyChange 1)
                                          1))
                          parms))
        ((ASCIIHexDecode AHx) (ascii-hex-decode data))
        ((ASCII85Decode A85) (ascii85-decode data))
        ((RunLengthDecode RL) (run-length-decode data))
        ((Crypt) data)
        (else (error "pdf: unsupported filter" f))))

    (define (inflate data)
      (if (= (bytevector-length data) 0)
          data
          ;; zlib, else raw deflate after a broken zlib header, else raw
          (guard
              (e (else (guard (e2 (else (deflate-decompress data)))
                         (deflate-decompress
                          (bytevector-copy data 2
                                           (bytevector-length data))))))
            (zlib-decompress data))))

    (define (apply-predictor data parms)
      (let ((pred (if parms (pdf-dict-ref parms 'Predictor 1) 1)))
        (if (or (not (exact-integer? pred)) (< pred 2))
            data
            (let* ((colors (pdf-dict-ref parms 'Colors 1))
                   (bpc (pdf-dict-ref parms 'BitsPerComponent 8))
                   (columns (pdf-dict-ref parms 'Columns 1))
                   (bpp (max 1 (quotient (+ (* colors bpc) 7) 8)))
                   (rowlen (quotient (+ (* colors bpc columns) 7) 8)))
              (if (= pred 2)
                  (tiff-predictor data colors bpc rowlen)
                  (png-predictor data bpp rowlen))))))

    (define (png-predictor data bpp rowlen)
      (let* ((n (bytevector-length data))
             (rows (quotient n (+ rowlen 1)))
             (out (make-bytevector (* rows rowlen) 0)))
        (do ((r 0 (+ r 1))) ((= r rows) out)
          (let ((type (bytevector-u8-ref data (* r (+ rowlen 1))))
                (src (+ (* r (+ rowlen 1)) 1))
                (dst (* r rowlen)))
            (do ((i 0 (+ i 1))) ((= i rowlen))
              (let* ((x (bytevector-u8-ref data (+ src i)))
                     (a (if (>= i bpp)
                            (bytevector-u8-ref out (- (+ dst i) bpp))
                            0))
                     (b (if (> r 0)
                            (bytevector-u8-ref out (- (+ dst i) rowlen))
                            0))
                     (c (if (and (> r 0) (>= i bpp))
                            (bytevector-u8-ref out (- (+ dst i) rowlen bpp))
                            0))
                     (v (case type
                          ((0) x)
                          ((1) (+ x a))
                          ((2) (+ x b))
                          ((3) (+ x (quotient (+ a b) 2)))
                          ((4) (+ x (paeth a b c)))
                          (else x))))
                (bytevector-u8-set! out (+ dst i) (bitwise-and v 255))))))))

    (define (paeth a b c)
      (let* ((p (- (+ a b) c))
             (pa (abs (- p a)))
             (pb (abs (- p b)))
             (pc (abs (- p c))))
        (cond ((and (<= pa pb) (<= pa pc)) a)
              ((<= pb pc) b)
              (else c))))

    (define (tiff-predictor data colors bpc rowlen)
      (unless (= bpc 8)
        (error "pdf: TIFF predictor needs 8 bits per component" bpc))
      (let* ((out (bytevector-copy data))
             (n (bytevector-length out)))
        (do ((row 0 (+ row rowlen))) ((>= row n) out)
          (do ((i (+ row colors) (+ i 1)))
              ((or (>= i (+ row rowlen)) (>= i n)))
            (bytevector-u8-set! out i
                                (bitwise-and
                                 (+ (bytevector-u8-ref out i)
                                    (bytevector-u8-ref out (- i colors)))
                                 255))))))

    (define (lzw-decode data early)
      (let ((n (bytevector-length data))
            (out (make-buffer))
            (table (make-vector 4096 #f)))
        (define (reset!)
          (do ((i 0 (+ i 1))) ((= i 256))
            (vector-set! table i (bytevector i))))
        (reset!)
        (let loop ((bitpos 0) (next 258) (width 9) (prev #f))
          (if (> (+ bitpos width) (* n 8))
              (buffer->bytevector out)
              (let ((code (let get ((k 0) (v 0))
                            (if (= k width)
                                v
                                (let* ((p (+ bitpos k))
                                       (byte
                                        (bytevector-u8-ref data
                                                           (quotient p 8)))
                                       (bit
                                        (bitwise-and
                                         (arithmetic-shift
                                          byte
                                          (- (- 7 (remainder p 8))))
                                         1)))
                                  (get (+ k 1) (+ (* v 2) bit)))))))
                (cond ((= code 256) (loop (+ bitpos width) 258 9 #f))
                      ((= code 257) (buffer->bytevector out))
                      (else (let* ((entry
                                    (cond
                                     ((< code next) (vector-ref table code))
                                     (prev
                                      (bytevector-append
                                       prev
                                       (bytevector
                                        (bytevector-u8-ref prev 0))))
                                     (else #f))))
                              (if (not entry)
                                  (buffer->bytevector out)
                                  (begin
                                    (buffer-add-bytes!
                                     out
                                     entry
                                     0
                                     (bytevector-length entry))
                                    (let
                                        ((next2
                                          (if
                                           (and prev (< next 4096))
                                           (begin
                                             (vector-set!
                                              table
                                              next
                                              (bytevector-append
                                               prev
                                               (bytevector
                                                (bytevector-u8-ref entry 0))))
                                             (+ next 1))
                                           next)))
                                      (loop
                                       (+ bitpos width)
                                       next2
                                       (cond ((>= (+ next2 early) 2048) 12)
                                             ((>= (+ next2 early) 1024) 11)
                                             ((>= (+ next2 early) 512) 10)
                                             (else 9))
                                       entry))))))))))))

    (define (ascii-hex-decode data)
      (let-values (((bytes _pos) (read-hex-string data 0))) bytes))

    (define (ascii85-decode data)
      (let ((n (bytevector-length data))
            (out (make-buffer)))
        (define (emit! group count)
          ;; group: count characters, newest first; a short group is
          ;; padded with u and gives count - 1 bytes
          (let* ((digits (let pad ((g (reverse group))
                                   (k count))
                           (if (< k 5)
                               (pad (append g (list 117)) (+ k 1))
                               g)))
                 (v (let loop ((ds digits) (v 0))
                      (if (null? ds)
                          v
                          (loop (cdr ds) (+ (* v 85) (- (car ds) 33)))))))
            (do ((i 0 (+ i 1))) ((= i (- count 1)))
              (buffer-add! out
                           (bitwise-and (arithmetic-shift v (- (* 8 (- 3 i))))
                                        255)))))
        (let loop ((i (if (bytes-at? data (skip-white-only data 0) "<~")
                          (+ (skip-white-only data 0) 2)
                          0))
                   (group '())
                   (count 0))
          (cond ((or (>= i n) (= (bytevector-u8-ref data i) 126)) ; ~
                 (when (> count 1) (emit! group count))
                 (buffer->bytevector out))
                ((white? (bytevector-u8-ref data i))
                 (loop (+ i 1) group count))
                ((and (= (bytevector-u8-ref data i) 122) (= count 0)) ; z
                 (do ((k 0 (+ k 1))) ((= k 4)) (buffer-add! out 0))
                 (loop (+ i 1) '() 0))
                (else (let ((group (cons (bytevector-u8-ref data i) group)))
                        (if (= count 4)
                            (begin
                              (emit! group 5)
                              (loop (+ i 1) '() 0))
                            (loop (+ i 1) group (+ count 1)))))))))

    (define (run-length-decode data)
      (let ((n (bytevector-length data))
            (out (make-buffer)))
        (let loop ((i 0))
          (if (>= i n)
              (buffer->bytevector out)
              (let ((len (bytevector-u8-ref data i)))
                (cond ((= len 128) (buffer->bytevector out))
                      ((< len 128)
                       (let ((end (min n (+ i 2 len))))
                         (buffer-add-bytes! out data (+ i 1) end)
                         (loop end)))
                      (else (when (< (+ i 1) n)
                              (do ((k 0 (+ k 1))) ((= k (- 257 len)))
                                (buffer-add!
                                 out
                                 (bytevector-u8-ref data (+ i 1)))))
                            (loop (+ i 2)))))))))

    ;; --- decryption -------------------------------------------------

    ;; method: rc4, aesv2, aesv3 or identity, for streams and strings
    (define-record-type <crypt>
      (make-crypt dict key stream-method string-method revision
                  encrypt-metadata? encrypt-number)
      crypt?
      (dict crypt-dict)
      ;; the object number of the /Encrypt dictionary, never decrypted
      (encrypt-number crypt-encrypt-number)
      (key crypt-key)
      (stream-method crypt-stream-method)
      (string-method crypt-string-method)
      (revision crypt-revision)
      (encrypt-metadata? crypt-encrypt-metadata?))

    (define password-padding
      (bytevector #x28 #xBF #x4E #x5E #x4E #x75 #x8A #x41 #x64 #x00 #x4E #x56
                  #xFF #xFA #x01 #x08 #x2E #x2E #x00 #xB6 #xD0 #x68 #x3E #x80
                  #x2F #x0C #xA9 #xFE #x64 #x53 #x69 #x7A))

    (define (md5 bv)
      (let ((h (md5-hash bv))) (if (string? h) (hex->bytevector h) h)))

    (define (rc4 key data)
      (let ((s (make-bytevector 256))
            (klen (bytevector-length key))
            (n (bytevector-length data)))
        (do ((i 0 (+ i 1))) ((= i 256)) (bytevector-u8-set! s i i))
        (let loop ((i 0) (j 0))
          (when (< i 256)
            (let* ((j (bitwise-and (+ j
                                      (bytevector-u8-ref s i)
                                      (bytevector-u8-ref key
                                                         (remainder i klen)))
                                   255))
                   (t (bytevector-u8-ref s i)))
              (bytevector-u8-set! s i (bytevector-u8-ref s j))
              (bytevector-u8-set! s j t)
              (loop (+ i 1) j))))
        (let ((out (make-bytevector n)))
          (let loop ((k 0) (i 0) (j 0))
            (if (= k n)
                out
                (let* ((i (bitwise-and (+ i 1) 255))
                       (j (bitwise-and (+ j (bytevector-u8-ref s i)) 255))
                       (t (bytevector-u8-ref s i)))
                  (bytevector-u8-set! s i (bytevector-u8-ref s j))
                  (bytevector-u8-set! s j t)
                  (bytevector-u8-set! out k
                                      (bitwise-xor
                                       (bytevector-u8-ref data k)
                                       (bytevector-u8-ref
                                        s
                                        (bitwise-and
                                         (+ (bytevector-u8-ref s i)
                                            (bytevector-u8-ref s j))
                                         255))))
                  (loop (+ k 1) i j)))))))

    (define (bytevector-xor-byte key x)
      (let* ((n (bytevector-length key))
             (out (make-bytevector n)))
        (do ((i 0 (+ i 1))) ((= i n) out)
          (bytevector-u8-set! out i
                              (bitwise-xor (bytevector-u8-ref key i) x)))))

    (define (bytevector-prefix bv n)
      (bytevector-copy bv 0 (min n (bytevector-length bv))))

    (define (pad-password pw)
      (let ((p (bytevector-prefix pw 32)))
        (bytevector-append p
                           (bytevector-copy password-padding 0
                                            (- 32 (bytevector-length p))))))

    (define (le32 v)
      (let ((v (bitwise-and v #xFFFFFFFF)))
        (bytevector (bitwise-and v 255)
                    (bitwise-and (arithmetic-shift v -8) 255)
                    (bitwise-and (arithmetic-shift v -16) 255)
                    (bitwise-and (arithmetic-shift v -24) 255))))

    ;; Algorithm 2: the file key from a user password (R2 to R4).
    (define (file-key pw o p id0 r len encrypt-metadata?)
      (let* ((h (md5 (bytevector-append
                      (pad-password pw)
                      o
                      (le32 p)
                      id0
                      (if (and (>= r 4) (not encrypt-metadata?))
                          (bytevector 255 255 255 255)
                          (bytevector)))))
             (n (if (= r 2) 5 len)))
        (if (>= r 3)
            (let loop ((k 0) (h h))
              (if (= k 50)
                  (bytevector-prefix h n)
                  (loop (+ k 1) (md5 (bytevector-prefix h n)))))
            (bytevector-prefix h n))))

    ;; Algorithms 4 and 5: is key the key of the user password?
    (define (user-key-valid? key u id0 r)
      (if (= r 2)
          (equal? (rc4 key password-padding) (bytevector-prefix u 32))
          (let loop ((i 1)
                     (x (rc4 key
                             (md5 (bytevector-append password-padding id0)))))
            (if (= i 20)
                (equal? x (bytevector-prefix u 16))
                (loop (+ i 1) (rc4 (bytevector-xor-byte key i) x))))))

    ;; Algorithm 7: the user password from the owner password.
    (define (owner->user-password pw o r len)
      (let* ((h (let loop ((k 0)
                           (h (md5 (pad-password pw))))
                  (if (or (< r 3) (= k 50)) h (loop (+ k 1) (md5 h)))))
             (key (bytevector-prefix h (if (= r 2) 5 len))))
        (if (= r 2)
            (rc4 key o)
            (let loop ((i 19) (x o))
              (if (< i 0)
                  x
                  (loop (- i 1) (rc4 (bytevector-xor-byte key i) x)))))))

    ;; AES helpers without padding, built on the PKCS#7 primitives.
    (define (aes-ecb-block key block)
      (bytevector-prefix (aes-ecb-encrypt key block) 16))

    (define (aes-cbc-encrypt-raw key iv data)
      (bytevector-prefix (aes-cbc-encrypt key iv data)
                         (bytevector-length data)))

    ;; CBC decryption of whole blocks without removing padding: a last
    ;; block that decrypts to a full padding block is appended.
    (define (aes-cbc-decrypt-raw key iv data)
      (let* ((n (bytevector-length data))
             (last (if (>= n 16) (bytevector-copy data (- n 16) n) iv))
             (pad (make-bytevector 16 16))
             (extra (aes-ecb-block key (bytes-xor pad last))))
        (aes-cbc-decrypt key iv (bytevector-append data extra))))

    (define (bytes-xor a b)
      (let* ((n (min (bytevector-length a) (bytevector-length b)))
             (out (make-bytevector n)))
        (do ((i 0 (+ i 1))) ((= i n) out)
          (bytevector-u8-set! out i
                              (bitwise-xor (bytevector-u8-ref a i)
                                           (bytevector-u8-ref b i))))))

    ;; Algorithm 2.B (R6) or SHA-256 (R5): the hash of password, salt
    ;; and the user key data u.
    (define (hash-r6 pw salt u r)
      (let ((k0 (sha256-hash (bytevector-append pw salt u))))
        (if (= r 5)
            k0
            (let loop ((rnd 0) (k k0))
              (let* ((k1 (let ((unit (bytevector-append pw k u)))
                           (let rep ((i 0) (acc '()))
                             (if (= i 64)
                                 (concat-bytevectors acc)
                                 (rep (+ i 1) (cons unit acc))))))
                     (e (aes-cbc-encrypt-raw (bytevector-copy k 0 16)
                                             (bytevector-copy k 16 32)
                                             k1))
                     (m (let sum ((i 0) (s 0))
                          (if (= i 16)
                              (remainder s 3)
                              (sum (+ i 1) (+ s (bytevector-u8-ref e i))))))
                     (k (case m
                          ((0) (sha256-hash e))
                          ((1) (sha384-hash e))
                          (else (sha512-hash e))))
                     (rnd (+ rnd 1)))
                (if (and (>= rnd 64)
                         (<= (bytevector-u8-ref e (- (bytevector-length e) 1))
                             (- rnd 32)))
                    (bytevector-copy k 0 32)
                    (loop rnd k)))))))

    (define (aes256-file-key pw o u oe ue r)
      (let* ((pw (bytevector-prefix pw 127))
             (u48 (bytevector-prefix u 48)))
        (cond
         ;; owner password
         ((equal? (hash-r6 pw (bytevector-copy o 32 40) u48 r)
                  (bytevector-copy o 0 32))
          (aes-cbc-decrypt-raw (hash-r6 pw (bytevector-copy o 40 48) u48 r)
                               (make-bytevector 16 0)
                               (bytevector-prefix oe 32)))
         ;; user password
         ((equal? (hash-r6 pw (bytevector-copy u 32 40) (bytevector) r)
                  (bytevector-copy u 0 32))
          (aes-cbc-decrypt-raw (hash-r6 pw
                                        (bytevector-copy u 40 48)
                                        (bytevector)
                                        r)
                               (make-bytevector 16 0)
                               (bytevector-prefix ue 32)))
         (else #f))))

    (define (crypt-filter-method doc enc name)
      (let* ((resolve (lambda (x) (pdf-resolve doc x)))
             (cf (resolve (pdf-dict-ref enc 'CF)))
             (filter (and (pdf-dict? cf) (resolve (pdf-dict-ref cf name))))
             (cfm (and (pdf-dict? filter)
                       (resolve (pdf-dict-ref filter 'CFM)))))
        (cond ((eq? name 'Identity) 'identity)
              ((eq? cfm 'V2) 'rc4)
              ((eq? cfm 'AESV2) 'aesv2)
              ((eq? cfm 'AESV3) 'aesv3)
              ((eq? cfm 'None) 'identity)
              (else 'rc4))))

    ;; Sets up decryption of doc with the password (a string), or raises
    ;; an error when the password is wrong.
    (define (setup-crypt! doc password)
      (let* ((resolve (lambda (x) (pdf-resolve doc x)))
             (enc (resolve (pdf-dict-ref (doc-trailer doc) 'Encrypt))))
        (when (pdf-dict? enc)
          (let* ((filter (resolve (pdf-dict-ref enc 'Filter)))
                 (v (resolve (pdf-dict-ref enc 'V 0)))
                 (r (resolve (pdf-dict-ref enc 'R 2)))
                 (len (quotient (let
                                    ((l
                                      (resolve
                                       (pdf-dict-ref enc 'Length 40))))
                                  (if (exact-integer? l) l 40))
                                8))
                 (o (string-bytes (resolve (pdf-dict-ref enc 'O))))
                 (u (string-bytes (resolve (pdf-dict-ref enc 'U))))
                 (p (resolve (pdf-dict-ref enc 'P 0)))
                 (em (not (not (resolve
                                (pdf-dict-ref enc 'EncryptMetadata #t)))))
                 (id (resolve (pdf-dict-ref (doc-trailer doc) 'ID)))
                 (id0 (let
                          ((x (and (vector? id)
                                   (> (vector-length id) 0)
                                   (resolve (vector-ref id 0)))))
                        (if (pdf-string? x)
                            (pdf-string-bytes x)
                            (bytevector))))
                 (pw (string->utf8 password)))
            (unless (eq? filter 'Standard)
              (error "pdf: unsupported security handler" filter))
            (let* ((stmf (if (>= v 4)
                             (crypt-filter-method
                              doc
                              enc
                              (resolve (pdf-dict-ref enc 'StmF 'Identity)))
                             'rc4))
                   (strf (if (>= v 4)
                             (crypt-filter-method
                              doc
                              enc
                              (resolve (pdf-dict-ref enc 'StrF 'Identity)))
                             'rc4))
                   (key (if (>= r 5)
                            (or (aes256-file-key
                                 pw
                                 o
                                 u
                                 (string-bytes
                                  (resolve (pdf-dict-ref enc 'OE)))
                                 (string-bytes
                                  (resolve (pdf-dict-ref enc 'UE)))
                                 r)
                                (error "pdf: wrong password"))
                            (let* ((len (if (= v 1) 5 (max 5 (min 16 len))))
                                   (try
                                    (lambda (upw)
                                      (let
                                          ((k
                                            (file-key upw o p id0 r len em)))
                                        (and (user-key-valid? k u id0 r)
                                             k)))))
                              (or (try pw)
                                  (try (owner->user-password pw o r len))
                                  (error "pdf: wrong password"))))))
              (set-doc-crypt! doc
                              (make-crypt
                               enc
                               key
                               stmf
                               strf
                               r
                               em
                               (let
                                   ((e (pdf-dict-ref (doc-trailer doc)
                                                     'Encrypt)))
                                 (and (pdf-ref? e) (pdf-ref-number e))))))))))

    (define (string-bytes x)
      (if (pdf-string? x) (pdf-string-bytes x) (bytevector)))

    (define (object-key c num gen method)
      (if (eq? method 'aesv3)
          (crypt-key c)
          (let* ((k (crypt-key c))
                 (h (md5 (bytevector-append
                          k
                          (bytevector (bitwise-and num 255)
                                      (bitwise-and (arithmetic-shift num -8)
                                                   255)
                                      (bitwise-and (arithmetic-shift num -16)
                                                   255)
                                      (bitwise-and gen 255)
                                      (bitwise-and (arithmetic-shift gen -8)
                                                   255))
                          (if (eq? method 'aesv2)
                              (string->utf8 "sAlT")
                              (bytevector))))))
            (bytevector-prefix h (min 16 (+ (bytevector-length k) 5))))))

    (define (decrypt-bytes c method num gen data)
      (case method
        ((identity) data)
        ((rc4) (rc4 (object-key c num gen 'rc4) data))
        (else (let ((n (bytevector-length data)))
                (if (< n 16)
                    (bytevector)
                    (let ((key (object-key c num gen method))
                          (iv (bytevector-copy data 0 16))
                          (body (bytevector-copy
                                 data
                                 16
                                 (- n (remainder (- n 16) 16)))))
                      (if (= (bytevector-length body) 0)
                          (bytevector)
                          (guard (e (else (aes-cbc-decrypt-raw key iv body)))
                            (aes-cbc-decrypt key iv body)))))))))

    (define (decrypt-object doc x num gen)
      (let ((c (doc-crypt doc)))
        (let walk ((x x))
          (cond ((pdf-string? x)
                 (pdf-string (decrypt-bytes c
                                            (crypt-string-method c)
                                            num
                                            gen
                                            (pdf-string-bytes x))))
                ((vector? x) (vector-map walk x))
                ((pdf-dict? x)
                 (%make-pdf-dict (map (lambda (e)
                                        (cons (car e) (walk (cdr e))))
                                      (pdf-dict-entries x))))
                ((pdf-stream? x)
                 (let ((type (pdf-dict-ref x 'Type)))
                   (%make-pdf-stream (walk (pdf-stream-dict x))
                                     (if
                                      (or
                                       (eq? type 'XRef)
                                       (and (eq? type 'Metadata)
                                            (not (crypt-encrypt-metadata? c)))
                                       (memq 'Crypt (pdf-stream-filters x)))
                                      (pdf-stream-raw x)
                                      (decrypt-bytes c
                                                     (crypt-stream-method c)
                                                     num
                                                     gen
                                                     (pdf-stream-raw x)))
                                     (pdf-stream-resolver x))))
                (else x)))))

    ;; --- opening ----------------------------------------------------

    (define (header-version bv)
      (let ((h (search-forward (bytevector-prefix bv 1024) "%PDF-" 0)))
        (and h
             (let
                 ((end (let loop ((i (+ h 5)))
                         (if (and (< i (bytevector-length bv))
                                  (let ((b (bytevector-u8-ref bv i)))
                                    (or (digit? b) (= b 46))))
                             (loop (+ i 1))
                             i))))
               (and (> end (+ h 5)) (bytes->latin1 bv (+ h 5) end))))))

    (define (read-pdf-from-bytevector bv . options)
      "Syntax: (read-pdf-from-bytevector bytevector [options])
Library: (scm pdf reader)
Description: Reads a PDF from the bytes of a bytevector, like read-pdf.
Example:
  (pdf-page-count (read-pdf-from-bytevector (pdf->bytevector doc)))"
      (let* ((opts (if (pair? options) (car options) '()))
             (password (let ((p (assq 'password opts))) (if p (cdr p) "")))
             (version (header-version bv))
             (doc (%make-pdf-document bv
                                      (make-hash-table eqv?)
                                      #f
                                      (make-hash-table eqv?)
                                      #f
                                      (make-hash-table eqv?)
                                      #f
                                      version
                                      #f)))
        (unless version
          (unless (search-forward (bytevector-prefix bv 1024) "%PDF" 0)
            (error "read-pdf: not a PDF file")))
        (let ((ok? (guard (e (else #f))
                     (load-xref! doc)
                     (let
                         ((root (pdf-resolve
                                 doc
                                 (pdf-dict-ref (doc-trailer doc) 'Root))))
                       (pdf-dict? root)))))
          (unless ok? (repair! doc)))
        (setup-crypt! doc password)
        ;; objects loaded before decryption was known are stale
        (when (doc-crypt doc)
          (set-doc-cache! doc (make-hash-table eqv?))
          (set-doc-objstms! doc (make-hash-table eqv?)))
        (unless (pdf-dict? (pdf-root doc))
          (error "read-pdf: no document catalog"))
        doc))

    (define (read-file-bytes path)
      (let ((p (open-binary-input-file path)))
        (let loop ((chunks '()))
          (let ((bv (read-bytevector 1048576 p)))
            (if (eof-object? bv)
                (begin
                  (close-port p)
                  (concat-bytevectors (reverse chunks)))
                (loop (cons bv chunks)))))))

    (define (read-pdf path . options)
      "Syntax: (read-pdf path [options])
Library: (scm pdf reader)
Description: Reads the PDF file at path and returns a pdf document;
  objects load when they are first used. options is an alist; the key
  password gives the user or owner password of an encrypted file (by
  default the empty password, which opens most files that only
  restrict printing or copying). A damaged cross-reference table is
  rebuilt by scanning the file. Raises an error for a file that is no
  PDF or a wrong password.
Example:
  (define doc (read-pdf \"report.pdf\"))
  (pdf-page-count doc) => 12
  (read-pdf \"secret.pdf\" '((password . \"geheim\")))"
      (apply read-pdf-from-bytevector (read-file-bytes path) options))

    ;; --- pages ------------------------------------------------------

    (define-record-type <pdf-page>
      (make-pdf-page doc dict ref index media-box crop-box rotation resources)
      pdf-page?
      (doc page-doc)
      (dict pdf-page-dict)
      (ref pdf-page-ref)
      (index pdf-page-index)
      (media-box pdf-page-media-box)
      (crop-box pdf-page-crop-box)
      (rotation pdf-page-rotation)
      (resources pdf-page-resources))

    (define (normalize-box doc b)
      (let ((b (pdf-resolve doc b)))
        (and (vector? b)
             (= (vector-length b) 4)
             (let
                 ((v (map (lambda (x)
                            (let ((x (pdf-resolve doc x)))
                              (if (number? x) x 0)))
                          (vector->list b))))
               (list (min (car v) (caddr v))
                     (min (cadr v) (cadddr v))
                     (max (car v) (caddr v))
                     (max (cadr v) (cadddr v)))))))

    (define (pdf-pages doc)
      "Syntax: (pdf-pages doc)
Library: (scm pdf reader)
Description: The pages of doc in order, as a list of pdf-page records.
  Read them with pdf-page-index (from 0), pdf-page-dict, pdf-page-ref,
  pdf-page-media-box and pdf-page-crop-box (lists (x0 y0 x1 y1) in
  points), pdf-page-rotation (0, 90, 180 or 270), pdf-page-width and
  pdf-page-height (as displayed), pdf-page-resources and
  pdf-page-contents. Attributes a page inherits from the page tree are
  resolved.
Example: (map pdf-page-width (pdf-pages doc)) => (595 595 842)"
      (or (doc-pages doc)
          (let ((pages (collect-pages doc)))
            (set-doc-pages! doc pages)
            pages)))

    (define (collect-pages doc)
      (let ((acc '())
            (index 0)
            (seen (make-hash-table eqv?)))
        (let walk ((node-ref (pdf-dict-ref (pdf-root doc) 'Pages))
                   (inherited '()))
          (let ((node (pdf-resolve doc node-ref)))
            (when
                (and (pdf-dict? node)
                     (not (and (pdf-ref? node-ref)
                               (hash-table-exists?
                                seen
                                (pdf-ref-number node-ref)))))
              (when (pdf-ref? node-ref)
                (hash-table-set! seen (pdf-ref-number node-ref) #t))
              (let ((kids (pdf-resolve doc (pdf-dict-ref node 'Kids)))
                    (inh (append (let loop
                                     ((keys
                                       '(Resources MediaBox CropBox Rotate)))
                                   (cond
                                    ((null? keys) '())
                                    ((pdf-dict-ref node (car keys))
                                     =>
                                     (lambda (v)
                                       (cons (cons (car keys) v)
                                             (loop (cdr keys)))))
                                    (else (loop (cdr keys)))))
                                 inherited)))
                (if (and (vector? kids)
                         (not (eq? (pdf-dict-ref node 'Type) 'Page)))
                    (vector-for-each (lambda (k) (walk k inh)) kids)
                    (let* ((get (lambda (k)
                                  (let ((e (assq k inh))) (and e (cdr e)))))
                           (media (or (normalize-box doc (get 'MediaBox))
                                      (list 0 0 612 792)))
                           (crop (let ((c (normalize-box doc (get 'CropBox))))
                                   (if c
                                       (list (max (car c) (car media))
                                             (max (cadr c) (cadr media))
                                             (min (caddr c) (caddr media))
                                             (min (cadddr c) (cadddr media)))
                                       media)))
                           (crop (if (or (<= (caddr crop) (car crop))
                                         (<= (cadddr crop) (cadr crop)))
                                     media
                                     crop))
                           (rot (let ((r (pdf-resolve doc (get 'Rotate))))
                                  (if (exact-integer? r)
                                      (modulo (* 90 (round (/ r 90))) 360)
                                      0)))
                           (res (let ((r (pdf-resolve doc (get 'Resources))))
                                  (if (pdf-dict? r) r (pdf-dict)))))
                      (set! acc
                            (cons (make-pdf-page
                                   doc
                                   node
                                   (and (pdf-ref? node-ref) node-ref)
                                   index
                                   media
                                   crop
                                   rot
                                   res)
                                  acc))
                      (set! index (+ index 1))))))))
        (reverse acc)))

    (define (pdf-page-count doc)
      "Syntax: (pdf-page-count doc)
Library: (scm pdf reader)
Description: The number of pages of doc.
Example: (pdf-page-count (read-pdf \"report.pdf\")) => 12"
      (length (pdf-pages doc)))

    (define (pdf-page-width page)
      "Syntax: (pdf-page-width page)
Library: (scm pdf reader)
Description: The width of page in points as displayed: the width of
  its crop box, or its height when the page is rotated by 90 or 270.
Example: (pdf-page-width (car (pdf-pages doc))) => 595"
      (let ((b (pdf-page-crop-box page)))
        (if (memv (pdf-page-rotation page) '(90 270))
            (- (cadddr b) (cadr b))
            (- (caddr b) (car b)))))

    (define (pdf-page-height page)
      "Syntax: (pdf-page-height page)
Library: (scm pdf reader)
Description: The height of page in points as displayed (see
  pdf-page-width).
Example: (pdf-page-height (car (pdf-pages doc))) => 842"
      (let ((b (pdf-page-crop-box page)))
        (if (memv (pdf-page-rotation page) '(90 270))
            (- (caddr b) (car b))
            (- (cadddr b) (cadr b)))))

    (define (pdf-page-contents page)
      "Syntax: (pdf-page-contents page)
Library: (scm pdf reader)
Description: The content streams of page as a list of pdf-stream
  records (the page's /Contents, one stream or several). Their
  decoded data, one after the other, is the page's content.
Example:
  (map pdf-stream-data (pdf-page-contents page))"
      (let* ((doc (page-doc page))
             (c (pdf-resolve doc
                             (pdf-dict-ref (pdf-page-dict page) 'Contents))))
        (cond ((pdf-stream? c) (list c))
              ((vector? c)
               (let loop ((l (vector->list c)))
                 (cond ((null? l) '())
                       ((pdf-resolve doc (car l))
                        =>
                        (lambda (s)
                          (if (pdf-stream? s)
                              (cons s (loop (cdr l)))
                              (loop (cdr l)))))
                       (else (loop (cdr l))))))
              (else '()))))

    ;; --- content streams --------------------------------------------

    (define (pdf-content-operations data)
      "Syntax: (pdf-content-operations bytevector)
Library: (scm pdf reader)
Description: The operations of a content stream as a list of
  (operator operand ...): the operator is a string such as \"Tj\" or
  \"re\", the operands are PDF values. An inline image comes out as
  (\"BI\" dict data) with the image dictionary and its raw data.
Example:
  (pdf-content-operations (string->utf8 \"1 0 0 RG 10 10 50 50 re S\"))
    => ((\"RG\" 1 0 0) (\"re\" 10 10 50 50) (\"S\"))"
      (let ((n (bytevector-length data)))
        (let loop ((pos 0) (operands '()) (acc '()))
          (let-values
              (((x p)
                (guard (e (else (values eof-token n)))
                  (read-object data pos #f #f))))
            (cond ((eq? x eof-token) (reverse acc))
                  ((and (keyword? x) (string=? (keyword-name x) "BI"))
                   (let-values
                       (((dict data-start) (read-inline-image-dict data p)))
                     (let* ((ei (inline-image-end data data-start))
                            (img (bytevector-copy data data-start (car ei))))
                       (loop (cdr ei) '() (cons (list "BI" dict img) acc)))))
                  ((keyword? x)
                   (if (member (keyword-name x) '("]" ">>" ">" "{" "}" ")"))
                       (loop p operands acc)
                       (loop p
                             '()
                             (cons (cons (keyword-name x) (reverse operands))
                                   acc))))
                  (else (loop p (cons x operands) acc)))))))

    ;; The key-value pairs after BI up to ID: (values dict data-start).
    (define (read-inline-image-dict data pos)
      (let loop ((pos pos) (acc '()))
        (let-values (((k p) (read-object data pos #f #f)))
          (cond ((and (keyword? k) (string=? (keyword-name k) "ID"))
                 ;; one white-space byte separates ID from the data
                 (values (%make-pdf-dict (reverse acc))
                         (min (bytevector-length data) (+ p 1))))
                ((eq? k eof-token) (values (%make-pdf-dict (reverse acc)) p))
                ((symbol? k)
                 (let-values (((v p2) (read-object data p #f #f)))
                   (loop p2 (cons (cons k v) acc))))
                (else (loop p acc))))))

    ;; (end-of-data . position after EI) for inline image data at start.
    (define (inline-image-end data start)
      (let ((n (bytevector-length data)))
        (let loop ((i start))
          (let ((e (search-forward data "EI" i)))
            (cond ((not e) (cons n n))
                  ((and (> e start)
                        (white? (bytevector-u8-ref data (- e 1)))
                        (or (= (+ e 2) n)
                            (white? (bytevector-u8-ref data (+ e 2)))))
                   (cons (- e 1) (+ e 2)))
                  (else (loop (+ e 1))))))))

    ;; --- text strings -----------------------------------------------

    ;; PDFDocEncoding 0x18-0x1F and 0x80-0xAD where it differs from
    ;; Latin-1.
    (define pdfdoc-low
      '#(#x02D8 #x02C7 #x02C6 #x02D9 #x02DD #x02DB #x02DA #x02DC))

    (define pdfdoc-high
      '#(#x2022 #x2020 #x2021 #x2026 #x2014 #x2013 #x0192 #x2044 #x2039 #x203A
         #x2212 #x2030 #x201E #x201C #x201D #x2018 #x2019 #x201A #x2122 #xFB01
         #xFB02 #x0141 #x0152 #x0160 #x0178 #x017D #x0131 #x0142 #x0153 #x0161
         #x017E #xFFFD #x20AC))

    (define (pdfdoc-char b)
      (integer->char (cond ((and (>= b #x18) (<= b #x1F))
                            (vector-ref pdfdoc-low (- b #x18)))
                           ((and (>= b #x80) (<= b #xA0))
                            (vector-ref pdfdoc-high (- b #x80)))
                           ((= b #xAD) #xFFFD)
                           (else b))))

    ;; Appends code point cp to buffer b as UTF-8.
    (define (buffer-add-utf8! b cp)
      (cond ((< cp #x80) (buffer-add! b cp))
            ((< cp #x800)
             (buffer-add! b (+ #xC0 (arithmetic-shift cp -6)))
             (buffer-add! b (+ #x80 (bitwise-and cp 63))))
            ((< cp #x10000)
             (buffer-add! b (+ #xE0 (arithmetic-shift cp -12)))
             (buffer-add! b
                          (+ #x80 (bitwise-and (arithmetic-shift cp -6) 63)))
             (buffer-add! b (+ #x80 (bitwise-and cp 63))))
            (else (buffer-add! b (+ #xF0 (arithmetic-shift cp -18)))
                  (buffer-add! b
                               (+ #x80
                                  (bitwise-and (arithmetic-shift cp -12) 63)))
                  (buffer-add! b
                               (+ #x80
                                  (bitwise-and (arithmetic-shift cp -6) 63)))
                  (buffer-add! b (+ #x80 (bitwise-and cp 63))))))

    ;; Characters beyond U+FFFF go through utf8->string: the JVM keeps
    ;; them as surrogate pairs and its integer->char refuses them.
    (define (utf16be->string bv start)
      (let ((n (bytevector-length bv))
            (out (make-buffer)))
        (define (u16 i)
          (+ (* 256 (bytevector-u8-ref bv i)) (bytevector-u8-ref bv (+ i 1))))
        (let loop ((i start))
          (if (> (+ i 2) n)
              (utf8->string (buffer->bytevector out))
              (let ((u (u16 i)))
                (cond ((and (>= u #xD800)
                            (<= u #xDBFF)
                            (<= (+ i 4) n)
                            (>= (u16 (+ i 2)) #xDC00)
                            (<= (u16 (+ i 2)) #xDFFF))
                       (buffer-add-utf8!
                        out
                        (+ #x10000
                           (* (- u #xD800) 1024)
                           (- (u16 (+ i 2)) #xDC00)))
                       (loop (+ i 4)))
                      ((and (>= u #xD800) (<= u #xDFFF))
                       (buffer-add-utf8! out #xFFFD)
                       (loop (+ i 2)))
                      ;; an escape for a language code: ESC lang ESC
                      ((= u #x001B)
                       (let skip ((j (+ i 2)))
                         (cond ((> (+ j 2) n) (loop j))
                               ((= (u16 j) #x1B) (loop (+ j 2)))
                               (else (skip (+ j 2))))))
                      (else (buffer-add-utf8! out u) (loop (+ i 2)))))))))

    (define (pdf-string->string x)
      "Syntax: (pdf-string->string pdf-string)
Library: (scm pdf reader)
Description: The text of a PDF text string (such as a title or a
  bookmark): UTF-16BE with a byte order mark, UTF-8 with one, or else
  PDFDocEncoding. A Scheme string is returned as it is, other values
  give #f.
Example: (pdf-string->string (pdf-string (bytevector 72 105))) => \"Hi\""
      (cond ((string? x) x)
            ((not (pdf-string? x)) #f)
            (else (let* ((bv (pdf-string-bytes x))
                         (n (bytevector-length bv)))
                    (cond ((and (>= n 2)
                                (= (bytevector-u8-ref bv 0) #xFE)
                                (= (bytevector-u8-ref bv 1) #xFF))
                           (utf16be->string bv 2))
                          ((and (>= n 3)
                                (= (bytevector-u8-ref bv 0) #xEF)
                                (= (bytevector-u8-ref bv 1) #xBB)
                                (= (bytevector-u8-ref bv 2) #xBF))
                           (guard (e (else (bytes->latin1 bv 3 n)))
                             (utf8->string bv 3 n)))
                          (else (let ((s (make-string n)))
                                  (do ((i 0 (+ i 1))) ((= i n) s)
                                    (string-set!
                                     s
                                     i
                                     (pdfdoc-char
                                      (bytevector-u8-ref bv i)))))))))))

    ;; --- document information ---------------------------------------

    ;; "D:YYYYMMDDHHmmSSOHH'mm'" as ISO 8601, or the text as it is.
    (define (pdf-date->iso s)
      (let* ((s (if (and (>= (string-length s) 2)
                         (string=? (substring s 0 2) "D:"))
                    (substring s 2 (string-length s))
                    s))
             (n (string-length s))
             (digits (let loop ((i 0))
                       (if (and (< i n) (char-numeric? (string-ref s i)))
                           (loop (+ i 1))
                           i))))
        (if (< digits 4)
            s
            (let* ((part (lambda (start len default)
                           (if (>= digits (+ start len))
                               (substring s start (+ start len))
                               default)))
                   (date (string-append (part 0 4 "")
                                        "-"
                                        (part 4 2 "01")
                                        "-"
                                        (part 6 2 "01")))
                   (time (string-append (part 8 2 "00")
                                        ":"
                                        (part 10 2 "00")
                                        ":"
                                        (part 12 2 "00")))
                   (zone (if (< digits n)
                             (let ((c (string-ref s digits))
                                   (rest (substring s (+ digits 1) n)))
                               (cond ((char=? c #\Z) "Z")
                                     ((memv c '(#\+ #\-))
                                      (let
                                          ((ds
                                            (list->string
                                             (filter-chars
                                              char-numeric?
                                              (string->list rest)))))
                                        (string-append
                                         (string c)
                                         (if (>= (string-length ds) 2)
                                             (substring ds 0 2)
                                             "00")
                                         ":"
                                         (if (>= (string-length ds) 4)
                                             (substring ds 2 4)
                                             "00"))))
                                     (else "")))
                             "")))
              (if (> digits 8) (string-append date "T" time zone) date)))))

    (define (filter-chars pred lst)
      (cond ((null? lst) '())
            ((pred (car lst)) (cons (car lst) (filter-chars pred (cdr lst))))
            (else (filter-chars pred (cdr lst)))))

    (define (char-numeric? c) (and (char>=? c #\0) (char<=? c #\9)))

    (define (pdf-info doc)
      "Syntax: (pdf-info doc)
Library: (scm pdf reader)
Description: The document information dictionary of doc as an alist
  of (key . string), key the entry's name as a symbol (Title, Author,
  Subject, Keywords, Creator, Producer, CreationDate, ModDate and any
  other). Dates stay as written (D:YYYYMMDDHHmmSS...).
Example: (assq 'Title (pdf-info doc)) => (Title . \"Annual report\")"
      (let ((info (pdf-resolve doc (pdf-dict-ref (doc-trailer doc) 'Info))))
        (if (pdf-dict? info)
            (let loop ((es (pdf-dict-entries info)))
              (if (null? es)
                  '()
                  (let ((v (pdf-resolve doc (cdar es))))
                    (cond ((pdf-string? v)
                           (cons (cons (caar es) (pdf-string->string v))
                                 (loop (cdr es))))
                          ((symbol? v)
                           (cons (cons (caar es) (symbol->string v))
                                 (loop (cdr es))))
                          (else (loop (cdr es)))))))
            '())))

    (define meta-keys
      '((Title . title)
        (Subject . subject)
        (Author . creator)
        (Keywords . keywords)
        (Creator . application)
        (Producer . producer)
        (CreationDate . created)
        (ModDate . modified)))

    (define (pdf-meta doc)
      (let ((info (pdf-info doc)))
        (append (let loop ((ks meta-keys))
                  (cond ((null? ks) '())
                        ((assq (caar ks) info)
                         =>
                         (lambda (e)
                           (let
                               ((v (if (memq (caar ks)
                                             '(CreationDate ModDate))
                                       (pdf-date->iso (cdr e))
                                       (cdr e))))
                             (if (string=? v "")
                                 (loop (cdr ks))
                                 (cons (cons (cdar ks) v) (loop (cdr ks)))))))
                        (else (loop (cdr ks)))))
                (list (cons 'pages (pdf-page-count doc))
                      (cons 'pdf-version (pdf-version doc))
                      (cons 'encrypted (pdf-encrypted? doc))))))

    (define (read-pdf-meta path . options)
      "Syntax: (read-pdf-meta path [options])
Library: (scm pdf reader)
Description: The properties of the PDF file at path as an alist, with
  the keys of (scm odf reader) and (scm ooxml docprops-reader) where
  they overlap: title, subject, creator (the author), keywords,
  application (the program that made the original), producer (the
  program that made the PDF), created and modified (ISO 8601), pages,
  pdf-version and encrypted. Empty and missing properties are left
  out. options as for read-pdf.
Example:
  (read-pdf-meta \"report.pdf\")
    => ((title . \"Annual report\") (creator . \"Anna Muster\")
        (created . \"2026-03-01T10:15:00+01:00\") (pages . 12)
        (pdf-version . \"1.7\") (encrypted . #f))"
      (pdf-meta (apply read-pdf path options)))

    ;; --- outline ----------------------------------------------------

    (define-record-type <pdf-outline-item>
      (make-pdf-outline-item title page children)
      pdf-outline-item?
      (title pdf-outline-item-title)
      (page pdf-outline-item-page)
      (children pdf-outline-item-children))

    ;; page object number -> index
    (define (page-index-table doc)
      (let ((t (make-hash-table eqv?)))
        (for-each (lambda (p)
                    (when (pdf-page-ref p)
                      (hash-table-set! t
                                       (pdf-ref-number (pdf-page-ref p))
                                       (pdf-page-index p))))
                  (pdf-pages doc))
        t))

    ;; The value for key in a name tree, or #f.
    (define (name-tree-lookup doc node key)
      (let loop ((node (pdf-resolve doc node))
                 (depth 0))
        (and (pdf-dict? node)
             (< depth 32)
             (let ((names (pdf-resolve doc (pdf-dict-ref node 'Names)))
                   (kids (pdf-resolve doc (pdf-dict-ref node 'Kids))))
               (or (and (vector? names)
                        (let scan ((i 0))
                          (and (< (+ i 1) (vector-length names))
                               (let
                                   ((k (pdf-resolve doc
                                                    (vector-ref names i))))
                                 (if (and (pdf-string? k)
                                          (equal? (pdf-string-bytes k) key))
                                     (vector-ref names (+ i 1))
                                     (scan (+ i 2)))))))
                   (and (vector? kids)
                        (let scan ((i 0))
                          (and (< i (vector-length kids))
                               (or (loop (vector-ref kids i) (+ depth 1))
                                   (scan (+ i 1)))))))))))

    ;; The explicit destination array of a destination, or #f.
    (define (pdf-resolve-destination doc dest)
      "Syntax: (pdf-resolve-destination doc destination)
Library: (scm pdf reader)
Description: The explicit destination array, such as #(page-ref XYZ 0
  800 #f), of a destination of doc: an array, a named destination (a
  name or a string, looked up in the catalog's /Dests or /Names), or a
  dictionary with /D. #f if it cannot be resolved.
Example:
  (pdf-resolve-destination doc (pdf-string (string->utf8 \"chapter1\")))
    => #(#<record> XYZ 0 800 0)"
      (let ((d (pdf-resolve doc dest)))
        (cond ((vector? d) d)
              ((pdf-dict? d)
               (pdf-resolve-destination doc (pdf-dict-ref d 'D)))
              ((or (pdf-string? d) (symbol? d))
               (let* ((key (if (symbol? d)
                               (string->bytes (symbol->string d))
                               (pdf-string-bytes d)))
                      (root (pdf-root doc))
                      (dests (pdf-resolve doc (pdf-dict-ref root 'Dests)))
                      (names (pdf-resolve doc (pdf-dict-ref root 'Names))))
                 (let
                     ((found (or (and (pdf-dict? dests)
                                      (symbol? d)
                                      (pdf-dict-ref dests d))
                                 (and (pdf-dict? names)
                                      (name-tree-lookup
                                       doc
                                       (pdf-dict-ref names 'Dests)
                                       key)))))
                   (and found
                        (let ((r (pdf-resolve doc found)))
                          (if (vector? r)
                              r
                              (and (pdf-dict? r)
                                   (let
                                       ((dd
                                         (pdf-resolve doc
                                                      (pdf-dict-ref r 'D))))
                                     (and (vector? dd) dd)))))))))
              (else #f))))

    (define (item-page doc item table)
      (let* ((dest (or (pdf-dict-ref item 'Dest)
                       (let ((a (pdf-resolve doc (pdf-dict-ref item 'A))))
                         (and (pdf-dict? a)
                              (eq? (pdf-resolve doc (pdf-dict-ref a 'S))
                                   'GoTo)
                              (pdf-dict-ref a 'D)))))
             (arr (and dest (pdf-resolve-destination doc dest)))
             (target (and arr (> (vector-length arr) 0) (vector-ref arr 0))))
        (cond ((pdf-ref? target)
               (hash-table-ref/default table (pdf-ref-number target) #f))
              ((exact-integer? target)
               (and (< -1 target (pdf-page-count doc)) target))
              (else #f))))

    (define (pdf-outline doc)
      "Syntax: (pdf-outline doc)
Library: (scm pdf reader)
Description: The outline (bookmarks) of doc as a list of
  pdf-outline-item records, read with pdf-outline-item-title (a
  string), pdf-outline-item-page (the index of the target page from
  0, or #f when the item does not go to a page of doc) and
  pdf-outline-item-children.
Example:
  (map pdf-outline-item-title (pdf-outline doc))
    => (\"Introduction\" \"Results\")"
      (let* ((outlines (pdf-resolve doc
                                    (pdf-dict-ref (pdf-root doc) 'Outlines)))
             (table (page-index-table doc))
             (seen (make-hash-table eqv?)))
        (define (items first depth)
          (let loop ((ref first) (acc '()) (count 0))
            (let ((item (pdf-resolve doc ref)))
              (if (or (not (pdf-dict? item))
                      (> depth 64)
                      (> count 100000)
                      (and (pdf-ref? ref)
                           (hash-table-exists? seen (pdf-ref-number ref))))
                  (reverse acc)
                  (begin
                    (when (pdf-ref? ref)
                      (hash-table-set! seen (pdf-ref-number ref) #t))
                    (loop (pdf-dict-ref item 'Next)
                          (cons (make-pdf-outline-item
                                 (or (pdf-string->string
                                      (pdf-resolve
                                       doc
                                       (pdf-dict-ref item 'Title)))
                                     "")
                                 (item-page doc item table)
                                 (items (pdf-dict-ref item 'First)
                                        (+ depth 1)))
                                acc)
                          (+ count 1)))))))
        (if (pdf-dict? outlines)
            (items (pdf-dict-ref outlines 'First) 0)
            '())))))
