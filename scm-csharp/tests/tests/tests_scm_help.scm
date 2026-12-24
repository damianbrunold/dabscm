(import (scheme base)
        (scm help)
        (scm string)
        (scm test))

(test-runner-factory scm-test-runner)
(test-begin "scm help")

;; (exit code, standard output, standard error)
(define (run . args)
  (let* ((out (open-output-string))
         (err (open-output-string))
         (code (parameterize
                   ((current-output-port out) (current-error-port err))
                 (help-command args))))
    (list code (get-output-string out) (get-output-string err))))

(define (has? text part) (and (string-contains-from text part 0) #t))

(define all (run))
(test-equal 0 (car all))
(test-equal "" (list-ref all 2))
(for-each (lambda (part) (test-assert part (has? (cadr all) part)))
          '("fmt" "lint" "new-app" "install" "update" "remove" "pkg" "-e" "-b"
            "-f" "--sysadmin" "--strict" "--geiser" "--version" "--help"))
(test-equal all (run "--help"))

;; the help of every command it lists
(for-each (lambda (command)
            (let ((r (run command)))
              (test-equal command 0 (car r))
              (test-equal command "" (list-ref r 2))
              (test-assert command
                           (has? (cadr r) (string-append "scm " command)))))
          '("fmt" "lint" "new-app" "install" "update" "remove" "pkg"))

(let ((r (run "nope")))
  (test-equal 2 (car r))
  (test-equal "" (cadr r))
  (test-assert (has? (list-ref r 2) "no command nope")))

(test-end "scm help")
