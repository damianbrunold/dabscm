# `(scm deb webapp)`

The former name of (scm webapp package), for existing package-deb.scm scripts

## Exports

### `package-webapp-deb`

```
Syntax: (package-webapp-deb spec [option ...])
Library: (scm deb webapp)
Description: Builds the Debian package of a web application and returns its
  path: package-webapp of (scm webapp package), which describes spec and the
  options, for the one format.
Example:
  (package-webapp-deb
    '((pkg . "myapp") (summary . "My app") (description "My app.")
      (services "myapp.service") (timers "myapp-health.timer"))
    '(out . "dist"))
```

### `webapp-deb-main`

```
Syntax: (webapp-deb-main spec args)
Library: (scm deb webapp)
Description: The former name of webapp-package-main in (scm webapp package):
  the command line of an app's package script. Builds a Debian package
  unless args say otherwise.
Example:
  (webapp-deb-main '((pkg . "myapp") ...) (cdr (command-line)))
```

### `webapp-deb-version`

```
Syntax: (webapp-deb-version epoch hash dirty?)
Library: (scm deb webapp)
Description: The former name of webapp-package-version in (scm webapp
  package).
Example:
  (webapp-deb-version 1792241802 "1056360d" #f) => "2026.10.17.125642+g1056360d"
```

### `webapp-default-config`

```
Syntax: (webapp-default-config example-text pkg settings)
Library: (scm webapp package)
Description: The config a package installs as /etc/<pkg>/config.scm:
  example-text (the app's config.example.scm) with a header comment and
  every (define name value) listed in settings, an alist of
  (name . value-source), replaced by (define name value-source). Each
  name must have a single-line define in the example; an error otherwise,
  so a renamed setting cannot silently keep its development value.
Example:
  (webapp-default-config text "myapp"
    '(("files-dir" . "\"/var/lib/myapp/files\"")
      ("secure-cookies?" . "#t")))
```

