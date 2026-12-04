(define-library (scm markdown)
  (import (scheme base)
          (scheme char)
          (srfi 13)
          (scm core))
  (export markdown->html
          markdown-heading-id
          parse-markdown)
  (begin

    ;; ================================================================
    ;; (scm markdown) — a small, dependency-free Markdown parser and
    ;; HTML renderer for a practical CommonMark subset. parse-markdown
    ;; turns Markdown text into an s-expression AST you can walk; and
    ;; markdown->html renders that AST to an HTML fragment.
    ;;
    ;; Supported block constructs:
    ;;   - ATX headings            # .. ###### (trailing #'s stripped)
    ;;   - fenced code blocks      ``` or ~~~, with optional info string
    ;;   - blockquotes             > ... (parsed recursively)
    ;;   - bullet lists            -, *, + markers; an item's text may
    ;;                             continue on the following lines
    ;;   - ordered lists           1. / 1) markers
    ;;   - nested lists            by indentation (a deeper-indented item
    ;;                             starts a sub-list under the item above it)
    ;;   - thematic breaks         ---  ***  ___
    ;;   - tables (GFM)            | a | b |  then  |---|:-:|  then rows;
    ;;                             alignment :-- left, :-: center, --:
    ;;                             right; \| is a literal pipe in a cell
    ;;   - paragraphs              (soft line breaks join with a space)
    ;;
    ;; Supported inline constructs:
    ;;   - code spans              `code` (and ``code with ` inside``)
    ;;   - strong                  **text**  __text__
    ;;   - emphasis                *text*    _text_
    ;;   - links                   [text](url) — URLs with an unsafe scheme
    ;;                             (javascript:, data:, ...) are dropped and
    ;;                             only the link text is rendered
    ;;   - images                  ![alt](src) — an unsafe src renders the alt
    ;;                             text
    ;;   - autolinks (GFM)         <https://...>, <user@host>, and bare
    ;;                             http(s):// and www. URLs
    ;;   - strikethrough (GFM)     ~~text~~
    ;;   - task list items (GFM)   - [ ] open, - [x] done
    ;;   - backslash escapes       \* \_ \` \[ ...
    ;;   - hard line breaks        a line ending in a backslash \ or in two
    ;;                             or more spaces forces a <br>; the line
    ;;                             break is kept while the text stays in the
    ;;                             normal proportional font (unlike a fenced
    ;;                             code block, which keeps breaks but renders
    ;;                             in a monospace font)
    ;;
    ;; Not supported (by design — keep it small): setext headings,
    ;; reference links, raw HTML, and the full CommonMark
    ;; emphasis flanking rules (a pragmatic approximation is used; intraword
    ;; underscores are treated as literal text). Blank lines terminate a
    ;; list, so only "tight" lists are produced.
    ;;
    ;; AST shape:
    ;;   block  = (heading <level> <inline> ...)
    ;;          | (paragraph <inline> ...)
    ;;          | (code-block <info-or-#f> <text>)
    ;;          | (blockquote <block> ...)
    ;;          | (bullet-list <item> ...)
    ;;          | (ordered-list <start> <item> ...)
    ;;          | (thematic-break)
    ;;          | (table (align <a> ...) (header <cell> ...) (row <cell> ...) ...)
    ;;            <a> = left | center | right | #f, <cell> = (<inline> ...)
    ;;   item   = (item <inline> ... <list-block> ...)  ; trailing sub-lists
    ;;            where <list-block> is a (bullet-list ...) / (ordered-list ...)
    ;;   inline = <string>                       ; literal text
    ;;          | (strong <inline> ...)
    ;;          | (emph   <inline> ...)
    ;;          | (code   <string>)
    ;;          | (link   (<inline> ...) <url>)
    ;;          | (image  <alt-string> <url>)
    ;;          | (strike <inline> ...)
    ;;          | (checkbox <checked?>)          ; first node of a task item
    ;;          | (break)                        ; hard line break -> <br>
    ;; ================================================================

    ;; ---- small string helpers --------------------------------------

    (define (ascii-alnum? c)
      (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9)))

    (define (ws? c) (or (char=? c #\space) (char=? c #\tab)))

    (define (trim-left s)
      (let ((n (string-length s)))
        (let loop ((i 0))
          (if (and (< i n) (ws? (string-ref s i)))
              (loop (+ i 1))
              (substring s i n)))))

    (define (line-indent line)
      ;; Number of leading-whitespace columns; a tab advances to the next
      ;; multiple of 4. Used to decide list nesting depth.
      (let ((n (string-length line)))
        (let loop ((i 0) (col 0))
          (if (< i n)
              (let ((c (string-ref line i)))
                (cond ((char=? c #\space) (loop (+ i 1) (+ col 1)))
                      ((char=? c #\tab)
                       (loop (+ i 1) (+ col (- 4 (modulo col 4)))))
                      (else col)))
              col))))

    (define (blank-line? line)
      (string-every (lambda (c) (char-whitespace? c)) line))

    (define (string->lines s)
      ;; split on newline; a trailing \r on a line is dropped
      (let ((n (string-length s))
            (out '())
            (cur (open-output-string)))
        (define (flush!)
          (set! out (cons (get-output-string cur) out))
          (set! cur (open-output-string)))
        (let loop ((i 0))
          (cond ((>= i n) (flush!) (reverse out))
                (else (let ((c (string-ref s i)))
                        (cond ((char=? c #\newline) (flush!) (loop (+ i 1)))
                              ((char=? c #\return)
                               (flush!)
                               (if (and
                                    (< (+ i 1) n)
                                    (char=? (string-ref s (+ i 1)) #\newline))
                                   (loop (+ i 2))
                                   (loop (+ i 1))))
                              (else (write-char c cur) (loop (+ i 1))))))))))

    ;; ---- inline parsing --------------------------------------------

    (define (parse-inlines s)
      (let ((n (string-length s)))
        (let loop ((i 0) (buf '()) (acc '()))
          (define (flush)
            (if (null? buf) acc (cons (list->string (reverse buf)) acc)))
          (if (>= i n)
              (reverse (flush))
              (let ((c (string-ref s i)))
                (cond ((char=? c #\\)
                       (if (< (+ i 1) n)
                           (loop (+ i 2)
                                 (cons (string-ref s (+ i 1)) buf)
                                 acc)
                           (loop (+ i 1) (cons c buf) acc)))
                      ((char=? c #\`)
                       (let ((res (scan-code s i n)))
                         (if res
                             (loop (cdr res) '() (cons (car res) (flush)))
                             (loop (+ i 1) (cons c buf) acc))))
                      ((and (char=? c #\!)
                            (< (+ i 1) n)
                            (char=? (string-ref s (+ i 1)) #\[))
                       (let ((res (scan-link s (+ i 1) n)))
                         (if res
                             (loop (cdr res)
                                   '()
                                   (cons
                                    (list 'image
                                          (inline-text (cadr (car res)))
                                          (caddr (car res)))
                                    (flush)))
                             (loop (+ i 1) (cons c buf) acc))))
                      ((and (char=? c #\~)
                            (< (+ i 1) n)
                            (char=? (string-ref s (+ i 1)) #\~))
                       (let ((res (scan-strike s i n)))
                         (if res
                             (loop (cdr res) '() (cons (car res) (flush)))
                             (loop (+ i 2) (cons c (cons c buf)) acc))))
                      ((char=? c #\<)
                       (let ((res (scan-autolink s i n)))
                         (if res
                             (loop (cdr res) '() (cons (car res) (flush)))
                             (loop (+ i 1) (cons c buf) acc))))
                      ((and (or (char=? c #\h) (char=? c #\w))
                            (or (= i 0)
                                (memv (string-ref s (- i 1))
                                      '(#\space #\tab #\( #\* #\_ #\~))))
                       (let ((res (scan-bare-url s i n)))
                         (if res
                             (loop (cdr res) '() (cons (car res) (flush)))
                             (loop (+ i 1) (cons c buf) acc))))
                      ((char=? c #\[)
                       (let ((res (scan-link s i n)))
                         (if res
                             (loop (cdr res) '() (cons (car res) (flush)))
                             (loop (+ i 1) (cons c buf) acc))))
                      ((or (char=? c #\*) (char=? c #\_))
                       (let ((res (scan-emph s i n)))
                         (if res
                             (loop (cdr res) '() (cons (car res) (flush)))
                             (loop (+ i 1) (cons c buf) acc))))
                      (else (loop (+ i 1) (cons c buf) acc))))))))

    (define (delim-run-len s i n d)
      (let loop ((k i))
        (if (and (< k n) (char=? (string-ref s k) d))
            (loop (+ k 1))
            (- k i))))

    (define (non-all-space? s)
      (string-any (lambda (c) (not (char=? c #\space))) s))

    (define (code-trim s)
      (let ((len (string-length s)))
        (if (and (>= len 2)
                 (char=? (string-ref s 0) #\space)
                 (char=? (string-ref s (- len 1)) #\space)
                 (non-all-space? s))
            (substring s 1 (- len 1))
            s)))

    (define (scan-code s i n)
      ;; i points at a backtick; match a run of equal length
      (let* ((open-len (delim-run-len s i n #\`))
             (content-start (+ i open-len)))
        (let find ((j content-start))
          (cond ((>= j n) #f)
                ((char=? (string-ref s j) #\`)
                 (let ((run (delim-run-len s j n #\`)))
                   (if (= run open-len)
                       (cons (list 'code
                                   (code-trim (substring s content-start j)))
                             (+ j open-len))
                       (find (+ j run)))))
                (else (find (+ j 1)))))))

    (define (scan-link s i n)
      ;; i points at '['
      (let find-close ((j (+ i 1))
                       (depth 1))
        (cond ((>= j n) #f)
              ((char=? (string-ref s j) #\\) (find-close (+ j 2) depth))
              ((char=? (string-ref s j) #\[) (find-close (+ j 1) (+ depth 1)))
              ((char=? (string-ref s j) #\])
               (if (> depth 1)
                   (find-close (+ j 1) (- depth 1))
                   (if (and (< (+ j 1) n) (char=? (string-ref s (+ j 1)) #\())
                       ;; the URL may contain balanced parentheses, as in
                       ;; .../Scheme_(programming_language)
                       (let url-find ((k (+ j 2)) (parens 0))
                         (cond ((>= k n) #f)
                               ((char=? (string-ref s k) #\()
                                (url-find (+ k 1) (+ parens 1)))
                               ((and (char=? (string-ref s k) #\)) (> parens 0))
                                (url-find (+ k 1) (- parens 1)))
                               ((char=? (string-ref s k) #\))
                                (cons (list
                                       'link
                                       ;; no links inside a link's text
                                       (unlink
                                        (parse-inlines
                                         (substring s (+ i 1) j)))
                                       (string-trim-both
                                        (substring s (+ j 2) k)))
                                      (+ k 1)))
                               (else (url-find (+ k 1) parens))))
                       #f)))
              (else (find-close (+ j 1) depth)))))

    (define (unlink nodes)
      (append-map-list (lambda (x)
                         (cond ((not (pair? x)) (list x))
                               ((eq? (car x) 'link) (unlink (cadr x)))
                               ((memq (car x) '(strong emph strike))
                                (list (cons (car x) (unlink (cdr x)))))
                               (else (list x))))
                       nodes))

    (define (append-map-list f l) (apply append (map f l)))

    (define (scan-strike s i n)
      ;; i points at ~~; the closing ~~ is not preceded by a space
      (let ((open-end (+ i 2)))
        (and (< open-end n)
             (not (char-whitespace? (string-ref s open-end)))
             (let find ((j (+ open-end 1)))
               (cond ((>= (+ j 1) n) #f)
                     ((and (char=? (string-ref s j) #\~)
                           (char=? (string-ref s (+ j 1)) #\~)
                           (not (char-whitespace? (string-ref s (- j 1)))))
                      (cons (cons 'strike
                                  (parse-inlines (substring s open-end j)))
                            (+ j 2)))
                     (else (find (+ j 1))))))))

    (define (string-index-of s c from n)
      (let loop ((k from))
        (cond ((>= k n) #f)
              ((char=? (string-ref s k) c) k)
              (else (loop (+ k 1))))))

    (define (email-address? u)
      (let ((at (string-index-of u #\@ 0 (string-length u))))
        (and at
             (> at 0)
             (< (+ at 1) (string-length u))
             (string-index-of u #\. (+ at 1) (string-length u))
             (string-every (lambda (c)
                             (or (ascii-alnum? c)
                                 (memv c '(#\. #\- #\_ #\+ #\@))))
                           u))))

    (define (scan-autolink s i n)
      ;; i points at '<': <scheme:...> or <user@host>, no spaces inside
      (let ((close (string-index-of s #\> (+ i 1) n)))
        (and close
             (let ((u (substring s (+ i 1) close)))
               (and (> (string-length u) 0)
                    (not (string-any char-whitespace? u))
                    (not (string-index-of u #\< 0 (string-length u)))
                    (cond ((email-address? u)
                           (cons (list 'link
                                       (list u)
                                       (string-append "mailto:" u))
                                 (+ close 1)))
                          ((url-has-foreign-scheme? u)
                           (cons (list 'link (list u) u) (+ close 1)))
                          (else #f)))))))

    (define (scan-bare-url s i n)
      ;; http://, https:// or www. up to white space or <, without the
      ;; punctuation that ends a sentence (and an unbalanced closing paren)
      (let* ((rest (lambda (p)
                     (and (<= (+ i (string-length p)) n)
                          (string-ci=? p
                                       (substring s i
                                                  (+ i (string-length p)))))))
             (prefix (cond ((rest "https://") 8)
                           ((rest "http://") 7)
                           ((rest "www.") 4)
                           (else #f))))
        (and prefix
             (let* ((end (let loop ((k i))
                           (if (and (< k n)
                                    (not (char-whitespace? (string-ref s k)))
                                    (not (char=? (string-ref s k) #\<)))
                               (loop (+ k 1))
                               k)))
                    (end (let trim ((e end))
                           (cond ((<= e (+ i prefix)) e)
                                 ((memv
                                   (string-ref s (- e 1))
                                   '(#\. #\, #\: #\; #\! #\? #\" #\' #\* #\_
                                     #\~))
                                  (trim (- e 1)))
                                 ((and (char=? (string-ref s (- e 1)) #\))
                                       (> (count-char s #\) i e)
                                          (count-char s #\( i e)))
                                  (trim (- e 1)))
                                 (else e)))))
               (and (> end (+ i prefix))
                    (let ((u (substring s i end)))
                      (cons (list 'link
                                  (list u)
                                  (if (= prefix 4)
                                      (string-append "http://" u)
                                      u))
                            end)))))))

    (define (count-char s c from to)
      (let loop ((k from) (acc 0))
        (if (>= k to)
            acc
            (loop (+ k 1) (if (char=? (string-ref s k) c) (+ acc 1) acc)))))

    (define (scan-emph s i n)
      ;; i points at '*' or '_'
      (let* ((d (string-ref s i))
             (strong (and (< (+ i 1) n) (char=? (string-ref s (+ i 1)) d)))
             (dl (if strong 2 1))
             (open-end (+ i dl)))
        (cond ((>= open-end n) #f)
              ;; opening must not be followed by a space
              ((char-whitespace? (string-ref s open-end)) #f)
              ;; intraword underscore: leave as literal
              ((and (char=? d #\_)
                    (> i 0)
                    (ascii-alnum? (string-ref s (- i 1))))
               #f)
              (else (let find ((j open-end))
                      (cond ((>= j n) #f)
                            ((and (char=? (string-ref s j) d)
                                  (>= (delim-run-len s j n d) dl)
                                  (> j open-end)
                                  ;; closing must not be preceded by a space
                                  (not (char-whitespace?
                                        (string-ref s (- j 1))))
                                  ;; for single emph, don't treat the start of a longer run as the closer
                                  (or (= dl 2)
                                      (not
                                       (and
                                        (< (+ j 1) n)
                                        (char=? (string-ref s (+ j 1)) d))))
                                  ;; intraword underscore closing guard
                                  (or (not (char=? d #\_))
                                      (let ((after (+ j dl)))
                                        (or
                                         (>= after n)
                                         (not
                                          (ascii-alnum?
                                           (string-ref s after)))))))
                             (cons (cons
                                    (if strong 'strong 'emph)
                                    (parse-inlines (substring s open-end j)))
                                   (+ j dl)))
                            (else (find (+ j 1)))))))))

    ;; ---- block parsing ---------------------------------------------

    (define (atx-heading line)
      ;; returns (level . rest-string) or #f
      (let* ((l (trim-left line))
             (n (string-length l)))
        (let count ((i 0))
          (if (and (< i n) (< i 6) (char=? (string-ref l i) #\#))
              (count (+ i 1))
              (if (and (> i 0) (or (= i n) (char=? (string-ref l i) #\space)))
                  (let* ((rest (string-trim-both (substring l i n)))
                         ;; strip a trailing run of #'s (closing sequence)
                         (rest (string-trim-right rest #\#))
                         (rest (string-trim-right rest)))
                    (cons i rest))
                  #f)))))

    (define (thematic-break? line)
      (let ((l (string-trim-both line)))
        (and (>= (string-length l) 3)
             (let ((c (string-ref l 0)))
               (and (or (char=? c #\-) (char=? c #\*) (char=? c #\_))
                    (string-every (lambda (ch)
                                    (or (char=? ch c) (char=? ch #\space)))
                                  l)
                    (>= (string-count l (lambda (ch) (char=? ch c))) 3))))))

    (define (fence-marker line)
      ;; returns (fence-char . info-string) or #f
      (let* ((l (trim-left line))
             (n (string-length l)))
        (and (>= n 3)
             (let ((c (string-ref l 0)))
               (and (or (char=? c #\`) (char=? c #\~))
                    (>= (delim-run-len l 0 n c) 3)
                    (let ((len (delim-run-len l 0 n c)))
                      (cons c (string-trim-both (substring l len n)))))))))

    (define (fence-close? line fence-char)
      (let* ((l (trim-left line))
             (n (string-length l)))
        (and (>= n 3)
             (char=? (string-ref l 0) fence-char)
             (= (delim-run-len l 0 n fence-char) n))))

    (define (blockquote-line? line)
      (let ((l (trim-left line)))
        (and (> (string-length l) 0) (char=? (string-ref l 0) #\>))))

    (define (blockquote-strip line)
      (let* ((l (trim-left line))
             (l (substring l 1 (string-length l))))
        (if (and (> (string-length l) 0) (char=? (string-ref l 0) #\space))
            (substring l 1 (string-length l))
            l)))

    (define (bullet-content line)
      ;; returns content string or #f
      (let* ((l (trim-left line))
             (n (string-length l)))
        (and (>= n 2)
             (let ((c (string-ref l 0)))
               (and (or (char=? c #\-) (char=? c #\*) (char=? c #\+))
                    (char=? (string-ref l 1) #\space)
                    (string-trim-both (substring l 2 n)))))))

    (define (ordered-content line)
      ;; returns (start . content) or #f
      (let* ((l (trim-left line))
             (n (string-length l)))
        (let count ((i 0))
          (if (and (< i n) (char-numeric? (string-ref l i)))
              (count (+ i 1))
              (and (> i 0)
                   (< i n)
                   (or (char=? (string-ref l i) #\.)
                       (char=? (string-ref l i) #\)))
                   (< (+ i 1) n)
                   (char=? (string-ref l (+ i 1)) #\space)
                   (cons (string->number (substring l 0 i))
                         (string-trim-both (substring l (+ i 2) n))))))))

    (define (list-item line)
      ;; (type content start-num indent), where type is 'bullet or 'ordered
      ;; and start-num is #f for bullets; or #f when line is not a list item.
      (let ((o (ordered-content line)))
        (if o
            (list 'ordered (cdr o) (car o) (line-indent line))
            (let ((b (bullet-content line)))
              (and b (list 'bullet b #f (line-indent line)))))))

    ;; ---- tables --------------------------------------------------

    ;; the cells of a table row: split at | outside code spans (\| is a
    ;; literal pipe), without the optional outer pipes, trimmed
    (define (table-cells line)
      (let* ((t (trim-left (trim-right line)))
             (n (string-length t)))
        (let loop ((i 0) (start 0) (in-code #f) (acc '()))
          (cond ((>= i n)
                 (let* ((cells (reverse (cons (substring t start n) acc)))
                        (cells (if (and (pair? cells) (string=? (trim-left (car cells)) "")
                                        (> n 0) (char=? (string-ref t 0) #\|))
                                   (cdr cells)
                                   cells))
                        (cells (if (and (pair? cells) (> n 1)
                                        (char=? (string-ref t (- n 1)) #\|)
                                        (not (char=? (string-ref t (- n 2)) #\\))
                                        (string=? (trim-left (car (reverse cells))) ""))
                                   (reverse (cdr (reverse cells)))
                                   cells)))
                   (map (lambda (c) (unescape-pipes (trim-left (trim-right c)))) cells)))
                ((and (char=? (string-ref t i) #\\) (< (+ i 1) n)
                      (char=? (string-ref t (+ i 1)) #\|))
                 (loop (+ i 2) start in-code acc))
                ((char=? (string-ref t i) #\`) (loop (+ i 1) start (not in-code) acc))
                ((and (char=? (string-ref t i) #\|) (not in-code))
                 (loop (+ i 1) (+ i 1) in-code (cons (substring t start i) acc)))
                (else (loop (+ i 1) start in-code acc))))))

    (define (unescape-pipes s)
      (let ((out (open-output-string)) (n (string-length s)))
        (let loop ((i 0))
          (when (< i n)
            (if (and (char=? (string-ref s i) #\\) (< (+ i 1) n)
                     (char=? (string-ref s (+ i 1)) #\|))
                (begin (write-char #\| out) (loop (+ i 2)))
                (begin (write-char (string-ref s i) out) (loop (+ i 1))))))
        (get-output-string out)))

    (define (trim-right s)
      (let loop ((i (string-length s)))
        (if (and (> i 0) (ws? (string-ref s (- i 1))))
            (loop (- i 1))
            (substring s 0 i))))

    ;; a delimiter row |---|:-:|: the alignments, or #f
    (define (table-delimiter line)
      (and (string-index line #\-)
           (let ((cells (table-cells line)))
             (and (pair? cells)
                  (every-cell?
                   (lambda (c)
                     (let ((n (string-length c)))
                       (and (> n 0)
                            (let loop ((i 0))
                              (or (= i n)
                                  (and (memv (string-ref c i) '(#\- #\:))
                                       (loop (+ i 1)))))
                            (string-index c #\-))))
                   cells)
                  (map (lambda (c)
                         (let ((l (char=? (string-ref c 0) #\:))
                               (r (char=? (string-ref c (- (string-length c) 1)) #\:)))
                           (cond ((and l r) 'center) (l 'left) (r 'right) (else #f))))
                       cells)))))

    (define (every-cell? pred l)
      (or (null? l) (and (pred (car l)) (every-cell? pred (cdr l)))))

    (define (table-start? lines n i)
      (and (< (+ i 1) n)
           (string-index (vector-ref lines i) #\|)
           (let ((align (table-delimiter (vector-ref lines (+ i 1)))))
             (and align
                  (= (length align) (length (table-cells (vector-ref lines i))))))))

    (define (collect-table lines n start)
      (let* ((header (table-cells (vector-ref lines start)))
             (align (table-delimiter (vector-ref lines (+ start 1))))
             (width (length header))
             (fit (lambda (cells)
                    (let loop ((cs cells) (k 0) (acc '()))
                      (cond ((= k width) (reverse acc))
                            ((null? cs) (loop cs (+ k 1) (cons '() acc)))
                            (else (loop (cdr cs) (+ k 1)
                                        (cons (parse-inlines (car cs)) acc))))))))
        (let loop ((i (+ start 2)) (rows '()))
          (if (and (< i n)
                   (not (blank-line? (vector-ref lines i)))
                   (string-index (vector-ref lines i) #\|))
              (loop (+ i 1) (cons (cons 'row (fit (table-cells (vector-ref lines i)))) rows))
              (cons `(table (align ,@align)
                            (header ,@(fit header))
                            ,@(reverse rows))
                    i)))))

    (define (block-start? line)
      (or (blank-line? line)
          (thematic-break? line)
          (atx-heading line)
          (fence-marker line)
          (blockquote-line? line)
          (bullet-content line)
          (ordered-content line)))

    (define (parse-markdown s)
      "Syntax: (parse-markdown s)
Library: (scm markdown)
Description: Parses the Markdown text in string s into a list of block nodes
  (an s-expression AST). See the library header for the supported subset and
  the node shapes. Use markdown->html to render the result, or walk the AST
  yourself to target another backend.
Example:
  (parse-markdown \"# Title\\n\\nHello **world**\")
    => ((heading 1 \"Title\") (paragraph \"Hello \" (strong \"world\")))"
      (let* ((lines (list->vector (string->lines s)))
             (n (vector-length lines)))
        (define (ln i) (vector-ref lines i))
        (let loop ((i 0) (acc '()))
          (if (>= i n)
              (reverse acc)
              (let ((line (ln i)))
                (cond ((blank-line? line) (loop (+ i 1) acc))
                      ((thematic-break? line)
                       (loop (+ i 1) (cons '(thematic-break) acc)))
                      ((atx-heading line)
                       =>
                       (lambda (h)
                         (loop (+ i 1)
                               (cons (cons
                                      'heading
                                      (cons (car h) (parse-inlines (cdr h))))
                                     acc))))
                      ((fence-marker line)
                       =>
                       (lambda (f)
                         (let
                             ((res (collect-fence lines n i (car f) (cdr f))))
                           (loop (cdr res) (cons (car res) acc)))))
                      ((blockquote-line? line)
                       (let ((res (collect-blockquote lines n i)))
                         (loop (cdr res) (cons (car res) acc))))
                      ((table-start? lines n i)
                       (let ((res (collect-table lines n i)))
                         (loop (cdr res) (cons (car res) acc))))
                      ((or (bullet-content line) (ordered-content line))
                       (let ((res (collect-list lines n i)))
                         (loop (cdr res) (cons (car res) acc))))
                      (else (let ((res (collect-paragraph lines n i)))
                              (loop (cdr res) (cons (car res) acc))))))))))

    (define (collect-fence lines n start fence-char info)
      (let loop ((i (+ start 1))
                 (body '()))
        (cond ((>= i n)
               (cons (list 'code-block
                           (if (string=? info "") #f info)
                           (string-join (reverse body) "\n"))
                     i))
              ((fence-close? (vector-ref lines i) fence-char)
               (cons (list 'code-block
                           (if (string=? info "") #f info)
                           (string-join (reverse body) "\n"))
                     (+ i 1)))
              (else (loop (+ i 1) (cons (vector-ref lines i) body))))))

    (define (collect-blockquote lines n start)
      (let loop ((i start) (body '()))
        (if (and (< i n) (blockquote-line? (vector-ref lines i)))
            (loop (+ i 1) (cons (blockquote-strip (vector-ref lines i)) body))
            (cons (cons 'blockquote
                        (parse-markdown (string-join (reverse body) "\n")))
                  i))))

    (define (collect-list lines n start)
      ;; Parse one list whose items share the indentation of lines[start].
      ;; A line indented deeper than this level begins a nested list that
      ;; hangs off the item above it; a shallower or non-item line ends the
      ;; list. Returns (list-node . next-index).
      (let* ((first (list-item (vector-ref lines start)))
             (level (list-ref first 3))
             (ordered (eq? (car first) 'ordered)))
        (let loop ((i start) (items '()) (start-num #f))
          (let ((it (and (< i n) (list-item (vector-ref lines i)))))
            (if (and it
                     (eq? (eq? (car it) 'ordered) ordered)
                     (= (list-ref it 3) level))
                ;; A sibling item at this level. Consume it with the lines
                ;; that continue its text (not blank, not an item, not
                ;; another block), then absorb any deeper-indented items
                ;; that follow as nested child lists.
                (let* ((num (caddr it))
                       (text (let cont ((j (+ i 1)) (body (list (cadr it))))
                               (let ((l (and (< j n) (vector-ref lines j))))
                                 (if (and l
                                          (not (blank-line? l))
                                          (not (list-item l))
                                          (not (block-start? l))
                                          (not (table-start? lines n j)))
                                     (cont (+ j 1) (cons l body))
                                     (cons (reverse body) j)))))
                       (task (task-marker (caar text)))
                       (inlines (if task
                                    (cons
                                     (list 'checkbox (car task))
                                     (paragraph-inlines
                                      (cons (cdr task) (cdar text))))
                                    (paragraph-inlines (car text)))))
                  (let gather ((j (cdr text))
                               (children '()))
                    (let ((nx (and (< j n) (list-item (vector-ref lines j)))))
                      (if (and nx (> (list-ref nx 3) level))
                          (let ((sub (collect-list lines n j)))
                            (gather (cdr sub) (cons (car sub) children)))
                          (loop j
                                (cons (cons
                                       'item
                                       (append inlines
                                               (reverse children)))
                                      items)
                                (or start-num num))))))
                (cons (finish-list ordered (reverse items) start-num) i))))))

    ;; "[ ] text" or "[x] text": (checked? . text), else #f
    (define (task-marker line)
      (let ((n (string-length line)))
        (and (>= n 3)
             (char=? (string-ref line 0) #\[)
             (char=? (string-ref line 2) #\])
             (memv (string-ref line 1) '(#\space #\x #\X))
             (or (= n 3) (ws? (string-ref line 3)))
             (cons (not (char=? (string-ref line 1) #\space))
                   (trim-left (substring line 3 n))))))

    (define (finish-list ordered items start-num)
      (if ordered
          (cons 'ordered-list (cons (or start-num 1) items))
          (cons 'bullet-list items)))

    (define (hard-break-line? raw)
      ;; A CommonMark hard line break: the raw line ends with a backslash or
      ;; with two or more spaces. The break is kept as a <br> while the text
      ;; stays in the normal proportional font.
      (let ((len (string-length raw)))
        (and (> len 0)
             (or (char=? (string-ref raw (- len 1)) #\\)
                 (and (>= len 2)
                      (char=? (string-ref raw (- len 1)) #\space)
                      (char=? (string-ref raw (- len 2)) #\space))))))

    (define (strip-hard-break raw)
      ;; The content of a hard-break line, with its trailing backslash marker
      ;; removed (trailing spaces are dropped by the trim).
      (let ((r (string-trim-right raw)))
        (string-trim-both (if (and (> (string-length r) 0)
                                   (char=?
                                    (string-ref r (- (string-length r) 1))
                                    #\\))
                              (substring r 0 (- (string-length r) 1))
                              r))))

    (define (paragraph-inlines raw-lines)
      ;; Group a paragraph's raw lines into segments separated by hard line
      ;; breaks. Within a segment, lines are joined with a space (soft break)
      ;; and parsed as one run of inlines; segments are joined by (break)
      ;; nodes. A trailing marker on the final line has no following line and
      ;; is ignored.
      (let loop ((lines raw-lines) (seg '()) (acc '()))
        (cond ((null? lines)
               (if (null? seg)
                   acc
                   (append acc
                           (parse-inlines (string-join (reverse seg) " ")))))
              ((and (pair? (cdr lines)) (hard-break-line? (car lines)))
               (let ((seg (cons (strip-hard-break (car lines)) seg)))
                 (loop (cdr lines)
                       '()
                       (append acc
                               (parse-inlines (string-join (reverse seg) " "))
                               (list '(break))))))
              (else (loop (cdr lines)
                          (cons (string-trim-both (car lines)) seg)
                          acc)))))

    (define (collect-paragraph lines n start)
      (let loop ((i start) (body '()))
        (if (and (< i n) (not (block-start? (vector-ref lines i))))
            (loop (+ i 1) (cons (vector-ref lines i) body))
            (cons (cons 'paragraph (paragraph-inlines (reverse body))) i))))

    ;; ---- HTML rendering --------------------------------------------

    (define (esc-text s)
      (let ((out (open-output-string)))
        (string-for-each (lambda (c)
                           (cond ((char=? c #\&) (write-string "&amp;" out))
                                 ((char=? c #\<) (write-string "&lt;" out))
                                 ((char=? c #\>) (write-string "&gt;" out))
                                 (else (write-char c out))))
                         s)
        (get-output-string out)))

    (define (esc-attr s)
      (let ((out (open-output-string)))
        (string-for-each (lambda (c)
                           (cond ((char=? c #\&) (write-string "&amp;" out))
                                 ((char=? c #\<) (write-string "&lt;" out))
                                 ((char=? c #\>) (write-string "&gt;" out))
                                 ((char=? c #\") (write-string "&quot;" out))
                                 (else (write-char c out))))
                         s)
        (get-output-string out)))

    (define (url-has-foreign-scheme? u)
      ;; #t when a ':' appears before the first '/', '?' or '#' — i.e. the
      ;; URL carries an explicit scheme rather than being relative.
      (let ((n (string-length u)))
        (let loop ((i 0))
          (and (< i n)
               (let ((c (string-ref u i)))
                 (cond ((char=? c #\:) #t)
                       ((or (char=? c #\/) (char=? c #\?) (char=? c #\#)) #f)
                       (else (loop (+ i 1)))))))))

    (define (safe-url? raw)
      ;; Allow http(s), mailto, tel, ftp and scheme-less (relative) URLs.
      ;; Everything else — javascript:, data:, vbscript:, ... — is rejected
      ;; so markdown->html stays XSS-safe on untrusted input.
      (let* ((u (string-trim-both raw))
             (lc (string-downcase u)))
        (and (> (string-length u) 0)
             (or (string-prefix? "http://" lc)
                 (string-prefix? "https://" lc)
                 (string-prefix? "mailto:" lc)
                 (string-prefix? "tel:" lc)
                 (string-prefix? "ftp://" lc)
                 (not (url-has-foreign-scheme? u))))))

    (define (render-inline node)
      (cond ((string? node) (esc-text node))
            ((pair? node)
             (case (car node)
               ((strong)
                (string-append "<strong>"
                               (render-inlines (cdr node))
                               "</strong>"))
               ((emph)
                (string-append "<em>" (render-inlines (cdr node)) "</em>"))
               ((code)
                (string-append "<code>" (esc-text (cadr node)) "</code>"))
               ((break) "<br>")
               ((strike)
                (string-append "<del>" (render-inlines (cdr node)) "</del>"))
               ((checkbox)
                (if (cadr node)
                    "<input type=\"checkbox\" disabled checked> "
                    "<input type=\"checkbox\" disabled> "))
               ((image)
                (let ((url (caddr node)))
                  (if (safe-url? url)
                      (string-append "<img src=\""
                                     (esc-attr url)
                                     "\" alt=\""
                                     (esc-attr (cadr node))
                                     "\">")
                      (esc-text (cadr node)))))
               ((link)
                (let ((url (caddr node)))
                  (if (safe-url? url)
                      (string-append "<a href=\""
                                     (esc-attr url)
                                     "\">"
                                     (render-inlines (cadr node))
                                     "</a>")
                      ;; Unsafe scheme: drop the anchor, keep the text.
                      (render-inlines (cadr node)))))
               (else "")))
            (else "")))

    (define (render-inlines nodes)
      (apply string-append (map render-inline nodes)))

    ;; the text of inline nodes, without markup
    (define (inline-text nodes)
      (apply string-append
             (map (lambda (x)
                    (cond ((string? x) x)
                          ((not (pair? x)) "")
                          ((eq? (car x) 'code) (cadr x))
                          ((eq? (car x) 'link) (inline-text (cadr x)))
                          ((eq? (car x) 'break) " ")
                          ((eq? (car x) 'image) (cadr x))
                          ((eq? (car x) 'checkbox) "")
                          (else (inline-text (cdr x)))))
                  nodes)))

    (define (markdown-heading-id inlines)
      "Syntax: (markdown-heading-id inlines)
Library: (scm markdown)
Description: The anchor id of a heading with the given inline nodes (or a
  plain string), as GitHub makes it: the text in lower case, letters, digits,
  - and _ kept, spaces turned into -, other characters dropped.
  markdown->html with 'heading-ids gives headings these ids.
Example:
  (markdown-heading-id \"Hash tables & dictionaries\") => \"hash-tables--dictionaries\""
      (let ((text (if (string? inlines) inlines (inline-text inlines)))
            (out (open-output-string)))
        (string-for-each
         (lambda (c)
           (cond ((or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))
                  (write-char (char-downcase c) out))
                 ((char=? c #\space) (write-char #\- out))))
         text)
        (get-output-string out)))

    (define heading-ids (make-parameter #f))

    (define (render-cell tag align cell)
      (string-append "<" tag
                     (if align
                         (string-append " style=\"text-align: "
                                        (symbol->string align)
                                        "\"")
                         "")
                     ">"
                     (render-inlines cell)
                     "</" tag ">"))

    (define (render-table node)
      (let ((align (cdr (cadr node)))
            (header (cdr (caddr node)))
            (rows (map cdr (cdddr node))))
        (define (row tag cells)
          (string-append "<tr>"
                         (apply string-append (map (lambda (a c) (render-cell tag a c))
                                                   align cells))
                         "</tr>\n"))
        (string-append "<table>\n<thead>\n" (row "th" header) "</thead>\n"
                       (if (null? rows)
                           ""
                           (string-append "<tbody>\n"
                                          (apply string-append (map (lambda (r) (row "td" r)) rows))
                                          "</tbody>\n"))
                       "</table>")))

    (define (render-block node)
      (case (car node)
        ((table) (render-table node))
        ((heading)
         (let ((level (number->string (cadr node))))
           (string-append "<h" level
                          (if (heading-ids)
                              (string-append " id=\""
                                             (esc-attr (markdown-heading-id (cddr node)))
                                             "\"")
                              "")
                          ">"
                          (render-inlines (cddr node))
                          "</h"
                          level
                          ">")))
        ((paragraph) (string-append "<p>" (render-inlines (cdr node)) "</p>"))
        ((code-block)
         (let ((info (cadr node)))
           (string-append "<pre><code"
                          (if info
                              (string-append " class=\"language-"
                                             (esc-attr info)
                                             "\"")
                              "")
                          ">"
                          (esc-text (caddr node))
                          "</code></pre>")))
        ((blockquote)
         (string-append "<blockquote>\n"
                        (render-blocks (cdr node))
                        "\n</blockquote>"))
        ((bullet-list)
         (string-append "<ul>\n" (render-items (cdr node)) "</ul>"))
        ((ordered-list)
         (let ((start (cadr node)))
           (string-append "<ol"
                          (if (and (number? start) (not (= start 1)))
                              (string-append " start=\""
                                             (number->string start)
                                             "\"")
                              "")
                          ">\n"
                          (render-items (cddr node))
                          "</ol>")))
        ((thematic-break) "<hr>")
        (else "")))

    (define (inline-node? x)
      (or (string? x)
          (and (pair? x)
               (memq (car x)
                     '(strong emph code link break image strike checkbox)))))

    (define (split-leading-inlines nodes)
      ;; An item's children are its inline content followed by any nested
      ;; list blocks. Split at the first block node.
      (let loop ((ns nodes) (inl '()))
        (if (and (pair? ns) (inline-node? (car ns)))
            (loop (cdr ns) (cons (car ns) inl))
            (values (reverse inl) ns))))

    (define (render-items items)
      (apply string-append
             (map (lambda (it)
                    (call-with-values
                        (lambda () (split-leading-inlines (cdr it)))
                      (lambda (inlines blocks)
                        (string-append "<li>"
                                       (render-inlines inlines)
                                       (if
                                        (null? blocks)
                                        ""
                                        (string-append "\n"
                                                       (render-blocks blocks)
                                                       "\n"))
                                       "</li>\n"))))
                  items)))

    (define (render-blocks blocks)
      (string-join (map render-block blocks) "\n"))

    (define (markdown->html s . options)
      "Syntax: (markdown->html s [option ...])
Library: (scm markdown)
Description: Renders the Markdown text in string s to an HTML fragment (no
  surrounding <html>/<body>). Text and link URLs are HTML-escaped. See the
  library header for the supported Markdown subset. With the option
  'heading-ids, headings get id attributes (see markdown-heading-id), so
  that links can point to sections.
Example:
  (markdown->html \"# Hi\\n\\nA *para*.\")
    => \"<h1>Hi</h1>\\n<p>A <em>para</em>.</p>\"
  (markdown->html \"## Next steps\" 'heading-ids)
    => \"<h2 id=\\\"next-steps\\\">Next steps</h2>\""
      (parameterize ((heading-ids (and (memq 'heading-ids options) #t)))
        (render-blocks (parse-markdown s))))))
