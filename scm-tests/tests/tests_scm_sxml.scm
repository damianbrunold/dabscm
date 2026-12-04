;; Tests for (scm sxml): XML to SXML, SXML to XML, and sxml-select; and
;; xml-attributes of (scm xml).

(import (scheme base)
        (scm sxml)
        (scm test)
        (scm xml))

(test-runner-factory scm-test-runner)

(test-begin "scm sxml")

;; --- xml-attributes ------------------------------------------------------------------

(let
    ((r (open-xml-string
         "<a id=\"1\" xmlns=\"urn:d\" p:k=\"v\" xmlns:p=\"urn:p\"><b/></a>")))
  (test-equal '() (xml-attributes r))
  (xml-read r)
  ;; the namespace declarations first
  (test-equal '(("xmlns" . "urn:d")
                ("xmlns:p" . "urn:p")
                ("id" . "1")
                ("p:k" . "v"))
              (xml-attributes r))
  (xml-read r)
  (test-equal '() (xml-attributes r))
  (close-xml r))

;; --- reading ---------------------------------------------------------------------------

(test-equal '(*TOP* (a (@ (x "1")) (b "hi") (c)))
            (xml->sxml "<a x='1'><b>hi</b> <c/></a>"))
(test-equal '(*TOP* (a (b "hi") " " (c)))
            (xml->sxml "<a><b>hi</b> <c/></a>" '((whitespace . #t))))
;; references, CDATA, comments and processing instructions
(test-equal '(*TOP* (p "1 < 2 & 3 > 2 é <raw>"))
            (xml->sxml (string-append
                        "<?xml version='1.0'?><!-- c --><?pi x?>"
                        "<p>1 &lt; 2 &amp; 3 &gt; 2 &#233; <!--x-->"
                        "<![CDATA[<raw>]]></p>")))
(test-equal '(*TOP* (feed (@ (xmlns "http://www.w3.org/2005/Atom")
                             (xml:lang "en"))
                          (entry (title "T"))))
            (xml->sxml (string->utf8 (string-append "<feed xml:lang='en' "
                                                    "xmlns='http://www.w3.org/2005/Atom'>"
                                                    "<entry><title>T</title></entry></feed>"))))
(test-equal '(*TOP* (r (x:a (@ (xmlns:x "urn:x")) "1")))
            (xml->sxml "<r><x:a xmlns:x='urn:x'>1</x:a></r>"))
(test-error (xml->sxml "<a><b></a>"))
(test-error (xml->sxml 42))

;; --- writing ---------------------------------------------------------------------------

(test-equal "<a href=\"x?a=1&amp;b=2\">&lt;tag&gt;</a>"
            (sxml->xml '(a (@ (href "x?a=1&b=2")) "<tag>")))
(test-equal "<a t=\"say &quot;hi&quot;&#10;\">it's \"ok\"</a>"
            (sxml->xml '(a (@ (t "say \"hi\"\n")) "it's \"ok\"")))
(test-equal "<r><e/><n>42</n><x a=\"1.5\" b=\"sym\"/></r>"
            (sxml->xml '(r (e) (n 42) (x (@ (a 1.5) (b sym))))))
(test-equal "<r><a/><b/><c>x</c></r>"
            (sxml->xml `(r ,(list '(a) '(b)) (c "x") ())))
(test-equal "<!--note--><?xml-stylesheet href=\"s.css\"?><r/>"
            (sxml->xml '(*TOP* (*COMMENT* "note")
                               (*PI* xml-stylesheet "href=\"s.css\"")
                               (r))))
(test-equal "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r/>\n"
            (sxml->xml '(*TOP* (r)) '((declaration . #t))))
(test-equal (string-append "<r>\n  <a>\n    <b>x</b>\n  </a>\n"
                           "  <p>mixed <i>text</i> stays</p>\n  <e/>\n</r>\n")
            (sxml->xml '(*TOP* (r (a (b "x"))
                                  (p "mixed " (i "text") " stays")
                                  (e)))
                       '((indent . 2))))
(test-error (sxml->xml '(|bad name| "x")))
(test-error (sxml->xml '(a (@ (|1x| "v")))))
(test-error (sxml->xml '(*COMMENT* "a -- b")))
(test-error (sxml->xml (list 'a (string (integer->char 1)))))
(test-error (sxml->xml '(a #(1 2))))

;; what is written reads back the same
(define samples
  (list '(*TOP* (catalog (@ (xmlns "urn:c") (version "2"))
                         (book (@ (id "b1"))
                               (title "Grüße & <tags>")
                               (price "9.50"))
                         (book (@ (id "b2")) (title "\"quoted\" 'text'"))))
        '(*TOP* (r (a (@ (t "tab\tnew\nline")) "x\ty")))))
(for-each (lambda (s) (test-equal s (xml->sxml (sxml->xml s)))) samples)

;; --- queries ----------------------------------------------------------------------------

(define doc
  (xml->sxml (string-append "<library xmlns:dc='urn:dc'>"
                            "<book id='b1' lang='en'><dc:title>SICP</dc:title><year>1985</year>"
                            "<author>Abelson</author><author>Sussman</author></book>"
                            "<book id='b2' lang='de'><dc:title>Der Prozess</dc:title><year>1925</year>"
                            "<author>Kafka</author></book>"
                            "<shelf><book id='b3'><dc:title>R7RS</dc:title></book></shelf>"
                            "</library>")))

(test-equal 2 (length (sxml-select doc "library/book")))
(test-equal 2 (length (sxml-select doc "/library/book")))
(test-equal 3 (length (sxml-select doc "//book")))
(test-equal '("b1" "b2" "b3") (sxml-select doc "//book/@id"))
(test-equal '("SICP" "Der Prozess" "R7RS")
            (sxml-select doc "//dc:title/text()"))
;; a name without prefix matches any prefix
(test-equal '("SICP" "Der Prozess" "R7RS") (sxml-select doc "//title/text()"))
(test-equal '("Kafka") (sxml-select doc "//book[@id='b2']/author/text()"))
(test-equal '("Sussman") (sxml-select doc "//book[1]/author[2]/text()"))
(test-equal '("Sussman") (sxml-select doc "//book[1]/author[last()]/text()"))
(test-equal '("b1") (sxml-select doc "//book[author='Sussman']/@id"))
(test-equal '("b1" "b2") (sxml-select doc "//book[year]/@id"))
(test-equal '("b1" "b2") (sxml-select doc "//book[@lang]/@id"))
(test-equal '("b1" "en" "b2" "de" "b3") (sxml-select doc "//book/@*"))
(test-equal '("1985") (sxml-select doc "//book/year[text()='1985']/text()"))
(test-equal 3 (length (sxml-select doc "library/*")))
(test-equal '() (sxml-select doc "//nothing"))
;; from an element: relative to it
(let ((b1 (car (sxml-select doc "//book"))))
  (test-equal '("Abelson" "Sussman") (sxml-select b1 "author/text()"))
  (test-equal '("SICP") (sxml-select b1 "//title/text()"))
  (test-equal "b1" (sxml-attribute b1 'id))
  (test-equal 'book (sxml-tag b1)))
(test-error (sxml-select doc "//book[@id='b1"))
(test-error (sxml-select doc "a/"))

(test-end "scm sxml")
