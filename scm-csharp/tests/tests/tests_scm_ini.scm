;; Tests for (scm ini): INI files, .env files and Java .properties. The
;; .properties cases were compared with java.util.Properties.

(import (scheme base)
        (scheme file)
        (scheme process-context)
        (scm ini)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm ini")

;; --- INI -------------------------------------------------------------------------

(test-equal '(("db" ("host" . "localhost") ("port" . "5432")))
            (ini-parse "[db]\nhost = localhost\nport=5432\n"))
(test-equal '() (ini-parse ""))
(test-equal '(("" ("a" . "1"))) (ini-parse "; only\na=1\n"))

(define sample
  (string-append "top=1\n" "; a comment\n" "# another\n" "[core]\n"
                 "\tbare = false\n" "\tautocrlf = input\n"
                 "[remote \"origin\"]\n" "\turl = git@example.com:x.git\n"
                 "[mysqld]\n" "skip-name-resolve\n"
                 "name = \"quoted value\"\n" "single = 'it'\n"
                 "multi = first\n" "   second\n" "   third\n"
                 "k: v ; not a comment\n" "url = http://x:80/a=b\n" "[db]\n"
                 "host=one\n" "[db]\n" "host=two\r\n" "port=1\n"))
(define ini (ini-parse sample))

(test-equal '("" "core" "remote \"origin\"" "mysqld" "db") (map car ini))
(test-equal "1" (ini-ref ini "" "top"))
;; indented keys (git config) are keys, not continuations
(test-equal '(("bare" . "false") ("autocrlf" . "input"))
            (cdr (assoc "core" ini)))
(test-equal "git@example.com:x.git" (ini-ref ini "remote \"origin\"" "url"))
(test-equal #t (ini-ref ini "mysqld" "skip-name-resolve"))
(test-equal "quoted value" (ini-ref ini "mysqld" "name"))
(test-equal "it" (ini-ref ini "mysqld" "single"))
(test-equal "first\nsecond\nthird" (ini-ref ini "mysqld" "multi"))
(test-equal "v ; not a comment" (ini-ref ini "mysqld" "k"))
(test-equal "http://x:80/a=b" (ini-ref ini "mysqld" "url"))
;; a section that comes again is merged, the later value wins
(test-equal '(("host" . "two") ("port" . "1")) (cdr (assoc "db" ini)))
(test-equal #f (ini-ref ini "db" "user"))
(test-equal "none" (ini-ref ini "nope" "x" "none"))

(test-equal '(("a" ("k" . "v") ("other" . "x")))
            (ini-parse "[A]\nK = v ; comment\nOther=x # too\n"
                       '((inline-comments . #t) (case . lower))))
(test-error (ini-parse "[broken\nx=1\n"))
(test-error (ini-parse "[s]\n= value\n"))

;; writing
(test-equal "x = 1\n\n[db]\nhost = localhost\nport = 5432\nflag\n"
            (ini->string '(("db"
                            ("host" . "localhost")
                            ("port" . 5432)
                            ("flag" . #t))
                           ("" ("x" . "1")))))
(test-equal "[s]\nsp = \" lead\"\nempty = \"\"\nq = \"'x'\"\nml = a\n    b\n"
            (ini->string '(("s"
                            ("sp" . " lead")
                            ("empty" . "")
                            ("q" . "'x'")
                            ("ml" . "a\nb")))))
(let
    ((data '(("" ("a" . "1"))
             ("s"
              ("sp" . " lead")
              ("empty" . "")
              ("ml" . "a\nb")
              ("flag" . #t)
              ("url" . "http://x:80/a=b")))))
  (test-equal data (ini-parse (ini->string data))))
(test-error (ini->string '(("s" ("bad=key" . "v")))))
(test-error (ini->string '(("s" ("k" . #(1))))))
(test-error (ini->string '(("bad]" ("k" . "v")))))

;; editing in place
(define conf
  "; the database\n[db]\nport = 5432 ; old\nuser = app\n\n[web]\nport=80\n")
(test-equal
 "; the database\n[db]\nport = 6543\nuser = app\n\n[web]\nport=80\n"
 (ini-update conf "db" "port" 6543))
(test-equal
 "; the database\n[db]\nport = 5432 ; old\nuser = app\nhost = h\n\n[web]\nport=80\n"
 (ini-update conf "db" "host" "h"))
(test-equal "; the database\n[db]\nuser = app\n\n[web]\nport=80\n"
            (ini-update conf "db" "port" #f))
(test-equal (string-append conf "\n[cache]\nsize = 10\n")
            (ini-update conf "cache" "size" "10"))
(test-equal "x=1\ny = 2\n[db]\np = 1\n"
            (ini-update "x=1\n[db]\np = 1\n" "" "y" "2"))
(test-equal "[s]\nk = new\nz = 1\n"
            (ini-update "[s]\nk = a\n  b\nz = 1\n" "s" "k" "new"))
(test-equal "[s]\n\tk = new\n" (ini-update "[s]\n\tk = old\n" "s" "k" "new"))
(test-equal "[s]\n\tk = old\n\tn = 1\n"
            (ini-update "[s]\n\tk = old\n" "s" "n" "1"))
(test-equal conf (ini-update conf "db" "missing" #f))

(let ((path "tests-scm-ini.tmp"))
  (ini-write-file path '(("server" ("port" . "8080"))))
  (test-equal "8080" (ini-ref (ini-read-file path) "server" "port"))
  (delete-file path))

;; --- .env -------------------------------------------------------------------------

(define env
  (dotenv-parse (string-append "# settings\n" "export HOST=db\n"
                               "URL=\"postgres://${HOST}/app\"\n"
                               "RAW='a $HOST \\n'\n" "EMPTY=\n"
                               "SPACED = padded value  \n" "X=1 # comment\n"
                               "Y=a#b\n" "ML=\"line1\nline2\"\n"
                               "E=\"tab\\there \\\"q\\\"\"\n"
                               "D=${DABSCM_TEST_MISSING:-fallback}\n"
                               "P=$HOST-x\n" "L=\\$HOST\n" "export=word\n")))

(test-equal '("HOST" "URL" "RAW" "EMPTY" "SPACED" "X" "Y" "ML" "E" "D" "P" "L"
              "export")
            (map car env))
(test-equal "postgres://db/app" (cdr (assoc "URL" env)))
(test-equal "a $HOST \\n" (cdr (assoc "RAW" env)))
(test-equal "" (cdr (assoc "EMPTY" env)))
(test-equal "padded value" (cdr (assoc "SPACED" env)))
(test-equal "1" (cdr (assoc "X" env)))
(test-equal "a#b" (cdr (assoc "Y" env)))
(test-equal "line1\nline2" (cdr (assoc "ML" env)))
(test-equal "tab\there \"q\"" (cdr (assoc "E" env)))
(test-equal "fallback" (cdr (assoc "D" env)))
(test-equal "db-x" (cdr (assoc "P" env)))
(test-equal "$HOST" (cdr (assoc "L" env)))
(test-equal "word" (cdr (assoc "export" env)))
(test-error (dotenv-parse "NOEQUALS\n"))
(test-error (dotenv-parse "A=\"open\n"))

;; the environment wins over the file
(test-equal "db" (dotenv-ref env "HOST"))
(when (get-environment-variable "PATH")
  (test-equal (get-environment-variable "PATH")
              (dotenv-ref '(("PATH" . "x")) "PATH")))
(test-equal "d" (dotenv-ref env "DABSCM_TEST_MISSING" "d"))
(test-equal '() (dotenv-read-file "no-such-file.env"))

;; --- .properties --------------------------------------------------------------------

(define props
  (properties-parse (string-append "# app\n" "! also a comment\n"
                                   "greeting = Hello,\\\n" "   World\n"
                                   "path=C\\:\\\\tmp\n"
                                   "key\\ with\\ space value here\n"
                                   "u=\\u00e9t\\u00e9\n" "empty\n" "last=1\n"
                                   "last=2\n" "  indented.key   :   v1  \n"
                                   "odd=a\\\\\\\n" "even=b\\\\\n"
                                   "colon:x=y\n" "tab\tsep\n" "eq==x\n"
                                   "slash=a\\b\\q\n")))

;; as java.util.Properties reads them
(test-equal '(("greeting" . "Hello,World")
              ("path" . "C:\\tmp")
              ("key with space" . "value here")
              ("u" . "été")
              ("empty" . "")
              ("last" . "2")
              ("indented.key" . "v1  ")
              ("odd" . "a\\even=b\\")
              ("colon" . "x=y")
              ("tab" . "sep")
              ("eq" . "=x")
              ("slash" . "abq"))
            props)
(test-error (properties-parse "u=\\u00zz\n"))

(define written
  '(("a.b" . "x=1")
    ("msg" . "two\nlines")
    ("k y" . " lead")
    ("é" . "ü")
    ("#h" . "!x")
    ("tab\tkey" . "v:1")
    ("back\\slash" . "c:\\dir\\")
    ("trail" . "t ")))
(test-equal "a.b=x\\=1\nmsg=two\\nlines\n"
            (properties->string (list (car written) (cadr written))))
(test-equal written (properties-parse (properties->string written)))
(test-error (properties->string '(("k" . 1))))

(test-end "scm ini")
