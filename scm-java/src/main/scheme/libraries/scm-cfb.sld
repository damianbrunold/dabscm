;; (scm cfb) — reading Compound File Binary files (MS-CFB, also called
;; OLE2 or structured storage): the container of Outlook .msg mails and
;; of Word, Excel and PowerPoint 97–2003 files.
;;
;; A compound file is a small file system: storages (directories) and
;; streams (files) in a tree, stored in sectors chained by a file
;; allocation table; streams below the cutoff size (4096 bytes) live in
;; 64-byte mini sectors inside one stream of the root. The whole file is
;; read into memory. Both versions are read: 3 (512-byte sectors) and 4
;; (4096-byte sectors).
(define-library (scm cfb)
  (import (scheme base)
          (scheme char)
          (scheme file)
          (scm bytevector)
          (scm charset))
  (export cfb-child
          cfb-children
          cfb-entry-name
          cfb-entry-size
          cfb-entry-type
          cfb-entry?
          cfb-file?
          cfb-read-stream
          cfb-ref
          cfb-root
          cfb-walk
          cfb?
          open-cfb)
  (begin

    (define signature #u8(#xD0 #xCF #x11 #xE0 #xA1 #xB1 #x1A #xE1))

    (define end-of-chain #xFFFFFFFE)
    (define free-sector #xFFFFFFFF)
    (define no-stream #xFFFFFFFF)

    (define-record-type cfb
      (make-cfb data sector-size mini-sector-size cutoff fat minifat entries
                mini-stream)
      cfb?
      (data cfb-data)
      (sector-size cfb-sector-size)
      (mini-sector-size cfb-mini-sector-size)
      (cutoff cfb-cutoff)
      (fat cfb-fat)
      (minifat cfb-minifat)
      (entries cfb-entries)
      (mini-stream cfb-mini-stream set-cfb-mini-stream!))

    (define-record-type cfb-entry
      (make-cfb-entry id name type left right child start size)
      cfb-entry?
      (id cfb-entry-id)
      (name cfb-entry-name)
      (type cfb-entry-type)
      (left cfb-entry-left)
      (right cfb-entry-right)
      (child cfb-entry-child)
      (start cfb-entry-start)
      (size cfb-entry-size))

    (define (u16 bv i) (bytevector-u16-ref bv i 'little))
    (define (u32 bv i) (bytevector-u32-ref bv i 'little))

    (define (read-file path)
      (let* ((p (open-binary-input-file path))
             (out (open-output-bytevector)))
        (let loop ()
          (let ((chunk (read-bytevector 65536 p)))
            (unless (eof-object? chunk)
              (write-bytevector chunk out)
              (loop))))
        (close-port p)
        (get-output-bytevector out)))

    (define (has-signature? bv)
      (and (>= (bytevector-length bv) 8)
           (let loop ((i 0))
             (or (= i 8)
                 (and (= (bytevector-u8-ref bv i)
                         (bytevector-u8-ref signature i))
                      (loop (+ i 1)))))))

    (define (cfb-file? path)
      "Syntax: (cfb-file? path)
Library: (scm cfb)
Description: Returns #t if the file at path begins with the signature of
  a compound file (an Outlook .msg, a .doc, .xls or .ppt ...).
Example:
  (cfb-file? \"mail.msg\") => #t"
      (let* ((p (open-binary-input-file path))
             (head (read-bytevector 8 p)))
        (close-port p)
        (and (bytevector? head) (has-signature? head))))

    ;; --- sectors and chains -------------------------------------------

    (define (sector-offset sector-size n) (* (+ n 1) sector-size))

    ;; The list of sectors of a chain from start, following table (a
    ;; vector of next pointers). Stops at a loop.
    (define (chain table start)
      (let loop ((s start) (acc '()) (n 0))
        (cond ((or (= s end-of-chain) (= s free-sector)) (reverse acc))
              ((or (>= s (vector-length table)) (> n (vector-length table)))
               (if (> n (vector-length table))
                   (error "cfb: a sector chain loops")
                   (error "cfb: sector number out of range" s)))
              (else (loop (vector-ref table s) (cons s acc) (+ n 1))))))

    ;; The bytes of the sectors, concatenated and cut to size (#f: all).
    (define (read-sectors data sector-size sectors size)
      (let ((out (open-output-bytevector))
            (len (bytevector-length data)))
        (for-each (lambda (s)
                    (let* ((off (sector-offset sector-size s))
                           (end (min len (+ off sector-size))))
                      (when (< off len) (write-bytevector data out off end))))
                  sectors)
        (let ((bv (get-output-bytevector out)))
          (if (and size (< size (bytevector-length bv)))
              (bytevector-copy bv 0 size)
              bv))))

    ;; The sector numbers of the FAT: 109 in the header, then the DIFAT
    ;; sectors, each with its last entry pointing to the next.
    (define (fat-sector-list data sector-size)
      (let* ((nfat (u32 data #x2C))
             (difat-start (u32 data #x44))
             (header (let loop ((i 0) (acc '()))
                       (if (or (= i 109) (= (length acc) nfat))
                           (reverse acc)
                           (let ((s (u32 data (+ #x4C (* 4 i)))))
                             (loop (+ i 1)
                                   (if (= s free-sector)
                                       acc
                                       (cons s acc))))))))
        (let loop ((d difat-start)
                   (acc (reverse header))
                   (guard-n 0))
          (if (or (= d end-of-chain)
                  (= d free-sector)
                  (>= (length acc) nfat)
                  (> guard-n 100000))
              (reverse acc)
              (let* ((off (sector-offset sector-size d))
                     (per (- (quotient sector-size 4) 1))
                     (more (let inner ((i 0) (acc acc))
                             (if (= i per)
                                 acc
                                 (let ((s (u32 data (+ off (* 4 i)))))
                                   (inner
                                    (+ i 1)
                                    (if (= s free-sector)
                                        acc
                                        (cons s acc))))))))
                (loop (u32 data (+ off (* 4 per))) more (+ guard-n 1)))))))

    (define (table-from-bytes bv)
      (let* ((n (quotient (bytevector-length bv) 4))
             (v (make-vector n 0)))
        (do ((i 0 (+ i 1))) ((= i n) v) (vector-set! v i (u32 bv (* 4 i))))))

    ;; --- the directory ------------------------------------------------

    (define (parse-entry bv off id version)
      (let* ((name-len (u16 bv (+ off #x40)))
             (name-len (if (> name-len 64) 64 name-len))
             (name (bytevector->string/charset
                    bv
                    "utf-16le"
                    off
                    (+ off (max 0 (- name-len 2)))))
             (type-code (bytevector-u8-ref bv (+ off #x42)))
             (size-low (u32 bv (+ off #x78)))
             (size-high (u32 bv (+ off #x7C))))
        (make-cfb-entry id name
                        (case type-code
                          ((1) 'storage)
                          ((2) 'stream)
                          ((5) 'root)
                          (else 'unused))
                        (u32 bv (+ off #x44))
                        (u32 bv (+ off #x48))
                        (u32 bv (+ off #x4C))
                        (u32 bv (+ off #x74))
                        ;; version 3 files may leave garbage in the high
                        ;; half of the size
                        (if (= version 3)
                            size-low
                            (+ size-low (* size-high 4294967296))))))

    (define (open-cfb source)
      "Syntax: (open-cfb source)
Library: (scm cfb)
Description: Reads a compound file from source, a file name or a
  bytevector, and returns a cfb object to read its storages and streams
  with. Raises an error if source is not a compound file or its
  structure is broken.
Example:
  (define msg (open-cfb \"mail.msg\"))
  (map cfb-entry-name (cfb-children msg (cfb-root msg)))
  => (\"__nameid_version1.0\" \"__substg1.0_0037001F\" ...)"
      (let ((data (if (bytevector? source) source (read-file source))))
        (unless (and (>= (bytevector-length data) 512) (has-signature? data))
          (error "cfb: not a compound file"))
        (unless (memv (u16 data #x1E) '(9 12))
          (error "cfb: unsupported sector size"))
        (let* ((version (u16 data #x1A))
               (sector-size (expt 2 (u16 data #x1E)))
               (mini-sector-size (expt 2 (u16 data #x20)))
               (cutoff (u32 data #x38))
               (fat (table-from-bytes (read-sectors
                                       data
                                       sector-size
                                       (fat-sector-list data sector-size)
                                       #f)))
               (dir-bytes (read-sectors data sector-size
                                        (chain fat (u32 data #x30))
                                        #f))
               (entries (let* ((n (quotient (bytevector-length dir-bytes)
                                            128))
                               (v (make-vector n #f)))
                          (do ((i 0 (+ i 1))) ((= i n) v)
                            (vector-set!
                             v
                             i
                             (parse-entry dir-bytes (* 128 i) i version)))))
               (minifat-start (u32 data #x3C))
               (minifat (if (or (= minifat-start end-of-chain)
                                (= minifat-start free-sector))
                            (vector)
                            (table-from-bytes
                             (read-sectors data sector-size
                                           (chain fat minifat-start)
                                           #f)))))
          (when
              (or (= (vector-length entries) 0)
                  (not (eq? (cfb-entry-type (vector-ref entries 0)) 'root)))
            (error "cfb: the directory has no root entry"))
          (make-cfb data sector-size mini-sector-size cutoff fat minifat
                    entries #f))))

    (define (cfb-root cfb)
      "Syntax: (cfb-root cfb)
Library: (scm cfb)
Description: Returns the root storage entry of the compound file cfb.
Example:
  (cfb-entry-type (cfb-root msg)) => root"
      (vector-ref (cfb-entries cfb) 0))

    (define (entry-at cfb id)
      (and (< id (vector-length (cfb-entries cfb)))
           (vector-ref (cfb-entries cfb) id)))

    (define (cfb-children cfb entry)
      "Syntax: (cfb-children cfb entry)
Library: (scm cfb)
Description: Returns the entries in the storage entry (the root or a
  storage) as a list, in the order of the directory's tree (by name
  length, then name). A stream has no children.
Example:
  (map cfb-entry-name (cfb-children msg (cfb-root msg)))"
      (if (eq? (cfb-entry-type entry) 'stream)
          '()
          ;; in-order walk of the red-black tree of siblings
          (let walk ((id (cfb-entry-child entry))
                     (acc '())
                     (depth 0))
            (if (or (= id no-stream) (> depth 10000))
                acc
                (let ((e (entry-at cfb id)))
                  (if (not e)
                      acc
                      (walk (cfb-entry-left e)
                            (cons e
                                  (walk (cfb-entry-right e) acc (+ depth 1)))
                            (+ depth 1))))))))

    (define (cfb-child cfb storage name)
      "Syntax: (cfb-child cfb storage name)
Library: (scm cfb)
Description: Returns the entry named name (case ignored, as in compound
  files) in the storage entry storage, or #f.
Example:
  (cfb-child msg (cfb-root msg) \"__properties_version1.0\")"
      (let loop ((l (cfb-children cfb storage)))
        (cond ((null? l) #f)
              ((string-ci=? (cfb-entry-name (car l)) name) (car l))
              (else (loop (cdr l))))))

    (define (split-path path)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length path))
               (reverse (if (> i start)
                            (cons (substring path start i) acc)
                            acc)))
              ((char=? (string-ref path i) #\/)
               (loop (+ i 1)
                     (+ i 1)
                     (if (> i start)
                         (cons (substring path start i) acc)
                         acc)))
              (else (loop (+ i 1) start acc)))))

    (define (cfb-ref cfb path . from)
      "Syntax: (cfb-ref cfb path [storage])
Library: (scm cfb)
Description: Returns the entry at path, names separated by /, below
  storage (default: the root), or #f if there is none.
Example:
  (cfb-ref msg \"__recip_version1.0_#00000000/__substg1.0_3001001F\")"
      (let loop ((names (split-path path))
                 (e (if (pair? from) (car from) (cfb-root cfb))))
        (cond ((not e) #f)
              ((null? names) e)
              (else (loop (cdr names) (cfb-child cfb e (car names)))))))

    (define (mini-stream cfb)
      (or (cfb-mini-stream cfb)
          (let* ((root (cfb-root cfb))
                 (bv (read-sectors (cfb-data cfb)
                                   (cfb-sector-size cfb)
                                   (chain (cfb-fat cfb)
                                          (cfb-entry-start root))
                                   (cfb-entry-size root))))
            (set-cfb-mini-stream! cfb bv)
            bv)))

    (define (cfb-read-stream cfb entry)
      "Syntax: (cfb-read-stream cfb entry)
Library: (scm cfb)
Description: Returns the contents of the stream entry as a bytevector.
  Small streams are read from the mini stream, larger ones from their
  sectors.
Example:
  (cfb-read-stream msg (cfb-ref msg \"__substg1.0_0037001F\"))"
      (unless (eq? (cfb-entry-type entry) 'stream)
        (error "cfb-read-stream: not a stream" (cfb-entry-name entry)))
      (let ((size (cfb-entry-size entry)))
        (cond ((= size 0) (bytevector))
              ((< size (cfb-cutoff cfb))
               (let* ((ms (mini-stream cfb))
                      (mss (cfb-mini-sector-size cfb))
                      (out (open-output-bytevector)))
                 (for-each (lambda (s)
                             (let* ((off (* s mss))
                                    (end
                                     (min (bytevector-length ms)
                                          (+ off mss))))
                               (when (< off end)
                                 (write-bytevector ms out off end))))
                           (chain (cfb-minifat cfb) (cfb-entry-start entry)))
                 (let ((bv (get-output-bytevector out)))
                   (if (< size (bytevector-length bv))
                       (bytevector-copy bv 0 size)
                       bv))))
              (else (read-sectors (cfb-data cfb)
                                  (cfb-sector-size cfb)
                                  (chain (cfb-fat cfb)
                                         (cfb-entry-start entry))
                                  size)))))

    (define (cfb-walk proc cfb)
      "Syntax: (cfb-walk proc cfb)
Library: (scm cfb)
Description: Calls (proc path entry) for every storage and stream of the
  compound file, depth first, with path the names from the root joined
  by /.
Example:
  (cfb-walk (lambda (path e) (display path) (newline)) msg)"
      (let walk ((e (cfb-root cfb))
                 (prefix ""))
        (for-each (lambda (c)
                    (let
                        ((path (if (string=? prefix "")
                                   (cfb-entry-name c)
                                   (string-append prefix "/"
                                                  (cfb-entry-name c)))))
                      (proc path c)
                      (walk c path)))
                  (cfb-children cfb e))))))
