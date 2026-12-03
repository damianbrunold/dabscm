;; Tests for (scm codec): quoted-printable and lenient base64.

(import (scheme base)
        (scm codec)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm codec")

(define (qp s . opts) (utf8->string (apply quoted-printable-decode s opts)))

(test-group "quoted-printable decode"
  (test-equal "Grüße, Welt" (qp "Gr=C3=BC=C3=9Fe, =\r\nWelt"))
  (test-equal "Grüße" (qp "Gr=c3=bc=c3=9fe"))
  (test-equal "a b?" (qp "a_b=3F" 'header))
  (test-equal "a_b" (qp "a_b"))
  ;; trailing blanks dropped, soft break with blanks after =, LF only
  (test-equal "x\r\ny z=4" (qp "x  \r\ny =  \nz=4"))
  (test-equal "a=b =x" (qp "a=3db =x"))
  (test-equal "end" (qp "end="))
  (test-equal #u8(0 255) (quoted-printable-decode #u8(61 48 48 61 70 70))))

(test-group "quoted-printable encode"
  (test-equal "Gr=C3=BC=C3=9Fe" (quoted-printable-encode "Grüße"))
  (test-equal "a=20\r\nb=09" (quoted-printable-encode "a \nb\t"))
  (test-equal "a=3Db\r\n" (quoted-printable-encode "a=b\r\n"))
  (test-equal "a=0D=0Ab" (quoted-printable-encode "a\r\nb" 'binary))
  (test-equal (string-append (make-string 75 #\x) "=\r\nxxxxx")
              (quoted-printable-encode (make-string 80 #\x)))
  ;; an escape is never split by a soft line break
  (test-equal (string-append (make-string 74 #\x) "=\r\n=C3=A4")
              (quoted-printable-encode (string-append (make-string 74 #\x)
                                                      "ä")))
  (let
      ((s
        "Lange Zeile mit Ümläuten = und so weiter, die über 76 Zeichen hinausgeht\nund eine zweite."))
    (test-equal (string-append
                 "Lange Zeile mit Ümläuten = und so weiter, die über 76 Zeichen hinausgeht\r\nund eine zweite.")
                (qp (quoted-printable-encode s)))))

(test-group "base64"
  (test-equal "hello" (utf8->string (base64-decode/lenient "aGVs\r\nbG8")))
  (test-equal "hello" (utf8->string (base64-decode/lenient "aGVsbG8=\r\n")))
  (test-equal "hello" (utf8->string (base64-decode/lenient " aGVs bG8 ")))
  (test-equal #u8() (base64-decode/lenient ""))
  (test-equal #u8(0 1 2 255)
              (base64-decode/lenient (string->utf8 "AAEC\n/w==")))
  (test-equal #u8(251 255) (base64-decode/lenient "-_8"))
  ;; a dangling character is ignored, decoding stops at =
  (test-equal "hi" (utf8->string (base64-decode/lenient "aGk=x")))
  (test-equal "hi1" (utf8->string (base64-decode/lenient "aGkx="))))

(test-end "scm codec")
