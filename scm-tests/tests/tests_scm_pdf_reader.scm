;; Tests for (scm pdf reader).

(import (scheme base)
        (scheme file)
        (scm compression)
        (scm crypto)
        (scm fs)
        (prefix (scm pdf) w:)
        (scm pdf reader)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm pdf reader")

(define dir (mktempdir '(prefix . "scm-pdf-reader-test")))
(define (path name) (string-append dir "/" name))

;; --- helpers --------------------------------------------------------------

(define (latin1 s)
  (let* ((n (string-length s))
         (bv (make-bytevector n)))
    (do ((i 0 (+ i 1))) ((= i n) bv)
      (bytevector-u8-set! bv i (char->integer (string-ref s i))))))

;; The position of the bytes of string pat in bv, searching from the end.
(define (find-last bv pat)
  (let ((p (latin1 pat)))
    (let loop ((i (- (bytevector-length bv) (bytevector-length p))))
      (cond ((< i 0) #f)
            ((equal? (bytevector-copy bv i (+ i (bytevector-length p))) p) i)
            (else (loop (- i 1)))))))

(define (pad10 n)
  (let ((s (number->string n)))
    (string-append (make-string (- 10 (string-length s)) #\0) s)))

;; A PDF from object bodies (object i+1 is the i-th string) with a
;; classic xref table; trailer is the text inside << >> of the trailer.
(define (make-pdf-bytes objects trailer)
  (let loop ((objs objects) (num 1) (acc "%PDF-1.4\n") (offsets '()))
    (if (null? objs)
        (let* ((xref-pos (string-length acc))
               (n (+ (length objects) 1)))
          (latin1 (string-append acc "xref\n0 "
                                 (number->string n)
                                 "\n0000000000 65535 f \n"
                                 (apply
                                  string-append
                                  (map (lambda (o)
                                         (string-append (pad10 o)
                                                        " 00000 n \n"))
                                       (reverse offsets)))
                                 "trailer\n<< /Size "
                                 (number->string n)
                                 " "
                                 trailer
                                 " >>\n"
                                 "startxref\n"
                                 (number->string xref-pos)
                                 "\n%%EOF\n")))
        (loop (cdr objs)
              (+ num 1)
              (string-append acc
                             (number->string num)
                             " 0 obj\n"
                             (car objs)
                             "\nendobj\n")
              (cons (string-length acc) offsets)))))

(define (op-names ops) (map car ops))

;; --- fixtures (base64) ---------------------------------------------------------

(define fx-objstm
  (base64-decode (string-append
                  "JVBERi0xLjUKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIg"
                  "MCBSL091dGxpbmVzIDcgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4KZW5kb2Jq"
                  "Cgo4IDAgb2JqCjw8L1RpdGxlKEZpeHR1cmUpL0F1dGhvcihUZXN0ZXIpPj4KZW5k"
                  "b2JqCgo5IDAgb2JqCjw8L0ZpbHRlci9GbGF0ZURlY29kZS9MZW5ndGggNTI+Pgpz"
                  "dHJlYW0KeJwr5HIK4dJ3M1QwNFIISeMyMlAwNVAISeHS8EjNyclXCHBx01QIyeJy"
                  "DeEK5AIA3f8KFwplbmRzdHJlYW0KZW5kb2JqCgoxMCAwIG9iago8PC9UeXBlL09i"
                  "alN0bS9GaXJzdCAzMy9OIDYvTGVuZ3RoIDI0OC9GaWx0ZXIvRmxhdGVEZWNvZGU+"
                  "PgpzdHJlYW0KeJyNUE1LAzEQ/Stz1NMk2dVtoQSsWgSVSiv4sewh7g4lEBLZZMX+"
                  "eye71nrTHCYzL/NeHk+BgAJKCSXIooIzUHIG56DmAiooyhksFvi4fyd8MDuKeGu7"
                  "WBfM2TCBa4OXYfAJlNa/F7n0lOG8g/fUWbMMn7XgUQkBUogGNxTD0LcUmbgKPuVL"
                  "sgFmaD4s7BNrRJhP0D/1WTv/8af+UTA/4nZ4S3nIiMSliTTCN+Q+KNnW4LVvQ2f9"
                  "Dp+sv/DRHuZJxyZHJ1tqg+9OD+aq0dwVxVSPWeHzy+t3AH5wrjk6WA/JWc/xrmwf"
                  "E8eft+/MTztlLLX+Ai0afuQKZW5kc3RyZWFtCmVuZG9iagoKMTEgMCBvYmoKPDwv"
                  "VHlwZS9YUmVmL0luZm8gOCAwIFIvUm9vdCAxIDAgUi9TaXplIDEyL1dbMSA0IDFd"
                  "L0luZGV4WzAgMTJdL0xlbmd0aCA0Ny9GaWx0ZXIvRmxhdGVEZWNvZGU+PgpzdHJl"
                  "YW0KeJxjYAABRiAWYGACklwQkhFMMoFJZjDJAiZZQSqTwOqngkhGXhDJlMIAACNa"
                  "AdgKZW5kc3RyZWFtCmVuZG9iagoKc3RhcnR4cmVmCjYxMgolJUVPRgo=")))

(define fx-linear
  (base64-decode (string-append
                  "JVBERi0xLjQKJcK1wrYKCjIgMCBvYmoKPDwvTGluZWFyaXplZCAxL0wgMTQzOC9I"
                  "WzEwOTcgMTUzXS9PIDYvRSAxMjUwL04gMi9UIDEzNTMvUCAwPj4KZW5kb2JqCgoK"
                  "CgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoK"
                  "CgoKCgoKCnhyZWYKMiAxMAowMDAwMDAwMDE2IDAwMDAwIG4gCjAwMDAwMDA0NDAg"
                  "MDAwMDAgbiAKMDAwMDAwMDQ5OCAwMDAwMCBuIAowMDAwMDAwNTQ5IDAwMDAwIG4g"
                  "CjAwMDAwMDA2MzIgMDAwMDAgbiAKMDAwMDAwMDc1MiAwMDAwMCBuIAowMDAwMDAw"
                  "ODQxIDAwMDAwIG4gCjAwMDAwMDA5NTQgMDAwMDAgbiAKMDAwMDAwMTAzMCAwMDAw"
                  "MCBuIAowMDAwMDAxMDk3IDAwMDAwIG4gCgp0cmFpbGVyCjw8L1NpemUgMTIvSW5m"
                  "byA0IDAgUi9Sb290IDUgMCBSL1ByZXYgMTM0OD4+CnN0YXJ0eHJlZgowCiUlRU9G"
                  "CgoKCgoKCgozIDAgb2JqCjw8L1R5cGUvUGFnZXMvS2lkc1s4IDAgUiAxIDAgUl0v"
                  "Q291bnQgMj4+CmVuZG9iagoKNCAwIG9iago8PC9UaXRsZShGaXh0dXJlKS9BdXRo"
                  "b3IoVGVzdGVyKT4+CmVuZG9iagoKNSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFn"
                  "ZXMgMyAwIFIvT3V0bGluZXMgMTAgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4K"
                  "ZW5kb2JqCgo2IDAgb2JqCjw8L0ZpbHRlci9GbGF0ZURlY29kZS9MZW5ndGggNTI+"
                  "PgpzdHJlYW0KeJwr5HIK4dJ3M1QwNFIISeMyMlAwNVAISeHS8EjNyclXCHBx01QI"
                  "yeJyDeEK5AIA3f8KFwplbmRzdHJlYW0KZW5kb2JqCgo3IDAgb2JqCjw8L1R5cGUv"
                  "Rm9udC9TdWJ0eXBlL1R5cGUxL0Jhc2VGb250L0hlbHZldGljYS9FbmNvZGluZy9X"
                  "aW5BbnNpRW5jb2Rpbmc+PgplbmRvYmoKCjggMCBvYmoKPDwvVHlwZS9QYWdlL1Bh"
                  "cmVudCAzIDAgUi9NZWRpYUJveFswIDAgMjAwIDEwMF0vUmVzb3VyY2VzPDwvRm9u"
                  "dDw8L0YxIDcgMCBSPj4+Pi9Db250ZW50cyA2IDAgUj4+CmVuZG9iagoKOSAwIG9i"
                  "ago8PC9UaXRsZShTZWNvbmQpL1BhcmVudCAxMCAwIFIvRGVzdFsxIDAgUi9YWVog"
                  "MCAyMDAgbnVsbF0+PgplbmRvYmoKCjEwIDAgb2JqCjw8L1R5cGUvT3V0bGluZXMv"
                  "Rmlyc3QgOSAwIFIvTGFzdCA5IDAgUi9Db3VudCAxPj4KZW5kb2JqCgoxMSAwIG9i"
                  "ago8PC9TIDQzL0xlbmd0aCA3MT4+CnN0cmVhbQoAAAABAAADSQADAAAESQAIAAAA"
                  "AAAAAAAAAAAIAAIAAgAAAACAALTAAAC0AAAAAAAAAAAAAAADAAAAAwAAAAAAQwAG"
                  "1WvYAAplbmRzdHJlYW0KZW5kb2JqCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoK"
                  "CgoxIDAgb2JqCjw8L1R5cGUvUGFnZS9QYXJlbnQgMyAwIFIvTWVkaWFCb3hbMCAw"
                  "IDEwMCAyMDBdL1Jlc291cmNlczw8L0ZvbnQ8PC9GMSA3IDAgUj4+Pj4+PgplbmRv"
                  "YmoKCnhyZWYKMCAyCjAwMDAwMDAwMDAgMDAwMDEgZiAKMDAwMDAwMTI1MCAwMDAw"
                  "MCBuIAoKdHJhaWxlcgo8PC9TaXplIDI+PgpzdGFydHhyZWYKMTUxCiUlRU9GCg==")))

(define fx-rc4-40
  (base64-decode (string-append
                  "JVBERi0xLjQKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIg"
                  "MCBSL091dGxpbmVzIDcgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4KZW5kb2Jq"
                  "CgoyIDAgb2JqCjw8L1R5cGUvUGFnZXMvS2lkc1szIDAgUiA0IDAgUl0vQ291bnQg"
                  "Mj4+CmVuZG9iagoKMyAwIG9iago8PC9UeXBlL1BhZ2UvUGFyZW50IDIgMCBSL01l"
                  "ZGlhQm94WzAgMCAyMDAgMTAwXS9SZXNvdXJjZXM8PC9Gb250PDwvRjEgNSAwIFI+"
                  "Pj4+L0NvbnRlbnRzIDkgMCBSPj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFn"
                  "ZS9QYXJlbnQgMiAwIFIvTWVkaWFCb3hbMCAwIDEwMCAyMDBdL1Jlc291cmNlczw8"
                  "L0ZvbnQ8PC9GMSA1IDAgUj4+Pj4+PgplbmRvYmoKCjUgMCBvYmoKPDwvVHlwZS9G"
                  "b250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbnQvSGVsdmV0aWNhL0VuY29kaW5nL1dp"
                  "bkFuc2lFbmNvZGluZz4+CmVuZG9iagoKNiAwIG9iago8PC9UaXRsZTw5OTI3NjQ4"
                  "MzNCNjU+L1BhcmVudCA3IDAgUi9EZXN0WzQgMCBSL1hZWiAwIDIwMCBudWxsXT4+"
                  "CmVuZG9iagoKNyAwIG9iago8PC9UeXBlL091dGxpbmVzL0ZpcnN0IDYgMCBSL0xh"
                  "c3QgNiAwIFIvQ291bnQgMT4+CmVuZG9iagoKOCAwIG9iago8PC9UaXRsZTwwOThB"
                  "NzNFMTQzOThBMj4vQXV0aG9yPDFCODY3OEUxNTM5OD4+PgplbmRvYmoKCjkgMCBv"
                  "YmoKPDwvRmlsdGVyL0ZsYXRlRGVjb2RlL0xlbmd0aCA1Mj4+CnN0cmVhbQpGF24J"
                  "mvUgV50FqSUJFPNmaNbQJhRCraAJf++MssGb8gCQC/ppyn/Vsup1pRqODf2JaqAc"
                  "CmVuZHN0cmVhbQplbmRvYmoKCnhyZWYKMCAxMAowMDAwMDAwMDAwIDY1NTM2IGYg"
                  "CjAwMDAwMDAwMTYgMDAwMDAgbiAKMDAwMDAwMDA5OCAwMDAwMCBuIAowMDAwMDAw"
                  "MTU2IDAwMDAwIG4gCjAwMDAwMDAyNjkgMDAwMDAgbiAKMDAwMDAwMDM2NyAwMDAw"
                  "MCBuIAowMDAwMDAwNDU2IDAwMDAwIG4gCjAwMDAwMDA1MzcgMDAwMDAgbiAKMDAw"
                  "MDAwMDYwMyAwMDAwMCBuIAowMDAwMDAwNjY3IDAwMDAwIG4gCgp0cmFpbGVyCjw8"
                  "L1NpemUgMTAvSW5mbyA4IDAgUi9Sb290IDEgMCBSL0lEWzwwQzA2RDg0NzRFOTgx"
                  "N0M0MThCQUQ2QjE0OUMyNTgzQz48QTE0NzE2NEI1MERGNTcxMzE4MDM2OENBMjEw"
                  "Rjc5NzQ+XS9FbmNyeXB0PDwvRmlsdGVyL1N0YW5kYXJkL1IgMi9WIDEvTGVuZ3Ro"
                  "IDQwL1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvTzxDOTI0MjI2ODdGQUNFRTY4"
                  "NkUzNzNGMTBCNUM3RDA0NzM4MDUzMTUyRjdFMkVFMzBFMTFDNjlFQzQ0MjU3NkFC"
                  "Pi9VPDU5MjExRjlFODkyNDgwNDg5MjMyQjFGRDM1RkNDMTUwRDY3NzJDNTJCOUI4"
                  "RkUxNDhERTRCNjQyQ0U5QUI5MEQ+Pj4+PgpzdGFydHhyZWYKNzg3CiUlRU9GCg==")))

(define fx-rc4-128
  (base64-decode (string-append
                  "JVBERi0xLjQKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIg"
                  "MCBSL091dGxpbmVzIDcgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4KZW5kb2Jq"
                  "CgoyIDAgb2JqCjw8L1R5cGUvUGFnZXMvS2lkc1szIDAgUiA0IDAgUl0vQ291bnQg"
                  "Mj4+CmVuZG9iagoKMyAwIG9iago8PC9UeXBlL1BhZ2UvUGFyZW50IDIgMCBSL01l"
                  "ZGlhQm94WzAgMCAyMDAgMTAwXS9SZXNvdXJjZXM8PC9Gb250PDwvRjEgNSAwIFI+"
                  "Pj4+L0NvbnRlbnRzIDkgMCBSPj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFn"
                  "ZS9QYXJlbnQgMiAwIFIvTWVkaWFCb3hbMCAwIDEwMCAyMDBdL1Jlc291cmNlczw8"
                  "L0ZvbnQ8PC9GMSA1IDAgUj4+Pj4+PgplbmRvYmoKCjUgMCBvYmoKPDwvVHlwZS9G"
                  "b250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbnQvSGVsdmV0aWNhL0VuY29kaW5nL1dp"
                  "bkFuc2lFbmNvZGluZz4+CmVuZG9iagoKNiAwIG9iago8PC9UaXRsZTw0Qzk4OTRC"
                  "NzA5Q0M+L1BhcmVudCA3IDAgUi9EZXN0WzQgMCBSL1hZWiAwIDIwMCBudWxsXT4+"
                  "CmVuZG9iagoKNyAwIG9iago8PC9UeXBlL091dGxpbmVzL0ZpcnN0IDYgMCBSL0xh"
                  "c3QgNiAwIFIvQ291bnQgMT4+CmVuZG9iagoKOCAwIG9iago8PC9UaXRsZTw2MUQ4"
                  "MkYzNjlCNzJCRD4vQXV0aG9yPDczRDQyNDM2OEI3Mj4+PgplbmRvYmoKCjkgMCBv"
                  "YmoKPDwvRmlsdGVyL0ZsYXRlRGVjb2RlL0xlbmd0aCA1Mj4+CnN0cmVhbQple/Z1"
                  "zBOvJhrK8V4xOBQV0e78bQmvnL+DaFmSpOZOJ+MjgrKUnNLynNAZKrOJH0tY2LRz"
                  "CmVuZHN0cmVhbQplbmRvYmoKCnhyZWYKMCAxMAowMDAwMDAwMDAwIDY1NTM2IGYg"
                  "CjAwMDAwMDAwMTYgMDAwMDAgbiAKMDAwMDAwMDA5OCAwMDAwMCBuIAowMDAwMDAw"
                  "MTU2IDAwMDAwIG4gCjAwMDAwMDAyNjkgMDAwMDAgbiAKMDAwMDAwMDM2NyAwMDAw"
                  "MCBuIAowMDAwMDAwNDU2IDAwMDAwIG4gCjAwMDAwMDA1MzcgMDAwMDAgbiAKMDAw"
                  "MDAwMDYwMyAwMDAwMCBuIAowMDAwMDAwNjY3IDAwMDAwIG4gCgp0cmFpbGVyCjw8"
                  "L1NpemUgMTAvSW5mbyA4IDAgUi9Sb290IDEgMCBSL0lEWzwwQzA2RDg0NzRFOTgx"
                  "N0M0MThCQUQ2QjE0OUMyNTgzQz48QTE0NzE2NEI1MERGNTcxMzE4MDM2OENBMjEw"
                  "Rjc5NzQ+XS9FbmNyeXB0PDwvRmlsdGVyL1N0YW5kYXJkL1IgMy9WIDIvTGVuZ3Ro"
                  "IDEyOC9QIC00L0VuY3J5cHRNZXRhZGF0YSB0cnVlL088MEJBMzgzNUY4OEY5MDM4"
                  "OEU3NEU1NDU4NDEyNUNFMTQyQkUwREUyNEM2QjBEMzc3NDZFMDc1Qjg5MTc1NjY3"
                  "MT4vVTxFRDVBRUU0ODQzREM1MDdCRTE2NzI0M0U2NUQ5MjI2NzI4QkY0RTVFNEU3"
                  "NThBNDE2NDAwNEU1NkZGRkEwMTA4Pj4+Pj4Kc3RhcnR4cmVmCjc4NwolJUVPRgo=")))

(define fx-aes-128
  (base64-decode (string-append
                  "JVBERi0xLjQKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIg"
                  "MCBSL091dGxpbmVzIDcgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4KZW5kb2Jq"
                  "CgoyIDAgb2JqCjw8L1R5cGUvUGFnZXMvS2lkc1szIDAgUiA0IDAgUl0vQ291bnQg"
                  "Mj4+CmVuZG9iagoKMyAwIG9iago8PC9UeXBlL1BhZ2UvUGFyZW50IDIgMCBSL01l"
                  "ZGlhQm94WzAgMCAyMDAgMTAwXS9SZXNvdXJjZXM8PC9Gb250PDwvRjEgNSAwIFI+"
                  "Pj4+L0NvbnRlbnRzIDkgMCBSPj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFn"
                  "ZS9QYXJlbnQgMiAwIFIvTWVkaWFCb3hbMCAwIDEwMCAyMDBdL1Jlc291cmNlczw8"
                  "L0ZvbnQ8PC9GMSA1IDAgUj4+Pj4+PgplbmRvYmoKCjUgMCBvYmoKPDwvVHlwZS9G"
                  "b250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbnQvSGVsdmV0aWNhL0VuY29kaW5nL1dp"
                  "bkFuc2lFbmNvZGluZz4+CmVuZG9iagoKNiAwIG9iago8PC9UaXRsZTw1OTY2MTRE"
                  "QTg1QjMzQTlBRTk0QTFDNTc5MEFDNzMxMEREQzJGMTM4NzI2NUMyMkJGOTQzNjFG"
                  "MTczM0MyM0FFPi9QYXJlbnQgNyAwIFIvRGVzdFs0IDAgUi9YWVogMCAyMDAgbnVs"
                  "bF0+PgplbmRvYmoKCjcgMCBvYmoKPDwvVHlwZS9PdXRsaW5lcy9GaXJzdCA2IDAg"
                  "Ui9MYXN0IDYgMCBSL0NvdW50IDE+PgplbmRvYmoKCjggMCBvYmoKPDwvVGl0bGU8"
                  "MzkyOTdDOEZERUEwOTRGOEUyNjI2QjgxRDYzNUU4NDBERjgwMEJCNDMxMzMzQjg0"
                  "QkZDOUQ5NEExQTc3QjVCNj4vQXV0aG9yPEU4NzQ5OTFGRTg1NEQ1RURGODQxNzE4"
                  "RkQwNjcxQjU0Q0MzQjkyMEM1NDFBQUI4MDQxMDQxNkI5QUUxRTU0MEY+Pj4KZW5k"
                  "b2JqCgo5IDAgb2JqCjw8L0ZpbHRlci9GbGF0ZURlY29kZS9MZW5ndGggODA+Pgpz"
                  "dHJlYW0Kq0xWZtKaElvD++fr/h3uvcrM/oWaopO8976USS629cyY9s7ub8QRteIx"
                  "qqhCWH63C2ysw98ucg/y/XUReLMfWhc39kDumLsnzHLkOxGVJxAKZW5kc3RyZWFt"
                  "CmVuZG9iagoKeHJlZgowIDEwCjAwMDAwMDAwMDAgNjU1MzYgZiAKMDAwMDAwMDAx"
                  "NiAwMDAwMCBuIAowMDAwMDAwMDk4IDAwMDAwIG4gCjAwMDAwMDAxNTYgMDAwMDAg"
                  "biAKMDAwMDAwMDI2OSAwMDAwMCBuIAowMDAwMDAwMzY3IDAwMDAwIG4gCjAwMDAw"
                  "MDA0NTYgMDAwMDAgbiAKMDAwMDAwMDU4OSAwMDAwMCBuIAowMDAwMDAwNjU1IDAw"
                  "MDAwIG4gCjAwMDAwMDA4MjEgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSAxMC9J"
                  "bmZvIDggMCBSL1Jvb3QgMSAwIFIvSURbPDBDMDZEODQ3NEU5ODE3QzQxOEJBRDZC"
                  "MTQ5QzI1ODNDPjxBMTQ3MTY0QjUwREY1NzEzMTgwMzY4Q0EyMTBGNzk3ND5dL0Vu"
                  "Y3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiA0L1YgNC9MZW5ndGggMTI4L1AgLTQv"
                  "RW5jcnlwdE1ldGFkYXRhIHRydWUvU3RtRi9TdGRDRi9TdHJGL1N0ZENGL0NGPDwv"
                  "U3RkQ0Y8PC9BdXRoRXZlbnQvRG9jT3Blbi9DRk0vQUVTVjIvTGVuZ3RoIDE2Pj4+"
                  "Pi9PPDBCQTM4MzVGODhGOTAzODhFNzRFNTQ1ODQxMjVDRTE0MkJFMERFMjRDNkIw"
                  "RDM3NzQ2RTA3NUI4OTE3NTY2NzE+L1U8RUQ1QUVFNDg0M0RDNTA3QkUxNjcyNDNF"
                  "NjVEOTIyNjcyOEJGNEU1RTRFNzU4QTQxNjQwMDRFNTZGRkZBMDEwOD4+Pj4+CnN0"
                  "YXJ0eHJlZgo5NjkKJSVFT0YK")))

(define fx-aes-256
  (base64-decode (string-append
                  "JVBERi0xLjQKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIg"
                  "MCBSL091dGxpbmVzIDcgMCBSL1BhZ2VNb2RlL1VzZU91dGxpbmVzPj4KZW5kb2Jq"
                  "CgoyIDAgb2JqCjw8L1R5cGUvUGFnZXMvS2lkc1szIDAgUiA0IDAgUl0vQ291bnQg"
                  "Mj4+CmVuZG9iagoKMyAwIG9iago8PC9UeXBlL1BhZ2UvUGFyZW50IDIgMCBSL01l"
                  "ZGlhQm94WzAgMCAyMDAgMTAwXS9SZXNvdXJjZXM8PC9Gb250PDwvRjEgNSAwIFI+"
                  "Pj4+L0NvbnRlbnRzIDkgMCBSPj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFn"
                  "ZS9QYXJlbnQgMiAwIFIvTWVkaWFCb3hbMCAwIDEwMCAyMDBdL1Jlc291cmNlczw8"
                  "L0ZvbnQ8PC9GMSA1IDAgUj4+Pj4+PgplbmRvYmoKCjUgMCBvYmoKPDwvVHlwZS9G"
                  "b250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbnQvSGVsdmV0aWNhL0VuY29kaW5nL1dp"
                  "bkFuc2lFbmNvZGluZz4+CmVuZG9iagoKNiAwIG9iago8PC9UaXRsZTw2QjVGRkM0"
                  "Mzc5QzMyODFEN0Q1NEU0MEFBRDUzNzcxNEJFOUY3N0QwNEQzNkE2ODk3REY4MjhF"
                  "MERFMzRCRTBCPi9QYXJlbnQgNyAwIFIvRGVzdFs0IDAgUi9YWVogMCAyMDAgbnVs"
                  "bF0+PgplbmRvYmoKCjcgMCBvYmoKPDwvVHlwZS9PdXRsaW5lcy9GaXJzdCA2IDAg"
                  "Ui9MYXN0IDYgMCBSL0NvdW50IDE+PgplbmRvYmoKCjggMCBvYmoKPDwvVGl0bGU8"
                  "MjBCMEU2QzNGMUYwMkZDRTBDMkExRkVFOTgyQkQwQ0Q2RTY5OUUyMzc4QjNEOEI5"
                  "OTc0NjVEQTRBQTUzQ0FGMT4vQXV0aG9yPDAxQjlDMzFFQTBGNTk2QzYwQUQ5NjIz"
                  "N0YyRTFCM0RFMEM3RTAxQTcwRUE0Q0NBMTFFRjA4QjVFMzNGODMwMkU+Pj4KZW5k"
                  "b2JqCgo5IDAgb2JqCjw8L0ZpbHRlci9GbGF0ZURlY29kZS9MZW5ndGggODA+Pgpz"
                  "dHJlYW0KvMclsp9ml+11wA/YIhsqvmhO9WMt+pJKkhQHv15hN7MiCb57I3vRwHCU"
                  "qAEau57Z4E6TU1U9SqYy4ho8/kSDiak5nXdXPr1ZZ3lqtgvh+iwKZW5kc3RyZWFt"
                  "CmVuZG9iagoKeHJlZgowIDEwCjAwMDAwMDAwMDAgNjU1MzYgZiAKMDAwMDAwMDAx"
                  "NiAwMDAwMCBuIAowMDAwMDAwMDk4IDAwMDAwIG4gCjAwMDAwMDAxNTYgMDAwMDAg"
                  "biAKMDAwMDAwMDI2OSAwMDAwMCBuIAowMDAwMDAwMzY3IDAwMDAwIG4gCjAwMDAw"
                  "MDA0NTYgMDAwMDAgbiAKMDAwMDAwMDU4OSAwMDAwMCBuIAowMDAwMDAwNjU1IDAw"
                  "MDAwIG4gCjAwMDAwMDA4MjEgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSAxMC9J"
                  "bmZvIDggMCBSL1Jvb3QgMSAwIFIvSURbPDBDMDZEODQ3NEU5ODE3QzQxOEJBRDZC"
                  "MTQ5QzI1ODNDPjxBMTQ3MTY0QjUwREY1NzEzMTgwMzY4Q0EyMTBGNzk3ND5dL0Vu"
                  "Y3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiA2L1YgNS9MZW5ndGggMjU2L1AgLTQv"
                  "RW5jcnlwdE1ldGFkYXRhIHRydWUvU3RtRi9TdGRDRi9TdHJGL1N0ZENGL0NGPDwv"
                  "U3RkQ0Y8PC9BdXRoRXZlbnQvRG9jT3Blbi9DRk0vQUVTVjMvTGVuZ3RoIDMyPj4+"
                  "Pi9PPDYyRTNGNThEMzg4OUYwMTQ5QjA2MTFBQkI2MkU4NzYyQzdEN0NCRUE5NDJE"
                  "MjMzQjk4RDNERTFBNUIyODMzRkFBQjRDNTY2NkQyOUExMjVCQzNGQkU3RUJGRTFE"
                  "RUVCRD4vVTwxREE4NkFCOUQ5MUJBNUQ2MTIyNTkxRDc3QUYwMjc1OTc4NjJFMjE2"
                  "RTIxNENDNzMwMTNGMEJEQUQzQjc3N0VBRTg3NDk5MUZFODU0RDVFREY4NDE3MThG"
                  "RDA2NzFCNTQ+L09FPDEwRTExNjMzQTdBNkVDNDc2NjgxNTFGQUJGMjY3NDNCMDAw"
                  "RjRBMTQ5NDUxNjk0MDQxQTdCOUE5NUJEMTRDNDU+L1VFPEQ5QUUxQkQxMUVEQzRB"
                  "MEQ4MUVBQjQyNDE2M0U0OUYyQkZGREJCNDRBMDU4QUJDODU4MkU5MzMxMjEwRkFD"
                  "NTE+L1Blcm1zPDk3QTFCOTc0QkYwQjQ4RTBGNENCREZDMUM0NUZCMTM3Pj4+Pj4K"
                  "c3RhcnR4cmVmCjk2OQolJUVPRgo=")))

;; --- a document written by (scm pdf) ---------------------------------------

(define written
  (let* ((doc (w:make-pdf))
         (p1 (w:pdf-add-page! doc 200 100))
         (helv (w:pdf-use-font doc 'helvetica)))
    (w:pdf-draw-text p1 helv 12 20 50 "Hello PDF")
    (let ((p2 (w:pdf-add-page! doc w:pdf-page-size-a4)))
      (w:pdf-set-metadata! doc
                           'title
                           "Grüße"
                           'author
                           "Anna Muster"
                           'creation-date
                           "D:20260301101500+01'00")
      (let ((ch (w:pdf-add-outline! doc p1 "Chapter")))
        (w:pdf-add-outline! doc p2 "Section" 'parent ch)))
    (w:pdf->bytevector doc)))

(let ((d (read-pdf-from-bytevector written)))
  (test-assert (pdf-document? d))
  (test-equal 2 (pdf-page-count d))
  (test-equal "1.4" (pdf-version d))
  (test-equal #f (pdf-encrypted? d))
  (test-equal '((0 0 200 100) (0 0 595 842))
              (map pdf-page-media-box (pdf-pages d)))
  (test-equal '(0 1) (map pdf-page-index (pdf-pages d)))
  (test-equal '(200 595) (map pdf-page-width (pdf-pages d)))
  (test-equal '(100 842) (map pdf-page-height (pdf-pages d)))
  (test-equal '(0 0) (map pdf-page-rotation (pdf-pages d)))
  (test-equal 'Catalog (pdf-dict-ref (pdf-root d) 'Type))
  (test-equal "Grüße" (cdr (assq 'Title (pdf-info d))))
  (test-equal "Anna Muster" (cdr (assq 'Author (pdf-info d))))
  ;; outline
  (let ((o (pdf-outline d)))
    (test-equal '("Chapter") (map pdf-outline-item-title o))
    (test-equal '(0) (map pdf-outline-item-page o))
    (test-equal '("Section")
                (map pdf-outline-item-title
                     (pdf-outline-item-children (car o))))
    (test-equal '(1)
                (map pdf-outline-item-page
                     (pdf-outline-item-children (car o)))))
  ;; content
  (let* ((page (car (pdf-pages d)))
         (ops (pdf-content-operations (pdf-stream-data
                                       (car (pdf-page-contents page))))))
    (test-equal '("q" "BT" "Tf" "Td" "Tj" "ET" "Q") (op-names ops))
    (test-equal '("Tf" F1 12) (assoc "Tf" ops))
    (test-equal "Hello PDF"
                (utf8->string (pdf-string-bytes (cadr (assoc "Tj" ops)))))
    (test-assert (pdf-dict? (pdf-resolve
                             d
                             (pdf-dict-ref (pdf-page-resources page)
                                           'Font)))))
  (test-equal '() (pdf-page-contents (cadr (pdf-pages d))))
  ;; objects
  (test-assert (pair? (pdf-object-numbers d)))
  (test-assert (pdf-null? (pdf-object d 9999))))

;; read-pdf and read-pdf-meta on a file
(let ((f (path "written.pdf")))
  (let ((p (open-binary-output-file f)))
    (write-bytevector written p)
    (close-port p))
  (test-equal 2 (pdf-page-count (read-pdf f)))
  (let ((m (read-pdf-meta f)))
    (test-equal "Grüße" (cdr (assq 'title m)))
    (test-equal "Anna Muster" (cdr (assq 'creator m)))
    (test-equal "2026-03-01T10:15:00+01:00" (cdr (assq 'created m)))
    (test-equal 2 (cdr (assq 'pages m)))
    (test-equal "1.4" (cdr (assq 'pdf-version m)))
    (test-equal #f (cdr (assq 'encrypted m)))
    (test-equal #f (assq 'subject m))))

(test-error (read-pdf-from-bytevector (string->utf8 "no pdf at all")))

;; --- the page tree: inherited attributes ------------------------------------

(define tree
  (make-pdf-bytes (list "<< /Type /Catalog /Pages 2 0 R >>"
                        (string-append
                         "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 3"
                         " /MediaBox [0 0 600 800] /Rotate 90"
                         " /Resources << /Font << /F1 6 0 R >> >> >>")
                        "<< /Type /Page /Parent 2 0 R /CropBox [10 20 300 400] >>"
                        "<< /Type /Pages /Parent 2 0 R /Kids [5 0 R] /Count 1 /Rotate -90 >>"
                        "<< /Type /Page /Parent 4 0 R /MediaBox [800 600 0 0] /Rotate 180 >>"
                        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
                  "/Root 1 0 R"))

(let* ((d (read-pdf-from-bytevector tree))
       (pages (pdf-pages d)))
  (test-equal 2 (length pages))
  (test-equal '((0 0 600 800) (0 0 800 600)) (map pdf-page-media-box pages))
  (test-equal '((10 20 300 400) (0 0 800 600)) (map pdf-page-crop-box pages))
  (test-equal '(90 180) (map pdf-page-rotation pages))
  ;; a page turned by 90 degrees is displayed landscape
  (test-equal '(380 800) (map pdf-page-width pages))
  (test-equal '(290 600) (map pdf-page-height pages))
  (test-equal 'Helvetica
              (pdf-dict-ref (pdf-resolve
                             d
                             (pdf-dict-ref
                              (pdf-resolve
                               d
                               (pdf-dict-ref (pdf-page-resources (car pages))
                                             'Font))
                              'F1))
                            'BaseFont))
  (test-equal 3 (pdf-ref-number (pdf-page-ref (car pages))))
  (test-equal 0 (pdf-ref-generation (pdf-page-ref (car pages)))))

;; --- incremental update -----------------------------------------------------

(define updated
  (let* ((sx (find-last tree "startxref"))
         (prev (let loop ((i (+ sx 10))
                          (n 0))
                 (let ((b (bytevector-u8-ref tree i)))
                   (if (and (>= b 48) (<= b 57))
                       (loop (+ i 1) (+ (* n 10) (- b 48)))
                       n))))
         (base (bytevector-length tree))
         (obj7 "7 0 obj\n<< /Title (Version 2) >>\nendobj\n")
         (obj3 "3 0 obj\n<< /Type /Page /Parent 2 0 R /Rotate 0 >>\nendobj\n")
         (xref-pos (+ base (string-length obj7) (string-length obj3))))
    (bytevector-append tree
                       (latin1 (string-append
                                obj7
                                obj3
                                "xref\n3 1\n"
                                (pad10 (+ base (string-length obj7)))
                                " 00000 n \n"
                                "7 1\n"
                                (pad10 base)
                                " 00000 n \n"
                                "trailer\n<< /Size 8 /Root 1 0 R /Info 7 0 R /Prev "
                                (number->string prev)
                                " >>\n"
                                "startxref\n"
                                (number->string xref-pos)
                                "\n%%EOF\n")))))

(let ((d (read-pdf-from-bytevector updated)))
  (test-equal '((Title . "Version 2")) (pdf-info d))
  (test-equal '(0 180) (map pdf-page-rotation (pdf-pages d)))
  (test-equal '((0 0 600 800) (0 0 800 600))
              (map pdf-page-crop-box (pdf-pages d))))

;; --- damaged files ------------------------------------------------------------

;; junk after the header moves every object: the offsets are wrong
(let
    ((d (read-pdf-from-bytevector (bytevector-append
                                   (bytevector-copy written 0 9)
                                   (latin1 "%junk junk junk\n")
                                   (bytevector-copy
                                    written
                                    9
                                    (bytevector-length written))))))
  (test-equal 2 (pdf-page-count d))
  (test-equal "Grüße" (cdr (assq 'Title (pdf-info d))))
  (test-equal '("Chapter") (map pdf-outline-item-title (pdf-outline d))))

;; no cross-reference table and no trailer
(let
    ((d (read-pdf-from-bytevector (bytevector-copy tree 0
                                                   (find-last tree "xref")))))
  (test-equal 2 (pdf-page-count d)))

;; a wrong stream /Length
(let* ((bad (make-pdf-bytes (list "<< /Type /Catalog /Pages 2 0 R >>"
                                  "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
                                  "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] /Contents 4 0 R >>"
                                  "<< /Length 999 >>\nstream\n0 0 m 5 5 l S\nendstream")
                            "/Root 1 0 R"))
       (d (read-pdf-from-bytevector bad)))
  (test-equal "0 0 m 5 5 l S"
              (utf8->string (pdf-stream-data
                             (car (pdf-page-contents (car (pdf-pages d))))))))

;; --- object streams, linearized and encrypted files (made by mutool) ---------

(let ((d (read-pdf-from-bytevector fx-objstm)))
  (test-equal 2 (pdf-page-count d))
  (test-equal "1.5" (pdf-version d))
  (test-equal "Fixture" (cdr (assq 'Title (pdf-info d))))
  (test-equal '(("Second" . 1))
              (map (lambda (o)
                     (cons (pdf-outline-item-title o)
                           (pdf-outline-item-page o)))
                   (pdf-outline d)))
  (test-equal '((0 0 200 100) (0 0 100 200))
              (map pdf-page-media-box (pdf-pages d))))

(let ((d (read-pdf-from-bytevector fx-linear)))
  (test-equal 2 (pdf-page-count d))
  (test-equal "Tester" (cdr (assq 'Author (pdf-info d)))))

(define (page-text d)
  (let
      ((ops (pdf-content-operations (pdf-stream-data
                                     (car
                                      (pdf-page-contents
                                       (car (pdf-pages d))))))))
    (utf8->string (pdf-string-bytes (cadr (assoc "Tj" ops))))))

;; RC4 40 bit with the empty user password
(let ((d (read-pdf-from-bytevector fx-rc4-40)))
  (test-equal #t (pdf-encrypted? d))
  (test-equal "Fixture" (cdr (assq 'Title (pdf-info d))))
  (test-equal "Hello PDF" (page-text d)))

;; RC4 128, AES-128 and AES-256 with user password "user", owner "owner"
(for-each (lambda (fx)
            (test-error (read-pdf-from-bytevector fx))
            (test-error (read-pdf-from-bytevector fx '((password . "wrong"))))
            (for-each (lambda (pw)
                        (let
                            ((d (read-pdf-from-bytevector
                                 fx
                                 (list (cons 'password pw)))))
                          (test-equal #t (pdf-encrypted? d))
                          (test-equal "Fixture"
                                      (cdr (assq 'Title (pdf-info d))))
                          (test-equal '("Second")
                                      (map pdf-outline-item-title
                                           (pdf-outline d)))
                          (test-equal "Hello PDF" (page-text d))))
                      '("user" "owner")))
          (list fx-rc4-128 fx-aes-128 fx-aes-256))

;; --- filters ------------------------------------------------------------------

(define (decode filter data . parms)
  (pdf-stream-data (pdf-stream (if (null? parms)
                                   (pdf-dict 'Filter filter)
                                   (pdf-dict 'Filter
                                             filter
                                             'DecodeParms
                                             (car parms)))
                               data)))

;; the example of the PDF reference
(test-equal (bytevector 45 45 45 45 45 65 45 45 45 66)
            (decode 'LZWDecode
                    (bytevector #x80 #x0B #x60 #x50 #x22 #x0C #x0C #x85
                                #x01)))
(test-equal "Hello, PDF world!"
            (utf8->string (decode 'ASCII85Decode
                                  (string->utf8
                                   "<~87cURD_*#-6q/;CDfTZ)+T~>"))))
(test-equal (bytevector 0 0 0 0 1)
            (decode 'ASCII85Decode (string->utf8 "z!<~>")))
(test-equal "Hi!"
            (utf8->string (decode 'ASCIIHexDecode
                                  (string->utf8 "48 69\n21>"))))
(test-equal (bytevector #xA0) (decode 'ASCIIHexDecode (string->utf8 "A>")))
(test-equal (bytevector 1 2 3 7 7 7 7 9)
            (decode 'RunLengthDecode (bytevector 2 1 2 3 253 7 0 9 128 5 5)))
(test-equal "plain"
            (utf8->string (pdf-stream-data
                           (pdf-stream (pdf-dict) (string->utf8 "plain")))))
;; two filters in a row
(test-equal "Hello"
            (utf8->string (decode (vector 'ASCIIHexDecode 'FlateDecode)
                                  (string->utf8
                                   (string-append
                                    (bytevector->hex
                                     (zlib-compress (string->utf8 "Hello")))
                                    ">")))))
;; PNG predictors: rows of 3 bytes with filter Up and Sub
(test-equal (bytevector 1 2 3 2 4 6 3 4 5)
            (decode 'FlateDecode
                    (zlib-compress (bytevector 0 1 2 3 2 1 2 3 1 3 1 1))
                    (pdf-dict 'Predictor 12 'Columns 3)))
;; TIFF predictor
(test-equal (bytevector 10 11 13 5 5 5)
            (decode 'FlateDecode
                    (zlib-compress (bytevector 10 1 2 5 0 0))
                    (pdf-dict 'Predictor 2 'Columns 3)))
;; image filters stay encoded
(test-equal (bytevector 255 216) (decode 'DCTDecode (bytevector 255 216)))
(test-equal '(FlateDecode DCTDecode)
            (pdf-stream-filters (pdf-stream
                                 (pdf-dict 'Filter
                                           (vector 'FlateDecode 'DCTDecode))
                                 (bytevector))))
(test-error (decode 'NoSuchDecode (bytevector 1)))

;; --- values -------------------------------------------------------------------

(test-equal "Grüße"
            (pdf-string->string (pdf-string
                                 (bytevector #xFE #xFF 0 71 0 114 0 #xFC 0
                                             #xDF 0 101))))
(test-equal "😀"
            (pdf-string->string (pdf-string
                                 (bytevector #xFE #xFF #xD8 #x3D #xDE #x00))))
(test-equal "€"
            (pdf-string->string (pdf-string
                                 (bytevector #xEF #xBB #xBF #xE2 #x82 #xAC))))
(test-equal "\x2022;é"
            (pdf-string->string (pdf-string (bytevector #x80 #xE9))))
(test-equal "text" (pdf-string->string "text"))
(test-equal #f (pdf-string->string 42))
(test-equal 90 (pdf-dict-ref (pdf-dict 'Type 'Page 'Rotate 90) 'Rotate))
(test-equal #f (pdf-dict-ref (pdf-dict 'Type 'Page) 'Rotate))
(test-equal 0 (pdf-dict-ref (pdf-dict 'Type 'Page) 'Rotate 0))
(test-equal '((Type . Page)) (pdf-dict-entries (pdf-dict 'Type 'Page)))
(test-equal 595 (pdf-array-ref (vector 0 0 595 842) 2))
(test-equal #f (pdf-array-ref (vector 0) 5))

;; --- content streams ----------------------------------------------------------

(let
    ((ops (pdf-content-operations (latin1
                                   (string-append "% a comment\n"
                                                  "1 0 0 RG 10.5 -3 .5 4. re S\n"
                                                  "BT /F1 12 Tf [(A) -250 (B)] TJ <4869> Tj (a\\(b\\)\\101) ' ET\n"
                                                  "/Span << /MCID 3 >> BDC EMC\n"
                                                  "BI /W 2 /H 1 /BPC 8 /CS /G ID \x1;\x45;I EI Q\n"
                                                  "true false null d0")))))
  (test-equal '("RG" "re" "S" "BT" "Tf" "TJ" "Tj" "'" "ET" "BDC" "EMC" "BI"
                "Q" "d0")
              (op-names ops))
  (test-equal '("RG" 1 0 0) (list-ref ops 0))
  (test-equal '("re" 10.5 -3 0.5 4.0) (list-ref ops 1))
  (let ((tj (cadr (list-ref ops 5))))
    (test-equal 3 (vector-length tj))
    (test-equal -250 (vector-ref tj 1))
    (test-equal "A" (utf8->string (pdf-string-bytes (vector-ref tj 0)))))
  (test-equal "Hi" (utf8->string (pdf-string-bytes (cadr (list-ref ops 6)))))
  (test-equal "a(b)A"
              (utf8->string (pdf-string-bytes (cadr (list-ref ops 7)))))
  (test-equal 3 (pdf-dict-ref (caddr (list-ref ops 9)) 'MCID))
  (let ((bi (list-ref ops 11)))
    (test-equal 2 (pdf-dict-ref (cadr bi) 'W))
    (test-equal (bytevector 1 69 73) (caddr bi)))
  (test-equal (list "d0" #t #f pdf-null) (list-ref ops 13)))

(delete-file (path "written.pdf"))
(delete-directory dir)

(test-end "scm pdf reader")
