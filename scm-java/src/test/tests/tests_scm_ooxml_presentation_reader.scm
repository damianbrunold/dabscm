;; Tests for (scm ooxml presentation-reader) and (scm ooxml docprops-reader).

(import (scheme base)
        (scheme file)
        (scm fs)
        (scm ooxml docprops-reader)
        (prefix (scm ooxml presentation) w:)
        (scm ooxml presentation-reader)
        (scm ooxml word)
        (scm test)
        (scm zip))

(test-runner-factory scm-test-runner)
(test-begin "scm ooxml presentation-reader")

(define dir (mktempdir '(prefix . "scm-pptx-test")))
(define (path name) (string-append dir "/" name))

;; --- a deck made by (scm ooxml presentation) --------------------------------

(let ((p (w:make-presentation)))
  (let ((s (w:presentation-add-slide! p)))
    (w:slide-add-shape! s
                        'text
                        100
                        100
                        5000000
                        1000000
                        '((text .
                                (((runs
                                   .
                                   (((text . "Jahresbericht") (size . 40)))))
                                 ((runs
                                   .
                                   (((text . "Mehr ") (size . 24))
                                    ((text . "Besuche") (size . 24)))))))))
    (w:slide-add-table! s 100 2000000 5000000 1000000
                        (list (list '((text .
                                            (((runs . (((text . "Jahr"))))))))
                                    '((text
                                       .
                                       (((runs . (((text . "Besuche")))))))))
                              (list '((text .
                                            (((runs . (((text . "2025"))))))))
                                    '((text
                                       .
                                       (((runs . (((text . "12 400"))))))))))
                        '())
    (w:slide-set-notes! s
                        '(((runs . (((text . "Zahlen aus dem Bericht"))))))))
  (let ((s (w:presentation-add-slide! p)))
    (w:slide-add-shape! s
                        'text
                        100
                        100
                        5000000
                        1000000
                        '((text . (((runs . (((text . "Zweite Folie"))))))))))
  (w:presentation-save p (path "made.pptx")))

(test-group "a deck made by the writer"
  (let* ((p (read-presentation (path "made.pptx")))
         (slides (presentation-slides p)))
    (test-equal 2 (length slides))
    (test-equal '(1 2) (map slide-number slides))
    (test-equal '("Jahresbericht" "Mehr Besuche" "Jahr" "Besuche" "2025"
                  "12 400")
                (slide-paragraphs (car slides)))
    (test-equal "Zahlen aus dem Bericht" (slide-notes (car slides)))
    (test-equal "" (slide-notes (cadr slides)))
    (test-equal "Zweite Folie" (slide-text (cadr slides)))
    (test-equal (string-append
                 "Jahresbericht\nMehr Besuche\nJahr\nBesuche\n2025\n12 400\n"
                 "Zahlen aus dem Bericht\n\nZweite Folie")
                (presentation-text p))
    (test-equal "Zweite Folie"
                (slide-text (cadr (presentation-slides
                                   (read-presentation-from-bytevector
                                    (let*
                                        ((p
                                          (open-binary-input-file
                                           (path "made.pptx")))
                                         (bv
                                          (read-bytevector
                                           (file-size (path "made.pptx"))
                                           p)))
                                      (close-port p)
                                      bv))))))))

;; --- a deck written by hand: placeholders, slide order, line breaks ---------

(define ns
  "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"")

(define (shape ph . paras)
  (string-append
   "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"x\"/><p:cNvSpPr/><p:nvPr>"
   (if ph (string-append "<p:ph type=\"" ph "\"/>") "")
   "</p:nvPr></p:nvSpPr><p:txBody>"
   (apply string-append
          (map (lambda (p) (string-append "<a:p>" p "</a:p>")) paras))
   "</p:txBody></p:sp>"))

(define (run s) (string-append "<a:r><a:t>" s "</a:t></a:r>"))

(define (slide . shapes)
  (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?><p:sld " ns
                 "><p:cSld><p:spTree>"
                 (apply string-append shapes)
                 "</p:spTree></p:cSld></p:sld>"))

(let ((z (open-output-zip-file (path "hand.pptx"))))
  (define (entry name text)
    (let ((p (zip-add-text-entry z name)))
      (write-string text p)
      (close-port p)))
  (entry "[Content_Types].xml" "<Types/>")
  ;; slide2.xml comes first in the slide list
  (entry "ppt/presentation.xml"
         (string-append "<p:presentation " ns "><p:sldIdLst>"
                        "<p:sldId id=\"256\" r:id=\"rId9\"/>"
                        "<p:sldId id=\"257\" r:id=\"rId8\"/>"
                        "</p:sldIdLst></p:presentation>"))
  (entry "ppt/_rels/presentation.xml.rels"
         (string-append
          "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
          "<Relationship Id=\"rId8\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>"
          "<Relationship Id=\"rId9\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>"
          "</Relationships>"))
  (entry "ppt/slides/slide1.xml"
         (slide (shape "title" (run "Offerte Okapi"))
                (shape "body"
                       (string-append (run "Preis") "<a:br/>" (run "netto"))
                       (run "Lieferung"))))
  (entry "ppt/slides/slide2.xml"
         (slide (shape "ctrTitle" (run "Titelfolie"))
                (shape "sldNum" (run "1"))))
  (entry "ppt/slides/_rels/slide1.xml.rels"
         (string-append
          "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
          "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide\" Target=\"../notesSlides/notesSlide7.xml\"/>"
          "</Relationships>"))
  (entry "ppt/notesSlides/notesSlide7.xml"
         (string-append "<?xml version=\"1.0\"?><p:notes " ns
                        "><p:cSld><p:spTree>"
                        (shape "body" (run "Rabatt erwähnen"))
                        (shape "sldNum" (run "2"))
                        "</p:spTree></p:cSld></p:notes>"))
  (entry "docProps/core.xml"
         (string-append
          "<?xml version=\"1.0\"?><cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">"
          "<dc:title>Offerte</dc:title><dc:creator>Anna Muster</dc:creator>"
          "<cp:lastModifiedBy>Bob</cp:lastModifiedBy><cp:revision>3</cp:revision>"
          "<dcterms:created xsi:type=\"dcterms:W3CDTF\">2026-11-30T08:00:00Z</dcterms:created>"
          "<dcterms:modified xsi:type=\"dcterms:W3CDTF\">2026-12-01T09:15:00Z</dcterms:modified>"
          "<dc:subject></dc:subject></cp:coreProperties>"))
  (entry "docProps/app.xml"
         (string-append
          "<?xml version=\"1.0\"?><Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\">"
          "<Application>Microsoft Office PowerPoint</Application><Slides>2</Slides>"
          "<Company>Firma AG</Company><HeadingPairs><x>ignored</x></HeadingPairs></Properties>"))
  (close-output-zip z))

(test-group "a deck written by hand"
  (let ((slides (presentation-slides (read-presentation (path "hand.pptx")))))
    (test-equal 2 (length slides))
    (test-equal "Titelfolie" (slide-title (car slides)))
    ;; the slide number placeholder has text too
    (test-equal '("Titelfolie" "1") (slide-paragraphs (car slides)))
    (test-equal "Offerte Okapi" (slide-title (cadr slides)))
    (test-equal '("Offerte Okapi" "Preis\nnetto" "Lieferung")
                (slide-paragraphs (cadr slides)))
    ;; the notes without their slide number
    (test-equal "Rabatt erwähnen" (slide-notes (cadr slides)))))

(test-group "docprops"
  (test-equal '((title . "Offerte")
                (creator . "Anna Muster")
                (last-modified-by . "Bob")
                (revision . "3")
                (created . "2026-11-30T08:00:00Z")
                (modified . "2026-12-01T09:15:00Z")
                (application . "Microsoft Office PowerPoint")
                (slides . 2)
                (company . "Firma AG"))
              (read-docprops (path "hand.pptx")))
  (let ((d (make-document)))
    (document-add-paragraph! d)
    (document-set-properties! d
                              '((title . "Jahresbericht") (creator . "Anna")))
    (document-save d (path "props.docx"))
    (let ((props (read-docprops (path "props.docx"))))
      (test-equal "Jahresbericht" (cdr (assq 'title props)))
      (test-equal "Anna" (cdr (assq 'creator props)))))
  ;; no docProps parts at all
  (let ((z (open-output-zip-file (path "bare.docx"))))
    (let ((p (zip-add-text-entry z "word/document.xml")))
      (write-string "<w:document/>" p)
      (close-port p))
    (close-output-zip z))
  (test-equal '() (read-docprops (path "bare.docx"))))

(delete-directory dir)

(test-end "scm ooxml presentation-reader")
