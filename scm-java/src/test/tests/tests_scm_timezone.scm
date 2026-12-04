;; Tests for (scm timezone). The zones of the system's tz database are tested
;; where there is one (not on Windows); TZif data made here and POSIX rules
;; everywhere.

(import (scheme base)
        (srfi 19)
        (scm fs)
        (scm test)
        (scm timezone))

(test-runner-factory scm-test-runner)

(test-begin "scm timezone")

;; --- POSIX rules ------------------------------------------------------------------

(define cet (timezone "CET-1CEST,M3.5.0,M10.5.0/3"))
(test-assert (timezone? cet))
(test-equal "CET-1CEST,M3.5.0,M10.5.0/3" (timezone-name cet))
;; 2024-01-15 and 2024-07-01, 12:00 UTC
(test-equal 3600 (timezone-offset cet 1705320000))
(test-equal 7200 (timezone-offset cet 1719835200))
(test-equal "CET" (timezone-abbreviation cet 1705320000))
(test-equal "CEST" (timezone-abbreviation cet 1719835200))
(test-equal #f (timezone-dst? cet 1705320000))
(test-equal #t (timezone-dst? cet 1719835200))
;; the last Sundays of March and October 2024, 01:00 UTC
(test-equal 1711846800 (timezone-next-transition cet 1705320000))
(test-equal 1729990800 (timezone-next-transition cet 1719835200))
(test-equal 3600 (timezone-offset cet 1711846799))
(test-equal 7200 (timezone-offset cet 1711846800))
;; far in the future, and before 1970
(test-equal 7200 (timezone-offset cet 4118112000))
(test-equal 3600 (timezone-offset cet -631152000))

;; the southern hemisphere: daylight saving time over the new year
(define aest (timezone "AEST-10AEDT,M10.1.0,M4.1.0/3"))
(test-equal 39600 (timezone-offset aest 1705320000))
(test-equal 36000 (timezone-offset aest 1719835200))

;; US rule by default; Julian days; quoted abbreviations; no DST
(test-equal '(-18000 -14400)
            (map (lambda (t) (timezone-offset (timezone "EST5EDT") t))
                 '(1705320000 1719835200)))
(test-equal 19800 (timezone-offset (timezone "<+0530>-5:30") 0))
(test-equal "+0530" (timezone-abbreviation (timezone "<+0530>-5:30") 0))
(test-equal #f (timezone-next-transition (timezone "<+0530>-5:30") 0))
(test-equal 7200 (timezone-offset (timezone "XXX-1YYY,J60/0,J300/0") 5270400))
(test-equal 0 (timezone-offset (timezone "UTC") 1719835200))
(test-error (timezone "nonsense zone"))
(test-error (timezone "../etc/passwd"))
(test-error (timezone-offset "UTC" 0))

;; --- local times ----------------------------------------------------------------

(test-equal 1719828000 (timezone-local->utc cet 2024 7 1 12 0 0))
;; the repeated hour in October: earlier (CEST) and later (CET)
(test-equal 1729989000 (timezone-local->utc cet 2024 10 27 2 30 0))
(test-equal 1729992600 (timezone-local->utc cet 2024 10 27 2 30 0 'later))
(test-error (timezone-local->utc cet 2024 10 27 2 30 0 'error))
;; the skipped hour in March: 02:30 is read as 03:30
(test-equal 1711848600 (timezone-local->utc cet 2024 3 31 2 30 0))
(test-error (timezone-local->utc cet 2024 3 31 2 30 0 'error))

(let ((d (timezone-date cet 1719835200)))
  (test-equal '(2024 7 1 14 0 7200)
              (list (date-year d)
                    (date-month d)
                    (date-day d)
                    (date-hour d)
                    (date-minute d)
                    (date-zone-offset d))))
(test-equal "14:00:00.500000000"
            (date->string (timezone-date cet 1719835200.5) "~H:~M:~S.~N"))
(test-equal "2024-07-01 08:00 -0400"
            (date->string (date-in-timezone (make-date 0 0 0 14 1 7 2024 7200)
                                            (timezone "EST5EDT"))
                          "~Y-~m-~d ~H:~M ~z"))

;; --- TZif data --------------------------------------------------------------------

(define (u32 n)
  ;; times of the version 1 block are clamped to 32 bits, as zic does
  (let* ((n (max -2147483648 (min 4294967295 n)))
         (n (if (< n 0) (+ n 4294967296) n)))
    (bytevector (quotient n 16777216)
                (modulo (quotient n 65536) 256)
                (modulo (quotient n 256) 256)
                (modulo n 256))))
(define (s64 n)
  (let ((n (if (< n 0) (+ n 18446744073709551616) n)))
    (bytevector-append (u32 (quotient n 4294967296))
                       (u32 (modulo n 4294967296)))))

;; a TZif file: types are (offset dst? abbreviation-index), transitions
;; (time . type)
(define (tzif version transitions types chars footer)
  (define (block time-bytes)
    (apply bytevector-append
           (append (map (lambda (tr) (time-bytes (car tr))) transitions)
                   (list (apply bytevector (map cdr transitions)))
                   (map (lambda (ty)
                          (bytevector-append
                           (u32 (car ty))
                           (bytevector (if (cadr ty) 1 0) (caddr ty))))
                        types)
                   (list (string->utf8 chars)))))
  (define (header v)
    (bytevector-append (string->utf8 "TZif")
                       (bytevector v)
                       (make-bytevector 15 0)
                       (u32 0)
                       (u32 0)
                       (u32 0)
                       (u32 (length transitions))
                       (u32 (length types))
                       (u32 (string-length chars))))
  (if (= version 0)
      (bytevector-append (header 0) (block u32))
      (bytevector-append (header version)
                         (block u32)
                         (header version)
                         (block s64)
                         (string->utf8 (string-append "\n" footer "\n")))))

(define types '((3600 #f 0) (7200 #t 4)))
(define chars "CET\x0;CEST\x0;")

(let
    ((z (tzif->timezone (tzif 0 '((1000 . 1) (2000 . 0)) types chars "")
                        "test")))
  (test-equal "test" (timezone-name z))
  (test-equal '(3600 7200 7200 3600 3600)
              (map (lambda (t) (timezone-offset z t))
                   '(0 1000 1999 2000 99999)))
  (test-equal "CEST" (timezone-abbreviation z 1500))
  (test-equal 1000 (timezone-next-transition z 0))
  (test-equal #f (timezone-next-transition z 2000)))

;; version 2: 64-bit times, and the footer's rule after the last transition
(let
    ((z (tzif->timezone (tzif (char->integer #\2)
                              '((-5000000000 . 0) (1000 . 1) (2000 . 0))
                              types
                              chars
                              "CET-1CEST,M3.5.0,M10.5.0/3"))))
  (test-equal "" (timezone-name z))
  (test-equal 7200 (timezone-offset z 1500))
  (test-equal 3600 (timezone-offset z 3000))
  (test-equal 7200 (timezone-offset z 1719835200))
  (test-equal 1711846800 (timezone-next-transition z 1705320000)))

(test-error (tzif->timezone (string->utf8
                             "not a tzif file at all, really not")))
(test-error (tzif->timezone (bytevector-copy (tzif 0 '() types chars "")
                                             0
                                             50)))

;; --- the system's tz database -------------------------------------------------------

(when (directory-exists? "/usr/share/zoneinfo")
  (let ((z (timezone "Europe/Zurich")))
    (test-equal "Europe/Zurich" (timezone-name z))
    (test-eq z (timezone "Europe/Zurich"))
    (test-equal 7200 (timezone-offset z 1719835200))
    (test-equal 3600 (timezone-offset z 1705320000))
    ;; Switzerland had no daylight saving time from 1946 to 1980
    (test-equal 3600 (timezone-offset z 205761600))
    (test-equal 1711846800 (timezone-next-transition z 1705320000))
    (test-equal 1719828000 (timezone-local->utc z 2024 7 1 12 0 0)))
  (test-equal "2024-07-01 08:00 EDT"
              (let ((z (timezone "America/New_York")))
                (string-append (date->string (timezone-date z 1719835200)
                                             "~Y-~m-~d ~H:~M ")
                               (timezone-abbreviation z 1719835200))))
  ;; half and quarter hours; a zone that changed its offset
  (test-equal 19800 (timezone-offset (timezone "Asia/Kolkata") 1719835200))
  (test-equal 20700 (timezone-offset (timezone "Asia/Kathmandu") 1719835200))
  (test-equal '(-36000 50400)
              (map (lambda (t) (timezone-offset (timezone "Pacific/Apia") t))
                   '(1293840000 1356998400)))
  (test-equal 0 (timezone-offset (timezone "Etc/UTC") 0))
  (let ((names (timezone-names)))
    (test-assert (member "Europe/Zurich" names))
    (test-assert (member "America/Argentina/Buenos_Aires" names))
    (test-assert (not (member "posix/Europe/Zurich" names)))
    (test-assert (let loop ((l names))
                   (or (null? (cdr l))
                       (and (string<? (car l) (cadr l)) (loop (cdr l)))))))
  (test-assert (timezone? (timezone "/usr/share/zoneinfo/Europe/Zurich"))))

(test-assert (timezone? (local-timezone)))

(test-end "scm timezone")
