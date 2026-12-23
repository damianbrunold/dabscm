(import (scheme base)
        (scheme file)
        (scheme write)
        (srfi 1)
        (scm fs)
        (scm test))

(test-runner-factory scm-test-runner)

(test-begin "scm-fs-symlink")

;; Work in a fresh temp directory.
(define test-base
  (normalized-path (join-path (special-folder-temp) "scm-fs-symlink-test")))

(define (setup)
  (when (directory-exists? test-base) (delete-directory test-base))
  (make-directory test-base)
  (make-directory (join-path test-base "sub"))
  (let ((p (open-output-file (join-path test-base "file.txt"))))
    (display "hello" p)
    (close-output-port p)))

(define (cleanup)
  (when (directory-exists? test-base) (delete-directory test-base)))

;; Look up the type symbol for a name in a directory-entries result.
(define (entry-type entries name)
  (let ((pair (assoc name entries))) (and pair (cdr pair))))

(setup)

;; Probe whether the platform allows creating symlinks (Windows without the
;; symlink privilege raises an error). All symlink-creation tests are gated on this,
;; mirroring how the dabsync test suite gates its Windows-only behaviour.
(define link-path (join-path test-base "link-to-file"))
(define symlink-supported?
  (begin
    (guard (e (#t #f)) (make-symlink "file.txt" link-path))
    (file-symlink? link-path)))

(test-group "file-symlink? on non-links"
  (test-equal #f (file-symlink? (join-path test-base "file.txt")))
  (test-equal #f (file-symlink? (join-path test-base "sub")))
  (test-equal #f (file-symlink? (join-path test-base "does-not-exist"))))

(test-group "path-exists? vs file-exists?"
  ;; path-exists? is the lexists-style check (no follow); file-exists? follows
  ;; and is #f for a directory.
  (test-equal #t (path-exists? (join-path test-base "file.txt")))
  (test-equal #t (path-exists? (join-path test-base "sub")))
  (test-equal #t (file-exists? (join-path test-base "file.txt")))
  (test-equal #f (file-exists? (join-path test-base "sub")))
  (test-equal #f (path-exists? (join-path test-base "does-not-exist"))))

(when symlink-supported?
  (test-group "symlink create / detect / read"
    ;; A link to a file is reported as a symlink, not followed.
    (test-equal #t (file-symlink? link-path))
    (test-equal "file.txt" (read-symlink link-path))
    ;; A link to a directory is also reported as a symlink.
    (let ((dlink (join-path test-base "link-to-sub")))
      (make-symlink "sub" dlink)
      (test-equal #t (file-symlink? dlink))
      (test-equal "sub" (read-symlink dlink)))
    ;; A dangling link still counts as a symlink and as path-exists?.
    ;; A dangling link still counts as a symlink and as path-exists?.
    ;; (file-exists? on a dangling link is intentionally not asserted: it
    ;; differs across platforms — .NET's File.Exists reports the link as
    ;; existing, while java.nio follows it and reports #f.)
    (let ((dangling (join-path test-base "dangling")))
      (make-symlink "nonexistent-target" dangling)
      (test-equal #t (file-symlink? dangling))
      (test-equal #t (path-exists? dangling))
      (test-equal "nonexistent-target" (read-symlink dangling)))))

(test-group "readlink gives the target as the link holds it"
  (when symlink-supported?
    (test-equal "file.txt" (readlink link-path)))
  (test-equal #f (readlink (join-path test-base "file.txt")))
  (test-equal #f (readlink (join-path test-base "missing"))))

(test-group "read-symlink on non-link"
  (test-equal #f (read-symlink (join-path test-base "file.txt"))))

(test-group "directory-entries type tagging"
  (let ((entries (directory-entries test-base)))
    (test-equal 'file (entry-type entries "file.txt"))
    (test-equal 'directory (entry-type entries "sub"))
    (when symlink-supported?
      (test-equal 'symlink (entry-type entries "link-to-file")))))

(test-group "set-file-modification-time! round-trip"
  (let ((f (join-path test-base "file.txt"))
        (when-ms 1700000000000))
    (set-file-modification-time! f when-ms)
    ;; Allow a small tolerance for filesystems with coarse mtime resolution.
    (test-assert (< (abs (- (file-modification-timestamp f) when-ms)) 2000))))

;; --- copying directories and errors ---------------------------------------------

(define (at . parts) (apply join-path test-base parts))

(define (write-text path text)
  (call-with-output-file path (lambda (p) (write-string text p))))

(define (text path) (call-with-input-file path read-line))

;; how it failed: the message of the file error, #f without an error
(define-syntax failure
  (syntax-rules ()
    ((_ expr)
     (guard (e ((file-error? e) (error-object-message e)) (else (list 'other e)))
       expr
       #f))))

(test-group "copy-directory"
  (make-directory (at "tree" "a" "b"))
  (write-text (at "tree" "top.txt") "top")
  (write-text (at "tree" "a" "b" "deep.txt") "deep")
  (test-equal #f (failure (copy-directory (at "tree") (at "copy" "new"))))
  (test-equal "top" (text (at "copy" "new" "top.txt")))
  (test-equal "deep" (text (at "copy" "new" "a" "b" "deep.txt")))
  ;; again, over what is there
  (write-text (at "tree" "top.txt") "top 2")
  (write-text (at "copy" "new" "own.txt") "own")
  (test-equal #f (failure (copy-directory (at "tree") (at "copy" "new"))))
  (test-equal "top 2" (text (at "copy" "new" "top.txt")))
  (test-equal "own" (text (at "copy" "new" "own.txt")))
  (test-equal "copy-directory: No such file or directory"
              (failure (copy-directory (at "missing") (at "copy2"))))
  (test-equal #f (directory-exists? (at "copy2")))
  (test-equal "copy-directory: Not a directory"
              (failure (copy-directory (at "file.txt") (at "copy2"))))
  (for-each (lambda (dest)
              (test-equal "copy-directory: Cannot copy a directory into itself"
                          (failure (copy-directory (at "tree") dest))))
            (list (at "tree") (at "tree" "a") (at "tree" "x" "y")
                  (at "sub" ".." "tree" "z")))
  (test-equal #f (path-exists? (at "tree" "x")))
  ;; a name that only begins the same
  (test-equal #f (failure (copy-directory (at "tree") (at "tree2"))))
  ;; a directory where a file is to go, and the other way round
  (make-directory (at "clash1" "top.txt"))
  (test-equal "copy-directory: Is a directory"
              (failure (copy-directory (at "tree") (at "clash1"))))
  (make-directory (at "clash2"))
  (write-text (at "clash2" "a") "a file")
  (test-equal "copy-directory: File exists"
              (failure (copy-directory (at "tree") (at "clash2"))))
  (test-equal "a file" (text (at "clash2" "a"))))

(when symlink-supported?
  (test-group "copy-directory copies links as links"
    (define (check copy)
      (for-each (lambda (l)
                  (test-equal (cdr l) (read-symlink (join-path copy (car l)))))
                '(("to-dir" . "dir") ("to-file" . "dir/f.txt")
                  ("broken" . "nowhere") ("loop" . ".")))
      (test-equal #f (file-symlink? (join-path copy "dir")))
      (test-equal "f" (text (join-path copy "to-dir" "f.txt"))))
    (make-directory (at "links" "dir"))
    (write-text (at "links" "dir" "f.txt") "f")
    (make-symlink "dir" (at "links" "to-dir"))
    (make-symlink "dir/f.txt" (at "links" "to-file"))
    (make-symlink "nowhere" (at "links" "broken"))
    (make-symlink "." (at "links" "loop"))
    (test-equal #f (failure (copy-directory (at "links") (at "links2"))))
    (check (at "links2"))
    ;; again: links are replaced
    (delete-file (at "links2" "to-file"))
    (write-text (at "links2" "to-file") "no link")
    (test-equal #f (failure (copy-directory (at "links") (at "links2"))))
    (check (at "links2"))
    ;; the directory to copy may be a link itself
    (make-symlink "links" (at "link-to-links"))
    (test-equal #f (failure (cp (at "link-to-links") (at "links3") 'recursive)))
    (check (at "links3"))
    (test-equal "copy-directory: Cannot copy a directory into itself"
                (failure (copy-directory (at "links")
                                         (at "link-to-links" "x")))))

  (test-group "copy-directory does not write through links"
    (make-directory (at "from" "d"))
    (write-text (at "from" "x") "new")
    (write-text (at "from" "d" "y") "new")
    (make-directory (at "to"))
    (make-directory (at "outside"))
    (write-text (at "outside" "x") "old")
    (make-symlink "../outside/x" (at "to" "x"))
    (make-symlink "../outside" (at "to" "d"))
    (test-equal "copy-directory: File exists"
                (failure (copy-directory (at "from") (at "to"))))
    (test-equal "new" (text (at "to" "x")))
    (test-equal #f (file-symlink? (at "to" "x")))
    (test-equal "old" (text (at "outside" "x")))
    (test-equal #f (file-exists? (at "outside" "y"))))

  (test-group "moving links, not what they point to"
    (define (move target move)
      (make-symlink target (at "m1"))
      (test-equal #f (failure (move (at "m1") (at "m2"))))
      (test-equal #f (path-exists? (at "m1")))
      (test-equal target (read-symlink (at "m2")))
      (delete-file (at "m2")))
    (for-each (lambda (target) (move target move-file) (move target mv))
              '("sub" "file.txt" "nowhere"))
    (test-equal #t (directory-exists? (at "sub"))))

  (test-group "deleting links, not what they point to"
    (define (with-link target delete)
      (make-symlink target (at "l"))
      (test-equal #f (failure (delete (at "l"))))
      (test-equal #f (path-exists? (at "l"))))
    (make-directory (at "keep"))
    (write-text (at "keep" "k") "k")
    (with-link "keep" delete-directory)
    (with-link "keep" delete-file)
    (with-link "keep" rm)
    (with-link "keep/k" delete-file)
    (with-link "nowhere" delete-file)
    (with-link "nowhere" rm)
    (make-directory (at "with-links"))
    (make-symlink "../keep" (at "with-links" "l"))
    (test-equal #f (failure (delete-directory (at "with-links"))))
    (test-equal "k" (text (at "keep" "k")))
    ;; a directory by a link to it exists
    (make-symlink "keep" (at "l"))
    (test-equal #f (failure (make-directory (at "l"))))
    (test-equal #f (failure (make-directory (at "l" "new"))))
    (test-equal #t (directory-exists? (at "keep" "new")))))

(test-group "operations that fail raise file errors"
  (define-syntax irritants
    (syntax-rules ()
      ((_ expr) (guard (e (#t (error-object-irritants e))) expr))))
  (test-equal "copy-file: No such file or directory"
              (failure (copy-file (at "missing") (at "c"))))
  (test-equal (list (at "missing") (at "c"))
              (irritants (copy-file (at "missing") (at "c"))))
  (test-equal "copy-file: No such file or directory"
              (failure (copy-file (at "file.txt") (at "missing" "c"))))
  (test-equal "copy-file: Is a directory"
              (failure (copy-file (at "sub") (at "c"))))
  (test-equal "move-file: No such file or directory"
              (failure (move-file (at "missing") (at "c"))))
  (test-equal "move-directory: No such file or directory"
              (failure (move-directory (at "missing") (at "c"))))
  (test-equal "delete-directory: No such file or directory"
              (failure (delete-directory (at "missing"))))
  (test-equal "delete-directory: Not a directory"
              (failure (delete-directory (at "file.txt"))))
  (test-assert (failure (make-directory (at "file.txt" "x"))))
  (test-equal #f (failure (make-directory (at "sub"))))
  (test-equal #f (failure (make-directory "")))
  (test-equal "set-file-modification-time!: No such file or directory"
              (failure (set-file-modification-time! (at "missing") 0)))
  (when symlink-supported?
    (test-assert (failure (make-symlink "x" (at "file.txt")))))
  (when (file-mode (at "file.txt"))
    (test-equal "set-file-mode!: No such file or directory"
                (failure (set-file-mode! (at "missing") #o644)))
    (test-equal "set-file-mode!: No such file or directory"
                (failure (chmod (at "missing") "644")))
    (test-equal #t (chmod (at "file.txt") "644")))
  (test-equal "hello" (text (at "file.txt"))))

(cleanup)
(test-equal #f (directory-exists? test-base))

(test-end "scm-fs-symlink")
