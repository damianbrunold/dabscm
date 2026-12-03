;; Tests for (scm charset): decoding and encoding mail charsets.

(import (scheme base)
        (scm charset)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm charset")

(define (dec bv cs) (bytevector->string/charset bv cs))
(define fffd (string (integer->char #xFFFD)))

(test-group "names"
  (test-equal "windows-1252" (charset-canonical-name "CP1252"))
  (test-equal "iso-8859-1" (charset-canonical-name 'Latin1))
  (test-equal "utf-8" (charset-canonical-name "UTF-8*de"))
  (test-equal "utf-8" (charset-canonical-name 65001))
  (test-equal #f (charset-canonical-name "big5"))
  (test-equal #t (charset-known? "ISO-8859-15"))
  (test-equal #f (charset-known? "x-unknown"))
  (test-equal "windows-1252" (codepage->charset 1252))
  (test-equal #f (codepage->charset 932)))

(test-group "single-byte"
  (test-equal "€ ä" (dec #u8(#x80 #x20 #xE4) "windows-1252"))
  (test-equal "‘’“”–—" (dec #u8(#x91 #x92 #x93 #x94 #x96 #x97) "cp1252"))
  (test-equal "\x80;" (dec #u8(#x80) "iso-8859-1"))
  (test-equal "€Œ" (dec #u8(#xA4 #xBC) "iso-8859-15"))
  (test-equal "Łš" (dec #u8(#xA3 #xB9) "latin2"))
  (test-equal "čŠ€" (dec #u8(#xE8 #x8A #x80) "windows-1250"))
  (test-equal "Жж" (dec #u8(#xC6 #xE6) 1251))
  (test-equal "Kursbestätigung ÄÖÜß"
              (dec (bytevector-append (string->utf8 "Kursbest") #u8(#x84)
                                      (string->utf8 "tigung ")
                                      #u8(#x8E #x99 #x9A #xE1))
                   "cp437"))
  (let ((all (let ((bv (make-bytevector 256)))
               (do ((i 0 (+ i 1))) ((= i 256) bv) (bytevector-u8-set! bv i i)))))
    (test-equal all (string->bytevector/charset (dec all "cp437") "IBM437")))
  (test-equal (string-append "A" fffd) (dec #u8(#x41 #xE4) "us-ascii"))
  ;; unknown charsets read as windows-1252
  (test-equal "€" (dec #u8(#x80) "x-mac-unknown"))
  (test-equal "bc"
              (bytevector->string/charset #u8(97 98 99 100) "latin1" 1 3)))

(test-group "utf-8"
  (test-equal "äö" (dec #u8(#xC3 #xA4 #xC3 #xB6) "utf-8"))
  ;; invalid bytes and surrogates become U+FFFD, the rest is kept
  (test-equal (string-append "A" fffd "ä" fffd fffd fffd)
              (dec #u8(#x41 #xE4 #xC3 #xA4 #xED #xA0 #x80) "UTF-8"))
  (test-equal (string-append fffd "x") (dec #u8(#xC3 #x78) "utf-8"))
  ;; a character beyond U+FFFF in an otherwise invalid sequence
  (test-equal (utf8->string #u8(#xF0 #x9F #x98 #x80))
              (string-copy (dec #u8(#xF0 #x9F #x98 #x80 #xFF) "utf-8")
                           0
                           (string-length
                            (utf8->string #u8(#xF0 #x9F #x98 #x80))))))

(test-group "auto"
  (test-equal "ä" (dec #u8(#xC3 #xA4) 'auto))
  (test-equal "äA" (dec #u8(#xE4 #x41) 'auto))
  (test-equal "€" (dec #u8(#x80) #f))
  (test-equal "x" (dec #u8(#x78) "auto")))

(test-group "utf-16"
  (test-equal "Aä" (dec #u8(#x41 0 #xE4 0) "utf-16le"))
  (test-equal "Aä" (dec #u8(0 #x41 0 #xE4) "utf-16be"))
  (test-equal "Aä" (dec #u8(#x41 0 #xE4 0) 1200))
  (test-equal "A" (dec #u8(#xFF #xFE #x41 0) "utf-16"))
  (test-equal "A" (dec #u8(#xFE #xFF 0 #x41) "utf-16"))
  (test-equal "A" (dec #u8(0 #x41) "utf-16"))
  (test-equal (utf8->string #u8(#xF0 #x9F #x98 #x80))
              (dec #u8(#x3D #xD8 #x00 #xDE) "utf-16le"))
  ;; a lone surrogate, an odd last byte
  (test-equal (string-append fffd "A")
              (dec #u8(#x3D #xD8 #x41 0 #x42) "utf-16le")))

(test-group "encoding"
  (test-equal #u8(128 32 228)
              (string->bytevector/charset "€ ä" "windows-1252"))
  (test-equal #u8(163 63) (string->bytevector/charset "Ł€" "iso-8859-2"))
  (test-equal #u8(164 166 188 63)
              (string->bytevector/charset "€ŠŒ‰" "iso-8859-15"))
  (test-equal #u8(228 63) (string->bytevector/charset "ä€" "latin1"))
  (test-equal #u8(65 63) (string->bytevector/charset "Aä" "us-ascii"))
  (test-equal #u8(195 164) (string->bytevector/charset "ä" "utf-8"))
  (test-equal #u8(65 0 228 0) (string->bytevector/charset "Aä" "utf-16le"))
  (test-equal #u8(254 255 0 65) (string->bytevector/charset "A" "utf-16"))
  (test-equal #u8(61 216 0 222)
              (string->bytevector/charset
               (utf8->string #u8(#xF0 #x9F #x98 #x80))
               "utf-16le"))
  (test-error (string->bytevector/charset "a" "big5"))
  ;; round trip of every windows-1252 character
  (let
      ((all (let ((bv (make-bytevector 256)))
              (do ((i 0 (+ i 1))) ((= i 256) bv)
                (bytevector-u8-set! bv i i)))))
    (test-equal all
                (string->bytevector/charset (dec all "windows-1252")
                                            "windows-1252"))
    (test-equal all
                (string->bytevector/charset (dec all "iso-8859-2")
                                            "iso-8859-2"))
    (test-equal all
                (string->bytevector/charset (dec all "iso-8859-15")
                                            "iso-8859-15"))))

(test-end "scm charset")
