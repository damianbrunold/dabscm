;; The SRFI 27 reference test suite: reference/conftest.scm of
;; https://github.com/scheme-requests-for-implementation/srfi-27
;;
;; Its checks, which raised an error when they failed, are tests here:
;; check-basics-1 and check-mrg32k3a. Instead of the DIEHARD files of
;; write-diehard, the first 112 bytes are compared with the od dump the
;; original's comments show for 4 bytes per call, and with the reference
;; implementation's output for 3 bytes per call.
;;
;; Copyright (C) Sebastian Egner (2002). All Rights Reserved.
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

(import (scheme base)
        (srfi 27)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "srfi-27-reference")

(define (my-random-integer n)
  (let ((x (random-integer n)))
    (if (<= 0 x (- n 1))
        x
        (error "(random-integer n) returned illegal value" x))))

(define (my-random-real)
  (let ((x (random-real)))
    (if (< 0 x 1)
        x
        (error "(random-real) returned illegal value" x))))

;; --- check-basics-1 ---

(test-assert "generating large numbers"
  (do ((k 0 (+ k 1))
       (n 1 (* n 2)))
      ((> k 1024) #t)
    (my-random-integer n)))

(test-assert "generating reals"
  (do ((k 0 (+ k 1))
       (x (my-random-real) (+ x (my-random-real))))
      ((= k 1000) #t)))

(test-assert "get/set state"
  (let* ((state1 (random-source-state-ref default-random-source))
         (x1 (my-random-integer (expt 2 32)))
         (state2 (random-source-state-ref default-random-source))
         (x2 (my-random-integer (expt 2 32))))
    (random-source-state-set! default-random-source state1)
    (let ((y1 (my-random-integer (expt 2 32))))
      (random-source-state-set! default-random-source state2)
      (let ((y2 (my-random-integer (expt 2 32))))
        (and (= x1 y1) (= x2 y2))))))

(test-assert "randomize!"
  (let* ((state1 (random-source-state-ref default-random-source))
         (x1 (my-random-integer (expt 2 32))))
    (random-source-state-set! default-random-source state1)
    (random-source-randomize! default-random-source)
    (not (= x1 (my-random-integer (expt 2 32))))))

(test-assert "pseudo-randomize!"
  (let* ((state1 (random-source-state-ref default-random-source))
         (x1 (my-random-integer (expt 2 32))))
    (random-source-state-set! default-random-source state1)
    (random-source-pseudo-randomize! default-random-source 0 1)
    (let ((y1 (my-random-integer (expt 2 32))))
      (random-source-state-set! default-random-source state1)
      (random-source-pseudo-randomize! default-random-source 1 0)
      (let ((y2 (my-random-integer (expt 2 32))))
        (and (not (= x1 y1)) (not (= x1 y2)))))))

;; --- check-mrg32k3a ---

(test-assert "the initial state is A^16 * (1 0 0 1 0 0)"
  (let* ((s (make-random-source))
         (state1 (random-source-state-ref s))
         (rand (random-source-make-reals s)))
    (random-source-state-set! s '(lecuyer-mrg32k3a 1 0 0 1 0 0))
    (do ((k 0 (+ k 1)))
        ((= k 16)
         (equal? state1 (random-source-state-ref s)))
      (rand))))

(test-equal "(random-source-pseudo-randomize! s 1 2)"
  '(lecuyer-mrg32k3a 1250826159 3004357423 431373563
                     3322526864 623307378 2983662421)
  (let ((s (make-random-source)))
    (random-source-pseudo-randomize! s 1 2)
    (random-source-state-ref s)))

;; the check published by Pierre L'Ecuyer (see the original)
(test-assert "sum over 10^7 reals"
  (let* ((x 0.0)
         (s (make-random-source))
         (rand (random-source-make-reals s)))
    (random-source-state-set!
     s
     '(lecuyer-mrg32k3a 12345 12345 12345 12345 12345 12345))
    (do ((k 0 (+ k 1)))
        ((= k 10000000)
         (< (abs (- x 5001090.95)) 0.01))
      (set! x (+ x (rand))))))

;; --- the start of the DIEHARD data ---

;; the bytes write-diehard writes: bytes-per-call bytes of each
;; (rand (expt 256 bytes-per-call)), least significant first
(define (diehard-bytes s bytes-per-call count)
  (let ((rand (random-source-make-integers s))
        (n (expt 256 bytes-per-call)))
    (let loop ((acc '()))
      (if (>= (length acc) count)
          (list-head (reverse acc) count)
          (let bytes ((x (rand n)) (k 0) (acc acc))
            (if (= k bytes-per-call)
                (loop acc)
                (bytes (quotient x 256) (+ k 1) (cons (modulo x 256) acc))))))))

(define (list-head l k)
  (if (= k 0) '() (cons (car l) (list-head (cdr l) (- k 1)))))

(test-equal "write-diehard, 4 bytes per call"
  '(146 187 126 219 27 20 246 187 187 84 161 85 194 62 205 202 35 1 32 53
    6 71 101 176 82 76 184 192 33 72 175 103 99 169 140 120 80 115 41 8 98
    209 34 127 166 137 150 119 152 40 101 45 45 139 249 82 65 190 142 63
    197 132 15 202 192 250 3 214 240 101 157 58 155 171 111 254 209 170 95
    146 15 234 246 59 120 185 254 173 99 94 73 241 157 201 142 47 83 169
    93 50 212 32 81 29 28 46 130 240 139 38 64 192)
  (diehard-bytes (make-random-source) 4 112))

;; The original's comments show a dump for 3 bytes per call too, but the
;; reference implementation (mrg32k3a.scm with mrg32k3a-a.scm, run with
;; dabscm) does not produce it: these are its bytes.
(test-equal "write-diehard, 3 bytes per call"
  '(21 91 220 29 237 73 198 178 188 148 196 209 75 247 85 27 144 3 214 152
    203 73 166 29 86 85 53 1 26 201 92 22 177 234 2 41 197 121 193 171 184
    53 95 23 104 10 201 138 174 5 121 184 166 183 164 49 8 91 92 114 115
    162 127 251 169 241 151 14 120 213 248 134 187 146 45 66 128 253 215
    76 83 37 78 42 140 206 63 163 66 154 94 218 202 45 233 101 212 218 214
    148 210 192 61 216 58 27 89 222 25 111 255 50)
  (diehard-bytes (make-random-source) 3 112))

(test-end "srfi-27-reference")
