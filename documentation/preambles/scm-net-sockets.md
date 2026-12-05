## Overview

`(scm net sockets)` provides TCP and Unix domain socket networking: listen for
and accept connections, connect out, and read/write through ordinary Scheme
ports (textual or binary).
The `with-…` / `call-with-…` forms manage socket and listener lifetimes for you.

## Common uses

Connect to a server and write to it:

```scheme
(import (scm net sockets))

(with-tcp-connection "localhost" 8080
  (lambda (sock)
    (display "hi" (socket-output-port sock))))
```

Listen and accept:

```scheme
(call-with-tcp-server 8080
  (lambda (listener)
    (let ((sock (tcp-accept listener)))
      ;; talk to the client via (socket-input-port sock) / (socket-output-port sock)
      (socket-close sock))))
```

Binary ports are available via `socket-binary-input-port` /
`socket-binary-output-port` for non-text protocols.

## Unix domain sockets

`unix-connect` and `unix-listen` do the same with a Unix domain socket, a file
such as `/run/postgresql/.s.PGSQL.5432` or `/var/run/docker.sock`, for talking to
local services without a TCP port. Their sockets and listeners work like TCP
ones: `tcp-accept`, the ports and `socket-close` take both.

```scheme
(call-with-unix-server "/run/myapp/control.sock"
  (lambda (listener)
    (let ((sock (tcp-accept listener)))
      (display (socket-read-line sock))
      (socket-close sock))))

(with-unix-connection "/run/myapp/control.sock"
  (lambda (sock)
    (display "status\n" (socket-output-port sock))
    (flush-output-port (socket-output-port sock))))
```

Who may connect is decided by file permissions: those of the socket file
(`set-file-mode!` after `unix-listen`) and of its directory. A directory the
service owns is the safer choice, for example one from systemd's
`RuntimeDirectory=`. `unix-listen` replaces a socket file left by a server that
is gone (after a crash) but refuses to touch a live server's socket or any
other file, and closing the listener removes the socket file.

Windows 10 (version 1803) and later support Unix domain sockets too, with the
same procedures. Windows named pipes (`\\.\pipe\...`) are a different
mechanism and are not supported.
