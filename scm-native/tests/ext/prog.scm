;; ext-test.scm: a program that uses the primitives of the native extension
;; tests/ext/sample/main.zig (scmc --native).
(import (scheme base)
        (scheme write)
        (srfi 18))

(define twice (%primitive "%ext-twice"))
(define greet (%primitive "%ext-greet"))
(define words (%primitive "%ext-words"))
(define wait (%primitive "%ext-wait"))
(define tag? (%primitive "%ext-tag?"))

(write (twice 21))
(newline)
(write (greet "Wörld"))
(newline)
(write (words "  one two  three "))
(newline)
(write (list (tag? 'ext-tag) (tag? 'other)))
(newline)
(write (guard (e ((error-object? e) (quote type-error))) (twice "x")))
(newline)

;; collections in another thread while this one waits in the extension
(define worker
  (make-thread (lambda ()
                 (let loop ((i 0) (acc '()))
                   (if (< i 300000)
                       (loop (+ i 1)
                             (if (= 0 (modulo i 1000))
                                 '()
                                 (cons (make-vector 4 i) acc)))
                       'done)))))
(thread-start! worker)
(write (wait 300))
(newline)
(write (thread-join! worker))
(newline)
;; many calls, with collections between them
(let loop ((i 0) (n 0))
  (if (< i 20000)
      (loop (+ i 1) (+ n (length (words "a b c"))))
      (begin
        (write n)
        (newline))))
