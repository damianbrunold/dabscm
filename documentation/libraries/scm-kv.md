# `(scm kv)`

Embedded key-value database in one file — transactions, ordered keys, crash-safe commits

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


## Exports

### `kv->alist`

```
Syntax: (kv->alist db [prefix])
Library: (scm kv)
Description: Returns the keys of db (or those that begin with prefix, as in
  kv-keys) with their values as an alist, in key order.
Example:
  (kv->alist db "config/") => (("config/port" . 8080))
```

### `kv-close`

```
Syntax: (kv-close db)
Library: (scm kv)
Description: Closes the database db and releases its lock. Closing it again does
  nothing.
Example:
  (kv-close db)
```

### `kv-compact!`

```
Syntax: (kv-compact! db)
Library: (scm kv)
Description: Rewrites the file of db with only the values in use, which frees
  the space of replaced and deleted ones. The new file replaces the old one only
  when it is complete. Commits do this on their own when the file is larger than
  compact-min-size and less than half of it is in use (see kv-open).
Example:
  (kv-compact! db)
```

### `kv-contains?`

```
Syntax: (kv-contains? db key)
Library: (scm kv)
Description: Returns #t if db has a value under key, else #f.
Example:
  (kv-contains? db '(user 42)) => #t
```

### `kv-count`

```
Syntax: (kv-count db)
Library: (scm kv)
Description: Returns the number of keys in db.
Example:
  (kv-count db) => 2
```

### `kv-delete!`

```
Syntax: (kv-delete! db key)
Library: (scm kv)
Description: Removes key and its value from db, if it is there, and commits the
  change (inside kv-transaction: with the transaction).
Example:
  (kv-delete! db "config/port")
```

### `kv-fold`

```
Syntax: (kv-fold db proc init [prefix])
Library: (scm kv)
Description: Calls (proc key value acc) for each key of db in order (only those
  that begin with prefix, as in kv-keys), with acc starting as init and then the
  previous call's result, and returns the last result.
Example:
  (kv-fold db (lambda (k v n) (+ n 1)) 0 '(user)) => 2
```

### `kv-for-each`

```
Syntax: (kv-for-each db proc [prefix])
Library: (scm kv)
Description: Calls (proc key value) for each key of db in order, or for those
  that begin with prefix (as in kv-keys).
Example:
  (kv-for-each db (lambda (k v) (write k) (newline)))
```

### `kv-keys`

```
Syntax: (kv-keys db [prefix])
Library: (scm kv)
Description: Returns the keys of db in order, or only those that begin with
  prefix: a string's or bytevector's keys that start with it, a list's keys that
  are lists starting with its elements. Keys are ordered by type (booleans,
  numbers, characters, strings, symbols, bytevectors, lists, vectors), then by
  value; lists element by element.
Example:
  (kv-keys db '(user)) => ((user 7) (user 42))
```

### `kv-open`

```
Syntax: (kv-open path [options])
Library: (scm kv)
Description: Opens the key-value database in the file path, creating it if it
  does not exist, and returns a database handle. options is an alist:
  (read-only . #t) opens without writing (no lock; the data as it was at
  opening); (sync . #f) does not sync each commit to disk (faster; a commit can
  then be lost in a power failure, not in a crash of the program);
  (auto-compact . #f) leaves compaction to kv-compact!; (compact-min-size . n),
  default 1048576, is the file size from which a commit compacts the file when
  less than half of it is in use. Only one process can have a database open for
  writing: another kv-open raises an error while it is open. A damaged commit at
  the end of the file (a crash while writing) is removed.
Example:
  (define db (kv-open "app.kv"))
  (kv-put! db '(user 42) '((name . "Ada")))
  (kv-ref db '(user 42)) => ((name . "Ada"))
  (kv-close db)
```

### `kv-put!`

```
Syntax: (kv-put! db key value)
Library: (scm kv)
Description: Stores value under key in db, replacing any value it had, and
  commits the change (inside kv-transaction: with the transaction). A
  bytevector value is stored as its bytes. Raises an error for values that write
  and read do not give back (procedures, records, ports, cyclic data).
Example:
  (kv-put! db "config/port" 8080)
```

### `kv-range`

```
Syntax: (kv-range db from to)
Library: (scm kv)
Description: Returns the keys k of db with from <= k < to in key order, with their
  values, as an alist. from or to #f leaves that side open.
Example:
  (kv-range db 10 20) => ((10 . a) (15 . b))
```

### `kv-ref`

```
Syntax: (kv-ref db key [default])
Library: (scm kv)
Description: Returns the value stored under key in db, or default (#f if not
  given) if there is none. The value is read from the file.
Example:
  (kv-ref db "missing" 0) => 0
```

### `kv-stats`

```
Syntax: (kv-stats db)
Library: (scm kv)
Description: Returns an alist about db: count (keys), file-size (bytes) and
  live-size (bytes of the entries in use; the rest is freed by compaction).
Example:
  (kv-stats db) => ((count . 2) (file-size . 120) (live-size . 52))
```

### `kv-transaction`

```
Syntax: (kv-transaction db thunk)
Library: (scm kv)
Description: Calls thunk; the puts and deletes it makes in db are committed
  together when it returns, as one change, or not at all if it raises an error
  (or a crash happens before the commit). Reads inside thunk see its changes.
  Other threads wait until it is done. A transaction inside another is part of
  it. Returns the values of thunk.
Example:
  (kv-transaction db
    (lambda ()
      (kv-put! db '(account 1) (- (kv-ref db '(account 1)) 10))
      (kv-put! db '(account 2) (+ (kv-ref db '(account 2)) 10))))
```

### `kv-update!`

```
Syntax: (kv-update! db key proc [default])
Library: (scm kv)
Description: Stores (proc value) under key, value being key's value or default
  (#f if not given), and returns the new value. No other thread changes db in
  between.
Example:
  (kv-update! db 'visits (lambda (n) (+ n 1)) 0) => 1
```

### `kv?`

*(no documentation)*

