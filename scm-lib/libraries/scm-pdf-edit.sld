(define-library (scm pdf edit)
  (import (scheme base)
          (scheme file)
          (srfi 69)
          (srfi 151)
          (scm compression)
          (scm crypto)
          (prefix (scm pdf) w:)
          (scm pdf reader))
  (export make-pdf-builder
          pdf-builder->bytevector
          pdf-builder-add-blank-page!
          pdf-builder-add-outline!
          pdf-builder-add-page!
          pdf-builder-overlay!
          pdf-builder-page-count
          pdf-builder-rotate-page!
          pdf-builder-save
          pdf-builder-set-info!
          pdf-builder?
          pdf-delete-pages
          pdf-extract-pages
          pdf-insert-blank-pages
          pdf-merge
          pdf-n-up
          pdf-overlay
          pdf-page-numbers
          pdf-rotate-pages
          pdf-split
          pdf-stamp-pages
          pdf-underlay)
  (begin

    ;; --------------------------------------------------------------
    ;; Editing PDFs: pages of existing documents are copied into a new
    ;; one, pure Scheme on (scm pdf reader).
    ;;
    ;; A builder collects output pages. Copying a page copies every
    ;; object it reaches, once per source document, so fonts and images
    ;; that several pages share stay shared. Streams keep their encoded
    ;; data; an encrypted source is written decrypted. References to
    ;; other pages (links, annotations) point to their copy when that
    ;; page is part of the output, and become null otherwise.
    ;;
    ;; Pages of another PDF are placed on output pages as form
    ;; XObjects: overlays, underlays, stamps and n-up sheets.
    ;; --------------------------------------------------------------

    ;; --- builder ----------------------------------------------------

    ;; ids: the next object number; objects: id -> value;
    ;; sources: doc -> source state (an alist, documents compare by eq?)
    (define-record-type <pdf-builder>
      (%make-pdf-builder next-id objects pages sources outline info catalog)
      pdf-builder?
      (next-id builder-next-id set-builder-next-id!)
      (objects builder-objects)
      ;; output pages, newest first
      (pages builder-pages set-builder-pages!)
      (sources builder-sources set-builder-sources!)
      ;; top-level outline items, newest first
      (outline builder-outline set-builder-outline!)
      ;; alist of (symbol . string) for the /Info dictionary
      (info builder-info set-builder-info!)
      ;; alist of catalog entries copied from a source
      (catalog builder-catalog set-builder-catalog!))

    ;; memo: source object number -> new id
    ;; page-numbers: source page object number -> #t
    ;; placed: source page object number -> output page id (first copy)
    (define-record-type <source>
      (make-source doc memo page-numbers placed)
      source?
      (doc source-doc)
      (memo source-memo)
      (page-numbers source-page-numbers)
      (placed source-placed))

    ;; An output page. entries: the page dictionary's other entries,
    ;; already copied; contents: list of values (references or new
    ;; streams), in order; resources: a pdf-dict, copied.
    (define-record-type <out-page>
      (make-out-page id entries contents resources media-box crop-box
                     rotation)
      out-page?
      (id out-page-id)
      (entries out-page-entries)
      (contents out-page-contents set-out-page-contents!)
      (resources out-page-resources set-out-page-resources!)
      (media-box out-page-media-box)
      (crop-box out-page-crop-box)
      (rotation out-page-rotation set-out-page-rotation!))

    ;; A reference to a source page, resolved when the document is
    ;; written: the page's copy, or null.
    (define-record-type <page-link>
      (make-page-link source number)
      page-link?
      (source page-link-source)
      (number page-link-number))

    (define-record-type <outline-item>
      (make-outline-item title page children)
      outline-item?
      (title outline-item-title)
      (page outline-item-page)
      ;; newest first
      (children outline-item-children set-outline-item-children!))

    (define (make-pdf-builder)
      "Syntax: (make-pdf-builder)
Library: (scm pdf edit)
Description: Makes an empty builder for a new PDF. Add pages with
  pdf-builder-add-page! (a page of a document read with (scm pdf
  reader)) and pdf-builder-add-blank-page!, then write the result with
  pdf-builder->bytevector or pdf-builder-save.
Example:
  (define b (make-pdf-builder))
  (define doc (read-pdf \"in.pdf\"))
  (for-each (lambda (p) (pdf-builder-add-page! b doc p))
            (reverse (pdf-pages doc)))
  (pdf-builder-save b \"reversed.pdf\")"
      ;; ids 1 and 2 are the catalog and the page tree
      (%make-pdf-builder 3 (make-hash-table eqv?) '() '() '() '() '()))

    (define (allocate-id! b)
      (let ((id (builder-next-id b)))
        (set-builder-next-id! b (+ id 1))
        id))

    (define (add-object! b value)
      (let ((id (allocate-id! b)))
        (hash-table-set! (builder-objects b) id value)
        (pdf-ref id 0)))

    (define (builder-source b doc)
      (let ((e (assq doc (builder-sources b))))
        (if e
            (cdr e)
            (let ((pages (make-hash-table eqv?)))
              (for-each (lambda (p)
                          (when (pdf-page-ref p)
                            (hash-table-set! pages
                                             (pdf-ref-number (pdf-page-ref p))
                                             #t)))
                        (pdf-pages doc))
              (let
                  ((s (make-source doc
                                   (make-hash-table eqv?)
                                   pages
                                   (make-hash-table eqv?))))
                (set-builder-sources! b
                                      (cons (cons doc s) (builder-sources b)))
                s)))))

    (define (pdf-builder-page-count b)
      "Syntax: (pdf-builder-page-count builder)
Library: (scm pdf edit)
Description: The number of pages added to builder so far.
Example: (pdf-builder-page-count (make-pdf-builder)) => 0"
      (length (builder-pages b)))

    (define (out-page-ref b index)
      (let ((pages (builder-pages b)))
        (unless (and (exact-integer? index) (< -1 index (length pages)))
          (error "pdf builder: no output page with index" index))
        (list-ref pages (- (length pages) index 1))))

    ;; --- copying ----------------------------------------------------

    (define (copy-value b src x)
      (cond ((pdf-ref? x) (copy-ref b src (pdf-ref-number x)))
            ((vector? x) (vector-map (lambda (v) (copy-value b src v)) x))
            ((pdf-dict? x) (copy-dict b src x))
            ((pdf-stream? x)
             (pdf-stream (copy-dict b src (pdf-stream-dict x))
                         (pdf-stream-raw x)))
            (else x)))

    (define (copy-dict b src d)
      (let ((doc (source-doc src)))
        (%dict (map (lambda (e)
                      (cons (car e)
                            (copy-value
                             b
                             src
                             ;; named destinations become explicit ones: the
                             ;; name table is not copied
                             (if (and (or
                                       (eq? (car e) 'Dest)
                                       (and
                                        (eq? (car e) 'D)
                                        (eq?
                                         (pdf-resolve doc (pdf-dict-ref d 'S))
                                         'GoTo)))
                                      (let ((v (pdf-resolve doc (cdr e))))
                                        (or (pdf-string? v) (symbol? v))))
                                 (or (pdf-resolve-destination doc (cdr e))
                                     pdf-null)
                                 (cdr e)))))
                    (pdf-dict-entries d)))))

    (define (%dict entries)
      (apply pdf-dict
             (let loop ((es entries))
               (if (null? es)
                   '()
                   (cons (caar es) (cons (cdar es) (loop (cdr es))))))))

    (define (copy-ref b src num)
      (let ((memo (source-memo src)))
        (cond ((hash-table-ref/default memo num #f)
               =>
               (lambda (id) (pdf-ref id 0)))
              ((hash-table-exists? (source-page-numbers src) num)
               (make-page-link src num))
              (else (let ((x (pdf-object (source-doc src) num)))
                      (if (and (pdf-dict? x)
                               (memq (pdf-dict-ref x 'Type) '(Pages Catalog)))
                          pdf-null
                          (let ((id (allocate-id! b)))
                            ;; memo first: the object may refer to itself
                            (hash-table-set! memo num id)
                            (hash-table-set! (builder-objects b)
                                             id
                                             (copy-value b src x))
                            (pdf-ref id 0))))))))

    ;; page dictionary entries that are not copied as they are
    (define page-own-keys
      '(Type Parent Contents Resources MediaBox CropBox Rotate StructParents))

    (define (page-contents-values page)
      (let ((c (pdf-dict-ref (pdf-page-dict page) 'Contents)))
        (cond ((vector? c) (vector->list c))
              ((not c) '())
              (else (list c)))))

    (define (pdf-builder-add-page! b doc page . rotate)
      "Syntax: (pdf-builder-add-page! builder doc page [rotate])
Library: (scm pdf edit)
Description: Appends a copy of page, a page of the pdf document doc
  (see pdf-pages of (scm pdf reader)), to builder; page may also be the
  index of the page in doc (from 0). rotate turns the copy by that many
  degrees clockwise (a multiple of 90). Returns the index of the new
  page in the output, from 0.
Example:
  (pdf-builder-add-page! b doc 0)
  (pdf-builder-add-page! b doc (cadr (pdf-pages doc)) 90)"
      (let* ((page (if (exact-integer? page)
                       (let ((ps (pdf-pages doc)))
                         (unless (< -1 page (length ps))
                           (error "pdf-builder-add-page!: no page with index"
                                  page))
                         (list-ref ps page))
                       page))
             (src (builder-source b doc))
             (id (allocate-id! b))
             (entries (let loop ((es (pdf-dict-entries (pdf-page-dict page))))
                        (cond ((null? es) '())
                              ((memq (caar es) page-own-keys) (loop (cdr es)))
                              (else (cons
                                     (cons (caar es)
                                           (copy-value b src (cdar es)))
                                     (loop (cdr es)))))))
             (contents (map (lambda (c) (copy-value b src c))
                            (page-contents-values page)))
             (resources (copy-value b src (pdf-page-resources page)))
             (out (make-out-page id entries contents resources
                                 (pdf-page-media-box page)
                                 (pdf-page-crop-box page)
                                 (modulo
                                  (+ (pdf-page-rotation page)
                                     (if (pair? rotate) (car rotate) 0))
                                  360))))
        (when (pdf-page-ref page)
          (let ((num (pdf-ref-number (pdf-page-ref page))))
            (unless (hash-table-exists? (source-placed src) num)
              (hash-table-set! (source-placed src) num id))))
        (set-builder-pages! b (cons out (builder-pages b)))
        (- (length (builder-pages b)) 1)))

    (define (pdf-builder-add-blank-page! b width height)
      "Syntax: (pdf-builder-add-blank-page! builder width height)
Library: (scm pdf edit)
Description: Appends an empty page of width by height points to
  builder and returns its index in the output, from 0.
Example: (pdf-builder-add-blank-page! b 595 842)"
      (let* ((box (list 0 0 width height))
             (out (make-out-page (allocate-id! b)
                                 '()
                                 '()
                                 (pdf-dict)
                                 box
                                 box
                                 0)))
        (set-builder-pages! b (cons out (builder-pages b)))
        (- (length (builder-pages b)) 1)))

    (define (pdf-builder-rotate-page! b index degrees)
      "Syntax: (pdf-builder-rotate-page! builder index degrees)
Library: (scm pdf edit)
Description: Turns the output page with the given index (from 0) by
  degrees clockwise, a multiple of 90.
Example: (pdf-builder-rotate-page! b 0 90)"
      (let ((p (out-page-ref b index)))
        (set-out-page-rotation! p
                                (modulo (+ (out-page-rotation p) degrees)
                                        360))))

    (define (pdf-builder-set-info! b alist)
      "Syntax: (pdf-builder-set-info! builder alist)
Library: (scm pdf edit)
Description: Sets entries of the document information of the output:
  alist holds (key . string) pairs, key a symbol such as Title, Author,
  Subject, Keywords, Creator or Producer; a value #f removes the entry.
  Entries not named stay as they are.
Example: (pdf-builder-set-info! b '((Title . \"Merged\") (Author . #f)))"
      ;; existing keys keep their place, new ones come last
      (let loop ((info (builder-info b))
                 (new alist))
        (if (null? new)
            (set-builder-info! b
                               (let drop ((info info))
                                 (cond ((null? info) '())
                                       ((not (cdar info)) (drop (cdr info)))
                                       (else
                                        (cons (car info)
                                              (drop (cdr info)))))))
            (loop (if (assq (caar new) info)
                      (map (lambda (e)
                             (if (eq? (car e) (caar new)) (car new) e))
                           info)
                      (append info (list (car new))))
                  (cdr new)))))

    (define (pdf-builder-add-outline! b title index . parent)
      "Syntax: (pdf-builder-add-outline! builder title index [parent])
Library: (scm pdf edit)
Description: Adds an outline item (bookmark) titled title that goes to
  the output page with the given index (from 0, or #f for an item
  without target). With parent, an item returned by an earlier call,
  the new item becomes its last child; else a top-level item. Returns
  the new item.
Example:
  (define ch (pdf-builder-add-outline! b \"Chapter 1\" 0))
  (pdf-builder-add-outline! b \"Section 1.1\" 2 ch)"
      (let ((item (make-outline-item title index '())))
        (if (and (pair? parent) (car parent))
            (set-outline-item-children!
             (car parent)
             (cons item (outline-item-children (car parent))))
            (set-builder-outline! b (cons item (builder-outline b))))
        item))

    ;; --- placing pages as forms ---------------------------------------

    ;; Affine matrices (a b c d e f), applied left to right.
    (define (mat-mul m n)
      (let ((a (list-ref m 0))
            (b (list-ref m 1))
            (c (list-ref m 2))
            (d (list-ref m 3))
            (e (list-ref m 4))
            (f (list-ref m 5))
            (a2 (list-ref n 0))
            (b2 (list-ref n 1))
            (c2 (list-ref n 2))
            (d2 (list-ref n 3))
            (e2 (list-ref n 4))
            (f2 (list-ref n 5)))
        (list (+ (* a a2) (* b c2))
              (+ (* a b2) (* b d2))
              (+ (* c a2) (* d c2))
              (+ (* c b2) (* d d2))
              (+ (* e a2) (* f c2) e2)
              (+ (* e b2) (* f d2) f2))))

    (define (mat-invert m)
      (let* ((a (list-ref m 0))
             (b (list-ref m 1))
             (c (list-ref m 2))
             (d (list-ref m 3))
             (e (list-ref m 4))
             (f (list-ref m 5))
             (det (- (* a d) (* b c))))
        (list (/ d det)
              (/ (- b) det)
              (/ (- c) det)
              (/ a det)
              (/ (- (* c f) (* d e)) det)
              (/ (- (* b e) (* a f)) det))))

    ;; The matrix from the displayed page (upright, origin bottom left,
    ;; the size of the crop box turned by rotation) to page space.
    (define (display->page box rotation)
      (let* ((x0 (car box))
             (y0 (cadr box))
             (w (- (caddr box) x0))
             (h (- (cadddr box) y0)))
        (case rotation
          ((90) (list 0 1 -1 0 (+ x0 w) y0))
          ((180) (list -1 0 0 -1 (+ x0 w) (+ y0 h)))
          ((270) (list 0 -1 1 0 x0 (+ y0 h)))
          (else (list 1 0 0 1 x0 y0)))))

    (define (display-size box rotation)
      (let ((w (- (caddr box) (car box)))
            (h (- (cadddr box) (cadr box))))
        (if (memv rotation '(90 270)) (cons h w) (cons w h))))

    ;; Page of doc as a form XObject in b; returns (ref . page).
    (define (page-form! b doc page)
      (let* ((src (builder-source b doc))
             (data (let
                       ((parts (map (lambda (s) (pdf-stream-data s))
                                    (pdf-page-contents page))))
                     (apply bytevector-append
                            (let join ((ps parts))
                              (cond ((null? ps) '())
                                    ((null? (cdr ps)) (list (car ps)))
                                    (else
                                     (cons
                                      (car ps)
                                      (cons (bytevector 10)
                                            (join (cdr ps))))))))))
             (box (pdf-page-crop-box page)))
        (add-object! b
                     (pdf-stream (pdf-dict
                                  'Type
                                  'XObject
                                  'Subtype
                                  'Form
                                  'BBox
                                  (list->vector box)
                                  'Resources
                                  (copy-value b src (pdf-page-resources page))
                                  'Filter
                                  'FlateDecode)
                                 (zlib-compress data)))))

    ;; A name for a new resource in the subdictionary category of the
    ;; resources dict, not used yet.
    (define (fresh-name b resources category prefix)
      (let ((sub (builder-resolve b (pdf-dict-ref resources category))))
        (let loop ((i 1))
          (let
              ((name (string->symbol (string-append prefix
                                                    (number->string i)))))
            (if (and (pdf-dict? sub) (pdf-dict-ref sub name))
                (loop (+ i 1))
                name)))))

    ;; resources with name -> ref added to its XObject subdictionary;
    ;; a referenced subdictionary is resolved through b.
    (define (resources-with-xobject b resources name ref)
      (let* ((old (builder-resolve b (pdf-dict-ref resources 'XObject)))
             (sub (%dict (append (if (pdf-dict? old)
                                     (pdf-dict-entries old)
                                     '())
                                 (list (cons name ref))))))
        (%dict (append (let loop ((es (pdf-dict-entries resources)))
                         (cond ((null? es) '())
                               ((eq? (caar es) 'XObject) (loop (cdr es)))
                               (else (cons (car es) (loop (cdr es))))))
                       (list (cons 'XObject sub))))))

    ;; x, or the copied object x refers to
    (define (builder-resolve b x)
      (if (pdf-ref? x)
          (hash-table-ref/default (builder-objects b) (pdf-ref-number x) #f)
          x))

    (define (content-stream text) (pdf-stream (pdf-dict) (string->utf8 text)))

    (define (format-number n)
      (cond ((exact-integer? n) (number->string n))
            ((not (real? n)) "0")
            (else (let* ((r (exact (round (* n 10000))))
                         (s (number->string (abs r)))
                         (s (if (< (string-length s) 5)
                                (string-append
                                 (make-string (- 5 (string-length s)) #\0)
                                 s)
                                s))
                         (int (substring s 0 (- (string-length s) 4)))
                         (frac (let trim
                                   ((f (substring s
                                                  (- (string-length s) 4)
                                                  (string-length s))))
                                 (if (and
                                      (> (string-length f) 0)
                                      (char=?
                                       (string-ref f (- (string-length f) 1))
                                       #\0))
                                     (trim
                                      (substring f 0 (- (string-length f) 1)))
                                     f))))
                    (string-append (if (< r 0) "-" "")
                                   int
                                   (if (string=? frac "") "" ".")
                                   frac)))))

    (define (matrix->string m)
      (let loop ((m m) (acc ""))
        (if (null? m)
            acc
            (loop (cdr m) (string-append acc (format-number (car m)) " ")))))

    (define (pdf-builder-overlay! b index doc page . options)
      "Syntax: (pdf-builder-overlay! builder index doc page [options])
Library: (scm pdf edit)
Description: Draws page, a page of the pdf document doc (or its index
  from 0), on the output page with the given index. Both pages are
  taken as displayed: the bottom left corners of their visible areas
  meet and rotation is accounted for. options is an alist: (under . #t)
  draws page below the existing content (an underlay, such as a
  letterhead), else above it (an overlay, such as a stamp);
  (matrix . (a b c d e f)) transforms page further, in points of the
  displayed output page.
Example:
  (pdf-builder-overlay! b 0 (read-pdf \"stamp.pdf\") 0)
  (pdf-builder-overlay! b 0 letterhead 0 '((under . #t)))"
      (let* ((page (if (exact-integer? page)
                       (list-ref (pdf-pages doc) page)
                       page))
             (target (out-page-ref b index))
             (under? (let
                         ((e (assq 'under
                                   (if (pair? options) (car options) '()))))
                       (and e (cdr e))))
             (extra (let
                        ((e (assq 'matrix
                                  (if (pair? options) (car options) '()))))
                      (if e (cdr e) '(1 0 0 1 0 0))))
             (form (page-form! b doc page))
             (name (fresh-name b (out-page-resources target) 'XObject "Pg"))
             (m (mat-mul (mat-mul (mat-invert
                                   (display->page (pdf-page-crop-box page)
                                                  (pdf-page-rotation page)))
                                  extra)
                         (display->page (out-page-crop-box target)
                                        (out-page-rotation target))))
             (draw (string-append "q "
                                  (matrix->string m)
                                  "cm /"
                                  (symbol->string name)
                                  " Do Q\n")))
        (set-out-page-resources! target
                                 (resources-with-xobject
                                  b
                                  (out-page-resources target)
                                  name
                                  form))
        (set-out-page-contents! target
                                (cond ((null? (out-page-contents target))
                                       (list (content-stream draw)))
                                      (under?
                                       (cons (content-stream draw)
                                             (out-page-contents target)))
                                      (else
                                       ;; the page's own content in q ... Q, so the state it
                                       ;; leaves does not affect the overlay
                                       (append
                                        (list (content-stream "q\n"))
                                        (out-page-contents target)
                                        (list
                                         (content-stream
                                          (string-append "\nQ\n" draw)))))))))

    ;; --- writing ------------------------------------------------------

    (define (latin1-bytes s)
      (let* ((n (string-length s))
             (bv (make-bytevector n)))
        (do ((i 0 (+ i 1))) ((= i n) bv)
          (bytevector-u8-set! bv i
                              (bitwise-and (char->integer (string-ref s i))
                                           255)))))

    (define (hex2 n)
      (let ((s (number->string n 16))) (if (< n 16) (string-append "0" s) s)))

    (define (name->string sym)
      (let ((bv (latin1-bytes (symbol->string sym))))
        (let loop ((i 0) (acc '()))
          (if (= i (bytevector-length bv))
              (apply string-append "/" (reverse acc))
              (let ((c (bytevector-u8-ref bv i)))
                (loop (+ i 1)
                      (cons (if (or (< c 33)
                                    (> c 126)
                                    (memv
                                     c
                                     '(35 37 40 41 47 60 62 91 93 123 125)))
                                (string-append "#" (hex2 c))
                                (string (integer->char c)))
                            acc)))))))

    (define (string->pdf-literal bv)
      (let ((n (bytevector-length bv)))
        (if (let loop ((i 0))
              (or (= i n)
                  (let ((c (bytevector-u8-ref bv i)))
                    (and (>= c 32) (<= c 126) (loop (+ i 1))))))
            (let loop ((i 0) (acc '("(")))
              (if (= i n)
                  (apply string-append (reverse (cons ")" acc)))
                  (let ((c (integer->char (bytevector-u8-ref bv i))))
                    (loop (+ i 1)
                          (cons (case c
                                  ((#\( #\) #\\) (string #\\ c))
                                  (else (string c)))
                                acc)))))
            (string-append "<" (bytevector->hex bv) ">"))))

    ;; A text string: PDFDocEncoding for ASCII, else UTF-16BE.
    (define (text->pdf-string s)
      (if (let loop ((i 0))
            (or (= i (string-length s))
                (let ((c (char->integer (string-ref s i))))
                  (and (>= c 32) (< c 127) (loop (+ i 1))))))
          (pdf-string (string->utf8 s))
          (pdf-string (utf16be s))))

    (define (utf16be s)
      (let ((out (open-output-bytevector)))
        (write-u8 #xFE out)
        (write-u8 #xFF out)
        (let ((bv (string->utf8 s)))
          ;; decode UTF-8 to code points, so characters beyond U+FFFF
          ;; come out as surrogate pairs on every implementation
          (let loop ((i 0))
            (when (< i (bytevector-length bv))
              (let* ((b0 (bytevector-u8-ref bv i))
                     (len (cond ((< b0 #x80) 1)
                                ((< b0 #xE0) 2)
                                ((< b0 #xF0) 3)
                                (else 4)))
                     (cp (let acc ((k 1)
                                   (v (case len
                                        ((1) b0)
                                        ((2) (bitwise-and b0 #x1F))
                                        ((3) (bitwise-and b0 #x0F))
                                        (else (bitwise-and b0 #x07)))))
                           (if (= k len)
                               v
                               (acc (+ k 1)
                                    (+ (* v 64)
                                       (bitwise-and
                                        (bytevector-u8-ref bv (+ i k))
                                        #x3F)))))))
                (define (u16 u)
                  (write-u8 (arithmetic-shift u -8) out)
                  (write-u8 (bitwise-and u 255) out))
                (if (< cp #x10000)
                    (u16 cp)
                    (let ((c (- cp #x10000)))
                      (u16 (+ #xD800 (arithmetic-shift c -10)))
                      (u16 (+ #xDC00 (bitwise-and c #x3FF)))))
                (loop (+ i len))))))
        (get-output-bytevector out)))

    ;; The bytes of value x for output; page links are resolved.
    (define (write-value x out)
      (cond ((pdf-ref? x)
             (write-string (string-append (number->string (pdf-ref-number x))
                                          " 0 R")
                           out))
            ((page-link? x)
             (let
                 ((id (hash-table-ref/default
                       (source-placed (page-link-source x))
                       (page-link-number x)
                       #f)))
               (write-string (if id
                                 (string-append (number->string id) " 0 R")
                                 "null")
                             out)))
            ((symbol? x) (write-string (name->string x) out))
            ((number? x) (write-string (format-number x) out))
            ((eq? x #t) (write-string "true" out))
            ((not x) (write-string "false" out))
            ((pdf-null? x) (write-string "null" out))
            ((pdf-string? x)
             (write-string (string->pdf-literal (pdf-string-bytes x)) out))
            ((string? x) (write-value (text->pdf-string x) out))
            ((vector? x)
             (write-string "[" out)
             (let loop ((i 0))
               (when (< i (vector-length x))
                 (when (> i 0) (write-string " " out))
                 (write-value (vector-ref x i) out)
                 (loop (+ i 1))))
             (write-string "]" out))
            ((pdf-dict? x)
             (write-string "<<" out)
             (for-each (lambda (e)
                         (write-string (name->string (car e)) out)
                         (write-string " " out)
                         (write-value (cdr e) out))
                       (pdf-dict-entries x))
             (write-string ">>" out))
            ((list? x) (write-value (list->vector x) out))
            (else (error "pdf builder: cannot write value" x))))

    (define (write-utf8 s out) (write-bytevector (string->utf8 s) out))

    ;; Like write-value, but write-string on a binary port: values are
    ;; rendered to a string port first.
    (define (value->bytes x)
      (let ((sp (open-output-string)))
        (write-value x sp)
        (latin1-bytes (get-output-string sp))))

    (define (write-object id x out offsets)
      (hash-table-set! offsets id
                       (bytevector-length (get-output-bytevector out)))
      (write-utf8 (string-append (number->string id) " 0 obj\n") out)
      (if (pdf-stream? x)
          (let* ((data (pdf-stream-raw x))
                 (d (%dict (append (let loop
                                       ((es
                                         (pdf-dict-entries
                                          (pdf-stream-dict x))))
                                     (cond
                                      ((null? es) '())
                                      ((eq? (caar es) 'Length)
                                       (loop (cdr es)))
                                      (else (cons (car es) (loop (cdr es))))))
                                   (list
                                    (cons 'Length
                                          (bytevector-length data)))))))
            (write-bytevector (value->bytes d) out)
            (write-utf8 "\nstream\n" out)
            (write-bytevector data out)
            (write-utf8 "\nendstream" out))
          (write-bytevector (value->bytes x) out))
      (write-utf8 "\nendobj\n" out))

    ;; Outline items as objects: returns the id of the outlines root,
    ;; or #f when there are none.
    (define (add-outline-objects! b pages-ids)
      (define (page-dest index)
        (and (exact-integer? index)
             (< -1 index (vector-length pages-ids))
             (vector (pdf-ref (vector-ref pages-ids index) 0)
                     'XYZ
                     pdf-null
                     pdf-null
                     pdf-null)))
      ;; items: in order; returns (first-id last-id count)
      (define (add-items! items parent-id)
        (let ((ids (map (lambda (i) (allocate-id! b)) items)))
          (let loop ((items items) (rest ids) (prev #f) (count 0))
            (if (null? items)
                (list (car ids) (list-ref ids (- (length ids) 1)) count)
                (let* ((item (car items))
                       (id (car rest))
                       (children (reverse (outline-item-children item)))
                       (sub (and (pair? children) (add-items! children id)))
                       (dest (page-dest (outline-item-page item)))
                       (entries (append
                                 (list (cons
                                        'Title
                                        (text->pdf-string
                                         (outline-item-title item)))
                                       (cons 'Parent (pdf-ref parent-id 0)))
                                 (if prev
                                     (list (cons 'Prev (pdf-ref prev 0)))
                                     '())
                                 (if (pair? (cdr rest))
                                     (list
                                      (cons 'Next (pdf-ref (cadr rest) 0)))
                                     '())
                                 (if sub
                                     (list (cons 'First (pdf-ref (car sub) 0))
                                           (cons 'Last (pdf-ref (cadr sub) 0))
                                           (cons 'Count (- (caddr sub))))
                                     '())
                                 (if dest (list (cons 'Dest dest)) '()))))
                  (hash-table-set! (builder-objects b) id (%dict entries))
                  (loop (cdr items)
                        (cdr rest)
                        id
                        (+ count 1 (if sub (caddr sub) 0))))))))
      (let ((items (reverse (builder-outline b))))
        (and (pair? items)
             (let* ((root (allocate-id! b))
                    (sub (add-items! items root)))
               (hash-table-set! (builder-objects b)
                                root
                                (pdf-dict 'Type
                                          'Outlines
                                          'First
                                          (pdf-ref (car sub) 0)
                                          'Last
                                          (pdf-ref (cadr sub) 0)
                                          'Count
                                          (caddr sub)))
               root))))

    (define (pdf-builder->bytevector b)
      "Syntax: (pdf-builder->bytevector builder)
Library: (scm pdf edit)
Description: The PDF built in builder as a bytevector. Raises an error
  when no page has been added.
Example: (pdf-builder->bytevector b)"
      (when (null? (builder-pages b))
        (error "pdf-builder->bytevector: no pages"))
      (let* ((pages (reverse (builder-pages b)))
             (pages-ids (list->vector (map out-page-id pages)))
             (first-temporary (builder-next-id b)))
        ;; page objects
        (for-each (lambda (p)
                    (let* ((contents (map
                                      (lambda (c)
                                        (if (pdf-stream? c)
                                            (add-object! b c)
                                            c))
                                      (out-page-contents p)))
                           (entries (append
                                     (list
                                      (cons 'Type 'Page)
                                      (cons 'Parent (pdf-ref 2 0))
                                      (cons
                                       'MediaBox
                                       (list->vector (out-page-media-box p))))
                                     (if
                                      (equal? (out-page-crop-box p)
                                              (out-page-media-box p))
                                      '()
                                      (list
                                       (cons
                                        'CropBox
                                        (list->vector
                                         (out-page-crop-box p)))))
                                     (if
                                      (= (out-page-rotation p) 0)
                                      '()
                                      (list
                                       (cons 'Rotate (out-page-rotation p))))
                                     (list
                                      (cons 'Resources
                                            (out-page-resources p)))
                                     (if
                                      (null? contents)
                                      '()
                                      (list
                                       (cons 'Contents
                                             (list->vector contents))))
                                     (out-page-entries p))))
                      (hash-table-set! (builder-objects b)
                                       (out-page-id p)
                                       (%dict entries))))
                  pages)
        (hash-table-set! (builder-objects b)
                         2
                         (pdf-dict 'Type
                                   'Pages
                                   'Kids
                                   (vector-map (lambda (id) (pdf-ref id 0))
                                               pages-ids)
                                   'Count
                                   (vector-length pages-ids)))
        (let* ((outlines (add-outline-objects! b pages-ids))
               (catalog (%dict (append (list (cons 'Type 'Catalog)
                                             (cons 'Pages (pdf-ref 2 0)))
                                       (if
                                        outlines
                                        (list
                                         (cons 'Outlines (pdf-ref outlines 0))
                                         (cons 'PageMode 'UseOutlines))
                                        '())
                                       (builder-catalog b))))
               (info (and (pair? (builder-info b))
                          (add-object! b
                                       (%dict
                                        (map
                                         (lambda (e)
                                           (cons (car e)
                                                 (text->pdf-string (cdr e))))
                                         (builder-info b))))))
               (_ (hash-table-set! (builder-objects b) 1 catalog))
               (size (builder-next-id b))
               (out (open-output-bytevector))
               (offsets (make-hash-table eqv?)))
          (write-utf8 "%PDF-1.7\n" out)
          (write-bytevector (bytevector 37 #xE2 #xE3 #xCF #xD3 10) out)
          (do ((id 1 (+ id 1))) ((= id size))
            (let ((x (hash-table-ref/default (builder-objects b) id #f)))
              (when x (write-object id x out offsets))))
          (let ((xref (bytevector-length (get-output-bytevector out)))
                (id (bytevector->hex (random-bytes 16))))
            (write-utf8 (string-append "xref\n0 "
                                       (number->string size)
                                       "\n0000000000 65535 f \n")
                        out)
            (do ((i 1 (+ i 1))) ((= i size))
              (let ((o (hash-table-ref/default offsets i #f)))
                (write-utf8 (if o
                                (string-append (pad10 o) " 00000 n \n")
                                "0000000000 65535 f \n")
                            out)))
            (write-utf8 (string-append "trailer\n<</Size "
                                       (number->string size)
                                       " /Root 1 0 R"
                                       (if
                                        info
                                        (string-append
                                         " /Info "
                                         (number->string
                                          (pdf-ref-number info))
                                         " 0 R")
                                        "")
                                       " /ID [<"
                                       id
                                       "> <"
                                       id
                                       ">]>>\nstartxref\n"
                                       (number->string xref)
                                       "\n%%EOF\n")
                        out))
          ;; the objects made for writing belong to this output only,
          ;; so the builder can be extended and written again
          (let ((bv (get-output-bytevector out)))
            (for-each (lambda (id)
                        (hash-table-delete! (builder-objects b) id))
                      (append (list 1 2)
                              (map out-page-id pages)
                              (list-tabulate* first-temporary (- size 1))))
            (set-builder-next-id! b first-temporary)
            bv))))

    (define (pad10 n)
      (let ((s (number->string n)))
        (string-append (make-string (max 0 (- 10 (string-length s))) #\0) s)))

    (define (pdf-builder-save b path)
      "Syntax: (pdf-builder-save builder path)
Library: (scm pdf edit)
Description: Writes the PDF built in builder to the file at path,
  replacing it.
Example: (pdf-builder-save b \"out.pdf\")"
      (let ((bv (pdf-builder->bytevector b))
            (p (open-binary-output-file path)))
        (write-bytevector bv p)
        (close-port p)))

    ;; --- page numbers -------------------------------------------------

    (define (pdf-page-numbers spec count)
      "Syntax: (pdf-page-numbers spec count)
Library: (scm pdf edit)
Description: The page numbers (from 1) that spec selects in a document
  of count pages, in the order given. spec is #t (all pages), a page
  number, a list of page numbers, or a string of comma-separated page
  numbers and ranges: \"3\", \"1-4\", \"10-\" (to the end), \"5-2\"
  (backwards); in a string, \"last\" stands for the last page. Raises
  an error for a page that does not exist.
Example:
  (pdf-page-numbers \"1-3,7,10-\" 12) => (1 2 3 7 10 11 12)
  (pdf-page-numbers \"last-1\" 3) => (3 2 1)"
      (define (check n)
        (unless (and (exact-integer? n) (<= 1 n count))
          (error "pdf: no such page" n count))
        n)
      (define (range a b)
        (if (<= a b)
            (let loop ((i b) (acc '()))
              (if (< i a) acc (loop (- i 1) (cons i acc))))
            (reverse (range b a))))
      (define (parse-num s)
        (let ((s (trim s)))
          (if (string=? s "last")
              count
              (or (string->number s) (error "pdf: bad page range" spec)))))
      (cond ((eq? spec #t) (range 1 count))
            ((exact-integer? spec) (list (check spec)))
            ((list? spec) (map check spec))
            ((string? spec)
             (apply append
                    (map (lambda (part)
                           (let ((dash (string-index part #\-)))
                             (if dash
                                 (let ((a (substring part 0 dash))
                                       (b
                                        (substring part
                                                   (+ dash 1)
                                                   (string-length part))))
                                   (range
                                    (check
                                     (if (string=? (trim a) "")
                                         1
                                         (parse-num a)))
                                    (check
                                     (if (string=? (trim b) "")
                                         count
                                         (parse-num b)))))
                                 (list (check (parse-num part))))))
                         (filter-empty (split-commas spec)))))
            (else (error "pdf: bad page selection" spec))))

    (define (string-index s c)
      (let loop ((i 0))
        (cond ((= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (trim s)
      (let loop ((a 0)
                 (b (string-length s)))
        (cond ((and (< a b) (char=? (string-ref s a) #\space))
               (loop (+ a 1) b))
              ((and (< a b) (char=? (string-ref s (- b 1)) #\space))
               (loop a (- b 1)))
              (else (substring s a b)))))

    (define (split-commas s)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((char=? (string-ref s i) #\,)
               (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
              (else (loop (+ i 1) start acc)))))

    (define (filter-empty l)
      (cond ((null? l) '())
            ((string=? (trim (car l)) "") (filter-empty (cdr l)))
            (else (cons (car l) (filter-empty (cdr l))))))

    ;; --- documents in and out -----------------------------------------

    (define (as-doc x)
      (cond ((pdf-document? x) x)
            ((string? x) (read-pdf x))
            ((bytevector? x) (read-pdf-from-bytevector x))
            (else (error
                   "pdf: expected a path, a bytevector or a pdf document"
                   x))))

    ;; Writes b to output (a path) or returns its bytes (output #f).
    (define (finish b output)
      (if output
          (begin
            (pdf-builder-save b output)
            output)
          (pdf-builder->bytevector b)))

    (define (info-of doc) (pdf-info doc))

    ;; catalog entries worth keeping when the output has one source
    (define (catalog-extras b doc)
      (let ((root (pdf-root doc))
            (src (builder-source b doc)))
        (let loop ((keys '(Lang PageLayout ViewerPreferences OCProperties)))
          (cond ((null? keys) '())
                ((pdf-dict-ref root (car keys))
                 =>
                 (lambda (v)
                   (cons (cons (car keys) (copy-value b src v))
                         (loop (cdr keys)))))
                (else (loop (cdr keys)))))))

    ;; Copies the outline of doc to b for pages that were copied:
    ;; mapping is an alist (source index . output index). Items without
    ;; a copied page are left out unless they have children that stay.
    (define (copy-outline! b doc mapping parent)
      (let walk ((items (pdf-outline doc))
                 (parent parent))
        (for-each (lambda (item)
                    (let* ((p (pdf-outline-item-page item))
                           (target (and
                                    p
                                    (let ((e (assv p mapping)))
                                      (and e (cdr e))))))
                      (when (or target (outline-has-target? item mapping))
                        (let
                            ((new (pdf-builder-add-outline!
                                   b
                                   (pdf-outline-item-title item)
                                   target
                                   parent)))
                          (walk (pdf-outline-item-children item) new)))))
                  items)))

    (define (outline-has-target? item mapping)
      (let loop ((items (pdf-outline-item-children item)))
        (and (pair? items)
             (or (let ((p (pdf-outline-item-page (car items))))
                   (and p (assv p mapping) #t))
                 (outline-has-target? (car items) mapping)
                 (loop (cdr items))))))

    ;; Adds the pages numbered numbers (from 1) of doc to b and returns
    ;; the mapping (source index . output index) of first copies.
    (define (add-pages! b doc numbers)
      (let ((pages (list->vector (pdf-pages doc))))
        (let loop ((ns numbers) (mapping '()))
          (if (null? ns)
              (reverse mapping)
              (let* ((i (- (car ns) 1))
                     (out (pdf-builder-add-page! b doc (vector-ref pages i))))
                (loop (cdr ns)
                      (if (assv i mapping)
                          mapping
                          (cons (cons i out) mapping))))))))

    ;; A builder holding the pages numbers of doc, with its info,
    ;; outline and catalog extras.
    (define (builder-with-pages doc numbers)
      (let* ((b (make-pdf-builder))
             (mapping (add-pages! b doc numbers)))
        (pdf-builder-set-info! b (info-of doc))
        (set-builder-catalog! b (catalog-extras b doc))
        (copy-outline! b doc mapping #f)
        b))

    ;; --- operations ---------------------------------------------------

    (define (pdf-merge inputs output . options)
      "Syntax: (pdf-merge inputs output [options])
Library: (scm pdf edit)
Description: Merges PDFs into one. inputs is a list whose elements are
  a path, a bytevector or a pdf document (all pages), or a pair of one
  of these and a page selection (see pdf-page-numbers). The result is
  written to the file output, or returned as a bytevector when output
  is #f. options is an alist: (bookmarks . keep) keeps the outlines of
  the inputs (the default), (bookmarks . files) adds one top-level
  bookmark per input with its outline below it, titled with its
  document title or file name, (bookmarks . none) leaves them out;
  (info . alist) sets document information as pdf-builder-set-info!
  does. The document information is taken from the first input.
Example:
  (pdf-merge '(\"a.pdf\" \"b.pdf\") \"ab.pdf\")
  (pdf-merge (list \"cover.pdf\" (cons \"report.pdf\" \"2-\")) \"out.pdf\"
             '((bookmarks . files)))"
      (let* ((opts (if (pair? options) (car options) '()))
             (mode (let ((e (assq 'bookmarks opts))) (if e (cdr e) 'keep)))
             (b (make-pdf-builder)))
        (let loop ((inputs inputs) (first? #t) (k 1))
          (unless (null? inputs)
            (let* ((in (car inputs))
                   (source (if (and (pair? in) (not (pdf-document? in)))
                               (car in)
                               in))
                   (spec (if (and (pair? in) (not (pdf-document? in)))
                             (cdr in)
                             #t))
                   (doc (as-doc source))
                   (start (pdf-builder-page-count b))
                   (mapping (add-pages!
                             b
                             doc
                             (pdf-page-numbers spec (pdf-page-count doc)))))
              (when first? (pdf-builder-set-info! b (info-of doc)))
              (case mode
                ((keep) (copy-outline! b doc mapping #f))
                ((files)
                 (let
                     ((top (pdf-builder-add-outline!
                            b
                            (input-title doc source k)
                            start)))
                   (copy-outline! b doc mapping top))))
              (loop (cdr inputs) #f (+ k 1)))))
        (let ((info (assq 'info opts)))
          (when info (pdf-builder-set-info! b (cdr info))))
        (finish b output)))

    (define (input-title doc source n)
      (let ((t (assq 'Title (pdf-info doc))))
        (cond ((and t (not (string=? (cdr t) ""))) (cdr t))
              ((string? source) (base-name source))
              (else (string-append "Document " (number->string n))))))

    (define (base-name path)
      (let loop ((i (string-length path)))
        (cond ((= i 0) path)
              ((memv (string-ref path (- i 1)) '(#\/ #\\))
               (substring path i (string-length path)))
              (else (loop (- i 1))))))

    (define (pdf-extract-pages input pages output)
      "Syntax: (pdf-extract-pages input pages output)
Library: (scm pdf edit)
Description: A PDF of the pages of input selected by pages (see
  pdf-page-numbers), in the order given; a page may come more than
  once. input is a path, a bytevector or a pdf document. The result is
  written to the file output, or returned as a bytevector when output
  is #f. Document information, the bookmarks of the selected pages and
  links between them are kept.
Example:
  (pdf-extract-pages \"report.pdf\" \"1-3,7\" \"excerpt.pdf\")
  (pdf-extract-pages \"report.pdf\" \"last-1\" \"reversed.pdf\")"
      (let ((doc (as-doc input)))
        (finish (builder-with-pages doc
                                    (pdf-page-numbers pages
                                                      (pdf-page-count doc)))
                output)))

    (define (pdf-delete-pages input pages output)
      "Syntax: (pdf-delete-pages input pages output)
Library: (scm pdf edit)
Description: input without the pages selected by pages (see
  pdf-page-numbers). Raises an error if no page would be left. input
  and output as for pdf-extract-pages.
Example: (pdf-delete-pages \"scan.pdf\" \"2,4\" \"cleaned.pdf\")"
      (let* ((doc (as-doc input))
             (n (pdf-page-count doc))
             (gone (pdf-page-numbers pages n))
             (keep (let loop ((i n) (acc '()))
                     (cond ((= i 0) acc)
                           ((memv i gone) (loop (- i 1) acc))
                           (else (loop (- i 1) (cons i acc)))))))
        (when (null? keep) (error "pdf-delete-pages: no page left" pages))
        (finish (builder-with-pages doc keep) output)))

    (define (pdf-rotate-pages input pages degrees output)
      "Syntax: (pdf-rotate-pages input pages degrees output)
Library: (scm pdf edit)
Description: input with the pages selected by pages (see
  pdf-page-numbers; #t for all) turned by degrees clockwise, a
  multiple of 90 (negative turns counterclockwise). input and output
  as for pdf-extract-pages.
Example: (pdf-rotate-pages \"scan.pdf\" \"2-3\" 90 \"fixed.pdf\")"
      (unless (and (exact-integer? degrees) (= 0 (modulo degrees 90)))
        (error "pdf-rotate-pages: degrees must be a multiple of 90" degrees))
      (let* ((doc (as-doc input))
             (n (pdf-page-count doc))
             (sel (pdf-page-numbers pages n))
             (b (builder-with-pages doc (pdf-page-numbers #t n))))
        (for-each (lambda (i) (pdf-builder-rotate-page! b (- i 1) degrees))
                  sel)
        (finish b output)))

    (define (pdf-insert-blank-pages input after output)
      "Syntax: (pdf-insert-blank-pages input after output)
Library: (scm pdf edit)
Description: input with a blank page inserted after each page number
  in the list after (0 inserts one before the first page; a number
  given twice inserts two pages). A blank page has the size of the
  page before it (of the first page when it comes first). input and
  output as for pdf-extract-pages.
Example: (pdf-insert-blank-pages \"draft.pdf\" '(0 3) \"padded.pdf\")"
      (let* ((doc (as-doc input))
             (pages (pdf-pages doc))
             (n (length pages))
             (b (make-pdf-builder)))
        (define (blanks! k page)
          (let
              ((size (display-size (pdf-page-crop-box page)
                                   (pdf-page-rotation page))))
            (for-each (lambda (a)
                        (when (= a k)
                          (pdf-builder-add-blank-page! b
                                                       (car size)
                                                       (cdr size))))
                      after)))
        (for-each (lambda (a)
                    (unless (and (exact-integer? a) (<= 0 a n))
                      (error "pdf-insert-blank-pages: no such page" a)))
                  after)
        (blanks! 0 (car pages))
        (let loop ((ps pages) (i 1) (mapping '()))
          (if (null? ps)
              (begin
                (pdf-builder-set-info! b (info-of doc))
                (set-builder-catalog! b (catalog-extras b doc))
                (copy-outline! b doc (reverse mapping) #f)
                (finish b output))
              (let ((out (pdf-builder-add-page! b doc (car ps))))
                (blanks! i (car ps))
                (loop (cdr ps) (+ i 1) (cons (cons (- i 1) out) mapping)))))))

    (define (pdf-split input spec . prefix)
      "Syntax: (pdf-split input spec [prefix])
Library: (scm pdf edit)
Description: Splits input into several PDFs. spec is a number n (parts
  of n pages each), a list of page selections (one part each, see
  pdf-page-numbers), or the symbol bookmarks (a new part at the page of
  each top-level bookmark). Returns the parts as a list of
  bytevectors; with prefix, writes them to the files prefix-1.pdf,
  prefix-2.pdf, ... instead and returns their paths. input as for
  pdf-extract-pages.
Example:
  (pdf-split \"book.pdf\" 10 \"book\") => (\"book-1.pdf\" \"book-2.pdf\")
  (pdf-split \"book.pdf\" '(\"1-3\" \"4-\"))"
      (let* ((doc (as-doc input))
             (n (pdf-page-count doc))
             (parts (cond ((and (exact-integer? spec) (> spec 0))
                           (let loop ((start 1) (acc '()))
                             (if (> start n)
                                 (reverse acc)
                                 (loop (+ start spec)
                                       (cons
                                        (pdf-page-numbers
                                         (list-tabulate*
                                          start
                                          (min n (+ start spec -1)))
                                         n)
                                        acc)))))
                          ((eq? spec 'bookmarks)
                           (let* ((starts
                                   (let loop
                                       ((items (pdf-outline doc))
                                        (acc '(0)))
                                     (if
                                      (null? items)
                                      (sort-unique acc)
                                      (loop
                                       (cdr items)
                                       (let
                                           ((p
                                             (pdf-outline-item-page
                                              (car items))))
                                         (if p (cons p acc) acc))))))
                                  (bounds (append (cdr starts) (list n))))
                             (map (lambda (s e) (list-tabulate* (+ s 1) e))
                                  starts
                                  bounds)))
                          ((list? spec)
                           (map (lambda (s) (pdf-page-numbers s n)) spec))
                          (else (error "pdf-split: bad spec" spec)))))
        (let loop ((parts parts) (k 1) (acc '()))
          (if (null? parts)
              (reverse acc)
              (let ((b (builder-with-pages doc (car parts))))
                (loop (cdr parts)
                      (+ k 1)
                      (cons (if (pair? prefix)
                                (finish
                                 b
                                 (string-append (car prefix)
                                                "-"
                                                (number->string k)
                                                ".pdf"))
                                (finish b #f))
                            acc)))))))

    (define (list-tabulate* from to)
      (let loop ((i to) (acc '()))
        (if (< i from) acc (loop (- i 1) (cons i acc)))))

    (define (sort-unique nums)
      (let loop ((l nums) (acc '()))
        (if (null? l) acc (loop (cdr l) (list-insert-sorted (car l) acc)))))

    (define (list-insert-sorted x l)
      (cond ((null? l) (list x))
            ((= x (car l)) l)
            ((< x (car l)) (cons x l))
            (else (cons (car l) (list-insert-sorted x (cdr l))))))

    ;; overlay doc: one page for all, or page i on page i
    (define (overlay-pages input overlay pages output under?)
      (let* ((doc (as-doc input))
             (over (as-doc overlay))
             (n (pdf-page-count doc))
             (opages (pdf-pages over))
             (sel (pdf-page-numbers pages n))
             (b (builder-with-pages doc (pdf-page-numbers #t n))))
        (for-each (lambda (i)
                    (let
                        ((op (if (= (length opages) 1)
                                 (car opages)
                                 (and (<= i (length opages))
                                      (list-ref opages (- i 1))))))
                      (when op
                        (pdf-builder-overlay! b
                                              (- i 1)
                                              over
                                              op
                                              (list (cons 'under under?))))))
                  sel)
        (finish b output)))

    (define (pdf-overlay input overlay pages output)
      "Syntax: (pdf-overlay input overlay pages output)
Library: (scm pdf edit)
Description: input with the pages of the PDF overlay drawn on top of
  the pages selected by pages (see pdf-page-numbers; #t for all): an
  overlay of one page goes on every selected page, else page i of the
  overlay goes on page i. Pages are matched as displayed, bottom left
  corners together. input and overlay are paths, bytevectors or pdf
  documents; output as for pdf-extract-pages.
Example: (pdf-overlay \"letter.pdf\" \"stamp.pdf\" 1 \"stamped.pdf\")"
      (overlay-pages input overlay pages output #f))

    (define (pdf-underlay input underlay pages output)
      "Syntax: (pdf-underlay input underlay pages output)
Library: (scm pdf edit)
Description: Like pdf-overlay, but the pages of underlay are drawn
  below the content of the pages of input, as a letterhead or a
  background.
Example: (pdf-underlay \"letter.pdf\" \"letterhead.pdf\" #t \"final.pdf\")"
      (overlay-pages input underlay pages output #t))

    (define (pdf-stamp-pages input proc output)
      "Syntax: (pdf-stamp-pages input proc output)
Library: (scm pdf edit)
Description: Draws on every page of input with the drawing procedures
  of (scm pdf): proc is called as (proc doc page number count) for
  each page, with doc a (scm pdf) document (for pdf-use-font), page a
  (scm pdf) page of the size of the input page as displayed (origin at
  its bottom left), number the page number from 1 and count the
  number of pages. What proc draws goes on top of the page; for page
  numbers, headers, footers and watermarks. input and output as for
  pdf-extract-pages.
Example:
  (import (scm pdf) (scm pdf edit))
  (pdf-stamp-pages \"report.pdf\"
    (lambda (doc page number count)
      (pdf-draw-text page (pdf-use-font doc 'helvetica) 9
                     (- (pdf-page-width page) 80) 20
                     (string-append \"Page \" (number->string number)
                                    \" of \" (number->string count))))
    \"numbered.pdf\")"
      (let* ((doc (as-doc input))
             (pages (pdf-pages doc))
             (n (length pages))
             (stamp (w:make-pdf)))
        (let loop ((ps pages) (i 1))
          (unless (null? ps)
            (let* ((size (display-size (pdf-page-crop-box (car ps))
                                       (pdf-page-rotation (car ps))))
                   (sp (w:pdf-add-page! stamp (car size) (cdr size))))
              (proc stamp sp i n)
              (loop (cdr ps) (+ i 1)))))
        (let* ((over (read-pdf-from-bytevector (w:pdf->bytevector stamp)))
               (b (builder-with-pages doc (pdf-page-numbers #t n))))
          (let loop ((ops (pdf-pages over))
                     (i 0))
            (unless (null? ops)
              (unless (null? (pdf-page-contents (car ops)))
                (pdf-builder-overlay! b i over (car ops)))
              (loop (cdr ops) (+ i 1))))
          (finish b output))))

    (define (pdf-n-up input n output . options)
      "Syntax: (pdf-n-up input n output [options])
Library: (scm pdf edit)
Description: Puts n pages of input on each sheet, scaled down to fit:
  n is 2 or 6 or 8 (side by side on a sheet turned to landscape), or 4,
  9 or 16 (in a square grid). The sheet has the size of the first
  page; options is an alist where (size . (width . height)) gives
  another sheet size in points (it is still turned for 2, 6 and 8)
  and (margin . points) leaves space around each page (default 0).
  Pages keep their order, row by row. input and output as for
  pdf-extract-pages.
Example: (pdf-n-up \"slides.pdf\" 4 \"handout.pdf\" '((margin . 10)))"
      (let* ((grid (case n
                     ((2) '(2 1))
                     ((4) '(2 2))
                     ((6) '(3 2))
                     ((8) '(4 2))
                     ((9) '(3 3))
                     ((16) '(4 4))
                     (else (error "pdf-n-up: n must be 2, 4, 6, 8, 9 or 16"
                                  n))))
             (cols (car grid))
             (rows (cadr grid))
             (opts (if (pair? options) (car options) '()))
             (doc (as-doc input))
             (pages (pdf-pages doc))
             (first (display-size (pdf-page-crop-box (car pages))
                                  (pdf-page-rotation (car pages))))
             (size (let ((e (assq 'size opts))) (if e (cdr e) first)))
             (size (if (and (> cols rows) (< (car size) (cdr size)))
                       (cons (cdr size) (car size))
                       size))
             (margin (let ((e (assq 'margin opts))) (if e (cdr e) 0)))
             (cw (/ (car size) cols))
             (ch (/ (cdr size) rows))
             (b (make-pdf-builder)))
        (let loop ((ps pages) (k 0) (sheet #f))
          (unless (null? ps)
            (let* ((sheet (if (= (modulo k n) 0)
                              (pdf-builder-add-blank-page! b
                                                           (car size)
                                                           (cdr size))
                              sheet))
                   (cell (modulo k n))
                   (col (modulo cell cols))
                   (row (quotient cell cols))
                   (page (car ps))
                   (ps-size (display-size (pdf-page-crop-box page)
                                          (pdf-page-rotation page)))
                   (s (min (/ (- cw (* 2 margin)) (car ps-size))
                           (/ (- ch (* 2 margin)) (cdr ps-size))))
                   (x (+ (* col cw) (/ (- cw (* s (car ps-size))) 2)))
                   (y (+ (* (- rows row 1) ch)
                         (/ (- ch (* s (cdr ps-size))) 2))))
              (pdf-builder-overlay! b sheet doc page
                                    (list (cons 'matrix (list s 0 0 s x y))))
              (loop (cdr ps) (+ k 1) sheet))))
        (pdf-builder-set-info! b (info-of doc))
        (finish b output)))))
