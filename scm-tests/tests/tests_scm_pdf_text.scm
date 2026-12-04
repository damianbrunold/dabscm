;; Tests for (scm pdf text).

(import (scheme base)
        (scheme file)
        (scm fs)
        (prefix (scm pdf) w:)
        (scm pdf reader)
        (scm pdf text)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm pdf text")

(define dir (mktempdir '(prefix . "scm-pdf-text-test")))
(define (path name) (string-append dir "/" name))

;; --- helpers --------------------------------------------------------------

(define (pad10 n)
  (let ((s (number->string n)))
    (string-append (make-string (- 10 (string-length s)) #\0) s)))

;; A PDF from object bodies (object i+1 is the i-th string), its
;; catalog object 1; bytes go out as Latin-1.
(define (make-pdf-bytes objects)
  (let loop ((objs objects) (num 1) (acc "%PDF-1.4\n") (offsets '()))
    (if (null? objs)
        (let ((n (+ (length objects) 1)))
          (latin1 (string-append acc "xref\n0 "
                                 (number->string n)
                                 "\n0000000000 65535 f \n"
                                 (apply
                                  string-append
                                  (map (lambda (o)
                                         (string-append (pad10 o)
                                                        " 00000 n \n"))
                                       (reverse offsets)))
                                 "trailer\n<< /Size "
                                 (number->string n)
                                 " /Root 1 0 R >>\n"
                                 "startxref\n"
                                 (number->string (string-length acc))
                                 "\n%%EOF\n")))
        (loop (cdr objs)
              (+ num 1)
              (string-append acc
                             (number->string num)
                             " 0 obj\n"
                             (car objs)
                             "\nendobj\n")
              (cons (string-length acc) offsets)))))

(define (latin1 s)
  (let* ((n (string-length s))
         (bv (make-bytevector n)))
    (do ((i 0 (+ i 1))) ((= i n) bv)
      (bytevector-u8-set! bv i (char->integer (string-ref s i))))))

(define (stream dict content)
  (string-append "<< " dict " /Length "
                 (number->string (string-length content))
                 " >>\nstream\n"
                 content
                 "\nendstream"))

;; A one-page PDF: content and the resources dictionary text, extra
;; objects numbered from 5.
(define (page-pdf content resources . extra)
  (make-pdf-bytes (append (list "<< /Type /Catalog /Pages 2 0 R >>"
                                "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
                                (string-append
                                 "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800]"
                                 " /Resources " resources
                                 " /Contents 4 0 R >>")
                                (stream "" content))
                          extra)))

(define helvetica
  "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")

(define (iota* n)
  (let loop ((i (- n 1))
             (acc '()))
    (if (< i 0) acc (loop (- i 1) (cons i acc)))))

(define (lines bv) (pdf-page-lines (read-pdf-from-bytevector bv) 0))

;; --- documents written by (scm pdf) -------------------------------------------

(define written
  (let* ((doc (w:make-pdf))
         (helv (w:pdf-use-font doc 'helvetica))
         (bold (w:pdf-use-font doc 'helvetica-bold))
         (p1 (w:pdf-add-page! doc 600 800)))
    (w:pdf-draw-text p1 bold 20 50 700 "Report")
    (w:pdf-draw-text p1 helv 10 50 650 "Grüße aus Zürich – 5 €")
    ;; two strings with a gap make two words, close ones one word
    (w:pdf-draw-text p1 helv 10 50 630 "left")
    (w:pdf-draw-text p1 helv 10 200 630 "right")
    (w:pdf-draw-text p1 helv 10 50 610 "to")
    (w:pdf-draw-text p1 helv 10
                     (+ 50 (w:pdf-text-width helv 10 "to"))
                     610
                     "gether")
    ;; drawn out of order: reading order comes from the positions
    (w:pdf-draw-text p1 helv 10 50 590 "line 2")
    (w:pdf-draw-text p1 helv 10 50 600 "line 1")
    (let ((p2 (w:pdf-add-page! doc 300 300)))
      (w:pdf-draw-text p2 helv 12 20 250 "Second page"))
    (w:pdf->bytevector doc)))

(let ((d (read-pdf-from-bytevector written)))
  (test-equal '("Report" "" "Grüße aus Zürich – 5 €" "left right" "together"
                "line 1" "line 2")
              (pdf-page-lines d 0))
  (test-equal "Second page\n" (pdf-page-text d 1))
  (test-equal (string-append (pdf-page-text d 0)
                             (string (integer->char 12))
                             "Second page\n")
              (pdf-text d))
  (let ((g (car (pdf-page-glyphs d 1))))
    (test-equal "S" (car g))
    (test-equal 20.0 (list-ref g 1))
    (test-equal 250.0 (list-ref g 2))
    (test-assert (> (list-ref g 3) 20.0))
    (test-equal 12.0 (list-ref g 4))))

(let ((f (path "written.pdf")))
  (let ((p (open-binary-output-file f)))
    (write-bytevector written p)
    (close-port p))
  (test-equal (pdf-text (read-pdf-from-bytevector written)) (read-pdf-text f))
  (delete-file f))

;; an embedded TrueType font
(define ttf-path "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")
(when (file-exists? ttf-path)
  (let* ((doc (w:make-pdf))
         (font (w:pdf-embed-truetype-font doc
                                          (w:pdf-read-binary-file ttf-path)
                                          "DejaVuSans"))
         (p (w:pdf-add-page! doc 400 400)))
    (w:pdf-draw-text p font 14 20 300 "Ωμέγα und Grüße")
    (test-equal '("Ωμέγα und Grüße") (lines (w:pdf->bytevector doc)))))

;; --- positions -------------------------------------------------------------------

;; TJ: a large adjustment is a space, a small one is kerning
(test-equal '("Hello World" "Kerning")
            (lines (page-pdf
                    "BT /F1 12 Tf 50 700 Td [(Hello) -400 (World)] TJ 0 -20 Td [(Ker) -30 (ning)] TJ ET"
                    "<< /Font << /F1 5 0 R >> >>" helvetica)))

;; the text and graphics state: Tm, T*, ', \", Tz, cm, q/Q
(test-equal '("one" "two" "three" "four" "" "wide" "" "moved")
            (lines (page-pdf (string-append
                              "BT /F1 10 Tf 14 TL 1 0 0 1 50 700 Tm (one) Tj T* (two) Tj (three) ' "
                              "0 0 (four) \" ET "
                              "q 1 0 0 1 0 -100 cm BT /F1 10 Tf 200 Tz 50 600 Td (wide) Tj ET Q "
                              "BT /F1 10 Tf 50 400 Td (moved) Tj ET")
                             "<< /Font << /F1 5 0 R >> >>"
                             helvetica)))

;; a superscript stays on its line; overprinting (fake bold) counts once
(test-equal '("E = mc2" "Bold")
            (lines (page-pdf (string-append
                              "BT /F1 12 Tf 50 700 Td (E = mc) Tj 5 Ts /F1 7 Tf (2) Tj ET "
                              "BT /F1 12 Tf 50 680 Td (Bold) Tj ET BT /F1 12 Tf 50.3 680 Td (Bold) Tj ET")
                             "<< /Font << /F1 5 0 R >> >>"
                             helvetica)))

;; a page turned by 90 degrees reads as displayed
(let
    ((bv (make-pdf-bytes (list "<< /Type /Catalog /Pages 2 0 R >>"
                               "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
                               (string-append
                                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Rotate 90"
                                " /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>")
                               (stream ""
                                       (string-append
                                        "BT /F1 10 Tf 0 1 -1 0 100 50 Tm (first) Tj ET "
                                        "BT /F1 10 Tf 0 1 -1 0 120 50 Tm (second) Tj ET"))
                               helvetica))))
  (test-equal '("first" "second") (lines bv))
  (let ((g (car (pdf-page-glyphs (read-pdf-from-bytevector bv) 0))))
    ;; displayed, the page is 800 wide and 600 high
    (test-equal 50.0 (list-ref g 1))
    (test-equal 500.0 (list-ref g 2))))

;; text in a form XObject, with its matrix
(test-equal '("in a form")
            (lines (page-pdf "q /Fm1 Do Q" "<< /XObject << /Fm1 6 0 R >> >>"
                             helvetica
                             (stream
                              "/Type /XObject /Subtype /Form /BBox [0 0 600 800] /Matrix [1 0 0 1 10 10] /Resources << /Font << /F1 5 0 R >> >>"
                              "BT /F1 10 Tf 50 700 Td (in a form) Tj ET"))))

;; --- fonts and encodings -----------------------------------------------------------

;; a ToUnicode CMap: bfchar, bfrange with a start and with an array,
;; and a ligature
(define cmap
  (string-append
   "/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n"
   "1 begincodespacerange <00> <FF> endcodespacerange\n"
   "2 beginbfchar <01> <0048> <02> <FB01> endbfchar\n"
   "2 beginbfrange <10> <12> <0061> <20> <21> [<00E4> <00DF>] endbfrange\n"
   "endcmap CMapName currentdict /CMap defineresource pop end end"))

(test-equal '("Hfiabcäß")
            (lines (page-pdf "BT /F1 12 Tf 50 700 Td <0102101112 2021> Tj ET"
                             "<< /Font << /F1 5 0 R >> >>"
                             "<< /Type /Font /Subtype /Type1 /BaseFont /Custom /ToUnicode 6 0 R /FirstChar 0 /LastChar 255 /Widths 7 0 R >>"
                             (stream "" cmap)
                             (string-append
                              "["
                              (apply string-append
                                     (map (lambda (i) "500 ") (iota* 256)))
                              "]"))))

;; /Differences with glyph list names, uniXXXX, uXXXXX, a_b and suffixes
(test-equal '("Äf€ffx")
            (lines (page-pdf "BT /F1 12 Tf 50 700 Td (ABCDE) Tj ET"
                             "<< /Font << /F1 5 0 R >> >>"
                             "<< /Type /Font /Subtype /Type1 /BaseFont /Times-Roman /Encoding << /BaseEncoding /WinAnsiEncoding /Differences [65 /Adieresis /f.sc /uni20AC /f_f /x] >> >>")))

;; MacRoman and Standard encodings
(test-equal '("äé fi")
            (lines (page-pdf
                    "BT /F1 12 Tf 50 700 Td <8A8E> Tj ( ) Tj /F2 12 Tf <AE> Tj ET"
                    "<< /Font << /F1 5 0 R /F2 6 0 R >> >>"
                    "<< /Type /Font /Subtype /Type1 /BaseFont /Times-Roman /Encoding /MacRomanEncoding >>"
                    "<< /Type /Font /Subtype /Type1 /BaseFont /Times-Roman >>")))

;; a composite font: two-byte codes, widths from /W and /DW, ToUnicode
(define composite
  (page-pdf "BT /F1 10 Tf 50 700 Td <000100020003> Tj ET"
            "<< /Font << /F1 5 0 R >> >>"
            "<< /Type /Font /Subtype /Type0 /BaseFont /Custom /Encoding /Identity-H /DescendantFonts [6 0 R] /ToUnicode 7 0 R >>"
            "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Custom /DW 1000 /W [1 [500 500] 3 3 600] >>"
            (stream ""
                    (string-append
                     "1 begincodespacerange <0000> <FFFF> endcodespacerange "
                     "3 beginbfchar <0001> <0041> <0002> <0042> <0003> <0043> endbfchar"))))

(test-equal '("ABC") (lines composite))
(test-equal '(50.0 55.0 60.0)
            (map cadr
                 (pdf-page-glyphs (read-pdf-from-bytevector composite) 0)))

;; codes without a known character give nothing
(test-equal '("ok")
            (lines (page-pdf
                    "BT /F1 12 Tf 50 700 Td <01> Tj /F2 12 Tf (ok) Tj ET"
                    "<< /Font << /F1 5 0 R /F2 6 0 R >> >>"
                    "<< /Type /Font /Subtype /Type1 /BaseFont /Symbol >>"
                    helvetica)))

(test-equal '() (lines (page-pdf "0 0 m 100 100 l S" "<< >>")))
(test-error (pdf-page-text (read-pdf-from-bytevector written) 5))

(delete-directory dir)

(test-end "scm pdf text")
