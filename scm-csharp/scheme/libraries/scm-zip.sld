(define-library (scm zip)
  (import (scheme base)
          (scheme file)
          (srfi 1)
          (srfi 132)
          (scm bytevector)
          (scm charset)
          (scm compression))
  (export call-with-input-zip
          call-with-output-zip
          call-with-output-zip-bytevector
          call-with-output-zip-entry
          close-input-zip
          close-output-zip
          get-output-zip-bytevector
          open-input-zip-file
          open-output-zip-bytevector
          open-output-zip-file
          zip-add-binary-entry
          zip-add-file-entry
          zip-add-stored-entry
          zip-add-text-entry
          zip-entry-names
          zip-entry-size
          zip-extract-entry
          zip-files-equal?
          zip-read-entry-bytevector)
  (begin
    (define open-output-zip-file (%primitive "open-output-zip-file"))
    (define open-output-zip-bytevector
      (%primitive "open-output-zip-bytevector"))
    (define close-output-zip (%primitive "close-output-zip"))
    (define get-output-zip-bytevector
      (%primitive "get-output-zip-bytevector"))
    (define zip-add-binary-entry (%primitive "zip-add-binary-entry"))
    (define zip-add-stored-entry (%primitive "zip-add-stored-entry"))
    (define zip-add-text-entry (%primitive "zip-add-text-entry"))
    (define zip-add-file-entry (%primitive "zip-add-file-entry"))
    (define %open-input-zip-file (%primitive "open-input-zip-file"))
    (define %zip-entry-names (%primitive "zip-entry-names"))
    (define %zip-read-entry-bytevector
      (%primitive "zip-read-entry-bytevector"))
    (define %zip-entry-size (%primitive "zip-entry-size"))
    (define %zip-extract-entry (%primitive "zip-extract-entry"))
    (define %close-input-zip (%primitive "close-input-zip"))

    ;; --- reading zips the native reader refuses ----------------------
    ;;
    ;; The JVM's reader takes file names as UTF-8 and refuses an archive
    ;; whose names are not, as Windows writes them (in the DOS code page,
    ;; e.g. umlauts). Such an archive is read here instead: the central
    ;; directory gives the entries, names in UTF-8 when the archive says
    ;; so (flag bit 11, or Info-ZIP's Unicode path field), else in code
    ;; page 437 as the ZIP specification has it; entries are stored or
    ;; deflated. The whole archive is read into memory.

    (define-record-type scheme-zip
      (make-scheme-zip data entries)
      scheme-zip?
      (data scheme-zip-data)
      (entries scheme-zip-entries)) ; alist name -> #(method csize usize offset flags)

    (define (le16 bv i) (bytevector-u16-ref bv i 'little))
    (define (le32 bv i) (bytevector-u32-ref bv i 'little))

    (define (read-whole-file path)
      (let ((p (open-binary-input-file path))
            (out (open-output-bytevector)))
        (let loop ()
          (let ((chunk (read-bytevector 1048576 p)))
            (unless (eof-object? chunk)
              (write-bytevector chunk out)
              (loop))))
        (close-port p)
        (get-output-bytevector out)))

    ;; the end of central directory record: its offset, or #f
    (define (find-eocd bv)
      (let ((n (bytevector-length bv)))
        (let loop ((i (- n 22)))
          (cond ((or (< i 0) (< i (- n 65557))) #f)
                ((= (le32 bv i) #x06054b50) i)
                (else (loop (- i 1)))))))

    ;; Info-ZIP Unicode path (0x7075) and Zip64 (0x0001) in an extra field
    (define (extra-field bv start len id)
      (let loop ((i start))
        (cond ((> (+ i 4) (+ start len)) #f)
              ((= (le16 bv i) id)
               (bytevector-copy bv
                                (+ i 4)
                                (min (+ start len)
                                     (+ i 4 (le16 bv (+ i 2))))))
              (else (loop (+ i 4 (le16 bv (+ i 2))))))))

    (define (entry-name bv start nlen flags extra-start extra-len)
      (let ((raw (bytevector-copy bv start (+ start nlen)))
            (unicode (extra-field bv extra-start extra-len #x7075)))
        (cond ((not (= 0 (remainder (quotient flags 2048) 2)))
               (bytevector->string/charset raw "utf-8"))
              ((and unicode (> (bytevector-length unicode) 5))
               (bytevector->string/charset unicode "utf-8" 5
                                           (bytevector-length unicode)))
              ((let loop ((i 0))
                 (or (= i nlen)
                     (and (< (bytevector-u8-ref raw i) 128) (loop (+ i 1)))))
               (bytevector->string/charset raw "us-ascii"))
              (else (bytevector->string/charset raw "cp437")))))

    (define (scheme-zip-open data)
      (let ((eocd (find-eocd data)))
        (and eocd
             (let ((count (le16 data (+ eocd 10)))
                   (cd (le32 data (+ eocd 16))))
               (let loop ((i 0) (off cd) (acc '()))
                 (if (or (= i count)
                         (> (+ off 46) (bytevector-length data))
                         (not (= (le32 data off) #x02014b50)))
                     (make-scheme-zip data (reverse acc))
                     (let* ((flags (le16 data (+ off 8)))
                            (method (le16 data (+ off 10)))
                            (csize (le32 data (+ off 20)))
                            (usize (le32 data (+ off 24)))
                            (nlen (le16 data (+ off 28)))
                            (elen (le16 data (+ off 30)))
                            (clen (le16 data (+ off 32)))
                            (local (le32 data (+ off 42)))
                            (zip64 (extra-field data
                                                (+ off 46 nlen)
                                                elen
                                                #x0001))
                            ;; Zip64: the fields that are 0xFFFFFFFF follow in order
                            (sizes (let take
                                       ((fields (list usize csize local))
                                        (k 0)
                                        (out '()))
                                     (cond
                                      ((null? fields) (reverse out))
                                      ((and
                                        zip64
                                        (= (car fields) #xFFFFFFFF)
                                        (<= (+ k 8)
                                            (bytevector-length zip64)))
                                       (take
                                        (cdr fields)
                                        (+ k 8)
                                        (cons
                                         (+
                                          (le32 zip64 k)
                                          (* 4294967296 (le32 zip64 (+ k 4))))
                                         out)))
                                      (else
                                       (take (cdr fields)
                                             k
                                             (cons (car fields) out))))))
                            (name (entry-name data
                                              (+ off 46)
                                              nlen
                                              flags
                                              (+ off 46 nlen)
                                              elen)))
                       (loop (+ i 1)
                             (+ off 46 nlen elen clen)
                             (cons (cons
                                    name
                                    (vector method
                                            (cadr sizes)
                                            (car sizes)
                                            (caddr sizes)
                                            flags))
                                   acc)))))))))

    (define (scheme-zip-entry z name)
      (let ((e (assoc name (scheme-zip-entries z))))
        (unless e (error "zip: no such entry" name))
        (cdr e)))

    (define (scheme-zip-read z name)
      (let* ((e (scheme-zip-entry z name))
             (data (scheme-zip-data z))
             (method (vector-ref e 0))
             (local (vector-ref e 3))
             (start (+ local 30
                       (le16 data (+ local 26))
                       (le16 data (+ local 28))))
             (raw (bytevector-copy data start (+ start (vector-ref e 1)))))
        (unless (= 0 (remainder (vector-ref e 4) 2))
          (error "zip: the entry is encrypted" name))
        (case method
          ((0) raw)
          ((8) (deflate-decompress raw))
          (else (error "zip: unsupported compression method" method name)))))

    ;; --- the reading procedures, for both kinds of reader -------------

    (define (open-input-zip-file filename)
      "Syntax: (open-input-zip-file filename)
Library: (scm zip)
Description: Opens an existing ZIP archive at filename for reading and
  returns a ZIP reader object. An archive the native reader refuses,
  such as one from Windows with file names in the DOS code page, is read
  by a reader in Scheme instead (names decoded as UTF-8 where the
  archive says so, else as code page 437; stored and deflated entries).
Example:
  (define z (open-input-zip-file \"archive.zip\"))
  (zip-entry-names z)
  (close-input-zip z)"
      (define (fallback)
        (guard (e2 (else #f))
          (let ((z (scheme-zip-open (read-whole-file filename))))
            (and z (pair? (scheme-zip-entries z)) z))))
      (define (garbled? names)
        (let loop ((l names))
          (and (pair? l)
               (or (let scan ((i 0))
                     (and (< i (string-length (car l)))
                          (or (char=? (string-ref (car l) i)
                                      (integer->char #xFFFD))
                              (scan (+ i 1)))))
                   (loop (cdr l))))))
      (let
          ((z (guard (e (else (or (fallback) (raise e))))
                (%open-input-zip-file filename))))
        ;; a native reader that took the names for UTF-8 anyway
        (if (and (not (scheme-zip? z)) (garbled? (%zip-entry-names z)))
            (let ((f (fallback)))
              (if f
                  (begin
                    (%close-input-zip z)
                    f)
                  z))
            z)))

    (define (zip-entry-names zip)
      "Syntax: (zip-entry-names zip)
Library: (scm zip)
Description: Returns a list of entry name strings in the ZIP archive zip.
Example:
  (zip-entry-names z) => (\"file1.txt\" \"dir/file2.txt\")"
      (if (scheme-zip? zip)
          (map car (scheme-zip-entries zip))
          (%zip-entry-names zip)))

    (define (zip-read-entry-bytevector zip name)
      "Syntax: (zip-read-entry-bytevector zip name)
Library: (scm zip)
Description: Reads the contents of the entry named name from the ZIP
  archive zip and returns it as a bytevector.
Example:
  (zip-read-entry-bytevector z \"hello.txt\") => #u8(72 101 108 108 111)"
      (if (scheme-zip? zip)
          (scheme-zip-read zip name)
          (%zip-read-entry-bytevector zip name)))

    (define (zip-entry-size zip name)
      "Syntax: (zip-entry-size zip name)
Library: (scm zip)
Description: Returns the uncompressed size in bytes the archive declares
  for the entry named name, or #f if it declares none. Check it before
  reading an entry of an archive you did not make (a small archive can
  unpack to gigabytes); zip-extract-entry also enforces a limit.
Example:
  (zip-entry-size z \"hello.txt\") => 5"
      (if (scheme-zip? zip)
          (vector-ref (scheme-zip-entry zip name) 2)
          (%zip-entry-size zip name)))

    (define (zip-extract-entry zip name path . max-bytes)
      "Syntax: (zip-extract-entry zip name path [max-bytes])
Library: (scm zip)
Description: Writes the contents of the entry named name to the file at
  path, in pieces, so the entry may be larger than memory, and returns
  the number of bytes written. With max-bytes, an entry that unpacks to
  more raises an error (whatever size the archive declares) and the
  partial file is deleted.
Example:
  (zip-extract-entry z \"video.mp4\" \"/tmp/video.mp4\" (* 1024 1024 1024)) => 52428800"
      (if (scheme-zip? zip)
          (let ((bv (scheme-zip-read zip name)))
            (when
                (and (pair? max-bytes)
                     (> (bytevector-length bv) (car max-bytes)))
              (error "zip: entry larger than allowed" name))
            (let ((p (open-binary-output-file path)))
              (write-bytevector bv p)
              (close-port p))
            (bytevector-length bv))
          (apply %zip-extract-entry zip name path max-bytes)))

    (define (close-input-zip zip)
      "Syntax: (close-input-zip zip)
Library: (scm zip)
Description: Closes the given ZIP input archive, releasing all underlying
  resources.
Example:
  (let ((z (open-input-zip-file \"archive.zip\")))
    (close-input-zip z))"
      (if (scheme-zip? zip) #t (%close-input-zip zip)))

    (define (call-with-input-zip filename proc)
      "Syntax: (call-with-input-zip filename proc)
Library: (scm zip)
Description: Opens an existing ZIP archive at filename, calls proc with the zip
  handle, and ensures the archive is closed when proc returns or raises an
  error. Returns the result of proc.
Example:
  (call-with-input-zip \"archive.zip\" (lambda (z) (zip-entry-names z))) => (\"file.txt\")"
      (let ((z (open-input-zip-file filename)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc z))
          (lambda () (close-input-zip z)))))

    (define (zip-files-equal? file1 file2)
      "Syntax: (zip-files-equal? file1 file2)
Library: (scm zip)
Description: Returns #t if the two ZIP files have the same entry names and identical
  entry contents (compared as bytevectors), #f otherwise. Metadata differences such
  as version-made-by or external attributes are ignored.
Example:
  (zip-files-equal? \"a.xlsx\" \"b.xlsx\") => #t"
      (call-with-input-zip file1
        (lambda (z1)
          (call-with-input-zip file2
            (lambda (z2)
              (let ((names1 (list-sort string<? (zip-entry-names z1)))
                    (names2 (list-sort string<? (zip-entry-names z2))))
                (and (equal? names1 names2)
                     (every (lambda (name)
                              (equal? (zip-read-entry-bytevector z1 name)
                                      (zip-read-entry-bytevector z2 name)))
                            names1))))))))

    (define (call-with-output-zip filename proc)
      "Syntax: (call-with-output-zip filename proc)
Library: (scm zip)
Description: Opens a new ZIP archive at filename, calls proc with the zip
  handle, and ensures the archive is closed when proc returns or raises an
  error. Returns the result of proc.
Example:
  (call-with-output-zip \"out.zip\" (lambda (z) ...)) => unspecified"
      (let ((z (open-output-zip-file filename)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc z))
          (lambda () (close-output-zip z)))))

    (define (call-with-output-zip-bytevector proc)
      "Syntax: (call-with-output-zip-bytevector proc)
Library: (scm zip)
Description: Creates a new in-memory ZIP archive, calls proc with the zip
  handle, closes the archive, and returns the accumulated bytes as a bytevector.
  The archive is closed even if proc raises an error.
Example:
  (call-with-output-zip-bytevector
    (lambda (z) (call-with-output-zip-entry z \"hello.txt\"
                  (lambda (p) (display \"hi\" p))))) => #u8(...)"
      (let ((z (open-output-zip-bytevector))
            (closed #f))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (proc z)
            (close-output-zip z)
            (set! closed #t)
            (get-output-zip-bytevector z))
          (lambda () (unless closed (close-output-zip z))))))

    (define (call-with-output-zip-entry zip entry-name proc . rest)
      "Syntax: (call-with-output-zip-entry zip entry-name proc [time])
Library: (scm zip)
Description: Adds a new text entry named entry-name to the ZIP archive zip,
  calls proc with the output port for that entry, and ensures the port is
  flushed when proc returns or raises an error. The optional time argument
  is a Unix timestamp (integer seconds); if omitted the current time is used.
  Returns the result of proc.
Example:
  (call-with-output-zip-entry z \"readme.txt\"
    (lambda (p) (display \"hello\" p))) => unspecified"
      (let ((p (apply zip-add-text-entry zip entry-name rest)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc p))
          (lambda () (flush-output-port p)))))))
