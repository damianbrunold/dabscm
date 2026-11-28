;; A program's first eval'd definition in (interaction-environment) stays
;; visible to the next evals (the first (user main) used to be another
;; environment than the later ones, natively, before the expander state was
;; installed). The REPL depends on it.
(import (scheme base) (scheme write) (scheme eval) (scheme repl))
(define e (interaction-environment))
(define (try x) (write (guard (c (#t (list 'error (error-object-message c)))) (eval x e))) (newline))
(try '(define first-definition (+ 1 2)))
(try 'first-definition)
(try '(define second-definition 4))
(try '(list first-definition second-definition))
