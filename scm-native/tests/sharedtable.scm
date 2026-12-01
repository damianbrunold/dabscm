;; Tables read by several threads at once: an eq? table keyed by lists
;; (objects the collector moves) rehashes at its first use after a
;; collection; threads doing that at the same time must not corrupt it
;; (they used to relink the same chains, and a lookup then looped forever)
(import (scheme base) (scheme write) (srfi 18) (srfi 69))

(define n-keys 2000)
(define keys
  (let loop ((i 0) (acc '()))
    (if (= i n-keys) acc (loop (+ i 1) (cons (list 'k i) acc)))))
(define kv (list->vector keys))
(define table (make-hash-table eq?))
(for-each (lambda (k) (hash-table-set! table k (cadr k))) keys)

;; -> the number of wrong lookups; allocates so that collections happen
(define (lookups n)
  (let loop ((i 0) (wrong 0) (junk '()))
    (if (= i n)
        wrong
        (let* ((k (vector-ref kv (modulo i n-keys)))
               (v (hash-table-ref/default table k #f)))
          (loop (+ i 1)
                (if (eqv? v (cadr k)) wrong (+ wrong 1))
                (if (= 0 (modulo i 50)) '() (cons (make-vector 8 i) junk)))))))

(define (round)
  (let ((ts (map (lambda (i) (make-thread (lambda () (lookups 100000))))
                 '(1 2 3 4))))
    (for-each thread-start! ts)
    (apply + (map thread-join! ts))))

(let loop ((r 0) (wrong 0))
  (if (< r 20)
      (loop (+ r 1) (+ wrong (round)))
      (begin (display "wrong lookups: ") (display wrong) (newline))))
