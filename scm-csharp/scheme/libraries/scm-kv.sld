(define-library (scm kv)
  (import (scheme base)
          (scheme file)
          (scheme read)
          (scheme write)
          (srfi 18)
          (srfi 69)
          (srfi 132)
          (scm random access))
  (export kv->alist
          kv-close
          kv-compact!
          kv-contains?
          kv-count
          kv-delete!
          kv-fold
          kv-for-each
          kv-keys
          kv-open
          kv-put!
          kv-range
          kv-ref
          kv-stats
          kv-transaction
          kv-update!
          kv?)
  (begin
    ;; ================================================================
    ;; (scm kv) -- an embedded key-value database in one file.
    ;;
    ;; Keys and values are Scheme data (anything write and read
    ;; round-trip: numbers, strings, symbols, characters, booleans,
    ;; bytevectors, lists and vectors of these). Every change is
    ;; appended to the file as a commit; the keys and the places of
    ;; their values are kept in memory, the values stay on disk.
    ;;
    ;; File layout (integers little-endian):
    ;;   header (16 bytes): magic "SCMKV001", 8 bytes reserved (zero)
    ;;   commit: u32 body length, u32 CRC-32 of the body, body
    ;;   body:   u32 operation count, then the operations
    ;;   operation: u8 kind, u32 key length, key (written datum, UTF-8),
    ;;     for a put: u32 value length, value
    ;;   kinds: 1 put (value written as a datum), 2 put (value a
    ;;     bytevector, raw), 3 delete
    ;;
    ;; A commit is synced to disk before it counts. On open the commits
    ;; are read in order; a torn or damaged commit at the end (a crash
    ;; while writing) is cut off. Compaction writes the live entries to a
    ;; new file and puts it in place of the old one.
    ;; ================================================================

    (define magic (string->utf8 "SCMKV001"))
    (define header-size 16)
    (define kind-datum 1)
    (define kind-bytes 2)
    (define kind-delete 3)
    (define crc32 (%primitive "crc32"))

    (define-record-type kv-db
      (make-kv-db path raf read-only sync auto-compact compact-min-size)
      kv?
      (path kv-path)
      (raf kv-raf set-kv-raf!)
      (read-only kv-read-only?)
      (sync kv-sync?)
      (auto-compact kv-auto-compact?)
      (compact-min-size kv-compact-min-size)
      ;; key -> #(value-offset value-length kind entry-size)
      (index kv-index set-kv-index!)
      (size kv-size set-kv-size!) ; end of the last good commit
      (live kv-live set-kv-live!) ; bytes of the entries in use
      (sorted kv-sorted set-kv-sorted!) ; vector of the keys, or #f
      (lock kv-lock set-kv-lock!) ; the lock file's handle, or #f
      (mutex kv-mutex set-kv-mutex!)
      (owner kv-owner set-kv-owner!)
      (depth kv-depth set-kv-depth!)
      (pending kv-pending set-kv-pending!) ; transaction, or #f
      (closed kv-closed? set-kv-closed!))

    ;; --- bytes -------------------------------------------------------

    (define (u32-ref bv i)
      (+ (bytevector-u8-ref bv i)
         (* 256 (bytevector-u8-ref bv (+ i 1)))
         (* 65536 (bytevector-u8-ref bv (+ i 2)))
         (* 16777216 (bytevector-u8-ref bv (+ i 3)))))

    (define (u32-set! bv i n)
      (bytevector-u8-set! bv i (modulo n 256))
      (bytevector-u8-set! bv (+ i 1) (modulo (quotient n 256) 256))
      (bytevector-u8-set! bv (+ i 2) (modulo (quotient n 65536) 256))
      (bytevector-u8-set! bv (+ i 3) (modulo (quotient n 16777216) 256)))

    (define (u32 n)
      (let ((bv (make-bytevector 4)))
        (u32-set! bv 0 n)
        bv))

    ;; the bytevectors of the list parts, one after the other
    (define (concatenate parts)
      (let* ((n (let loop ((ps parts) (n 0))
                  (if (null? ps)
                      n
                      (loop (cdr ps) (+ n (bytevector-length (car ps)))))))
             (out (make-bytevector n)))
        (let loop ((ps parts) (i 0))
          (if (null? ps)
              out
              (begin
                (bytevector-copy! out i (car ps))
                (loop (cdr ps) (+ i (bytevector-length (car ps)))))))))

    (define (datum->bytes x)
      (let ((p (open-output-string)))
        (write x p)
        (string->utf8 (get-output-string p))))

    (define (bytes->datum bv) (read (open-input-string (utf8->string bv))))

    ;; data that write and read give back: no procedures, records, ports,
    ;; eof or unspecified values, and no cycles
    (define (check-storable who x)
      ;; first without looking for cycles, for up to so many parts (a cycle
      ;; uses them up); then, for large or cyclic data, with a table of
      ;; the pairs and vectors being walked
      (let ((budget 100000))
        (unless (let walk ((x x))
                  (set! budget (- budget 1))
                  (cond ((< budget 0) #f)
                        ((pair? x) (and (walk (car x)) (walk (cdr x))))
                        ((vector? x)
                         (let loop ((i 0))
                           (or (= i (vector-length x))
                               (and (walk (vector-ref x i)) (loop (+ i 1))))))
                        (else (storable-atom! who x))))
          (let ((open (make-hash-table eq?)))
            (let walk ((x x))
              (cond ((or (pair? x) (vector? x))
                     (when (hash-table-ref/default open x #f)
                       (error (string-append who
                                             ": cyclic data cannot be stored")))
                     (hash-table-set! open x #t)
                     (if (pair? x)
                         (begin
                           (walk (car x))
                           (walk (cdr x)))
                         (vector-for-each walk x))
                     (hash-table-delete! open x))
                    (else (storable-atom! who x))))))))

    ;; a copy that later changes of x (a string, a list) do not reach, for
    ;; the keys of the index
    (define (copy-datum x)
      (cond ((pair? x) (cons (copy-datum (car x)) (copy-datum (cdr x))))
            ((vector? x) (vector-map copy-datum x))
            ((string? x) (string-copy x))
            ((bytevector? x) (bytevector-copy x))
            (else x)))

    (define (storable-atom! who x)
      (if (or (boolean? x)
              (number? x)
              (char? x)
              (string? x)
              (symbol? x)
              (bytevector? x)
              (null? x))
          #t
          (error (string-append who ": this value cannot be stored") x)))

    ;; --- key order ---------------------------------------------------
    ;; booleans, numbers, characters, strings, symbols, bytevectors, (),
    ;; pairs (lists compare element by element), vectors

    (define (rank x)
      (cond ((boolean? x) 0)
            ((number? x) 1)
            ((char? x) 2)
            ((string? x) 3)
            ((symbol? x) 4)
            ((bytevector? x) 5)
            ((null? x) 6)
            ((pair? x) 7)
            ((vector? x) 8)
            (else 9)))

    ;; -1, 0 or 1
    (define (compare a b)
      (let ((ra (rank a))
            (rb (rank b)))
        (cond ((eq? a b) 0)
              ((< ra rb) -1)
              ((> ra rb) 1)
              (else (case ra
                      ((0)
                       (cond ((eq? a b) 0)
                             (a 1)
                             (else -1)))
                      ((1) (compare-numbers a b))
                      ((2)
                       (cond ((char<? a b) -1)
                             ((char<? b a) 1)
                             (else 0)))
                      ((3)
                       (cond ((string<? a b) -1)
                             ((string<? b a) 1)
                             (else 0)))
                      ((4) (compare (symbol->string a) (symbol->string b)))
                      ((5) (compare-bytes a b))
                      ((6) 0)
                      ((7)
                       (let ((c (compare (car a) (car b))))
                         (if (= c 0) (compare (cdr a) (cdr b)) c)))
                      ((8) (compare (vector->list a) (vector->list b)))
                      (else 0))))))

    ;; reals by value (1 before 1.0: both are keys, as they are not
    ;; equal?), after them other numbers by their written form
    (define (compare-numbers a b)
      (cond ((and (real? a) (real? b))
             (cond ((< a b) -1)
                   ((> a b) 1)
                   ((and (exact? a) (inexact? b)) -1)
                   ((and (inexact? a) (exact? b)) 1)
                   (else 0)))
            ((real? a) -1)
            ((real? b) 1)
            (else (compare (number->string a) (number->string b)))))

    (define (compare-bytes a b)
      (let ((na (bytevector-length a))
            (nb (bytevector-length b)))
        (let loop ((i 0))
          (cond ((and (= i na) (= i nb)) 0)
                ((= i na) -1)
                ((= i nb) 1)
                ((< (bytevector-u8-ref a i) (bytevector-u8-ref b i)) -1)
                ((> (bytevector-u8-ref a i) (bytevector-u8-ref b i)) 1)
                (else (loop (+ i 1)))))))

    (define (key<? a b) (< (compare a b) 0))

    ;; key starts with prefix: a string or bytevector with its first
    ;; characters or bytes, a list with its first elements
    (define (prefix-match? prefix key)
      (cond ((string? prefix)
             (and (string? key)
                  (<= (string-length prefix) (string-length key))
                  (string=? prefix (substring key 0 (string-length prefix)))))
            ((bytevector? prefix)
             (and (bytevector? key)
                  (<= (bytevector-length prefix) (bytevector-length key))
                  (let loop ((i 0))
                    (or (= i (bytevector-length prefix))
                        (and (= (bytevector-u8-ref prefix i)
                                (bytevector-u8-ref key i))
                             (loop (+ i 1)))))))
            ((list? prefix)
             (let loop ((p prefix) (k key))
               (cond ((null? p) #t)
                     ((pair? k)
                      (and (equal? (car p) (car k)) (loop (cdr p) (cdr k))))
                     (else #f))))
            (else (equal? prefix key))))

    ;; --- locking ------------------------------------------------------
    ;; one thread at a time; the thread that holds the database may enter
    ;; again (a transaction calls kv-put!)

    (define (with-db who db thunk)
      (when (kv-closed? db)
        (error (string-append who ": the database is closed") (kv-path db)))
      (let ((me (current-thread)))
        (if (eq? (kv-owner db) me)
            (thunk)
            (dynamic-wind
              (lambda ()
                (mutex-lock! (kv-mutex db))
                (set-kv-owner! db me))
              thunk
              (lambda ()
                (set-kv-owner! db #f)
                (mutex-unlock! (kv-mutex db)))))))

    ;; --- opening ------------------------------------------------------

    (define (option options key default)
      (let ((e (assq key options))) (if e (cdr e) default)))

    (define (kv-open path . opts)
      "Syntax: (kv-open path [options])
Library: (scm kv)
Description: Opens the key-value database in the file path, creating it if it
  does not exist, and returns a database handle. options is an alist:
  (read-only . #t) opens without writing (no lock; the data as it was at
  opening); (sync . #f) does not sync each commit to disk (faster; a commit can
  then be lost in a power failure, not in a crash of the program);
  (auto-compact . #f) leaves compaction to kv-compact!; (compact-min-size . n),
  default 1048576, is the file size from which a commit compacts the file when
  less than half of it is in use. Only one process can have a database open for
  writing: another kv-open raises an error while it is open. A damaged commit at
  the end of the file (a crash while writing) is removed.
Example:
  (define db (kv-open \"app.kv\"))
  (kv-put! db '(user 42) '((name . \"Ada\")))
  (kv-ref db '(user 42)) => ((name . \"Ada\"))
  (kv-close db)"
      (let* ((options (if (pair? opts) (car opts) '()))
             (read-only (option options 'read-only #f))
             (lock (and (not read-only) (acquire-lock path)))
             (tmp (string-append path ".compact")))
        (guard (e (else (when lock (release-lock lock)) (raise e)))
          (when (and read-only (not (file-exists? path)))
            (error "kv-open: no such database" path))
          ;; an interrupted compaction: the old file is still the database
          (when (and lock (file-exists? tmp)) (delete-file tmp))
          (let* ((raf (open-random-access-file path
                                               (if read-only 'read 'update)))
                 (db (make-kv-db path raf read-only
                                 (option options 'sync #t)
                                 (option options 'auto-compact #t)
                                 (option options 'compact-min-size 1048576))))
            (set-kv-lock! db lock)
            (set-kv-mutex! db (make-mutex 'kv))
            (set-kv-owner! db #f)
            (set-kv-depth! db 0)
            (set-kv-pending! db #f)
            (set-kv-closed! db #f)
            (set-kv-sorted! db #f)
            (guard (e (else (close-random-access-file raf) (raise e)))
              (load-file! db))
            db))))

    (define (acquire-lock path)
      (let
          ((h (guard (e (else #f)) (file-lock (string-append path ".lock")))))
        (or h
            (error "kv-open: the database is open for writing elsewhere"
                   path))))

    (define (release-lock h) (guard (e (else #f)) (file-unlock h)))

    ;; file-lock and file-unlock of (scm fs), without importing all of it
    (define file-lock (%primitive "file-lock"))
    (define file-unlock (%primitive "file-unlock"))

    (define (load-file! db)
      (let* ((raf (kv-raf db))
             (size (random-access-file-size raf)))
        (set-kv-index! db (make-hash-table equal?))
        (set-kv-live! db 0)
        (cond ((< size header-size)
               (when
                   (and (> size 0)
                        (not (bytevector=?
                              (random-access-file-read raf 0 size)
                              (bytevector-copy magic 0 size))))
                 (error "kv-open: not a kv database" (kv-path db)))
               (when (kv-read-only? db)
                 (error "kv-open: not a kv database" (kv-path db)))
               ;; new (or cut short while the header was written)
               (random-access-file-truncate! raf 0)
               (random-access-file-write!
                raf
                0
                (concatenate (list magic (make-bytevector 8 0))))
               (when (kv-sync? db) (random-access-file-flush raf))
               (set-kv-size! db header-size))
              (else (unless
                        (bytevector=? (random-access-file-read raf 0 8) magic)
                      (error "kv-open: not a kv database" (kv-path db)))
                    (let ((end (scan! db header-size size)))
                      (set-kv-size! db end)
                      (when (and (< end size) (not (kv-read-only? db)))
                        (random-access-file-truncate! raf end)
                        (when (kv-sync? db)
                          (random-access-file-flush raf))))))))

    (define (bytevector=? a b) (equal? a b))

    ;; read the commits from pos; the end of the last good one
    (define (scan! db pos size)
      (let ((raf (kv-raf db)))
        (let loop ((pos pos))
          (if (> (+ pos 8) size)
              pos
              (let* ((head (random-access-file-read raf pos 8))
                     (len (u32-ref head 0))
                     (crc (u32-ref head 4)))
                (if (> (+ pos 8 len) size)
                    pos
                    (let ((body (random-access-file-read raf (+ pos 8) len)))
                      (if (and (= (bytevector-length body) len)
                               (= (crc32 body) crc)
                               (well-formed? body))
                          (begin
                            (apply-body! db body (+ pos 8))
                            (loop (+ pos 8 len)))
                          pos))))))))

    ;; the operations fill the body exactly
    (define (well-formed? body)
      (let ((n (bytevector-length body)))
        (and (>= n 4)
             (let loop ((i 4)
                        (count (u32-ref body 0)))
               (cond ((= count 0) (= i n))
                     ((> (+ i 5) n) #f)
                     (else (let* ((kind (bytevector-u8-ref body i))
                                  (klen (u32-ref body (+ i 1)))
                                  (j (+ i 5 klen)))
                             (cond ((> j n) #f)
                                   ((= kind kind-delete) (loop j (- count 1)))
                                   ((or (= kind kind-datum)
                                        (= kind kind-bytes))
                                    (and
                                     (<= (+ j 4) n)
                                     (let ((k (+ j 4 (u32-ref body j))))
                                       (and (<= k n) (loop k (- count 1))))))
                                   (else #f)))))))))

    ;; the operations of a commit's body (at offset base in the file) into
    ;; the index
    ;; keys: the operations' keys if known (a commit just written), else
    ;; they are read from the body
    (define (apply-body! db body base . keys)
      (let loop ((i 4)
                 (count (u32-ref body 0))
                 (keys (if (pair? keys) (car keys) #f)))
        (unless (= count 0)
          (let* ((kind (bytevector-u8-ref body i))
                 (klen (u32-ref body (+ i 1)))
                 (key (if keys
                          (car keys)
                          (bytes->datum
                           (bytevector-copy body (+ i 5) (+ i 5 klen)))))
                 (rest (and keys (cdr keys)))
                 (j (+ i 5 klen)))
            (if (= kind kind-delete)
                (begin
                  (index-delete! db key)
                  (loop j (- count 1) rest))
                (let ((vlen (u32-ref body j)))
                  (index-put! db key
                              (vector (+ base j 4)
                                      vlen
                                      kind
                                      (- (+ j 4 vlen) i)))
                  (loop (+ j 4 vlen) (- count 1) rest)))))))

    (define (index-put! db key entry)
      (let ((old (hash-table-ref/default (kv-index db) key #f)))
        (if old
            (set-kv-live! db (- (kv-live db) (vector-ref old 3)))
            (set-kv-sorted! db #f))
        (hash-table-set! (kv-index db) key entry)
        (set-kv-live! db (+ (kv-live db) (vector-ref entry 3)))))

    (define (index-delete! db key)
      (let ((old (hash-table-ref/default (kv-index db) key #f)))
        (when old
          (set-kv-live! db (- (kv-live db) (vector-ref old 3)))
          (hash-table-delete! (kv-index db) key)
          (set-kv-sorted! db #f))))

    (define (kv-close db)
      "Syntax: (kv-close db)
Library: (scm kv)
Description: Closes the database db and releases its lock. Closing it again does
  nothing.
Example:
  (kv-close db)"
      (unless (kv-closed? db)
        (with-db "kv-close"
          db
          (lambda ()
            (when (kv-pending db) (error "kv-close: inside a transaction"))
            (set-kv-closed! db #t)
            (close-random-access-file (kv-raf db))
            (when (kv-lock db) (release-lock (kv-lock db)))))))

    ;; --- reading ------------------------------------------------------

    (define (read-value db entry)
      (let
          ((bv (random-access-file-read (kv-raf db)
                                        (vector-ref entry 0)
                                        (vector-ref entry 1))))
        (if (= (vector-ref entry 2) kind-bytes) bv (bytes->datum bv))))

    ;; key's value as the database (with a transaction's changes) has it:
    ;; (found? . value)
    (define (lookup db key)
      (let
          ((p (and (kv-pending db)
                   (hash-table-ref/default (kv-pending db) key #f))))
        (cond ((and p (eq? (car p) 'delete)) (cons #f #f))
              (p (cons #t (cdr p)))
              (else (let
                        ((entry (hash-table-ref/default (kv-index db)
                                                        key
                                                        #f)))
                      (if entry
                          (cons #t (read-value db entry))
                          (cons #f #f)))))))

    (define (kv-ref db key . default)
      "Syntax: (kv-ref db key [default])
Library: (scm kv)
Description: Returns the value stored under key in db, or default (#f if not
  given) if there is none. The value is read from the file.
Example:
  (kv-ref db \"missing\" 0) => 0"
      (with-db "kv-ref"
        db
        (lambda ()
          (let ((r (lookup db key)))
            (cond ((car r) (cdr r))
                  ((pair? default) (car default))
                  (else #f))))))

    (define (kv-contains? db key)
      "Syntax: (kv-contains? db key)
Library: (scm kv)
Description: Returns #t if db has a value under key, else #f.
Example:
  (kv-contains? db '(user 42)) => #t"
      (with-db "kv-contains?" db (lambda () (car (lookup db key)))))

    ;; the keys in order, with a transaction's changes
    (define (sorted-keys db)
      (let ((stored (or (kv-sorted db)
                        (let
                            ((v (list->vector
                                 (hash-table-keys (kv-index db)))))
                          (vector-sort! key<? v)
                          (set-kv-sorted! db v)
                          v))))
        (if (not (kv-pending db))
            stored
            (let ((p (kv-pending db)))
              (let
                  ((v (list->vector (append
                                     (filter-list
                                      (lambda (k)
                                        (let
                                            ((e
                                              (hash-table-ref/default p k
                                                                      #f)))
                                          (not
                                           (and e (eq? (car e) 'delete)))))
                                      (vector->list stored))
                                     (filter-list
                                      (lambda (k)
                                        (and
                                         (eq? (car (hash-table-ref p k)) 'put)
                                         (not
                                          (hash-table-ref/default
                                           (kv-index db)
                                           k
                                           #f))))
                                      (hash-table-keys p))))))
                (vector-sort! key<? v)
                v)))))

    (define (filter-list keep? l)
      (let loop ((l l) (acc '()))
        (cond ((null? l) (reverse acc))
              ((keep? (car l)) (loop (cdr l) (cons (car l) acc)))
              (else (loop (cdr l) acc)))))

    ;; the first index of v whose key is not before key
    (define (lower-bound v key)
      (let loop ((lo 0)
                 (hi (vector-length v)))
        (if (< lo hi)
            (let ((mid (quotient (+ lo hi) 2)))
              (if (key<? (vector-ref v mid) key)
                  (loop (+ mid 1) hi)
                  (loop lo mid)))
            lo)))

    ;; the keys from (inclusive) to (exclusive), or with prefix, in order.
    ;; A prefix's keys follow each other in the order, from the first one
    ;; not before the prefix
    (define (select-keys db from to prefix)
      (let* ((v (sorted-keys db))
             (n (vector-length v))
             (start (cond (prefix (lower-bound v prefix))
                          (from (lower-bound v from))
                          (else 0))))
        (let loop ((i start) (acc '()))
          (if (= i n)
              (reverse acc)
              (let ((k (vector-ref v i)))
                (cond ((and prefix (not (prefix-match? prefix k)))
                       (reverse acc))
                      ((and to (not (key<? k to))) (reverse acc))
                      (else (loop (+ i 1) (cons k acc)))))))))

    (define (kv-keys db . prefix)
      "Syntax: (kv-keys db [prefix])
Library: (scm kv)
Description: Returns the keys of db in order, or only those that begin with
  prefix: a string's or bytevector's keys that start with it, a list's keys that
  are lists starting with its elements. Keys are ordered by type (booleans,
  numbers, characters, strings, symbols, bytevectors, lists, vectors), then by
  value; lists element by element.
Example:
  (kv-keys db '(user)) => ((user 7) (user 42))"
      (with-db "kv-keys"
        db
        (lambda ()
          (select-keys db #f #f (if (pair? prefix) (car prefix) #f)))))

    (define (kv-count db)
      "Syntax: (kv-count db)
Library: (scm kv)
Description: Returns the number of keys in db.
Example:
  (kv-count db) => 2"
      (with-db "kv-count"
        db
        (lambda ()
          (if (kv-pending db)
              (vector-length (sorted-keys db))
              (hash-table-size (kv-index db))))))

    (define (kv-fold db proc init . prefix)
      "Syntax: (kv-fold db proc init [prefix])
Library: (scm kv)
Description: Calls (proc key value acc) for each key of db in order (only those
  that begin with prefix, as in kv-keys), with acc starting as init and then the
  previous call's result, and returns the last result.
Example:
  (kv-fold db (lambda (k v n) (+ n 1)) 0 '(user)) => 2"
      (with-db "kv-fold"
        db
        (lambda ()
          (let loop ((keys (select-keys db #f #f
                                        (if (pair? prefix) (car prefix) #f)))
                     (acc init))
            (if (null? keys)
                acc
                (loop (cdr keys)
                      (proc (car keys) (cdr (lookup db (car keys))) acc)))))))

    (define (kv-for-each db proc . prefix)
      "Syntax: (kv-for-each db proc [prefix])
Library: (scm kv)
Description: Calls (proc key value) for each key of db in order, or for those
  that begin with prefix (as in kv-keys).
Example:
  (kv-for-each db (lambda (k v) (write k) (newline)))"
      (apply kv-fold db
             (lambda (k v acc)
               (proc k v)
               acc)
             #f
             prefix))

    (define (kv->alist db . prefix)
      "Syntax: (kv->alist db [prefix])
Library: (scm kv)
Description: Returns the keys of db (or those that begin with prefix, as in
  kv-keys) with their values as an alist, in key order.
Example:
  (kv->alist db \"config/\") => ((\"config/port\" . 8080))"
      (reverse (apply kv-fold db
                      (lambda (k v acc) (cons (cons k v) acc))
                      '()
                      prefix)))

    (define (kv-range db from to)
      "Syntax: (kv-range db from to)
Library: (scm kv)
Description: Returns the keys k of db with from <= k < to in key order, with their
  values, as an alist. from or to #f leaves that side open.
Example:
  (kv-range db 10 20) => ((10 . a) (15 . b))"
      (with-db "kv-range"
        db
        (lambda ()
          (map (lambda (k) (cons k (cdr (lookup db k))))
               (select-keys db from to #f)))))

    ;; --- writing ------------------------------------------------------

    (define (check-writable who db)
      (when (kv-read-only? db)
        (error (string-append who ": the database is read-only")
               (kv-path db))))

    ;; one change: in the transaction if there is one, else committed now
    (define (change! who db key op)
      (with-db who
        db
        (lambda ()
          (check-writable who db)
          (check-storable who key)
          (when (eq? (car op) 'put) (check-storable who (cdr op)))
          (if (kv-pending db)
              (hash-table-set! (kv-pending db) key op)
              (commit! db (list (cons key op)))))))

    (define (kv-put! db key value)
      "Syntax: (kv-put! db key value)
Library: (scm kv)
Description: Stores value under key in db, replacing any value it had, and
  commits the change (inside kv-transaction: with the transaction). A
  bytevector value is stored as its bytes. Raises an error for values that write
  and read do not give back (procedures, records, ports, cyclic data).
Example:
  (kv-put! db \"config/port\" 8080)"
      (change! "kv-put!" db key (cons 'put value)))

    (define (kv-delete! db key)
      "Syntax: (kv-delete! db key)
Library: (scm kv)
Description: Removes key and its value from db, if it is there, and commits the
  change (inside kv-transaction: with the transaction).
Example:
  (kv-delete! db \"config/port\")"
      (with-db "kv-delete!"
        db
        (lambda ()
          (when (car (lookup db key))
            (change! "kv-delete!" db key (list 'delete))))))

    (define (kv-update! db key proc . default)
      "Syntax: (kv-update! db key proc [default])
Library: (scm kv)
Description: Stores (proc value) under key, value being key's value or default
  (#f if not given), and returns the new value. No other thread changes db in
  between.
Example:
  (kv-update! db 'visits (lambda (n) (+ n 1)) 0) => 1"
      (with-db "kv-update!"
        db
        (lambda ()
          (let* ((r (lookup db key))
                 (new (proc (cond ((car r) (cdr r))
                                  ((pair? default) (car default))
                                  (else #f)))))
            (kv-put! db key new)
            new))))

    (define (kv-transaction db thunk)
      "Syntax: (kv-transaction db thunk)
Library: (scm kv)
Description: Calls thunk; the puts and deletes it makes in db are committed
  together when it returns, as one change, or not at all if it raises an error
  (or a crash happens before the commit). Reads inside thunk see its changes.
  Other threads wait until it is done. A transaction inside another is part of
  it. Returns the values of thunk.
Example:
  (kv-transaction db
    (lambda ()
      (kv-put! db '(account 1) (- (kv-ref db '(account 1)) 10))
      (kv-put! db '(account 2) (+ (kv-ref db '(account 2)) 10))))"
      (with-db "kv-transaction"
        db
        (lambda ()
          (check-writable "kv-transaction" db)
          (if (kv-pending db)
              (thunk)
              (let ((p (make-hash-table equal?)))
                (set-kv-pending! db p)
                (let
                    ((results (guard
                                  (e (else (set-kv-pending! db #f) (raise e)))
                                (call-with-values thunk list))))
                  (set-kv-pending! db #f)
                  ;; deletes of keys the file does not have are left out
                  (let ((ops (filter-list
                              (lambda (o)
                                (or (eq? (cadr o) 'put)
                                    (hash-table-ref/default (kv-index db)
                                                            (car o)
                                                            #f)))
                              (map (lambda (k) (cons k (hash-table-ref p k)))
                                   (let
                                       ((v
                                         (list->vector (hash-table-keys p))))
                                     (vector-sort! key<? v)
                                     (vector->list v))))))
                    (unless (null? ops) (commit! db ops)))
                  (apply values results)))))))

    ;; op: (put . value), (delete), or for compaction (raw kind . bytes),
    ;; a stored value as it is
    (define (encode-op key op)
      (let ((kb (datum->bytes key)))
        (case (car op)
          ((delete)
           (list (bytevector kind-delete) (u32 (bytevector-length kb)) kb))
          ((raw)
           (let ((vb (cddr op)))
             (list (bytevector (cadr op))
                   (u32 (bytevector-length kb))
                   kb
                   (u32 (bytevector-length vb))
                   vb)))
          (else (let* ((v (cdr op))
                       (vb (if (bytevector? v) v (datum->bytes v))))
                  (list (bytevector (if (bytevector? v)
                                        kind-bytes
                                        kind-datum))
                        (u32 (bytevector-length kb))
                        kb
                        (u32 (bytevector-length vb))
                        vb))))))

    (define (encode-body ops)
      (concatenate (cons (u32 (length ops))
                         (apply append
                                (map (lambda (o) (encode-op (car o) (cdr o)))
                                     ops)))))

    ;; append a commit of ops ((key . op) ...) and sync it; then the index
    (define (commit! db ops)
      (let* ((body (encode-body ops))
             (raf (kv-raf db))
             (pos (kv-size db))
             (head (make-bytevector 8)))
        (u32-set! head 0 (bytevector-length body))
        (u32-set! head 4 (crc32 body))
        (random-access-file-write! raf pos (concatenate (list head body)))
        (when (kv-sync? db) (random-access-file-flush raf))
        (set-kv-size! db (+ pos 8 (bytevector-length body)))
        (apply-body! db body
                     (+ pos 8)
                     (map (lambda (o) (copy-datum (car o))) ops))
        (when
            (and (kv-auto-compact? db)
                 (>= (kv-size db) (kv-compact-min-size db))
                 (< (* 2 (kv-live db)) (- (kv-size db) header-size)))
          (compact! db))))

    ;; --- compaction ---------------------------------------------------

    (define (kv-compact! db)
      "Syntax: (kv-compact! db)
Library: (scm kv)
Description: Rewrites the file of db with only the values in use, which frees
  the space of replaced and deleted ones. The new file replaces the old one only
  when it is complete. Commits do this on their own when the file is larger than
  compact-min-size and less than half of it is in use (see kv-open).
Example:
  (kv-compact! db)"
      (with-db "kv-compact!"
        db
        (lambda ()
          (check-writable "kv-compact!" db)
          (when (kv-pending db) (error "kv-compact!: inside a transaction"))
          (compact! db))))

    ;; the live entries, in key order, as commits of about 1 MiB each
    (define (compact! db)
      (let* ((path (kv-path db))
             (tmp (string-append path ".compact"))
             (old (kv-raf db))
             (out (open-random-access-file tmp 'write)))
        (guard
            (e (else (close-random-access-file out)
                     (when (file-exists? tmp) (delete-file tmp))
                     (raise e)))
          (random-access-file-write! out 0
                                     (concatenate
                                      (list magic (make-bytevector 8 0))))
          (let loop ((keys (vector->list (sorted-keys db)))
                     (batch '())
                     (bytes 0)
                     (pos header-size))
            (define (flush)
              (if (null? batch)
                  pos
                  (let* ((ops (reverse batch))
                         (body (encode-body ops))
                         (head (make-bytevector 8)))
                    (u32-set! head 0 (bytevector-length body))
                    (u32-set! head 4 (crc32 body))
                    (random-access-file-write! out pos
                                               (concatenate (list head body)))
                    (+ pos 8 (bytevector-length body)))))
            (cond ((null? keys) (flush))
                  ((>= bytes 1048576) (loop keys '() 0 (flush)))
                  (else (let* ((k (car keys))
                               (entry (hash-table-ref (kv-index db) k))
                               (raw (random-access-file-read
                                     old
                                     (vector-ref entry 0)
                                     (vector-ref entry 1)))
                               ;; the stored bytes as they are, not read and written again
                               (op (cons
                                    k
                                    (cons 'raw
                                          (cons (vector-ref entry 2) raw)))))
                          (loop (cdr keys)
                                (cons op batch)
                                (+ bytes (bytevector-length raw))
                                pos)))))
          (random-access-file-flush out)
          (close-random-access-file out))
        (close-random-access-file old)
        (let ((moved (guard (e (else #f)) (move-file tmp path))))
          (set-kv-raf! db (open-random-access-file path 'update))
          (load-file! db)
          (unless moved
            (when (file-exists? tmp) (delete-file tmp))
            (error "kv-compact!: cannot replace the database file" path)))))

    (define move-file (%primitive "move-file"))

    (define (kv-stats db)
      "Syntax: (kv-stats db)
Library: (scm kv)
Description: Returns an alist about db: count (keys), file-size (bytes) and
  live-size (bytes of the entries in use; the rest is freed by compaction).
Example:
  (kv-stats db) => ((count . 2) (file-size . 120) (live-size . 52))"
      (with-db "kv-stats"
        db
        (lambda ()
          (list (cons 'count (hash-table-size (kv-index db)))
                (cons 'file-size (kv-size db))
                (cons 'live-size (kv-live db))))))))
