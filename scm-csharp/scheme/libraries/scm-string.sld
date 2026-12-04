(define-library (scm string)
  (import (scheme base)
          (scm core))
  (export regex-search
          string-contains-from
          string-matches
          string-normalize-nfc
          string-normalize-nfd
          string-normalize-nfkc
          string-normalize-nfkd
          string-replace-all
          string-replace-all-regex
          string-split
          string-split-char
          string-split-lines
          string-split-vector
          symbol-starts-with?)
  (begin
    (define %string-normalize (%primitive "%string-normalize"))

    (define (string-normalize-nfc s)
      "Syntax: (string-normalize-nfc string)
Library: (scm string)
Description: Returns string in Unicode Normalization Form C (UAX #15):
  characters composed where Unicode has a precomposed one, so that the
  same text is the same string however it was typed or copied. The form
  for storing and comparing text, file names on macOS excepted.
Example:
  (string-normalize-nfc \"e\\x301;\")                 => \"\\xe9;\"
  (string=? (string-normalize-nfc \"Cafe\\x301;\") \"Caf\\xe9;\") => #t"
      (%string-normalize s 'nfc))

    (define (string-normalize-nfd s)
      "Syntax: (string-normalize-nfd string)
Library: (scm string)
Description: Returns string in Unicode Normalization Form D: characters
  decomposed into base letters and combining marks (as macOS stores file
  names); useful to remove accents by dropping the marks.
Example:
  (string-length (string-normalize-nfd \"\\xe9;\")) => 2"
      (%string-normalize s 'nfd))

    (define (string-normalize-nfkc s)
      "Syntax: (string-normalize-nfkc string)
Library: (scm string)
Description: Returns string in Unicode Normalization Form KC: as NFC, with
  compatibility characters replaced by their plain forms too (ligatures,
  full-width letters, superscripts, the ohm sign): for search keys and
  identifiers, not for storing text.
Example:
  (string-normalize-nfkc \"\\xfb01;le \\xff21;\\xb2;\") => \"file A2\""
      (%string-normalize s 'nfkc))

    (define (string-normalize-nfkd s)
      "Syntax: (string-normalize-nfkd string)
Library: (scm string)
Description: Returns string in Unicode Normalization Form KD: compatibility
  characters replaced by their plain forms, and everything decomposed.
Example:
  (string-normalize-nfkd \"\\xfb01;\") => \"fi\""
      (%string-normalize s 'nfkd))

    (define regex-search (%primitive "regex-search"))
    (define string-matches (%primitive "string-matches"))
    (define string-replace-all (%primitive "string-replace-all"))
    (define string-replace-all-regex (%primitive "string-replace-all-regex"))
    (define string-split (%primitive "string-split"))
    (define string-split-vector (%primitive "string-split-vector"))
    (define symbol-starts-with? (%primitive "symbol-starts-with?"))

    (define (string-split-char s ch)
      "Syntax: (string-split-char s ch)
Library: (scm string)
Description: Splits string s into a list of substrings on every occurrence of
  character ch. Adjacent delimiters produce empty strings; the result always
  has at least one element.
Example:
  (string-split-char \"a,b,,c\" #\\,) => (\"a\" \"b\" \"\" \"c\")
  (string-split-char \"\" #\\,) => (\"\")"
      (let* ((n (string-length s)))
        (let loop ((i 0) (start 0) (acc '()))
          (cond ((= i n) (reverse (cons (substring s start n) acc)))
                ((char=? (string-ref s i) ch)
                 (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
                (else (loop (+ i 1) start acc))))))

    (define (string-split-lines s)
      "Syntax: (string-split-lines s)
Library: (scm string)
Description: Splits string s into lines on newline (LF), dropping a trailing
  carriage return (CR) on each line. Empty lines are preserved.
Example:
  (string-split-lines \"a\\nb\\n\") => (\"a\" \"b\" \"\")
  (string-split-lines \"a\\r\\nb\") => (\"a\" \"b\")"
      (let* ((n (string-length s)))
        (let loop ((i 0) (start 0) (acc '()))
          (cond ((= i n) (reverse (cons (substring s start n) acc)))
                ((char=? (string-ref s i) #\newline)
                 (let
                     ((end (if (and (> i start)
                                    (char=? (string-ref s (- i 1)) #\return))
                               (- i 1)
                               i)))
                   (loop (+ i 1) (+ i 1) (cons (substring s start end) acc))))
                (else (loop (+ i 1) start acc))))))

    (define (string-contains-from haystack needle start)
      "Syntax: (string-contains-from haystack needle start)
Library: (scm string)
Description: Returns the index in haystack at or after start where needle
  first occurs, or #f if it does not. Allocation-free char-by-char scan;
  suitable for parsers operating on large strings.
Example:
  (string-contains-from \"hello world\" \"world\" 0) => 6
  (string-contains-from \"abcabc\" \"bc\" 2) => 4
  (string-contains-from \"abc\" \"xyz\" 0) => #f"
      (let* ((hn (string-length haystack))
             (nn (string-length needle))
             (limit (- hn nn)))
        (cond ((= nn 0) start)
              ((< limit 0) #f)
              (else (let ((n0 (string-ref needle 0)))
                      (let outer ((i start))
                        (cond ((> i limit) #f)
                              ((not (char=? (string-ref haystack i) n0))
                               (outer (+ i 1)))
                              (else (let inner ((j 1))
                                      (cond
                                       ((= j nn) i)
                                       ((char=? (string-ref haystack (+ i j))
                                                (string-ref needle j))
                                        (inner (+ j 1)))
                                       (else (outer (+ i 1)))))))))))))))
