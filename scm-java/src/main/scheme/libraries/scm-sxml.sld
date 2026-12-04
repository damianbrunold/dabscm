(define-library (scm sxml)
  (import (scheme base)
          (scheme char)
          (only (scm html parser)
                sxml-attribute
                sxml-attributes
                sxml-children
                sxml-find
                sxml-tag
                sxml-text)
          (scm xml))
  (export sxml->xml
          sxml-attribute
          sxml-attributes
          sxml-children
          sxml-find
          sxml-select
          sxml-tag
          sxml-text
          write-sxml
          xml->sxml
          xml-file->sxml)
  (begin
    ;; XML as SXML: (*TOP* (tag (@ (attr "value") ...) child ...)), text as
    ;; strings, names as symbols of the qualified name (ns:item). Reading
    ;; over (scm xml), writing with escaping, and a small XPath for queries.
    ;; The accessors are those of (scm html parser).

    ;; --- reading --------------------------------------------------------------------

    (define (blank? s)
      (let loop ((i 0))
        (or (= i (string-length s))
            (and (char-whitespace? (string-ref s i)) (loop (+ i 1))))))

    (define (read-tree r keep-blank?)
      ;; a stack of (name attrs . reversed-children)
      (let loop ((stack (list (list '*TOP* '()))))
        (if (not (xml-read r))
            (begin
              (close-xml r)
              (unless (null? (cdr stack)) (error "xml->sxml: unexpected end"))
              (cons '*TOP* (reverse (cddr (car stack)))))
            (case (xml-node-type r)
              ((element)
               (loop (cons (list (string->symbol (xml-name r))
                                 (map (lambda (a)
                                        (list (string->symbol (car a))
                                              (cdr a)))
                                      (xml-attributes r)))
                           stack)))
              ((end-element)
               (let* ((top (car stack))
                      (node (append (list (car top))
                                    (if (null? (cadr top))
                                        '()
                                        (list (cons '@ (cadr top))))
                                    (reverse (cddr top))))
                      (parent (cadr stack)))
                 (loop (cons (append (list (car parent) (cadr parent))
                                     (cons node (cddr parent)))
                             (cddr stack)))))
              ((text)
               (let ((s (xml-value r))
                     (top (car stack)))
                 (if (or keep-blank? (not (blank? s)))
                     (loop (cons (append
                                  (list (car top) (cadr top))
                                  (if (and (pair? (cddr top))
                                           (string? (caddr top)))
                                      ;; text split by a comment: one string
                                      (cons (string-append (caddr top) s)
                                            (cdddr top))
                                      (cons s (cddr top))))
                                 (cdr stack)))
                     (loop stack))))
              (else (loop stack))))))

    (define (option options name default)
      (let ((p (assq name options))) (if p (cdr p) default)))

    (define (xml->sxml source . options)
      "Syntax: (xml->sxml source [options])
Library: (scm sxml)
Description: Reads an XML document, source a string or a bytevector, into
  SXML: (*TOP* root), an element is (tag (@ (attr \"value\") ...) child
  ...) without the (@) when it has no attributes, text is a string, and
  names are symbols of the qualified names (ns:item, also for xmlns
  declarations, which come first). Character references and CDATA become
  text; comments, processing instructions and the doctype are left out.
  Text of white space only is dropped unless options has (whitespace . #t).
Example:
  (xml->sxml \"<a x='1'><b>hi</b> <c/></a>\")
    => (*TOP* (a (@ (x \"1\")) (b \"hi\") (c)))"
      (let ((options (if (pair? options) (car options) '())))
        (read-tree (cond ((string? source) (open-xml-string source))
                         ((bytevector? source) (open-xml-bytevector source))
                         (else (error
                                "xml->sxml: expected a string or a bytevector"
                                source)))
                   (option options 'whitespace #f))))

    (define (xml-file->sxml path . options)
      "Syntax: (xml-file->sxml path [options])
Library: (scm sxml)
Description: Reads the XML file at path into SXML, as xml->sxml does.
Example:
  (sxml-select (xml-file->sxml \"feed.xml\") \"//item/title/text()\")"
      (let ((options (if (pair? options) (car options) '())))
        (read-tree (open-xml-file path) (option options 'whitespace #f))))

    ;; --- writing --------------------------------------------------------------------

    (define (write-escaped s port attribute?)
      (string-for-each (lambda (c)
                         (case c
                           ((#\&) (write-string "&amp;" port))
                           ((#\<) (write-string "&lt;" port))
                           ((#\>) (write-string "&gt;" port))
                           ((#\")
                            (if attribute?
                                (write-string "&quot;" port)
                                (write-char c port)))
                           ((#\newline)
                            (if attribute?
                                (write-string "&#10;" port)
                                (write-char c port)))
                           ((#\return) (write-string "&#13;" port))
                           ((#\tab)
                            (if attribute?
                                (write-string "&#9;" port)
                                (write-char c port)))
                           (else (let ((n (char->integer c)))
                                   (when
                                       (or (< n 32) (= n #xFFFE) (= n #xFFFF))
                                     (error
                                      "sxml->xml: a character XML cannot hold"
                                      n))
                                   (write-char c port)))))
                       s))

    (define (atom->string x who)
      (cond ((string? x) x)
            ((number? x) (number->string x))
            ((symbol? x) (symbol->string x))
            ((char? x) (string x))
            (else (error (string-append who ": not text") x))))

    (define (name-ok? sym)
      (let ((s (symbol->string sym)))
        (and (> (string-length s) 0)
             (let ((c (string-ref s 0)))
               (or (char-alphabetic? c) (char=? c #\_) (char=? c #\:)))
             (let loop ((i 0))
               (or (= i (string-length s))
                   (let ((c (string-ref s i)))
                     (and (or (char-alphabetic? c)
                              (char-numeric? c)
                              (memv c '(#\_ #\: #\- #\.)))
                          (loop (+ i 1)))))))))

    (define (check-name sym)
      (unless (and (symbol? sym) (name-ok? sym))
        (error "sxml->xml: not an XML name" sym)))

    (define (write-node x port indent level)
      (cond ((string? x) (write-escaped x port #f))
            ((or (number? x) (char? x))
             (write-escaped (atom->string x "sxml->xml") port #f))
            ((null? x) #f)
            ((not (pair? x)) (error "sxml->xml: not an SXML node" x))
            ((eq? (car x) '*TOP*)
             (for-each (lambda (c) (write-node c port indent level)) (cdr x)))
            ((eq? (car x) '*COMMENT*)
             (let
                 ((s (apply string-append
                            (map (lambda (c) (atom->string c "sxml->xml"))
                                 (cdr x)))))
               (when
                   (or (string-search "--" s)
                       (and (> (string-length s) 0)
                            (char=? (string-ref s (- (string-length s) 1))
                                    #\-)))
                 (error "sxml->xml: a comment cannot hold --" s))
               (write-string "<!--" port)
               (write-string s port)
               (write-string "-->" port)))
            ((eq? (car x) '*PI*)
             (check-name (cadr x))
             (let
                 ((s (apply string-append
                            (map (lambda (c) (atom->string c "sxml->xml"))
                                 (cddr x)))))
               (when (string-search "?>" s)
                 (error "sxml->xml: a processing instruction cannot hold ?>"
                        s))
               (write-string "<?" port)
               (write-string (symbol->string (cadr x)) port)
               (unless (string=? s "")
                 (write-char #\space port)
                 (write-string s port))
               (write-string "?>" port)))
            ((symbol? (car x))
             (check-name (car x))
             (let* ((tag (symbol->string (car x)))
                    (attrs (if (and (pair? (cdr x))
                                    (pair? (cadr x))
                                    (eq? (caadr x) '@))
                               (cdadr x)
                               '()))
                    (children (if (null? attrs)
                                  (if (and (pair? (cdr x))
                                           (pair? (cadr x))
                                           (eq? (caadr x) '@))
                                      (cddr x)
                                      (cdr x))
                                  (cddr x)))
                    (children (flatten-nodes children)))
               (write-char #\< port)
               (write-string tag port)
               (for-each (lambda (a)
                           (unless (and (pair? a) (symbol? (car a)))
                             (error "sxml->xml: not an attribute" a))
                           (check-name (car a))
                           (write-char #\space port)
                           (write-string (symbol->string (car a)) port)
                           (write-string "=\"" port)
                           (write-escaped
                            (apply string-append
                                   (map
                                    (lambda (v) (atom->string v "sxml->xml"))
                                    (cdr a)))
                            port
                            #t)
                           (write-char #\" port))
                         attrs)
               (if (null? children)
                   (write-string "/>" port)
                   (let ((pretty? (and indent (not (any-text? children)))))
                     (write-char #\> port)
                     (for-each (lambda (c)
                                 (when pretty?
                                   (newline port)
                                   (write-string
                                    (make-string (* indent (+ level 1))
                                                 #\space)
                                    port))
                                 (write-node c port
                                             (and pretty? indent)
                                             (+ level 1)))
                               children)
                     (when pretty?
                       (newline port)
                       (write-string (make-string (* indent level) #\space)
                                     port))
                     (write-string "</" port)
                     (write-string tag port)
                     (write-char #\> port)))))
            ;; a list of nodes
            (else (for-each (lambda (c) (write-node c port indent level))
                            x))))

    ;; children with nested lists of nodes spliced in
    (define (flatten-nodes l)
      (let loop ((l l) (acc '()))
        (cond ((null? l) (reverse acc))
              ((null? (car l)) (loop (cdr l) acc))
              ((and (pair? (car l)) (not (symbol? (caar l))))
               (loop (cdr l) (append (reverse (flatten-nodes (car l))) acc)))
              (else (loop (cdr l) (cons (car l) acc))))))

    (define (any-text? l)
      (and (pair? l)
           (or (string? (car l))
               (number? (car l))
               (char? (car l))
               (any-text? (cdr l)))))

    (define (string-search needle s)
      (let ((n (string-length needle)))
        (let loop ((i 0))
          (cond ((> (+ i n) (string-length s)) #f)
                ((string=? needle (substring s i (+ i n))) i)
                (else (loop (+ i 1)))))))

    (define (write-sxml sxml . args)
      "Syntax: (write-sxml sxml [port] [options])
Library: (scm sxml)
Description: Writes sxml as XML to port (default the current output port),
  as sxml->xml returns it.
Example:
  (write-sxml '(*TOP* (a \"x\")) (current-output-port) '((declaration . #t)))"
      (let ((port (if (and (pair? args) (output-port? (car args)))
                      (car args)
                      (current-output-port)))
            (options (cond ((and (pair? args)
                                 (output-port? (car args))
                                 (pair? (cdr args)))
                            (cadr args))
                           ((and (pair? args) (list? (car args))) (car args))
                           (else '()))))
        (let ((indent (let ((i (option options 'indent #f)))
                        (cond ((eq? i #t) 2)
                              ((and (exact-integer? i) (>= i 0)) i)
                              (else #f)))))
          (when (option options 'declaration #f)
            (write-string "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" port)
            (newline port))
          (if (and indent (pair? sxml) (eq? (car sxml) '*TOP*))
              (let loop ((l (flatten-nodes (cdr sxml)))
                         (first? #t))
                (unless (null? l)
                  (unless first? (newline port))
                  (write-node (car l) port indent 0)
                  (loop (cdr l) #f)))
              (write-node sxml port indent 0))
          (when (or indent (option options 'declaration #f))
            (newline port)))))

    (define (sxml->xml sxml . options)
      "Syntax: (sxml->xml sxml [options])
Library: (scm sxml)
Description: Returns sxml as XML text: elements (tag (@ (attr value) ...)
  child ...), empty ones as <tag/>; strings, numbers and characters as
  escaped text; (*TOP* node ...), (*COMMENT* text) and (*PI* target text);
  lists of nodes inside an element are spliced in. Names must be XML names,
  text must not hold control characters. options is an alist:
  (declaration . #t) puts <?xml version=\"1.0\" encoding=\"UTF-8\"?> in
  front, (indent . 2) (or #t) indents elements that hold no text.
Example:
  (sxml->xml '(a (@ (href \"x?a=1&b=2\")) \"<tag>\"))
    => \"<a href=\\\"x?a=1&amp;b=2\\\">&lt;tag&gt;</a>\""
      (let ((port (open-output-string)))
        (apply write-sxml sxml port options)
        (get-output-string port)))

    ;; --- queries --------------------------------------------------------------------
    ;; A path is steps separated by /; // before a step searches all
    ;; descendants. A step is a name, *, @name, @*, text() or node(), with
    ;; predicates: [n] [last()] [@a] [@a='v'] [name] [name='v'] [text()='v'].

    (define (parse-path path)
      (let ((n (string-length path))
            (i 0))
        (define (peek) (and (< i n) (string-ref path i)))
        (define (fail) (error "sxml-select: bad path" path))
        (define (name-char? c)
          (or (char-alphabetic? c)
              (char-numeric? c)
              (memv c '(#\_ #\- #\: #\. #\*))))
        (define (read-name)
          (let loop ((j i))
            (if (and (< j n) (name-char? (string-ref path j)))
                (loop (+ j 1))
                (let ((s (substring path i j)))
                  (set! i j)
                  s))))
        (define (skip-space)
          (when (and (peek) (char=? (peek) #\space))
            (set! i (+ i 1))
            (skip-space)))
        (define (read-literal)
          (let ((q (peek)))
            (unless (memv q '(#\' #\")) (fail))
            (let loop ((j (+ i 1)))
              (cond ((>= j n) (fail))
                    ((char=? (string-ref path j) q)
                     (let ((s (substring path (+ i 1) j)))
                       (set! i (+ j 1))
                       s))
                    (else (loop (+ j 1)))))))
        (define (read-test)
          (cond ((eqv? (peek) #\@)
                 (set! i (+ i 1))
                 (cons 'attribute (read-name)))
                (else (let ((nm (read-name)))
                        (cond ((and (string=? nm "text") (eqv? (peek) #\())
                               (set! i (+ i 2))
                               '(text))
                              ((and (string=? nm "node") (eqv? (peek) #\())
                               (set! i (+ i 2))
                               '(node))
                              ((and (string=? nm "last") (eqv? (peek) #\())
                               (set! i (+ i 2))
                               '(last))
                              ((string=? nm "") (fail))
                              (else (cons 'element nm)))))))
        (define (read-predicate)
          (set! i (+ i 1))
          (skip-space)
          (let ((p (if (and (peek) (char-numeric? (peek)))
                       (let ((s (read-name)))
                         (list 'position (or (string->number s) (fail))))
                       (let ((t (read-test)))
                         (skip-space)
                         (if (eqv? (peek) #\=)
                             (begin
                               (set! i (+ i 1))
                               (skip-space)
                               (list 'equals t (read-literal)))
                             (if (eq? (car t) 'last)
                                 '(last)
                                 (list 'has t)))))))
            (skip-space)
            (unless (eqv? (peek) #\]) (fail))
            (set! i (+ i 1))
            p))
        (let loop ((steps '())
                   (axis (if (eqv? (peek) #\/) 'root 'child)))
          (when (eq? axis 'root)
            (set! i (+ i 1))
            (when (eqv? (peek) #\/)
              (set! i (+ i 1))
              (set! axis 'root-descendant)))
          (if (>= i n)
              (if (and (pair? steps) (not (eq? axis 'root)))
                  (fail)
                  (reverse steps))
              (let* ((test (read-test))
                     (preds (let ploop ((acc '()))
                              (if (eqv? (peek) #\[)
                                  (ploop (cons (read-predicate) acc))
                                  (reverse acc))))
                     (steps (cons (list axis test preds) steps)))
                (cond ((>= i n) (reverse steps))
                      ((eqv? (peek) #\/)
                       (set! i (+ i 1))
                       (if (eqv? (peek) #\/)
                           (begin
                             (set! i (+ i 1))
                             (loop steps 'descendant))
                           (loop steps 'child)))
                      (else (fail))))))))

    (define (node-children x)
      (cond ((and (pair? x) (eq? (car x) '*TOP*)) (cdr x))
            ((and (pair? x) (symbol? (car x)))
             (if (and (pair? (cdr x)) (pair? (cadr x)) (eq? (caadr x) '@))
                 (cddr x)
                 (cdr x)))
            (else '())))

    (define (node-attrs x)
      (if (and (pair? x)
               (symbol? (car x))
               (pair? (cdr x))
               (pair? (cadr x))
               (eq? (caadr x) '@))
          (cdadr x)
          '()))

    (define (elem? x)
      (and (pair? x)
           (symbol? (car x))
           (not (memq (car x) '(@ *TOP* *COMMENT* *PI*)))))

    (define (local-name s)
      (let loop ((i (- (string-length s) 1)))
        (cond ((< i 0) s)
              ((char=? (string-ref s i) #\:)
               (substring s (+ i 1) (string-length s)))
              (else (loop (- i 1))))))

    ;; a name test matches the qualified name, or the local name when it has
    ;; no prefix of its own
    (define (name-matches? test sym)
      (or (string=? test "*")
          (let ((s (symbol->string sym)))
            (or (string=? test s)
                (and (not (string-search ":" test))
                     (string=? test (local-name s)))))))

    (define (attr-value a)
      (apply string-append
             (map (lambda (v) (atom->string v "sxml-select")) (cdr a))))

    ;; the nodes a test selects among the children (or attributes) of x
    (define (select-from x test)
      (case (car test)
        ((element)
         (filter-list (lambda (c)
                        (and (elem? c) (name-matches? (cdr test) (car c))))
                      (node-children x)))
        ((attribute)
         (map attr-value
              (filter-list (lambda (a) (name-matches? (cdr test) (car a)))
                           (node-attrs x))))
        ((text) (filter-list string? (node-children x)))
        ((node) (node-children x))
        (else '())))

    (define (string-value x)
      (cond ((string? x) x)
            ((elem? x)
             (apply string-append (map string-value (node-children x))))
            ((and (pair? x) (eq? (car x) '*TOP*))
             (apply string-append (map string-value (cdr x))))
            (else "")))

    (define (holds? x pred size pos)
      (case (car pred)
        ((position) (= pos (cadr pred)))
        ((last) (= pos size))
        ((has) (pair? (select-from x (cadr pred))))
        (else (let ((want (caddr pred)))
                (let loop ((l (select-from x (cadr pred))))
                  (and (pair? l)
                       (or (string=? (string-value (car l)) want)
                           (loop (cdr l)))))))))

    (define (apply-preds nodes preds)
      (if (null? preds)
          nodes
          (let* ((size (length nodes))
                 (kept (let loop ((l nodes) (pos 1) (acc '()))
                         (if (null? l)
                             (reverse acc)
                             (loop (cdr l)
                                   (+ pos 1)
                                   (if (holds? (car l) (car preds) size pos)
                                       (cons (car l) acc)
                                       acc))))))
            (apply-preds kept (cdr preds)))))

    ;; x and its descendant elements (and the root), in document order
    (define (self-and-descendants x)
      (cons x
            (append-map self-and-descendants
                        (filter-list elem? (node-children x)))))

    (define (append-map f l) (apply append (map f l)))

    (define (filter-list keep? l)
      (cond ((null? l) '())
            ((keep? (car l)) (cons (car l) (filter-list keep? (cdr l))))
            (else (filter-list keep? (cdr l)))))

    (define (sxml-select node path)
      "Syntax: (sxml-select node path)
Library: (scm sxml)
Description: Returns the nodes of node (an SXML element or document) that
  path selects, in document order, as a list: elements, strings for text()
  and for attributes. path is a small part of XPath: steps separated by /,
  // before a step for all descendants, a leading / for the document's
  root; a step is a name (ns:item, or item for any prefix), *, @name, @*,
  text() or node(), with predicates [2], [last()], [@id], [@id='x'],
  [name], [name='text'] and [text()='text'].
Example:
  (sxml-select (xml->sxml \"<r><i id='1'>a</i><i id='2'>b</i></r>\")
               \"//i[@id='2']/text()\")                 => (\"b\")"
      (let ((steps (parse-path path)))
        (let loop ((steps steps)
                   (nodes (list node)))
          (if (null? steps)
              nodes
              (let* ((step (car steps))
                     (axis (car step))
                     (test (cadr step))
                     (contexts (case axis
                                 ((root root-descendant)
                                  (let
                                      ((top
                                        (if
                                         (and (pair? node)
                                              (eq? (car node) '*TOP*))
                                         node
                                         (list '*TOP* node))))
                                    (if (eq? axis 'root)
                                        (list top)
                                        (self-and-descendants top))))
                                 ((descendant)
                                  (append-map self-and-descendants nodes))
                                 (else nodes)))
                     (selected (append-map
                                (lambda (c)
                                  (apply-preds (select-from c test)
                                               (caddr step)))
                                (filter-list pair? contexts))))
                (loop (cdr steps) (remove-duplicates selected)))))))

    (define (remove-duplicates l)
      (let loop ((l l) (acc '()))
        (cond ((null? l) (reverse acc))
              ((and (pair? (car l)) (memq (car l) acc)) (loop (cdr l) acc))
              (else (loop (cdr l) (cons (car l) acc))))))))
