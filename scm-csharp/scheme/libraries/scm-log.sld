(define-library (scm log)
  (import (scheme base)
          (scheme char)
          (scheme file)
          (scheme write)
          (srfi 18)
          (srfi 19)
          (scm fs)
          (scm json simple))
  (export close-log-file
          log-access
          log-debug
          log-error
          log-format
          log-info
          log-level
          log-message
          log-port
          log-warn
          open-log-file)
  (begin

    ;; ============================================================
    ;; Structured single-line logging.
    ;;
    ;; Formats (log-format):
    ;;   text      YYYY-MM-DD HH:MM:SS LEVEL [module] message key=value ...
    ;;   journald  <6>[module] message key=value ...  (systemd adds the
    ;;             time; the <n> prefix is the syslog priority)
    ;;   json      {"time":"...","level":"info","module":...,"msg":...,...}
    ;;
    ;; Output goes to (log-port): a port, or a log file of open-log-file
    ;; that rotates by size or by day. Messages below (log-level) are
    ;; dropped. Lines from several threads do not mix.
    ;; ============================================================

    (define levels '(debug info warn error))

    (define (level-rank l)
      (let loop ((ls levels) (i 0))
        (cond ((null? ls)
               (error "log: expected 'debug, 'info, 'warn or 'error" l))
              ((eq? (car ls) l) i)
              (else (loop (cdr ls) (+ i 1))))))

    (define (check-level l)
      (level-rank l)
      l)

    (define log-port (make-parameter (current-error-port)))

    (define log-level (make-parameter 'info check-level))

    (define log-format
      (make-parameter 'text
                      (lambda (f)
                        (unless (memq f '(text journald json))
                          (error
                           "log-format: expected 'text, 'journald or 'json"
                           f))
                        f)))

    (define lock (make-mutex 'log))

    ;; --- formatting ---------------------------------------------------------------

    (define (pad2 n)
      (if (< n 10) (string-append "0" (number->string n)) (number->string n)))

    (define (timestamp d)
      (string-append (number->string (date-year d))
                     "-"
                     (pad2 (date-month d))
                     "-"
                     (pad2 (date-day d))
                     " "
                     (pad2 (date-hour d))
                     ":"
                     (pad2 (date-minute d))
                     ":"
                     (pad2 (date-second d))))

    (define (iso-timestamp d)
      (let* ((off (date-zone-offset d))
             (a (abs off)))
        (string-append (number->string (date-year d))
                       "-"
                       (pad2 (date-month d))
                       "-"
                       (pad2 (date-day d))
                       "T"
                       (pad2 (date-hour d))
                       ":"
                       (pad2 (date-minute d))
                       ":"
                       (pad2 (date-second d))
                       (if (= off 0)
                           "Z"
                           (string-append
                            (if (< off 0) "-" "+")
                            (pad2 (quotient a 3600))
                            ":"
                            (pad2 (quotient (modulo a 3600) 60)))))))

    (define (->text x)
      (cond ((string? x) x)
            ((symbol? x) (symbol->string x))
            ((number? x) (number->string x))
            (else (let ((o (open-output-string)))
                    (write x o)
                    (get-output-string o)))))

    ;; a line holds no line breaks: they are written as \n
    (define (one-line s)
      (let ((o (open-output-string)))
        (string-for-each (lambda (c)
                           (case c
                             ((#\newline) (write-string "\\n" o))
                             ((#\return) (write-string "\\r" o))
                             (else (write-char c o))))
                         s)
        (get-output-string o)))

    (define (field-text v)
      ;; values with white space, quotes or = are quoted
      (let ((s (one-line (->text v))))
        (if (or (string=? s "")
                (let loop ((i 0))
                  (and (< i (string-length s))
                       (or (memv (string-ref s i) '(#\space #\tab #\" #\=))
                           (loop (+ i 1))))))
            (let ((o (open-output-string)))
              (write s o)
              (get-output-string o))
            s)))

    (define (fields-text fields)
      (apply string-append
             (map (lambda (f)
                    (string-append " "
                                   (->text (car f))
                                   "="
                                   (field-text (cdr f))))
                  fields)))

    (define (json-value v)
      (cond ((or (string? v) (number? v) (boolean? v)) v)
            ((symbol? v) (symbol->string v))
            (else (->text v))))

    (define syslog-priority '((debug . 7) (info . 6) (warn . 4) (error . 3)))

    (define (format-line level module msg fields)
      (case (log-format)
        ((journald)
         (string-append "<"
                        (number->string (cdr (assq level syslog-priority)))
                        ">["
                        module
                        "] "
                        (one-line msg)
                        (fields-text fields)))
        ((json)
         (json->string (append (list (cons "time"
                                           (iso-timestamp (current-date)))
                                     (cons "level" (symbol->string level))
                                     (cons "module" module)
                                     (cons "msg" msg))
                               (map (lambda (f)
                                      (cons (->text (car f))
                                            (json-value (cdr f))))
                                    fields))))
        (else (string-append (timestamp (current-date))
                             " "
                             (case level
                               ((debug) "DEBUG")
                               ((info) "INFO ")
                               ((warn) "WARN ")
                               (else "ERROR"))
                             " ["
                             module
                             "] "
                             (one-line msg)
                             (fields-text fields)))))

    ;; --- log files ---------------------------------------------------------------------

    (define-record-type <log-file>
      (make-log-file path port max-size keep daily day)
      log-file?
      (path log-file-path)
      (port log-file-port set-log-file-port!)
      (max-size log-file-max-size)
      (keep log-file-keep)
      (daily log-file-daily)
      (day log-file-day set-log-file-day!))

    (define (today)
      (let ((d (current-date)))
        (string-append (number->string (date-year d))
                       "-"
                       (pad2 (date-month d))
                       "-"
                       (pad2 (date-day d)))))

    (define (file-day path)
      ;; the day of the file's last change, or today
      (guard (e (else (today)))
        (let ((ms (file-modification-timestamp path)))
          (if (and (integer? ms) (> ms 0))
              (let
                  ((d (time-utc->date (make-time time-utc 0
                                                 (quotient ms 1000)))))
                (string-append (number->string (date-year d))
                               "-"
                               (pad2 (date-month d))
                               "-"
                               (pad2 (date-day d))))
              (today)))))

    (define (open-log-file path . options)
      "Syntax: (open-log-file path [options])
Library: (scm log)
Description: Opens path for logging (appending) and returns a log file to
  put in log-port. options is an alist:
    (max-size . bytes)  rotate when the file would grow past bytes: path
                        becomes path.1, path.1 path.2 ..., up to keep files
    (daily . #t)        rotate when the day changes: path becomes
                        path.YYYY-MM-DD, the oldest beyond keep are deleted
    (keep . 7)          how many old files to keep
  Every line is flushed, so a crash loses nothing written.
Example:
  (log-port (open-log-file \"/var/log/app.log\" '((max-size . 10000000) (keep . 5))))
  (log-info \"app\" \"started\")"
      (let* ((options (if (pair? options) (car options) '()))
             (opt (lambda (k d)
                    (let ((p (assq k options))) (if p (cdr p) d)))))
        (make-log-file path
                       (open-output-file path 'append)
                       (opt 'max-size #f)
                       (opt 'keep 7)
                       (opt 'daily #f)
                       (file-day path))))

    (define (close-log-file f)
      "Syntax: (close-log-file log-file)
Library: (scm log)
Description: Closes a log file of open-log-file.
Example:
  (close-log-file (log-port))"
      (close-port (log-file-port f)))

    (define (suffixed path n) (string-append path "." (number->string n)))

    ;; what cannot be renamed stays: logging goes on in the same file
    (define (try-move from to) (guard (e (else #f)) (move-file from to)))

    (define (rotate-by-size! f)
      (let ((path (log-file-path f))
            (keep (log-file-keep f)))
        (close-port (log-file-port f))
        (when (file-exists? (suffixed path keep))
          (delete-file (suffixed path keep)))
        (let loop ((i (- keep 1)))
          (when (>= i 1)
            (when (file-exists? (suffixed path i))
              (try-move (suffixed path i) (suffixed path (+ i 1))))
            (loop (- i 1))))
        (if (> keep 0) (try-move path (suffixed path 1)) (delete-file path))
        (set-log-file-port! f (open-output-file path 'append))))

    (define (rotate-by-day! f)
      (let* ((path (log-file-path f))
             (dated (string-append path "." (log-file-day f))))
        (close-port (log-file-port f))
        (if (file-exists? dated)
            ;; already rotated once today (a restart): keep both
            (try-move path
                      (string-append dated "."
                                     (number->string (current-seconds))))
            (try-move path dated))
        ;; old files beyond keep go
        (let* ((dir (or (directory-name path) "."))
               (base (string-append (file-name-of path) "."))
               (old (sort-strings (filter-list
                                   (lambda (n)
                                     (and
                                      (> (string-length n)
                                         (string-length base))
                                      (string=?
                                       base
                                       (substring n 0 (string-length base)))
                                      (char-numeric?
                                       (string-ref n (string-length base)))))
                                   (directory-files dir)))))
          (let loop ((old old)
                     (n (length old)))
            (when (> n (log-file-keep f))
              (delete-file (join-path dir (car old)))
              (loop (cdr old) (- n 1)))))
        (set-log-file-port! f (open-output-file path 'append))
        (set-log-file-day! f (today))))

    (define (current-seconds) (time-second (current-time time-utc)))

    (define (file-name-of path)
      (let loop ((i (- (string-length path) 1)))
        (cond ((< i 0) path)
              ((memv (string-ref path i) '(#\/ #\\))
               (substring path (+ i 1) (string-length path)))
              (else (loop (- i 1))))))

    (define (filter-list keep? l)
      (cond ((null? l) '())
            ((keep? (car l)) (cons (car l) (filter-list keep? (cdr l))))
            (else (filter-list keep? (cdr l)))))

    (define (sort-strings l)
      (if (or (null? l) (null? (cdr l)))
          l
          (let ((p (car l)))
            (append (sort-strings (filter-list (lambda (x) (string<? x p))
                                               (cdr l)))
                    (list p)
                    (sort-strings (filter-list
                                   (lambda (x) (not (string<? x p)))
                                   (cdr l)))))))

    (define (write-line! sink line)
      (if (log-file? sink)
          (let ((bytes (+ 1 (bytevector-length (string->utf8 line)))))
            (when
                (and (log-file-daily sink)
                     (not (string=? (today) (log-file-day sink))))
              (rotate-by-day! sink))
            (when
                (and (log-file-max-size sink)
                     (file-exists? (log-file-path sink))
                     (> (file-size (log-file-path sink)) 0)
                     (> (+ (file-size (log-file-path sink)) bytes)
                        (log-file-max-size sink)))
              (rotate-by-size! sink))
            (let ((out (log-file-port sink)))
              (write-string line out)
              (newline out)
              (flush-output-port out)))
          (begin
            (write-string line sink)
            (newline sink)
            (flush-output-port sink))))

    ;; --- logging -------------------------------------------------------------------------

    (define (log-message level module msg . fields)
      "Syntax: (log-message level module msg [fields])
Library: (scm log)
Description: Writes one log line of level ('debug, 'info, 'warn or 'error)
  tagged with module, if level is not below (log-level). fields is an
  alist of more data, such as ((user . 42) (ms . 17)): key=value at the
  end of a text line, members of a JSON line. Line breaks in the message
  are written as \\n, so that a line stays one entry.
Example:
  (log-message 'warn \"db\" \"slow query\" '((ms . 1200) (table . \"orders\")))"
      (when (>= (level-rank level) (level-rank (log-level)))
        (let ((line (format-line level
                                 (->text module)
                                 (->text msg)
                                 (if (pair? fields) (car fields) '())))
              (sink (log-port)))
          (mutex-lock! lock)
          (guard (e (else (mutex-unlock! lock) (raise e)))
            (write-line! sink line))
          (mutex-unlock! lock))))

    (define (log-debug module msg . fields)
      "Syntax: (log-debug module msg [fields])
Library: (scm log)
Description: Writes a DEBUG-level log line tagged with module, if
  (log-level) is 'debug. fields as for log-message.
Example:
  (parameterize ((log-level 'debug)) (log-debug \"cache\" \"miss\" '((key . \"a\"))))"
      (apply log-message 'debug module msg fields))

    (define (log-info module msg . fields)
      "Syntax: (log-info module msg [fields])
Library: (scm log)
Description: Writes a single INFO-level log line tagged with module to
  (log-port). module and msg are strings; fields as for log-message.
Example:
  (log-info \"auth\" \"login ok\" '((user . 42)))"
      (apply log-message 'info module msg fields))

    (define (log-warn module msg . fields)
      "Syntax: (log-warn module msg [fields])
Library: (scm log)
Description: Writes a single WARN-level log line tagged with module.
Example:
  (log-warn \"feeds\" \"fetch timed out, will retry\")"
      (apply log-message 'warn module msg fields))

    (define (log-error module msg . fields)
      "Syntax: (log-error module msg [fields])
Library: (scm log)
Description: Writes a single ERROR-level log line tagged with module.
Example:
  (log-error \"db\" \"connection refused\")"
      (apply log-message 'error module msg fields))

    (define (log-access method url status duration-ms)
      "Syntax: (log-access method url status duration-ms)
Library: (scm log)
Description: Writes a single access log line: an INFO line in the http
  module of the form 'METHOD URL -> STATUS (Nms)'. status and duration-ms
  are integers.
Example:
  (log-access \"GET\" \"/notes/42\" 200 14)"
      (log-message 'info
                   "http"
                   (string-append method " " url " -> "
                                  (number->string status)
                                  " ("
                                  (number->string duration-ms)
                                  "ms)")))))
