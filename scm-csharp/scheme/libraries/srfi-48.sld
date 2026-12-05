;; SRFI 48's format, after the reference implementation (srfi-48.scm in the
;; test directory of https://github.com/scheme-requests-for-implementation/srfi-48,
;; with Hamayama's corrections of 2017):
;;
;; Copyright (C) Kenneth A Dickey (2003); (C) 2017 Hamayama.
;;
;; Permission is hereby granted, free of charge, to any person obtaining a
;; copy of this software and associated documentation files (the
;; "Software"), to deal in the Software without restriction, including
;; without limitation the rights to use, copy, modify, merge, publish,
;; distribute, sublicense, and/or sell copies of the Software, and to
;; permit persons to whom the Software is furnished to do so, subject to
;; the following conditions:
;;
;; The above copyright notice and this permission notice shall be included
;; in all copies or substantial portions of the Software.
;;
;; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
;; OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
;; MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
;; IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
;; CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
;; TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
;; SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
(define-library (srfi 48)
  (import (scheme base)
          (scheme char)
          (scheme complex)
          (scheme write))
  (export format)
  (begin
    ;; ~y: the pretty printer of (scm io)'s format (SRFI 48 leaves the
    ;; layout to the implementation)
    (define %format (%primitive "format"))

    (define (format . args)
      "Syntax: (format fmt obj ...)
Syntax: (format dest fmt obj ...)
Library: (srfi 48)
Description: Formats objects as SRFI 48 says (intermediate format strings),
  as its reference implementation does. When dest is omitted or #f, returns the
  formatted string; when dest is #t, writes to the current output port; when
  dest is an output port, writes to that port.
  Directives (case does not matter): ~a (display), ~s (write), ~w (write, with
  datum labels for shared structure), ~d ~x ~o ~b (the number in radix 10, 16,
  8, 2), ~c (a character), ~y (pretty-print), ~? and ~k (the next two
  arguments are a format string and its arguments), ~% (newline), ~& (newline
  unless the output so far ends with one), ~_ (space), ~t (tab), ~~ (tilde),
  ~h (a help text), and ~F, ~wF, ~w,dF: a number or string, padded on the left
  to width w; with d, the number with d digits after the decimal point (an
  exponent is kept, as number->string writes it). Without d, a number is
  written as number->string writes it.
  An unknown directive, a missing argument and an unused argument are errors.
  (scm io)'s format, which is the same procedure in dabscm otherwise, has
  printf-like ~F and widths for ~a and ~s.
Example:
  (format \"~a is ~d\" \"answer\" 42) => \"answer is 42\"
  (format \"~8,3F\" 12.3456) => \"  12.346\"
  (format \"~1,0F\" 123) => \"123.\"
  (format \"~F\" 1/2) => \"1/2\"
  (format \"~8F\" 32e45) => \"  3.2e46\""
      (cond ((null? args)
             (error "FORMAT: required format-string argument is missing"))
            ((string? (car args)) (apply format #f args))
            ((< (length args) 2)
             (error (format #f "FORMAT: too few arguments ~s"
                            (cons 'format args))))
            (else (format-to (car args) (cadr args) (cddr args)))))

    (define (inexact-number->string x) (number->string (inexact x)))
    (define (exact-number->string x) (number->string (exact x)))
    (define (real-number->string x) (number->string x))

    (define (string-index str c)
      (let ((len (string-length str)))
        (let loop ((i 0))
          (cond ((= i len) #f)
                ((eqv? c (string-ref str i)) i)
                (else (loop (+ i 1)))))))

    ;; str padded on the left with char to length len
    (define (string-grow str len char)
      (let ((off (- len (string-length str))))
        (if (positive? off) (string-append (make-string off char) str) str)))

    (define (compose-with-digits digits pre-str frac-str exp-str)
      (let ((frac-len (string-length frac-str)))
        (cond ((< frac-len digits) ; pad the fraction with zeros
               (string-append pre-str "." frac-str
                              (make-string (- digits frac-len) #\0)
                              exp-str))
              ((= frac-len digits)
               (string-append pre-str "." frac-str exp-str))
              (else ; round to shrink it
               (let* ((minus-flag (and (> (string-length pre-str) 0)
                                       (char=? (string-ref pre-str 0) #\-)))
                      (pre-str* (if minus-flag
                                    (substring pre-str 1
                                               (string-length pre-str))
                                    pre-str))
                      (first-part (substring frac-str 0 digits))
                      (last-part (substring frac-str digits frac-len))
                      (temp-str (string-grow
                                 (exact-number->string
                                  (round
                                   (string->number
                                    (string-append pre-str* first-part "."
                                                   last-part))))
                                 digits
                                 #\0))
                      (temp-len (string-length temp-str))
                      (new-pre (substring temp-str 0 (- temp-len digits)))
                      (new-frac (substring temp-str
                                           (- temp-len digits)
                                           temp-len)))
                 (string-append (if minus-flag "-" "")
                                (if (string=? new-pre "")
                                    (if
                                     (and
                                      (string=? pre-str* "")
                                      (> digits 0)
                                      (not (= (string->number new-frac) 0)))
                                     ""
                                     "0")
                                    new-pre)
                                "."
                                new-frac
                                exp-str))))))

    ;; ~w,dF of a number or string
    (define (format-fixed number-or-string width digits)
      (cond ((string? number-or-string)
             (string-grow number-or-string width #\space))
            ((number? number-or-string)
             (let ((real (real-part number-or-string))
                   (imag (imag-part number-or-string)))
               (cond ((not (zero? imag))
                      (string-grow (string-append (format-fixed real 0 digits)
                                                  (if (negative? imag) "" "+")
                                                  (format-fixed imag 0 digits)
                                                  "i")
                                   width
                                   #\space))
                     (digits (let* ((num-str (inexact-number->string real))
                                    (dot-index (string-index num-str #\.))
                                    (exp-index (string-index num-str #\e))
                                    (length (string-length num-str))
                                    (pre-string
                                     (cond
                                      (dot-index
                                       (substring num-str 0 dot-index))
                                      (exp-index
                                       (substring num-str 0 exp-index))
                                      (else num-str)))
                                    (exp-string
                                     (if exp-index
                                         (substring num-str exp-index length)
                                         ""))
                                    (frac-string
                                     (cond
                                      ((and dot-index exp-index)
                                       (substring num-str
                                                  (+ dot-index 1)
                                                  exp-index))
                                      (dot-index
                                       (substring num-str
                                                  (+ dot-index 1)
                                                  length))
                                      (else ""))))
                               ;; +inf.0, -inf.0, +nan.0
                               (if (string-index num-str #\n)
                                   (string-grow num-str width #\space)
                                   (string-grow
                                    (compose-with-digits digits pre-string
                                                         frac-string
                                                         exp-string)
                                    width
                                    #\space))))
                     (else (string-grow (real-number->string real)
                                        width
                                        #\space)))))
            (else (error (format #f
                                 "FORMAT: ~~F requires a number or a string, got ~s"
                                 number-or-string)))))

    (define documentation-string
      "(format [<port>] <format-string> [<arg>...]) -- <port> is #t, #f or an output-port
OPTION  [MNEMONIC]      DESCRIPTION
~H      [Help]          output this text
~A      [Any]           (display arg) for humans
~S      [Slashified]    (write arg) for parsers
~W      [WriteCircular] like ~s but outputs circular and recursive data structures
~~      [tilde]         output a tilde
~T      [Tab]           output a tab character
~%      [Newline]       output a newline character
~&      [Freshline]     output a newline character if the previous output was not a newline
~D      [Decimal]       the arg is a number which is output in decimal radix
~X      [heXadecimal]   the arg is a number which is output in hexdecimal radix
~O      [Octal]         the arg is a number which is output in octal radix
~B      [Binary]        the arg is a number which is output in binary radix
~w,dF   [Fixed]         the arg is a string or number which has width w and d digits after the decimal
~C      [Character]     charater arg is output by write-char
~_      [Space]         a single space character is output
~Y      [Yuppify]       the list arg is pretty-printed to the output
~?      [Indirection]   recursive format: next 2 args are format-string and list of arguments
~K      [Indirection]   same as ~?
")

    (define (format-to output-port format-string args)
      (let ((port (cond ((output-port? output-port) output-port)
                        ((eq? output-port #t) (current-output-port))
                        ((eq? output-port #f) (open-output-string))
                        (else (error (format #f
                                             "FORMAT: bad output-port argument: ~s"
                                             output-port))))))
        (let ((unused (format-help port format-string args)))
          (unless (null? unused)
            (error (format #f "FORMAT: unused arguments ~s" unused)))
          (if (eq? output-port #f) (get-output-string port) (if #f #f)))))

    (define (require-an-arg args)
      (when (null? args) (error "FORMAT: too few arguments")))

    (define (has-newline? whatever last-was-newline)
      (or (eqv? whatever #\newline)
          (and (string? whatever)
               (let ((len (string-length whatever)))
                 (if (zero? len)
                     last-was-newline
                     (eqv? #\newline (string-ref whatever (- len 1))))))))

    ;; writes format-strg with the arguments of arglist to port; returns
    ;; the arguments not used
    (define (format-help port format-strg arglist)
      (let ((length-of-format-string (string-length format-strg)))
        (define (anychar-dispatch pos arglist last-was-newline)
          (if (>= pos length-of-format-string)
              arglist
              (let ((char (string-ref format-strg pos)))
                (cond ((eqv? char #\~)
                       (tilde-dispatch (+ pos 1) arglist last-was-newline))
                      (else (write-char char port)
                            (anychar-dispatch (+ pos 1) arglist #f))))))
        (define (output-arg pos arglist last-was-newline out)
          (require-an-arg arglist)
          (let ((whatever (car arglist)))
            (out whatever port)
            (anychar-dispatch (+ pos 1)
                              (cdr arglist)
                              (has-newline? whatever last-was-newline))))
        (define (radix-arg pos arglist radix)
          (require-an-arg arglist)
          (display (number->string (car arglist) radix) port)
          (anychar-dispatch (+ pos 1) (cdr arglist) #f))
        (define (tilde-dispatch pos arglist last-was-newline)
          (if (>= pos length-of-format-string)
              (begin
                (write-char #\~ port) ; a tilde at the end is just output
                arglist)
              (case (char-upcase (string-ref format-strg pos))
                ((#\A) (output-arg pos arglist last-was-newline display))
                ((#\S) (output-arg pos arglist last-was-newline write))
                ((#\W) (output-arg pos arglist last-was-newline write))
                ((#\D) (radix-arg pos arglist 10))
                ((#\X) (radix-arg pos arglist 16))
                ((#\O) (radix-arg pos arglist 8))
                ((#\B) (radix-arg pos arglist 2))
                ((#\C)
                 (require-an-arg arglist)
                 (write-char (car arglist) port)
                 (anychar-dispatch (+ pos 1)
                                   (cdr arglist)
                                   (eqv? (car arglist) #\newline)))
                ((#\~)
                 (write-char #\~ port)
                 (anychar-dispatch (+ pos 1) arglist #f))
                ((#\%) (newline port) (anychar-dispatch (+ pos 1) arglist #t))
                ((#\&)
                 (unless last-was-newline (newline port))
                 (anychar-dispatch (+ pos 1) arglist #t))
                ((#\_)
                 (write-char #\space port)
                 (anychar-dispatch (+ pos 1) arglist #f))
                ((#\T)
                 (write-char #\tab port)
                 (anychar-dispatch (+ pos 1) arglist #f))
                ((#\Y)
                 (require-an-arg arglist)
                 (display (%format #f "~y" (car arglist)) port)
                 (anychar-dispatch (+ pos 1) (cdr arglist) #f))
                ((#\F)
                 (require-an-arg arglist)
                 (display (format-fixed (car arglist) 0 #f) port)
                 (anychar-dispatch (+ pos 1) (cdr arglist) #f))
                ((#\0 #\1 #\2 #\3 #\4 #\5 #\6 #\7 #\8 #\9)
                 ;; ~w[,d]F
                 (let loop ((index (+ pos 1))
                            (w-digits (list (string-ref format-strg pos)))
                            (d-digits '())
                            (in-width? #t))
                   (if (>= index length-of-format-string)
                       (error (format #f
                                      "FORMAT: improper numeric format directive in ~s"
                                      format-strg))
                       (let ((next-char (string-ref format-strg index)))
                         (cond ((char-numeric? next-char)
                                (if in-width?
                                    (loop (+ index 1)
                                          (cons next-char w-digits)
                                          d-digits
                                          in-width?)
                                    (loop (+ index 1)
                                          w-digits
                                          (cons next-char d-digits)
                                          in-width?)))
                               ((char=? (char-upcase next-char) #\F)
                                (require-an-arg arglist)
                                (let ((width
                                       (string->number
                                        (list->string (reverse w-digits))))
                                      (digits
                                       (if
                                        (null? d-digits)
                                        #f
                                        (string->number
                                         (list->string (reverse d-digits))))))
                                  (display
                                   (format-fixed (car arglist) width digits)
                                   port)
                                  (anychar-dispatch (+ index 1)
                                                    (cdr arglist)
                                                    #f)))
                               ((char=? next-char #\,)
                                (if in-width?
                                    (loop (+ index 1) w-digits d-digits #f)
                                    (error
                                     (format #f
                                             "FORMAT: too many commas in directive ~s"
                                             format-strg))))
                               (else (error
                                      (format #f
                                              "FORMAT: ~~w,dF directive ill-formed in ~s"
                                              format-strg))))))))
                ((#\? #\K)
                 (cond ((< (length arglist) 2)
                        (error (format #f
                                       "FORMAT: less arguments than specified for ~~?: ~s"
                                       arglist)))
                       ((not (string? (car arglist)))
                        (error (format #f "FORMAT: ~~? requires a string: ~s"
                                       (car arglist))))
                       (else (format-help port (car arglist) (cadr arglist))
                             (anychar-dispatch (+ pos 1) (cddr arglist) #f))))
                ((#\H)
                 (display documentation-string port)
                 (anychar-dispatch (+ pos 1) arglist #t))
                (else (error (format #f "FORMAT: unknown tilde escape: ~s"
                                     (string-ref format-strg pos)))))))
        (anychar-dispatch 0 arglist #f)))))
