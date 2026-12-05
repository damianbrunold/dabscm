# `(scm net http server)`

HTTP server — listen, accept, and serve requests

## Overview

`(scm net http server)` is an HTTP server. A handler is a procedure that takes a
request and returns a response (see `(scm net http request)` and
`(scm net http response)`). `serve-forever` is the simplest entry point; for
routing several paths, layer `(scm net http route)` on top.

## Common uses

Serve a single handler:

```scheme
(import (scm net http server) (scm net http response))

(serve-forever 8080 (lambda (req) (http-ok "hello")))

;; with an explicit thread-pool size and bind address:
(serve-forever 8080 handler 16 "127.0.0.1")
```

Serve static files from a directory:

```scheme
(serve-directory ".")
```

`server-stop`, `server-wait`, and `server-install-shutdown-hook` manage a running
server's lifecycle.

## Behind a reverse proxy, on a Unix domain socket

Give a path instead of a port and the server listens on a Unix domain socket.
Only the proxy needs to reach it, file permissions decide who may connect, and
no port number has to be chosen. Stopping the server removes the socket file.

```scheme
(serve-forever "/run/myapp/http.sock" handler)
```

With nginx: `proxy_pass http://unix:/run/myapp/http.sock;`. The socket file
belongs to the user the server runs as, so make it reachable for the proxy,
for example with a shared group and `(set-file-mode! path #o660)`, or a
`RuntimeDirectory=` both can access.

## Large bodies

Request bodies arrive with `Content-Length` or `Transfer-Encoding: chunked`.
`max-body-bytes` (default 4 MB) caps them (413 above it); a body larger than
`spool-threshold-bytes` (default 1 MB) is written to a temporary file instead
of being kept in memory. `http-request-body-file` gives its path; move the
file to keep it, as it is deleted after the response:

```scheme
;; uploads up to 2 GB, spooled to disk above 1 MB
(tcp-http-serve 8080 handler 0 "127.0.0.1" 0 (* 2 1024 1024 1024))

(define (save-upload req dest)
  (let ((f (http-request-body-file req)))
    (if f
        (move-file f dest)
        (let ((p (open-binary-output-file dest)))
          (write-bytevector (http-request-body-bytes req) p)
          (close-port p)))))
```

Responses need not be in memory either: `make-http-file-response` sends (a
part of) a file from disk, and `file-response` in `(scm net http static)`
answers byte-range requests with it, so audio and video can seek.
`make-http-stream-response` calls a procedure with a port to the client,
for server-sent events or large generated downloads:

```scheme
(make-http-stream-response 200 '(("Content-Type" . "text/event-stream"))
  (lambda (port)
    (let loop ((i 0))
      (write-bytevector (string->utf8 (string-append "data: " (number->string i) "\n\n")) port)
      (flush-output-port port)
      (thread-sleep! 1)
      (loop (+ i 1)))))   ; ends with an error once the client is gone
```

A route can also turn its connection into a WebSocket: it returns
`http-websocket-upgrade` with a procedure, the server checks the upgrade
request and switches protocols, and the procedure talks over the socket
with `(scm net websocket)` until it returns:

```scheme
(http-websocket-upgrade
  (lambda (ws)
    (let loop ((m (ws-receive ws)))
      (when m (ws-send ws m) (loop (ws-receive ws))))))
```

Streamed responses and WebSockets hold a server thread while they run, so
`max-threads` bounds how many can be open at once.


## Exports

### `serve-directory`

```
Syntax: (serve-directory [path [port]])
Library: (scm net http server)
Description: Starts an HTTP server that serves files from the given directory
  (default ".") on the given port (default 8080) and blocks indefinitely.
  Directory requests serve index.html if present, otherwise an HTML listing.
  Content-Type is inferred from the file extension. Path traversal via .. is
  rejected with 403. This procedure never returns normally.
Example:
  (serve-directory)
  (serve-directory ".")
  (serve-directory "." 8080)
```

### `serve-forever`

```
Syntax: (serve-forever port handler [max-threads [host [read-timeout-ms [max-body-bytes [graceful-stop-ms [spool-threshold-bytes [max-queued]]]]]]]])
Library: (scm net http server)
Description: Starts an HTTP server on port with the given handler and blocks
  indefinitely; port may also be the path of a Unix domain socket (a string),
  as with tcp-http-serve. handler receives each http-request and must return
  an http-response.
  Optional extra arguments forward to tcp-http-serve and configure: maximum
  concurrent worker threads (default 32),
  bind host (default "0.0.0.0"), read timeout in ms (default 30000; bounds each
  read and the whole request head, and a body must arrive within it plus its
  size at 16 KB/s),
  maximum request body size in bytes (default 4194304; oversize rejected with 413),
  graceful-stop drain period in ms (default 10000), and the body size above which
  a request body is spooled to a temporary file (default 1048576; see
  http-request-body-file), and how many further connections may wait for a
  worker (default 4 times max-threads): a connection beyond those, or one that
  waited longer than the read timeout, is answered 503 Service Unavailable; a
  negative max-queued answers 503 at once whenever every worker is busy.
  0 or omitted means default.
  Returns only if the server is stopped from another thread via server-stop.
Example:
  (serve-forever 8080 (lambda (req) (http-ok "hello")))
  (serve-forever 8080 handler 16 "127.0.0.1")
  (serve-forever "/run/myapp/http.sock" handler)
```

### `server-install-shutdown-hook`

```
Syntax: (server-install-shutdown-hook server [graceful-ms])
Library: (scm net http server)
Description: Installs an OS-level handler (JVM shutdown hook, fired on SIGINT and SIGTERM) that stops the given server with the configured graceful drain. Suitable for use under systemd, where SIGTERM should drain in-flight requests before the process exits. Returns #t.
Example:
  (define s (tcp-http-serve 8080 handler))
  (server-install-shutdown-hook s 5000)
  (server-wait s)
```

### `server-stop`

```
Syntax: (server-stop server [graceful-ms])
Library: (scm net http server)
Description: Stops a running HTTP server. Stops accepting new connections, then waits up to graceful-ms for in-flight requests to complete (default: the server's configured graceful-stop-ms). Returns #t once the listener has been closed.
Example:
  (server-stop s)
  (server-stop s 5000)
```

### `server-wait`

```
Syntax: (server-wait server)
Library: (scm net http server)
Description: Blocks the calling thread until the given HTTP server has stopped. Returns when the server's accept loop has exited, e.g. after server-stop.
Example:
  (server-wait s)
```

### `tcp-http-serve`

```
Syntax: (tcp-http-serve port handler [max-threads [host [read-timeout-ms [max-body-bytes [graceful-stop-ms [spool-threshold-bytes [max-queued]]]]]]]])
Library: (scm net http server)
Description: Starts an HTTP server on the given port, or on the Unix domain socket at port when it is a string (a path; host is ignored then, and stopping the server removes the socket file). handler is called with each incoming http-request and must return an http-response. Returns a server object. Use server-stop to shut it down. Notes: request bodies come with Content-Length or Transfer-Encoding: chunked; bodies larger than max-body-bytes are rejected with 413, and bodies larger than spool-threshold-bytes are written to a temporary file (http-request-body-file) that is deleted after the response; read-timeout-ms bounds each read and the whole request head, and a body must arrive within read-timeout-ms plus its size at 16 KB/s (slow clients cannot hold a thread);  max-threads bounds concurrency; up to max-queued further connections wait for a worker, and a connection beyond those, or one that waited longer than read-timeout-ms, is answered 503 (a negative max-queued rejects at once when all workers are busy). Responses may be file responses (sent from the file) or streamed (make-http-stream-response). 0 or omitted parameters use defaults: max-threads=32, host="0.0.0.0", read-timeout-ms=30000, max-body-bytes=4194304, graceful-stop-ms=10000, spool-threshold-bytes=1048576, max-queued=4*max-threads.
Example:
  (define s (tcp-http-serve 8080 (lambda (req) (http-ok "Hello"))))
  (define s (tcp-http-serve 8080 handler 16 "127.0.0.1"))
  (define s (tcp-http-serve "/run/myapp/http.sock" handler))
```

