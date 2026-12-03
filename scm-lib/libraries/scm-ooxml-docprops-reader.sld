;; (scm ooxml docprops-reader) — reading the document properties of
;; Office files (.docx, .xlsx, .pptx): title, author, dates and the like
;; from docProps/core.xml, application and company from docProps/app.xml.
;; (scm ooxml docprops) writes them.
(define-library (scm ooxml docprops-reader)
  (import (scheme base)
          (scheme file)
          (scm fs)
          (scm xml)
          (scm zip))
  (export read-docprops
          read-docprops-from-bytevector)
  (begin

    ;; element local name -> key
    (define core-keys
      '(("title" . title)
        ("subject" . subject)
        ("creator" . creator)
        ("keywords" . keywords)
        ("description" . description)
        ("lastModifiedBy" . last-modified-by)
        ("revision" . revision)
        ("created" . created)
        ("modified" . modified)
        ("category" . category)
        ("contentStatus" . content-status)
        ("language" . language)
        ("lastPrinted" . last-printed)))

    (define app-keys
      '(("Application" . application)
        ("Company" . company)
        ("Manager" . manager)
        ("Pages" . pages)
        ("Words" . words)
        ("Slides" . slides)
        ("Notes" . notes)
        ("TotalTime" . total-time)))

    (define (local name)
      (let loop ((i 0))
        (cond ((= i (string-length name)) name)
              ((char=? (string-ref name i) #\:)
               (substring name (+ i 1) (string-length name)))
              (else (loop (+ i 1))))))

    (define (trim s)
      (let* ((n (string-length s))
             (a (let loop ((i 0))
                  (if (and (< i n)
                           (memv (string-ref s i)
                                 '(#\space #\tab #\newline #\return)))
                      (loop (+ i 1))
                      i)))
             (b (let loop ((i n))
                  (if (and (> i a)
                           (memv (string-ref s (- i 1))
                                 '(#\space #\tab #\newline #\return)))
                      (loop (- i 1))
                      i))))
        (substring s a b)))

    ;; the (key . value) of the leaf elements of the part named in keys
    (define (read-part bv keys)
      (let ((r (open-xml-bytevector bv)))
        (let loop ((depth 0) (acc '()))
          (if (not (xml-read r))
              (begin
                (close-xml r)
                (reverse acc))
              (case (xml-node-type r)
                ((element)
                 (let
                     ((k (and (= depth 1) (assoc (local (xml-name r)) keys))))
                   (if k
                       (let ((v (trim (guard (e (else "")) (xml-value r)))))
                         (loop depth
                               (if (string=? v "")
                                   acc
                                   (cons
                                    (cons
                                     (cdr k)
                                     (if
                                      (memq
                                       (cdr k)
                                       '(pages words slides notes total-time))
                                      (or (string->number v) v)
                                      v))
                                    acc))))
                       (loop (+ depth 1) acc))))
                ((end-element) (loop (- depth 1) acc))
                (else (loop depth acc)))))))

    (define (read-docprops path)
      "Syntax: (read-docprops path)
Library: (scm ooxml docprops-reader)
Description: Reads the document properties of the Office file (.docx,
  .xlsx, .pptx) at path and returns them as an alist; only properties
  the file has are included. Keys: title, subject, creator, keywords,
  description, last-modified-by, revision, created, modified (ISO 8601
  strings as stored), category, content-status, language, last-printed
  (from docProps/core.xml) and application, company, manager, pages,
  words, slides, notes, total-time (from docProps/app.xml; the counts as
  numbers).
Example:
  (read-docprops \"Bericht.docx\")
  => ((title . \"Jahresbericht\") (creator . \"Anna Muster\")
      (created . \"2026-11-30T08:00:00Z\") (application . \"Microsoft Office Word\"))"
      (call-with-input-zip path
        (lambda (zip)
          (let ((names (zip-entry-names zip)))
            (append (if (member "docProps/core.xml" names)
                        (read-part (zip-read-entry-bytevector zip
                                                              "docProps/core.xml")
                                   core-keys)
                        '())
                    (if (member "docProps/app.xml" names)
                        (read-part (zip-read-entry-bytevector zip
                                                              "docProps/app.xml")
                                   app-keys)
                        '()))))))

    (define (read-docprops-from-bytevector bv)
      "Syntax: (read-docprops-from-bytevector bv)
Library: (scm ooxml docprops-reader)
Description: Like read-docprops, for the bytes of an Office file in the
  bytevector bv (through a temporary file).
Example:
  (assq 'title (read-docprops-from-bytevector bytes))"
      (let ((path (mktemp '(prefix . "scm-docprops-read"))))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (let ((p (open-binary-output-file path)))
              (write-bytevector bv p)
              (close-port p))
            (read-docprops path))
          (lambda () (delete-file path)))))))
