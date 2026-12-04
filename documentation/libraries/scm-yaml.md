# `(scm yaml)`

YAML 1.2 reading and writing — mappings as alists, anchors, merge keys, documents

## Overview

`(scm yaml)` reads and writes YAML 1.2, the format of Docker Compose,
Kubernetes, CI pipelines (GitHub Actions, GitLab CI) and Ansible. It maps YAML
to the same Scheme data as `(scm json simple)`, so code that walks JSON also
walks YAML.

## Data mapping

- **mapping**: alist `((key . value) ...)`, order preserved; `'()` is `{}`
- **sequence**: vector `#(v ...)`
- **string**: string
- **integer**: exact integer (also `0x1F` and `0o17`)
- **float**: inexact real (also `.inf`, `-.inf` and `.nan`)
- **true / false**: `#t` / `#f`
- **null** (`null`, `~` or an empty value): the symbol `null` (test it with
  `yaml-null?`)

Keys are usually strings. A key such as `1` or `true` is the number or
boolean it reads as. Plain values follow the YAML 1.2 core schema, so `yes`,
`no`, `on` and `off` stay strings: in YAML 1.1 they were booleans.

## Reading

```scheme
(import (scm yaml))

(yaml-parse "name: web\nports: [80, 443]\ndebug: false\n")
;; => (("name" . "web") ("ports" . #(80 443)) ("debug" . #f))

(define compose (call-with-input-file "docker-compose.yml" yaml-read))
(yaml-ref (yaml-ref compose "services") "web")

(yaml-parse-all "kind: Service\n---\nkind: Deployment\n")
;; => ((("kind" . "Service")) (("kind" . "Deployment")))
```

The reader supports the whole syntax:

- block and flow collections
- plain, single-quoted and double-quoted scalars, with all escapes
- literal (`|`) and folded (`>`) block scalars, with chomping and
  indentation indicators
- comments
- documents (`---`, `...`) and directives
- anchors and aliases (an alias is the anchored value itself)
- the merge key `<<`, which Compose and CI files use for shared defaults

Tags of the core schema (`!!str`, `!!int`, `!!float`, `!!bool`, `!!null`)
convert values. Other tags, such as CloudFormation's `!Ref`, are dropped and
the value is kept. Errors name the line and the column:

```scheme
(yaml-parse "ok: 1\nb: c: d\n")
;; error: yaml: line 2, column 5: a mapping cannot start on this line
```

## Writing

`yaml->string` and `yaml-write` write block style, with two spaces of
indentation:

```scheme
(yaml->string '(("name" . "build") ("version" . "1.10")
                ("steps" . #("checkout" "test"))
                ("run" . "make\nmake test\n")))
;; => "name: build\nversion: \"1.10\"\nsteps:\n  - checkout\n  - test\nrun: |\n  make\n  make test\n"
```

- Strings are written plain when that reads back as the same string, also
  for YAML 1.1 readers: `"1.10"`, `"yes"`, `"80:80"` and dates are quoted.
- Text with line breaks becomes a literal block.
- Lists of pairs (alists) are mappings. Vectors, and other lists, are
  sequences.
- `yaml-documents->string` writes several documents.

Anchors are not written: shared values are written again where they occur.


## Exports

### `yaml->string`

```
Syntax: (yaml->string value)
Library: (scm yaml)
Description: value as a YAML document in block style. Alists (lists of
  pairs) are mappings, '() the empty mapping {}, vectors (and other
  lists) sequences; strings are plain where that reads back as the same
  string, else double-quoted, and text with line breaks is a literal
  block (|); numbers, #t, #f and the symbol null are themselves, other
  symbols and characters strings. Keys must be scalars.
Example:
  (yaml->string '(("name" . "web") ("ports" . #(80 443))))
    => "name: web\nports:\n  - 80\n  - 443\n"
```

### `yaml-documents->string`

```
Syntax: (yaml-documents->string list)
Library: (scm yaml)
Description: The values of list as a YAML stream of documents, each
  starting with a --- line (see yaml->string).
Example:
  (yaml-documents->string '((("a" . 1)) (("b" . 2))))
    => "---\na: 1\n---\nb: 2\n"
```

### `yaml-null?`

```
Syntax: (yaml-null? x)
Library: (scm yaml)
Description: True if x is the YAML null value, the symbol null.
Example: (yaml-null? (yaml-parse "~")) => #t
```

### `yaml-parse`

```
Syntax: (yaml-parse string)
Library: (scm yaml)
Description: The value of the (first) YAML document in string: mappings
  become alists ((key . value) ...) in their order, sequences vectors,
  strings strings, integers exact and floats inexact numbers, true and
  false #t and #f, null (also ~ and an empty value) the symbol null.
  Aliases give the anchored value itself; the merge key << adds the
  entries of other mappings. Raises an error, with line and column, for
  text that is not YAML. An empty document is null.
Example:
  (yaml-parse "name: web\nports: [80, 443]\ndebug: false\n")
    => (("name" . "web") ("ports" . #(80 443)) ("debug" . #f))
```

### `yaml-parse-all`

```
Syntax: (yaml-parse-all string)
Library: (scm yaml)
Description: The documents of the YAML stream in string, as a list of
  values (see yaml-parse); documents are separated by --- lines.
Example:
  (yaml-parse-all "a: 1\n---\nb: 2\n") => ((("a" . 1)) (("b" . 2)))
```

### `yaml-read`

```
Syntax: (yaml-read [port])
Library: (scm yaml)
Description: Reads the rest of the textual input port (by default the
  current input port) and returns its first YAML document, as
  yaml-parse does.
Example:
  (call-with-input-file "docker-compose.yml" yaml-read)
```

### `yaml-read-all`

```
Syntax: (yaml-read-all [port])
Library: (scm yaml)
Description: Reads the rest of the textual input port (by default the
  current input port) and returns all its YAML documents as a list, as
  yaml-parse-all does.
Example:
  (length (call-with-input-file "deployment.yaml" yaml-read-all)) => 3
```

### `yaml-ref`

```
Syntax: (yaml-ref obj key [default])
Library: (scm yaml)
Description: The value of key in obj, a parsed YAML mapping (an alist),
  or default (#f when not given) if obj is no mapping or has no such
  key. Keys are compared with equal?, so a key is usually a string.
Example:
  (yaml-ref (yaml-parse "port: 8080") "port") => 8080
  (yaml-ref (yaml-parse "a: 1") "b" 'none) => none
```

### `yaml-write`

```
Syntax: (yaml-write value [port])
Library: (scm yaml)
Description: Writes value as YAML (see yaml->string) to the textual
  output port, by default the current output port.
Example: (yaml-write '(("debug" . #t))) ; prints debug: true
```

