;; (scm tnef) — reading TNEF (MS-OXTNEF): the winmail.dat that Outlook
;; and Exchange attach to mails for other clients, with the real
;; attachments and often the formatted text inside.
;;
;; A TNEF stream is a signature followed by attributes, each tagged with a
;; level (message or attachment), an id and a type, and protected by a
;; checksum. An attachment begins with its attAttachRendData attribute;
;; its name, data and MAPI properties follow. The message's and the
;; attachments' MAPI properties (attMsgProps, attAttachment) carry what
;; the legacy attributes do not: long file names, MIME types, the plain,
;; HTML and compressed RTF bodies. Strings of the legacy attributes are in
;; the stream's code page (attOemCodepage).
(define-library (scm tnef)
  (import (scheme base)
          (scm bytevector)
          (scm charset)
          (scm html parser)
          (scm rtf))
  (export read-tnef
          tnef-attachment-content-id
          tnef-attachment-data
          tnef-attachment-filename
          tnef-attachment-hidden?
          tnef-attachment-message
          tnef-attachment-mime-type
          tnef-attachment?
          tnef-attachments
          tnef-body
          tnef-bytes?
          tnef-html
          tnef-message-class
          tnef-property
          tnef-subject
          tnef?)
  (begin

    (define signature #x223E9F78)

    ;; attribute ids (the low 16 bits of an attribute's tag)
    (define att-subject #x8004)
    (define att-body #x800C)
    (define att-message-class #x8008)
    (define att-attach-data #x800F)
    (define att-attach-title #x8010)
    (define att-attach-rend-data #x9002)
    (define att-msg-props #x9003)
    (define att-attachment #x9005)
    (define att-oem-codepage #x9007)

    (define-record-type tnef
      (make-tnef attributes props codepage attachments)
      tnef?
      (attributes tnef-attributes) ; alist id -> bytes (message level)
      (props tnef-props) ; alist id -> value
      (codepage tnef-codepage)
      (attachments tnef-attachments-list))

    (define-record-type tnef-attachment
      (make-tnef-attachment attributes props codepage)
      tnef-attachment?
      (attributes attachment-attributes)
      (props attachment-props)
      (codepage attachment-codepage))

    (define (u16 bv i) (bytevector-u16-ref bv i 'little))
    (define (u32 bv i) (bytevector-u32-ref bv i 'little))

    (define (tnef-bytes? bv)
      "Syntax: (tnef-bytes? bytevector)
Library: (scm tnef)
Description: Returns #t if bytevector begins with the TNEF signature (as
  a winmail.dat does).
Example:
  (tnef-bytes? (read-file-bytes \"winmail.dat\")) => #t"
      (and (>= (bytevector-length bv) 6) (= (u32 bv 0) signature)))

    ;; --- MAPI properties ------------------------------------------------

    (define (pad4 n) (* 4 (quotient (+ n 3) 4)))

    (define fixed-sizes
      '((#x0002 . 4)
        (#x0003 . 4)
        (#x0004 . 4)
        (#x0005 . 8)
        (#x0006 . 8)
        (#x0007 . 8)
        (#x000A . 4)
        (#x000B . 4)
        (#x0014 . 8)
        (#x0040 . 8)
        (#x0048 . 16)))

    (define (filetime->unix v off)
      (let ((ticks (+ (u32 v off) (* 4294967296 (u32 v (+ off 4))))))
        (and (> ticks 0) (- (quotient ticks 10000000) 11644473600))))

    (define (strip-nuls s)
      (let loop ((n (string-length s)))
        (if (and (> n 0) (char=? (string-ref s (- n 1)) (integer->char 0)))
            (loop (- n 1))
            (substring s 0 n))))

    (define (codepage-charset cp)
      (or (and cp (codepage->charset cp)) "windows-1252"))

    ;; The value of one fixed-size property at off.
    (define (fixed-value bv off type)
      (case type
        ((#x0002) (bytevector-s16-ref bv off 'little))
        ((#x0003) (bytevector-s32-ref bv off 'little))
        ((#x000B) (not (= 0 (u32 bv off))))
        ((#x0014) (+ (u32 bv off) (* 4294967296 (u32 bv (+ off 4)))))
        ((#x0040) (filetime->unix bv off))
        (else (bytevector-copy bv off
                               (+ off (cdr (assv type fixed-sizes)))))))

    (define (variable-value bytes type codepage)
      (case type
        ((#x001F) (strip-nuls (bytevector->string/charset bytes "utf-16le")))
        ((#x001E)
         (strip-nuls (bytevector->string/charset
                      bytes
                      (codepage-charset codepage))))
        ;; an object: a 16-byte interface id, then the object
        ((#x000D)
         (if (> (bytevector-length bytes) 16)
             (cons 'object
                   (bytevector-copy bytes 16 (bytevector-length bytes)))
             #f))
        (else bytes)))

    ;; Parses a MAPI property list: an alist id -> value (the first value
    ;; of a multi-valued property). Named properties are skipped.
    (define (parse-props bv codepage)
      (guard (e (else '()))
        (let ((n (bytevector-length bv)))
          (let loop ((i 0)
                     (off 4)
                     (count (u32 bv 0))
                     (acc '()))
            (if (or (= i count) (> (+ off 4) n))
                (reverse acc)
                (let* ((type (u16 bv off))
                       (id (u16 bv (+ off 2)))
                       (off (+ off 4))
                       ;; named property: GUID, kind, then an id or a name
                       (off (if (>= id #x8000)
                                (let ((kind (u32 bv (+ off 16))))
                                  (if (= kind 0)
                                      (+ off 24)
                                      (+ off 24 (pad4 (u32 bv (+ off 20))))))
                                off))
                       (multi? (not (= 0 (quotient type #x1000))))
                       (base (remainder type #x1000))
                       (fixed (assv base fixed-sizes)))
                  (cond ((and fixed (not multi?))
                         (loop (+ i 1)
                               (+ off (pad4 (cdr fixed)))
                               count
                               (if (< id #x8000)
                                   (cons (cons id (fixed-value bv off base))
                                         acc)
                                   acc)))
                        (fixed (let ((k (u32 bv off)))
                                 (loop (+ i 1)
                                       (+ off 4 (pad4 (* k (cdr fixed))))
                                       count
                                       acc)))
                        (else
                         ;; variable: a count of values, each a length and data
                         (let values-loop
                             ((j 0)
                              (o (+ off 4))
                              (k (u32 bv off))
                              (first #f))
                           (if (= j k)
                               (loop (+ i 1)
                                     o
                                     count
                                     (if
                                      (and first (< id #x8000))
                                      (cons
                                       (cons
                                        id
                                        (variable-value first base codepage))
                                       acc)
                                      acc))
                               (let ((len (u32 bv o)))
                                 (values-loop
                                  (+ j 1)
                                  (+ o 4 (pad4 len))
                                  k
                                  (or first
                                      (bytevector-copy
                                       bv
                                       (+ o 4)
                                       (+ o 4 len)))))))))))))))

    ;; --- the stream -----------------------------------------------------

    (define (read-tnef bv)
      "Syntax: (read-tnef bytevector)
Library: (scm tnef)
Description: Reads the TNEF stream in bytevector (a winmail.dat) and
  returns it: the message's subject, class, bodies and MAPI properties,
  and its attachments. Raises an error if bytevector is not TNEF; a
  stream cut short gives what was read up to there.
Example:
  (map tnef-attachment-filename (tnef-attachments (read-tnef bytes)))
  => (\"Offerte.pdf\" \"Plan.xlsx\")"
      (unless (tnef-bytes? bv) (error "read-tnef: not a TNEF stream"))
      (let ((n (bytevector-length bv)))
        ;; attributes in order: (level id bytes)
        (let loop ((off 6) (acc '()))
          (if (> (+ off 9) n)
              (build (reverse acc))
              (let* ((level (bytevector-u8-ref bv off))
                     (id (remainder (u32 bv (+ off 1)) 65536))
                     (len (u32 bv (+ off 5)))
                     (start (+ off 9))
                     (end (+ start len)))
                (if (> end n)
                    (build (reverse acc))
                    (loop (+ end 2) ; the checksum
                          (cons (list level id (bytevector-copy bv start end))
                                acc))))))))

    (define (build attrs)
      (let* ((cp-attr (let loop ((l attrs))
                        (cond ((null? l) #f)
                              ((= (cadr (car l)) att-oem-codepage)
                               (caddr (car l)))
                              (else (loop (cdr l))))))
             (codepage (and cp-attr
                            (>= (bytevector-length cp-attr) 4)
                            (u32 cp-attr 0))))
        ;; message attributes, and attachments split at attAttachRendData
        (let loop ((l attrs) (msg '()) (current #f) (atts '()))
          (define (close-attachment)
            (if current (cons (reverse current) atts) atts))
          (if (null? l)
              (let ((atts (reverse (close-attachment))))
                (make-tnef (reverse msg)
                           (let
                               ((p (assv att-msg-props
                                         (map cdr (reverse msg)))))
                             (if p (parse-props (cadr p) codepage) '()))
                           codepage
                           (map (lambda (a)
                                  (make-tnef-attachment
                                   (map cdr a)
                                   (let
                                       ((p (assv att-attachment (map cdr a))))
                                     (if p
                                         (parse-props (cadr p) codepage)
                                         '()))
                                   codepage))
                                atts)))
              (let ((a (car l)))
                (cond ((= (car a) 1) (loop (cdr l) (cons a msg) current atts))
                      ((= (cadr a) att-attach-rend-data)
                       (loop (cdr l) msg (list a) (close-attachment)))
                      (current (loop (cdr l) msg (cons a current) atts))
                      (else (loop (cdr l) msg (list a) atts))))))))

    (define (attr-bytes attributes id)
      (let
          ((p (assv id
                    (map (lambda (a) (if (= (length a) 3) (cdr a) a))
                         attributes))))
        (and p (cadr p))))

    (define (attr-string attributes id codepage)
      (let ((b (attr-bytes attributes id)))
        (and b
             (let
                 ((s (strip-nuls (bytevector->string/charset
                                  b
                                  (codepage-charset codepage)))))
               (and (not (string=? s "")) s)))))

    (define (text-or-false x) (and (string? x) (not (string=? x "")) x))

    ;; --- the message ----------------------------------------------------

    (define (tnef-property t id)
      "Syntax: (tnef-property tnef id)
Library: (scm tnef)
Description: Returns the MAPI property id of the message (as
  msg-property of (scm outlook msg) does: a string, bytevector, number,
  Unix seconds or boolean), or #f.
Example:
  (tnef-property t #x0037) => \"Offerte\""
      (let ((p (assv id (tnef-props t)))) (and p (cdr p))))

    (define (tnef-subject t)
      "Syntax: (tnef-subject tnef)
Library: (scm tnef)
Description: Returns the subject of the message, or #f.
Example:
  (tnef-subject t) => \"Offerte\""
      (or (text-or-false (tnef-property t #x0037))
          (attr-string (tnef-attributes t) att-subject (tnef-codepage t))))

    (define (tnef-message-class t)
      "Syntax: (tnef-message-class tnef)
Library: (scm tnef)
Description: Returns the message class (such as \"IPM.Note\"), or #f.
Example:
  (tnef-message-class t) => \"IPM.Microsoft Mail.Note\""
      (or (text-or-false (tnef-property t #x001A))
          (attr-string (tnef-attributes t)
                       att-message-class
                       (tnef-codepage t))))

    (define (rtf-of t)
      (let ((r (tnef-property t #x1009)))
        (and (bytevector? r)
             (>= (bytevector-length r) 16)
             (guard (e (else #f)) (rtf-decompress r)))))

    (define (tnef-html t)
      "Syntax: (tnef-html tnef)
Library: (scm tnef)
Description: Returns the HTML body of the message: PR_HTML, else the
  HTML encapsulated in its compressed RTF, or #f.
Example:
  (tnef-html t) => \"<html>...</html>\""
      (let ((h (tnef-property t #x1013)))
        (cond ((text-or-false h) h)
              ((and (bytevector? h) (> (bytevector-length h) 0))
               (bytevector->string/charset h 'auto))
              (else (let ((rtf (rtf-of t))) (and rtf (rtf-html rtf)))))))

    (define (tnef-body t)
      "Syntax: (tnef-body tnef)
Library: (scm tnef)
Description: Returns the text of the message: its plain body, else its
  HTML body as text, else the text of its compressed RTF body, else the
  legacy attBody; \"\" if it has none.
Example:
  (tnef-body t) => \"Grüezi Anna\\n\\nAnbei ...\""
      (or (text-or-false (tnef-property t #x1000))
          (let ((h (tnef-html t))) (and h (html->text h)))
          (let ((rtf (rtf-of t))) (and rtf (rtf->text rtf)))
          (attr-string (tnef-attributes t) att-body (tnef-codepage t))
          ""))

    (define (tnef-attachments t)
      "Syntax: (tnef-attachments tnef)
Library: (scm tnef)
Description: Returns the attachments of the message, in order.
Example:
  (map tnef-attachment-filename (tnef-attachments t)) => (\"Offerte.pdf\")"
      (tnef-attachments-list t))

    ;; --- attachments ----------------------------------------------------

    (define (aprop a id)
      (let ((p (assv id (attachment-props a)))) (and p (cdr p))))

    (define (tnef-attachment-filename a)
      "Syntax: (tnef-attachment-filename attachment)
Library: (scm tnef)
Description: Returns the file name of the attachment: the long name from
  its properties, else the short one, else its title; or #f.
Example:
  (tnef-attachment-filename a) => \"Offerte 2027.pdf\""
      (or (text-or-false (aprop a #x3707))
          (text-or-false (aprop a #x3704))
          (attr-string (attachment-attributes a)
                       att-attach-title
                       (attachment-codepage a))
          (text-or-false (aprop a #x3001))))

    (define (tnef-attachment-mime-type a)
      "Syntax: (tnef-attachment-mime-type attachment)
Library: (scm tnef)
Description: Returns the MIME type of the attachment, or #f.
Example:
  (tnef-attachment-mime-type a) => \"application/pdf\""
      (text-or-false (aprop a #x370E)))

    (define (tnef-attachment-content-id a)
      "Syntax: (tnef-attachment-content-id attachment)
Library: (scm tnef)
Description: Returns the content id of the attachment (an image shown in
  the HTML body), or #f.
Example:
  (tnef-attachment-content-id a) => \"image001.png@01DA\""
      (text-or-false (aprop a #x3712)))

    (define (tnef-attachment-hidden? a)
      "Syntax: (tnef-attachment-hidden? attachment)
Library: (scm tnef)
Description: Returns #t if Outlook hides the attachment (an image shown
  inside the body), else #f.
Example:
  (tnef-attachment-hidden? a) => #f"
      (eq? (aprop a #x7FFE) #t))

    (define (tnef-attachment-data a)
      "Syntax: (tnef-attachment-data attachment)
Library: (scm tnef)
Description: Returns the contents of the attachment as a bytevector
  (attAttachData, else PR_ATTACH_DATA_BIN), or #f for an attached
  message (see tnef-attachment-message).
Example:
  (bytevector-length (tnef-attachment-data a)) => 48213"
      (or (attr-bytes (attachment-attributes a) att-attach-data)
          (let ((d (aprop a #x3701))) (and (bytevector? d) d))))

    (define (tnef-attachment-message a)
      "Syntax: (tnef-attachment-message attachment)
Library: (scm tnef)
Description: Returns the attached message of an attachment that is an
  Outlook item stored as TNEF, read as a tnef, or #f.
Example:
  (tnef-subject (tnef-attachment-message a)) => \"Vorgeschichte\""
      (let ((d (aprop a #x3701)))
        (and (pair? d)
             (eq? (car d) 'object)
             (tnef-bytes? (cdr d))
             (guard (e (else #f)) (read-tnef (cdr d))))))))
