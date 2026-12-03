;; Tests for (scm cfb) and (scm outlook msg). The compound files are made
;; here, by a small writer of version 3 files (512-byte sectors, streams
;; below 4096 bytes in the mini stream), so that no Outlook file has to
;; be shipped.

(import (scheme base)
        (scheme char)
        (scheme file)
        (scm bytevector)
        (scm cfb)
        (scm charset)
        (scm fs)
        (scm outlook msg)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm outlook msg")

;; --- a compound file writer -------------------------------------------------

;; tree: a list of nodes; a node is (name . bytevector) for a stream or
;; (name node ...) for a storage.
(define end-of-chain #xFFFFFFFE)
(define free-sector #xFFFFFFFF)

(define (cfb-bytes tree)
  ;; entries in preorder: #(name type data child-ids)
  (define entries '())
  (define (add! name type data)
    (let ((e (vector name type data '())))
      (set! entries (append entries (list e)))
      (- (length entries) 1)))
  (define (entry id) (list-ref entries id))
  (define (add-children! parent nodes)
    (vector-set! (entry parent)
                 3
                 (map (lambda (node)
                        (if (bytevector? (cdr node))
                            (add! (car node) 2 (cdr node))
                            (let ((id (add! (car node) 1 #f)))
                              (add-children! id (cdr node))
                              id)))
                      nodes)))
  (define (ceil-div a b) (quotient (+ a b -1) b))
  (define (u32! bv off v) (bytevector-u32-set! bv off v 'little))
  (add! "Root Entry" 5 #f)
  (add-children! 0 tree)
  (let* ((n (length entries))
         (streams (let loop ((i 0) (acc '()))
                    (if (= i n)
                        (reverse acc)
                        (loop (+ i 1)
                              (if (= (vector-ref (entry i) 1) 2)
                                  (cons i acc)
                                  acc)))))
         (small? (lambda (i)
                   (< (bytevector-length (vector-ref (entry i) 2)) 4096)))
         ;; the mini stream: small streams, each padded to 64 bytes
         (mini-starts '())
         (mini (let ((out (open-output-bytevector)))
                 (let loop ((l streams) (pos 0))
                   (unless (null? l)
                     (if (small? (car l))
                         (let* ((d (vector-ref (entry (car l)) 2))
                                (k (ceil-div (bytevector-length d) 64)))
                           (set! mini-starts
                                 (cons (cons (car l) (cons pos k))
                                       mini-starts))
                           (write-bytevector d out)
                           (write-bytevector
                            (make-bytevector
                             (- (* 64 k) (bytevector-length d))
                             0)
                            out)
                           (loop (cdr l) (+ pos k)))
                         (loop (cdr l) pos))))
                 (get-output-bytevector out)))
         (nmini (quotient (bytevector-length mini) 64))
         (dir-sectors (ceil-div (* n 128) 512))
         (minifat-sectors (ceil-div (* 4 nmini) 512))
         (mini-sectors (ceil-div (bytevector-length mini) 512))
         (big (let loop ((l streams) (acc '()))
                (cond ((null? l) (reverse acc))
                      ((small? (car l)) (loop (cdr l) acc))
                      (else (loop (cdr l) (cons (car l) acc))))))
         (big-sectors (map (lambda (i)
                             (ceil-div (bytevector-length
                                        (vector-ref (entry i) 2))
                                       512))
                           big))
         (s (+ dir-sectors minifat-sectors mini-sectors
               (apply + big-sectors)))
         (nfat (let loop ((f 1))
                 (if (>= (* 128 f) (+ s f)) f (loop (+ f 1)))))
         (total (+ nfat s))
         (fat (make-vector (* 128 nfat) free-sector))
         (dir-start nfat)
         (minifat-start (+ dir-start dir-sectors))
         (mini-start (+ minifat-start minifat-sectors))
         (big-starts (let loop ((l big-sectors)
                                (pos (+ mini-start mini-sectors))
                                (acc '()))
                       (if (null? l)
                           (reverse acc)
                           (loop (cdr l) (+ pos (car l)) (cons pos acc)))))
         (out (make-bytevector (* 512 (+ 1 total)) 0)))
    (define (chain! start count)
      (do ((k 0 (+ k 1))) ((= k count))
        (vector-set! fat
                     (+ start k)
                     (if (= k (- count 1)) end-of-chain (+ start k 1)))))
    (define (sector-off s) (* 512 (+ s 1)))
    (do ((k 0 (+ k 1))) ((= k nfat)) (vector-set! fat k #xFFFFFFFD))
    (chain! dir-start dir-sectors)
    (chain! minifat-start minifat-sectors)
    (chain! mini-start mini-sectors)
    (for-each chain! big-starts big-sectors)
    ;; header
    (bytevector-copy! out 0 #u8(#xD0 #xCF #x11 #xE0 #xA1 #xB1 #x1A #xE1))
    (bytevector-u16-set! out #x18 #x3E 'little)
    (bytevector-u16-set! out #x1A 3 'little)
    (bytevector-u16-set! out #x1C #xFFFE 'little)
    (bytevector-u16-set! out #x1E 9 'little)
    (bytevector-u16-set! out #x20 6 'little)
    (u32! out #x2C nfat)
    (u32! out #x30 dir-start)
    (u32! out #x38 4096)
    (u32! out #x3C (if (> nmini 0) minifat-start end-of-chain))
    (u32! out #x40 minifat-sectors)
    (u32! out #x44 end-of-chain)
    (do ((k 0 (+ k 1))) ((= k 109))
      (u32! out (+ #x4C (* 4 k)) (if (< k nfat) k free-sector)))
    ;; FAT
    (do ((k 0 (+ k 1))) ((= k (vector-length fat)))
      (u32! out (+ (sector-off 0) (* 4 k)) (vector-ref fat k)))
    ;; directory
    (do ((i 0 (+ i 1))) ((= i (* dir-sectors 4)))
      (let ((off (+ (sector-off dir-start) (* 128 i))))
        (u32! out (+ off #x44) free-sector)
        (u32! out (+ off #x48) free-sector)
        (u32! out (+ off #x4C) free-sector)
        (when (< i n)
          (let* ((e (entry i))
                 (name (string->bytevector/charset (vector-ref e 0)
                                                   "utf-16le"))
                 (kids (vector-ref e 3)))
            (bytevector-copy! out off name)
            (bytevector-u16-set! out
                                 (+ off #x40)
                                 (+ 2 (bytevector-length name))
                                 'little)
            (bytevector-u8-set! out (+ off #x42) (vector-ref e 1))
            (bytevector-u8-set! out (+ off #x43) 1)
            (when (pair? kids) (u32! out (+ off #x4C) (car kids)))
            (cond ((= (vector-ref e 1) 5)
                   (u32! out
                         (+ off #x74)
                         (if (> nmini 0) mini-start end-of-chain))
                   (u32! out (+ off #x78) (bytevector-length mini)))
                  ((= (vector-ref e 1) 2)
                   (let ((m (assv i mini-starts)))
                     (u32! out
                           (+ off #x74)
                           (if m
                               (cadr m)
                               (let loop ((b big) (st big-starts))
                                 (if (= (car b) i)
                                     (car st)
                                     (loop (cdr b) (cdr st))))))
                     (u32! out
                           (+ off #x78)
                           (bytevector-length (vector-ref e 2)))))
                  (else (u32! out (+ off #x74) 0)))))))
    ;; siblings as a chain to the right, in list order
    (do ((i 0 (+ i 1))) ((= i n))
      (let loop ((kids (vector-ref (entry i) 3)))
        (when (and (pair? kids) (pair? (cdr kids)))
          (u32! out
                (+ (sector-off dir-start) (* 128 (car kids)) #x48)
                (cadr kids))
          (loop (cdr kids)))))
    ;; mini FAT and mini stream
    (for-each (lambda (m)
                (let ((start (cadr m))
                      (k (cddr m)))
                  (do ((j 0 (+ j 1))) ((= j k))
                    (u32! out
                          (+ (sector-off minifat-start) (* 4 (+ start j)))
                          (if (= j (- k 1)) end-of-chain (+ start j 1))))))
              mini-starts)
    (do ((j nmini (+ j 1))) ((= j (* 128 minifat-sectors)))
      (u32! out (+ (sector-off minifat-start) (* 4 j)) free-sector))
    (bytevector-copy! out (sector-off mini-start) mini)
    ;; big streams
    (for-each (lambda (i st)
                (bytevector-copy! out
                                  (sector-off st)
                                  (vector-ref (entry i) 2)))
              big
              big-starts)
    out))

;; --- MAPI properties --------------------------------------------------------

(define (utf16 s) (string->bytevector/charset s "utf-16le"))
(define (hex4 n)
  (let ((s (string-upcase (number->string n 16))))
    (string-append (make-string (- 4 (string-length s)) #\0) s)))
(define (prop id type data)
  (cons (string-append "__substg1.0_" (hex4 id) (hex4 type)) data))
(define (text id s) (prop id #x001F (utf16 s)))

;; __properties_version1.0: a header, then 16-byte entries
(define (fixed-props header-size props)
  (let ((bv (make-bytevector (+ header-size (* 16 (length props))) 0)))
    (let loop ((l props) (off header-size))
      (if (null? l)
          (cons "__properties_version1.0" bv)
          (let ((id (caar l))
                (type (cadr (car l)))
                (v (caddr (car l))))
            (bytevector-u32-set! bv off (+ (* id 65536) type) 'little)
            (bytevector-u32-set! bv (+ off 4) 6 'little)
            (if (= type #x0040)
                (let ((ticks (* 10000000 (+ v 11644473600))))
                  (bytevector-u32-set! bv
                                       (+ off 8)
                                       (remainder ticks 4294967296)
                                       'little)
                  (bytevector-u32-set! bv
                                       (+ off 12)
                                       (quotient ticks 4294967296)
                                       'little))
                (bytevector-u32-set! bv (+ off 8) v 'little))
            (loop (cdr l) (+ off 16)))))))

(define hello-rtf ; MS-OXRTFCP 3.1.1
  (bytevector #x2d #x00 #x00 #x00 #x2b #x00 #x00 #x00 #x4c #x5a #x46 #x75 #xf1
              #xc5 #xc7 #xa7 #x03 #x00 #x0a #x00 #x72 #x63 #x70 #x67 #x31 #x32
              #x35 #x42 #x32 #x0a #xf3 #x20 #x68 #x65 #x6c #x09 #x00 #x20 #x62
              #x77 #x05 #xb0 #x6c #x64 #x7d #x0a #x80 #x0f #xa0))

(define pdf-bytes
  (let ((bv (make-bytevector 5000 0)))
    (do ((i 0 (+ i 1))) ((= i 5000) bv)
      (bytevector-u8-set! bv i (remainder (* i 7) 256)))))

(define message
  (list (text #x001A "IPM.Note")
        (text #x0037 "Grüße aus Zürich")
        ;; an ANSI string in the message's code page
        (prop #x0C1A #x001E
              (string->bytevector/charset "Jürg Müller" "windows-1252"))
        (text #x0C1F "/O=FIRMA/OU=EXCHANGE/CN=RECIPIENTS/CN=JMUELLER")
        (text #x5D01 "juerg.mueller@example.ch")
        (text #x1035 "<abc@example.ch>")
        (text #x1042 "<prev@example.ch>")
        (text #x1039 "<first@example.ch> <prev@example.ch>")
        (text #x007D
              "Received: from mx\r\nDate: Tue, 1 Dec 2026 09:15:00 +0100\r\n")
        ;; no plain text body: the compressed RTF is read
        (prop #x1009 #x0102 hello-rtf)
        (fixed-props 32
                     `((#x0039 #x0040 1796112900)
                       (#x0E06 #x0040 1796112905)
                       (#x3FFD #x0003 1252)))
        (list "__recip_version1.0_#00000000"
              (text #x3001 "Anna Muster")
              (text #x3003 "/O=FIRMA/OU=EXCHANGE/CN=RECIPIENTS/CN=AMUSTER")
              (text #x39FE "anna@example.ch")
              (fixed-props 8 '((#x0C15 #x0003 1))))
        (list "__recip_version1.0_#00000001"
              (text #x3001 "Bob")
              (text #x3003 "bob@example.ch")
              (fixed-props 8 '((#x0C15 #x0003 2))))
        (list "__attach_version1.0_#00000000"
              (text #x3707 "Offerte 2027.pdf")
              (text #x370E "application/pdf")
              (prop #x3701 #x0102 pdf-bytes)
              (fixed-props 8 '((#x3705 #x0003 1))))
        (list "__attach_version1.0_#00000001"
              (text #x3001 "Vorgeschichte")
              (list "__substg1.0_3701000D"
                    (text #x001A "IPM.Note")
                    (text #x0037 "Vorgeschichte")
                    (text #x1000 "Die Vorgeschichte.\r\n")
                    (text #x0C1A "Eva Ernst")
                    (text #x0C1F "eva@example.ch")
                    (fixed-props 24 '()))
              (fixed-props 8 '((#x3705 #x0003 5))))))

(define dir (mktempdir '(prefix . "scm-msg-test")))
(define path (string-append dir "/test.msg"))
(let ((p (open-binary-output-file path)))
  (write-bytevector (cfb-bytes message) p)
  (close-port p))

(test-group "cfb"
  (test-assert (cfb-file? path))
  (let* ((c (open-cfb path))
         (root (cfb-root c)))
    (test-equal 'root (cfb-entry-type root))
    (test-equal 15 (length (cfb-children c root)))
    (test-equal "__substg1.0_001A001F"
                (cfb-entry-name (car (cfb-children c root))))
    (test-equal 'storage
                (cfb-entry-type (cfb-ref c "__recip_version1.0_#00000000")))
    ;; a small stream from the mini stream, a large one from sectors
    (test-equal (utf16 "IPM.Note")
                (cfb-read-stream c (cfb-ref c "__substg1.0_001a001f")))
    (test-equal pdf-bytes
                (cfb-read-stream c
                                 (cfb-ref c
                                          "__attach_version1.0_#00000000/__substg1.0_37010102")))
    (test-equal 5000
                (cfb-entry-size (cfb-ref c
                                         "__attach_version1.0_#00000000/__substg1.0_37010102")))
    (test-equal #f (cfb-ref c "nothing/here"))
    (let ((paths '()))
      (cfb-walk (lambda (p e) (set! paths (cons p paths))) c)
      (test-equal 35 (length paths))
      (test-assert (member
                    "__attach_version1.0_#00000001/__substg1.0_3701000D/__substg1.0_0037001F"
                    paths)))
    ;; the same from a bytevector
    (test-equal 15
                (length (cfb-children (open-cfb (cfb-bytes message))
                                      (cfb-root
                                       (open-cfb (cfb-bytes message))))))))

(test-group "not a compound file"
  (test-error (open-cfb (bytevector 1 2 3)))
  (test-error (open-cfb (make-bytevector 600 0)))
  (let ((p (string-append dir "/x.txt")))
    (call-with-output-file p (lambda (o) (write-string "hello" o)))
    (test-equal #f (cfb-file? p))
    (test-equal #f (msg-file? p))))

(test-group "msg"
  (let ((m (read-msg path)))
    (test-assert (msg-file? path))
    (test-equal "IPM.Note" (msg-class m))
    (test-equal "Grüße aus Zürich" (msg-subject m))
    ;; the ANSI name in windows-1252, the SMTP address of the Exchange sender
    (test-equal '("Jürg Müller" . "juerg.mueller@example.ch") (msg-sender m))
    (test-equal '((to "Anna Muster" "anna@example.ch")
                  (cc "Bob" "bob@example.ch"))
                (msg-recipients m))
    (test-equal 1796112900 (msg-sent-time m))
    (test-equal 1796112905 (msg-received-time m))
    (test-equal "abc@example.ch" (msg-message-id m))
    (test-equal "prev@example.ch" (msg-in-reply-to m))
    (test-equal '("first@example.ch" "prev@example.ch") (msg-references m))
    (test-equal '(("received" . "from mx")
                  ("date" . "Tue, 1 Dec 2026 09:15:00 +0100"))
                (msg-headers m))
    (test-equal "hello world" (msg-body m))
    (test-equal #f (msg-html m))
    (test-equal 1252 (msg-property m #x3FFD))
    (test-equal #f (msg-property m #x0E1D))
    (let ((atts (msg-attachments m)))
      (test-equal 2 (length atts))
      (test-equal "Offerte 2027.pdf" (msg-attachment-filename (car atts)))
      (test-equal "application/pdf" (msg-attachment-mime-type (car atts)))
      (test-equal pdf-bytes (msg-attachment-data (car atts)))
      (test-equal #f (msg-attachment-message (car atts)))
      (test-equal #f (msg-attachment-hidden? (car atts)))
      (test-equal #f (msg-attachment-data (cadr atts)))
      (let ((inner (msg-attachment-message (cadr atts))))
        (test-assert (msg? inner))
        (test-equal "Vorgeschichte" (msg-subject inner))
        (test-equal "Die Vorgeschichte.\n" (msg-body inner))
        (test-equal '("Eva Ernst" . "eva@example.ch") (msg-sender inner))
        (test-equal '() (msg-recipients inner))
        (test-equal '() (msg-attachments inner))))))

(delete-file path)
(delete-directory dir)

(test-end "scm outlook msg")
