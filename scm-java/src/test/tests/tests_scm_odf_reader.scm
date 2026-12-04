;; Tests for (scm odf reader).

(import (scheme base)
        (scheme file)
        (scm fs)
        (scm odf reader)
        (prefix (scm odf spreadsheet) s:)
        (prefix (scm odf writer) w:)
        (scm test)
        (scm zip))

(test-runner-factory scm-test-runner)
(test-begin "scm odf reader")

(define dir (mktempdir '(prefix . "scm-odf-test")))
(define (path name) (string-append dir "/" name))

(define ns
  (string-append
   " xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\""
   " xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\""
   " xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\""
   " xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\""
   " xmlns:presentation=\"urn:oasis:names:tc:opendocument:xmlns:presentation:1.0\""
   " xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\""
   " xmlns:dc=\"http://purl.org/dc/elements/1.1/\""
   " xmlns:meta=\"urn:oasis:names:tc:opendocument:xmlns:meta:1.0\""
   " xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\""))

(define (content body)
  (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
                 "<office:document-content" ns ">"
                 "<office:automatic-styles/>" "<office:body>" body
                 "</office:body>" "</office:document-content>"))

(define meta-xml
  (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
                 "<office:document-meta" ns "><office:meta>"
                 "<meta:generator>Test</meta:generator>"
                 "<dc:title> Jahresbericht </dc:title>"
                 "<meta:initial-creator>Anna Muster</meta:initial-creator>"
                 "<dc:creator>Beat Beispiel</dc:creator>"
                 "<meta:creation-date>2026-11-30T08:00:00.123</meta:creation-date>"
                 "<dc:date>2026-12-01T09:30:00</dc:date>"
                 "<meta:keyword>Bericht</meta:keyword><meta:keyword>2026</meta:keyword>"
                 "<meta:editing-cycles>4</meta:editing-cycles>"
                 "<meta:document-statistic meta:page-count=\"3\" meta:word-count=\"120\"/>"
                 "</office:meta></office:document-meta>"))

;; an OpenDocument package with the given entries ((name . string) ...)
(define (write-package file mimetype entries)
  (call-with-output-zip (path file)
    (lambda (z)
      (zip-add-stored-entry z "mimetype" (string->utf8 mimetype) 0)
      (for-each (lambda (e)
                  (let ((p (zip-add-binary-entry z (car e))))
                    (write-bytevector (string->utf8 (cdr e)) p)
                    (close-port p)))
                entries)))
  (path file))

(define text-mime "application/vnd.oasis.opendocument.text")

;; --- a text document ------------------------------------------------------

(define odt
  (write-package "t.odt" text-mime
                 (list (cons "meta.xml" meta-xml)
                       (cons "content.xml"
                             (content (string-append "<office:text>"
                                                     "<text:sequence-decls><text:sequence-decl text:name=\"Table\"/>"
                                                     "</text:sequence-decls>"
                                                     "<text:table-of-content><text:index-body>"
                                                     "<text:p>Einleitung 1</text:p></text:index-body></text:table-of-content>"
                                                     "<text:h text:outline-level=\"1\">Einleitung</text:h>"
                                                     "<text:p>Im   Jahr\n  2026<text:s text:c=\"3\"/>haben "
                                                     "<text:span>wir</text:span> viel<text:tab/>erreicht.<text:line-break/>"
                                                     "Zweite Zeile</text:p>"
                                                     "<text:p>Ein Satz<text:note text:note-class=\"footnote\">"
                                                     "<text:note-citation>1</text:note-citation><text:note-body>"
                                                     "<text:p>Die Fussnote</text:p></text:note-body></text:note>.</text:p>"
                                                     "<text:p>Kommentiert<office:annotation><dc:creator>Anna</dc:creator>"
                                                     "<dc:date>2026-01-01T00:00:00</dc:date><text:p>Bitte pruefen</text:p>"
                                                     "</office:annotation></text:p>"
                                                     "<text:tracked-changes><text:changed-region><text:deletion>"
                                                     "<text:p>Geloeschter Text</text:p></text:deletion></text:changed-region>"
                                                     "</text:tracked-changes>"
                                                     "<text:h>Ohne Stufe</text:h>"
                                                     "<text:list><text:list-item><text:p>Punkt eins</text:p></text:list-item>"
                                                     "</text:list>"
                                                     "<text:p>   </text:p>"
                                                     "<table:table table:name=\"T\"><table:table-row><table:table-cell>"
                                                     "<text:p>Zelle</text:p></table:table-cell></table:table-row></table:table>"
                                                     "<text:p><draw:frame><svg:title>Alt-Text</svg:title><draw:text-box>"
                                                     "<text:p>Im Rahmen</text:p></draw:text-box></draw:frame>Nach dem Rahmen"
                                                     "</text:p>"
                                                     "</office:text>"))))))

(let ((d (read-odf odt)))
  (test-equal 'text (odf-kind d))
  (test-equal text-mime (odf-mimetype d))
  (test-equal '((1 . "Einleitung") (1 . "Ohne Stufe")) (odf-headings d))
  (test-equal '("Einleitung"
                "Im Jahr 2026   haben wir viel\terreicht.\nZweite Zeile"
                "Die Fussnote" "Ein Satz." "Bitte pruefen" "Kommentiert"
                "Ohne Stufe" "Punkt eins" "Zelle" "Im Rahmen"
                "Nach dem Rahmen")
              (odf-paragraphs d))
  (test-equal '() (odf-sheets d))
  (test-equal '() (odf-pages d))
  (test-equal
   "Einleitung\nIm Jahr 2026   haben wir viel\terreicht.\nZweite Zeile"
   (substring (odf-text d)
              0
              (string-length
               "Einleitung\nIm Jahr 2026   haben wir viel\terreicht.\nZweite Zeile")))
  (test-equal '((generator . "Test")
                (title . "Jahresbericht")
                (creator . "Anna Muster")
                (last-modified-by . "Beat Beispiel")
                (created . "2026-11-30T08:00:00.123")
                (modified . "2026-12-01T09:30:00")
                (editing-cycles . 4)
                (pages . 3)
                (words . 120)
                (keywords . "Bericht, 2026"))
              (odf-meta d))
  (test-equal (odf-meta d) (read-odf-meta odt)))

;; the same from bytes
(let ((d (read-odf-from-bytevector (let*
                                       ((p (open-binary-input-file odt))
                                        (bv (read-bytevector 1000000 p)))
                                     (close-port p)
                                     bv))))
  (test-equal "Einleitung" (car (odf-paragraphs d))))

;; --- a spreadsheet --------------------------------------------------------

(define ods
  (write-package "s.ods" "application/vnd.oasis.opendocument.spreadsheet"
                 (list (cons "content.xml"
                             (content (string-append "<office:spreadsheet>"
                                                     "<table:table table:name=\"Umsatz 2026\">"
                                                     "<table:table-column table:number-columns-repeated=\"3\"/>"
                                                     "<table:table-row><table:table-cell office:value-type=\"string\">"
                                                     "<text:p>Monat</text:p></table:table-cell>"
                                                     "<table:table-cell office:value-type=\"string\"><text:p>Betrag</text:p>"
                                                     "</table:table-cell><table:table-cell table:number-columns-repeated=\"16382\"/>"
                                                     "</table:table-row>"
                                                     "<table:table-row><table:table-cell office:value-type=\"string\">"
                                                     "<text:p>Jan</text:p></table:table-cell>"
                                                     "<table:table-cell table:number-columns-repeated=\"2\"/>"
                                                     "<table:table-cell office:value-type=\"float\" office:value=\"1200\">"
                                                     "<text:p>1'200.00</text:p></table:table-cell></table:table-row>"
                                                     "<table:table-row table:number-rows-repeated=\"1048000\">"
                                                     "<table:table-cell table:number-columns-repeated=\"16384\"/>"
                                                     "</table:table-row>"
                                                     "<table:table-row table:number-rows-repeated=\"2\">"
                                                     "<table:table-cell table:number-columns-repeated=\"2\">"
                                                     "<text:p>x</text:p></table:table-cell></table:table-row>"
                                                     "<table:table-row><table:table-cell table:number-columns-spanned=\"2\">"
                                                     "<text:p>Zeile 1</text:p><text:p>Zeile 2</text:p></table:table-cell>"
                                                     "<table:covered-table-cell/><table:table-cell><text:p>z</text:p>"
                                                     "<office:annotation><dc:creator>Anna</dc:creator><text:p>Notiz</text:p>"
                                                     "</office:annotation></table:table-cell></table:table-row>"
                                                     "</table:table>"
                                                     "<table:table table:name=\"Leer\"><table:table-row>"
                                                     "<table:table-cell/></table:table-row></table:table>"
                                                     "</office:spreadsheet>"))))))

(let ((d (read-odf ods)))
  (test-equal 'spreadsheet (odf-kind d))
  (test-equal '("Umsatz 2026" "Leer") (map odf-sheet-name (odf-sheets d)))
  (test-equal '(("Monat" "Betrag")
                ("Jan" "" "" "1'200.00")
                ("x" "x")
                ("x" "x")
                ("Zeile 1\nZeile 2" "" "z\nNotiz"))
              (odf-sheet-rows (car (odf-sheets d))))
  (test-equal '() (odf-sheet-rows (cadr (odf-sheets d))))
  (test-equal '() (odf-paragraphs d))
  (test-equal (string-append "Umsatz 2026\nMonat\tBetrag\nJan\t\t\t1'200.00\n"
                             "x\tx\nx\tx\nZeile 1\nZeile 2\t\tz\nNotiz\n\nLeer")
              (odf-text d))
  (test-equal '() (read-odf-meta ods)))

;; a repeated row is given at most 100 times
(let
    ((d (read-odf (write-package "r.ods"
                                 "application/vnd.oasis.opendocument.spreadsheet"
                                 (list (cons
                                        "content.xml"
                                        (content
                                         (string-append
                                          "<office:spreadsheet><table:table table:name=\"A\">"
                                          "<table:table-row table:number-rows-repeated=\"5000\">"
                                          "<table:table-cell table:number-columns-repeated=\"500\">"
                                          "<text:p>v</text:p></table:table-cell></table:table-row>"
                                          "</table:table></office:spreadsheet>"))))))))
  (let ((rows (odf-sheet-rows (car (odf-sheets d)))))
    (test-equal 100 (length rows))
    (test-equal 100 (length (car rows)))))

;; --- a presentation -------------------------------------------------------

(define odp
  (write-package "p.odp" "application/vnd.oasis.opendocument.presentation"
                 (list (cons "content.xml"
                             (content (string-append "<office:presentation>"
                                                     "<presentation:footer-decl presentation:name=\"ftr1\">Fusszeile"
                                                     "</presentation:footer-decl>"
                                                     "<draw:page draw:name=\"Start\">"
                                                     "<draw:frame presentation:class=\"title\"><draw:text-box>"
                                                     "<text:p>Agenda</text:p></draw:text-box></draw:frame>"
                                                     "<draw:frame presentation:class=\"outline\"><draw:text-box>"
                                                     "<text:list><text:list-item><text:p>Rueckblick</text:p></text:list-item>"
                                                     "<text:list-item><text:p>Ausblick</text:p></text:list-item></text:list>"
                                                     "</draw:text-box></draw:frame>"
                                                     "<presentation:notes><draw:page-thumbnail/>"
                                                     "<draw:frame presentation:class=\"notes\"><draw:text-box>"
                                                     "<text:p>Kurz halten</text:p><text:p>Zahlen nennen</text:p>"
                                                     "</draw:text-box></draw:frame></presentation:notes>"
                                                     "</draw:page>"
                                                     "<draw:page draw:name=\"page2\"><draw:custom-shape><text:p>Danke"
                                                     "</text:p></draw:custom-shape></draw:page>"
                                                     "</office:presentation>"))))))

(let* ((d (read-odf odp))
       (pages (odf-pages d)))
  (test-equal 'presentation (odf-kind d))
  (test-equal '("Start" "page2") (map odf-page-name pages))
  (test-equal '("Agenda" #f) (map odf-page-title pages))
  (test-equal '(("Agenda" "Rueckblick" "Ausblick") ("Danke"))
              (map odf-page-paragraphs pages))
  (test-equal '("Kurz halten\nZahlen nennen" "") (map odf-page-notes pages))
  (test-equal
   "Agenda\nRueckblick\nAusblick\nKurz halten\nZahlen nennen\n\nDanke"
   (odf-text d)))

;; --- a flat document --------------------------------------------------------

(let ((flat (path "f.fodt")))
  (call-with-output-file flat
    (lambda (port)
      (write-string (string-append
                     "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
                     "<office:document" ns
                     " office:mimetype=\"application/vnd.oasis.opendocument.text\">"
                     "<office:meta><dc:title>Flach</dc:title></office:meta>"
                     "<office:body><office:text><text:h text:outline-level=\"2\">Kopf</text:h>"
                     "<text:p>Text</text:p></office:text></office:body></office:document>")
                    port)))
  (let ((d (read-odf flat)))
    (test-equal 'text (odf-kind d))
    (test-equal text-mime (odf-mimetype d))
    (test-equal '((title . "Flach")) (odf-meta d))
    (test-equal '((title . "Flach")) (read-odf-meta flat))
    (test-equal '((2 . "Kopf")) (odf-headings d))
    (test-equal "Kopf\nText" (odf-text d))))

;; --- password-protected -------------------------------------------------------

(test-error (read-odf (write-package "x.odt" text-mime
                                     (list
                                      (cons
                                       "META-INF/manifest.xml"
                                       (string-append "<manifest:manifest" ns
                                                      "><manifest:file-entry"
                                                      " manifest:full-path=\"content.xml\"><manifest:encryption-data/>"
                                                      "</manifest:file-entry></manifest:manifest>"))
                                      (cons "content.xml" "not xml")))))

;; --- documents made by (scm odf writer) and (scm odf spreadsheet) -------------

(let ((doc (w:make-document)))
  (w:document-add-heading! doc 1 "Titel")
  (w:paragraph-add-run! (w:document-add-paragraph! doc) "Hallo Welt")
  (w:document-save doc (path "w.odt"))
  (let ((d (read-odf (path "w.odt"))))
    (test-equal 'text (odf-kind d))
    (test-equal '((1 . "Titel")) (odf-headings d))
    (test-equal '("Titel" "Hallo Welt") (odf-paragraphs d))))

(let* ((wb (s:make-workbook))
       (ws (s:workbook-add-worksheet! wb "Daten")))
  (s:worksheet-set-cell! ws "A1" "Name" 'string #f)
  (s:worksheet-set-cell! ws "B2" 42 'num #f)
  (s:workbook-save wb (path "s2.ods"))
  (let ((d (read-odf (path "s2.ods"))))
    (test-equal 'spreadsheet (odf-kind d))
    (test-equal '("Daten") (map odf-sheet-name (odf-sheets d)))
    (test-equal '(("Name") ("" "42")) (odf-sheet-rows (car (odf-sheets d))))))

(delete-directory dir)

(test-end "scm odf reader")
