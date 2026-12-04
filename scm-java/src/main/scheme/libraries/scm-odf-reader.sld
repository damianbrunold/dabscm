;; (scm odf reader) — reading the text and metadata of OpenDocument
;; files: text documents (.odt, .ott), spreadsheets (.ods, .ots),
;; presentations (.odp, .otp) and drawings (.odg), packaged as a zip or as
;; one flat XML file (.fodt, .fods, .fodp, .fodg).
;;
;; Built on (scm zip) and (scm xml); content.xml is read in one streaming
;; pass. A text document gives its paragraphs and headings, a spreadsheet
;; its sheets as rows of cell texts, a presentation or drawing its pages
;; with title, paragraphs and speaker notes. The properties in meta.xml
;; (title, authors, dates, statistics) are read with read-odf-meta.
;; Formatting, pictures, charts, deleted text (tracked changes) and
;; generated indexes (a table of contents) are not read.
;; (scm odf writer) and (scm odf spreadsheet) write documents.
(define-library (scm odf reader)
  (import (scheme base)
          (scheme file)
          (scm fs)
          (scm xml)
          (scm zip))
  (export odf-document?
          odf-headings
          odf-kind
          odf-meta
          odf-mimetype
          odf-page-name
          odf-page-notes
          odf-page-paragraphs
          odf-page-title
          odf-pages
          odf-paragraphs
          odf-sheet-name
          odf-sheet-rows
          odf-sheets
          odf-text
          read-odf
          read-odf-from-bytevector
          read-odf-meta)
  (begin

    (define-record-type odf-document
      (make-odf-document kind mimetype meta paragraphs headings sheets pages)
      odf-document?
      (kind odf-document-kind)
      (mimetype odf-document-mimetype)
      (meta odf-document-meta)
      (paragraphs odf-document-paragraphs)
      (headings odf-document-headings)
      (sheets odf-document-sheets)
      (pages odf-document-pages))

    (define-record-type odf-sheet
      (make-odf-sheet name rows)
      odf-sheet?
      (name sheet-name)
      (rows sheet-rows))

    (define-record-type odf-page
      (make-odf-page name title paragraphs notes)
      odf-page?
      (name page-name)
      (title page-title)
      (paragraphs page-paragraphs)
      (notes page-notes))

    ;; a repeated row or cell that is not empty is written at most this
    ;; often; empty rows and trailing empty cells are left out
    (define max-repeat 100)
    ;; empty cells kept before a cell that is not empty
    (define max-gap 1000)

    ;; --- helpers ------------------------------------------------------

    (define (ws? c) (memv c '(#\space #\tab #\newline #\return)))

    (define (trim s)
      (let* ((n (string-length s))
             (a (let loop ((i 0))
                  (if (and (< i n) (ws? (string-ref s i))) (loop (+ i 1)) i)))
             (b (let loop ((i n))
                  (if (and (> i a) (ws? (string-ref s (- i 1))))
                      (loop (- i 1))
                      i))))
        (substring s a b)))

    ;; leading and trailing spaces off (tabs and line breaks stay)
    (define (trim-spaces s)
      (let* ((n (string-length s))
             (a (let loop ((i 0))
                  (if (and (< i n) (char=? (string-ref s i) #\space))
                      (loop (+ i 1))
                      i)))
             (b (let loop ((i n))
                  (if (and (> i a) (char=? (string-ref s (- i 1)) #\space))
                      (loop (- i 1))
                      i))))
        (substring s a b)))

    ;; white space in paragraph text counts as one space (ODF 1.2, 6.1.2)
    (define (write-collapsed s out)
      (let loop ((i 0) (space? #f))
        (when (< i (string-length s))
          (let ((c (string-ref s i)))
            (cond ((ws? c)
                   (unless space? (write-char #\space out))
                   (loop (+ i 1) #t))
                  (else (write-char c out) (loop (+ i 1) #f)))))))

    (define (join strings sep)
      (let ((out (open-output-string)))
        (let loop ((l strings) (first? #t))
          (unless (null? l)
            (unless first? (write-string sep out))
            (write-string (car l) out)
            (loop (cdr l) #f)))
        (get-output-string out)))

    (define (local name)
      (let loop ((i 0))
        (cond ((= i (string-length name)) name)
              ((char=? (string-ref name i) #\:)
               (substring name (+ i 1) (string-length name)))
              (else (loop (+ i 1))))))

    (define (attr-number r name default)
      (let ((v (xml-attribute r name)))
        (or (and v
                 (let ((n (string->number v)))
                   (and n (exact-integer? n) (> n 0) n)))
            default)))

    (define (repeat x n)
      (let loop ((n n) (acc '()))
        (if (<= n 0) acc (loop (- n 1) (cons x acc)))))

    (define (bytes-start-with-pk? bv)
      (and (>= (bytevector-length bv) 2)
           (= (bytevector-u8-ref bv 0) #x50)
           (= (bytevector-u8-ref bv 1) #x4B)))

    (define (file-head path n)
      (let* ((p (open-binary-input-file path))
             (bv (read-bytevector n p)))
        (close-port p)
        (if (eof-object? bv) (bytevector) bv)))

    (define (kind-of-mimetype m)
      (cond ((not m) 'other)
            ((string-prefix? "application/vnd.oasis.opendocument.text" m)
             'text)
            ((string-prefix? "application/vnd.oasis.opendocument.spreadsheet"
                             m)
             'spreadsheet)
            ((string-prefix? "application/vnd.oasis.opendocument.presentation"
                             m)
             'presentation)
            ((string-prefix? "application/vnd.oasis.opendocument.graphics" m)
             'drawing)
            (else 'other)))

    (define (string-prefix? prefix s)
      (and (>= (string-length s) (string-length prefix))
           (string=? (substring s 0 (string-length prefix)) prefix)))

    ;; --- meta ---------------------------------------------------------

    ;; qualified name -> key
    (define meta-keys
      '(("dc:title" . title)
        ("dc:subject" . subject)
        ("dc:description" . description)
        ("meta:initial-creator" . creator)
        ("dc:creator" . last-modified-by)
        ("meta:creation-date" . created)
        ("dc:date" . modified)
        ("meta:print-date" . last-printed)
        ("dc:language" . language)
        ("meta:generator" . generator)
        ("meta:editing-cycles" . editing-cycles)
        ("meta:editing-duration" . editing-duration)))

    ;; meta:document-statistic attribute -> key
    (define statistic-keys
      '(("meta:page-count" . pages)
        ("meta:word-count" . words)
        ("meta:character-count" . characters)
        ("meta:paragraph-count" . paragraph-count)
        ("meta:table-count" . tables)
        ("meta:image-count" . images)
        ("meta:object-count" . objects)
        ("meta:cell-count" . cells)))

    ;; The properties in the office:meta element of the XML in bv.
    (define (read-meta-xml bv)
      (let ((r (open-xml-bytevector bv)))
        (let loop ((in-meta? #f) (acc '()) (keywords '()))
          (if (not (xml-read r))
              (begin
                (close-xml r)
                (finish-meta acc keywords))
              (case (xml-node-type r)
                ((element)
                 (let ((name (xml-name r)))
                   (cond ((string=? (local name) "meta")
                          (if (string-prefix? "office" name)
                              (loop #t acc keywords)
                              (loop in-meta? acc keywords)))
                         ((not in-meta?) (loop in-meta? acc keywords))
                         ((string=? name "meta:keyword")
                          (let
                              ((v (trim (guard (e (else "")) (xml-value r)))))
                            (loop in-meta? acc
                                  (if (string=? v "")
                                      keywords
                                      (cons v keywords)))))
                         ((string=? name "meta:document-statistic")
                          (loop in-meta?
                                (let add ((l statistic-keys) (acc acc))
                                  (if (null? l)
                                      acc
                                      (add
                                       (cdr l)
                                       (let ((v (xml-attribute r (caar l))))
                                         (if
                                          (and v (string->number v))
                                          (cons
                                           (cons (cdar l) (string->number v))
                                           acc)
                                          acc)))))
                                keywords))
                         ((assoc name meta-keys)
                          =>
                          (lambda (k)
                            (let
                                ((v (trim
                                     (guard (e (else "")) (xml-value r)))))
                              (loop in-meta?
                                    (if
                                     (or (string=? v "") (assq (cdr k) acc))
                                     acc
                                     (cons
                                      (cons
                                       (cdr k)
                                       (if (eq? (cdr k) 'editing-cycles)
                                           (or (string->number v) v)
                                           v))
                                      acc))
                                    keywords))))
                         (else (loop in-meta? acc keywords)))))
                ((end-element)
                 (let ((name (xml-name r)))
                   (if (and in-meta?
                            (string-prefix? "office" name)
                            (string=? (local name) "meta"))
                       (loop #f acc keywords)
                       (loop in-meta? acc keywords))))
                (else (loop in-meta? acc keywords)))))))

    (define (finish-meta acc keywords)
      (let ((acc (reverse acc)))
        (if (null? keywords)
            acc
            (append acc
                    (list (cons 'keywords (join (reverse keywords) ", ")))))))

    ;; --- content ------------------------------------------------------

    ;; elements whose whole content is left out
    (define skipped-elements
      '("text:tracked-changes" "text:table-of-content"
        "text:alphabetical-index" "text:illustration-index" "text:table-index"
        "text:object-index" "text:user-index" "text:bibliography"
        "office:forms" "presentation:settings"))

    ;; elements whose text is not part of the paragraph around them
    (define opaque-elements
      '("dc:creator" "dc:date" "meta:date-string" "svg:title" "svg:desc"
        "text:note-citation"))

    (define body-kinds
      '(("office:text" . text)
        ("office:spreadsheet" . spreadsheet)
        ("office:presentation" . presentation)
        ("office:drawing" . drawing)))

    ;; Reads the office:body of the XML in bv. Returns
    ;; (kind ((level . text) ...) sheets pages), kind #f when the body has
    ;; none of the known kinds; level is #f for a paragraph.
    (define (read-content-xml bv)
      (let ((r (open-xml-bytevector bv))
            (kind #f)
            (in-body? #f)
            (skip 0) ; depth inside a skipped element, 0 if none
            (targets '()) ; per open element: the paragraph port or #f
            (paras '()) ; ((level . text) ...) of the document, reversed
            ;; spreadsheet
            (sheets '())
            (sheet-name #f)
            (rows '())
            (table-depth 0)
            (row #f) ; cell texts, reversed
            (row-repeat 1)
            (gap 0) ; empty cells not yet written
            (cell #f) ; paragraphs of the open cell, reversed
            (cell-repeat 1)
            ;; presentation
            (pages '())
            (page #f) ; the open page's name
            (page-title #f)
            (page-paras '())
            (page-notes "")
            (notes #f) ; paragraphs of the open notes, reversed
            (frames '())) ; presentation:class of each open frame
        (define para-levels '()) ; per open paragraph: heading level or #f
        (define (open-para! level)
          (let ((out (open-output-string)))
            (set! targets (cons out targets))
            (set! para-levels (cons level para-levels))))
        (define (close-para!)
          (let ((text (trim-spaces (get-output-string (car targets))))
                (level (car para-levels)))
            (set! para-levels (cdr para-levels))
            (unless (string=? (trim text) "")
              (cond (cell (set! cell (cons text cell)))
                    (notes (set! notes (cons text notes)))
                    (page (when (and (not page-title) (member "title" frames))
                            (set! page-title text))
                          (set! page-paras (cons text page-paras)))
                    (else (set! paras (cons (cons level text) paras)))))))
        (define (current) (and (pair? targets) (car targets)))
        (define (push! t) (set! targets (cons t targets)))
        (define (pop!) (set! targets (cdr targets)))
        (define (write-to-para! s)
          (let ((out (current))) (when out (write-string s out))))
        (define (cell-end!)
          (let ((text (join (reverse cell) "\n"))
                (n cell-repeat))
            (set! cell #f)
            (when row
              (if (string=? text "")
                  (set! gap (+ gap n))
                  (begin
                    (set! row
                          (append (repeat text (min n max-repeat))
                                  (repeat "" (min gap max-gap))
                                  row))
                    (set! gap 0))))))
        (define (row-end!)
          (when (and row (pair? row))
            (let ((cells (reverse row)))
              (set! rows
                    (append (repeat cells (min row-repeat max-repeat))
                            rows))))
          (set! row #f))
        (let loop ()
          (when (xml-read r)
            (case (xml-node-type r)
              ((element)
               (let ((name (xml-name r)))
                 (cond ((> skip 0) (set! skip (+ skip 1)))
                       ((not in-body?)
                        (when (string=? name "office:body")
                          (set! in-body? #t)))
                       ((member name skipped-elements) (set! skip 1))
                       (else (cond ((and (not kind) (assoc name body-kinds))
                                    =>
                                    (lambda (k) (set! kind (cdr k)))))
                             (cond ((or (string=? name "text:p")
                                        (string=? name "text:h"))
                                    (open-para!
                                     (and
                                      (string=? name "text:h")
                                      (attr-number r "text:outline-level"
                                                   1))))
                                   ((member name opaque-elements) (push! #f))
                                   ((string=? name "text:s")
                                    (write-to-para!
                                     (make-string
                                      (min (attr-number r "text:c" 1) 1000)
                                      #\space))
                                    (push! (current)))
                                   ((string=? name "text:tab")
                                    (write-to-para! "\t")
                                    (push! (current)))
                                   ((string=? name "text:line-break")
                                    (write-to-para! "\n")
                                    (push! (current)))
                                   ((and (eq? kind 'spreadsheet)
                                         (string=? name "table:table"))
                                    (set! table-depth (+ table-depth 1))
                                    (when (= table-depth 1)
                                      (set!
                                       sheet-name
                                       (or (xml-attribute r "table:name") ""))
                                      (set! rows '()))
                                    (push! (current)))
                                   ((and (eq? kind 'spreadsheet)
                                         (= table-depth 1)
                                         (string=? name "table:table-row"))
                                    (set! row '())
                                    (set! gap 0)
                                    (set!
                                     row-repeat
                                     (attr-number r
                                                  "table:number-rows-repeated"
                                                  1))
                                    (push! (current)))
                                   ((and
                                     (eq? kind 'spreadsheet)
                                     (= table-depth 1)
                                     row
                                     (not cell)
                                     (or
                                      (string=? name "table:table-cell")
                                      (string=? name
                                                "table:covered-table-cell")))
                                    (set! cell '())
                                    (set!
                                     cell-repeat
                                     (attr-number r
                                                  "table:number-columns-repeated"
                                                  1))
                                    (push! (current)))
                                   ((and (memq kind '(presentation drawing))
                                         (not page)
                                         (string=? name "draw:page"))
                                    (set!
                                     page
                                     (or (xml-attribute r "draw:name") ""))
                                    (set! page-title #f)
                                    (set! page-paras '())
                                    (set! page-notes "")
                                    (push! (current)))
                                   ((and page
                                         (string=? name "presentation:notes"))
                                    (set! notes '())
                                    (push! (current)))
                                   ((and page (string=? name "draw:frame"))
                                    (set!
                                     frames
                                     (cons
                                      (or
                                       (xml-attribute r "presentation:class")
                                       "")
                                      frames))
                                    (push! (current)))
                                   (else (push! (current))))))))
              ((end-element)
               (let ((name (xml-name r)))
                 (cond ((> skip 0) (set! skip (- skip 1)))
                       ((not in-body?) #f)
                       ((string=? name "office:body") (set! in-body? #f))
                       (else (cond ((or (string=? name "text:p")
                                        (string=? name "text:h"))
                                    (close-para!))
                                   ((and (eq? kind 'spreadsheet)
                                         (string=? name "table:table"))
                                    (when (= table-depth 1)
                                      (row-end!)
                                      (set!
                                       sheets
                                       (cons
                                        (make-odf-sheet sheet-name
                                                        (reverse rows))
                                        sheets))
                                      (set! rows '()))
                                    (set! table-depth (- table-depth 1)))
                                   ((and row
                                         (= table-depth 1)
                                         (string=? name "table:table-row"))
                                    (row-end!))
                                   ((and
                                     cell
                                     (= table-depth 1)
                                     (or
                                      (string=? name "table:table-cell")
                                      (string=? name
                                                "table:covered-table-cell")))
                                    (cell-end!))
                                   ((and page (string=? name "draw:page"))
                                    (set!
                                     pages
                                     (cons
                                      (make-odf-page page page-title
                                                     (reverse page-paras)
                                                     page-notes)
                                      pages))
                                    (set! page #f))
                                   ((and notes
                                         (string=? name "presentation:notes"))
                                    (set! page-notes
                                          (join (reverse notes) "\n"))
                                    (set! notes #f))
                                   ((and page
                                         (string=? name "draw:frame")
                                         (pair? frames))
                                    (set! frames (cdr frames))))
                             (pop!)))))
              ((text)
               (when (and in-body? (= skip 0))
                 (let ((out (current)))
                   (when out (write-collapsed (xml-value r) out)))))
              (else #f))
            (loop)))
        (close-xml r)
        (list kind (reverse paras) (reverse sheets) (reverse pages))))

    ;; --- reading ------------------------------------------------------

    (define (make-document mimetype meta content)
      (let* ((paras (cadr content))
             (kind (or (car content) (kind-of-mimetype mimetype))))
        (make-odf-document kind mimetype meta
                           (map cdr paras)
                           (let loop ((l paras) (acc '()))
                             (cond ((null? l) (reverse acc))
                                   ((caar l)
                                    (loop (cdr l) (cons (car l) acc)))
                                   (else (loop (cdr l) acc))))
                           (list-ref content 2)
                           (list-ref content 3))))

    (define (entry zip names name)
      (and (member name names) (zip-read-entry-bytevector zip name)))

    (define (check-not-encrypted zip names path)
      (let ((m (entry zip names "META-INF/manifest.xml")))
        (when m
          (let ((r (open-xml-bytevector m)))
            (let loop ()
              (when (xml-read r)
                (if (and (eq? (xml-node-type r) 'element)
                         (string=? (local (xml-name r)) "encryption-data"))
                    (begin
                      (close-xml r)
                      (error "read-odf: the document is password-protected"
                             path))
                    (loop))))
            (close-xml r)))))

    (define (zip-mimetype zip names)
      (let ((m (entry zip names "mimetype")))
        (and m
             (let ((s (trim (utf8->string m))))
               (and (not (string=? s "")) s)))))

    ;; office:mimetype of a flat document
    (define (flat-mimetype bv)
      (let ((r (open-xml-bytevector bv)))
        (let loop ()
          (if (xml-read r)
              (if (eq? (xml-node-type r) 'element)
                  (let ((m (xml-attribute r "office:mimetype")))
                    (close-xml r)
                    m)
                  (loop))
              (begin
                (close-xml r)
                #f)))))

    (define (read-flat bv)
      (make-document (flat-mimetype bv)
                     (read-meta-xml bv)
                     (read-content-xml bv)))

    (define (read-odf path)
      "Syntax: (read-odf path)
Library: (scm odf reader)
Description: Reads the OpenDocument file at path (a text document,
  spreadsheet, presentation or drawing, zipped or as flat XML) and
  returns an odf document; read it with odf-kind, odf-mimetype,
  odf-meta, odf-paragraphs, odf-headings, odf-sheets, odf-pages and
  odf-text. Raises an error for a password-protected document.
Example:
  (odf-kind (read-odf \"Bericht.odt\")) => text
  (odf-headings (read-odf \"Bericht.odt\")) => ((1 . \"Einleitung\"))"
      (if (bytes-start-with-pk? (file-head path 4))
          (call-with-input-zip path
            (lambda (zip)
              (let ((names (zip-entry-names zip)))
                (check-not-encrypted zip names path)
                (let ((content (entry zip names "content.xml")))
                  (make-document (zip-mimetype zip names)
                                 (let ((m (entry zip names "meta.xml")))
                                   (if m (read-meta-xml m) '()))
                                 (if content
                                     (read-content-xml content)
                                     (list #f '() '() '())))))))
          (read-flat (read-all-bytes path))))

    (define (read-all-bytes path)
      (let ((p (open-binary-input-file path)))
        (let loop ((chunks '()))
          (let ((bv (read-bytevector 65536 p)))
            (if (eof-object? bv)
                (begin
                  (close-port p)
                  (apply bytevector-append (reverse chunks)))
                (loop (cons bv chunks)))))))

    (define (read-odf-from-bytevector bv)
      "Syntax: (read-odf-from-bytevector bv)
Library: (scm odf reader)
Description: Like read-odf, for the bytes of an OpenDocument file in
  the bytevector bv (a zipped one through a temporary file).
Example:
  (odf-text (read-odf-from-bytevector bytes))"
      (if (bytes-start-with-pk? bv)
          (let ((path (mktemp '(prefix . "scm-odf-read"))))
            (dynamic-wind
              (lambda () #f)
              (lambda ()
                (let ((p (open-binary-output-file path)))
                  (write-bytevector bv p)
                  (close-port p))
                (read-odf path))
              (lambda () (delete-file path))))
          (read-flat bv)))

    (define (read-odf-meta path)
      "Syntax: (read-odf-meta path)
Library: (scm odf reader)
Description: Reads only the document properties of the OpenDocument
  file at path and returns them as an alist; only properties the file
  has are included. Keys: title, subject, description, keywords (joined
  by \", \"), creator (the initial author), last-modified-by, created,
  modified, last-printed (ISO 8601 strings as stored), language,
  generator, editing-cycles, editing-duration, and the statistics pages,
  words, characters, paragraph-count, tables, images, objects, cells
  (numbers).
Example:
  (read-odf-meta \"Bericht.odt\")
  => ((title . \"Jahresbericht\") (creator . \"Anna Muster\")
      (created . \"2026-11-30T08:00:00\") (pages . 3))"
      (if (bytes-start-with-pk? (file-head path 4))
          (call-with-input-zip path
            (lambda (zip)
              (let* ((names (zip-entry-names zip))
                     (m (entry zip names "meta.xml")))
                (if m (read-meta-xml m) '()))))
          (odf-meta (read-odf path))))

    (define (odf-kind doc)
      "Syntax: (odf-kind document)
Library: (scm odf reader)
Description: Returns what the document is: text, spreadsheet,
  presentation, drawing or other.
Example:
  (odf-kind (read-odf \"Zahlen.ods\")) => spreadsheet"
      (odf-document-kind doc))

    (define (odf-mimetype doc)
      "Syntax: (odf-mimetype document)
Library: (scm odf reader)
Description: Returns the media type the document declares, or #f.
Example:
  (odf-mimetype d) => \"application/vnd.oasis.opendocument.text\""
      (odf-document-mimetype doc))

    (define (odf-meta doc)
      "Syntax: (odf-meta document)
Library: (scm odf reader)
Description: Returns the document properties as an alist (see
  read-odf-meta for the keys).
Example:
  (assq 'title (odf-meta d)) => (title . \"Jahresbericht\")"
      (odf-document-meta doc))

    (define (odf-paragraphs doc)
      "Syntax: (odf-paragraphs document)
Library: (scm odf reader)
Description: Returns the text of the document's paragraphs and headings
  in order, empty ones left out; table cells of a text document give
  paragraphs too. For a spreadsheet or presentation only the text
  outside sheets and pages. Line breaks within a paragraph are newlines,
  tabs are tab characters.
Example:
  (odf-paragraphs d) => (\"Einleitung\" \"Im Jahr 2026 ...\")"
      (odf-document-paragraphs doc))

    (define (odf-headings doc)
      "Syntax: (odf-headings document)
Library: (scm odf reader)
Description: Returns the headings of a text document in order as
  (level . text) pairs.
Example:
  (odf-headings d) => ((1 . \"Einleitung\") (2 . \"Ziele\"))"
      (odf-document-headings doc))

    (define (odf-sheets doc)
      "Syntax: (odf-sheets document)
Library: (scm odf reader)
Description: Returns the sheets of a spreadsheet in order ('() for
  other documents). odf-sheet-name gives a sheet's name, odf-sheet-rows
  its rows: each a list of cell texts as displayed (a cell's paragraphs
  joined by newlines). Empty rows and trailing empty cells are left out;
  a repeated row or cell that is not empty is given at most 100 times.
Example:
  (map odf-sheet-name (odf-sheets d)) => (\"2025\" \"2026\")"
      (odf-document-sheets doc))

    (define (odf-sheet-name sheet)
      "Syntax: (odf-sheet-name sheet)
Library: (scm odf reader)
Description: Returns the name of a sheet from odf-sheets.
Example:
  (odf-sheet-name s) => \"Tabelle1\""
      (sheet-name sheet))

    (define (odf-sheet-rows sheet)
      "Syntax: (odf-sheet-rows sheet)
Library: (scm odf reader)
Description: Returns the rows of a sheet from odf-sheets, each a list of
  cell texts.
Example:
  (odf-sheet-rows s) => ((\"Jahr\" \"Besuche\") (\"2025\" \"12400\"))"
      (sheet-rows sheet))

    (define (odf-pages doc)
      "Syntax: (odf-pages document)
Library: (scm odf reader)
Description: Returns the pages (slides) of a presentation or drawing in
  order ('() for other documents). Read them with odf-page-name,
  odf-page-title, odf-page-paragraphs and odf-page-notes.
Example:
  (length (odf-pages (read-odf \"Vortrag.odp\"))) => 12"
      (odf-document-pages doc))

    (define (odf-page-name page)
      "Syntax: (odf-page-name page)
Library: (scm odf reader)
Description: Returns the name of a page from odf-pages (\"page1\" if
  the author gave none).
Example:
  (odf-page-name p) => \"page1\""
      (page-name page))

    (define (odf-page-title page)
      "Syntax: (odf-page-title page)
Library: (scm odf reader)
Description: Returns the text of the page's title placeholder, or #f.
Example:
  (odf-page-title p) => \"Agenda\""
      (page-title page))

    (define (odf-page-paragraphs page)
      "Syntax: (odf-page-paragraphs page)
Library: (scm odf reader)
Description: Returns the paragraphs of all shapes and tables on the
  page, the title included, in document order.
Example:
  (odf-page-paragraphs p) => (\"Agenda\" \"Rückblick\" \"Ausblick\")"
      (page-paragraphs page))

    (define (odf-page-notes page)
      "Syntax: (odf-page-notes page)
Library: (scm odf reader)
Description: Returns the speaker notes of the page, \"\" if none.
Example:
  (odf-page-notes p) => \"Zahlen aus dem Bericht\""
      (page-notes page))

    (define (odf-text doc)
      "Syntax: (odf-text document)
Library: (scm odf reader)
Description: Returns all text of the document, for indexing: the
  paragraphs of a text document one per line; for each sheet its name
  and its rows, cells separated by tabs; for each page its paragraphs
  and notes, pages separated by an empty line.
Example:
  (odf-text (read-odf \"Zahlen.ods\")) => \"2025\\nJahr\\tBesuche\\n...\""
      (let
          ((parts (append (map (lambda (s)
                                 (join (cons
                                        (sheet-name s)
                                        (map (lambda (row) (join row "\t"))
                                             (sheet-rows s)))
                                       "\n"))
                               (odf-document-sheets doc))
                          (map (lambda (p)
                                 (join (append
                                        (page-paragraphs p)
                                        (if (string=? (page-notes p) "")
                                            '()
                                            (list (page-notes p))))
                                       "\n"))
                               (odf-document-pages doc))
                          (let ((paras (odf-document-paragraphs doc)))
                            (if (null? paras)
                                '()
                                (list (join paras "\n")))))))
        (join parts "\n\n")))))
