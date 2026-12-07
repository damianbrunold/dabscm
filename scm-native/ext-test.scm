;; Native extensions (scmc --native): tests/ext/prog.scm with the extension
;; tests/ext/sample/main.zig, built for the host and run (its output against
;; the expected text), then cross-built for Windows with --link-lib,
;; --subsystem windows and --rc (the executable's subsystem is checked; it
;; is not run).
;;
;; Usage: scm scm-native/ext-test.scm [--no-windows]
(import (scheme base)
        (scheme file)
        (scheme process-context)
        (scheme write)
        (scm fs)
        (scm module)
        (scm system))

(define native-dir
  (directory-name (normalized-path (absolute-path (car (command-line))))))
(module-search-path! (cons (join-path native-dir "compiler")
                           (module-search-path)))

(import (scm native driver))

(define ext-dir (join-path native-dir "tests" "ext"))
(define build-dir (join-path native-dir "build"))
(define program (join-path ext-dir "prog.scm"))
(define extension (join-path ext-dir "sample" "main.zig"))
(define windows? (not (member "--no-windows" (cdr (command-line)))))

(define expected
  (string-append "42\n" "\"hello, Wörld!\"\n" "(\"one\" \"two\" \"three\")\n"
                 "(#t #f)\n" "type-error\n" "#t\n" "done\n" "60000\n"))

(define failures 0)

(define (report name ok? . details)
  (display name)
  (display (if ok? " ... ok" " ... FAILED"))
  (for-each (lambda (d)
              (display " ")
              (display d))
            details)
  (newline)
  (unless ok? (set! failures (+ failures 1))))

(define (try name thunk)
  (guard
      (e (else (report name #f
                       (if (error-object? e) (error-object-message e) e)
                       (if (error-object? e) (error-object-irritants e) ""))))
    (thunk)))

;; the host: build, run, compare
(try "host"
     (lambda ()
       (let
           ((exe (join-path build-dir
                            (if (eq? (sys-platform) 'windows)
                                "ext-prog.exe"
                                "ext-prog"))))
         (compile-program program exe native-dir
                          (list (cons 'native (list extension))))
         (let ((r (run-program/capture (list exe))))
           (report "host"
                   (and (= (car r) 0) (string=? (cadr r) expected))
                   (if (= (car r) 0) "" (car r))
                   (if (string=? (cadr r) expected) "" (cadr r)))))))

;; The subsystem field of the PE executable at path: 2 GUI, 3 console
(define (pe-subsystem path)
  (let* ((bytes (call-with-port (open-binary-input-file path)
                  (lambda (p) (read-bytevector 4096 p))))
         (u32 (lambda (i)
                (+ (bytevector-u8-ref bytes i)
                   (* 256 (bytevector-u8-ref bytes (+ i 1)))
                   (* 65536 (bytevector-u8-ref bytes (+ i 2)))
                   (* 16777216 (bytevector-u8-ref bytes (+ i 3))))))
         (pe (u32 #x3C)))
    ;; PE signature, the COFF header (20 bytes), then the optional header,
    ;; whose subsystem is at offset 68
    (+ (bytevector-u8-ref bytes (+ pe 24 68))
       (* 256 (bytevector-u8-ref bytes (+ pe 24 69))))))

;; Windows: a cross build with the link options
(when windows?
  (try "windows"
       (lambda ()
         (let ((exe (join-path build-dir "ext-prog-windows.exe")))
           (compile-program program exe native-dir
                            (list (cons 'native (list extension))
                                  (cons 'target "x86_64-windows")
                                  (cons 'link-libs '("gdi32" "user32"))
                                  (cons 'subsystem "windows")
                                  (cons 'rc-files
                                        (list (join-path ext-dir "app.rc")))))
           (let ((s (pe-subsystem exe)))
             (report "windows"
                     (= s 2)
                     (if (= s 2) "" (list 'subsystem s))))))))

(exit (if (= failures 0) 0 1))
