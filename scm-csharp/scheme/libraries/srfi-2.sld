(define-library (srfi 2)
  (import (scheme base))
  (export and-let*)
  (begin
    (define-syntax and-let*
      "Syntax: (and-let* ((var expr) ...) body ...)
Library: (srfi 2)
Description: Like let*, but short-circuits on #f. Each clause can be (var expr)
to bind var, (expr) to test expr without binding, or a bare var to test it.
Without a body the value is the last clause's (#t without clauses); the body
is a body as in let*, so it may begin with definitions.
Example:
  (and-let* ((x 5) (y (* x 2))) y) => 10
  (and-let* ((x #f) (y 1)) y) => #f"
      (syntax-rules ()
        ;; no clauses: #t, else the body (a body, as in let*)
        ((and-let* ()) #t)
        ((and-let* () body ...) (let () body ...))
        ;; without a body, the value of the last clause
        ((and-let* ((var expr))) expr)
        ((and-let* ((expr))) expr)
        ((and-let* ((var expr) rest ...) body ...)
         (let ((var expr)) (if var (and-let* (rest ...) body ...) #f)))
        ((and-let* ((expr) rest ...) body ...)
         (if expr (and-let* (rest ...) body ...) #f))
        ((and-let* (var)) var)
        ((and-let* (var rest ...) body ...)
         (if var (and-let* (rest ...) body ...) #f))))))
