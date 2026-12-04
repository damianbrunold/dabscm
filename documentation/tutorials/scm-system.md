---
title: (scm system) and (scm sysadmin): processes and the system
part: libraries
order: 1010
libraries: (scm system) (scm sysadmin)
summary: Running programs with or without a shell, capturing output, background processes, pipes to running programs and pipelines, environment, platform information, parallel maps, process lists, UUIDs; (scm sysadmin) as a one-import toolbox for scripts.
---
# (scm system) and (scm sysadmin): processes and the system

The [system](techniques-12-system.md) chapter shows running programs; this
one goes through the library. Tested examples avoid external programs, so
they run on every platform.

```scheme
(import (scheme base) (scm system))
```

## Running programs

| procedure | returns |
|---|---|
| `(run-program '("cmd" "arg"))` | the exit code; the program uses the terminal |
| `(run-program/capture '("cmd" "arg"))` | `(exit-code stdout stderr)`, or `#f` if it cannot start |
| `(sh "cmd" "arg")` | standard output; error if the program fails |
| `(sh-lines "cmd" "arg")` | standard output as a list of lines |
| `(run "cmd" "arg")` / `(run? ...)` | runs, returning success as a boolean (`run?`) |
| `(start-program '("cmd"))` | a process object for a program in the background |
| `(call-with-process-lines '("cmd") proc)` | the exit code, after calling `proc` with each output line |
| `(run-pipeline '(("cmd1") ("cmd2")))` | the exit codes of the pipeline, cmd1 into cmd2 |

```scheme no-test
(sh-lines "git" "branch" "--list")                ; => ("* main" "  feature")
(run-program/capture '("tr" "a-z" "A-Z") '((stdin "hello")))
; => (0 "HELLO" "")

(define p (start-program '("sleep" "30")))
(process-alive? p)                                ; => #t
(process-kill p)
(process-wait p)                                  ; => the exit status
```

Commands are lists, so no shell interprets them and file names with spaces
need no quoting. When a shell really is needed (pipes, globbing), call it
explicitly and quote arguments with `shell-quote`:

```scheme
(shell-quote "it's here")                         ;; => "'it'\\''s here'"
```

```scheme no-test
(sh "sh" "-c" (string-append "ls " (shell-quote dir) " | wc -l"))
```

## Pipes: talking to a running program

`start-program` connects the program's standard streams to pipes with
`'stdin 'pipe`, `'stdout 'pipe` and `'stderr 'pipe`. Then `process-stdin`,
`process-stdout` and `process-stderr` give the ports on our side. These are
UTF-8 text ports, or binary ports with `(binary #t)` or, for some of them,
`(binary (stdout))`.

```scheme no-test
(define p (start-program '("sort") '((stdin pipe) (stdout pipe))))
(write-string "pear\napple\n" (process-stdin p))
(close-port (process-stdin p))                    ; end of its input
(read-line (process-stdout p))                    ; => "apple"
(process-wait p)                                  ; => 0
```

Output written to `process-stdin` is buffered: flush the port when the
program should see it now. A program waits when a pipe of its own is full
and nobody reads it. When you pipe both stdout and stderr, read them on
separate threads, or send stderr along with stdout with `(stderr stdout)`.

`call-with-process-lines` reads a program's output line by line as it is
written, so a long-running program can be followed:

```scheme no-test
(call-with-process-lines '("journalctl" "-f" "-u" "nginx")
  (lambda (line)
    (when (string-contains line "error") (log-warn line))))
```

A list of commands is a pipeline, the same as `|` in a shell, without a
shell. `run-pipeline` waits and returns every exit code. `start-pipeline`
returns the process objects, so the pipeline's ends can be pipes as well:

```scheme no-test
(run-pipeline '(("ls" "/etc") ("grep" "conf") ("wc" "-l"))) ; prints; => (0 0 0)
(call-with-process-lines '(("ps" "aux") ("grep" "nginx"))
  (lambda (line) (display line) (newline)))

(define ps (start-pipeline '(("gzip" "-c") ("base64"))
                           '((stdin pipe) (stdout pipe))))
```

## Environment and platform

```scheme
(string? (get-environment-variable "PATH"))       ;; => #t
(pair? (env-list))                                ;; => #t
(and (memq (sys-platform) '(linux windows macos)) #t) ;; => #t
(> (sys-num-cpu-cores) 0)                         ;; => #t
(string? (sys-user-name))                         ;; => #t
(string? (sys-machine-name))                      ;; => #t
(string? (sys-scm-version))                       ;; => #t
(integer? (current-pid))                          ;; => #t
```

`sys-scm-technology` says which implementation runs the program (`java`,
`csharp` or `native`), handy in diagnostics; `sys-platform` is `linux`,
`windows` or `unknown`.

## Parallel work

`run-parallel` maps a procedure over a list with one thread per element and
keeps the order:

```scheme
(run-parallel (lambda (n) (* n n)) '(1 2 3 4))    ;; => (1 4 9 16)
```

It waits for every thread. If one raised, the first failing thread's own
condition is raised again, message and all:

```scheme
(guard (e ((error-object? e) (error-object-message e)))
  (run-parallel (lambda (n) (if (= n 3) (error "bad item" n) n))
                '(1 2 3 4)))                       ;; => "bad item"
```

## Signals

A program under systemd is stopped with TERM, asked to reload with HUP, and
some tools use USR1 and USR2 for their own purposes (reopen the log, dump
the state). `set-signal-handler!` gives a signal a procedure, or `'ignore`,
or `'default` back, and returns what it had before:

```scheme
(set-signal-handler! 'usr1 'ignore)               ;; => default
(set-signal-handler! 'usr1 'default)              ;; => ignore
```

The procedure gets the signal's name and runs on a thread of its own while
the program goes on, so it should do little: set a flag, reload a file,
finish and `exit`:

```scheme no-test
(define config (load-config))

(set-signal-handler! 'hup
  (lambda (sig) (set! config (load-config))))
(set-signal-handler! 'term
  (lambda (sig)
    (save-state!)
    (exit 0)))
```

`kill` sends one: `(kill pid 'hup)`; without a name it sends TERM, with
`#t` KILL. On Windows only `'int` (Ctrl+C) and `'term` (closing the
console) arrive. The HTTP server does not need any of this to stop
cleanly: `server-install-shutdown-hook` already drains it on TERM.

## Odds and ends

```scheme
(string-length (uuidgen))                         ;; => 36
(sleep 0.01)
```

`ps`, `pgrep` and `pkill` list and signal processes; `watch` runs a thunk
repeatedly with a delay; `set-interrupt-handler!` reacts to Ctrl+C, for
interactive programs that poll with `take-interrupt!`.

## (scm sysadmin): one import for scripts

`(scm sysadmin)` re-exports the procedures system scripts typically need:
files and paths (`(scm fs)`), finding (`(scm fs-find)`), text tools
(`(scm text)`), archives, remote copies (`curl`, `rsync`, `scp`, `ssh`,
`wget`), processes, dates, logging, hashing and JSON reading. One import,
and a script reads like a shell script:

```scheme no-test
(import (scheme base) (scm sysadmin))

(for-each (lambda (f)
            (log-info "cleanup" f)
            (gzip f))
          (find-file "/var/log/myapp" '(name . "*.log")
                     `(predicate . ,(lambda (p) (> (file-size p) 10000000)))))
```

`scm --sysadmin` starts a REPL with it already imported.

## Where next

- [The system](techniques-12-system.md), [concurrency](techniques-11-concurrency.md).
- Reference: `(scm system)`, `(scm sysadmin)`.
