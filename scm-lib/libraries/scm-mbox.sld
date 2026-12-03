;; (scm mbox) — reading mbox mail folders (Thunderbird, mutt, Google
;; Takeout, mboxo and mboxrd).
;;
;; A message starts at a "From " line at the beginning of the file or after
;; an empty line. The file is read in blocks, so folders of any size can be
;; walked; only one message is in memory at a time. Lines that were quoted
;; when the folder was written (">From ", ">>From " ...) lose one >.
(define-library (scm mbox)
  (import (scheme base)
          (scheme file))
  (export mbox-file?
          mbox-fold
          mbox-for-each)
  (begin

    (define from-bytes (bytevector 70 114 111 109 32)) ; "From "

    (define (starts-with-from? bv start end)
      (and (>= (- end start) 5)
           (let loop ((k 0))
             (or (= k 5)
                 (and (= (bytevector-u8-ref bv (+ start k))
                         (bytevector-u8-ref from-bytes k))
                      (loop (+ k 1)))))))

    ;; ">From ", ">>From " ...: number of > before "From ", or #f
    (define (quoted-from? bv start end)
      (let loop ((i start))
        (cond ((>= i end) #f)
              ((= (bytevector-u8-ref bv i) 62) (loop (+ i 1)))
              ((and (> i start) (starts-with-from? bv i end)) #t)
              (else #f))))

    (define (empty-line? bv start end)
      (or (= start end)
          (and (= (- end start) 1) (= (bytevector-u8-ref bv start) 13))))

    ;; Calls (line bv start end) for each line of port (end excludes the
    ;; LF), then returns.
    (define (for-each-line port line)
      (let ((block 65536))
        (let loop ((carry (bytevector)))
          (let ((chunk (read-bytevector block port)))
            (if (eof-object? chunk)
                (when (> (bytevector-length carry) 0)
                  (line carry 0 (bytevector-length carry)))
                (let* ((buf (if (= (bytevector-length carry) 0)
                                chunk
                                (bytevector-append carry chunk)))
                       (n (bytevector-length buf)))
                  (let scan ((j 0) (start 0))
                    (cond ((= j n) (loop (bytevector-copy buf start n)))
                          ((= (bytevector-u8-ref buf j) 10)
                           (line buf start j)
                           (scan (+ j 1) (+ j 1)))
                          (else (scan (+ j 1) start))))))))))

    (define (mbox-fold proc seed source)
      "Syntax: (mbox-fold proc seed source)
Library: (scm mbox)
Description: Reads the messages of the mbox folder source (a file name or
  a binary input port) in order and folds proc over them: (proc message
  acc) is called with each message as a bytevector (without its \"From \"
  separator line, the >From quoting removed, line ends as in the file)
  and the value of the previous call, seed for the first. Empty messages
  are skipped. Returns the
  last value. The file is read in blocks, one message at a time.
Example:
  (mbox-fold (lambda (msg n) (+ n 1)) 0 \"Inbox.mbox\") => 1342"
      (define (run port)
        (let ((out (open-output-bytevector))
              (in-message? #f)
              (prev-empty? #t) ; the start of the file counts
              (pending-empty #f) ; an empty line not yet written
              (acc seed))
          (define (finish!)
            ;; a separator with nothing after it is no message
            (let ((msg (get-output-bytevector out)))
              (when (and in-message? (> (bytevector-length msg) 0))
                (set! acc (proc msg acc))))
            (set! out (open-output-bytevector)))
          (define (write-line bv start end)
            (write-bytevector bv out start end)
            (write-u8 10 out))
          (for-each-line port
                         (lambda (bv start end)
                           (cond ((and prev-empty?
                                       (starts-with-from? bv start end))
                                  ;; the empty line before a separator belongs to neither
                                  (finish!)
                                  (set! in-message? #t)
                                  (set! pending-empty #f)
                                  (set! prev-empty? #f))
                                 (else (when pending-empty
                                         (write-line
                                          pending-empty
                                          0
                                          (bytevector-length pending-empty))
                                         (set! pending-empty #f))
                                       (cond
                                        ((empty-line? bv start end)
                                         ;; held back: it may precede the next separator
                                         (set! pending-empty
                                               (bytevector-copy bv start end))
                                         (set! prev-empty? #t))
                                        (else
                                         (set! prev-empty? #f)
                                         (when in-message?
                                           (if
                                            (quoted-from? bv start end)
                                            (write-line bv (+ start 1) end)
                                            (write-line bv start end)))))))))
          (when (and pending-empty in-message?)
            (write-line pending-empty 0 (bytevector-length pending-empty)))
          (finish!)
          acc))
      (if (string? source)
          (let* ((port (open-binary-input-file source))
                 (result (run port)))
            (close-port port)
            result)
          (run source)))

    (define (mbox-for-each proc source)
      "Syntax: (mbox-for-each proc source)
Library: (scm mbox)
Description: Calls proc on each message of the mbox folder source (a
  file name or a binary input port), in order, as a bytevector (see
  mbox-fold), and returns the number of messages. Parse a message with
  parse-mime-message from (scm mime).
Example:
  (mbox-for-each
   (lambda (msg)
     (display (mime-part-header (parse-mime-message msg) \"subject\"))
     (newline))
   \"Inbox.mbox\")"
      (mbox-fold (lambda (msg n)
                   (proc msg)
                   (+ n 1))
                 0
                 source))

    (define (mbox-file? path)
      "Syntax: (mbox-file? path)
Library: (scm mbox)
Description: Returns #t if the file path begins like an mbox folder: with
  a \"From \" line followed by a line that looks like a header field.
Example:
  (mbox-file? \"Inbox\") => #t"
      (let* ((port (open-binary-input-file path))
             (head (read-bytevector 4096 port)))
        (close-port port)
        (and (bytevector? head)
             (starts-with-from? head 0 (bytevector-length head))
             (let* ((n (bytevector-length head))
                    (lf (let loop ((i 0))
                          (cond ((= i n) #f)
                                ((= (bytevector-u8-ref head i) 10) i)
                                (else (loop (+ i 1)))))))
               (and lf
                    ;; the next line: "Name:" with a header-like name
                    (let loop ((i (+ lf 1)))
                      (cond ((= i n) #f)
                            ((= (bytevector-u8-ref head i) 58) (> i (+ lf 1)))
                            ((let ((b (bytevector-u8-ref head i)))
                               (or (and (>= b 65) (<= b 90))
                                   (and (>= b 97) (<= b 122))
                                   (and (>= b 48) (<= b 57))
                                   (= b 45)
                                   (= b 95)))
                             (loop (+ i 1)))
                            (else #f))))))))))
