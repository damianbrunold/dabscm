## Overview

`(scm system)` is the interface to the operating system: running external
programs (capturing their output, or talking to them through pipes, also as
pipelines), environment variables, process inspection and control, signal
handlers, simple option parsing, and parallel execution.

## Common uses

Run external commands:

```scheme
(import (scm system))

(run "ls" "-l")                           ;; run a program
(run-program/capture (list "echo" "hi"))  ;; run, capturing stdout
(sh "date" "+%Y")                         ;; => "2026\n"  (stdout as a string)
```

Pipes to a running program, its output line by line, and pipelines (`|`
without a shell):

```scheme
(define p (start-program '("sort") '((stdin pipe) (stdout pipe))))
(write-string "pear\napple\n" (process-stdin p))
(close-port (process-stdin p))
(read-line (process-stdout p))                    ;; => "apple"
(process-wait p)                                  ;; => 0

(call-with-process-lines '("journalctl" "-f")
  (lambda (line) (display line) (newline)))

(run-pipeline '(("ls" "/etc") ("grep" "conf") ("wc" "-l")))  ;; => (0 0 0)
```

Environment and processes:

```scheme
(get-environment-variable "HOME")
(env-list)            ;; all environment variables
(ps)                  ;; process list
```

Signals, for daemons and services: TERM stops, HUP reloads.
`set-signal-handler!` runs a procedure on a thread of its own, and `kill`
sends a signal by name:

```scheme
(set-signal-handler! 'hup (lambda (sig) (reload-config!)))
(set-signal-handler! 'term (lambda (sig) (save-state!) (exit 0)))
(kill (current-pid) 'hup)
```

A program that sets up the terminal (raw mode, the alternate screen) puts it
in order before Ctrl+Z stops it, and sets it up again after `fg`:

```scheme
(set-signal-handler! 'tstp
  (lambda (sig)
    (leave-screen!)
    (suspend-program)          ;; stops here; goes on after fg
    (enter-screen!)))
```

In raw mode Ctrl+Z arrives as a key: the program then calls the same procedure
when it reads it.

`run-parallel` maps a procedure over inputs using threads:

```scheme
(run-parallel (lambda (x) (* x x)) '(1 2 3 4))   ;; => (1 4 9 16)
```

`getopt` parses command-line option lists; see also the higher-level
`(scm args)`.
