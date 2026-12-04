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
