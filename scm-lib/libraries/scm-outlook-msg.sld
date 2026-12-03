;; (scm outlook msg) — reading Outlook .msg files (MS-OXMSG): a mail,
;; meeting request or other item saved from Outlook, with its recipients
;; and attachments, attached mails included.
;;
;; A .msg is a compound file ((scm cfb)) whose streams hold the item's
;; MAPI properties: variable-size ones in "__substg1.0_IIIITTTT" streams
;; (property id and type in hex), fixed-size ones (numbers, times, flags)
;; in "__properties_version1.0". Recipients and attachments are storages
;; of their own, and an attached .msg is a storage with the same layout.
;;
;; Text properties are stored as UTF-16 (type 001F) or in the message's
;; code page (type 001E). The body is taken from the plain text (PR_BODY),
;; else from the HTML (PR_HTML), else from the compressed RTF, whose
;; encapsulated HTML (or its text) is used.
;;
;; Addresses: Outlook keeps SMTP addresses for internet mail; for
;; Exchange senders and recipients it may only keep an X.500 address
;; ("/O=ORG/OU=.../CN=RECIPIENTS/CN=..."). msg-sender and msg-recipients
;; give the SMTP address where the file has one (PidTagSmtpAddress, the
;; sender's SMTP property, the transport headers) and the address as
;; stored otherwise.
(define-library (scm outlook msg)
  (import (scheme base)
          (scheme char)
          (scm bytevector)
          (scm cfb)
          (scm charset)
          (scm html parser)
          (scm mime)
          (scm rtf))
  (export msg-attachment-content-id
          msg-attachment-data
          msg-attachment-filename
          msg-attachment-hidden?
          msg-attachment-message
          msg-attachment-mime-type
          msg-attachment?
          msg-attachments
          msg-body
          msg-class
          msg-file?
          msg-headers
          msg-html
          msg-in-reply-to
          msg-message-id
          msg-property
          msg-received-time
          msg-recipients
          msg-references
          msg-sender
          msg-sent-time
          msg-subject
          msg?
          read-msg)
  (begin

    (define-record-type msg
      (make-msg cfb storage codepage fixed headers)
      msg?
      (cfb msg-cfb)
      (storage msg-storage)
      (codepage msg-codepage)
      (fixed msg-fixed) ; alist id -> (type . bytes)
      (headers msg-headers-cache set-msg-headers-cache!))

    (define-record-type msg-attachment
      (make-msg-attachment parent storage fixed)
      msg-attachment?
      (parent attachment-parent)
      (storage attachment-storage)
      (fixed attachment-fixed))

    ;; --- property streams -------------------------------------------------

    (define (hex4 n)
      (let ((s (string-upcase (number->string n 16))))
        (string-append (make-string (- 4 (string-length s)) #\0) s)))

    ;; fixed properties of a storage: header size 32 (top message), 24
    ;; (embedded message) or 8 (recipient, attachment)
    (define (read-fixed cfb storage header-size)
      (let ((e (cfb-child cfb storage "__properties_version1.0")))
        (if (not e)
            '()
            (let* ((bv (cfb-read-stream cfb e))
                   (n (bytevector-length bv)))
              (let loop ((off header-size) (acc '()))
                (if (> (+ off 16) n)
                    acc
                    (let* ((tag (bytevector-u32-ref bv off 'little))
                           (type (remainder tag 65536))
                           (id (quotient tag 65536)))
                      (loop (+ off 16)
                            (cons (list
                                   id
                                   type
                                   (bytevector-copy bv (+ off 8) (+ off 16)))
                                  acc)))))))))

    (define (stream-of cfb storage id type)
      (let
          ((e (cfb-child cfb storage
                         (string-append "__substg1.0_"
                                        (hex4 id)
                                        (hex4 type)))))
        (and e (eq? (cfb-entry-type e) 'stream) (cfb-read-stream cfb e))))

    (define (strip-nuls s)
      ;; strings are often padded with NULs
      (let loop ((n (string-length s)))
        (if (and (> n 0) (char=? (string-ref s (- n 1)) (integer->char 0)))
            (loop (- n 1))
            (substring s 0 n))))

    (define (codepage-charset cp)
      (or (and cp (codepage->charset cp)) "windows-1252"))

    ;; A property of storage: a string for text, a bytevector for binary,
    ;; an integer for numbers, Unix seconds for times, #t/#f for flags,
    ;; or #f if it is not there.
    (define (property cfb storage fixed codepage id)
      (cond ((stream-of cfb storage id #x001F)
             =>
             (lambda (bv)
               (strip-nuls (bytevector->string/charset bv "utf-16le"))))
            ((stream-of cfb storage id #x001E)
             =>
             (lambda (bv)
               (strip-nuls (bytevector->string/charset
                            bv
                            (codepage-charset codepage)))))
            ((stream-of cfb storage id #x0102))
            ((assv id fixed)
             =>
             (lambda (p)
               (let ((type (cadr p))
                     (v (caddr p)))
                 (case type
                   ((#x0003) (bytevector-s32-ref v 0 'little))
                   ((#x0002) (bytevector-s16-ref v 0 'little))
                   ((#x000B) (not (= 0 (bytevector-u8-ref v 0))))
                   ((#x0014)
                    (+ (bytevector-u32-ref v 0 'little)
                       (* 4294967296 (bytevector-u32-ref v 4 'little))))
                   ((#x0040) (filetime->unix v))
                   (else #f)))))
            (else #f)))

    ;; FILETIME: 100 ns intervals since 1601-01-01
    (define (filetime->unix v)
      (let
          ((ticks (+ (bytevector-u32-ref v 0 'little)
                     (* 4294967296 (bytevector-u32-ref v 4 'little)))))
        (and (> ticks 0) (- (quotient ticks 10000000) 11644473600))))

    (define (msg-property msg id)
      "Syntax: (msg-property msg id)
Library: (scm outlook msg)
Description: Returns the MAPI property id (a number such as #x0037 for
  the subject) of the message msg: a string for text, a bytevector for
  binary data, an integer for numbers, Unix seconds for times, #t or #f
  for flags, or #f if the message does not have it.
Example:
  (msg-property msg #x0037)  => \"Offerte\"
  (msg-property msg #x0E06)  => 1796112905"
      (property (msg-cfb msg)
                (msg-storage msg)
                (msg-fixed msg)
                (msg-codepage msg)
                id))

    (define (attachment-property att id)
      (let ((m (attachment-parent att)))
        (property (msg-cfb m)
                  (attachment-storage att)
                  (attachment-fixed att)
                  (msg-codepage m)
                  id)))

    ;; --- opening ------------------------------------------------------------

    (define (msg-file? path)
      "Syntax: (msg-file? path)
Library: (scm outlook msg)
Description: Returns #t if the file at path is a compound file with the
  properties of an Outlook item (a __properties_version1.0 stream and a
  message class).
Example:
  (msg-file? \"mail.msg\") => #t"
      (and (cfb-file? path)
           (guard (e (else #f))
             (let* ((cfb (open-cfb path))
                    (root (cfb-root cfb)))
               (and (cfb-child cfb root "__properties_version1.0")
                    (or (cfb-child cfb root "__substg1.0_001A001F")
                        (cfb-child cfb root "__substg1.0_001A001E"))
                    #t)))))

    (define (open-storage cfb storage header-size)
      (let* ((fixed (read-fixed cfb storage header-size))
             (cp (let ((p (or (assv #x3FFD fixed) (assv #x3FDE fixed))))
                   (and p (bytevector-s32-ref (caddr p) 0 'little)))))
        (make-msg cfb storage cp fixed #f)))

    (define (read-msg source)
      "Syntax: (read-msg source)
Library: (scm outlook msg)
Description: Reads an Outlook .msg file from source (a file name or a
  bytevector) and returns the message. Raises an error if source is not
  a compound file.
Example:
  (define m (read-msg \"Offerte.msg\"))
  (msg-subject m) => \"Offerte\""
      (let ((cfb (open-cfb source))) (open-storage cfb (cfb-root cfb) 32)))

    ;; --- the message --------------------------------------------------------

    (define (msg-class msg)
      "Syntax: (msg-class msg)
Library: (scm outlook msg)
Description: Returns the message class, such as \"IPM.Note\" for a mail
  or \"IPM.Schedule.Meeting.Request\", or #f.
Example:
  (msg-class m) => \"IPM.Note\""
      (msg-property msg #x001A))

    (define (msg-headers msg)
      "Syntax: (msg-headers msg)
Library: (scm outlook msg)
Description: Returns the internet headers the message was received with
  (PR_TRANSPORT_MESSAGE_HEADERS) as parse-headers of (scm mime) gives
  them: a list of (name . raw value), names in lower case; () for a
  mail that was written, not received.
Example:
  (assoc \"received\" (msg-headers m)) => (\"received\" . \"from ...\")"
      (or (msg-headers-cache msg)
          (let* ((text (msg-property msg #x007D))
                 (h (if (string? text) (parse-headers text) '())))
            (set-msg-headers-cache! msg h)
            h)))

    (define (header msg name)
      (let ((p (assoc name (msg-headers msg))))
        (and p (decode-encoded-words (cdr p)))))

    (define (msg-subject msg)
      "Syntax: (msg-subject msg)
Library: (scm outlook msg)
Description: Returns the subject of the message, \"\" if it has none.
Example:
  (msg-subject m) => \"AW: Offerte\""
      (or (let ((s (msg-property msg #x0037))) (and (string? s) s))
          (header msg "subject")
          ""))

    (define (smtp? a) (and (string? a) (string-index-of a #\@) #t))

    (define (string-index-of s c)
      (let loop ((i 0))
        (cond ((= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (text-or-false x) (and (string? x) (not (string=? x "")) x))

    (define (msg-sender msg)
      "Syntax: (msg-sender msg)
Library: (scm outlook msg)
Description: Returns the sender as (name . address): the SMTP address
  where the file has one (the sender's SMTP property, the sent-
  representing one, or the From of the transport headers), else the
  address as stored (an X.500 address for Exchange users). Either part
  may be #f.
Example:
  (msg-sender m) => (\"Anna Muster\" . \"anna@example.ch\")"
      (let* ((name (or (text-or-false (msg-property msg #x0C1A))
                       (text-or-false (msg-property msg #x0042))))
             (stored (or (text-or-false (msg-property msg #x0C1F))
                         (text-or-false (msg-property msg #x0065))))
             (from-header (let ((f (assoc "from" (msg-headers msg))))
                            (and f
                                 (let ((l (parse-address-list (cdr f))))
                                   (and (pair? l) (car l))))))
             (smtp (or (let ((a (text-or-false (msg-property msg #x5D01))))
                         (and (smtp? a) a))
                       (and (smtp? stored) stored)
                       (let ((a (text-or-false (msg-property msg #x5D02))))
                         (and (smtp? a) a))
                       (and from-header (cdr from-header)))))
        (cons (or name (and from-header (car from-header)))
              (or smtp stored))))

    (define (recipient-storages msg)
      (let loop ((l (cfb-children (msg-cfb msg) (msg-storage msg)))
                 (acc '()))
        (cond ((null? l) (reverse acc))
              ((let ((n (cfb-entry-name (car l))))
                 (and (>= (string-length n) 18)
                      (string-ci=? (substring n 0 18) "__recip_version1.0")))
               (loop (cdr l) (cons (car l) acc)))
              (else (loop (cdr l) acc)))))

    (define (msg-recipients msg)
      "Syntax: (msg-recipients msg)
Library: (scm outlook msg)
Description: Returns the recipients as a list of (kind name address):
  kind is the symbol to, cc or bcc, name the display name or #f, address
  the SMTP address where the file has one, else the address as stored.
  When the file has no recipient storages, the To and Cc of the
  transport headers are used.
Example:
  (msg-recipients m) => ((to \"Anna Muster\" \"anna@example.ch\") (cc #f \"b@x.ch\"))"
      (let* ((cfb (msg-cfb msg))
             (recips (recipient-storages msg)))
        (if (null? recips)
            (apply append
                   (map (lambda (kind)
                          (let
                              ((h (assoc (symbol->string kind)
                                         (msg-headers msg))))
                            (if h
                                (map (lambda (p) (list kind (car p) (cdr p)))
                                     (parse-address-list (cdr h)))
                                '())))
                        '(to cc bcc)))
            (map (lambda (st)
                   (let* ((fixed (read-fixed cfb st 8))
                          (prop (lambda (id)
                                  (property cfb st fixed
                                            (msg-codepage msg)
                                            id)))
                          (kind (case (prop #x0C15)
                                  ((2) 'cc)
                                  ((3) 'bcc)
                                  (else 'to)))
                          (name (or (text-or-false (prop #x3001))
                                    (text-or-false (prop #x5FF6))))
                          (stored (text-or-false (prop #x3003)))
                          (smtp (or (let ((a (text-or-false (prop #x39FE))))
                                      (and (smtp? a) a))
                                    (and (smtp? stored) stored)
                                    (header-address msg kind name))))
                     (list kind name (or smtp stored))))
                 recips))))

    ;; The address of name in the To/Cc/Bcc transport header, for
    ;; Exchange recipients stored without one.
    (define (header-address msg kind name)
      (let ((h (assoc (symbol->string kind) (msg-headers msg))))
        (and h name
             (let loop ((l (parse-address-list (cdr h))))
               (cond ((null? l) #f)
                     ((and (caar l) (string-ci=? (caar l) name)) (cdar l))
                     (else (loop (cdr l))))))))

    (define (msg-sent-time msg)
      "Syntax: (msg-sent-time msg)
Library: (scm outlook msg)
Description: Returns when the message was sent (PR_CLIENT_SUBMIT_TIME,
  else the Date header) as Unix seconds, or #f.
Example:
  (msg-sent-time m) => 1796112900"
      (or (let ((t (msg-property msg #x0039))) (and (number? t) t))
          (let ((d (assoc "date" (msg-headers msg))))
            (and d (parse-mail-date (cdr d))))))

    (define (msg-received-time msg)
      "Syntax: (msg-received-time msg)
Library: (scm outlook msg)
Description: Returns when the message was delivered
  (PR_MESSAGE_DELIVERY_TIME) as Unix seconds, or #f.
Example:
  (msg-received-time m) => 1796112905"
      (let ((t (msg-property msg #x0E06))) (and (number? t) t)))

    (define (first-id s)
      (and (string? s)
           (let ((ids (parse-message-ids s))) (and (pair? ids) (car ids)))))

    (define (msg-message-id msg)
      "Syntax: (msg-message-id msg)
Library: (scm outlook msg)
Description: Returns the internet Message-ID without angle brackets, or
  #f.
Example:
  (msg-message-id m) => \"abc123@example.ch\""
      (or (first-id (msg-property msg #x1035))
          (first-id (header msg "message-id"))))

    (define (msg-in-reply-to msg)
      "Syntax: (msg-in-reply-to msg)
Library: (scm outlook msg)
Description: Returns the Message-ID the message replies to, without
  angle brackets, or #f.
Example:
  (msg-in-reply-to m) => \"abc122@example.ch\""
      (or (first-id (msg-property msg #x1042))
          (first-id (header msg "in-reply-to"))))

    (define (msg-references msg)
      "Syntax: (msg-references msg)
Library: (scm outlook msg)
Description: Returns the Message-IDs of the References header (the
  conversation so far, oldest first), as a list.
Example:
  (msg-references m) => (\"a1@example.ch\" \"a2@example.ch\")"
      (let
          ((r (or (let ((p (msg-property msg #x1039))) (and (string? p) p))
                  (header msg "references"))))
        (if r (parse-message-ids r) '())))

    (define (html-property msg)
      (let ((h (msg-property msg #x1013)))
        (cond ((string? h) (and (not (string=? h "")) h))
              ((bytevector? h)
               (and (> (bytevector-length h) 0)
                    (strip-nuls (bytevector->string/charset
                                 h
                                 (let ((cp (msg-property msg #x3FDE)))
                                   (if (number? cp)
                                       (codepage-charset cp)
                                       'auto))))))
              (else #f))))

    (define (rtf-bytes msg)
      (let ((r (msg-property msg #x1009)))
        (and (bytevector? r)
             (>= (bytevector-length r) 16)
             (guard (e (else #f)) (rtf-decompress r)))))

    (define (msg-html msg)
      "Syntax: (msg-html msg)
Library: (scm outlook msg)
Description: Returns the HTML body of the message: PR_HTML, else the
  HTML encapsulated in its compressed RTF, or #f if it has none.
Example:
  (msg-html m) => \"<html>...</html>\""
      (or (html-property msg)
          (let ((rtf (rtf-bytes msg))) (and rtf (rtf-html rtf)))))

    (define (remove-cr s)
      (let ((out (open-output-string)))
        (string-for-each (lambda (c)
                           (unless (char=? c #\return) (write-char c out)))
                         s)
        (get-output-string out)))

    (define (msg-body msg)
      "Syntax: (msg-body msg)
Library: (scm outlook msg)
Description: Returns the text of the message: the plain text body if
  it has one, else its HTML body as text (html->text), else the text of
  its RTF body; \"\" if it has none. Line ends are LF.
Example:
  (msg-body m) => \"Hallo Anna\\n\\nAnbei die Offerte.\""
      (remove-cr (or (let ((b (msg-property msg #x1000)))
                       (and (string? b) (not (string=? b "")) b))
                     (let ((h (html-property msg))) (and h (html->text h)))
                     (let ((rtf (rtf-bytes msg)))
                       (and rtf
                            (let ((h (rtf-html rtf)))
                              (if h (html->text h) (rtf->text rtf)))))
                     "")))

    ;; --- attachments --------------------------------------------------------

    (define (msg-attachments msg)
      "Syntax: (msg-attachments msg)
Library: (scm outlook msg)
Description: Returns the attachments of the message, in order.
Example:
  (map msg-attachment-filename (msg-attachments m)) => (\"Offerte.pdf\")"
      (let ((cfb (msg-cfb msg)))
        (let loop ((l (cfb-children cfb (msg-storage msg)))
                   (acc '()))
          (cond ((null? l) (reverse acc))
                ((let ((n (cfb-entry-name (car l))))
                   (and (>= (string-length n) 19)
                        (string-ci=? (substring n 0 19)
                                     "__attach_version1.0")))
                 (loop (cdr l)
                       (cons (make-msg-attachment msg
                                                  (car l)
                                                  (read-fixed cfb (car l) 8))
                             acc)))
                (else (loop (cdr l) acc))))))

    (define (msg-attachment-filename att)
      "Syntax: (msg-attachment-filename att)
Library: (scm outlook msg)
Description: Returns the file name of the attachment (the long name,
  else the short one, else its display name), or #f.
Example:
  (msg-attachment-filename a) => \"Offerte 2027.pdf\""
      (or (text-or-false (attachment-property att #x3707))
          (text-or-false (attachment-property att #x3704))
          (text-or-false (attachment-property att #x3001))))

    (define (msg-attachment-mime-type att)
      "Syntax: (msg-attachment-mime-type att)
Library: (scm outlook msg)
Description: Returns the MIME type of the attachment, or #f.
Example:
  (msg-attachment-mime-type a) => \"application/pdf\""
      (text-or-false (attachment-property att #x370E)))

    (define (msg-attachment-content-id att)
      "Syntax: (msg-attachment-content-id att)
Library: (scm outlook msg)
Description: Returns the content id of the attachment (what cid: URLs
  in the HTML body refer to), or #f.
Example:
  (msg-attachment-content-id a) => \"image001.png@01DA\""
      (text-or-false (attachment-property att #x3712)))

    (define (msg-attachment-hidden? att)
      "Syntax: (msg-attachment-hidden? att)
Library: (scm outlook msg)
Description: Returns #t if Outlook hides the attachment (an image shown
  inside the body), else #f.
Example:
  (msg-attachment-hidden? a) => #f"
      (eq? (attachment-property att #x7FFE) #t))

    (define (msg-attachment-data att)
      "Syntax: (msg-attachment-data att)
Library: (scm outlook msg)
Description: Returns the contents of a file attachment as a bytevector,
  or #f for an attached message (see msg-attachment-message) or an
  embedded OLE object.
Example:
  (bytevector-length (msg-attachment-data a)) => 48213"
      (let
          ((d (stream-of (msg-cfb (attachment-parent att))
                         (attachment-storage att)
                         #x3701
                         #x0102)))
        (and (bytevector? d) d)))

    (define (msg-attachment-message att)
      "Syntax: (msg-attachment-message att)
Library: (scm outlook msg)
Description: Returns the attached message of an attachment that is an
  Outlook item (a forwarded mail), read as a message, or #f.
Example:
  (msg-subject (msg-attachment-message a)) => \"Vorgeschichte\""
      (let* ((cfb (msg-cfb (attachment-parent att)))
             (e (cfb-child cfb
                           (attachment-storage att)
                           "__substg1.0_3701000D")))
        (and e
             (not (eq? (cfb-entry-type e) 'stream))
             (open-storage cfb e 24))))))
