;; (scm ooxml presentation-reader) — reading the text of PowerPoint
;; (.pptx, PresentationML) files: the slides in their order, with their
;; title, their text paragraph by paragraph and the speaker notes.
;;
;; Built on (scm zip) and (scm xml). The slide order comes from the
;; presentation's slide list and its relationships. Text is read from
;; every shape, table and group on a slide (a:p paragraphs of a:t runs);
;; pictures, charts, SmartArt data and formatting are not read.
(define-library (scm ooxml presentation-reader)
  (import (scheme base)
          (scheme file)
          (scm fs)
          (scm xml)
          (scm zip))
  (export presentation-slides
          presentation-text
          read-presentation
          read-presentation-from-bytevector
          slide-notes
          slide-number
          slide-paragraphs
          slide-text
          slide-title)
  (begin

    (define-record-type presentation
      (make-presentation slides)
      presentation?
      (slides presentation-slides-list))

    (define-record-type slide
      (make-slide number title paragraphs notes)
      slide?
      (number slide-number)
      (title slide-title)
      (paragraphs slide-paragraphs)
      (notes slide-notes))

    ;; --- parts and relationships --------------------------------------

    (define (entry zip names name)
      (and (member name names) (zip-read-entry-bytevector zip name)))

    (define (dir-of part)
      (let loop ((i (- (string-length part) 1)))
        (cond ((< i 0) "")
              ((char=? (string-ref part i) #\/) (substring part 0 i))
              (else (loop (- i 1))))))

    (define (file-of part)
      (let ((d (dir-of part)))
        (if (string=? d "")
            part
            (substring part (+ (string-length d) 1) (string-length part)))))

    ;; target relative to the folder of part, "../" resolved
    (define (resolve part target)
      (if (and (> (string-length target) 0)
               (char=? (string-ref target 0) #\/))
          (substring target 1 (string-length target))
          (let loop ((dir (dir-of part))
                     (t target))
            (cond ((and (>= (string-length t) 3)
                        (string=? (substring t 0 3) "../"))
                   (loop (dir-of dir) (substring t 3 (string-length t))))
                  ((and (>= (string-length t) 2)
                        (string=? (substring t 0 2) "./"))
                   (loop dir (substring t 2 (string-length t))))
                  ((string=? dir "") t)
                  (else (string-append dir "/" t))))))

    (define (rels-part part)
      (string-append (let ((d (dir-of part)))
                       (if (string=? d "") "" (string-append d "/")))
                     "_rels/"
                     (file-of part)
                     ".rels"))

    ;; ((id type . target-part) ...)
    (define (read-rels zip names part)
      (let ((bv (entry zip names (rels-part part))))
        (if (not bv)
            '()
            (let ((r (open-xml-bytevector bv)))
              (let loop ((acc '()))
                (if (not (xml-read r))
                    (begin
                      (close-xml r)
                      (reverse acc))
                    (loop (if (and (eq? (xml-node-type r) 'element)
                                   (string=? (local (xml-name r))
                                             "Relationship")
                                   (not
                                    (equal? (xml-attribute r "TargetMode")
                                            "External")))
                              (cons (cons
                                     (xml-attribute r "Id")
                                     (cons
                                      (xml-attribute r "Type")
                                      (resolve
                                       part
                                       (or (xml-attribute r "Target") ""))))
                                    acc)
                              acc))))))))

    (define (local name)
      (let loop ((i 0))
        (cond ((= i (string-length name)) name)
              ((char=? (string-ref name i) #\:)
               (substring name (+ i 1) (string-length name)))
              (else (loop (+ i 1))))))

    (define (ends-with? s suffix)
      (and (>= (string-length s) (string-length suffix))
           (string=? (substring s
                                (- (string-length s) (string-length suffix))
                                (string-length s))
                     suffix)))

    ;; --- text of a slide or notes part --------------------------------

    ;; Returns (title paragraphs): the paragraphs of all shapes, the
    ;; title from a title placeholder. Shapes whose placeholder type is
    ;; in skip-types are left out.
    (define (read-text bv skip-types)
      (let ((r (open-xml-bytevector bv))
            (paras '())
            (title #f))
        ;; per shape: its placeholder type
        (let loop ((shape-depth #f) (ph #f) (para #f) (depth 0))
          (if (not (xml-read r))
              (begin
                (close-xml r)
                (list title (reverse paras)))
              (let ((type (xml-node-type r)))
                (cond ((eq? type 'element)
                       (let ((name (local (xml-name r))))
                         (cond ((string=? name "sp")
                                (loop depth #f para (+ depth 1)))
                               ((string=? name "ph")
                                (let ((d (+ depth 1)))
                                  (loop shape-depth
                                        (or (xml-attribute r "type") "body")
                                        para
                                        d)))
                               ((string=? name "p")
                                (loop shape-depth ph
                                      (open-output-string)
                                      (+ depth 1)))
                               ((and (string=? name "t") para)
                                (write-string (xml-value r) para)
                                ;; xml-value leaves the reader on the end tag
                                (loop shape-depth ph para depth))
                               ((and (string=? name "br") para)
                                (write-char #\newline para)
                                (loop shape-depth ph para (+ depth 1)))
                               ((string=? name "tab")
                                (when para (write-char #\tab para))
                                (loop shape-depth ph para (+ depth 1)))
                               (else (loop shape-depth ph para
                                           (+ depth 1))))))
                      ((eq? type 'end-element)
                       (let ((name (local (xml-name r))))
                         (cond ((and (string=? name "p") para)
                                (let ((text (get-output-string para)))
                                  (unless
                                      (or (string=? text "")
                                          (member ph skip-types))
                                    (set! paras (cons text paras))
                                    (when
                                        (and
                                         (not title)
                                         (member ph '("title" "ctrTitle")))
                                      (set! title text)))
                                  (loop shape-depth ph #f (- depth 1))))
                               ((and (string=? name "sp") shape-depth)
                                (loop #f #f para (- depth 1)))
                               (else (loop shape-depth ph para
                                           (- depth 1))))))
                      (else (loop shape-depth ph para depth))))))))

    ;; --- reading ------------------------------------------------------

    (define (read-from-zip zip)
      (let* ((names (zip-entry-names zip))
             (pres "ppt/presentation.xml")
             (rels (read-rels zip names pres))
             ;; slide ids in order: the r:id of each p:sldId
             (order (let ((bv (entry zip names pres)))
                      (if (not bv)
                          '()
                          (let ((r (open-xml-bytevector bv)))
                            (let loop ((acc '()))
                              (if (not (xml-read r))
                                  (begin
                                    (close-xml r)
                                    (reverse acc))
                                  (loop
                                   (if (and
                                        (eq? (xml-node-type r) 'element)
                                        (string=? (local (xml-name r))
                                                  "sldId"))
                                       (cons
                                        (or (xml-attribute r "r:id")
                                            (xml-attribute r "id"))
                                        acc)
                                       acc))))))))
             (slide-parts (let ((listed
                                 (let loop ((l order) (acc '()))
                                   (cond
                                    ((null? l) (reverse acc))
                                    ((assoc (car l) rels)
                                     =>
                                     (lambda (p)
                                       (loop (cdr l) (cons (cddr p) acc))))
                                    (else (loop (cdr l) acc))))))
                            (if (pair? listed)
                                listed
                                ;; no slide list: the slide parts by number
                                (sort-by-number
                                 (let loop ((l names) (acc '()))
                                   (cond
                                    ((null? l) acc)
                                    ((and
                                      (string-prefix? "ppt/slides/slide"
                                                      (car l))
                                      (ends-with? (car l) ".xml"))
                                     (loop (cdr l) (cons (car l) acc)))
                                    (else (loop (cdr l) acc)))))))))
        (make-presentation (let loop ((parts slide-parts) (n 1) (acc '()))
                             (if (null? parts)
                                 (reverse acc)
                                 (let* ((part (car parts))
                                        (bv (entry zip names part)))
                                   (if (not bv)
                                       (loop (cdr parts) (+ n 1) acc)
                                       (let*
                                           ((tp (read-text bv '()))
                                            (notes-part
                                             (let find
                                                 ((l
                                                   (read-rels zip names
                                                              part)))
                                               (cond
                                                ((null? l) #f)
                                                ((ends-with? (cadar l)
                                                             "/notesSlide")
                                                 (cddar l))
                                                (else (find (cdr l))))))
                                            (notes
                                             (let
                                                 ((nb
                                                   (and
                                                    notes-part
                                                    (entry zip names
                                                           notes-part))))
                                               (if
                                                nb
                                                (join
                                                 (cadr
                                                  (read-text
                                                   nb
                                                   '("sldNum" "sldImg" "hdr"
                                                     "ftr" "dt")))
                                                 "\n")
                                                ""))))
                                         (loop
                                          (cdr parts)
                                          (+ n 1)
                                          (cons
                                           (make-slide n
                                                       (car tp)
                                                       (cadr tp)
                                                       notes)
                                           acc))))))))))

    (define (string-prefix? prefix s)
      (and (>= (string-length s) (string-length prefix))
           (string=? (substring s 0 (string-length prefix)) prefix)))

    (define (part-number part)
      (let loop ((i (- (string-length part) 5))
                 (acc 0)
                 (mult 1))
        (if (and (>= i 0) (char-numeric? (string-ref part i)))
            (loop (- i 1)
                  (+ acc (* mult (- (char->integer (string-ref part i)) 48)))
                  (* mult 10))
            acc)))

    (define (char-numeric? c) (and (char>=? c #\0) (char<=? c #\9)))

    (define (sort-by-number parts)
      (let insert-all ((l parts) (sorted '()))
        (if (null? l)
            sorted
            (insert-all (cdr l)
                        (let ins ((s sorted))
                          (cond ((null? s) (list (car l)))
                                ((< (part-number (car l))
                                    (part-number (car s)))
                                 (cons (car l) s))
                                (else (cons (car s) (ins (cdr s))))))))))

    (define (join strings sep)
      (let ((out (open-output-string)))
        (let loop ((l strings) (first? #t))
          (unless (null? l)
            (unless first? (write-string sep out))
            (write-string (car l) out)
            (loop (cdr l) #f)))
        (get-output-string out)))

    (define (read-presentation path)
      "Syntax: (read-presentation path)
Library: (scm ooxml presentation-reader)
Description: Reads the text of the PowerPoint (.pptx) file at path and
  returns a presentation object; presentation-slides gives its slides
  in order. Pictures, charts and formatting are not read.
Example:
  (map slide-title (presentation-slides (read-presentation \"talk.pptx\")))
  => (\"Agenda\" \"Results\")"
      (call-with-input-zip path read-from-zip))

    (define (read-presentation-from-bytevector bv)
      "Syntax: (read-presentation-from-bytevector bv)
Library: (scm ooxml presentation-reader)
Description: Like read-presentation, but reads the bytes of a .pptx file
  from the bytevector bv (through a temporary file).
Example:
  (read-presentation-from-bytevector (zip-bytes))"
      (let ((path (mktemp '(prefix . "scm-pptx-read"))))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (let ((p (open-binary-output-file path)))
              (write-bytevector bv p)
              (close-port p))
            (read-presentation path))
          (lambda () (delete-file path)))))

    (define (presentation-slides p)
      "Syntax: (presentation-slides presentation)
Library: (scm ooxml presentation-reader)
Description: Returns the slides of the presentation in order. Read them
  with slide-number, slide-title, slide-paragraphs, slide-text and
  slide-notes.
Example:
  (length (presentation-slides p)) => 12"
      (presentation-slides-list p))

    (define (slide-text s)
      "Syntax: (slide-text slide)
Library: (scm ooxml presentation-reader)
Description: Returns the text on the slide, its paragraphs joined by
  newlines (the speaker notes are not included; see slide-notes).
Example:
  (slide-text s) => \"Agenda\\nIntroduction\\nResults\""
      (join (slide-paragraphs s) "\n"))

    (define (presentation-text p)
      "Syntax: (presentation-text presentation)
Library: (scm ooxml presentation-reader)
Description: Returns all text of the presentation: for each slide its
  text and its notes, slides separated by an empty line.
Example:
  (presentation-text p) => \"Agenda\\nIntroduction\\n\\nResults\\n...\""
      (join (map (lambda (s)
                   (let ((notes (slide-notes s)))
                     (if (string=? notes "")
                         (slide-text s)
                         (string-append (slide-text s) "\n" notes))))
                 (presentation-slides p))
            "\n\n"))))
