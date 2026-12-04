;; Tests for (scm yaml).

(import (scheme base)
        (scheme inexact)
        (scm test)
        (scm yaml))

(test-runner-factory scm-test-runner)
(test-begin "scm yaml")

(define (lines . ls)
  (apply string-append (map (lambda (l) (string-append l "\n")) ls)))

;; --- scalars ----------------------------------------------------------------

(test-equal '(("a" . 1) ("b" . -2) ("c" . 31) ("d" . 8) ("e" . 7))
            (yaml-parse (lines "a: 1" "b: -2" "c: 0x1F" "d: 0o10" "e: 007")))
(test-equal '(("a" . 1.5) ("b" . 1500.0) ("c" . -0.5) ("d" . 2.0))
            (yaml-parse (lines "a: 1.5" "b: 1.5e3" "c: -.5" "d: 2.")))
(let ((v (yaml-parse (lines "a: .inf" "b: -.Inf" "c: .nan"))))
  (test-assert (infinite? (yaml-ref v "a")))
  (test-assert (< (yaml-ref v "b") 0))
  (test-assert (nan? (yaml-ref v "c"))))
(test-equal '(("t" . #t) ("f" . #f) ("n" . null) ("e" . null) ("x" . null))
            (yaml-parse (lines "t: true" "f: False" "n: ~" "e:" "x: null")))
;; YAML 1.1 values stay strings in 1.2
(test-equal '(("on" . "yes") ("y" . "off") ("p" . "80:80"))
            (yaml-parse (lines "on: yes" "y: off" "p: 80:80")))
(test-equal '(("s" . "123")
              ("i" . 42)
              ("f" . 3.0)
              ("b" . #t)
              ("n" . null)
              ("q" . "1.5"))
            (yaml-parse (lines "s: !!str 123" "i: !!int \"42\"" "f: !!float 3"
                               "b: !!bool true" "n: !!null ''" "q: '1.5'")))
(test-error (yaml-parse "a: !!int abc"))
;; other tags are dropped
(test-equal '(("ref" . "bucket")) (yaml-parse "ref: !Ref bucket\n"))

(test-equal "it's \"quoted\""
            (yaml-ref (yaml-parse "a: 'it''s \"quoted\"'\n") "a"))
(test-equal (string-append "tab\there é "
                           (utf8->string (bytevector #xF0 #x9F #x98 #x80))
                           " \\ /")
            (yaml-ref (yaml-parse
                       "a: \"tab\\there \\u00e9 \\U0001F600 \\\\ \\/\"\n")
                      "a"))
(test-equal (string (integer->char 0) (integer->char 7) (integer->char #xA0))
            (yaml-parse "\"\\0\\a\\_\"\n"))
;; quoted scalars fold: a line break is a space, an empty line a line break
(test-equal "one two\nthree" (yaml-parse "\"one\n  two\n\n  three\"\n"))
(test-equal "one two" (yaml-parse "'one  \n  two'\n"))
(test-equal "onetwo" (yaml-parse "\"one\\\n  two\"\n"))
(test-equal "tab\t two" (yaml-parse "\"tab\\t  \n  two\"\n"))
;; plain scalars over several lines
(test-equal "plain text continued\npara"
            (yaml-parse (lines "plain text" "  continued" "" "  para")))
(test-equal '(("url" . "http://example.com:8080/x#y")
              ("c" . "a#b")
              ("d" . "a"))
            (yaml-parse (lines "url: http://example.com:8080/x#y"
                               "c: a#b # comment" "d: a #b")))

;; --- block scalars ----------------------------------------------------------

(test-equal '(("lit" . "line 1\n  indented\nline 3\n") ("next" . 1))
            (yaml-parse (lines "lit: |" "  line 1" "    indented" "  line 3"
                               "next: 1")))
(test-equal "a b\nc\n"
            (yaml-ref (yaml-parse (lines "f: >" "  a" "  b" "" "  c")) "f"))
(test-equal '("x" "x\n" "x\n\n\n")
            (vector->list (yaml-parse (lines "- |-" "  x" "- |" "  x" ""
                                             "- |+" "  x" "" ""))))
(test-equal " leading\nnext\n"
            (yaml-parse (lines "--- |2" "   leading" "  next")))
(test-equal "\nfolded line\n  more\nlast\n"
            (yaml-parse (lines ">" "" " folded" " line" "   more" " last")))
(test-equal "# not a comment\n"
            (yaml-ref (yaml-parse (lines "a: |" "  # not a comment")) "a"))

;; --- collections ------------------------------------------------------------------

(test-equal '(("list" . #("a" "b")) ("map" ("k" . "v")))
            (yaml-parse (lines "list:" "- a" "- b" "map:" "  k: v")))
(test-equal #(#("a" "b") (("key" . "v") ("k2" . "v2")) "nested" null)
            (yaml-parse (lines "- - a" "  - b" "- key: v" "  k2: v2" "-"
                               "  nested" "-")))
(test-equal '(("a" . #(1 "two" #t)) ("b" ("x" . 1) ("y" . #())) ("c" . ()))
            (yaml-parse "a: [1, two, true]\nb: {x: 1, y: []}\nc: {}\n"))
(test-equal '(("a" . #(#("x" "y") (("k" . "v")))))
            (yaml-parse "a: [\n  [x, y],\n  k: v ]\n"))
(test-equal '(("json" ("k" . #(1 2)))) (yaml-parse "json: {\"k\":[1,2]}\n"))
;; explicit keys, keys that are not strings
(test-equal '(("complex" . "v") (1 . "one") (#t . "yes"))
            (yaml-parse (lines "? complex" ": v" "1: one" "true: yes")))
;; a duplicate key: the last value
(test-equal '(("a" . 2) ("b" . 1)) (yaml-parse (lines "a: 1" "b: 1" "a: 2")))
(test-equal 'null (yaml-parse ""))
(test-equal 'null (yaml-parse "# only a comment\n"))

;; --- anchors, aliases, merge keys -------------------------------------------------

(let
    ((v (yaml-parse (lines "base: &b {x: 1, y: 2}" "copy: *b"
                           "list: &l [1, 2]" "again: *l"))))
  (test-eq (yaml-ref v "base") (yaml-ref v "copy"))
  (test-equal #(1 2) (yaml-ref v "again")))
(test-equal '(("defaults" ("restart" . "always") ("tz" . "UTC"))
              ("web"
               ("restart" . "always")
               ("tz" . "UTC")
               ("image" . "nginx"))
              ;; the merged entries come where << is
              ("db" ("restart" . "no") ("tz" . "UTC")))
            (yaml-parse (lines "defaults: &d" "  restart: always" "  tz: UTC"
                               "web:" "  <<: *d" "  image: nginx" "db:"
                               "  restart: \"no\"" "  <<: *d")))
(test-equal '(("a" . 1) ("b" . 2))
            (yaml-ref (yaml-parse (lines "x: &x {a: 1}" "y: &y {b: 2, a: 3}"
                                         "m:" "  <<: [*x, *y]"))
                      "m"))
(test-error (yaml-parse "a: *missing\n"))

;; --- documents ----------------------------------------------------------------------

(test-equal '((("a" . 1)) (("b" . 2)) "text" null)
            (yaml-parse-all (lines "%YAML 1.2" "---" "a: 1" "---" "b: 2" "..."
                                   "--- text" "---")))
(test-equal '(("a" . 1)) (yaml-parse (lines "a: 1" "---" "b: 2")))
(test-equal '() (yaml-parse-all ""))
;; a tag of another kind is dropped
(test-equal '(("k" . "x"))
            (yaml-parse (lines "%TAG !e! tag:example.com,2000:app/" "---"
                               "k: !e!foo x")))
(test-equal "\r-free"
            (yaml-ref (yaml-parse "a: \"\\r-free\"\r\nb: 1\r\n") "a"))

;; --- errors --------------------------------------------------------------------------

(test-error (yaml-parse "key: - a\n"))
(test-error (yaml-parse "a: b: c\n"))
(test-error (yaml-parse "[a, , b]\n"))
(test-error (yaml-parse "a:\n\tb: 1\n"))
(test-error (yaml-parse "a: 'unterminated\n"))
(test-error (yaml-parse "a:\n  b: 1\n c: 2\n"))
(test-error (yaml-parse "--- a\n... more\n"))
(test-equal "yaml: line 2, column 5: a mapping cannot start on this line"
            (guard (e ((error-object? e) (error-object-message e)))
              (yaml-parse "ok: 1\nb: c: d\n")))

;; --- reading from ports ---------------------------------------------------------------

(test-equal '(("a" . 1)) (yaml-read (open-input-string "a: 1\n")))
(test-equal '(1 2) (yaml-read-all (open-input-string "--- 1\n--- 2\n")))
(test-equal 1 (yaml-ref '(("a" . 1)) "a"))
(test-equal 'none (yaml-ref '(("a" . 1)) "b" 'none))
(test-equal #f (yaml-ref #(1) "a"))
(test-assert (yaml-null? (yaml-parse "~")))
(test-assert (not (yaml-null? "null")))

;; --- writing ---------------------------------------------------------------------------

(test-equal (lines "name: web" "ports:" "  - 80" "  - 443")
            (yaml->string '(("name" . "web") ("ports" . #(80 443)))))
(test-equal (lines "- a: 1" "  b:" "    - x" "- - 1" "  - 2" "- {}" "- []")
            (yaml->string (vector '(("a" . 1) ("b" . #("x")))
                                  #(1 2)
                                  '()
                                  #())))
;; strings that would read as something else are quoted, also for YAML 1.1
(test-equal (lines "a: \"123\"" "b: \"true\"" "c: \"yes\"" "d: \"80:80\""
                   "e: \"\"" "f: \"- x\"" "g: \"a: b\"" "h: \"2024-01-02\""
                   "i: plain text")
            (yaml->string '(("a" . "123")
                            ("b" . "true")
                            ("c" . "yes")
                            ("d" . "80:80")
                            ("e" . "")
                            ("f" . "- x")
                            ("g" . "a: b")
                            ("h" . "2024-01-02")
                            ("i" . "plain text"))))
;; n alone is false in YAML 1.1: quoted
(test-equal (lines "\"n\": null" "t: true" "x: 1.5" "i: .inf" "s: sym")
            (yaml->string (list (cons "n" 'null)
                                (cons "t" #t)
                                (cons "x" 1.5)
                                (cons "i" (/ 1.0 0.0))
                                (cons "s" 'sym))))
(test-equal (lines "text: |" "  line 1" "    indented" "keep: |+" "  x" "" ""
                   "strip: |-" "  a" "  b")
            (yaml->string '(("text" . "line 1\n  indented\n")
                            ("keep" . "x\n\n\n")
                            ("strip" . "a\nb"))))
(test-equal "\"tab\\there\"\n" (yaml->string "tab\there"))
(test-equal "42\n" (yaml->string 42))
(test-equal "{}\n" (yaml->string '()))
(test-equal (lines "---" "a: 1" "---" "- 2")
            (yaml-documents->string '((("a" . 1)) #(2))))
(test-error (yaml->string (list (cons #(1) 2))))

;; what is written reads back the same
(define samples
  (list '(("name" . "CI")
          ("on" ("push" ("branches" . #("main"))))
          ("jobs"
           ("build"
            ("steps"
             .
             #((("uses" . "actions/checkout@v4"))
               (("run" . "make\nmake test\n")))))))
        (vector "a" 1 2.5 #t #f
                'null
                "multi\nline"
                " lead"
                "trail "
                "#hash"
                "x: y"
                "é ü 😀"
                ""
                "-"
                "--- x"
                "%TAG"
                "@at"
                "`tick`"
                "'q'"
                "\"dq\""
                "a\tb")
        '((1 . "int key") (#t . "bool key") ("" . "empty key") ("k" . ()))
        "  indented first\nsecond\n"))
(for-each (lambda (v) (test-equal v (yaml-parse (yaml->string v)))) samples)

(test-end "scm yaml")
