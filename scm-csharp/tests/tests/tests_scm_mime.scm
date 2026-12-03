;; Tests for (scm mime): parsing e-mail messages.

(import (scheme base)
        (scm mime)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm mime")

(define (crlf . lines)
  (let loop ((l lines) (acc ""))
    (if (null? l) acc (loop (cdr l) (string-append acc (car l) "\r\n")))))

(define complex
  (string->utf8 (crlf
                 "Received: from mx.example.ch by mail; Tue, 1 Dec 2026 09:15:05 +0100"
                 "From: =?ISO-8859-1?Q?J=FCrg_M=FCller?= <juerg.mueller@example.ch>"
                 "To: \"Muster, Anna\" <anna@example.ch>, bob@example.ch (Bob Builder),"
                 "  Undisclosed: ;" "Cc: Meier, Hans <hans.meier@example.ch>"
                 "Subject: =?UTF-8?B?R3LDvMOfZQ==?= =?UTF-8?Q?_aus_Z=C3=BCrich?="
                 "Date: Tue, 1 Dec 2026 09:15:00 +0100 (CET)"
                 "Message-ID: <abc123@example.ch>"
                 "References: <first@example.ch>" "  <prev@example.ch>"
                 "MIME-Version: 1.0"
                 "Content-Type: multipart/mixed; boundary=\"outer\"" ""
                 "This is a multi-part message." "--outer"
                 "Content-Type: multipart/alternative; boundary=inner" ""
                 "--inner" "Content-Type: text/plain; charset=iso-8859-1"
                 "Content-Transfer-Encoding: quoted-printable" ""
                 "Gr=FCezi Anna," "" "anbei die =80-Offerte." "--inner"
                 "Content-Type: text/html; charset=utf-8" ""
                 "<p>Grüezi Anna</p>" "--inner--" "--outer"
                 "Content-Type: application/pdf; name=\"=?UTF-8?Q?Offerte_M=C3=BCller.pdf?=\""
                 "Content-Disposition: attachment;"
                 " filename*=UTF-8''Offerte%20M%C3%BCller.pdf"
                 "Content-Transfer-Encoding: base64" "" "JVBERi0x" "LjQK"
                 "--outer" "Content-Type: message/rfc822" "" "From: x@y.ch"
                 "Subject: inner mail" "" "inner body" "--outer--"
                 "epilogue")))

(define msg (parse-mime-message complex))

(test-group "headers"
  (test-equal "Grüße aus Zürich" (mime-part-header msg "subject"))
  (test-equal "Grüße aus Zürich" (mime-part-header msg "SUBJECT"))
  (test-equal #f (mime-part-header msg "x-missing"))
  (test-equal "Jürg Müller <juerg.mueller@example.ch>"
              (mime-part-header msg "from"))
  (test-equal '("<first@example.ch> <prev@example.ch>")
              (mime-part-header-all msg "references"))
  (test-equal "1.0" (cdr (assoc "mime-version" (mime-part-headers msg))))
  (test-equal '(("subject" . "Hello world") ("to" . "a@b.ch"))
              (parse-headers
               "Subject: Hello\r\n world\r\nTo: a@b.ch\r\n\r\nBody: no"))
  (test-equal '(("subject" . "x"))
              (parse-headers
               "From a@b Tue Dec  1 09:00:00 2026\nSubject: x\n")))

(test-group "addresses"
  (test-equal '(("Jürg Müller" . "juerg.mueller@example.ch"))
              (mime-message-addresses msg "from"))
  (test-equal '(("Muster, Anna" . "anna@example.ch")
                ("Bob Builder" . "bob@example.ch"))
              (mime-message-addresses msg "to"))
  (test-equal '(("Meier, Hans" . "hans.meier@example.ch"))
              (mime-message-addresses msg "cc"))
  (test-equal '() (mime-message-addresses msg "bcc"))
  (test-equal '((#f . "anna@example.ch") ("Hans" . "h@x.ch"))
              (parse-address-list "'anna@example.ch'; Hans <h@x.ch>"))
  (test-equal '((#f . "a@b.ch") (#f . "c@d.ch"))
              (parse-address-list "team: a@b.ch, <mailto:c@d.ch>;"))
  (test-equal '(("Anna (HR)" . "a@b.ch"))
              (parse-address-list "\"Anna (HR)\" <a@b.ch>"))
  (test-equal '(("Ärger" . "a@b.ch"))
              (parse-address-list "=?utf-8?Q?=C3=84rger?= <a@b.ch>"))
  (test-equal '(("Nur Name" . #f)) (parse-address-list "Nur Name"))
  (test-equal '() (parse-address-list "")))

(test-group "message ids and dates"
  (test-equal '("first@example.ch" "prev@example.ch")
              (parse-message-ids (car (mime-part-header-all msg
                                                            "references"))))
  (test-equal '("a@b") (parse-message-ids "a@b"))
  (test-equal 1796112900 (mime-message-date msg))
  (test-equal 1796112905
              (parse-mail-date (car (mime-part-header-all msg "received"))))
  (test-equal 1796116500 (parse-mail-date "1 Dec 2026 09:15:00"))
  (test-equal 1796112900
              (parse-mail-date "Tue,\t1 Dec 2026\r\n 09:15:00 +0100"))
  (test-equal #f (parse-mail-date "kein Datum")))

(test-group "parameters"
  (test-equal '("text/plain" ("charset" . "UTF-8") ("format" . "flowed"))
              (parse-header-parameters
               "text/plain; charset=\"UTF-8\"; format=flowed"))
  (test-equal '("attachment" ("filename" . "ä.pdf"))
              (parse-header-parameters
               "attachment; filename*=UTF-8''%C3%A4.pdf"))
  ;; continuations; the extended value wins over the plain one
  (test-equal '("attachment" ("filename" . "äb c.pdf"))
              (parse-header-parameters
               "attachment; filename*0*=UTF-8''%C3%A4; filename*1=\"b c.pdf\"; filename=\"fallback.pdf\""))
  (test-equal '("inline" ("filename" . "a \"b\".txt"))
              (parse-header-parameters
               "INLINE; filename=\"a \\\"b\\\".txt\""))
  (test-equal '("attachment" ("filename" . "Grüße.pdf"))
              (parse-header-parameters
               "attachment; filename=\"=?UTF-8?B?R3LDvMOfZS5wZGY=?=\"")))

(test-group "structure"
  (test-equal "multipart/mixed" (mime-part-content-type msg))
  (test-assert (mime-part-multipart? msg))
  (test-equal 3 (length (mime-part-parts msg)))
  (test-equal '("multipart/mixed" "multipart/alternative" "text/plain"
                "text/html" "application/pdf" "message/rfc822")
              (let ((acc '()))
                (mime-part-for-each (lambda (p)
                                      (set!
                                       acc
                                       (cons (mime-part-content-type p) acc)))
                                    msg)
                (reverse acc)))
  (let ((plain (car (mime-part-parts (car (mime-part-parts msg))))))
    (test-equal "iso-8859-1" (mime-part-charset plain))
    (test-equal "iso-8859-1" (mime-part-parameter plain "charset"))
    (test-equal #f (mime-part-disposition plain))
    (test-equal "Grüezi Anna,\n\nanbei die €-Offerte."
                (mime-part-text plain))))

(test-group "body and attachments"
  (test-equal "Grüezi Anna,\n\nanbei die €-Offerte."
              (mime-message-text-body msg))
  (test-equal "<p>Grüezi Anna</p>" (mime-message-html-body msg))
  (let ((atts (mime-message-attachments msg)))
    (test-equal 2 (length atts))
    (test-equal "Offerte Müller.pdf" (mime-part-filename (car atts)))
    (test-equal "attachment" (mime-part-disposition (car atts)))
    (test-equal (string->utf8 "%PDF-1.4\n") (mime-part-body (car atts)))
    (test-equal #f (mime-part-filename (cadr atts)))
    (let ((inner (mime-part-message (cadr atts))))
      (test-equal "inner mail" (mime-part-header inner "subject"))
      (test-equal "inner body" (mime-message-text-body inner))))
  ;; HTML only: the text comes from the HTML
  (let ((m (parse-mime-message (bytevector-append
                                (string->utf8
                                 (crlf
                                  "Content-Type: text/html; charset=windows-1252"
                                  ""))
                                (bytevector 60 112 62 83 99 104 #xF6 110 60 47
                                            112 62) ; <p>Schön</p>
                                (string->utf8 "<p>zweiter Absatz</p>")))))
    (test-equal "Schön\n\nzweiter Absatz" (mime-message-text-body m))
    (test-equal '() (mime-message-attachments m)))
  ;; related: the HTML and its inline image
  (let
      ((m (parse-mime-message (crlf
                               "Content-Type: multipart/related; boundary=b"
                               "" "--b" "Content-Type: text/html" ""
                               "<p>Bild:</p><img src=cid:i1>" "--b"
                               "Content-Type: image/png" "Content-ID: <i1>"
                               "Content-Transfer-Encoding: base64" ""
                               "iVBORw==" "--b--"))))
    (test-equal "Bild:" (mime-message-text-body m))
    (test-equal '("i1")
                (map mime-part-content-id (mime-message-attachments m))))
  ;; a calendar alternative is not an attachment
  (let
      ((m (parse-mime-message (crlf
                               "Content-Type: multipart/alternative; boundary=b"
                               "" "--b" "Content-Type: text/plain" ""
                               "Einladung" "--b"
                               "Content-Type: text/calendar; method=REQUEST"
                               "" "BEGIN:VCALENDAR" "--b--"))))
    (test-equal "Einladung" (mime-message-text-body m))
    (test-equal '() (mime-message-attachments m))))

(test-group "broken mail"
  ;; no MIME at all, LF line ends
  (let ((m (parse-mime-message "Subject: no mime\n\nplain body\n")))
    (test-equal "text/plain" (mime-part-content-type m))
    (test-equal "plain body\n" (mime-message-text-body m)))
  ;; the boundary never occurs: the body as text
  (let
      ((m (parse-mime-message
           "Content-Type: multipart/mixed; boundary=zzz\n\njust text\n")))
    (test-equal "just text\n" (mime-message-text-body m)))
  ;; no closing delimiter, a header line without colon, an unknown
  ;; charset and transfer encoding
  (let
      ((m (parse-mime-message (crlf
                               "Content-Type: multipart/mixed; boundary=b"
                               "garbage line" "" "--b"
                               "Content-Type: text/plain; charset=x-unknown"
                               "Content-Transfer-Encoding: x-strange" ""
                               "Grüße"))))
    (test-equal "Grüße\n" (mime-message-text-body m)))
  ;; headers only
  (let ((m (parse-mime-message "Subject: only")))
    (test-equal "only" (mime-part-header m "subject"))
    (test-equal "" (mime-message-text-body m)))
  (test-equal "" (mime-message-text-body (parse-mime-message ""))))

(test-group "encoded words"
  (test-equal "Grüße aus Zürich"
              (decode-encoded-words
               "=?UTF-8?Q?Gr=C3=BC=C3=9Fe?= aus =?ISO-8859-1?B?WvxyaWNo?="))
  ;; a character split across two words
  (test-equal "ä end" (decode-encoded-words "=?utf-8?B?w6Q=?= end"))
  (test-equal "äö"
              (decode-encoded-words "=?utf-8?Q?=C3?= =?utf-8?Q?=A4=C3=B6?="))
  (test-equal "a =?x" (decode-encoded-words "a =?x"))
  (test-equal "Ä" (decode-encoded-words "=?utf-8*de?q?=C3=84?=")))

(test-end "scm mime")
