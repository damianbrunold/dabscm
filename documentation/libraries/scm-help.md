# `(scm help)`

What scm --help prints

## Exports

### `help-command`

```
Syntax: (help-command args)
Library: (scm help)
Description: Runs `scm help` (also `scm --help` and `scm -h`) with the list
  of argument strings args and returns the exit code: prints the commands and
  options of scm, or the help of the command args names.
Example:
  (help-command '("fmt")) => 0
```

