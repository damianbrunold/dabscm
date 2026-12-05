(define-library (scm net http client)
  (import (scheme base)
          (scheme char)
          (scm core)
          (scm net sockets)
          (scm net http request)
          (scm net http response))
  (export http-delete
          http-get
          http-get-bytevector
          http-get-json
          http-post
          http-post-json
          http-put
          http-send
          http-send-unix)
  (cond-expand
    (dabscm-native
     ;; natively: in Scheme over the sockets
     (import (only (scm native http)
                   http-get
                   http-get-bytevector
                   http-post
                   http-send)))
    (else
     (begin
       (define http-get (%primitive "http-get"))
       (define http-get-bytevector (%primitive "http-get-bytevector"))
       (define http-post (%primitive "http-post"))
       (define http-send (%primitive "http-send")))))
  (begin

    (define (http-put url body)
      "Syntax: (http-put url body)
Library: (scm net http client)
Description: Performs an HTTP PUT request with the given body and returns an http-response.
Example:
  (http-put \"http://example.com/item/1\" \"updated\")"
      (http-send (make-http-request "PUT" url '() body)))

    (define (http-delete url)
      "Syntax: (http-delete url)
Library: (scm net http client)
Description: Performs an HTTP DELETE request and returns an http-response.
Example:
  (http-delete \"http://example.com/item/1\")"
      (http-send (make-http-request "DELETE" url '() #f)))

    (define (http-get-json url)
      "Syntax: (http-get-json url)
Library: (scm net http client)
Description: Performs an HTTP GET request with Accept: application/json header.
  Returns an http-response.
Example:
  (http-get-json \"http://example.com/api/items\")"
      (http-get url '(("Accept" . "application/json"))))

    (define (http-post-json url body)
      "Syntax: (http-post-json url body)
Library: (scm net http client)
Description: Performs an HTTP POST with Content-Type: application/json. body should
  be a JSON string. Returns an http-response.
Example:
  (http-post-json \"http://example.com/api\" \"{\\\"x\\\":1}\")"
      (http-post url body
                 '(("Content-Type" . "application/json")
                   ("Accept" . "application/json"))))

    ;; --- HTTP over a Unix domain socket ---------------------------------

    (define (http-send-unix socket-path request)
      "Syntax: (http-send-unix socket-path request)
Library: (scm net http client)
Description: Sends the http-request request to the server listening on the
  Unix domain socket at socket-path (HTTP/1.1, one request per connection)
  and returns an http-response, its body a string or a bytevector as with
  http-send. The URL of the request gives the path and the query: either
  only those (\"/v1.43/containers/json\") or a whole http:// URL, whose host
  is sent as the Host header (else localhost). This is how to reach the
  Docker Engine API (/var/run/docker.sock) or an HTTP server started with
  tcp-http-serve on a socket path. Redirects are not followed.
Example:
  (http-send-unix \"/var/run/docker.sock\"
                  (make-http-request \"GET\" \"/v1.43/containers/json\" '() #f))"
      (let-values (((host target) (unix-url-parts (http-request-url request))))
        (with-unix-connection socket-path
          (lambda (sock)
            (let ((out (socket-binary-output-port sock))
                  (in (socket-binary-input-port sock))
                  (method (http-request-method request))
                  (body (or (http-request-body-bytes request)
                            (let ((b (http-request-body request)))
                              (and b (string->utf8 b))))))
              (write-bytevector
               (string->utf8
                (unix-request-head method target host
                                   (http-request-headers request) body))
               out)
              (when body (write-bytevector body out))
              (flush-output-port out)
              (unix-read-response in method))))))

    ;; (values host target) of a request URL: http://host[:port]/path?query
    ;; or /path?query
    (define (unix-url-parts url)
      (let ((n (string-length url)))
        (define (after-scheme)
          (let loop ((i 0))
            (cond ((>= (+ i 2) n) #f)
                  ((and (char=? (string-ref url i) #\:)
                        (char=? (string-ref url (+ i 1)) #\/)
                        (char=? (string-ref url (+ i 2)) #\/))
                   (+ i 3))
                  ((memv (string-ref url i) '(#\/ #\?)) #f)
                  (else (loop (+ i 1))))))
        (let ((start (after-scheme)))
          (if (not start)
              (values "localhost" (if (string=? url "") "/" url))
              (let loop ((i start))
                (cond ((= i n) (values (substring url start n) "/"))
                      ((memv (string-ref url i) '(#\/ #\?))
                       (values (substring url start i)
                               (let ((t (substring url i n)))
                                 (if (char=? (string-ref t 0) #\?)
                                     (string-append "/" t)
                                     t))))
                      (else (loop (+ i 1)))))))))

    (define (unix-request-head method target host headers body)
      (define (has? name)
        (let loop ((hs headers))
          (and (pair? hs)
               (or (string-ci=? (car (car hs)) name) (loop (cdr hs))))))
      (let ((p (open-output-string)))
        (define (line . parts)
          (for-each (lambda (x) (write-string x p)) parts)
          (write-string "\r\n" p))
        (line method " " target " HTTP/1.1")
        (unless (has? "Host") (line "Host: " host))
        (for-each (lambda (h) (line (car h) ": " (cdr h))) headers)
        (when (and body (not (has? "Content-Length")))
          (line "Content-Length: " (number->string (bytevector-length body))))
        (unless (has? "Connection") (line "Connection: close"))
        (line)
        (get-output-string p)))

    ;; A line up to CRLF (or LF), as a Latin-1 string; #f at the end
    (define (unix-read-line in)
      (let ((p (open-output-string)))
        (let loop ((any #f))
          (let ((b (read-u8 in)))
            (cond ((eof-object? b) (and any (get-output-string p)))
                  ((= b 10)
                   (let ((s (get-output-string p)))
                     (if (and (> (string-length s) 0)
                              (char=? (string-ref s (- (string-length s) 1))
                                      #\return))
                         (substring s 0 (- (string-length s) 1))
                         s)))
                  (else (write-char (integer->char b) p) (loop #t)))))))

    (define (unix-read-response in method)
      (let ((status-line (unix-read-line in)))
        (unless (and status-line (>= (string-length status-line) 12)
                     (string=? (substring status-line 0 5) "HTTP/"))
          (error "http-send-unix: no HTTP response" status-line))
        (let* ((status (string->number (substring status-line 9 12)))
               (headers
                (let loop ((acc '()))
                  (let ((l (unix-read-line in)))
                    (if (or (not l) (string=? l ""))
                        (reverse acc)
                        (let ((colon (unix-index l #\:)))
                          (loop (if colon
                                    (cons (cons (substring l 0 colon)
                                                (unix-trim (substring l (+ colon 1)
                                                                      (string-length l))))
                                          acc)
                                    acc)))))))
               (header (lambda (name)
                         (let ((h (assoc name headers string-ci=?)))
                           (and h (cdr h)))))
               (bytes
                (cond ((or (string-ci=? method "HEAD")
                           (< status 200) (= status 204) (= status 304))
                       (bytevector))
                      ((let ((te (header "Transfer-Encoding")))
                         (and te (string-ci=? (unix-trim te) "chunked")))
                       (unix-read-chunked in))
                      ((header "Content-Length")
                       => (lambda (v) (unix-read-n in (string->number (unix-trim v)))))
                      (else (unix-read-n in #f))))
               (type (header "Content-Type")))
          (make-http-response status headers
                              (if (unix-text-type? type)
                                  (unix-decode bytes (unix-charset type))
                                  bytes)))))

    ;; n bytes, or all up to the end if n is #f
    (define (unix-read-n in n)
      (let ((out (open-output-bytevector)))
        (let loop ((left n))
          (unless (and left (<= left 0))
            (let ((b (read-bytevector (if left (min left 65536) 65536) in)))
              (unless (eof-object? b)
                (write-bytevector b out)
                (loop (and left (- left (bytevector-length b))))))))
        (let ((r (get-output-bytevector out)))
          (when (and n (< (bytevector-length r) n))
            (error "http-send-unix: the response body ended early"))
          r)))

    (define (unix-read-chunked in)
      (let ((out (open-output-bytevector)))
        (let loop ()
          (let* ((l (or (unix-read-line in)
                        (error "http-send-unix: the response body ended early")))
                 (semi (unix-index l #\;))
                 (size (string->number (unix-trim (if semi (substring l 0 semi) l)) 16)))
            (unless size (error "http-send-unix: bad chunk size" l))
            (if (= size 0)
                ;; trailers up to the empty line
                (let skip () (let ((t (unix-read-line in))) (when (and t (not (string=? t ""))) (skip))))
                (begin
                  (write-bytevector (unix-read-n in size) out)
                  (unix-read-line in)
                  (loop)))))
        (get-output-bytevector out)))

    (define (unix-index s c)
      (let loop ((i 0))
        (cond ((= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (unix-trim s)
      (let loop ((a 0) (b (string-length s)))
        (cond ((and (< a b) (char-whitespace? (string-ref s a))) (loop (+ a 1) b))
              ((and (< a b) (char-whitespace? (string-ref s (- b 1)))) (loop a (- b 1)))
              (else (substring s a b)))))

    ;; the charset parameter of a Content-Type, downcased, or #f
    (define (unix-charset type)
      (and type
           (let loop ((parts (unix-split (string-downcase type) #\;)))
             (cond ((null? parts) #f)
                   ((let ((p (unix-trim (car parts))))
                      (and (> (string-length p) 8)
                           (string=? (substring p 0 8) "charset=")
                           (let ((v (substring p 8 (string-length p))))
                             (if (and (> (string-length v) 1)
                                      (char=? (string-ref v 0) #\"))
                                 (substring v 1 (- (string-length v) 1))
                                 v)))))
                   (else (loop (cdr parts)))))))

    (define (unix-split s c)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((char=? (string-ref s i) c)
               (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
              (else (loop (+ i 1) start acc)))))

    ;; Text as http-send decides it: no type, text/*, the JSON, XML,
    ;; JavaScript and form types, or any type naming a charset but binary
    (define (unix-text-type? type)
      (or (not type)
          (let* ((t (unix-trim (car (unix-split (string-downcase type) #\;))))
                 (n (string-length t))
                 (cs (unix-charset type)))
            (define (ends? suffix)
              (let ((k (string-length suffix)))
                (and (>= n k) (string=? (substring t (- n k) n) suffix))))
            (or (string=? t "")
                (and (>= n 5) (string=? (substring t 0 5) "text/"))
                (and cs (not (string=? cs "binary")))
                (ends? "+json")
                (ends? "+xml")
                (member t '("application/json" "application/xml"
                            "application/javascript" "application/ecmascript"
                            "application/x-www-form-urlencoded"
                            "application/x-ndjson"))
                #f))))

    (define (unix-decode bytes charset)
      (if (and charset
               (member charset '("iso-8859-1" "latin1" "latin-1" "us-ascii" "ascii")))
          (let ((p (open-output-string)))
            (let loop ((i 0))
              (when (< i (bytevector-length bytes))
                (write-char (integer->char (bytevector-u8-ref bytes i)) p)
                (loop (+ i 1))))
            (get-output-string p))
          (utf8->string bytes)))))
