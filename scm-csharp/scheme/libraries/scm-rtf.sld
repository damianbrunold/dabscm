;; (scm rtf) — reading RTF: its text, the HTML that Outlook wraps in RTF,
;; and the compressed RTF of Outlook (.msg) bodies.
;;
;; rtf->text turns an RTF document into plain text: paragraphs and line
;; breaks become newlines, \'xx and \uN characters are decoded (with the
;; document's \ansicpg code page), and destinations that hold no text
;; (font and colour tables, style sheets, pictures, embedded objects,
;; document info, field instructions ...) are left out. It is meant for
;; reading and indexing, not for keeping the layout.
;;
;; rtf-html recovers the HTML of RTF that was made from HTML (\fromhtml1,
;; MS-OXRTFEX), as Outlook stores HTML mail. rtf-decompress unpacks the
;; compressed RTF format of MS-OXRTFCP (LZFu).
(define-library (scm rtf)
  (import (scheme base)
          (scm bytevector)
          (scm charset))
  (export rtf->text
          rtf-decompress
          rtf-html)
  (begin

    ;; --- compressed RTF (MS-OXRTFCP) ----------------------------------

    (define prebuffer
      (string-append
       "{\\rtf1\\ansi\\mac\\deff0\\deftab720{\\fonttbl;}{\\f0\\fnil \\froman "
       "\\fswiss \\fmodern \\fscript \\fdecor MS Sans SerifSymbolArialTimes New "
       "RomanCourier{\\colortbl\\red0\\green0\\blue0\r\n\\par "
       "\\pard\\plain\\f0\\fs20\\b\\i\\u\\tab\\tx"))

    (define (rtf-decompress bv)
      "Syntax: (rtf-decompress bytevector)
Library: (scm rtf)
Description: Unpacks compressed RTF (the PR_RTF_COMPRESSED property of
  Outlook messages, MS-OXRTFCP) and returns the RTF as a bytevector. Both
  the compressed (LZFu) and the uncompressed (MELA) form are read.
  Raises an error on other input.
Example:
  (rtf->text (rtf-decompress (msg-property msg #x1009)))"
      (when (< (bytevector-length bv) 16) (error "rtf-decompress: too short"))
      (let* ((comp-size (bytevector-u32-ref bv 0 'little))
             (raw-size (bytevector-u32-ref bv 4 'little))
             (type (bytevector-u32-ref bv 8 'little))
             (end (min (bytevector-length bv) (+ 4 comp-size))))
        (cond ((= type #x414C454D) ; "MELA": stored as it is
               (bytevector-copy bv 16
                                (min (bytevector-length bv) (+ 16 raw-size))))
              ((= type #x75465A4C) ; "LZFu"
               (let ((dict (make-bytevector 4096 0))
                     (out (make-bytevector raw-size 0))
                     (pre (string->utf8 prebuffer)))
                 (bytevector-copy! dict 0 pre)
                 (let loop ((i 16)
                            (wpos (bytevector-length pre))
                            (o 0))
                   (if (or (>= i end) (>= o raw-size))
                       (if (= o raw-size) out (bytevector-copy out 0 o))
                       (let ((control (bytevector-u8-ref bv i)))
                         (let bits ((bit 0)
                                    (i (+ i 1))
                                    (wpos wpos)
                                    (o o))
                           (cond ((or (= bit 8) (>= i end) (>= o raw-size))
                                  (loop i wpos o))
                                 ((= 0
                                     (remainder
                                      (quotient control (expt 2 bit))
                                      2))
                                  ;; a literal byte
                                  (let ((b (bytevector-u8-ref bv i)))
                                    (bytevector-u8-set! out o b)
                                    (bytevector-u8-set! dict wpos b)
                                    (bits (+ bit 1)
                                          (+ i 1)
                                          (remainder (+ wpos 1) 4096)
                                          (+ o 1))))
                                 ((>= (+ i 1) end) (loop end wpos o))
                                 (else
                                  ;; a reference: 12 bits offset, 4 bits length - 2
                                  (let*
                                      ((word
                                        (+ (* 256 (bytevector-u8-ref bv i))
                                           (bytevector-u8-ref bv (+ i 1))))
                                       (offset (quotient word 16))
                                       (len (+ 2 (remainder word 16))))
                                    (if
                                     (= offset wpos)
                                     ;; the end marker
                                     (if (= o raw-size)
                                         out
                                         (bytevector-copy out 0 o))
                                     (let copy ((k 0) (wpos wpos) (o o))
                                       (if
                                        (or (= k len) (>= o raw-size))
                                        (bits (+ bit 1) (+ i 2) wpos o)
                                        (let
                                            ((b
                                              (bytevector-u8-ref
                                               dict
                                               (remainder (+ offset k)
                                                          4096))))
                                          (bytevector-u8-set! out o b)
                                          (bytevector-u8-set! dict wpos b)
                                          (copy (+ k 1)
                                                (remainder (+ wpos 1) 4096)
                                                (+ o 1)))))))))))))))
              (else (error "rtf-decompress: not compressed RTF")))))

    ;; --- the RTF reader -----------------------------------------------

    ;; destinations whose text is not part of the document's text
    (define skipped-destinations
      '("fonttbl" "colortbl" "stylesheet" "info" "pict" "object" "header"
        "headerl" "headerr" "headerf" "footer" "footerl" "footerr" "footerf"
        "fldinst" "themedata" "colorschememapping" "datastore" "latentstyles"
        "listtable" "listoverridetable" "rsidtbl" "generator" "xmlnstbl"
        "mmathPr" "pgdsctbl" "filetbl" "revtbl" "bkmkstart" "bkmkend" "xe"
        "tc" "pntext" "pntxta" "pntxtb" "listtext" "objdata" "blipuid"
        "userprops" "docvar" "nonshppict" "wgrffmtfilter" "fchars" "lchars"
        "author" "operator" "title" "subject" "keywords" "comment" "doccomm"))

    (define symbol-words
      `(("emdash" . ,(integer->char #x2014))
        ("endash" . ,(integer->char #x2013))
        ("bullet" . ,(integer->char #x2022))
        ("lquote" . ,(integer->char #x2018))
        ("rquote" . ,(integer->char #x2019))
        ("ldblquote" . ,(integer->char #x201C))
        ("rdblquote" . ,(integer->char #x201D))
        ("emspace" . #\space)
        ("enspace" . #\space)
        ("qmspace" . #\space)))

    (define (->bytes x) (if (string? x) (string->utf8 x) x))

    (define (letter? b)
      (or (and (>= b 97) (<= b 122)) (and (>= b 65) (<= b 90))))
    (define (digit? b) (and (>= b 48) (<= b 57)))

    (define (hex-value b)
      (cond ((digit? b) (- b 48))
            ((and (>= b 97) (<= b 102)) (- b 87))
            ((and (>= b 65) (<= b 70)) (- b 55))
            (else #f)))

    ;; Walks the RTF in bv and returns (values text html?): with html-mode
    ;; #t, the de-encapsulated HTML of \fromhtml1 RTF, else the text.
    (define (walk bv html-mode)
      (let ((n (bytevector-length bv))
            (out (open-output-string))
            (pending (open-output-bytevector)) ; \'xx bytes not yet decoded
            (charset "windows-1252")
            (fromhtml? #f))
        (define (flush-bytes!)
          (let ((b (get-output-bytevector pending)))
            (when (> (bytevector-length b) 0)
              (write-string (bytevector->string/charset b charset) out)
              (set! pending (open-output-bytevector)))))
        (define (emit-string s)
          (flush-bytes!)
          (write-string s out))
        (define (emit-char c)
          (flush-bytes!)
          (write-char c out))
        ;; \uN is 16 bits: surrogate halves (rare in mail) become U+FFFD
        (define (emit-code-point cp)
          (emit-char (integer->char (if (and (>= cp #xD800) (< cp #xE000))
                                        #xFFFD
                                        cp))))
        ;; state per group: skip? uc htmlrtf? htmltag?
        (let loop
            ((i 0)
             (skip? #f)
             (uc 1)
             (htmlrtf? #f)
             (htmltag? #f)
             (stack '())
             (group-start? #f)
             (to-skip 0))
          (define (visible?)
            (and (not skip?) (if html-mode (or htmltag? (not htmlrtf?)) #t)))
          (if (>= i n)
              (begin
                (flush-bytes!)
                (values (get-output-string out) fromhtml?))
              (let ((b (bytevector-u8-ref bv i)))
                (cond ((= b 123) ; {
                       (loop (+ i 1)
                             skip?
                             uc
                             htmlrtf?
                             htmltag?
                             (cons (list skip? uc htmlrtf? htmltag?) stack)
                             #t
                             0))
                      ((= b 125) ; }
                       (if (null? stack)
                           (loop (+ i 1)
                                 skip?
                                 uc
                                 htmlrtf?
                                 htmltag?
                                 stack
                                 #f
                                 0)
                           (let ((s (car stack)))
                             (loop (+ i 1)
                                   (car s)
                                   (cadr s)
                                   (caddr s)
                                   (cadddr s)
                                   (cdr stack)
                                   #f
                                   0))))
                      ((= b 92) ; backslash
                       (let
                           ((c (if (< (+ i 1) n)
                                   (bytevector-u8-ref bv (+ i 1))
                                   0)))
                         (cond ((letter? c)
                                ;; a control word with an optional number
                                (let* ((wend
                                        (let scan ((j (+ i 1)))
                                          (if
                                           (and
                                            (< j n)
                                            (letter?
                                             (bytevector-u8-ref bv j)))
                                           (scan (+ j 1))
                                           j)))
                                       (word
                                        (utf8->string
                                         (bytevector-copy bv (+ i 1) wend)))
                                       (neg?
                                        (and
                                         (< wend n)
                                         (= (bytevector-u8-ref bv wend) 45)))
                                       (nstart (if neg? (+ wend 1) wend))
                                       (nend
                                        (let scan ((j nstart))
                                          (if
                                           (and
                                            (< j n)
                                            (digit? (bytevector-u8-ref bv j)))
                                           (scan (+ j 1))
                                           j)))
                                       (param
                                        (and
                                         (> nend nstart)
                                         (let
                                             ((v
                                               (string->number
                                                (utf8->string
                                                 (bytevector-copy bv nstart
                                                                  nend)))))
                                           (if neg? (- v) v))))
                                       (next
                                        (if
                                         (and
                                          (< nend n)
                                          (= (bytevector-u8-ref bv nend) 32))
                                         (+ nend 1)
                                         nend)))
                                  (cond
                                   ((> to-skip 0)
                                    ;; a character after \uN counts as one
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack
                                          #f
                                          (- to-skip 1)))
                                   ((and group-start?
                                         (member word skipped-destinations))
                                    (loop next #t uc htmlrtf? htmltag? stack
                                          #f 0))
                                   ((string=? word "fromhtml")
                                    (set! fromhtml? #t)
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f 0))
                                   ((string=? word "ansicpg")
                                    (let
                                        ((cs
                                          (and param
                                               (codepage->charset param))))
                                      (when cs (set! charset cs)))
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f 0))
                                   ((string=? word "htmlrtf")
                                    (loop next skip? uc
                                          (not (eqv? param 0))
                                          htmltag?
                                          stack
                                          #f
                                          0))
                                   ((string=? word "htmltag")
                                    (loop next
                                          (if html-mode skip? #t)
                                          uc
                                          htmlrtf?
                                          #t
                                          stack
                                          #f
                                          0))
                                   ((string=? word "uc")
                                    (loop next skip?
                                          (or param 1)
                                          htmlrtf?
                                          htmltag?
                                          stack
                                          #f
                                          0))
                                   ((string=? word "u")
                                    (when (and param (visible?))
                                      (emit-code-point
                                       (if (< param 0)
                                           (+ param 65536)
                                           param)))
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f uc))
                                   ((member word
                                            '("par" "line" "sect" "page"))
                                    (when (visible?)
                                      (emit-string
                                       (if html-mode "\r\n" "\n")))
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f 0))
                                   ((string=? word "row")
                                    (when (visible?) (emit-char #\newline))
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f 0))
                                   ((member word '("tab" "cell"))
                                    (when (visible?) (emit-char #\tab))
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f 0))
                                   ((assoc word symbol-words)
                                    =>
                                    (lambda (p)
                                      (when (visible?) (emit-char (cdr p)))
                                      (loop next skip? uc htmlrtf? htmltag?
                                            stack #f 0)))
                                   ((string=? word "bin")
                                    ;; binary data of param bytes
                                    (loop (+ next (or param 0))
                                          skip?
                                          uc
                                          htmlrtf?
                                          htmltag?
                                          stack
                                          #f
                                          0))
                                   (else
                                    (loop next skip? uc htmlrtf? htmltag?
                                          stack #f 0)))))
                               ((= c 39) ; \'xx
                                (let ((h1
                                       (and
                                        (< (+ i 2) n)
                                        (hex-value
                                         (bytevector-u8-ref bv (+ i 2)))))
                                      (h2
                                       (and
                                        (< (+ i 3) n)
                                        (hex-value
                                         (bytevector-u8-ref bv (+ i 3))))))
                                  (cond
                                   ((> to-skip 0)
                                    (loop (+ i 4)
                                          skip?
                                          uc
                                          htmlrtf?
                                          htmltag?
                                          stack
                                          #f
                                          (- to-skip 1)))
                                   ((and h1 h2)
                                    (when (visible?)
                                      (write-u8 (+ (* 16 h1) h2) pending))
                                    (loop (+ i 4)
                                          skip?
                                          uc
                                          htmlrtf?
                                          htmltag?
                                          stack
                                          #f
                                          0))
                                   (else
                                    (loop (+ i 2)
                                          skip?
                                          uc
                                          htmlrtf?
                                          htmltag?
                                          stack
                                          #f
                                          0)))))
                               ((= c 42) ; \* : an optional destination
                                ;; skipped unless it is \*\htmltag in HTML mode
                                (let
                                    ((htmltag-next?
                                      (and
                                       html-mode
                                       (<= (+ i 10) n)
                                       (string=?
                                        (utf8->string
                                         (bytevector-copy bv
                                                          (+ i 2)
                                                          (+ i 10)))
                                        "\\htmltag"))))
                                  (loop (+ i 2)
                                        (if htmltag-next? skip? #t)
                                        uc
                                        htmlrtf?
                                        htmltag?
                                        stack
                                        #t
                                        0)))
                               ((memv c '(92 123 125)) ; \\ \{ \}
                                (when (and (visible?) (= to-skip 0))
                                  (emit-char (integer->char c)))
                                (loop (+ i 2)
                                      skip?
                                      uc
                                      htmlrtf?
                                      htmltag?
                                      stack
                                      #f
                                      (max 0 (- to-skip 1))))
                               ((= c 126) ; \~ non-breaking space
                                (when (visible?)
                                  (emit-char (integer->char 160)))
                                (loop (+ i 2)
                                      skip?
                                      uc
                                      htmlrtf?
                                      htmltag?
                                      stack
                                      #f
                                      0))
                               ((= c 95) ; \_ non-breaking hyphen
                                (when (visible?) (emit-char #\-))
                                (loop (+ i 2)
                                      skip?
                                      uc
                                      htmlrtf?
                                      htmltag?
                                      stack
                                      #f
                                      0))
                               ((or (= c 10) (= c 13)) ; \<newline> = \par
                                (when (visible?)
                                  (emit-string (if html-mode "\r\n" "\n")))
                                (loop (+ i 2)
                                      skip?
                                      uc
                                      htmlrtf?
                                      htmltag?
                                      stack
                                      #f
                                      0))
                               (else (loop (+ i 2)
                                           skip?
                                           uc
                                           htmlrtf?
                                           htmltag?
                                           stack
                                           #f
                                           0)))))
                      ((or (= b 10) (= b 13)) ; line ends in the source
                       (loop (+ i 1)
                             skip?
                             uc
                             htmlrtf?
                             htmltag?
                             stack
                             group-start?
                             to-skip))
                      ((> to-skip 0)
                       (loop (+ i 1)
                             skip?
                             uc
                             htmlrtf?
                             htmltag?
                             stack
                             #f
                             (- to-skip 1)))
                      (else (when (visible?)
                              (if (< b 128)
                                  (begin
                                    (flush-bytes!)
                                    (write-char (integer->char b) out))
                                  (write-u8 b pending)))
                            (loop (+ i 1)
                                  skip?
                                  uc
                                  htmlrtf?
                                  htmltag?
                                  stack
                                  #f
                                  0))))))))

    (define (trim-lines s)
      ;; at most one empty line in a row, no white space at the ends
      (let ((out (open-output-string)))
        (let loop ((i 0) (newlines 0) (started? #f))
          (if (= i (string-length s))
              (get-output-string out)
              (let ((c (string-ref s i)))
                (cond ((char=? c #\newline)
                       (loop (+ i 1) (+ newlines 1) started?))
                      (else (when (and started? (> newlines 0))
                              (write-string (if (> newlines 1) "\n\n" "\n")
                                            out))
                            (write-char c out)
                            (loop (+ i 1) 0 #t))))))))

    (define (rtf->text rtf)
      "Syntax: (rtf->text rtf)
Library: (scm rtf)
Description: Returns the text of the RTF document rtf (a bytevector, or
  a string of its characters): paragraphs and line breaks as newlines
  (at most one empty line in a row), tabs and table cells as tabs,
  \\'xx and \\uN characters decoded with the document's code page, and
  the destinations without text (fonts, colours, styles, pictures,
  objects, document info, field instructions) left out. RTF made from
  HTML gives the text of its HTML parts as written in the RTF.
Example:
  (rtf->text \"{\\\\rtf1\\\\ansi\\\\ansicpg1252 Gr\\\\'fc\\\\'dfe\\\\par Welt}\")
  => \"Grüße\\nWelt\""
      (trim-lines (car (call-with-values (lambda () (walk (->bytes rtf) #f))
                         list))))

    (define (rtf-html rtf)
      "Syntax: (rtf-html rtf)
Library: (scm rtf)
Description: Returns the HTML that the RTF document rtf (a bytevector or
  string) encapsulates, as Outlook stores HTML mail in compressed RTF
  (\\fromhtml1, MS-OXRTFEX), or #f if rtf was not made from HTML. Turn it
  into text with html->text from (scm html parser).
Example:
  (rtf-html \"{\\\\rtf1\\\\ansi\\\\fromhtml1 {\\\\*\\\\htmltag <p>}Hi{\\\\*\\\\htmltag </p>}}\")
  => \"<p>Hi</p>\""
      (let-values (((html fromhtml?) (walk (->bytes rtf) #t)))
        (and fromhtml? html)))))
