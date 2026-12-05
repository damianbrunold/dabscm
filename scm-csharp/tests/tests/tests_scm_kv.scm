;; Tests for (scm kv): the embedded key-value database.

(import (scheme base)
        (scheme file)
        (srfi 18)
        (scm fs)
        (scm kv)
        (scm random access)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm kv")

(define dir (mktempdir '(prefix . "kv-test")))
(define (path name) (join-path dir name))

(define (error-message thunk)
  (guard (e ((error-object? e) (error-object-message e))
            (else e))
    (thunk)
    'no-error))

(define (file-bytes p)
  (call-with-random-access-file p
    'read
    (lambda (f) (random-access-file-read f 0 (random-access-file-size f)))))

(define (iota-list n)
  (let loop ((i (- n 1))
             (acc '()))
    (if (< i 0) acc (loop (- i 1) (cons i acc)))))

(define (for-all? p l) (or (null? l) (and (p (car l)) (for-all? p (cdr l)))))

;; --- basics ------------------------------------------------------------------

(define db (kv-open (path "a.kv")))
(test-assert (kv? db))
(test-equal #f (kv? 1))
(test-equal 0 (kv-count db))
(test-equal #f (kv-ref db "missing"))
(test-equal 0 (kv-ref db "missing" 0))
(kv-put! db "name" "Ada")
(test-equal "Ada" (kv-ref db "name"))
(test-equal #t (kv-contains? db "name"))
(test-equal #f (kv-contains? db "other"))
(kv-put! db "name" "Grace")
(test-equal "Grace" (kv-ref db "name"))
(test-equal 1 (kv-count db))
(kv-delete! db "name")
(test-equal #f (kv-contains? db "name"))
(kv-delete! db "name")
(test-equal 0 (kv-count db))
;; the file starts with the magic
(test-equal (string->utf8 "SCMKV001")
            (bytevector-copy (file-bytes (path "a.kv")) 0 8))

;; --- values and keys -----------------------------------------------------------

(define values-stored
  (list "plain" "Grüße, 東京 \"quoted\"\n" "" 42 -7 12345678901234567890 1/3 0.1
        -2.5e100
        #\a
        #\λ
        'sym
        '|with space|
        #t
        #f
        '()
        '(1 (2 "three") #(4 5))
        #(1 "x" #u8(9))
        (bytevector)
        (bytevector 0 255 10 13)))
(let loop ((vs values-stored) (i 0))
  (unless (null? vs)
    (kv-put! db (list 'v i) (car vs))
    (loop (cdr vs) (+ i 1))))
(test-equal values-stored
            (map (lambda (i) (kv-ref db (list 'v i)))
                 (iota-list (length values-stored))))

(test-equal 'ok
            (begin
              (for-each (lambda (k) (kv-put! db k k)) values-stored)
              'ok))
(test-assert (for-all? (lambda (k) (equal? k (kv-ref db k))) values-stored))

(test-equal "kv-put!: this value cannot be stored"
            (error-message (lambda () (kv-put! db 'p car))))
(test-equal "kv-put!: cyclic data cannot be stored"
            (error-message (lambda ()
                             (let ((l (list 1 2)))
                               (set-cdr! (cdr l) l)
                               (kv-put! db 'c l)))))
(test-equal "kv-put!: this value cannot be stored"
            (error-message (lambda () (kv-put! db car 1))))
;; shared structure is not a cycle
(let ((x (list 1 2)))
  (kv-put! db 'shared (list x x))
  (test-equal '((1 2) (1 2)) (kv-ref db 'shared)))
(kv-close db)

;; --- order, prefixes, ranges ------------------------------------------------------

(set! db (kv-open (path "order.kv")))
(for-each (lambda (k) (kv-put! db k #t))
          (list "b" "a" "ab" 10 2 1.5 #\z
                'sym
                '(user 42)
                '(user 7)
                '(user)
                '(group 1)
                #u8(1 2)
                #u8(1)
                #t
                #f
                #(1)))
(test-equal (list #f #t 1.5 2 10 #\z "a" "ab" "b"
                  'sym
                  #u8(1)
                  #u8(1 2)
                  '(group 1)
                  '(user)
                  '(user 7)
                  '(user 42)
                  #(1))
            (kv-keys db))
(test-equal '((user) (user 7) (user 42)) (kv-keys db '(user)))
(test-equal '("a" "ab") (kv-keys db "a"))
(test-equal '("a" "ab" "b") (kv-keys db ""))
(test-equal '(#u8(1) #u8(1 2)) (kv-keys db #u8(1)))
(test-equal '() (kv-keys db "zzz"))
(test-equal '((2 . #t) (10 . #t)) (kv-range db 2 #\a))
(test-equal '((#f . #t) (#t . #t)) (kv-range db #f 0))
(test-equal '(#(1)) (map car (kv-range db '(zzz) #f)))
(test-equal 17 (kv-count db))
(test-equal 3 (kv-fold db (lambda (k v n) (+ n 1)) 0 '(user)))
(test-equal '(("a" . #t) ("ab" . #t)) (kv->alist db "a"))
(let ((seen '()))
  (kv-for-each db (lambda (k v) (set! seen (cons k seen))) "a")
  (test-equal '("ab" "a") seen))
;; 1 and 1.0 are different keys
(kv-put! db 1 'exact)
(kv-put! db 1.0 'inexact)
(test-equal '(1 1.0) (map car (kv-range db 1 1.5)))
(kv-close db)

;; --- persistence ------------------------------------------------------------------

(set! db (kv-open (path "p.kv")))
(kv-put! db '(user 1) '((name . "Ada")))
(kv-put! db '(user 2) '((name . "Grace")))
(kv-put! db 'blob (bytevector 1 2 3))
(kv-delete! db '(user 2))
(kv-close db)
(kv-close db)
(test-equal "kv-ref: the database is closed"
            (error-message (lambda () (kv-ref db 'blob))))
(set! db (kv-open (path "p.kv")))
(test-equal '((blob . #u8(1 2 3)) ((user 1) (name . "Ada"))) (kv->alist db))
(kv-close db)

;; --- transactions -------------------------------------------------------------------

(set! db (kv-open (path "t.kv")))
(kv-put! db '(account 1) 100)
(kv-put! db '(account 2) 50)
(define (transfer! amount)
  (kv-transaction db
                  (lambda ()
                    (kv-put! db
                             '(account 1)
                             (- (kv-ref db '(account 1)) amount))
                    (when (< (kv-ref db '(account 1)) 0)
                      (error "not enough money"))
                    (kv-put! db
                             '(account 2)
                             (+ (kv-ref db '(account 2)) amount))
                    (kv-ref db '(account 2)))))
(test-equal 80 (transfer! 30))
(test-equal "not enough money" (error-message (lambda () (transfer! 500))))
(test-equal '(70 80) (list (kv-ref db '(account 1)) (kv-ref db '(account 2))))
;; reads, keys and counts see the transaction's changes; several values
(test-equal '(3 (new (account 1) (account 2)) #f 1 2)
            (call-with-values (lambda ()
                                (kv-transaction
                                 db
                                 (lambda ()
                                   (kv-put! db 'new 1)
                                   (kv-put! db 'gone 1)
                                   (kv-delete! db 'gone)
                                   (values (kv-count db)
                                           (kv-keys db)
                                           (kv-contains? db 'gone)
                                           (kv-ref db 'new)
                                           2))))
              list))
(test-equal #f (kv-contains? db 'gone))
;; a transaction inside another is part of it
(test-equal "outer"
            (error-message (lambda ()
                             (kv-transaction
                              db
                              (lambda ()
                                (kv-transaction
                                 db
                                 (lambda () (kv-put! db 'inner 1)))
                                (error "outer"))))))
(test-equal #f (kv-contains? db 'inner))
(kv-transaction db
                (lambda ()
                  (kv-delete! db 'new)
                  (kv-put! db 'new 2)))
(test-equal 2 (kv-ref db 'new))
(test-equal 1 (kv-update! db 'visits (lambda (n) (+ n 1)) 0))
(test-equal 2 (kv-update! db 'visits (lambda (n) (+ n 1)) 0))
(test-equal "kv-close: inside a transaction"
            (error-message (lambda ()
                             (kv-transaction db (lambda () (kv-close db))))))
(kv-close db)
(set! db (kv-open (path "t.kv")))
(test-equal '((new . 2) (visits . 2) ((account 1) . 70) ((account 2) . 80))
            (kv->alist db))
(kv-close db)

;; --- locking and read-only ------------------------------------------------------

(set! db (kv-open (path "l.kv")))
(kv-put! db 'x 1)
(test-equal "kv-open: the database is open for writing elsewhere"
            (error-message (lambda () (kv-open (path "l.kv")))))
(define ro (kv-open (path "l.kv") '((read-only . #t))))
(test-equal 1 (kv-ref ro 'x))
(test-equal "kv-put!: the database is read-only"
            (error-message (lambda () (kv-put! ro 'y 2))))
(kv-close ro)
(kv-close db)
;; after closing, it opens again
(set! db (kv-open (path "l.kv")))
(kv-close db)
(test-equal "kv-open: no such database"
            (error-message (lambda ()
                             (kv-open (path "none.kv") '((read-only . #t))))))
(call-with-output-file (path "text.kv")
  (lambda (p) (write-string "hello, this is not a database" p)))
(test-equal "kv-open: not a kv database"
            (error-message (lambda () (kv-open (path "text.kv")))))

;; --- threads ----------------------------------------------------------------------

(set! db (kv-open (path "threads.kv") '((sync . #f))))
(define threads
  (map (lambda (i)
         (make-thread (lambda ()
                        (let loop ((n 0))
                          (when (< n 50)
                            (kv-update! db 'counter (lambda (c) (+ c 1)) 0)
                            (kv-put! db (list 'thread i n) n)
                            (loop (+ n 1)))))))
       '(1 2 3 4)))
(for-each thread-start! threads)
(for-each thread-join! threads)
(test-equal 200 (kv-ref db 'counter))
(test-equal 201 (kv-count db))
(kv-close db)

;; --- crashes ----------------------------------------------------------------------

(define (commit-ends p)
  ;; the end of each commit in the file
  (let ((bv (file-bytes p)))
    (let loop ((pos 16) (acc '()))
      (if (>= pos (bytevector-length bv))
          (reverse acc)
          (let
              ((len (+ (bytevector-u8-ref bv pos)
                       (* 256 (bytevector-u8-ref bv (+ pos 1))))))
            (loop (+ pos 8 len) (cons (+ pos 8 len) acc)))))))

(set! db (kv-open (path "c.kv")))
(kv-put! db 'a 1)
(kv-put! db 'b 2)
(kv-put! db 'c 3)
(kv-close db)
(define ends (commit-ends (path "c.kv")))
(test-equal 3 (length ends))
;; the last commit half written
(call-with-random-access-file (path "c.kv")
  'update
  (lambda (f) (random-access-file-truncate! f (- (caddr ends) 3))))
(set! db (kv-open (path "c.kv")))
(test-equal '((a . 1) (b . 2)) (kv->alist db))
(test-equal (cadr ends) (cdr (assq 'file-size (kv-stats db))))
(kv-put! db 'd 4)
(kv-close db)
(set! db (kv-open (path "c.kv")))
(test-equal '((a . 1) (b . 2) (d . 4)) (kv->alist db))
(kv-close db)
;; a damaged byte in the last commit (its checksum fails)
(let ((end (caddr (commit-ends (path "c.kv")))))
  (call-with-random-access-file (path "c.kv")
    'update
    (lambda (f)
      (let ((b (bytevector-u8-ref (random-access-file-read f (- end 1) 1) 0)))
        (random-access-file-write! f
                                   (- end 1)
                                   (bytevector (modulo (+ b 1) 256)))))))
(set! db (kv-open (path "c.kv")))
(test-equal '((a . 1) (b . 2)) (kv->alist db))
(kv-close db)
;; garbage after the last commit
(call-with-random-access-file (path "c.kv")
  'update
  (lambda (f)
    (random-access-file-write! f
                               (random-access-file-size f)
                               (bytevector 200 0 0 0 1 2))))
(set! db (kv-open (path "c.kv") '((read-only . #t))))
(test-equal '((a . 1) (b . 2)) (kv->alist db))
(kv-close db)
;; a read-only open leaves the file as it is
(test-equal (+ (cadr ends) 6) (bytevector-length (file-bytes (path "c.kv"))))

;; --- compaction ------------------------------------------------------------------

(set! db (kv-open (path "k.kv")))
(let loop ((i 0))
  (when (< i 100)
    (kv-put! db 'key i)
    (kv-put! db (list 'item (modulo i 10)) (make-string 20 #\x))
    (loop (+ i 1))))
(define before (kv-stats db))
(test-equal 11 (cdr (assq 'count before)))
(kv-compact! db)
(define after (kv-stats db))
(test-equal 11 (cdr (assq 'count after)))
(test-assert (< (cdr (assq 'file-size after))
                (quotient (cdr (assq 'file-size before)) 5)))
(test-equal (cdr (assq 'live-size before)) (cdr (assq 'live-size after)))
(test-equal (cdr (assq 'file-size after))
            (bytevector-length (file-bytes (path "k.kv"))))
(test-equal 99 (kv-ref db 'key))
(kv-put! db 'more 1)
(kv-close db)
(set! db (kv-open (path "k.kv")))
(test-equal 12 (kv-count db))
(test-equal (make-string 20 #\x) (kv-ref db '(item 3)))
(kv-close db)
;; automatic: from compact-min-size, when less than half is in use
(set! db (kv-open (path "auto.kv") '((compact-min-size . 2000))))
(let loop ((i 0))
  (when (< i 300)
    (kv-put! db 'counter i)
    (loop (+ i 1))))
(test-assert (< (cdr (assq 'file-size (kv-stats db))) 2000))
(test-equal 299 (kv-ref db 'counter))
(kv-close db)
(set! db
      (kv-open (path "manual.kv")
               '((auto-compact . #f) (compact-min-size . 2000))))
(let loop ((i 0))
  (when (< i 300)
    (kv-put! db 'counter i)
    (loop (+ i 1))))
(test-assert (> (cdr (assq 'file-size (kv-stats db))) 2000))
(kv-close db)
;; an interrupted compaction leaves a file that the next open removes
(call-with-output-file (path "k.kv.compact")
  (lambda (p) (write-string "partial" p)))
(set! db (kv-open (path "k.kv")))
(test-equal #f (file-exists? (path "k.kv.compact")))
(test-equal 12 (kv-count db))
(kv-close db)

(rm dir 'recursive 'force)

(test-end "scm kv")
