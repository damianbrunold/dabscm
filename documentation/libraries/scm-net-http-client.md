# `(scm net http client)`

HTTP client — GET, POST, and other request methods

## Overview

`(scm net http client)` is an HTTP client. The convenience procedures cover the
common verbs (`http-get`, `http-post`, `http-put`, `http-delete`), plus JSON
variants that set the appropriate `Accept` / `Content-Type` headers. For full
control build a request with `(scm net http request)` and send it with
`http-send`. Every call returns an `http-response`.

## Common uses

```scheme
(import (scm net http client))

(http-get "http://example.com/")                  ;; => an http-response
(http-post "http://example.com/items" "payload")  ;; POST a body

;; JSON helpers — http-get-json sends Accept: application/json,
;; http-post-json sends a JSON string body with Content-Type: application/json:
(http-get-json "http://example.com/api/items")
(http-post-json "http://example.com/api/items" "{\"name\":\"Ada\"}")
```

Responses are the records described in `(scm net http response)` — read their
status, headers, and body with that library's accessors (and parse a JSON body
yourself with `(scm json simple)`).

## Redirects

Every call follows redirects (301, 302, 303, 307, 308) and returns the final
response, except a redirect from HTTPS to plain HTTP, whose 3xx response is
returned as is. To see a redirect itself (its status, `Location` and
`Set-Cookie`), build the request with `follow-redirects?` `#f` and send it
with `http-send`:

    (http-send (make-http-request "POST" url headers body 600 #f))

A failed request (refused connection, timeout, bad host) raises an error
naming the procedure and the cause.

## HTTPS certificate verification

HTTPS server certificates are verified against the platform's trusted root
certificates. On Windows both implementations accept certificates trusted by
the Windows certificate store (e.g. corporate root CAs deployed by group
policy); the Java implementation additionally accepts certificates trusted by
the JDK's own trust store.

On Linux and other systems the Java implementation trusts, besides the JDK's
store, the system CA bundle that curl and OpenSSL use: the PEM file named by
`SSL_CERT_FILE`, else the distribution's bundle
(`/etc/ssl/certs/ca-certificates.crt`, `/etc/pki/tls/certs/ca-bundle.crt`,
`/etc/ssl/ca-bundle.pem` or `/etc/ssl/cert.pem`). A CA added with
`update-ca-certificates` (or `update-ca-trust`) is therefore trusted whichever
JDK runs. Under WSL it also reads the Windows host's certificate stores
(Root, AuthRoot and the CA intermediates, through `powershell.exe`) when a
certificate is rejected by the others, so corporate CAs deployed to Windows
are trusted inside WSL as well.

Like Windows itself, the Java implementation also downloads intermediate
certificates that the server does not send, from the CA issuer URL in the
certificate (AIA).

Setting the environment variable `SCM_TLS_INSECURE=1` (or `true` / `yes`)
disables certificate and host name verification for all requests of this
library. This is insecure and meant only as a last resort for misconfigured
intranet servers; a warning is printed to stderr when it takes effect.

Setting `SCM_TLS_DEBUG=1` makes the Java implementation print the trust stores
it loaded and, when a certificate is rejected, the chain sent by the server
and each trust store's reason to stderr.

## Unix domain sockets

`http-send-unix` sends a request to an HTTP server listening on a Unix domain
socket, such as the Docker Engine API or a server started with a socket path.
The URL of the request supplies the path and query:

```scheme
(http-send-unix "/var/run/docker.sock"
                (make-http-request "GET" "/v1.43/containers/json" '() #f))
```

It sends one request per connection and doesn't follow redirects.


## Exports

### `http-delete`

```
Syntax: (http-delete url)
Library: (scm net http client)
Description: Performs an HTTP DELETE request and returns an http-response.
Example:
  (http-delete "http://example.com/item/1")
```

### `http-get`

```
Syntax: (http-get url) (http-get url headers) (http-get url headers timeout-seconds)
Library: (scm net http client)
Description: Performs an HTTP GET request and returns an http-response object.
  Optional timeout-seconds overrides the default request timeout (600s); <= 0 means no timeout.
  The body is a string when the response is text (Content-Type text/*, JSON, XML,
  JavaScript, form data, any type with a charset parameter such as
  application/x-sexp; charset=utf-8, or none), decoded by its charset (UTF-8 by
  default), and a bytevector otherwise (images, archives, ...), as it arrived.
Example:
  (http-response-status (http-get "http://example.com/")) => 200
```

### `http-get-bytevector`

```
Syntax: (http-get-bytevector url) (http-get-bytevector url headers) (http-get-bytevector url headers timeout-seconds)
Library: (scm net http client)
Description: Performs an HTTP GET request like http-get, but keeps the body as it
  arrived: http-response-body of the response returned is a bytevector. Use it for
  downloading binary files such as images or ZIP archives.
Example:
  (bytevector-length (http-response-body (http-get-bytevector "http://example.com/a.zip"))) => 81234
```

### `http-get-json`

```
Syntax: (http-get-json url)
Library: (scm net http client)
Description: Performs an HTTP GET request with Accept: application/json header.
  Returns an http-response.
Example:
  (http-get-json "http://example.com/api/items")
```

### `http-post`

```
Syntax: (http-post url body) (http-post url body headers) (http-post url body headers timeout-seconds)
Library: (scm net http client)
Description: Performs an HTTP POST request with the given body string and returns an http-response object.
  Optional timeout-seconds overrides the default request timeout (600s); <= 0 means no timeout.
  The body of the response is a string or a bytevector, as with http-get.
Example:
  (http-post "http://example.com/api" "{}")
```

### `http-post-json`

```
Syntax: (http-post-json url body)
Library: (scm net http client)
Description: Performs an HTTP POST with Content-Type: application/json. body should
  be a JSON string. Returns an http-response.
Example:
  (http-post-json "http://example.com/api" "{\"x\":1}")
```

### `http-put`

```
Syntax: (http-put url body)
Library: (scm net http client)
Description: Performs an HTTP PUT request with the given body and returns an http-response.
Example:
  (http-put "http://example.com/item/1" "updated")
```

### `http-send`

```
Syntax: (http-send request)
Library: (scm net http client)
Description: Sends an HTTP request object and returns an http-response object.
  The body of the response is a string or a bytevector, as with http-get.
Example:
  (http-send (make-http-request "DELETE" "http://example.com/x" '() #f))
```

### `http-send-unix`

```
Syntax: (http-send-unix socket-path request)
Library: (scm net http client)
Description: Sends the http-request request to the server listening on the
  Unix domain socket at socket-path (HTTP/1.1, one request per connection)
  and returns an http-response, its body a string or a bytevector as with
  http-send. The URL of the request gives the path and the query: either
  only those ("/v1.43/containers/json") or a whole http:// URL, whose host
  is sent as the Host header (else localhost). This is how to reach the
  Docker Engine API (/var/run/docker.sock) or an HTTP server started with
  tcp-http-serve on a socket path. Redirects are not followed.
Example:
  (http-send-unix "/var/run/docker.sock"
                  (make-http-request "GET" "/v1.43/containers/json" '() #f))
```

