(define-library (scm net sockets)
  (import (scheme base)
          (scm core))
  (export call-with-tcp-server
          call-with-unix-server
          socket-binary-input-port
          socket-binary-output-port
          socket-close
          socket-input-port
          socket-output-port
          socket-read-line
          socket-starttls!
          socket?
          tcp-accept
          tcp-connect
          tcp-listen
          tcp-listener?
          tls-connect
          unix-connect
          unix-listen
          with-tcp-connection
          with-unix-connection)
  (begin
    (define tcp-listen (%primitive "tcp-listen"))
    (define tcp-accept (%primitive "tcp-accept"))
    (define tcp-connect (%primitive "tcp-connect"))
    (define tls-connect (%primitive "tls-connect"))
    (define socket-starttls! (%primitive "socket-starttls!"))
    (define socket-read-line (%primitive "socket-read-line"))
    (define socket-close (%primitive "socket-close"))
    (define socket-input-port (%primitive "socket-input-port"))
    (define socket-output-port (%primitive "socket-output-port"))
    (define socket-binary-input-port (%primitive "socket-binary-input-port"))
    (define socket-binary-output-port
      (%primitive "socket-binary-output-port"))
    (define socket? (%primitive "socket?"))
    (define tcp-listener? (%primitive "tcp-listener?"))
    (define unix-connect (%primitive "unix-connect"))
    (define unix-listen (%primitive "unix-listen"))

    (define (with-tcp-connection host port proc)
      "Syntax: (with-tcp-connection host port proc)
Library: (scm net sockets)
Description: Connects to host:port, calls proc with the socket, then closes the
  socket even if proc raises an error. Returns the result of proc.
Example:
  (with-tcp-connection \"localhost\" 8080
    (lambda (sock) (display \"hi\" (socket-output-port sock))))"
      (let ((sock (tcp-connect host port)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc sock))
          (lambda () (socket-close sock)))))

    (define (call-with-tcp-server port proc)
      "Syntax: (call-with-tcp-server port proc)
Library: (scm net sockets)
Description: Creates a TCP listener on port, calls proc with it, then stops the
  listener even if proc raises an error. Returns the result of proc.
Example:
  (call-with-tcp-server 8080
    (lambda (listener) (tcp-accept listener)))"
      (let ((listener (tcp-listen port)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc listener))
          (lambda () (socket-close listener)))))

    (define (with-unix-connection path proc)
      "Syntax: (with-unix-connection path proc)
Library: (scm net sockets)
Description: Connects to the Unix domain socket at path, calls proc with the
  socket, then closes the socket even if proc raises an error. Returns the
  result of proc.
Example:
  (with-unix-connection \"/run/myapp/control.sock\"
    (lambda (sock) (display \"status\" (socket-output-port sock))))"
      (let ((sock (unix-connect path)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc sock))
          (lambda () (socket-close sock)))))

    (define (call-with-unix-server path proc)
      "Syntax: (call-with-unix-server path proc)
Library: (scm net sockets)
Description: Creates a listener on the Unix domain socket at path, calls proc
  with it, then stops the listener (removing the socket file) even if proc
  raises an error. Returns the result of proc.
Example:
  (call-with-unix-server \"/run/myapp/control.sock\"
    (lambda (listener) (tcp-accept listener)))"
      (let ((listener (unix-listen path)))
        (dynamic-wind
          (lambda () #f)
          (lambda () (proc listener))
          (lambda () (socket-close listener)))))))
