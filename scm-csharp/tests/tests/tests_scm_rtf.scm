;; Tests for (scm rtf): compressed RTF, RTF to text, encapsulated HTML.

(import (scheme base)
        (scm rtf)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm rtf")

(test-group "rtf-decompress"
  ;; the example of MS-OXRTFCP 3.1.1
  (test-equal "{\\rtf1\\ansi\\ansicpg1252\\pard hello world}\r\n"
              (utf8->string (rtf-decompress
                             (bytevector #x2d #x00 #x00 #x00 #x2b #x00 #x00
                                         #x00 #x4c #x5a #x46 #x75 #xf1 #xc5
                                         #xc7 #xa7 #x03 #x00 #x0a #x00 #x72
                                         #x63 #x70 #x67 #x31 #x32 #x35 #x42
                                         #x32 #x0a #xf3 #x20 #x68 #x65 #x6c
                                         #x09 #x00 #x20 #x62 #x77 #x05 #xb0
                                         #x6c #x64 #x7d #x0a #x80 #x0f
                                         #xa0))))
  ;; uncompressed ("MELA")
  (test-equal "{\\rtf1 x}"
              (utf8->string (rtf-decompress
                             (bytevector-append
                              (bytevector 21 0 0 0 9 0 0 0 #x4D #x45 #x4C #x41
                                          0 0 0 0)
                              (string->utf8 "{\\rtf1 x}")))))
  (test-error (rtf-decompress (bytevector 1 2 3)))
  (test-error (rtf-decompress (make-bytevector 16 0))))

(test-group "rtf->text"
  (test-equal "Grüße\nWelt"
              (rtf->text
               "{\\rtf1\\ansi\\ansicpg1252 Gr\\'fc\\'dfe\\par Welt}"))
  ;; font and colour tables, document info and pictures have no text
  (test-equal "Text"
              (rtf->text
               "{\\rtf1{\\fonttbl{\\f0 Arial;}}{\\colortbl;\\red0\\green0\\blue0;}{\\info{\\title T}}{\\*\\generator x;}{\\pict 0102}Text}"))
  ;; \uN with its fallback character skipped, \uc0 without one
  (test-equal "Ωx and€" (rtf->text "{\\rtf1\\u937?x and\\uc0\\u8364 }"))
  (test-equal "a\tb\nc—d" (rtf->text "{\\rtf1 a\\tab b\\line c\\emdash d}"))
  (test-equal "{x} \\" (rtf->text "{\\rtf1 \\{x\\} \\\\}"))
  ;; at most one empty line, line ends of the source ignored
  (test-equal "a\n\nb" (rtf->text "{\\rtf1 a\\par\\par\\par\\par\r\nb}"))
  (test-equal "x" (rtf->text (string->utf8 "{\\rtf1 x}")))
  (test-equal "cp1250: č"
              (rtf->text "{\\rtf1\\ansi\\ansicpg1250 cp1250: \\'e8}")))

(test-group "rtf-html"
  (test-equal "<p>Hi</p>"
              (rtf-html
               "{\\rtf1\\ansi\\fromhtml1 {\\*\\htmltag <p>}Hi{\\*\\htmltag </p>}}"))
  ;; \htmlrtf ... \htmlrtf0 is RTF only
  (test-equal "<b>x</b>"
              (rtf-html
               "{\\rtf1\\fromhtml1 {\\*\\htmltag <b>}\\htmlrtf {\\b \\htmlrtf0 x\\htmlrtf }\\htmlrtf0 {\\*\\htmltag </b>}}"))
  (test-equal #f (rtf-html "{\\rtf1 plain}"))
  ;; the text of HTML-made RTF
  (test-equal "Hi"
              (rtf->text
               "{\\rtf1\\ansi\\fromhtml1 {\\*\\htmltag <p>}Hi{\\*\\htmltag </p>}}")))

(test-end "scm rtf")
