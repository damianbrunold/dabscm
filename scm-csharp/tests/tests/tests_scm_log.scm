(import (scheme base)
        (scheme file)
        (scm fs)
        (scm json simple)
        (scm log)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm-log")

;; Redirect log output to a string port so we can assert on the format.
;; Timestamp values are not asserted (they depend on wall clock); instead
;; we check that each line starts with a 19-char timestamp and the
;; remainder matches the expected level/module/message tail.

(define (capture thunk)
  (let ((p (open-output-string)))
    (parameterize ((log-port p)) (thunk))
    (get-output-string p)))

(define (sort-strings l)
  (if (or (null? l) (null? (cdr l)))
      l
      (let ((p (car l)))
        (append (sort-strings (filter-strings (lambda (x) (string<? x p))
                                              (cdr l)))
                (list p)
                (sort-strings (filter-strings
                               (lambda (x) (not (string<? x p)))
                               (cdr l)))))))

(define (filter-strings keep? l)
  (cond ((null? l) '())
        ((keep? (car l)) (cons (car l) (filter-strings keep? (cdr l))))
        (else (filter-strings keep? (cdr l)))))

(define (line-tail s)
  ;; Drop the leading "YYYY-MM-DD HH:MM:SS " (20 chars including the space)
  ;; and any trailing newline.
  (let* ((n (string-length s))
         (end (if (and (> n 0) (char=? (string-ref s (- n 1)) #\newline))
                  (- n 1)
                  n)))
    (substring s 20 end)))

(test-group "log-info"
  (let ((out (capture (lambda () (log-info "auth" "ok")))))
    (test-equal "INFO  [auth] ok" (line-tail out))))

(test-group "log-warn"
  (let ((out (capture (lambda () (log-warn "feeds" "slow")))))
    (test-equal "WARN  [feeds] slow" (line-tail out))))

(test-group "log-error"
  (let ((out (capture (lambda () (log-error "db" "down")))))
    (test-equal "ERROR [db] down" (line-tail out))))

(test-group "log-access"
  (let ((out (capture (lambda () (log-access "GET" "/foo" 200 14)))))
    (test-equal "INFO  [http] GET /foo -> 200 (14ms)" (line-tail out))))

(test-group "log-port-parameter"
  ;; Outside of a parameterize, log-port should default to a port.
  (test-equal #t (output-port? (log-port))))

(test-group "levels"
  (test-equal "" (capture (lambda () (log-debug "x" "hidden"))))
  (test-equal "DEBUG [cache] miss"
              (line-tail (capture (lambda ()
                                    (parameterize ((log-level 'debug))
                                      (log-debug "cache" "miss"))))))
  (test-equal ""
              (capture (lambda ()
                         (parameterize ((log-level 'error))
                           (log-warn "x" "hidden")
                           (log-info "x" "hidden")))))
  (test-equal "ERROR [db] shown"
              (line-tail (capture (lambda ()
                                    (parameterize ((log-level 'error))
                                      (log-error "db" "shown"))))))
  (test-equal "WARN  [m] via log-message"
              (line-tail (capture (lambda ()
                                    (log-message 'warn
                                                 "m"
                                                 "via log-message")))))
  (test-error (log-level 'loud))
  (test-error (log-message 'loud "m" "x")))

(test-group "fields and line breaks"
  (test-equal "INFO  [auth] login ok user=42 name=\"Ada L\" q=\"a=b\" e=\"\""
              (line-tail (capture (lambda ()
                                    (log-info
                                     "auth"
                                     "login ok"
                                     '((user . 42)
                                       (name . "Ada L")
                                       (q . "a=b")
                                       (e . "")))))))
  (test-equal "WARN  [db] slow\\nquery"
              (line-tail (capture (lambda ()
                                    (log-warn "db" "slow\nquery"))))))

(test-group "formats"
  (test-equal "<4>[db] slow ms=1200\n"
              (capture (lambda ()
                         (parameterize ((log-format 'journald))
                           (log-warn "db" "slow" '((ms . 1200)))))))
  (test-equal '("<7>" "<6>" "<4>" "<3>")
              (map (lambda (proc)
                     (substring (capture
                                 (lambda ()
                                   (parameterize
                                       ((log-format 'journald)
                                        (log-level 'debug))
                                     (proc "m" "x"))))
                                0
                                3))
                   (list log-debug log-info log-warn log-error)))
  (let
      ((j (json-parse (capture (lambda ()
                                 (parameterize ((log-format 'json))
                                   (log-error "db" "down"
                                              '((retry . #t) (n . 3)))))))))
    (test-equal '("time" "level" "module" "msg" "retry" "n") (map car j))
    (test-equal '("error" "db" "down" #t 3) (map cdr (cdr j)))
    (test-equal 19 (string-length (substring (cdr (assoc "time" j)) 0 19))))
  (test-error (log-format 'xml)))

(define tmp (mktempdir '(prefix . "scm-log-test")))
(define (lines-of path)
  (call-with-input-file path
    (lambda (in)
      (let loop ((acc '()))
        (let ((l (read-line in)))
          (if (eof-object? l) (reverse acc) (loop (cons l acc))))))))

(test-group "log files"
  (let* ((path (string-append tmp "/app.log"))
         (f (open-log-file path)))
    (parameterize ((log-port f)) (log-info "a" "one"))
    (close-log-file f)
    ;; appends
    (let ((f (open-log-file path)))
      (parameterize ((log-port f)) (log-info "a" "two"))
      (close-log-file f))
    (test-equal '("INFO  [a] one" "INFO  [a] two")
                (map (lambda (l) (substring l 20 (string-length l)))
                     (lines-of path)))))

(test-group "rotation by size"
  (let* ((path (string-append tmp "/size.log"))
         (f (open-log-file path '((max-size . 200) (keep . 2)))))
    (parameterize ((log-port f))
      (do ((i 0 (+ i 1))) ((= i 20))
        (log-info "rot" (string-append "line " (number->string (+ 10 i))))))
    (close-log-file f)
    (test-assert (file-exists? (string-append path ".1")))
    (test-assert (file-exists? (string-append path ".2")))
    (test-assert (not (file-exists? (string-append path ".3"))))
    (for-each (lambda (p) (test-assert (<= (file-size p) 200)))
              (list path (string-append path ".1") (string-append path ".2")))
    ;; the newest lines are in path, the ones before in .1
    (test-equal "INFO  [rot] line 29"
                (let ((l (car (reverse (lines-of path)))))
                  (substring l 20 (string-length l))))
    (test-assert (< 0 (length (lines-of (string-append path ".1")))))))

(test-group "rotation by day"
  (let ((path (string-append tmp "/day.log")))
    (call-with-output-file path (lambda (o) (write-string "old line\n" o)))
    ;; written on 2020-01-02 (noon UTC: that day in every time zone)
    (set-file-modification-time! path 1577966400000)
    (let ((f (open-log-file path '((daily . #t) (keep . 3)))))
      (parameterize ((log-port f)) (log-info "a" "today"))
      (close-log-file f))
    (test-equal '("old line") (lines-of (string-append path ".2020-01-02")))
    (test-equal 1 (length (lines-of path))))
  ;; old files beyond keep are deleted
  (let ((path (string-append tmp "/keep.log")))
    (for-each (lambda (d)
                (call-with-output-file (string-append path "." d)
                  (lambda (o) (write-string "x\n" o))))
              '("2020-01-01" "2020-01-02" "2020-01-03"))
    (call-with-output-file path (lambda (o) (write-string "y\n" o)))
    ;; written on 2020-01-04
    (set-file-modification-time! path 1578139200000)
    (let ((f (open-log-file path '((daily . #t) (keep . 2)))))
      (parameterize ((log-port f)) (log-info "a" "today"))
      (close-log-file f))
    (test-equal '("keep.log" "keep.log.2020-01-03" "keep.log.2020-01-04")
                (let loop ((l (directory-files tmp))
                           (acc '()))
                  (cond ((null? l) (sort-strings acc))
                        ((and (>= (string-length (car l)) 8)
                              (string=? "keep.log" (substring (car l) 0 8)))
                         (loop (cdr l) (cons (car l) acc)))
                        (else (loop (cdr l) acc)))))))

(rm tmp 'recursive)

(test-end "scm-log")
