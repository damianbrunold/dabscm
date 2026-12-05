## Overview

`(scm kv)` is an embedded key-value database: one file, no server, the same
on the JVM, .NET and native (a file written by one opens in the others).
Keys and values are Scheme data: numbers, strings, symbols, characters,
booleans, bytevectors, and lists and vectors of these. Each change is
committed to the file at once; the keys are kept in memory and the values
are read from disk when asked for.

```scheme
(import (scm kv))

(define db (kv-open "app.kv"))
(kv-put! db '(user 42) '((name . "Ada") (role . admin)))
(kv-put! db '(user 7) '((name . "Grace") (role . user)))
(kv-put! db "config/port" 8080)

(kv-ref db '(user 42))            ;; => ((name . "Ada") (role . admin))
(kv-ref db "config/host" "localhost") ;; => "localhost"
(kv-keys db '(user))              ;; => ((user 7) (user 42))
(kv-delete! db '(user 7))
```

`kv-close` closes it again.

## Keys in order

`kv-keys`, `kv-fold`, `kv-for-each` and `kv->alist` go through the keys in
order, all of them or those with a prefix: a string prefix selects the
string keys that start with it, a list prefix the list keys that start with
its elements. Keys of different types are ordered booleans, numbers,
characters, strings, symbols, bytevectors, lists, vectors; within a type by
value, lists element by element. `kv-range` selects the keys from one value
up to (not including) another:

```scheme
(kv-put! db '(order 2024 17) 'a)
(kv-put! db '(order 2025 3) 'b)
(kv-keys db '(order 2025))           ;; => ((order 2025 3))
(kv-range db '(order 2024) '(order 2025)) ;; => (((order 2024 17) . a))
```

Lists as keys, such as `(user 42)` or `(order year number)`, give tables and
indexes without any schema.

## Transactions

`kv-transaction` commits all the changes its procedure makes at once when it
returns, or none of them if it raises an error. Reads inside see the
transaction's own changes:

```scheme
(kv-transaction db
  (lambda ()
    (kv-put! db '(account 1) (- (kv-ref db '(account 1)) 10))
    (kv-put! db '(account 2) (+ (kv-ref db '(account 2)) 10))))
```

`kv-update!` reads, changes and stores one value in a single step:
`(kv-update! db 'visits (lambda (n) (+ n 1)) 0)`.

## Safety

- A commit is written in one piece with a checksum and synced to disk before
  `kv-put!` returns. If the program or the machine stops while it is written,
  the next `kv-open` drops that commit and keeps everything before it.
  `'((sync . #f))` skips the sync: much faster for many small commits, and a
  crash of the program still loses nothing, but a power failure can lose the
  last commits.
- One process at a time opens a database for writing (a lock file
  `path.lock`); a second `kv-open` raises an error. `'((read-only . #t))`
  opens it beside the writer, with the data as it was when it was opened.
- Threads can share a handle: each operation, and each transaction as a
  whole, runs alone.
- Replaced and deleted values take room in the file until it is compacted.
  A commit compacts on its own when the file is over 1 MiB (the option
  `compact-min-size`) and less than half of it is in use; `kv-compact!` does
  it at any time. Compaction writes `path.compact` and puts it in place of
  the file when it is complete.

## When to use it

`(scm kv)` suits data that changes and fits its keys in memory: settings,
sessions, users and orders of a small web application, the state of a tool
between runs, a cache. For a large dataset that is written once and queried
by several fields, `(scm store)` uses less memory; for many users at once,
reports across tables or SQL, use a database server (`(scm database
postgres)`).
