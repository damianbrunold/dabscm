(define-library (scm help)
  (import (scheme base)
          (scheme eval))
  (export help-command)
  (begin

    ;; ================================================================
    ;; (scm help) — what `scm --help` prints: the one text for the Java,
    ;; C# and native implementations. A new command or option belongs here.
    ;; ================================================================

    (define usage
      "Usage: scm [options]                     start a REPL
       scm [options] <file.scm> [args]   run a script
       scm -e|-b|-f '<code>'             evaluate code and print its value
       scm <command> [args]              run one of the commands below

Commands (a script file of the same name takes precedence):
  fmt <path> ...            format source files in place; --check, --diff
  lint <path> ...           report problems in source files; --list-rules
  new-app <starter> <dir>   make a new application from a starter
  install <package> ...     install packages of Scheme libraries
  update [<package> ...]    update installed packages
  remove <package> ...      remove packages
  pkg <subcommand>          list, search, info, outdated, verify, repo, and
                            for publishers keygen, build, publish, withdraw,
                            refresh
  help [<command>]          this text, or the help of a command

Evaluating code (without code: a REPL with the same libraries):
  -e '<code>'       with (scheme base) and (scheme write) imported
  -b '<code>'       with nothing imported
  -f '<code>'       with everything the REPL has imported

Options:
  --sysadmin        start with the libraries for system administration
  --strict          importing two different things with the same name is an
                    error (not in dabscm native)
  --geiser          talk to the Emacs mode Geiser
  -v, --version     print the version
  -h, --help        print this text

Environment variables:
  SCM_PACKAGE_PATH  more directories with installed packages' libraries
  SCM_PACKAGE_URL   a mirror of the default package repository,
                    or a directory with a copy of it
  SCM_FONT_PATH     directories and zip files with fonts, for (scm fonts)

In the REPL, (doc car) shows the documentation of a procedure (not in dabscm
native).
")

    ;; command -> (library procedure)
    (define commands
      '(("fmt" (scm source format) fmt-command)
        ("lint" (scm source lint) lint-command)
        ("new-app" (scm scaffold) new-app-command)
        ("install" (scm package) install-command)
        ("update" (scm package) update-command)
        ("remove" (scm package) remove-command)
        ("pkg" (scm package) pkg-command)))

    (define (help-command args)
      "Syntax: (help-command args)
Library: (scm help)
Description: Runs `scm help` (also `scm --help` and `scm -h`) with the list
  of argument strings args and returns the exit code: prints the commands and
  options of scm, or the help of the command args names.
Example:
  (help-command '(\"fmt\")) => 0"
      (let ((command (and (pair? args) (assoc (car args) commands))))
        (cond ((or (null? args) (member (car args) '("help" "--help" "-h")))
               (write-string usage)
               0)
              ;; the library is loaded only when it is asked for
              (command ((eval (list-ref command 2)
                              (environment (list-ref command 1)))
                        '("--help")))
              (else (let ((err (current-error-port)))
                      (write-string "scm help: there is no command " err)
                      (write-string (car args) err)
                      (write-string "; scm --help lists them\n" err)
                      2)))))))
