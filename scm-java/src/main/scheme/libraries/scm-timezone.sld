(define-library (scm timezone)
  (import (scheme base)
          (scheme char)
          (scheme cxr)
          (scheme file)
          (scheme process-context)
          (srfi 19)
          (scm fs))
  (export date-in-timezone
          local-timezone
          timezone
          timezone-abbreviation
          timezone-date
          timezone-dst?
          timezone-local->utc
          timezone-name
          timezone-names
          timezone-next-transition
          timezone-offset
          timezone?
          tzif->timezone)
  (begin
    ;; Time zones of the tz database (IANA), read from the TZif files of the
    ;; system (RFC 8536: /usr/share/zoneinfo, or $TZDIR), and POSIX TZ rules
    ;; ("CET-1CEST,M3.5.0,M10.5.0/3"), which also cover the times after the
    ;; last transition of a file. Times are Unix seconds (UTC); an offset is
    ;; in seconds east of UTC, as date-zone-offset of SRFI 19.

    ;; transitions: vector of UTC seconds, ascending; kinds: for each the
    ;; index of its type; types: vector of #(offset dst? abbreviation);
    ;; rule: a POSIX rule or #f
    (define-record-type <timezone>
      (make-timezone name transitions kinds types rule)
      timezone?
      (name timezone-name)
      (transitions tz-transitions)
      (kinds tz-kinds)
      (types tz-types)
      (rule tz-rule))

    (define (tz-error msg . irritants)
      (apply error (string-append "timezone: " msg) irritants))

    ;; --- POSIX TZ rules ---------------------------------------------------------
    ;; #(std-abbr std-offset dst-abbr dst-offset start end), dst-abbr #f
    ;; without daylight saving time; start and end are (kind a b c time):
    ;; (j n 0 0 t) Julian day 1-365 without Feb 29, (n n 0 0 t) day 0-365,
    ;; (m month week weekday t); offsets east of UTC, as in the TZif types

    (define (parse-posix-tz s)
      (let ((n (string-length s))
            (i 0))
        (define (peek) (and (< i n) (string-ref s i)))
        (define (fail) (tz-error "not a POSIX TZ rule" s))
        (define (abbr)
          (if (eqv? (peek) #\<)
              (let loop ((j (+ i 1)))
                (cond ((>= j n) (fail))
                      ((char=? (string-ref s j) #\>)
                       (let ((a (substring s (+ i 1) j)))
                         (set! i (+ j 1))
                         a))
                      (else (loop (+ j 1)))))
              (let loop ((j i))
                (if (and (< j n) (char-alphabetic? (string-ref s j)))
                    (loop (+ j 1))
                    (if (< (- j i) 3)
                        (fail)
                        (let ((a (substring s i j)))
                          (set! i j)
                          a))))))
        (define (number)
          (let loop ((j i) (v 0))
            (if (and (< j n) (char-numeric? (string-ref s j)))
                (loop (+ j 1) (+ (* v 10) (digit-value (string-ref s j))))
                (if (= j i)
                    (fail)
                    (begin
                      (set! i j)
                      v)))))
        ;; [+-]hh[:mm[:ss]] in seconds
        (define (hms)
          (let* ((sign (case (peek)
                         ((#\+) (set! i (+ i 1)) 1)
                         ((#\-) (set! i (+ i 1)) -1)
                         (else 1)))
                 (h (number))
                 (m (if (eqv? (peek) #\:)
                        (begin
                          (set! i (+ i 1))
                          (number))
                        0))
                 (sec (if (eqv? (peek) #\:)
                          (begin
                            (set! i (+ i 1))
                            (number))
                          0)))
            (* sign (+ (* h 3600) (* m 60) sec))))
        (define (date)
          (let ((d (case (peek)
                     ((#\J) (set! i (+ i 1)) (list 'j (number) 0 0))
                     ((#\M)
                      (set! i (+ i 1))
                      (let* ((m (number))
                             (_ (unless (eqv? (peek) #\.) (fail)))
                             (w (begin
                                  (set! i (+ i 1))
                                  (number)))
                             (_ (unless (eqv? (peek) #\.) (fail)))
                             (d (begin
                                  (set! i (+ i 1))
                                  (number))))
                        (unless (and (<= 1 m 12) (<= 1 w 5) (<= 0 d 6))
                          (fail))
                        (list 'm m w d)))
                     (else (list 'n (number) 0 0)))))
            (append d
                    (list (if (eqv? (peek) #\/)
                              (begin
                                (set! i (+ i 1))
                                (hms))
                              7200)))))
        (let* ((std (abbr))
               (std-off (- (hms)))
               (dst (and (peek) (not (eqv? (peek) #\,)) (abbr)))
               (dst-off (and dst
                             (if (and (peek) (not (eqv? (peek) #\,)))
                                 (- (hms))
                                 (+ std-off 3600))))
               (rules (and dst
                           (if (eqv? (peek) #\,)
                               (begin
                                 (set! i (+ i 1))
                                 (let ((start (date)))
                                   (unless (eqv? (peek) #\,) (fail))
                                   (set! i (+ i 1))
                                   (list start (date))))
                               ;; the US rule, as POSIX leaves it open
                               (list '(m 3 2 0 7200) '(m 11 1 0 7200))))))
          (unless (= i n) (fail))
          (vector std std-off dst dst-off
                  (and rules (car rules))
                  (and rules (cadr rules))))))

    ;; --- calendar ---------------------------------------------------------------

    (define (leap? y)
      (and (zero? (modulo y 4))
           (or (not (zero? (modulo y 100))) (zero? (modulo y 400)))))

    ;; days from 1970-01-01 to y-m-d (proleptic Gregorian)
    (define (days-from-civil y m d)
      (let* ((y (if (<= m 2) (- y 1) y))
             (era (floor-quotient y 400))
             (yoe (- y (* era 400)))
             (mp (modulo (+ m 9) 12))
             (doy (+ (quotient (+ (* 153 mp) 2) 5) (- d 1)))
             (doe (+ (* yoe 365)
                     (quotient yoe 4)
                     (- (quotient yoe 100))
                     doy)))
        (+ (* era 146097) doe -719468)))

    (define (year-of-days days)
      (let* ((z (+ days 719468))
             (era (floor-quotient z 146097))
             (doe (- z (* era 146097)))
             (yoe (quotient (- doe
                               (quotient doe 1460)
                               (- (quotient doe 36524))
                               (quotient doe 146096))
                            365))
             (doy (- doe
                     (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100))))
             (mp (quotient (+ (* 5 doy) 2) 153))
             (m (if (< mp 10) (+ mp 3) (- mp 9))))
        (+ yoe (* era 400) (if (<= m 2) 1 0))))

    (define month-days #(31 28 31 30 31 30 31 31 30 31 30 31))

    ;; seconds from the start of year y (local) to the rule's date and time
    (define (rule-local-seconds rule y)
      (let ((jan1 (days-from-civil y 1 1))
            (time (list-ref rule 4)))
        (+ (* 86400
              (case (car rule)
                ((j)
                 (let ((n (cadr rule)))
                   (+ (- n 1) (if (and (leap? y) (> n 59)) 1 0))))
                ((n) (cadr rule))
                (else (let* ((m (cadr rule))
                             (w (caddr rule))
                             (wd (cadddr rule))
                             (first (days-from-civil y m 1))
                             ;; 1970-01-01 was a Thursday (4)
                             (first-wd (modulo (+ first 4) 7))
                             (day (+ 1
                                     (modulo (- wd first-wd) 7)
                                     (* 7 (- w 1))))
                             (len (if (and (= m 2) (leap? y))
                                      29
                                      (vector-ref month-days (- m 1))))
                             (day (if (> day len) (- day 7) day)))
                        (- (days-from-civil y m day) jan1)))))
           time
           (* 86400 jan1))))

    ;; the type #(offset dst? abbr) of a POSIX rule at UTC t
    (define (rule-type rule t)
      (let ((std-off (vector-ref rule 1))
            (dst-off (vector-ref rule 3)))
        (if (not (vector-ref rule 2))
            (vector std-off #f (vector-ref rule 0))
            (let* ((y (year-of-days (floor-quotient (+ t std-off) 86400)))
                   ;; the start is in standard time, the end in DST
                   (start (- (rule-local-seconds (vector-ref rule 4) y)
                             std-off))
                   (end (- (rule-local-seconds (vector-ref rule 5) y)
                           dst-off))
                   (dst? (if (< start end)
                             (and (>= t start) (< t end))
                             (not (and (>= t end) (< t start))))))
              (if dst?
                  (vector dst-off #t (vector-ref rule 2))
                  (vector std-off #f (vector-ref rule 0)))))))

    ;; the next change of a POSIX rule after UTC t, or #f
    (define (rule-next rule t)
      (and (vector-ref rule 2)
           (let ((std-off (vector-ref rule 1))
                 (dst-off (vector-ref rule 3))
                 (y (year-of-days (floor-quotient t 86400))))
             (let loop ((y (- y 1))
                        (best #f))
               (if (> y (+ (year-of-days (floor-quotient t 86400)) 1))
                   best
                   (let* ((start (- (rule-local-seconds (vector-ref rule 4) y)
                                    std-off))
                          (end (- (rule-local-seconds (vector-ref rule 5) y)
                                  dst-off))
                          (best (fold-min t best start))
                          (best (fold-min t best end)))
                     (loop (+ y 1) best)))))))

    (define (fold-min t best x)
      (if (and (> x t) (or (not best) (< x best))) x best))

    ;; --- TZif ---------------------------------------------------------------------

    (define (be-u32 bv i)
      (+ (* (bytevector-u8-ref bv i) 16777216)
         (* (bytevector-u8-ref bv (+ i 1)) 65536)
         (* (bytevector-u8-ref bv (+ i 2)) 256)
         (bytevector-u8-ref bv (+ i 3))))

    (define (be-s32 bv i)
      (let ((u (be-u32 bv i))) (if (>= u 2147483648) (- u 4294967296) u)))

    (define (be-s64 bv i)
      (let ((u (+ (* (be-u32 bv i) 4294967296) (be-u32 bv (+ i 4)))))
        (if (>= u 9223372036854775808) (- u 18446744073709551616) u)))

    (define (tzif->timezone bv . name)
      "Syntax: (tzif->timezone bytevector [name])
Library: (scm timezone)
Description: Reads a time zone from the contents of a TZif file (RFC 8536,
  versions 1 to 4), as in /usr/share/zoneinfo. name (default \"\") is the
  name timezone-name returns.
Example:
  (tzif->timezone (file->bytevector \"/usr/share/zoneinfo/Europe/Zurich\")
                  \"Europe/Zurich\")"
      (define (fail) (tz-error "not a TZif file"))
      (unless
          (and (>= (bytevector-length bv) 44)
               (equal? (bytevector-copy bv 0 4) (string->utf8 "TZif")))
        (fail))
      (let* ((version (bytevector-u8-ref bv 4))
             (counts (lambda (at)
                       (map (lambda (k) (be-u32 bv (+ at 20 (* 4 k))))
                            '(0 1 2 3 4 5))))
             (c1 (counts 0))
             ;; isutcnt isstdcnt leapcnt timecnt typecnt charcnt
             (block-length (lambda (c tsize)
                             (+ (* (list-ref c 3) tsize)
                                (list-ref c 3)
                                (* 6 (list-ref c 4))
                                (list-ref c 5)
                                (* (list-ref c 2) (+ tsize 4))
                                (list-ref c 1)
                                (list-ref c 0))))
             (v2? (>= version (char->integer #\2)))
             (at (if v2? (+ 44 (block-length c1 4)) 0))
             (c (if v2? (counts at) c1))
             (tsize (if v2? 8 4))
             (data (+ at 44))
             (timecnt (list-ref c 3))
             (typecnt (list-ref c 4))
             (charcnt (list-ref c 5))
             (types-at (+ data (* timecnt tsize) timecnt))
             (chars-at (+ types-at (* 6 typecnt)))
             (end (+ data (block-length c tsize))))
        (when (or (> end (bytevector-length bv)) (zero? typecnt)) (fail))
        (let ((transitions (make-vector timecnt))
              (kinds (make-vector timecnt))
              (types (make-vector typecnt)))
          (do ((k 0 (+ k 1))) ((= k timecnt))
            (vector-set! transitions k
                         (if v2?
                             (be-s64 bv (+ data (* 8 k)))
                             (be-s32 bv (+ data (* 4 k)))))
            (vector-set! kinds k
                         (bytevector-u8-ref bv (+ data (* timecnt tsize) k))))
          (do ((k 0 (+ k 1))) ((= k typecnt))
            (let* ((p (+ types-at (* 6 k)))
                   (ai (+ chars-at (bytevector-u8-ref bv (+ p 5))))
                   (ae (let loop ((j ai))
                         (if (or (>= j (+ chars-at charcnt))
                                 (zero? (bytevector-u8-ref bv j)))
                             j
                             (loop (+ j 1))))))
              (vector-set! types k
                           (vector (be-s32 bv p)
                                   (not
                                    (zero? (bytevector-u8-ref bv (+ p 4))))
                                   (utf8->string
                                    (bytevector-copy bv ai ae))))))
          ;; the footer of version 2 and later: a POSIX rule between newlines
          (let ((rule (and v2?
                           (< (+ end 1) (bytevector-length bv))
                           (= (bytevector-u8-ref bv end) 10)
                           (let loop ((j (+ end 1)))
                             (cond ((>= j (bytevector-length bv)) #f)
                                   ((= (bytevector-u8-ref bv j) 10)
                                    (and
                                     (> j (+ end 1))
                                     (guard (e (else #f))
                                       (parse-posix-tz
                                        (utf8->string
                                         (bytevector-copy bv (+ end 1) j))))))
                                   (else (loop (+ j 1))))))))
            (make-timezone (if (pair? name) (car name) "")
                           transitions
                           kinds
                           types
                           rule)))))

    ;; --- finding zones --------------------------------------------------------------

    (define (zoneinfo-dirs)
      (let ((env (get-environment-variable "TZDIR")))
        (append (if (and env (not (string=? env ""))) (list env) '())
                '("/usr/share/zoneinfo" "/usr/lib/zoneinfo"
                  "/usr/share/lib/zoneinfo"))))

    (define (read-file-bytes path)
      (call-with-port (open-binary-input-file path)
        (lambda (in)
          (let loop ((acc '()))
            (let ((b (read-bytevector 65536 in)))
              (if (eof-object? b)
                  (apply bytevector-append (reverse acc))
                  (loop (cons b acc))))))))

    (define (tzif-file? path)
      (and (file-exists? path)
           (not (directory-exists? path))
           (guard (e (else #f))
             (call-with-port (open-binary-input-file path)
               (lambda (in)
                 (equal? (read-bytevector 4 in) (string->utf8 "TZif")))))))

    (define (safe-name? name)
      (and (> (string-length name) 0)
           (not (char=? (string-ref name 0) #\/))
           (not (string-search ".." name))))

    (define (string-search needle s)
      (let ((n (string-length needle)))
        (let loop ((i 0))
          (cond ((> (+ i n) (string-length s)) #f)
                ((string=? needle (substring s i (+ i n))) i)
                (else (loop (+ i 1)))))))

    (define utc-zone
      (make-timezone "UTC" (vector) (vector) (vector (vector 0 #f "UTC")) #f))

    (define cache '())

    (define (timezone name)
      "Syntax: (timezone name)
Library: (scm timezone)
Description: Returns the time zone called name: a name of the tz database
  (\"Europe/Zurich\", \"America/New_York\", \"UTC\"), read from the system's
  TZif files ($TZDIR, else /usr/share/zoneinfo), or a POSIX TZ rule
  (\"CET-1CEST,M3.5.0,M10.5.0/3\", \"<+0530>-5:30\"), or the absolute path
  of a TZif file. Zones are read once and kept. An unknown name is an error.
  Windows has no tz database of its own: there, set TZDIR to one.
Example:
  (timezone-name (timezone \"Europe/Zurich\"))     => \"Europe/Zurich\"
  (timezone-offset (timezone \"EST5EDT\") 0)       => -18000"
      (unless (string? name) (tz-error "expected a string" name))
      (cond ((assoc name cache) => cdr)
            (else (let ((z (load-zone name)))
                    (set! cache (cons (cons name z) cache))
                    z))))

    (define (load-zone name)
      (cond ((and (> (string-length name) 0) (char=? (string-ref name 0) #\/))
             (if (tzif-file? name)
                 (tzif->timezone (read-file-bytes name) name)
                 (tz-error "not a TZif file" name)))
            ((and (safe-name? name)
                  (let loop ((dirs (zoneinfo-dirs)))
                    (cond ((null? dirs) #f)
                          ((tzif-file? (join-path (car dirs) name))
                           (join-path (car dirs) name))
                          (else (loop (cdr dirs))))))
             =>
             (lambda (path) (tzif->timezone (read-file-bytes path) name)))
            ((member name '("UTC" "Etc/UTC" "Z" "GMT" "Etc/GMT")) utc-zone)
            ((guard (e (else #f)) (parse-posix-tz name))
             =>
             (lambda (rule)
               (make-timezone name
                              (vector)
                              (vector)
                              (vector (rule-type rule 0))
                              rule)))
            (else (tz-error "unknown time zone" name))))

    (define (local-timezone)
      "Syntax: (local-timezone)
Library: (scm timezone)
Description: Returns the time zone of this computer: the one named by the
  environment variable TZ (a name, a POSIX rule, or :name), else
  /etc/localtime (named after the zone it links to), else UTC.
Example:
  (timezone-name (local-timezone))                => \"Europe/Zurich\""
      (let ((tz (get-environment-variable "TZ")))
        (cond ((and tz (not (string=? tz "")))
               (timezone (if (char=? (string-ref tz 0) #\:)
                             (substring tz 1 (string-length tz))
                             tz)))
              ((tzif-file? "/etc/localtime")
               (let* ((target (guard (e (else #f))
                                (read-symlink "/etc/localtime")))
                      (at (and target (string-search "zoneinfo/" target)))
                      (name (and at
                                 (substring target
                                            (+ at 9)
                                            (string-length target)))))
                 (if (and name (guard (e (else #f)) (timezone name)))
                     (timezone name)
                     (tzif->timezone (read-file-bytes "/etc/localtime")
                                     "localtime"))))
              (else utc-zone))))

    (define (timezone-names)
      "Syntax: (timezone-names)
Library: (scm timezone)
Description: Returns the sorted names of the zones of the tz database on
  this system (\"Africa/Abidjan\" ... \"Pacific/Wallis\", also the old names
  such as \"US/Eastern\"), '() without one.
Example:
  (and (member \"Europe/Zurich\" (timezone-names)) #t) => #t"
      (let ((dir (let loop ((dirs (zoneinfo-dirs)))
                   (cond ((null? dirs) #f)
                         ((directory-exists? (car dirs)) (car dirs))
                         (else (loop (cdr dirs)))))))
        (if (not dir)
            '()
            (list-sort-strings (let walk ((rel "") (acc '()))
                                 (let* ((full
                                         (if (string=? rel "")
                                             dir
                                             (join-path dir rel)))
                                        (sub
                                         (lambda (e)
                                           (if (string=? rel "")
                                               e
                                               (join-path rel e))))
                                        (zone?
                                         (lambda (e)
                                           (char-upper-case?
                                            (string-ref e 0))))
                                        (acc
                                         (let loop
                                             ((fs
                                               (guard (e (else '()))
                                                 (directory-files full)))
                                              (acc acc))
                                           (cond
                                            ((null? fs) acc)
                                            ((and
                                              (zone? (car fs))
                                              (tzif-file?
                                               (join-path full (car fs))))
                                             (loop (cdr fs)
                                                   (cons (sub (car fs)) acc)))
                                            (else (loop (cdr fs) acc))))))
                                   ;; posix/ and right/ repeat the zones
                                   (let loop
                                       ((ds
                                         (guard (e (else '()))
                                           (directory-directories full)))
                                        (acc acc))
                                     (cond
                                      ((null? ds) acc)
                                      ((and
                                        (zone? (car ds))
                                        (not (member (car ds) '("SystemV"))))
                                       (loop (cdr ds)
                                             (walk (sub (car ds)) acc)))
                                      (else (loop (cdr ds) acc))))))))))

    (define (list-sort-strings l)
      ;; merge sort
      (if (or (null? l) (null? (cdr l)))
          l
          (let split ((l l) (a '()) (b '()))
            (if (null? l)
                (let merge ((a (list-sort-strings a))
                            (b (list-sort-strings b))
                            (acc '()))
                  (cond ((null? a) (append (reverse acc) b))
                        ((null? b) (append (reverse acc) a))
                        ((string<? (car b) (car a))
                         (merge a (cdr b) (cons (car b) acc)))
                        (else (merge (cdr a) b (cons (car a) acc)))))
                (split (cdr l) b (cons (car l) a))))))

    ;; --- lookups ----------------------------------------------------------------------

    (define (check-zone who z)
      (unless (timezone? z)
        (error (string-append who ": expected a time zone") z)))

    ;; the type #(offset dst? abbr) at UTC t
    (define (type-at z t)
      (let* ((tr (tz-transitions z))
             (n (vector-length tr)))
        (cond ((or (zero? n) (>= t (vector-ref tr (- n 1))))
               (if (tz-rule z)
                   (rule-type (tz-rule z) t)
                   (vector-ref (tz-types z)
                               (if (zero? n)
                                   0
                                   (vector-ref (tz-kinds z) (- n 1))))))
              ((< t (vector-ref tr 0)) (vector-ref (tz-types z) 0))
              (else
               ;; the last transition <= t
               (let loop ((lo 0)
                          (hi (- n 1)))
                 (if (= lo hi)
                     (vector-ref (tz-types z) (vector-ref (tz-kinds z) lo))
                     (let ((mid (quotient (+ lo hi 1) 2)))
                       (if (<= (vector-ref tr mid) t)
                           (loop mid hi)
                           (loop lo (- mid 1))))))))))

    (define (timezone-offset z t)
      "Syntax: (timezone-offset zone seconds)
Library: (scm timezone)
Description: Returns the offset from UTC, in seconds east, of zone at the
  time seconds (Unix seconds, UTC): what the clocks there differ from UTC.
Example:
  (timezone-offset (timezone \"Europe/Zurich\") 1719835200) => 7200  ; July
  (timezone-offset (timezone \"Europe/Zurich\") 1704110400) => 3600  ; January"
      (check-zone "timezone-offset" z)
      (vector-ref (type-at z t) 0))

    (define (timezone-dst? z t)
      "Syntax: (timezone-dst? zone seconds)
Library: (scm timezone)
Description: Returns #t if zone has daylight saving time at the time
  seconds (Unix seconds, UTC).
Example:
  (timezone-dst? (timezone \"Europe/Zurich\") 1719835200) => #t"
      (check-zone "timezone-dst?" z)
      (vector-ref (type-at z t) 1))

    (define (timezone-abbreviation z t)
      "Syntax: (timezone-abbreviation zone seconds)
Library: (scm timezone)
Description: Returns the abbreviation of zone's time at seconds (Unix
  seconds, UTC), such as \"CET\", \"CEST\", \"EDT\" or \"+0530\".
Example:
  (timezone-abbreviation (timezone \"Europe/Zurich\") 1719835200) => \"CEST\""
      (check-zone "timezone-abbreviation" z)
      (vector-ref (type-at z t) 2))

    (define (timezone-next-transition z t)
      "Syntax: (timezone-next-transition zone seconds)
Library: (scm timezone)
Description: Returns the time (Unix seconds, UTC) of zone's next change of
  offset, abbreviation or daylight saving time after seconds, or #f if
  there is none.
Example:
  (timezone-next-transition (timezone \"Europe/Zurich\") 1704110400)
    => 1711846800   ; 2024-03-31 01:00 UTC"
      (check-zone "timezone-next-transition" z)
      (let* ((tr (tz-transitions z))
             (n (vector-length tr))
             (from-table (let loop ((lo 0) (hi n))
                           ;; the first transition > t
                           (if (= lo hi)
                               (and (< lo n) lo)
                               (let ((mid (quotient (+ lo hi) 2)))
                                 (if (> (vector-ref tr mid) t)
                                     (loop lo mid)
                                     (loop (+ mid 1) hi)))))))
        (let next ((k from-table) (t t))
          (cond (k
                 ;; skip transitions that change nothing
                 (if (equal? (type-at z (vector-ref tr k))
                             (type-at z (- (vector-ref tr k) 1)))
                     (next (and (< (+ k 1) n) (+ k 1)) t)
                     (vector-ref tr k)))
                ((tz-rule z)
                 (let
                     ((r (rule-next (tz-rule z)
                                    (if (zero? n)
                                        t
                                        (max t (vector-ref tr (- n 1)))))))
                   (cond ((not r) #f)
                         ((equal? (type-at z r) (type-at z (- r 1)))
                          (next #f r))
                         (else r))))
                (else #f)))))

    (define (timezone-date z t)
      "Syntax: (timezone-date zone seconds)
Library: (scm timezone)
Description: Returns the SRFI 19 date of the time seconds (Unix seconds,
  UTC; may be a fraction) on zone's clocks, with zone's offset at that time.
Example:
  (date->string (timezone-date (timezone \"America/New_York\") 1719835200)
                \"~Y-~m-~d ~H:~M ~z\")              => \"2024-07-01 08:00 -0400\""
      (check-zone "timezone-date" z)
      (let* ((s (floor t))
             (ns (exact (round (* (- t s) 1000000000)))))
        (time-utc->date (make-time time-utc ns (exact s))
                        (timezone-offset z (exact s)))))

    (define (date-in-timezone d z)
      "Syntax: (date-in-timezone date zone)
Library: (scm timezone)
Description: Returns the SRFI 19 date that is the same moment as date on
  zone's clocks.
Example:
  (date->string (date-in-timezone (make-date 0 0 0 9 1 7 2024 7200)
                                  (timezone \"Asia/Tokyo\"))
                \"~H:~M\")                            => \"16:00\""
      (check-zone "date-in-timezone" z)
      (let ((t (date->time-utc d)))
        (time-utc->date t (timezone-offset z (time-second t)))))

    (define (timezone-local->utc z year month day hour minute second . which)
      "Syntax: (timezone-local->utc zone year month day hour minute second [which])
Library: (scm timezone)
Description: Returns the Unix seconds (UTC) of a time on zone's clocks.
  Twice a year that is not one moment: when the clocks go back, a time of
  the repeated hour happens twice, which says which: 'earlier (default) or
  'later; when they go forward, a time of the skipped hour does not exist,
  and is read with the offset before (02:30 becomes 03:30). With 'error
  both are errors.
Example:
  (timezone-local->utc (timezone \"Europe/Zurich\") 2024 7 1 12 0 0)
    => 1719828000
  (timezone-local->utc (timezone \"Europe/Zurich\") 2024 10 27 2 30 0 'later)
    => 1729992600"
      (check-zone "timezone-local->utc" z)
      (let* ((which (if (pair? which) (car which) 'earlier))
             (local (+ (* 86400 (days-from-civil year month day))
                       (* 3600 hour)
                       (* 60 minute)
                       second))
             (before (timezone-offset z (- local 86400)))
             (after (timezone-offset z (+ local 86400)))
             (fits (lambda (o) (= o (timezone-offset z (- local o)))))
             (candidates (let
                             ((ts (map (lambda (o) (- local o))
                                       (filter-list
                                        fits
                                        (if (= before after)
                                            (list before)
                                            (list before after))))))
                           (if (and (pair? ts)
                                    (pair? (cdr ts))
                                    (> (car ts) (cadr ts)))
                               (reverse ts)
                               ts))))
        (unless (memq which '(earlier later error))
          (error "timezone-local->utc: expected 'earlier, 'later or 'error"
                 which))
        (cond ((null? (remove-dups candidates))
               (if (eq? which 'error)
                   (tz-error "the time does not exist in the zone"
                             (timezone-name z)
                             year
                             month
                             day
                             hour
                             minute
                             second)
                   (- local before)))
              ((null? (cdr (remove-dups candidates))) (car candidates))
              ((eq? which 'error)
               (tz-error "the time is ambiguous in the zone"
                         (timezone-name z)
                         year
                         month
                         day
                         hour
                         minute
                         second))
              ((eq? which 'later) (cadr candidates))
              (else (car candidates)))))

    (define (filter-list keep? l)
      (cond ((null? l) '())
            ((keep? (car l)) (cons (car l) (filter-list keep? (cdr l))))
            (else (filter-list keep? (cdr l)))))

    (define (remove-dups l)
      (cond ((null? l) '())
            ((member (car l) (cdr l)) (remove-dups (cdr l)))
            (else (cons (car l) (remove-dups (cdr l))))))))
