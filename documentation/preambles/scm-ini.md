## Overview

`(scm ini)` reads and writes the small configuration formats that are not
JSON, YAML or TOML: INI files (with `[sections]`, as in `my.cnf`, `php.ini`,
systemd-style tools or git's config), `.env` files (Docker Compose, the
dotenv libraries) and Java `.properties` files. Values are strings, and a
file reads into an alist in the order of the file.

## INI

```scheme
(import (scm ini))

(define conf (ini-parse "[db]\nhost = localhost\nport=5432\n"))
conf                              ;; => (("db" ("host" . "localhost") ("port" . "5432")))
(ini-ref conf "db" "port")        ;; => "5432"
(ini->string '(("db" ("host" . "localhost") ("port" . 5432))))
;; => "[db]\nhost = localhost\nport = 5432\n"
```

Keys before the first section are in the section `""`; a key alone has
the value `#t`; a line indented more than its key continues the value.
`ini-update` changes one value in the text and keeps everything else,
comments and order included, for files that people also edit:

```scheme
(ini-update "; the database\n[db]\nport = 5432\n" "db" "port" 6543)
;; => "; the database\n[db]\nport = 6543\n"
```

## .env

```scheme
(define env (dotenv-parse "export HOST=db\nURL=\"postgres://${HOST}/app\"\n"))
env                               ;; => (("HOST" . "db") ("URL" . "postgres://db/app"))
(dotenv-ref env "URL")            ;; => "postgres://db/app"
```

`dotenv-ref` looks in the process environment first, so a variable set
there overrides the file, as usual. Programs can be started with the
values through `start-program`'s `env` option.

## .properties

```scheme
(properties-parse "greeting = Hello,\\\n  World\npath=C\\:\\\\tmp\n")
;; => (("greeting" . "Hello,World") ("path" . "C:\\tmp"))
(properties->string '(("a.b" . "x=1")))   ;; => "a.b=x\\=1\n"
```

The rules are those of `java.util.Properties`: separators `=`, `:` or
white space, `#` and `!` comments, backslash continuation and escapes,
`\uXXXX`.
