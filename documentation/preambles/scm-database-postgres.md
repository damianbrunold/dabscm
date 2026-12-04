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

As with libpq, `PGSSLMODE` sets the default, and parts missing from a URI come
from `PGHOST`, `PGUSER`, `PGPASSWORD` and `PGDATABASE`. `make-pg-pool` takes the
same arguments, followed by the capacity, and then the options.

`pg-exec` runs statements that don't return rows; `pg-result-columns` /
`pg-result-rows` access a result directly; and `pg-cursor-open` /
`pg-cursor-fetch` / `pg-cursor-for-each` iterate large result sets without loading
them all at once. See `(scm database migrations)` to apply schema migrations.
