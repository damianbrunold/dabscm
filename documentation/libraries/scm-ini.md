# `(scm ini)`

INI, .env and Java .properties files — reading, writing, editing in place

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


## Exports

### `dotenv-parse`

```
Syntax: (dotenv-parse string)
Library: (scm ini)
Description: Reads a .env file's text into an alist of (name . value), as
  Docker Compose and the dotenv libraries do: NAME=value lines, an optional
  export in front, # comments (also after white space in unquoted
  values), 'single quotes' taken literally, "double quotes" with \n,
  \t, \" and \\ and over several lines, and ${NAME} or $NAME in
  unquoted and double-quoted values replaced by an earlier value or the
  environment's.
Example:
  (dotenv-parse "export HOST=db\nURL=\"postgres://${HOST}/app\"\n")
    => (("HOST" . "db") ("URL" . "postgres://db/app"))
```

### `dotenv-read-file`

```
Syntax: (dotenv-read-file path)
Library: (scm ini)
Description: Reads the .env file at path, as dotenv-parse does; '() if it
  does not exist, as a missing .env usually means none.
Example:
  (dotenv-ref (dotenv-read-file ".env") "DATABASE_URL")
```

### `dotenv-ref`

```
Syntax: (dotenv-ref env name [default])
Library: (scm ini)
Description: Returns the value of name: from the process environment if it
  is set there (so that the environment overrides the .env file, as usual),
  else from env, the alist of dotenv-parse or dotenv-read-file, else
  default (#f). Programs started with start-program get env with
  (env ,env) in their options.
Example:
  (dotenv-ref (dotenv-read-file ".env") "PORT" "8080")
```

### `ini->string`

```
Syntax: (ini->string ini)
Library: (scm ini)
Description: Returns ini, an alist of sections as ini-parse makes it, as
  INI text: the section "" first without a header, a blank line between
  sections. Values that would not read back the same are quoted; values
  with line breaks become indented continuation lines.
Example:
  (ini->string '(("db" ("host" . "localhost") ("port" . 5432))))
    => "[db]\nhost = localhost\nport = 5432\n"
```

### `ini-parse`

```
Syntax: (ini-parse string [options])
Library: (scm ini)
Description: Reads INI text into an alist of sections, each (name (key .
  value) ...), in the order of the file; keys before the first [section]
  are in the section "". Lines are key = value or key: value; a key
  alone has the value #t (as in my.cnf). Values are trimmed and lose
  surrounding quotes; a line indented more than its key continues the
  value (joined with a newline). Lines starting with ; or # are comments. A section or
  key that comes again is merged, the later value winning. options:
  (inline-comments . #t) also cuts ; or # after white space in values,
  (case . lower) makes section names and keys lower case.
Example:
  (ini-parse "[db]\nhost = localhost\nport=5432\n")
    => (("db" ("host" . "localhost") ("port" . "5432")))
```

### `ini-read-file`

```
Syntax: (ini-read-file path [options])
Library: (scm ini)
Description: Reads the INI file at path, as ini-parse does.
Example:
  (ini-ref (ini-read-file "/etc/app.ini") "db" "host")
```

### `ini-ref`

```
Syntax: (ini-ref ini section key [default])
Library: (scm ini)
Description: Returns the value of key in section of a parsed INI file, or
  default (#f) when there is none.
Example:
  (ini-ref (ini-parse "[db]\nport=5432") "db" "port")  => "5432"
```

### `ini-update`

```
Syntax: (ini-update text section key value)
Library: (scm ini)
Description: Returns the INI text with key in section set to value (a
  string, a number, or #t for a key without value), keeping everything
  else as it is: comments, order, spacing. A missing key is added after
  the section's last entry, a missing section at the end. value #f
  removes the key. For editing configuration files that people also edit.
Example:
  (ini-update "; the database\n[db]\nport = 5432\n" "db" "port" 6543)
    => "; the database\n[db]\nport = 6543\n"
```

### `ini-write-file`

```
Syntax: (ini-write-file path ini)
Library: (scm ini)
Description: Writes ini as INI text (see ini->string) to the file at path.
Example:
  (ini-write-file "app.ini" '(("server" ("port" . "8080"))))
```

### `properties->string`

```
Syntax: (properties->string alist)
Library: (scm ini)
Description: Returns alist of (key . value) strings as .properties text,
  one key=value per line, escaped so that it reads back the same. The text
  is meant to be written as UTF-8, as Java 9 and later read it.
Example:
  (properties->string '(("a.b" . "x=1") ("msg" . "two\nlines")))
    => "a.b=x\\=1\nmsg=two\\nlines\n"
```

### `properties-parse`

```
Syntax: (properties-parse string)
Library: (scm ini)
Description: Reads Java .properties text into an alist of (key . value):
  key = value, key: value or key value; # and ! comments; a line ending
  in an odd number of backslashes continues on the next line (its leading
  white space dropped); escapes \t \n \r \f \uXXXX and \ before any other
  character (\= \: \  \\). A key that comes again keeps the last value.
Example:
  (properties-parse "# app\ngreeting = Hello,\\\n   World\npath=C\\:\\\\tmp\n")
    => (("greeting" . "Hello,World") ("path" . "C:\\tmp"))
```

### `properties-read-file`

```
Syntax: (properties-read-file path)
Library: (scm ini)
Description: Reads the .properties file at path (UTF-8), as
  properties-parse does.
Example:
  (cdr (assoc "server.port" (properties-read-file "application.properties")))
```

