;; Tests for the Unicode normalization of (scm string): string-normalize-nfc,
;; -nfd, -nfkc and -nfkd. The expected values come from Python's unicodedata
;; (Unicode 15.1).

(import (scheme base)
        (scm string)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm string normalize")

;; (input nfc nfd nfkc nfkd)
(define cases
  '(("e\x301;" "\xe9;" "e\x301;" "\xe9;" "e\x301;")
    ("Caf\xe9;" "Caf\xe9;" "Cafe\x301;" "Caf\xe9;" "Cafe\x301;")
    ;; angstrom sign: a singleton, never composed back
    ("\x212b;" "\xc5;" "A\x30a;" "\xc5;" "A\x30a;")
    ("\x2126;" "\x3a9;" "\x3a9;" "\x3a9;" "\x3a9;")
    ("\xfb01;le \xff21;\xb2;" "\xfb01;le \xff21;\xb2;"
     "\xfb01;le \xff21;\xb2;" "file A2" "file A2")
    ;; UAX #15's example
    ("\x1e9b;\x323;" "\x1e9b;\x323;" "\x17f;\x323;\x307;" "\x1e69;"
     "s\x323;\x307;")
    ("a\x328;\x301;" "\x105;\x301;" "a\x328;\x301;" "\x105;\x301;"
     "a\x328;\x301;")
    ("\xac00;" "\xac00;" "\x1100;\x1161;" "\xac00;" "\x1100;\x1161;")
    ;; Hangul jamo
    ("\x1100;\x1161;\x11a8;" "\xac01;" "\x1100;\x1161;\x11a8;" "\xac01;"
     "\x1100;\x1161;\x11a8;")
    ("\xd55c;\xad6d;\xc5b4;" "\xd55c;\xad6d;\xc5b4;"
     "\x1112;\x1161;\x11ab;\x1100;\x116e;\x11a8;\x110b;\x1165;"
     "\xd55c;\xad6d;\xc5b4;"
     "\x1112;\x1161;\x11ab;\x1100;\x116e;\x11a8;\x110b;\x1165;")
    ;; marks reordered by combining class
    ("q\x307;\x323;" "q\x323;\x307;" "q\x323;\x307;" "q\x323;\x307;"
     "q\x323;\x307;")
    ;; excluded from composition
    ("\x958;" "\x915;\x93c;" "\x915;\x93c;" "\x915;\x93c;" "\x915;\x93c;")
    ("\xc5;\x301;" "\x1fa;" "A\x30a;\x301;" "\x1fa;" "A\x30a;\x301;")
    ;; blocked: the same class
    ("x\x300;\x301;\x302;" "x\x300;\x301;\x302;" "x\x300;\x301;\x302;"
     "x\x300;\x301;\x302;" "x\x300;\x301;\x302;")
    ("A\x30a;\x301;" "\x1fa;" "A\x30a;\x301;" "\x1fa;" "A\x30a;\x301;")
    ("\x2460;" "\x2460;" "\x2460;" "1" "1")
    ("\x3000;" "\x3000;" "\x3000;" " " " ")
    ("\xf73;" "\xf71;\xf72;" "\xf71;\xf72;" "\xf71;\xf72;" "\xf71;\xf72;")
    ;; excluded, outside the BMP
    ("\x1d15e;" "\x1d157;\x1d165;" "\x1d157;\x1d165;" "\x1d157;\x1d165;"
     "\x1d157;\x1d165;")
    ("\x344;" "\x308;\x301;" "\x308;\x301;" "\x308;\x301;" "\x308;\x301;")
    ("abc" "abc" "abc" "abc" "abc")
    ("" "" "" "" "")))

(for-each (lambda (c)
            (test-equal (cadr c) (string-normalize-nfc (car c)))
            (test-equal (caddr c) (string-normalize-nfd (car c)))
            (test-equal (list-ref c 3) (string-normalize-nfkc (car c)))
            (test-equal (list-ref c 4) (string-normalize-nfkd (car c))))
          cases)

;; the forms are stable: normalizing again changes nothing
(for-each (lambda (c)
            (test-equal (cadr c) (string-normalize-nfc (caddr c)))
            (test-equal (caddr c) (string-normalize-nfd (cadr c)))
            (test-equal (list-ref c 3)
                        (string-normalize-nfkc (list-ref c 4))))
          cases)

(define (filter-chars keep? l)
  (cond ((null? l) '())
        ((keep? (car l)) (cons (car l) (filter-chars keep? (cdr l))))
        (else (filter-chars keep? (cdr l)))))

;; removing accents: decompose, drop the combining marks
(test-equal "Creme brulee a Zurich"
            (list->string (filter-chars
                           (lambda (c)
                             (not (<= #x300 (char->integer c) #x36f)))
                           (string->list
                            (string-normalize-nfd
                             "Cr\xe8;me br\xfb;l\xe9;e \xe0; Z\xfc;rich")))))

(test-error (string-normalize-nfc 'symbol))

(test-end "scm string normalize")
