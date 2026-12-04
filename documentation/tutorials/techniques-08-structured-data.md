---
title: Structured data: JSON, XML, TOML, YAML, INI, CSV
part: techniques
order: 8
libraries: (scm json simple) (scm xml) (scm sxml) (scm toml) (scm yaml) (scm ini) (scm csv) (scm data io) (scm data frame)
summary: Parsing and writing JSON, walking parsed data, reading XML with a pull parser or as a tree, writing XML, TOML configuration files, YAML files such as Docker Compose or CI configuration, INI, .env and .properties files, CSV lines and CSV files as data frames.
---
# Structured data: JSON, XML, TOML, YAML, INI, CSV

All five formats map to ordinary Scheme data, so once a document is parsed
you work with alists, vectors, strings and numbers.

```scheme
(import (scheme base) (scheme file) (scheme write) (srfi 1)
        (scm json simple) (scm xml) (scm sxml) (scm toml) (scm yaml) (scm ini)
        (scm csv)
        (scm fs) (scm data io) (scm data frame))
```

## JSON

`(scm json simple)` maps JSON objects to alists with string keys, arrays to
vectors, `null` to the symbol `null`:

```scheme
(define doc
  (json-parse "{\"name\": \"dabscm\", \"version\": [2, 28, 1],
                \"tags\": [\"scheme\", \"r7rs\"], \"license\": null}"))

doc
;; => (("name" . "dabscm") ("version" . #(2 28 1)) ("tags" . #("scheme" "r7rs")) ("license" . null))
(json-ref doc "name")                       ;; => "dabscm"
(vector->list (json-ref doc "tags"))        ;; => ("scheme" "r7rs")
(json-null? (json-ref doc "license"))       ;; => #t
(json-ref doc "homepage" "none")            ;; => "none"
```

Arrays are vectors and objects are lists, so the two can never be confused.
Writing goes the other way:

```scheme
(json->string '(("ok" . #t) ("items" . #(1 2 3)) ("next" . null)))
;; => "{\"ok\":true,\"items\":[1,2,3],\"next\":null}"
(json->string #())                          ;; => "[]"
(json->string '())                          ;; => "{}"
```

### Example: summarising API data

A typical JSON response, a list of records. Total the order values per
customer:

```scheme
(define orders
  (json-parse "[{\"customer\": \"ada\", \"total\": 30.5},
                {\"customer\": \"alan\", \"total\": 12},
                {\"customer\": \"ada\", \"total\": 9.5}]"))

(define (sum-by key value records)
  (fold (lambda (r acc)
          (let* ((k (json-ref r key)) (e (assoc k acc)))
            (if e
                (begin (set-cdr! e (+ (cdr e) (json-ref r value))) acc)
                (cons (cons k (json-ref r value)) acc))))
        '()
        (vector->list records)))

(reverse (sum-by "customer" "total" orders)) ;; => (("ada" . 40.0) ("alan" . 12))
(json->string (reverse (sum-by "customer" "total" orders)))
;; => "{\"ada\":40.0,\"alan\":12}"
```

The result alist is itself valid JSON data, so `json->string` writes it
directly.

## XML

`(scm xml)` is a *pull parser*: you call `xml-read` to advance to the next
node and ask about the current node. It handles large files without loading
them completely:

```scheme
(define feed "<catalog>
  <book id=\"b1\" year=\"1965\"><title>Dune</title></book>
  <book id=\"b2\" year=\"1984\"><title>Neuromancer</title></book>
</catalog>")

(define (book-titles xml)
  (let ((r (open-xml-string xml)))
    (let loop ((acc '()))
      (if (xml-read-to r "title")
          (loop (cons (xml-value r) acc))
          (begin (close-xml r) (reverse acc))))))

(book-titles feed)                          ;; => ("Dune" "Neuromancer")
```

`xml-read-to` skips ahead to the next element with the given name, and
`xml-value` reads its text. When you need several kinds of nodes, walk all
of them with `xml-read` and look at each one:

```scheme

(define (book-years xml)
  (let ((r (open-xml-string xml)))
    (let loop ((acc '()))
      (if (xml-read r)
          (loop (if (and (eq? (xml-node-type r) 'element) (equal? (xml-name r) "book"))
                    (cons (cons (xml-attribute r "id")
                                (string->number (xml-attribute r "year")))
                          acc)
                    acc))
          (begin (close-xml r) (reverse acc))))))

(book-years feed)                           ;; => (("b1" . 1965) ("b2" . 1984))
```

For documents that fit in memory, `(scm sxml)` reads the whole tree and
finds nodes with paths, and writes XML from such trees:

```scheme
(sxml-select (xml->sxml feed) "//book[@year='1984']/title/text()")
;; => ("Neuromancer")
(sxml->xml '(book (@ (id "b3")) (title "Snow Crash")))
;; => "<book id=\"b3\"><title>Snow Crash</title></book>"
```

For HTML, `(scm html parser)` builds the same kind of tree, and
`(scm html builder)` writes HTML from it.

## TOML

TOML is a good format for configuration files. Tables become alists, arrays
vectors:

```scheme
(define config
  (toml-parse "title = \"Shop\"
[server]
port = 8080
hosts = [\"a.example\", \"b.example\"]

[database]
url = \"postgres://localhost/shop\"
pool = 4"))

(toml-ref (toml-ref config "server") "port") ;; => 8080
(vector-length (toml-ref (toml-ref config "server") "hosts")) ;; => 2
(toml-ref (toml-ref config "database") "pool" 1) ;; => 4
(toml-ref config "debug" #f)                ;; => #f

(toml->string '(("name" . "demo") ("limits" ("max" . 10))))
;; => "name = \"demo\"\n\n[limits]\nmax = 10\n"
```

Defaults through the optional third argument of `toml-ref` make
configuration code short: every setting has an obvious fallback.

## YAML

YAML holds the configuration of Docker Compose, Kubernetes, CI pipelines
and Ansible. `(scm yaml)` maps it like JSON: mappings become alists,
sequences vectors, `null` the symbol `null`. Anchors (`&name`), aliases
(`*name`) and the merge key `<<` are resolved while reading:

```scheme
(define compose
  (yaml-parse "x-defaults: &defaults
  restart: always
services:
  web:
    <<: *defaults
    image: nginx:1.27
    ports: [\"80:80\", \"443:443\"]
  db:
    <<: *defaults
    image: postgres:16
"))

(define services (yaml-ref compose "services"))
(map car services)                          ;; => ("web" "db")
(yaml-ref (yaml-ref services "db") "restart") ;; => "always"
(yaml-ref (yaml-ref services "web") "ports") ;; => #("80:80" "443:443")
```

Values follow YAML 1.2: `true`, `false`, numbers and `null` are typed,
everything else is a string. Unlike YAML 1.1, `yes`, `no`, `on` and `off`
stay strings, so the `on:` key of a GitHub Actions workflow is the string
`"on"`. A file with several documents separated by `---` reads with
`yaml-parse-all` or `yaml-read-all`:

```scheme
(map (lambda (d) (yaml-ref d "kind"))
     (yaml-parse-all "kind: Service\n---\nkind: Deployment\n"))
;; => ("Service" "Deployment")
```

`yaml->string` writes block style. Strings that another reader could take
for a number, a boolean or a date are quoted, and text with line breaks
becomes a literal block:

```scheme
(yaml->string '(("name" . "build") ("version" . "1.10")
                ("run" . "make\nmake test\n")))
;; => "name: build\nversion: \"1.10\"\nrun: |\n  make\n  make test\n"
```

## INI, .env and .properties

Older and simpler configuration files are read by `(scm ini)`: INI files
with `[sections]`, `.env` files with `NAME=value` lines, and Java's
`.properties`. Each reads into an alist:

```scheme
(define my-cnf "[client]\nport = 3306\n[mysqld]\nskip-name-resolve\n")
(ini-ref (ini-parse my-cnf) "client" "port")             ;; => "3306"
(ini-ref (ini-parse my-cnf) "mysqld" "skip-name-resolve") ;; => #t

(dotenv-parse "HOST=db\nURL=postgres://${HOST}/app # main\n")
;; => (("HOST" . "db") ("URL" . "postgres://db/app"))

(properties-parse "server.port=8080\napp.name = Shop\n")
;; => (("server.port" . "8080") ("app.name" . "Shop"))
```

To change a value in a configuration file that people also edit,
`ini-update` rewrites only that line and keeps the comments:

```scheme
(ini-update "# port of the client\n[client]\nport = 3306\n" "client" "port" 3307)
;; => "# port of the client\n[client]\nport = 3307\n"
```

## CSV

For one line, `csv-line->fields` splits at a separator and removes quotes:

```scheme
(csv-line->fields "ada,\"Lovelace\",1815" ",") ;; => #("ada" "Lovelace" "1815")
(csv-line->fields "a; b ;c" ";" 'trim)      ;; => #("a" "b" "c")
```

For whole files, `read-csv` from `(scm data io)` handles everything RFC 4180
allows (quoted separators, doubled quotes, line breaks in fields), detects
the separator, and infers column types. The result is a *data frame*:

```scheme
(define dir (mktempdir '(prefix . "csv")))
(define path (join-path dir "people.csv"))

(call-with-output-file path
  (lambda (out)
    (display "name;born;city\n" out)
    (display "\"Lovelace, Ada\";1815;London\n" out)
    (display "Turing;1912;London\n" out)
    (display "Hopper;1906;\"New York\"\n" out)))

(define people (read-csv path))
(df-nrow people)                            ;; => 3
(df-names people)                           ;; => (name born city)
(vector-ref (df-column people 'name) 0)     ;; => "Lovelace, Ada"
(df-column people 'born)                    ;; => #(1815 1912 1906)
(df-row people 2)                           ;; => ((name . "Hopper") (born . 1906) (city . "New York"))

(rm dir 'recursive)
```

The semicolon was detected, the quoted comma stayed inside its field, and
the `born` column became numbers. The [data tutorial](scm-data.md) shows
what to do with frames: filtering, grouping, summarising, plotting and
writing to Excel.

## Where next

- [Command-line programs](techniques-09-command-line.md).
- `(scm json simple)`, `(scm json)` for streaming, `(scm xml)`, `(scm toml)`,
  `(scm yaml)`, `(scm ini)`, `(scm sxml)`,
  `(scm data io)`.
