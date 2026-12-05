# `(scm database postgres)`

PostgreSQL client — queries, cursors, pools, TLS (sslmode), postgres:// URIs

## Overview

`(scm database postgres)` is a PostgreSQL client: connect, run queries and
statements (with parameter binding), read results as rows or alists, and stream
large results with server-side cursors. The `with-…` forms manage connection and
query lifetimes.

## Common uses

```scheme
(import (scm database postgres))

(with-pg-connection "localhost" 5432 "user" "pass" "db"
  (lambda (conn)
    ;; parameterized query — $1, $2, ... placeholders
    (define res (pg-query conn "SELECT id, name FROM users WHERE id = $1" 42))
    (pg-result->alist-list res)))   ;; => ((("id" . 42) ("name" . "Ada")))
```

## Connecting securely

Connections ask the server for TLS first and use it when it is offered
(`sslmode` `prefer`, the libpq default). `require` insists on TLS without checking
the certificate. `verify-full` also verifies the certificate and the host name
against the system's certificate authorities, which suits managed databases.
`disable` turns TLS off. The server can also be given as a URI:

```scheme
(pg-connect "db.example.com" 5432 "app" password "shop" '((sslmode . verify-full)))
(pg-connect "postgres://app:secret@db.example.com/shop?sslmode=require")
(pg-connection-ssl? conn)   ;; => #t when encrypted
```

## Local connections over a Unix domain socket

A host that starts with `/` is the directory holding the server's socket, as
with libpq: `/run/postgresql` on Debian and Ubuntu, `/tmp` on many other
systems. The connection then goes through the socket `.s.PGSQL.<port>` in
that directory, without TLS. With `peer` authentication in `pg_hba.conf` the
server trusts the operating-system user, so a service running as its own user
needs no stored password:

```scheme
(pg-connect "/run/postgresql" 5432 "shop" "" "shop")
(pg-connect "postgres:///shop?host=/run/postgresql")
(pg-connect "postgres://%2Frun%2Fpostgresql/shop")
```

As with libpq, `PGSSLMODE` sets the default, and parts missing from a URI come
from `PGHOST`, `PGUSER`, `PGPASSWORD` and `PGDATABASE`. `make-pg-pool` takes the
same arguments, followed by the capacity, and then the options.

`pg-exec` runs statements that don't return rows; `pg-result-columns` /
`pg-result-rows` access a result directly; and `pg-cursor-open` /
`pg-cursor-fetch` / `pg-cursor-for-each` iterate large result sets without loading
them all at once. See `(scm database migrations)` to apply schema migrations.


## Exports

### `make-pg-pool`

```
Syntax: (make-pg-pool host port user password database capacity [options])
       (make-pg-pool uri capacity [options])
Library: (scm database postgres)
Description: Creates an empty pg connection pool. Connections are created
  lazily on first checkout, up to capacity, with pg-connect's arguments
  and options (such as sslmode). Use with-pg-pool-connection to borrow a
  connection, and pg-pool-close-all! to tear it down.
Example:
  (define pool (make-pg-pool "localhost" 5432 "u" "p" "db" 8))
  (define pool2 (make-pg-pool "postgres://u:p@db.example.com/db?sslmode=require" 8))
```

### `pg-close`

```
Syntax: (pg-close conn)
Library: (scm database postgres)
Description: Closes the TCP connection to the PostgreSQL server.
Example:
  (pg-close conn)
```

### `pg-connect`

```
Syntax: (pg-connect host port user password database [options])
       (pg-connect uri [options])
Library: (scm database postgres)
Description: Opens a connection to a PostgreSQL server and authenticates
  (trust, MD5 or SCRAM-SHA-256); returns a connection object. The server
  may also be given as a URI, postgres://user:password@host:port/database
  ?sslmode=...; missing parts come from PGHOST, PGUSER, PGPASSWORD and
  PGDATABASE, else localhost, 5432, $USER, "" and the user name.
  A host that starts with / is the directory of the server's Unix domain
  socket, as with libpq (/run/postgresql on Debian, /tmp elsewhere): the
  connection goes to its socket .s.PGSQL.<port>, without TLS, and the
  server may authenticate the operating-system user (peer). In a URI the
  directory is the host parameter (postgres:///shop?host=/run/postgresql)
  or the percent-encoded host (postgres://%2Frun%2Fpostgresql/shop).
  options is an alist; (sslmode . mode) chooses TLS, as libpq does:
  disable (none), prefer (TLS if the server offers it, the default; also
  from PGSSLMODE), require (TLS, the server certificate not checked) or
  verify-full (TLS, certificate and host name verified against the
  system's CAs).
Example:
  (define conn (pg-connect "localhost" 5432 "alice" "secret" "mydb"))
  (pg-connect "db.example.com" 5432 "app" pw "shop" '((sslmode . verify-full)))
  (pg-connect "postgres://app:pw@db.example.com/shop?sslmode=require")
  (pg-connect "/run/postgresql" 5432 "app" "" "shop")
```

### `pg-connection-ssl?`

```
Syntax: (pg-connection-ssl? conn)
Library: (scm database postgres)
Description: True if the connection conn is encrypted with TLS.
Example: (pg-connection-ssl? (pg-connect "postgres://app@db/shop?sslmode=require")) => #t
```

### `pg-cursor-close`

```
Syntax: (pg-cursor-close cursor)
Library: (scm database postgres)
Description: Closes the cursor and commits the transaction. Returns #t. Safe to call
  multiple times; subsequent calls are no-ops.
Example:
  (pg-cursor-close cur)
```

### `pg-cursor-columns`

```
Syntax: (pg-cursor-columns cursor)
Library: (scm database postgres)
Description: Returns the column name vector for the cursor, or #f before the first fetch.
Example:
  (pg-cursor-columns cur) => #("id" "name")
```

### `pg-cursor-fetch`

```
Syntax: (pg-cursor-fetch cursor [n])
Library: (scm database postgres)
Description: Fetches up to n rows from cursor (default 1). Returns a list of row vectors.
  Returns an empty list when the cursor is exhausted.
Example:
  (pg-cursor-fetch cur 100)
```

### `pg-cursor-for-each`

```
Syntax: (pg-cursor-for-each cursor proc [batch-size])
Library: (scm database postgres)
Description: Calls proc on each row vector from cursor in batches (default 100).
  Automatically closes the cursor when all rows are consumed.
Example:
  (pg-cursor-for-each cur (lambda (row) (display (vector-ref row 0))) 50)
```

### `pg-cursor-open`

```
Syntax: (pg-cursor-open conn sql)
Library: (scm database postgres)
Description: Opens a server-side cursor for the given SQL query. Returns a cursor object.
  The query runs inside a transaction; call pg-cursor-close when done.
Example:
  (define cur (pg-cursor-open conn "SELECT id, name FROM users ORDER BY id"))
```

### `pg-exec`

```
Syntax: (pg-exec conn sql [param ...])
Library: (scm database postgres)
Description: Executes a SQL statement and discards the result. Suitable
  for DDL and DML statements such as CREATE TABLE, INSERT, UPDATE, and
  DELETE.

  If params are supplied, the sql string is a template with $1, $2, ...
  placeholders substituted via pg-format-sql.
Example:
  (pg-exec conn "INSERT INTO users (name) VALUES ('alice')")
  (pg-exec conn "INSERT INTO users (name, age) VALUES ($1, $2)"
           "Ada" 36)
```

### `pg-format-sql`

```
Syntax: (pg-format-sql sql params)
Library: (scm database postgres)
Description: Returns sql with $1, $2, ... placeholders substituted by
  the corresponding (1-indexed) values from the params list, each
  converted to a properly-escaped SQL literal. Substitution is skipped
  inside string literals, quoted identifiers, comments, and dollar-
  quoted strings. Raises on $0, $N out of range, or a param of an
  unsupported type.
Example:
  (pg-format-sql "WHERE slug = $1 AND age > $2" '("a'b" 18))
  => "WHERE slug = 'a''b' AND age > 18"
```

### `pg-pool-checkin`

```
Syntax: (pg-pool-checkin pool conn ok?)
Library: (scm database postgres)
Description: Returns conn to the pool. If ok? is #t, the connection
  goes back on the idle list. If #f, the connection is closed and
  discarded — use this when an exception suggests the connection is
  in an unknown state. Prefer with-pg-pool-connection.
```

### `pg-pool-checkout`

```
Syntax: (pg-pool-checkout pool)
Library: (scm database postgres)
Description: Borrows a connection from the pool. If an idle connection
  is available, returns it immediately. Otherwise, opens a new one (up
  to capacity), or waits on the pool's condition variable until a
  checkin frees one up. Prefer with-pg-pool-connection — it handles
  the matching checkin under exceptions.
```

### `pg-pool-close-all!`

```
Syntax: (pg-pool-close-all! pool)
Library: (scm database postgres)
Description: Marks the pool as shut down and closes every idle
  connection. Connections currently checked out will be closed when
  they are checked back in. Subsequent checkouts raise.
```

### `pg-pool?`

*(no documentation)*

### `pg-query`

```
Syntax: (pg-query conn sql [param ...])
Library: (scm database postgres)
Description: Executes a SQL query and returns a result object containing
  column names and rows. Use pg-result-columns and pg-result-rows to
  access the result.

  If params are supplied, the sql string is treated as a template with
  $1, $2, ... placeholders that are substituted with the corresponding
  param values. See pg-format-sql for the conversion rules. With no
  params, sql is sent verbatim.
Example:
  (pg-query conn "SELECT * FROM users")
  (pg-query conn "SELECT * FROM users WHERE id = $1" 42)
  (pg-query conn "SELECT * FROM users WHERE name = $1 AND age > $2"
            "Ada" 30)
```

### `pg-quote-int`

```
Syntax: (pg-quote-int n)
Library: (scm database postgres)
Description: Returns the decimal representation of an integer n, validated as
  integer. Accepts an integer or a numeric string. Raises an error for any
  other input, preventing callers from accidentally splicing arbitrary text
  through what was intended to be a numeric parameter.
Example:
  (pg-quote-int 42)   => "42"
  (pg-quote-int "42") => "42"
  (pg-quote-int "x") raises an error
```

### `pg-quote-literal`

```
Syntax: (pg-quote-literal s)
Library: (scm database postgres)
Description: Returns s wrapped in single quotes with internal single quotes doubled — the SQL standard string-literal escape, safe under PostgreSQL's default standard_conforming_strings=on (backslashes stay literal). Use for any user-controlled string interpolated into SQL.
Example:
  (pg-quote-literal "O'Brien") => "'O''Brien'"
```

### `pg-result->alist-list`

```
Syntax: (pg-result->alist-list result)
Library: (scm database postgres)
Description: Converts a query result to a list of association lists, one per row.
  Each alist maps column name strings to value strings (or #f for NULL).
Example:
  (pg-result->alist-list result) => (("id" . "1") ("name" . "alice")) ...)
```

### `pg-result-columns`

```
Syntax: (pg-result-columns result)
Library: (scm database postgres)
Description: Returns the column name vector from a query result.
Example:
  (pg-result-columns result) => #("id" "name")
```

### `pg-result-rows`

```
Syntax: (pg-result-rows result)
Library: (scm database postgres)
Description: Returns the list of row vectors from a query result. Each row is a vector of
  string values, or #f for NULL values.
Example:
  (pg-result-rows result) => (#("1" "alice") #("2" "bob"))
```

### `with-pg-connection`

```
Syntax: (with-pg-connection host port user password database proc)
Library: (scm database postgres)
Description: Opens a connection, calls (proc conn), and closes the connection on exit,
  even if an exception is raised.
Example:
  (with-pg-connection "localhost" 5432 "user" "pass" "db"
    (lambda (conn) (display (pg-result->alist-list (pg-query conn "SELECT 1")))))
```

### `with-pg-pool-connection`

```
Syntax: (with-pg-pool-connection pool proc)
Library: (scm database postgres)
Description: Checks out a connection, calls (proc conn), and checks
  it back in. On normal return, the connection is returned to the
  idle list. On exception, the connection is closed (not pooled) and
  the exception is re-raised — assumes the connection's state is
  suspect.
Example:
  (with-pg-pool-connection pool
    (lambda (c) (pg-result-rows (pg-query c "SELECT 1"))))
```

### `with-pg-query`

```
Syntax: (with-pg-query host port user password database sql proc)
Library: (scm database postgres)
Description: Opens a connection and cursor, calls (proc conn cursor), and closes both
  on exit, even if an exception is raised.
Example:
  (with-pg-query "localhost" 5432 "user" "pass" "db" "SELECT * FROM t"
    (lambda (conn cursor) (pg-cursor-for-each cursor display)))
```

### `with-pg-transaction`

```
Syntax: (with-pg-transaction conn proc)
Library: (scm database postgres)
Description: Runs (proc conn) inside a transaction on conn: BEGIN, then
  COMMIT when proc returns (its value is returned), or ROLLBACK and
  re-raise when it raises. Statements proc runs on conn all succeed or
  none take effect.
Example:
  (with-pg-pool-connection pool
    (lambda (conn)
      (with-pg-transaction conn
        (lambda (c)
          (pg-exec c "UPDATE accounts SET n = n - 1 WHERE id = 1")
          (pg-exec c "UPDATE accounts SET n = n + 1 WHERE id = 2")))))
```

