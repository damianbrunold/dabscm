;; Tests for (scm tnef). The TNEF streams are made here by a small writer
;; (MS-OXTNEF): attributes with level, tag, length, data and checksum,
;; MAPI property lists with fixed, variable, named and object properties.

(import (scheme base)
        (scm bytevector)
        (scm charset)
        (scm test)
        (scm tnef))

(test-runner-factory scm-test-runner)
(test-begin "scm tnef")

;; --- a TNEF writer ------------------------------------------------------------

(define (u16 n)
  (let ((b (make-bytevector 2)))
    (bytevector-u16-set! b 0 n 'little)
    b))
(define (u32 n)
  (let ((b (make-bytevector 4)))
    (bytevector-u32-set! b 0 n 'little)
    b))
(define (cat . bvs) (apply bytevector-append bvs))
(define (pad bv)
  (let ((r (remainder (bytevector-length bv) 4)))
    (if (= r 0) bv (cat bv (make-bytevector (- 4 r) 0)))))
(define (sum bv)
  (let loop ((i 0) (s 0))
    (if (= i (bytevector-length bv))
        (remainder s 65536)
        (loop (+ i 1) (+ s (bytevector-u8-ref bv i))))))

;; level 1 message, 2 attachment; tag = type << 16 | id
(define (attr level tag data)
  (cat (bytevector level)
       (u32 tag)
       (u32 (bytevector-length data))
       data
       (u16 (sum data))))

(define (tnef . attrs)
  (apply cat
         (u32 #x223E9F78)
         (u16 1)
         (attr 1 #x00089006 (u32 #x00010000))
         (attr 1 #x00069007 (cat (u32 1252) (u32 0)))
         attrs))

(define (utf16z s)
  (cat (string->bytevector/charset s "utf-16le") (bytevector 0 0)))
(define (cp1252z s)
  (cat (string->bytevector/charset s "windows-1252") (bytevector 0)))

;; MAPI properties: (type id value) with value a bytevector (variable),
;; or an integer (PT_LONG, PT_BOOLEAN)
(define (props . ps)
  (apply cat
         (u32 (length ps))
         (map (lambda (p)
                (let ((type (car p))
                      (id (cadr p))
                      (v (caddr p)))
                  (cat (u16 type)
                       (u16 id)
                       (if (bytevector? v)
                           (cat (u32 1) (u32 (bytevector-length v)) (pad v))
                           (u32 v)))))
              ps)))

;; a named property, which is skipped
(define named-prop
  (cat (u16 #x001F)
       (u16 #x8005)
       (make-bytevector 16 7)
       (u32 1)
       (u32 8)
       (string->bytevector/charset "Name" "utf-16le")
       (u32 1)
       (u32 4)
       (bytevector 65 0 66 0)))

(define inner
  (tnef (attr 1 #x00069003
              (props (list #x001F #x0037 (utf16z "Vorgeschichte"))
                     (list #x001F #x1000 (utf16z "Die Vorgeschichte."))))))

(define pdf (string->utf8 "%PDF-1.4 Offerte"))

(define message
  (tnef (attr 1 #x00078008 (cp1252z "IPM.Microsoft Mail.Note"))
        (attr 1 #x00018004 (cp1252z "Legacy subject"))
        (attr 1 #x00069003
              (let
                  ((p (props (list #x001F #x0037 (utf16z "Grüße aus Zürich"))
                             (list #x001F #x1000 (utf16z "Grüezi Anna\r\n"))
                             (list #x0003 #x3FDE 65001))))
                ;; three properties and the named one
                (cat (u32 4)
                     (bytevector-copy p 4 (bytevector-length p))
                     named-prop)))
        ;; a file, its long name in the properties, the short one in the title
        (attr 2 #x00069002 (make-bytevector 14 0))
        (attr 2 #x00018010 (cp1252z "OFFERT~1.PDF"))
        (attr 2 #x0006800F pdf)
        (attr 2 #x00069005
              (props (list #x001F #x3707 (utf16z "Offerte für Anna.pdf"))
                     (list #x001E #x370E (cp1252z "application/pdf"))))
        ;; an image shown in the body
        (attr 2 #x00069002 (make-bytevector 14 0))
        (attr 2 #x00018010 (cp1252z "image001.png"))
        (attr 2 #x0006800F (bytevector #x89 #x50 #x4E #x47))
        (attr 2 #x00069005
              (props (list #x000B #x7FFE 1)
                     (list #x001E #x3712 (cp1252z "image001.png@01DA"))))
        ;; an attached Outlook item, as TNEF in an object property
        (attr 2 #x00069002 (make-bytevector 14 0))
        (attr 2 #x00069005
              (props (list #x000D #x3701 (cat (make-bytevector 16 0) inner))
                     (list #x001F #x3001 (utf16z "Vorgeschichte"))))))

(test-group "the message"
  (let ((t (read-tnef message)))
    (test-assert (tnef? t))
    (test-assert (tnef-bytes? message))
    (test-equal "IPM.Microsoft Mail.Note" (tnef-message-class t))
    (test-equal "Grüße aus Zürich" (tnef-subject t))
    (test-equal "Grüezi Anna\r\n" (tnef-body t))
    (test-equal 65001 (tnef-property t #x3FDE))
    (test-equal #f (tnef-property t #x8005))
    (test-equal #f (tnef-html t))
    (test-equal 3 (length (tnef-attachments t)))))

(test-group "attachments"
  (let* ((atts (tnef-attachments (read-tnef message)))
         (a (car atts))
         (b (cadr atts))
         (c (caddr atts)))
    (test-equal "Offerte für Anna.pdf" (tnef-attachment-filename a))
    (test-equal "application/pdf" (tnef-attachment-mime-type a))
    (test-equal pdf (tnef-attachment-data a))
    (test-equal #f (tnef-attachment-hidden? a))
    (test-equal #f (tnef-attachment-message a))
    (test-equal "image001.png" (tnef-attachment-filename b))
    (test-equal #t (tnef-attachment-hidden? b))
    (test-equal "image001.png@01DA" (tnef-attachment-content-id b))
    (test-equal "Vorgeschichte" (tnef-attachment-filename c))
    (test-equal #f (tnef-attachment-data c))
    (let ((m (tnef-attachment-message c)))
      (test-assert (tnef? m))
      (test-equal "Vorgeschichte" (tnef-subject m))
      (test-equal "Die Vorgeschichte." (tnef-body m)))))

(test-group "legacy attributes and compressed RTF"
  (let
      ((t (read-tnef (tnef (attr 1 #x00018004 (cp1252z "Gr\xFC;\xDF;e"))
                           (attr 1 #x0002800C (cp1252z "legacy body"))))))
    (test-equal "Grüße" (tnef-subject t))
    (test-equal "legacy body" (tnef-body t)))
  ;; only an RTF body (stored uncompressed, "MELA"), made from HTML
  (let* ((rtf (string->utf8
               "{\\rtf1\\ansi\\fromhtml1 {\\*\\htmltag <p>}Hallo RTF{\\*\\htmltag </p>}}"))
         (stored (cat (u32 (+ 12 (bytevector-length rtf)))
                      (u32 (bytevector-length rtf))
                      (u32 #x414C454D)
                      (u32 0)
                      rtf))
         (t (read-tnef (tnef (attr 1 #x00069003
                                   (props (list #x0102 #x1009 stored)))))))
    (test-equal "<p>Hallo RTF</p>" (tnef-html t))
    (test-equal "Hallo RTF" (tnef-body t))))

(test-group "broken input"
  (test-error (read-tnef (bytevector 1 2 3 4 5 6)))
  (test-equal #f (tnef-bytes? (bytevector 1 2)))
  ;; cut in the middle of the last attachment: what came before is read
  (let
      ((t (read-tnef (bytevector-copy message 0
                                      (- (bytevector-length message) 40)))))
    (test-equal "Grüße aus Zürich" (tnef-subject t))
    (test-equal "Offerte für Anna.pdf"
                (tnef-attachment-filename (car (tnef-attachments t))))))

(test-end "scm tnef")
