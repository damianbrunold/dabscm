;; The SRFI 95 tests of Chibi-Scheme: lib/srfi/95/test.sld of
;; https://github.com/ashinn/chibi-scheme, the body of its run-tests at the
;; top level here, with these imports and chibi's test macros defined on
;; top of SRFI 64.
;; chibi's sort without a comparison orders generically; default<, the
;; ordering of SRFI 128's default comparator, is given here. Purely
;; imaginary numbers get the sign R7RS needs.
;;
;; Copyright (c) 2009-2021 Alex Shinn
;; All rights reserved.
;;
;; Redistribution and use in source and binary forms, with or without
;; modification, are permitted provided that the following conditions
;; are met:
;; 1. Redistributions of source code must retain the above copyright
;;    notice, this list of conditions and the following disclaimer.
;; 2. Redistributions in binary form must reproduce the above copyright
;;    notice, this list of conditions and the following disclaimer in the
;;    documentation and/or other materials provided with the distribution.
;; 3. The name of the author may not be used to endorse or promote products
;;    derived from this software without specific prior written permission.
;;
;; THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
;; IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
;; OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
;; IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
;; INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
;; NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
;; DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
;; THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
;; (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
;; THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

(import (scheme base)
        (scheme char)
        (scheme complex)
        (scheme write)
        (srfi 95)
        (only (srfi 128) <? make-default-comparator)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "srfi-95-chibi")

;; chibi's test macros on top of SRFI 64
(define-syntax test
  (syntax-rules ()
    ((_ name expected expr) (test-equal name expected expr))
    ((_ expected expr) (test-equal expected expr))))
(define-syntax test-not
  (syntax-rules ()
    ((_ name expr) (test-assert name (not expr)))
    ((_ expr) (test-assert (not expr)))))
(define-syntax test-values
  (syntax-rules ()
    ((_ expected expr)
     (test-equal (call-with-values (lambda () expected) list)
                 (call-with-values (lambda () expr) list)))))
;; chibi's test-equal: an equality predicate, then as test
(define-syntax chibi-test-equal
  (syntax-rules ()
    ((_ same? name expected expr) (test-assert name (same? expected expr)))
    ((_ same? expected expr) (test-assert (same? expected expr)))))

;; chibi's default ordering for sort
(define default-comparator (make-default-comparator))
(define (default< a b) (<? default-comparator a b))
(define (call-with-output-string proc)
  (let ((port (open-output-string)))
    (proc port)
    (get-output-string port)))

(test "sort null" '() (sort '() default<))
(test "sort null <" '() (sort '() <))
(test "sort null < car" '() (sort '() < car))
(test "sort equal list" '(0 0 0 0 0 0 0 0 0) (sort '(0 0 0 0 0 0 0 0 0) default<))
(test "sort equal list cmp" '(0 0 0 0 0 0 0 0 0)
  (sort '(0 0 0 0 0 0 0 0 0) (lambda (a b) (< a b))))
(test "sort ordered list" '(1 2 3 4 5 6 7 8 9) (sort '(1 2 3 4 5 6 7 8 9) default<))
(test "sort reversed list" '(1 2 3 4 5 6 7 8 9) (sort '(9 8 7 6 5 4 3 2 1) default<))
(test "sort random list 1" '(1 2 3 4 5 6 7 8 9) (sort '(7 5 2 8 1 6 4 9 3) default<))
(test "sort random list 2" '(1 2 3 4 5 6 7 8) (sort '(5 3 4 1 7 6 8 2) default<))
(test "sort random list 3" '(1 2 3 4 5 6 7 8 9) (sort '(5 3 4 1 7 9 6 8 2) default<))
(test "sort short equal list" '(0 0 0) (sort '(0 0 0) default<))
(test "sort short random list" '(1 2 3) (sort '(2 1 3) default<))
(test "sort short random list cmp" '(1 2 3) (sort '(2 1 3) (lambda (a b) (< a b))))
(test "sort numeric list <" '(1 2 3 4 5 6 7 8 9)
  (sort '(7 5 2 8 1 6 4 9 3) <))
(test "sort numeric list < car" '((1) (2) (3) (4) (5) (6) (7) (8) (9))
  (sort '((7) (5) (2) (8) (1) (6) (4) (9) (3)) < car))
(test "sort list (lambda (a b) (< (car a) (car b)))"
    '((1) (2) (3) (4) (5) (6) (7) (8) (9))
  (sort '((7) (5) (2) (8) (1) (6) (4) (9) (3))
        (lambda (a b) (< (car a) (car b)))))
(test "sort 1-char symbols" '(a b c d e f g h i j k)
  (sort '(h b k d a c j i e g f) default<))
(test "sort short symbols" '(a aa b c d e ee f g h i j k)
  (sort '(h b aa k d a ee c j i e g f) default<))
(test "sort long symbol"
    '(a aa b bzzzzzzzzzzzzzzzzzzzzzzz c d e ee f g h i j k)
  (sort '(h b aa k d a ee c j i bzzzzzzzzzzzzzzzzzzzzzzz e g f) default<))
(test "sort long symbols"
    '(a aa b bzzzzzzzzzzzzzzzzzzzzzzz czzzzzzzzzzzzz dzzzzzzzz e ee f g h i j k)
  (sort '(h b aa k dzzzzzzzz a ee czzzzzzzzzzzzz j i bzzzzzzzzzzzzzzzzzzzzzzz e g f) default<))
(test "sort strings"
    '("ape" "bear" "cat" "dog" "elephant" "fox" "goat" "hawk")
  (sort '("elephant" "cat" "dog" "ape" "goat" "fox" "hawk" "bear") default<))
(test "sort strings string-ci<?"
    '("ape" "Bear" "CaT" "DOG" "elephant" "Fox" "GoAt" "HAWK")
  (sort '("elephant" "CaT" "DOG" "ape" "GoAt" "Fox" "HAWK" "Bear")
        string-ci<?))

(test "sort lists"
    '((chibi) (scheme r5rs) (scheme write))
  (sort '((chibi) (scheme r5rs) (scheme write))
        (lambda (a b)
          (string<? (call-with-output-string (lambda (out) (write a out)))
                    (call-with-output-string (lambda (out) (write b out)))))))

(test "sort numeric inexact vector <" '#(1.1 2.2 3.3 4.4 5.5 6.6 7.7 8.8 9.9)
  (sort '#(7.7 5.5 2.2 8.8 1.1 6.6 4.4 9.9 3.3) <))
(test "sort numeric signed inexact vector <"
    '#(-9.9 -7.7 -5.5 -3.3 -1.1 2.2 4.4 6.6 8.8)
  (sort '#(-7.7 -5.5 2.2 8.8 -1.1 6.6 4.4 -9.9 -3.3) <))
(test "sort numeric same whole number inexact vector"
    '#(-5.2155
       -4.3817
       -4.3055
       -4.0415
       -3.5883
       -3.5714
       -3.4059
       -2.7829
       -2.6406
       -2.4985
       -2.4607
       -1.2487
       -0.537800000000001
       -0.481999999999999
       -0.469100000000001
       -0.0932999999999993
       0.0066999999999986)
  (sort '#(-5.2155
           -3.5714
           -4.3817
           -3.5883
           -4.3055
           -2.4985
           -4.0415
           -3.4059
           -0.0932999999999993
           -0.537800000000001
           -2.6406
           -0.481999999999999
           -2.7829
           -2.4607
           -1.2487
           -0.469100000000001
           0.0066999999999986)
        <))

(test "sort watson no dups"
    '#(-0.3096 -0.307000000000002 -0.303800000000003 -0.301600000000001
               -0.300599999999999 -0.3003 -0.3002 -0.2942)
  (sort '#(-0.3096 -0.307000000000002 -0.303800000000003 -0.301600000000001
                   -0.300599999999999 -0.2942 -0.3003 -0.3002) default<))

(test "sort watson"
    '#(-0.3096 -0.307000000000002 -0.303800000000003 -0.301600000000001
               -0.300599999999999 -0.3003 -0.3003 -0.3002 -0.2942)
  (sort '#(-0.3096 -0.307000000000002 -0.303800000000003 -0.301600000000001
                   -0.300599999999999 -0.2942 -0.3003 -0.3003 -0.3002) default<))

(test "sort ratios" '(1/5 1/4 1/3 2/5 1/2 3/5 2/3 3/4 4/5)
  (sort '(1/2 1/3 1/4 1/5 2/3 3/4 2/5 3/5 4/5) default<))

(test "sort complex" '(1+1i 1+2i 1+3i 2+2i 3+3i 4+4i 5+5i 6+6i 7+7i 8+8i 9+9i)
  (sort '(7+7i 1+2i 5+5i 2+2i 8+8i 1+1i 6+6i 4+4i 9+9i 1+3i 3+3i) default<))

(test "sort mixed exactness" '(1 1.5 2 3)
  (sort '(1 2 3 1.5) <))

(test "sort integer and rational" '(1 2 5/2 3)
  (sort '(1 2 3 5/2) <))

(test "sort various mixed" '(3 3.14 355/113 22/7 4)
  (sort '(355/113 4 22/7 3 3.14) default<))

;; (test "sort complex" '(3 3.14 355/113 22/7 3.14+0.0i 3.14+3.14i)
;;   (sort '(3.14+3.14i 355/113 3 22/7 3.14+0.0i 3.14) default<))

(test "sort stable" '((0 2) (0 3) (0 4) (1 1) (1 2) (1 3) (2 1) (2 2))
  (sort '((1 1) (0 2) (1 2) (2 1) (0 3) (2 2) (0 4) (1 3)) < car))

;; (+2i: R7RS needs the sign, chibi also reads 2i)
(test "sort stable complex" '(+2i +3i +4i 1+i 1+2i 2+i 2+2i)
  (sort '(1+i +2i 1+2i 2+i +3i 2+2i +4i) < real-part))

(test-end "srfi-95-chibi")
