;; (scm deb webapp) — the former name of (scm webapp package), which also
;; builds RPM packages. Kept so that the package-deb.scm scripts of existing
;; applications work unchanged; new ones import (scm webapp package).

(define-library (scm deb webapp)
  (export package-webapp-deb
          webapp-deb-main
          webapp-deb-version
          webapp-default-config)
  (import (scheme base)
          (scm webapp package))
  (begin

    (define (package-webapp-deb spec . opts)
      "Syntax: (package-webapp-deb spec [option ...])
Library: (scm deb webapp)
Description: Builds the Debian package of a web application and returns its
  path: package-webapp of (scm webapp package), which describes spec and the
  options, for the one format.
Example:
  (package-webapp-deb
    '((pkg . \"myapp\") (summary . \"My app\") (description \"My app.\")
      (services \"myapp.service\") (timers \"myapp-health.timer\"))
    '(out . \"dist\"))"
      (car (apply package-webapp spec '(formats deb) opts)))

    (define (webapp-deb-main spec args)
      "Syntax: (webapp-deb-main spec args)
Library: (scm deb webapp)
Description: The former name of webapp-package-main in (scm webapp package):
  the command line of an app's package script. Builds a Debian package
  unless args say otherwise.
Example:
  (webapp-deb-main '((pkg . \"myapp\") ...) (cdr (command-line)))"
      (webapp-package-main spec args))

    (define (webapp-deb-version epoch hash dirty?)
      "Syntax: (webapp-deb-version epoch hash dirty?)
Library: (scm deb webapp)
Description: The former name of webapp-package-version in (scm webapp
  package).
Example:
  (webapp-deb-version 1792241802 \"1056360d\" #f) => \"2026.10.17.125642+g1056360d\""
      (webapp-package-version epoch hash dirty?))))
