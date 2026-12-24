(import (scheme base)
        (scheme file)
        (scheme read)
        (scheme write)
        (srfi 1)
        (srfi 132)
        (scm core)
        (scm fs)
        (scm string)
        (except (srfi 13)
                string-map
                string-for-each
                string?
                make-string
                string
                string-length
                string-ref
                string-set!
                string-fill!
                string-copy
                string-copy!
                string->list
                list->string
                string-append
                string-upcase
                string-downcase)
        (scm list)
        (scm system)
        (scm markdown)
        (scm ooxml word)
        (build tutorials))

(define base-dir (directory-name script-name))
(define libs-dir (join-path base-dir "scm-lib" "libraries"))

;;; ── Helpers ─────────────────────────────────────────────────────────────────

(define (symbol<? a b) (string<? (symbol->string a) (symbol->string b)))

(define (html-escape s)
  (let loop ((chars (string->list s))
             (acc '()))
    (if (null? chars)
        (list->string (reverse acc))
        (let ((c (car chars)))
          (cond ((char=? c #\&)
                 (loop (cdr chars)
                       (append (reverse (string->list "&amp;")) acc)))
                ((char=? c #\<)
                 (loop (cdr chars)
                       (append (reverse (string->list "&lt;")) acc)))
                ((char=? c #\>)
                 (loop (cdr chars)
                       (append (reverse (string->list "&gt;")) acc)))
                (else (loop (cdr chars) (cons c acc))))))))

(define (js-escape s)
  (let loop ((chars (string->list s))
             (acc '()))
    (if (null? chars)
        (list->string (reverse acc))
        (let ((c (car chars)))
          (cond ((char=? c #\\) (loop (cdr chars) (cons #\\ (cons #\\ acc))))
                ((char=? c #\") (loop (cdr chars) (cons #\" (cons #\\ acc))))
                ((char=? c #\newline)
                 (loop (cdr chars)
                       (append (reverse (string->list "\\n")) acc)))
                ((char=? c #\return)
                 (loop (cdr chars)
                       (append (reverse (string->list "\\r")) acc)))
                (else (loop (cdr chars) (cons c acc))))))))

(define (lib-id lib-name)
  ;; (scheme base) -> "scheme-base", (srfi 1) -> "srfi-1"
  (string-join (map (lambda (x)
                      (if (number? x) (number->string x) (symbol->string x)))
                    lib-name)
               "-"))

(define (lib-category lib-name)
  (cond ((eq? (car lib-name) 'scheme) 'r7rs)
        ((eq? (car lib-name) 'srfi) 'srfi)
        (else 'scm)))

;;; ── Library metadata ────────────────────────────────────────────────────────

(define lib-descriptions
  '(((scheme base) . "R7RS base library — core forms and procedures")
    ((scheme case-lambda) . "Case-lambda for multi-arity procedures")
    ((scheme char) . "Character classification and case operations")
    ((scheme complex) . "Complex number arithmetic")
    ((scheme cxr) . "Compositions of car and cdr up to 4 levels deep")
    ((scheme eval) . "Evaluation of Scheme expressions")
    ((scheme file) . "File-based port operations")
    ((scheme inexact) . "Inexact number operations and trigonometry")
    ((scheme lazy) . "Lazy evaluation and promises")
    ((scheme load) . "Loading Scheme source files")
    ((scheme process-context) . "Process exit and context")
    ((scheme r5rs) . "Full R5RS compatibility library")
    ((scheme read) . "Reading Scheme data from ports")
    ((scheme repl) . "REPL environment access")
    ((scheme syntax-case) . "Syntax-case hygienic macro system")
    ((scheme time) . "Timestamps and time formatting")
    ((scheme write) . "Writing and displaying values to ports")
    ((scm archive)
     .
     "Archive and compression — tar, gzip, bzip2, xz, and zip operations")
    ((scm deb) . "Debian packages in pure Scheme — tar, ar and .deb writers")
    ((scm deb webapp)
     .
     "The former name of (scm webapp package), for existing package-deb.scm scripts")
    ((scm rpm) . "RPM packages in pure Scheme — .rpm and cpio writers")
    ((scm webapp package)
     .
     "Debian and RPM packages of a dabscm web application (systemd, /opt + /etc + /var/lib)")
    ((scm args)
     .
     "Declarative command-line argument parsing — options, flags, positionals, typed values")
    ((scm bytevector)
     .
     "Multi-byte integers and IEEE floats in bytevectors, either byte order")
    ((scm cfb)
     .
     "Compound File Binary (OLE2) reading — the container of .msg, .doc, .xls")
    ((scm charset)
     .
     "Character sets of mail and older documents — windows-1252, iso-8859-x, utf-16")
    ((scm codec)
     .
     "MIME transfer encodings — quoted-printable, lenient base64")
    ((scm compile)
     .
     "Compiler introspection, bytecode access, and type predicates")
    ((scm compression) . "Data compression and decompression")
    ((scm crypto)
     .
     "Hashes, HMAC, ciphers, signatures (RSA, ECDSA), random bytes, Base64 and hex")
    ((scm crypto keys)
     .
     "Keys as PEM and JWK — reading OpenSSL keys, JWKS, key information")
    ((scm crypto jwt)
     .
     "JSON Web Tokens — HS, RS, PS and ES algorithms, claims checks, JWKS")
    ((scm crypto otp)
     .
     "One-time passwords — TOTP and HOTP for authenticator apps, base32, otpauth URIs")
    ((scm csv) . "CSV parsing")
    ((scm database migrations) . "Forward-only SQL migration runner")
    ((scm database postgres)
     .
     "PostgreSQL client — queries, cursors, pools, TLS (sslmode), postgres:// URIs")
    ((scm database sqlserver) . "SQL Server database connectivity")
    ((scm datetime) . "Date and time operations")
    ((scm dict) . "Dictionary / associative map operations")
    ((scm doc) . "Documentation access")
    ((scm duration)
     .
     "Duration string parsing and formatting (seconds, minutes, hours, days)")
    ((scm feed) . "Atom and RSS 2.0 feed parsing")
    ((scm fonts)
     .
     "Fonts by family name from font files: the dabscm-fonts package or any directory or zip of .ttf files")
    ((scm fonts dejavu)
     .
     "DejaVu Sans and Sans Bold glyph outlines (Latin, Greek, Cyrillic), built in for text rendering")
    ((scm fs) . "Filesystem operations — paths, directories, files")
    ((scm fs-find)
     .
     "Filesystem traversal and reporting — find-file, tree, du, df, xargs")
    ((scm glob) . "Filename globbing and pattern matching")
    ((scm help) . "What scm --help prints")
    ((scm html) . "HTML escaping, unescaping and tag stripping")
    ((scm html builder) . "SXML-shaped HTML5 builder with automatic escaping")
    ((scm html parser) . "Forgiving HTML parser producing SXML, as browsers read pages")
    ((scm io) . "Extended I/O — formatting, port utilities, property lists")
    ((scm json) . "JSON file reading")
    ((scm json simple)
     .
     "High-level JSON codec — parse and serialize JSON as Scheme data")
    ((scm list)
     .
     "Extended list operations — higher-order, sorting, accessors")
    ((scm log)
     .
     "Structured single-line logging — levels, fields, journald and JSON, rotating files")
    ((scm macro) . "Non-standard macros and meta-programming utilities")
    ((scm markdown)
     .
     "Markdown parser and HTML renderer (CommonMark subset with GitHub's extensions)")
    ((scm match) . "Pattern matching")
    ((scm math) . "Math constants and non-standard numeric operations")
    ((scm mbox) . "Reading mbox mail folders, one message at a time")
    ((scm net imap)
     .
     "IMAP client — mailboxes, search, fetch, flags, move, append; TLS and OAuth 2.0")
    ((scm mime)
     .
     "Reading e-mail — headers, addresses, MIME parts, body text, attachments")
    ((scm module)
     .
     "Module system — import, export, search paths, introspection")
    ((scm net http client)
     .
     "HTTP client — GET, POST, and other request methods")
    ((scm net http cookies)
     .
     "HTTP cookie header parsing and Set-Cookie formatting")
    ((scm net http forms)
     .
     "application/x-www-form-urlencoded form and query parsing")
    ((scm net http multipart) . "multipart/form-data parsing (RFC 7578)")
    ((scm net http request) . "HTTP request construction and accessors")
    ((scm net http response) . "HTTP response construction and accessors")
    ((scm net http route) . "HTTP request routing for servers")
    ((scm net http server)
     .
     "HTTP server — listen, accept, and serve requests")
    ((scm net sockets) . "TCP and Unix domain sockets — listen, accept, connect")
    ((scm net websocket)
     .
     "WebSocket client and server — also in HTTP servers via http-websocket-upgrade")
    ((scm net-remote) . "Remote operations — curl, wget, ssh, scp, rsync")
    ((scm odf reader)
     .
     "OpenDocument reading — text, sheets, slides, properties (ODT/ODS/ODP)")
    ((scm odf spreadsheet) . "ODF spreadsheet creation (ODS format)")
    ((scm odf writer) . "ODF text document creation (ODT format)")
    ((scm ooxml excel)
     .
     "Excel workbook and worksheet creation (OOXML/XLSX format)")
    ((scm ooxml excel-reader) . "Excel workbook reading (OOXML/XLSX format)")
    ((scm ooxml word) . "Word document creation (OOXML/DOCX format)")
    ((scm ooxml docprops) . "Document properties (docProps) for XLSX/DOCX")
    ((scm ooxml presentation-reader)
     .
     "PowerPoint text reading — slides, titles, notes (OOXML/PPTX format)")
    ((scm ooxml docprops-reader)
     .
     "Document properties reading — title, author, dates of DOCX/XLSX/PPTX")
    ((scm ooxml word-reader)
     .
     "Word document text reading (OOXML/DOCX format)")
    ((scm pdf)
     .
     "PDF document creation — pages, drawing, fonts, text flow, TTF embedding, images, links, outlines")
    ((scm pdf reader)
     .
     "PDF reading — objects, pages, info, outline; xref streams, repair, decryption")
    ((scm pdf edit)
     .
     "PDF editing — merge, split, extract, delete, rotate pages; overlays, stamps, n-up")
    ((scm pdf text)
     .
     "PDF text extraction — page text in reading order, lines, glyph positions")
    ((scm image)
     .
     "Image decoding (PNG, JPEG, GIF, BMP), resizing, cropping, EXIF orientation, PNG, JPEG and BMP encoding")
    ((scm png) . "PNG image writing — grayscale, RGB, and RGBA")
    ((scm outlook msg)
     .
     "Outlook .msg reading — mails with recipients, bodies, attachments")
    ((scm profiling) . "Execution profiling and performance measurement")
    ((scm qr) . "QR code encoding — PNG, SVG, and ASCII output")
    ((scm random access)
     .
     "Random-access file I/O — seek, read, write, truncate")
    ((scm raster)
     .
     "Anti-aliased 2D rasterization — paths, fills, strokes, dashes, PNG output")
    ((scm repl) . "REPL support — completions, syntax info, core form names")
    ((scm rtf)
     .
     "RTF reading — text, HTML encapsulated by Outlook, compressed RTF")
    ((scm package) . "Installing and publishing packages: scm install, scm pkg")
    ((scm scaffold) . "New applications from the starters: scm new-app")
    ((scm scaffold starters) . "The starter applications' files (generated)")
    ((scm source)
     .
     "Lossless Scheme source reader (CST with comments), import resolution, tool config")
    ((scm source format)
     .
     "Source formatter behind scm fmt — Emacs indentation, import/export sorting")
    ((scm source lint)
     .
     "Static checker behind scm lint — bindings, imports, arity, idioms, conventions")
    ((scm store) . "Immutable on-disk indexed record store")
    ((scm kv)
     .
     "Embedded key-value database in one file — transactions, ordered keys, crash-safe commits")
    ((scm string)
     .
     "Extended string operations — search, split, trim, convert, Unicode normalization")
    ((scm svg core)
     .
     "SVG parsing shared by the renderers — XML, CSS cascade, transforms, paths, paints")
    ((scm svg pdf) . "SVG drawn on PDF pages as vectors, with embedded fonts")
    ((scm svg raster)
     .
     "SVG rendering to a raster canvas or PNG — shapes, paths, CSS, text, patterns")
    ((scm sysadmin)
     .
     "System administration toolkit aggregating fs, archive, remote, logging, and more")
    ((scm system) . "System info, environment variables, processes, pipes, signals")
    ((scm templating) . "Text templating with variable substitution")
    ((scm tnef)
     .
     "TNEF (winmail.dat) reading — the attachments and text Outlook packs inside")
    ((scm terminal) . "Terminal control — colors, cursor, raw mode")
    ((scm test) . "Test framework — SRFI-64 runner with summary reporting")
    ((scm text)
     .
     "Text processing utilities — awk, sed, grep, cut, sort, diff, and more")
    ((scm timezone)
     .
     "Time zones of the tz database (TZif) and POSIX rules — offsets, DST, local times to UTC")
    ((scm toml) . "TOML reading and writing")
    ((scm truetype)
     .
     "TrueType font reading — glyph outlines, advances, kerning, OpenType features, text as paths")
    ((scm yaml)
     .
     "YAML 1.2 reading and writing — mappings as alists, anchors, merge keys, documents")
    ((scm uri)
     .
     "URIs (RFC 3986) — parsing, building, resolving, query strings, percent-encoding")
    ((scm xml) . "XML file reading and navigation")
    ((scm ini)
     .
     "INI, .env and Java .properties files — reading, writing, editing in place")
    ((scm sxml)
     .
     "XML as SXML trees — reading documents, XPath-style queries, writing XML")
    ((scm zip) . "ZIP archive creation and entry writing")
    ((srfi 1)
     .
     "SRFI-1 — List library: fold, any, every, take, drop, iota, lset ops")
    ((srfi 2) . "SRFI-2 — and-let*: short-circuiting let")
    ((srfi 8) . "SRFI-8 — receive: binding multiple values")
    ((srfi 9) . "SRFI-9 — Record types (re-export from scheme base)")
    ((srfi 13)
     .
     "SRFI-13 — String library: predicate-based string operations")
    ((srfi 14) . "SRFI-14 — Character sets: predicate-wrapped char-set type")
    ((srfi 18)
     .
     "SRFI-18 — Multithreading: threads, mutexes, condition variables")
    ((srfi 19)
     .
     "SRFI-19 — Time data types and procedures: time, date, Julian Day, formatting")
    ((srfi 26) . "SRFI-26 — cut/cute: partial application via slot notation")
    ((srfi 27)
     .
     "SRFI-27 — Sources of random bits: random integers and reals, seedable random sources")
    ((srfi 28) . "SRFI-28 — Basic format strings")
    ((srfi 48)
     .
     "SRFI-48 — Intermediate format strings: display, write, numeric bases, pretty-print")
    ((srfi 39) . "SRFI-39 — Parameter objects (re-export from scheme base)")
    ((srfi 64) . "SRFI-64 — A Scheme API for test suites")
    ((srfi 69) . "SRFI-69 — Basic hash tables with eq?/eqv?/equal? support")
    ((srfi 95)
     .
     "SRFI-95 — Sorting and merging: polymorphic sort, merge with optional key")
    ((srfi 98) . "SRFI-98 — Environment variables")
    ((srfi 111) . "SRFI-111 — Boxes: mutable single-value containers")
    ((srfi 125)
     .
     "SRFI-125 — Intermediate hash tables: comparator-based hash tables with mapping, folding, and set operations")
    ((srfi 128)
     .
     "SRFI-128 — Comparators: bundled type-test, equality, ordering, and hash procedures")
    ((srfi 132)
     .
     "SRFI-132 — Sort libraries: list/vector sort, merge, select, median")
    ((srfi 133) . "SRFI-133 — Vector libraries")
    ((srfi 151)
     .
     "SRFI-151 — Bitwise operations: logic, shifts, fields, and folds on exact integers")
    ((srfi 158)
     .
     "SRFI-158 — Generators and accumulators: lazy sequences, composable pipelines, and value collectors")
    ((srfi 194)
     .
     "SRFI-194 — Random data generators: uniform and non-uniform distributions as generators")
    ((srfi 271)
     .
     "SRFI-271 — Random ports: cryptographically random bytes as a binary input port")
    ((srfi 271 randomized)
     .
     "SRFI-271 — Randomized random ports (same as (srfi 271))")
    ((srfi 271 determinized)
     .
     "SRFI-271 — Determinized random ports: seedable ports with saveable state (ChaCha20)")
    ((srfi 271 determinized chacha20)
     .
     "SRFI-271 — Determinized random ports using ChaCha20")))

(define (lib-description lib-name)
  (let
      ((entry (find (lambda (e) (equal? (car e) lib-name)) lib-descriptions)))
    (if entry (cdr entry) "")))

;;; ── Per-library preambles ────────────────────────────────────────────────────
;;; Optional hand-written Markdown intros, one per library, in
;;; documentation/preambles/<id>.md. Injected (verbatim into .md, rendered via
;;; (scm markdown) into HTML, walked into the docx). Missing files are fine.

(define preambles-dir (join-path base-dir "documentation" "preambles"))

(define (file->string path)
  (let ((p (open-input-file path))
        (out (open-output-string)))
    (let loop ()
      (let ((c (read-char p)))
        (if (eof-object? c)
            (begin
              (close-input-port p)
              (get-output-string out))
            (begin
              (write-char c out)
              (loop)))))))

(define (read-preamble id)
  ;; Returns the preamble Markdown string for library id, or #f if none.
  (let ((path (join-path preambles-dir (string-append id ".md"))))
    (if (file-exists? path) (file->string path) #f)))

;;; ── Parse .sld files ────────────────────────────────────────────────────────

(define (parse-sld-file filepath)
  ;; Returns (lib-name . sorted-export-list)
  (let* ((port (open-input-file filepath))
         (form (read port)))
    (close-input-port port)
    (let ((lib-name (cadr form))
          (clauses (cddr form)))
      (let
          ((exports (apply append
                           (map (lambda (clause)
                                  (if (and (pair? clause)
                                           (eq? (car clause) 'export))
                                      (map
                                       (lambda (e) (if (pair? e) (car e) e))
                                       (cdr clause))
                                      '()))
                                clauses))))
        (cons lib-name (list-sort symbol<? exports))))))

(define sld-files
  (list-sort string<?
             (filter (lambda (f) (string-suffix? ".sld" f))
                     (directory-files libs-dir))))

(define lib-data
  (map (lambda (f) (parse-sld-file (join-path libs-dir f))) sld-files))

;;; ── Subprocess-based doc collection ─────────────────────────────────────────

(define (get-java-executable cmd)
  (if (eq? (sys-platform) 'linux)
      (which cmd)
      (which (string-append cmd ".exe"))))

(define jar-path (join-path base-dir "scm-java" "scm.jar"))
(define temp-script (join-path (special-folder-temp) "scm-doc-collect.scm"))
(define temp-output (join-path (special-folder-temp) "scm-doc-output.scm"))

(define (lib-name->import-spec lib-name)
  ;; (scheme base) -> "(scheme base)"
  (string-append "("
                 (string-join (map (lambda (x)
                                     (if (number? x)
                                         (number->string x)
                                         (symbol->string x)))
                                   lib-name)
                              " ")
                 ")"))

(define (collect-docs lib-name exports)
  ;; Write a temp script that imports the library, collects docs, writes to temp-output
  (let ((import-spec (lib-name->import-spec lib-name))
        (sym-list (string-join (map (lambda (s) (symbol->string s)) exports)
                               " ")))
    (call-with-output-file temp-script
      (lambda (port)
        ;; Use minimal imports to avoid provenance conflicts with the target library.
        ;; Only import (scm doc) for procedure-doc and the target library.
        ;; Bind needed primitives directly via %primitive.
        (display "(import (scm core) " port)
        (display import-spec port)
        (display ")\n" port)
        (display "(set! procedure-doc (%primitive \"procedure-doc\"))\n" port)
        (display "(set! symbol->string (%primitive \"symbol->string\"))\n"
                 port)
        (display "(set! write (%primitive \"write\"))\n" port)
        (display
         "(set! close-output-port (%primitive \"close-output-port\"))\n" port)
        (display "(let ((port ((%primitive \"open-output-file\") " port)
        (write temp-output port)
        (display ")))\n" port)
        (display
         "  (write\n    (map (lambda (sym) (cons (symbol->string sym) (procedure-doc sym)))\n         '("
         port)
        (display sym-list port)
        (display "))\n    port)\n  (close-output-port port))\n" port)))
    ;; Run the subprocess
    (let
        ((exit-code (run-program (list (get-java-executable "java")
                                       "-jar"
                                       jar-path
                                       temp-script))))
      (if (not (zero? exit-code))
          '()
          ;; Read the result
          (guard (exn (#t '()))
            (let* ((port (open-input-file temp-output))
                   (data (read port)))
              (close-input-port port)
              ;; Filter out entries with #f doc
              (let loop ((lst data) (acc '()))
                (if (null? lst)
                    (reverse acc)
                    (if (cdr (car lst))
                        (loop (cdr lst) (cons (car lst) acc))
                        (loop (cdr lst) acc))))))))))

;; all-lib-docs: list of (id-string . ((sym-str . doc-str) ...))
(define all-lib-docs
  (map (lambda (entry)
         (let* ((lib-name (car entry))
                (exports (cdr entry)))
           (display "  ")
           (display lib-name)
           (newline)
           (cons (lib-id lib-name) (collect-docs lib-name exports))))
       lib-data))

;;; ── Library naming and grouping helpers ─────────────────────────────────────

(define (lib-name-str lib-name)
  (string-append "("
                 (string-join (map (lambda (x)
                                     (if (number? x)
                                         (number->string x)
                                         (symbol->string x)))
                                   lib-name)
                              " ")
                 ")"))

(define r7rs-libs
  (filter (lambda (e) (eq? (lib-category (car e)) 'r7rs)) lib-data))
(define srfi-libs
  (list-sort (lambda (a b)
               ;; by SRFI number, then (srfi 271) before (srfi 271 ...)
               (or (< (cadr (car a)) (cadr (car b)))
                   (and (= (cadr (car a)) (cadr (car b)))
                        (string<? (lib-id (car a)) (lib-id (car b))))))
             (filter (lambda (e) (eq? (lib-category (car e)) 'srfi))
                     lib-data)))
(define scm-libs
  (filter (lambda (e) (eq? (lib-category (car e)) 'scm)) lib-data))

;;; ── Preamble cross-reference linking ─────────────────────────────────────────
;;; In rendered preambles, inline `code` spans that name a library (e.g.
;;; "(scm list)") or an exported binding (e.g. "partition") become links.
;;; Fenced code blocks emit <code class="..."> and are left untouched.

(define lib-id-by-name
  ;; "(scm list)" -> "scm-list"
  (map (lambda (e) (cons (lib-name-str (car e)) (lib-id (car e)))) lib-data))

(define binding-occurrences
  ;; ("partition" . (lib-id . anchor-index)) for every export of every library.
  (apply append
         (map (lambda (e)
                (let ((id (lib-id (car e))))
                  (let loop ((syms (cdr e))
                             (i 0)
                             (acc '()))
                    (if (null? syms)
                        (reverse acc)
                        (loop (cdr syms)
                              (+ i 1)
                              (cons (cons (symbol->string (car syms))
                                          (cons id i))
                                    acc))))))
              lib-data)))

(define (replace-substring s old new)
  (let ((i (string-contains s old)))
    (if i
        (string-append (substring s 0 i)
                       new
                       (replace-substring
                        (substring s
                                   (+ i (string-length old))
                                   (string-length s))
                        old
                        new))
        s)))

(define (html-unescape s)
  ;; Inverse of html-escape (which emits only &amp; &lt; &gt;).
  (replace-substring (replace-substring (replace-substring s "&lt;" "<")
                                        "&gt;"
                                        ">")
                     "&amp;"
                     "&"))

(define (xref-href content current-id)
  ;; Returns an href linking content (raw text of an inline code span) to a
  ;; library page or binding anchor, or #f to leave it unlinked. A binding in
  ;; the current library links to its own anchor; otherwise it links only when
  ;; exactly one library exports it (ambiguous names are left as plain code).
  (let ((lib (assoc content lib-id-by-name)))
    (if lib
        (string-append (cdr lib) ".html")
        (let
            ((occs (filter (lambda (o) (string=? (car o) content))
                           binding-occurrences)))
          (cond ((null? occs) #f)
                ((find (lambda (o) (string=? (cadr o) current-id)) occs)
                 =>
                 (lambda (o) (string-append "#e" (number->string (cddr o)))))
                ((null? (cdr occs))
                 (string-append (cadr (car occs))
                                ".html#e"
                                (number->string (cddr (car occs)))))
                (else #f))))))

(define (linkify-preamble html current-id)
  (let loop ((s html) (acc '()))
    (let ((i (string-contains s "<code>")))
      (if (not i)
          (apply string-append (reverse (cons s acc)))
          (let* ((before (substring s 0 i))
                 (after-open (substring s (+ i 6) (string-length s))) ; 6 = len "<code>"
                 (j (string-contains after-open "</code>")))
            (if (not j)
                (apply string-append (reverse (cons s acc)))
                (let* ((inner (substring after-open 0 j))
                       (rest (substring after-open
                                        (+ j 7) ; 7 = len "</code>"
                                        (string-length after-open)))
                       (href (xref-href (html-unescape inner) current-id))
                       (piece (if href
                                  (string-append "<a class=\"xref\" href=\""
                                                 href "\"><code>" inner
                                                 "</code></a>")
                                  (string-append "<code>" inner "</code>"))))
                  (loop rest (cons piece (cons before acc))))))))))

;;; ── Tutorials (documentation/tutorials/*.md) ──────────────────────────────────

(define tutorials-dir (join-path base-dir "documentation" "tutorials"))

(define tutorial-parts
  '(("basics" . "Basics") ("techniques" . "Techniques") ("libraries" . "Libraries")))

;; (id title part order libraries summary body), sorted by part and order
(define tutorials
  (let* ((files (filter (lambda (f) (and (string-suffix? ".md" f)
                                         (not (string=? f "README.md"))))
                        (if (directory-exists? tutorials-dir)
                            (directory-files tutorials-dir)
                            '())))
         (ts (map (lambda (f)
                    (let* ((t (read-tutorial (join-path tutorials-dir f)))
                           (front (tutorial-front t))
                           (get (lambda (k d) (let ((e (assq k front))) (if e (cdr e) d)))))
                      (list (tutorial-id t)
                            (get 'title (tutorial-id t))
                            (get 'part "libraries")
                            (or (string->number (get 'order "999")) 999)
                            (let ((l (get 'libraries "")))
                              (guard (e (#t '()))
                                (let ((p (open-input-string l)))
                                  (let loop ((acc '()))
                                    (let ((x (read p)))
                                      (if (eof-object? x) (reverse acc) (loop (cons x acc))))))))
                            (get 'summary "")
                            (tutorial-body t))))
                  files))
         (part-index (lambda (p)
                       (let loop ((ps tutorial-parts) (i 0))
                         (cond ((null? ps) 99)
                               ((string=? (caar ps) p) i)
                               (else (loop (cdr ps) (+ i 1))))))))
    (list-sort (lambda (a b)
                 (let ((pa (part-index (caddr a))) (pb (part-index (caddr b))))
                   (or (< pa pb)
                       (and (= pa pb)
                            (or (< (cadddr a) (cadddr b))
                                (and (= (cadddr a) (cadddr b))
                                     (string<? (car a) (car b))))))))
               ts)))

(define (tut-id t) (car t))
(define (tut-title t) (cadr t))
(define (tut-part t) (caddr t))
(define (tut-libraries t) (list-ref t 4))
(define (tut-summary t) (list-ref t 5))
(define (tut-body t) (list-ref t 6))
(define (tut-page id) (string-append "tutorial-" id ".html"))
(define (part-label p) (let ((e (assoc p tutorial-parts))) (if e (cdr e) p)))

;; the tutorials that list the library (a library name list) in their front matter
(define (tutorials-for-lib lib-name)
  (filter (lambda (t) (member lib-name (tut-libraries t))) tutorials))

;; ## headings of a tutorial body: ((text . anchor) ...)
(define (tutorial-headings body)
  (filter-map (lambda (b)
                (and (eq? (car b) 'heading) (= (cadr b) 2)
                     (cons (inline-plain (cddr b)) (markdown-heading-id (cddr b)))))
              (parse-markdown body)))

(define (inline-plain nodes)
  (apply string-append
         (map (lambda (x)
                (cond ((string? x) x)
                      ((not (pair? x)) "")
                      ((eq? (car x) 'code) (cadr x))
                      ((eq? (car x) 'link) (inline-plain (cadr x)))
                      ((eq? (car x) 'break) " ")
                      (else (inline-plain (cdr x)))))
              nodes)))

;; href="x.md[#a]" in rendered tutorial HTML -> the site page: a tutorial,
;; else the library reference page of that id, README.md the tutorial
;; index, ../index.md the library index
(define (tutorial-link-target target)
  (let* ((hash (string-index target #\#))
         (file (if hash (substring target 0 hash) target))
         (frag (if hash (substring target hash (string-length target)) "")))
    (cond ((not (string-suffix? ".md" file)) target)
          ((string=? file "README.md") (string-append "tutorials.html" frag))
          ((string=? file "../index.md") (string-append "index.html" frag))
          (else
           (let ((id (substring file 0 (- (string-length file) 3))))
             (cond ((find (lambda (t) (string=? (tut-id t) id)) tutorials)
                    (string-append (tut-page id) frag))
                   ((find (lambda (e) (string=? (lib-id (car e)) id)) lib-data)
                    (string-append id ".html"))
                   (else target)))))))

(define (rewrite-tutorial-links html)
  (rewrite-hrefs html tutorial-link-target))

;; href="x.md[#a]" in a library preamble (written for the Markdown
;; reference, where the library pages are x.md) -> the site page: the
;; library's page first (a tutorial may have the same id), else a tutorial
(define (preamble-link-target target)
  (let* ((hash (string-index target #\#))
         (file (if hash (substring target 0 hash) target))
         (frag (if hash (substring target hash (string-length target)) "")))
    (if (and (string-suffix? ".md" file) (not (string-index file #\/)))
        (let ((id (substring file 0 (- (string-length file) 3))))
          (if (find (lambda (e) (string=? (lib-id (car e)) id)) lib-data)
              (string-append id ".html" frag)
              (tutorial-link-target target)))
        target)))

(define (rewrite-hrefs html target-of)
  (let loop ((s html) (acc '()))
    (let ((i (string-contains s "href=\"")))
      (if (not i)
          (apply string-append (reverse (cons s acc)))
          (let* ((start (+ i 6))
                 (end (string-index s #\" start)))
            (if (not end)
                (apply string-append (reverse (cons s acc)))
                (loop (substring s (+ end 1) (string-length s))
                      (cons (string-append (substring s 0 start)
                                           (target-of (substring s start end))
                                           "\"")
                            acc))))))))

(define (tutorial-html markdown)
  (linkify-preamble (rewrite-tutorial-links (markdown->html markdown 'heading-ids)) ""))

;;; ── Packages (their documentation is on the package repository's site) ────────

(define packages-url "https://scm-packages.dabr.ch/")

;; (name description): the packages that were part of dabscm once
(define packages
  '(("data" "Data frames, statistics, plots and reports, R translation")
    ("geo" "Features, polygons, shapefiles, topology, TopoJSON")
    ("font-inter" "The font Inter, Regular and Black, for drawing and embedding text")
    ("font-roboto-slab" "The font Roboto Slab, Regular and Bold, for drawing and embedding text")))

(define (package-url name)
  (string-append packages-url "docs/package-" name ".html"))

;;; ── Markdown and RTF helpers ─────────────────────────────────────────────────

(define (docs-for-lib id)
  (let ((entry (find (lambda (e) (equal? (car e) id)) all-lib-docs)))
    (if entry (cdr entry) '())))

(define (md-escape s)
  (let loop ((chars (string->list s))
             (acc '()))
    (if (null? chars)
        (list->string (reverse acc))
        (let ((c (car chars)))
          (cond ((char=? c #\`) (loop (cdr chars) (cons #\` (cons #\\ acc))))
                ((char=? c #\|) (loop (cdr chars) (cons #\| (cons #\\ acc))))
                (else (loop (cdr chars) (cons c acc))))))))

;;; ── Per-library Markdown generation ─────────────────────────────────────────

(define md-libs-dir (join-path base-dir "documentation" "libraries"))

(unless (directory-exists? md-libs-dir) (make-directory md-libs-dir))

(for-each (lambda (f)
            (when (string-suffix? ".md" f)
              (delete-file (join-path md-libs-dir f))))
          (directory-files md-libs-dir))

(for-each (lambda (entry)
            (let* ((lib-name (car entry))
                   (exports (cdr entry))
                   (id (lib-id lib-name))
                   (name (lib-name-str lib-name))
                   (desc (lib-description lib-name))
                   (docs (docs-for-lib id))
                   (outfile (join-path md-libs-dir (string-append id ".md"))))
              (call-with-output-file outfile
                (lambda (port)
                  (display "# `" port)
                  (display name port)
                  (display "`\n\n" port)
                  (when (not (string=? desc ""))
                    (display desc port)
                    (display "\n\n" port))
                  (let ((preamble (read-preamble id)))
                    (when preamble
                      (display preamble port)
                      (display "\n\n" port)))
                  (display "## Exports\n\n" port)
                  (for-each (lambda (sym)
                              (let* ((sym-str (symbol->string sym))
                                     (doc-entry
                                      (find
                                       (lambda (e) (string=? (car e) sym-str))
                                       docs)))
                                (display "### `" port)
                                (display (md-escape sym-str) port)
                                (display "`\n\n" port)
                                (if (and doc-entry
                                         (not (string=? (cdr doc-entry) "")))
                                    (begin
                                      (display "```\n" port)
                                      (display (cdr doc-entry) port)
                                      (newline port)
                                      (display "```\n\n" port))
                                    (begin
                                      (display "*(no documentation)*\n\n"
                                               port)))))
                            exports)))))
          lib-data)

;;; ── Markdown TOC (index.md) ──────────────────────────────────────────────────

(define md-index-file (join-path base-dir "documentation" "index.md"))

(call-with-output-file md-index-file
  (lambda (port)
    (display "# Scm Library Reference\n\n" port)
    (display "New to dabscm or Scheme? Start with the [tutorials](tutorials/README.md).\n\n" port)

    (display "## R7RS Standard Libraries\n\n" port)
    (display "| Library | Description |\n" port)
    (display "|---------|-------------|\n" port)
    (for-each (lambda (entry)
                (let* ((lib-name (car entry))
                       (id (lib-id lib-name))
                       (name (lib-name-str lib-name))
                       (desc (lib-description lib-name)))
                  (display "| [`" port)
                  (display (md-escape name) port)
                  (display "`](libraries/" port)
                  (display id port)
                  (display ".md) | " port)
                  (display (md-escape desc) port)
                  (display " |\n" port)))
              r7rs-libs)
    (newline port)

    (display "## SRFI Libraries\n\n" port)
    (display "| Library | Description |\n" port)
    (display "|---------|-------------|\n" port)
    (for-each (lambda (entry)
                (let* ((lib-name (car entry))
                       (id (lib-id lib-name))
                       (name (lib-name-str lib-name))
                       (desc (lib-description lib-name)))
                  (display "| [`" port)
                  (display (md-escape name) port)
                  (display "`](libraries/" port)
                  (display id port)
                  (display ".md) | " port)
                  (display (md-escape desc) port)
                  (display " |\n" port)))
              srfi-libs)
    (newline port)

    (display "## Scm Extension Libraries\n\n" port)
    (display "| Library | Description |\n" port)
    (display "|---------|-------------|\n" port)
    (for-each (lambda (entry)
                (let* ((lib-name (car entry))
                       (id (lib-id lib-name))
                       (name (lib-name-str lib-name))
                       (desc (lib-description lib-name)))
                  (display "| [`" port)
                  (display (md-escape name) port)
                  (display "`](libraries/" port)
                  (display id port)
                  (display ".md) | " port)
                  (display (md-escape desc) port)
                  (display " |\n" port)))
              scm-libs)
    (newline port)

    (display "## Packages\n\n" port)
    (display "More libraries, to install with `scm install <package>` (see [Packages](tutorials/scm-packages.md)). [All packages](" port)
    (display packages-url port)
    (display ") have their documentation on the site of the package repository.\n\n" port)
    (display "| Package | Description |\n" port)
    (display "|---------|-------------|\n" port)
    (for-each (lambda (p)
                (for-each (lambda (x) (display x port))
                          (list "| [`" (car p) "`](" (package-url (car p)) ") | "
                                (md-escape (cadr p)) " |\n")))
              packages)))

;;; ── DOCX reference (reference.docx) ─────────────────────────────────────────

(define docx-output-file
  (join-path base-dir "documentation" "reference.docx"))

;;; Parse a docstring into an alist of field name -> value string.
;;; Fields: "Syntax", "Library", "Description", "Example".
;;; "Example:" collects all remaining lines as the value.
(define (parse-docstring doc)
  (let ((lines (string-split doc "\n")))
    (let loop ((lines lines) (result '()))
      (if (null? lines)
          (reverse result)
          (let ((line (car lines)))
            (cond ((string-prefix? "Syntax: " line)
                   (loop (cdr lines)
                         (cons (cons "Syntax"
                                     (substring line 8 (string-length line)))
                               result)))
                  ((string-prefix? "Library: " line)
                   (loop (cdr lines)
                         (cons (cons "Library"
                                     (substring line 9 (string-length line)))
                               result)))
                  ((string-prefix? "Description: " line)
                   (loop (cdr lines)
                         (cons (cons "Description"
                                     (substring line 13 (string-length line)))
                               result)))
                  ((or (string=? line "Example:")
                       (string-prefix? "Example: " line))
                   ;; Everything remaining is the example body
                   (let* ((first (if (string=? line "Example:")
                                     ""
                                     (substring line 9 (string-length line))))
                          (rest (cdr lines))
                          (all (if (string=? first "")
                                   rest
                                   (cons first rest))))
                     (reverse (cons (cons "Example" (string-join all "\n"))
                                    result))))
                  (else (loop (cdr lines) result))))))))

;;; Strip up to two leading spaces (docstring indentation convention).
(define (strip-indent-2 s)
  (if (and (>= (string-length s) 2)
           (char=? (string-ref s 0) #\space)
           (char=? (string-ref s 1) #\space))
      (substring s 2 (string-length s))
      s))

;;; Returns #t if s contains at least one non-space character.
(define (non-blank? s)
  (let loop ((cs (string->list s)))
    (cond ((null? cs) #f)
          ((char=? (car cs) #\space) (loop (cdr cs)))
          (else #t))))

;;; Emit one symbol entry as DOCX: heading, index entry, and parsed doc fields.
(define (emit-docx-entry wdoc sym-str doc-string)
  ;; Heading 2 with symbol name + index entry
  (let ((h (document-add-heading! wdoc 2 sym-str)))
    (paragraph-add-index-entry! h sym-str))
  (if (and doc-string (not (string=? doc-string "")))
      (let* ((fields (parse-docstring doc-string))
             (syntax (assoc "Syntax" fields))
             (desc (assoc "Description" fields))
             (ex (assoc "Example" fields)))
        ;; Syntax: monospace, left-indented — the call signature
        (when syntax
          (let ((p (document-add-paragraph! wdoc)))
            (paragraph-set-indent! p 18)
            (paragraph-set-spacing! p 0 2)
            (paragraph-add-run! p (cdr syntax) font: "Courier New" size: 8)))
        ;; Description: proportional font, indented
        (when desc
          (let ((p (document-add-paragraph! wdoc)))
            (paragraph-set-indent! p 18)
            (paragraph-set-spacing! p 0 2)
            (paragraph-add-run! p (cdr desc) size: 9)))
        ;; Example block: italic label then monospace code lines, extra indent
        (when ex
          (let ((code-lines (filter non-blank? (string-split (cdr ex) "\n"))))
            (when (not (null? code-lines))
              (let ((p (document-add-paragraph! wdoc)))
                (paragraph-set-indent! p 18)
                (paragraph-set-spacing! p 0 1)
                (paragraph-add-run! p "Example:" italic size: 8))
              (for-each (lambda (line)
                          (let ((p (document-add-paragraph! wdoc)))
                            (paragraph-set-indent! p 36)
                            (paragraph-set-spacing! p 0 0)
                            (paragraph-add-run! p
                                                (strip-indent-2 line)
                                                font:
                                                "Courier New"
                                                size:
                                                8)))
                        code-lines)))))
      ;; No documentation available
      (let ((p (document-add-paragraph! wdoc)))
        (paragraph-set-indent! p 18)
        (paragraph-add-run! p "(no documentation)" italic size: 9))))

;;; Walk a (scm markdown) AST into the docx, used for library preambles.
;;; Preamble headings are rendered as bold paragraphs (not Word headings) so
;;; they do not pollute the document's heading structure / table of contents.

(define (docx-run! p text bold? italic? mono?)
  (let ((rs (make-run-style)))
    (rs 'set-font-size 9)
    (when bold? (rs 'set-bold #t))
    (when italic? (rs 'set-italic #t))
    (when mono? (rs 'set-font-name "Courier New"))
    (paragraph-add-styled-run! p text rs)))

(define (docx-inlines! p nodes bold? italic?)
  (for-each (lambda (node) (docx-inline! p node bold? italic?)) nodes))

(define (docx-inline! p node bold? italic?)
  (cond ((string? node) (docx-run! p node bold? italic? #f))
        ((pair? node)
         (case (car node)
           ((strong) (docx-inlines! p (cdr node) #t italic?))
           ((emph) (docx-inlines! p (cdr node) bold? #t))
           ((code) (docx-run! p (cadr node) bold? italic? #t))
           ((link)
            (docx-inlines! p (cadr node) bold? italic?)
            (docx-run! p (string-append " (" (caddr node) ")") bold? #t #f))
           ((strike) (docx-inlines! p (cdr node) bold? italic?))
           ((image) (docx-run! p (cadr node) bold? #t #f))
           ((checkbox) (docx-run! p (if (cadr node) "[x] " "[ ] ") bold? italic? #f))
           (else #f)))))

(define (docx-block! wdoc node)
  (case (car node)
    ((heading)
     (let ((p (document-add-paragraph! wdoc)))
       (paragraph-set-spacing! p 4 2)
       (docx-inlines! p (cddr node) #t #f)))
    ((paragraph)
     (let ((p (document-add-paragraph! wdoc)))
       (paragraph-set-spacing! p 0 4)
       (docx-inlines! p (cdr node) #f #f)))
    ((code-block)
     (for-each (lambda (line)
                 (let ((p (document-add-paragraph! wdoc)))
                   (paragraph-set-indent! p 18)
                   (paragraph-set-spacing! p 0 0)
                   (docx-run! p line #f #f #t)))
               (string-split (caddr node) "\n")))
    ((bullet-list)
     (for-each (lambda (it)
                 (let ((p (document-add-paragraph! wdoc)))
                   (paragraph-set-indent! p 18)
                   (paragraph-set-spacing! p 0 1)
                   (docx-run! p "• " #f #f #f)
                   (docx-inlines! p (cdr it) #f #f)))
               (cdr node)))
    ((ordered-list)
     (let loop ((items (cddr node))
                (i (cadr node)))
       (unless (null? items)
         (let ((p (document-add-paragraph! wdoc)))
           (paragraph-set-indent! p 18)
           (paragraph-set-spacing! p 0 1)
           (docx-run! p (string-append (number->string i) ". ") #f #f #f)
           (docx-inlines! p (cdr (car items)) #f #f))
         (loop (cdr items) (+ i 1)))))
    ((blockquote)
     (for-each (lambda (b)
                 (if (eq? (car b) 'paragraph)
                     (let ((p (document-add-paragraph! wdoc)))
                       (paragraph-set-indent! p 24)
                       (paragraph-set-spacing! p 0 2)
                       (docx-inlines! p (cdr b) #f #t))
                     (docx-block! wdoc b)))
               (cdr node)))
    ((thematic-break)
     (let ((p (document-add-paragraph! wdoc)))
       (paragraph-add-styled-run! p "———" (make-run-style))))
    ((table)
     ;; a paragraph per row, the cells at evenly spaced tab stops (the
     ;; Word writer has no tables); the header row bold
     (let* ((header (cdr (caddr node)))
            (rows (map cdr (cdddr node)))
            (k (length header))
            (stops (map (lambda (i) (list (* i (/ 290.0 k)) 'left)) (cdr (iota k)))))
       (define (row! cells bold?)
         (let ((p (document-add-paragraph! wdoc)))
           (paragraph-set-spacing! p 0 1)
           (paragraph-set-tab-stops! p stops)
           (let loop ((cs cells) (first #t))
             (unless (null? cs)
               (unless first (paragraph-add-tab! p))
               (docx-inlines! p (car cs) bold? #f)
               (loop (cdr cs) #f)))))
       (row! header #t)
       (for-each (lambda (r) (row! r #f)) rows)))
    (else #f)))

(define (emit-docx-preamble wdoc markdown-text)
  (for-each (lambda (b) (docx-block! wdoc b)) (parse-markdown markdown-text)))

(define (emit-docx-lib-section wdoc entry)
  (let* ((lib-name (car entry))
         (exports (cdr entry))
         (id (lib-id lib-name))
         (name (lib-name-str lib-name))
         (desc (lib-description lib-name))
         (docs (docs-for-lib id)))
    ;; Library heading (Heading 1 — appears in TOC) + index entry
    (let ((h (document-add-heading! wdoc 1 name)))
      (paragraph-add-index-entry! h name))
    ;; Library description in italic below the heading
    (when (not (string=? desc ""))
      (let ((p (document-add-paragraph! wdoc)))
        (paragraph-set-spacing! p 0 8)
        (paragraph-add-run! p desc italic size: 9)))
    ;; Optional hand-written preamble
    (let ((preamble (read-preamble id)))
      (when preamble (emit-docx-preamble wdoc preamble)))
    ;; Each exported symbol
    (for-each (lambda (sym)
                (let* ((sym-str (symbol->string sym))
                       (doc-entry (find
                                   (lambda (e) (string=? (car e) sym-str))
                                   docs)))
                  (emit-docx-entry wdoc sym-str
                                   (if doc-entry (cdr doc-entry) #f))))
              exports)
    ;; Page break between libraries
    (document-add-page-break! wdoc)))

(let ((wdoc (make-document)))
  (document-set-page-size! wdoc 'a5)
  ;; Page number footer
  (let ((f (document-add-paragraph! wdoc)))
    (paragraph-set-alignment! f 'center)
    (paragraph-add-page-number! f)
    (document-set-footer! wdoc f))
  ;; Title page
  (let ((p (document-add-paragraph! wdoc)))
    (paragraph-set-alignment! p 'center)
    (paragraph-set-spacing! p 54 6)
    (paragraph-add-run! p "Scm Library Reference" bold size: 26))
  (let ((p (document-add-paragraph! wdoc)))
    (paragraph-set-alignment! p 'center)
    (paragraph-set-spacing! p 6 0)
    (paragraph-add-run! p "Scm R7RS Scheme Interpreter" italic size: 10))
  (document-add-page-break! wdoc)

  ;; Table of Contents — shows only Heading 1 (libraries)
  (document-add-table-of-contents! wdoc "Table of Contents" 1)
  (document-add-page-break! wdoc)

  ;; Tutorials
  (unless (null? tutorials)
    (document-add-heading! wdoc 1 "Tutorials")
    (document-add-page-break! wdoc)
    (for-each (lambda (t)
                (document-add-heading! wdoc 1 (tut-title t))
                (let ((p (document-add-paragraph! wdoc)))
                  (paragraph-set-spacing! p 0 8)
                  (paragraph-add-run! p (tut-summary t) italic size: 9))
                ;; the body without its own # title
                (for-each (lambda (b) (docx-block! wdoc b))
                          (remove (lambda (b) (and (eq? (car b) 'heading) (= (cadr b) 1)))
                                  (parse-markdown (tut-body t))))
                (document-add-page-break! wdoc))
              tutorials))

  ;; R7RS Standard Libraries
  (document-add-heading! wdoc 1 "R7RS Standard Libraries")
  (document-add-page-break! wdoc)
  (for-each (lambda (e) (emit-docx-lib-section wdoc e)) r7rs-libs)

  ;; SRFI Libraries
  (document-add-heading! wdoc 1 "SRFI Libraries")
  (document-add-page-break! wdoc)
  (for-each (lambda (e) (emit-docx-lib-section wdoc e)) srfi-libs)

  ;; Scm Extension Libraries
  (document-add-heading! wdoc 1 "Scm Extension Libraries")
  (document-add-page-break! wdoc)
  (for-each (lambda (e) (emit-docx-lib-section wdoc e)) scm-libs)

  ;; Symbol Index
  (document-add-index! wdoc "Symbol Index")

  (document-save wdoc docx-output-file))

;;; ── Multi-page static site (documentation/site/) ─────────────────────────────
;;; A self-contained website: one page per library plus an index, sharing a
;;; combined stylesheet, a copied search script, and a generated search-index.js
;;; (loaded as a plain <script> so the site works straight from file://).

(define site-dir (join-path base-dir "documentation" "site"))
(define site-assets-dir (join-path site-dir "assets"))
(define assets-src-dir (join-path base-dir "documentation" "assets"))

(define (site-head port title)
  (display "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n" port)
  (display "<meta charset=\"UTF-8\">\n" port)
  (display
   "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n"
   port)
  (display "<title>" port)
  (display (html-escape title) port)
  (display "</title>\n" port)
  (display "<link rel=\"stylesheet\" href=\"assets/style.css\">\n" port)
  (display "</head>\n<body>\n\n" port))

(define (site-header port)
  (display
   "<header>\n  <div>\n    <h1><a href=\"index.html\">Dabscm Library Reference</a></h1>\n    <a class=\"header-link\" href=\"tutorials.html\">Tutorials</a>\n  </div>\n  <div class=\"search-wrap\">\n    <input type=\"search\" id=\"search\" placeholder=\"Search identifiers&hellip;\" autocomplete=\"off\" spellcheck=\"false\">\n    <div class=\"search-results\" id=\"search-results\"></div>\n  </div>\n</header>\n\n"
   port))

(define (site-scripts port)
  (display
   "<script src=\"assets/search-index.js\"></script>\n<script src=\"assets/search.js\"></script>\n</body>\n</html>\n"
   port))

(define (site-nav-section port title libs active-id)
  (display "  <h2>" port)
  (display title port)
  (display "</h2>\n" port)
  (for-each (lambda (e)
              (let* ((lib-name (car e))
                     (id (lib-id lib-name))
                     (class (symbol->string (lib-category lib-name))))
                (display "  <a href=\"" port)
                (display id port)
                (display ".html\" class=\"" port)
                (display class port)
                (when (string=? id active-id) (display " active" port))
                (display "\">" port)
                (display (html-escape (lib-name-str lib-name)) port)
                (display "</a>\n" port)))
            libs))

(define (site-nav port active-id)
  (display "<nav>\n" port)
  (site-nav-section port "R7RS Standard" r7rs-libs active-id)
  (site-nav-section port "SRFI Libraries" srfi-libs active-id)
  (site-nav-section port "Scm Extensions" scm-libs active-id)
  (display "  <h2><a href=\"index.html#sec-packages\">Packages</a></h2>\n" port)
  (display "</nav>\n\n" port))

(define (category-crumb class)
  ;; (label . index-section-anchor) for a library's category.
  (cond ((string=? class "r7rs") (cons "R7RS Standard" "sec-r7rs"))
        ((string=? class "srfi") (cons "SRFI Libraries" "sec-srfi"))
        (else (cons "Scm Extensions" "sec-scm"))))

(define (site-breadcrumb port class name)
  (let ((crumb (category-crumb class)))
    (display "<nav class=\"breadcrumb\" aria-label=\"Breadcrumb\">\n" port)
    (display "  <a href=\"index.html\">All libraries</a>\n" port)
    (display "  <span class=\"sep\">&rsaquo;</span>\n" port)
    (display "  <a href=\"index.html#" port)
    (display (cdr crumb) port)
    (display "\">" port)
    (display (html-escape (car crumb)) port)
    (display "</a>\n" port)
    (display "  <span class=\"sep\">&rsaquo;</span>\n" port)
    (display "  <span class=\"current\">" port)
    (display (html-escape name) port)
    (display "</span>\n</nav>\n\n" port)))

(define (site-nav-bindings port exports)
  (display "<nav class=\"toc\">\n" port)
  (display "  <h2>Bindings</h2>\n" port)
  (let loop ((syms exports) (i 0))
    (unless (null? syms)
      (let ((sym-str (symbol->string (car syms))))
        (display "  <a href=\"#e" port)
        (display (number->string i) port)
        (display "\" data-name=\"" port)
        (display (html-escape sym-str) port)
        (display "\">" port)
        (display (html-escape sym-str) port)
        (display "</a>\n" port))
      (loop (cdr syms) (+ i 1))))
  (display "</nav>\n\n" port))

(define (site-index-section port heading badge-class badge-label libs)
  (display "<div class=\"section-heading\" id=\"sec-" port)
  (display badge-class port)
  (display "\">\n  <h2>" port)
  (display heading port)
  (display "</h2>\n  <hr>\n  <span class=\"badge badge-" port)
  (display badge-class port)
  (display "\">" port)
  (display badge-label port)
  (display "</span>\n</div>\n\n" port)
  (display "<div class=\"lib-grid\">\n" port)
  (for-each (lambda (e)
              (let* ((lib-name (car e))
                     (id (lib-id lib-name))
                     (class (symbol->string (lib-category lib-name))))
                (display "  <a class=\"lib-card " port)
                (display class port)
                (display "\" href=\"" port)
                (display id port)
                (display ".html\">\n" port)
                (display "    <span class=\"name\">" port)
                (display (html-escape (lib-name-str lib-name)) port)
                (display "</span>\n" port)
                (display "    <span class=\"desc\">" port)
                (display (html-escape (lib-description lib-name)) port)
                (display "</span>\n  </a>\n" port)))
            libs)
  (display "</div>\n\n" port))

;; cards that lead to the pages of the packages on the repository's site
(define (site-index-packages port)
  (define (card href name desc)
    (for-each (lambda (x) (display x port))
              (list "  <a class=\"lib-card package\" href=\"" href "\">\n"
                    "    <span class=\"name\">" (html-escape name) "</span>\n"
                    "    <span class=\"desc\">" (html-escape desc) "</span>\n  </a>\n")))
  (display "<div class=\"section-heading\" id=\"sec-packages\">\n  <h2>Packages</h2>\n  <hr>\n</div>\n\n" port)
  (display "<p class=\"intro\">More libraries, to install with <code>scm install</code>: see the <a href=\"tutorial-scm-packages.html\">tutorial</a>. Their documentation is on the site of the package repository.</p>\n\n" port)
  (display "<div class=\"lib-grid\">\n" port)
  (for-each (lambda (p) (card (package-url (car p)) (car p) (cadr p))) packages)
  (card packages-url "All packages" "The list of the package repository")
  (display "</div>\n\n" port))

(define (emit-site-index)
  (call-with-output-file (join-path site-dir "index.html")
    (lambda (port)
      (site-head port "Dabscm Library Reference")
      (site-header port)
      (display "<div class=\"layout\">\n\n" port)
      (site-nav port "")
      (display "<main>\n\n" port)
      (display
       "<p class=\"intro\">A browsable reference for the scm interpreter's libraries — "
       port)
      (display (number->string (length r7rs-libs)) port)
      (display " R7RS, " port)
      (display (number->string (length srfi-libs)) port)
      (display " SRFI, and " port)
      (display (number->string (length scm-libs)) port)
      (display
       " extension libraries. Pick a library below, or use the search box to jump straight to any binding.</p>\n\n"
       port)
      (when (pair? tutorials)
        (display "<a class=\"start-here\" href=\"tutorials.html\"><span class=\"name\">New to dabscm or Scheme? Start with the tutorials</span><span class=\"desc\">" port)
        (display (number->string (length tutorials)) port)
        (display " tutorials: Scheme basics, strings, files, hash tables, dates, JSON, threads and more, every example tested.</span></a>\n\n" port))
      (site-index-section port "R7RS Standard Libraries" "r7rs" "R7RS"
                          r7rs-libs)
      (site-index-section port "SRFI Libraries" "srfi" "SRFI" srfi-libs)
      (site-index-section port "Scm Extension Libraries" "scm" "scm" scm-libs)
      (site-index-packages port)
      (display "</main>\n</div>\n\n" port)
      (site-scripts port))))

(define (emit-site-lib-page entry)
  (let* ((lib-name (car entry))
         (exports (cdr entry))
         (id (lib-id lib-name))
         (class (symbol->string (lib-category lib-name)))
         (name (lib-name-str lib-name))
         (desc (lib-description lib-name))
         (docs (docs-for-lib id))
         (preamble (read-preamble id)))
    (call-with-output-file (join-path site-dir (string-append id ".html"))
      (lambda (port)
        (site-head port (string-append name " — Dabscm Library Reference"))
        (site-header port)
        (display "<div class=\"layout\">\n\n" port)
        (site-nav-bindings port exports)
        (display "<main>\n\n" port)
        (site-breadcrumb port class name)
        (display "<div class=\"lib-title " port)
        (display class port)
        (display "\">" port)
        (display (html-escape name) port)
        (display "</div>\n" port)
        (when (not (string=? desc ""))
          (display "<p class=\"lib-sub\">" port)
          (display (html-escape desc) port)
          (display "</p>\n" port))
        (let ((ts (tutorials-for-lib lib-name)))
          (unless (null? ts)
            (display "<p class=\"lib-tutorials\">Tutorials: " port)
            (display (string-join
                      (map (lambda (t)
                             (string-append "<a href=\"" (tut-page (tut-id t)) "\">"
                                            (html-escape (tut-title t)) "</a>"))
                           ts)
                      ", ")
                     port)
            (display "</p>\n" port)))
        (when preamble
          (display "<div class=\"lib-preamble\">\n" port)
          (display (linkify-preamble (rewrite-hrefs (markdown->html preamble) preamble-link-target) id) port)
          (display "\n</div>\n" port))
        (display
         "<div class=\"toolbar\"><input type=\"search\" id=\"export-filter\" placeholder=\"Filter exports in this library&hellip;\" autocomplete=\"off\" spellcheck=\"false\"></div>\n"
         port)
        (display "<p class=\"export-count\">" port)
        (display (number->string (length exports)) port)
        (display " bindings</p>\n\n" port)
        (let loop ((syms exports) (i 0))
          (unless (null? syms)
            (let* ((sym (car syms))
                   (sym-str (symbol->string sym))
                   (de (find (lambda (e) (string=? (car e) sym-str)) docs))
                   (doc (and de (cdr de))))
              (display "<div class=\"entry\" id=\"e" port)
              (display (number->string i) port)
              (display "\" data-name=\"" port)
              (display (html-escape sym-str) port)
              (display "\">\n" port)
              (display "  <div class=\"entry-name\">" port)
              (display (html-escape sym-str) port)
              (display "</div>\n" port)
              (if (and doc (not (string=? doc "")))
                  (begin
                    (display "  <pre class=\"entry-doc\">" port)
                    (display (html-escape doc) port)
                    (display "</pre>\n" port))
                  (display "  <div class=\"nodoc\">(no documentation)</div>\n"
                           port))
              (display "</div>\n" port))
            (loop (cdr syms) (+ i 1))))
        (display "\n</main>\n</div>\n\n" port)
        (site-scripts port)))))

(define (site-nav-tutorials port active-id headings)
  (display "<nav class=\"tutorial-nav\">\n" port)
  (display "  <h2><a href=\"tutorials.html\">Tutorials</a></h2>\n" port)
  (for-each
   (lambda (part)
     (let ((ts (filter (lambda (t) (string=? (tut-part t) (car part))) tutorials)))
       (unless (null? ts)
         (display "  <h3>" port)
         (display (cdr part) port)
         (display "</h3>\n" port)
         (for-each (lambda (t)
                     (display "  <a href=\"" port)
                     (display (tut-page (tut-id t)) port)
                     (display "\"" port)
                     (when (string=? (tut-id t) active-id) (display " class=\"active\"" port))
                     (display ">" port)
                     (display (html-escape (tut-title t)) port)
                     (display "</a>\n" port)
                     (when (and (string=? (tut-id t) active-id) (pair? headings))
                       (for-each (lambda (h)
                                   (display "    <a class=\"sub\" href=\"#" port)
                                   (display (cdr h) port)
                                   (display "\">" port)
                                   (display (html-escape (car h)) port)
                                   (display "</a>\n" port))
                                 headings)))
                   ts))))
   tutorial-parts)
  (display "  <h2><a href=\"index.html\">Library reference</a></h2>\n" port)
  (display "</nav>\n\n" port))

(define (emit-site-tutorial-page t prev next)
  (call-with-output-file (join-path site-dir (tut-page (tut-id t)))
    (lambda (port)
      (site-head port (string-append (tut-title t) " — Dabscm Tutorials"))
      (site-header port)
      (display "<div class=\"layout\">\n\n" port)
      (site-nav-tutorials port (tut-id t) (tutorial-headings (tut-body t)))
      (display "<main class=\"tutorial\">\n\n" port)
      (display "<nav class=\"breadcrumb\" aria-label=\"Breadcrumb\">\n" port)
      (display "  <a href=\"tutorials.html\">Tutorials</a>\n  <span class=\"sep\">&rsaquo;</span>\n" port)
      (display "  <a href=\"tutorials.html#" port)
      (display (tut-part t) port)
      (display "\">" port)
      (display (part-label (tut-part t)) port)
      (display "</a>\n  <span class=\"sep\">&rsaquo;</span>\n  <span class=\"current\">" port)
      (display (html-escape (tut-title t)) port)
      (display "</span>\n</nav>\n\n" port)
      (display "<div class=\"lib-preamble tutorial-body\">\n" port)
      (display (tutorial-html (tut-body t)) port)
      (display "\n</div>\n" port)
      (let ((libs (filter-map (lambda (l)
                                (and (find (lambda (e) (equal? (car e) l)) lib-data) l))
                              (tut-libraries t))))
        (unless (null? libs)
          (display "<p class=\"tutorial-libs\">Reference: " port)
          (display (string-join
                    (map (lambda (l)
                           (string-append "<a href=\"" (lib-id l) ".html\"><code>"
                                          (html-escape (lib-name-str l)) "</code></a>"))
                         libs)
                    ", ")
                   port)
          (display "</p>\n" port)))
      (display "<nav class=\"prev-next\">\n" port)
      (when prev
        (display "  <a class=\"prev\" href=\"" port)
        (display (tut-page (tut-id prev)) port)
        (display "\">&larr; " port)
        (display (html-escape (tut-title prev)) port)
        (display "</a>\n" port))
      (when next
        (display "  <a class=\"next\" href=\"" port)
        (display (tut-page (tut-id next)) port)
        (display "\">" port)
        (display (html-escape (tut-title next)) port)
        (display " &rarr;</a>\n" port))
      (display "</nav>\n\n</main>\n</div>\n\n" port)
      (site-scripts port))))

;; the tutorial index: README.md, then the tutorials by library
(define (emit-site-tutorials-index)
  (call-with-output-file (join-path site-dir "tutorials.html")
    (lambda (port)
      (site-head port "Dabscm Tutorials")
      (site-header port)
      (display "<div class=\"layout\">\n\n" port)
      (site-nav-tutorials port "" '())
      (display "<main class=\"tutorial\">\n\n" port)
      (display "<div class=\"lib-preamble tutorial-body\">\n" port)
      (let ((readme (join-path tutorials-dir "README.md")))
        (when (file-exists? readme)
          (display (tutorial-html (file->string readme)) port)))
      ;; anchors for the breadcrumb links of the parts
      (for-each (lambda (part)
                  (display "<span id=\"" port)
                  (display (car part) port)
                  (display "\"></span>" port))
                tutorial-parts)
      (let ((rows (filter-map
                   (lambda (e)
                     (let ((ts (tutorials-for-lib (car e))))
                       (and (pair? ts) (cons (car e) ts))))
                   lib-data)))
        (unless (null? rows)
          (display "\n<h2 id=\"by-library\">Tutorials by library</h2>\n<table>\n<thead>\n<tr><th>library</th><th>tutorials</th></tr>\n</thead>\n<tbody>\n" port)
          (for-each (lambda (r)
                      (display "<tr><td><a href=\"" port)
                      (display (lib-id (car r)) port)
                      (display ".html\"><code>" port)
                      (display (html-escape (lib-name-str (car r))) port)
                      (display "</code></a></td><td>" port)
                      (display (string-join
                                (map (lambda (t)
                                       (string-append "<a href=\"" (tut-page (tut-id t)) "\">"
                                                      (html-escape (tut-title t)) "</a>"))
                                     (cdr r))
                                ", ")
                               port)
                      (display "</td></tr>\n" port))
                    rows)
          (display "</tbody>\n</table>\n" port)))
      (display "\n</div>\n</main>\n</div>\n\n" port)
      (site-scripts port))))

(define (emit-site-search-index)
  (call-with-output-file (join-path site-assets-dir "search-index.js")
    (lambda (port)
      (display "window.SEARCH_INDEX = [\n" port)
      ;; tutorials and their sections
      (for-each (lambda (t)
                  (display "{\"k\":\"tut\",\"n\":\"" port)
                  (display (js-escape (tut-title t)) port)
                  (display "\",\"l\":\"tutorial\",\"id\":\"" port)
                  (display (js-escape (string-append "tutorial-" (tut-id t))) port)
                  (display "\"},\n" port)
                  (for-each (lambda (h)
                              (display "{\"k\":\"tut\",\"n\":\"" port)
                              (display (js-escape (car h)) port)
                              (display "\",\"l\":\"" port)
                              (display (js-escape (tut-title t)) port)
                              (display "\",\"id\":\"" port)
                              (display (js-escape (string-append "tutorial-" (tut-id t))) port)
                              (display "\",\"a\":\"" port)
                              (display (js-escape (cdr h)) port)
                              (display "\"},\n" port))
                            (tutorial-headings (tut-body t))))
                tutorials)
      ;; one entry per library
      (for-each (lambda (e)
                  (let* ((lib-name (car e))
                         (id (lib-id lib-name)))
                    (display "{\"k\":\"lib\",\"n\":\"" port)
                    (display (js-escape (lib-name-str lib-name)) port)
                    (display "\",\"l\":\"" port)
                    (display (js-escape (lib-description lib-name)) port)
                    (display "\",\"id\":\"" port)
                    (display id port)
                    (display "\"},\n" port)))
                lib-data)
      ;; one entry per exported binding
      (for-each (lambda (e)
                  (let* ((lib-name (car e))
                         (exports (cdr e))
                         (id (lib-id lib-name))
                         (label (js-escape (lib-name-str lib-name))))
                    (let loop ((syms exports) (i 0))
                      (unless (null? syms)
                        (display "{\"k\":\"sym\",\"n\":\"" port)
                        (display (js-escape (symbol->string (car syms))) port)
                        (display "\",\"l\":\"" port)
                        (display label port)
                        (display "\",\"id\":\"" port)
                        (display id port)
                        (display "\",\"a\":\"e" port)
                        (display (number->string i) port)
                        (display "\"},\n" port)
                        (loop (cdr syms) (+ i 1))))))
                lib-data)
      (display "];\n" port))))

;; Build the site.
(unless (directory-exists? site-dir) (make-directory site-dir))
(unless (directory-exists? site-assets-dir) (make-directory site-assets-dir))

;; Remove previously generated pages (a library may have been deleted).
(for-each (lambda (f)
            (when (string-suffix? ".html" f)
              (delete-file (join-path site-dir f))))
          (directory-files site-dir))

;; Combined stylesheet: base theme + site-specific rules.
(call-with-output-file (join-path site-assets-dir "style.css")
  (lambda (port)
    (display (file->string (join-path assets-src-dir "style.css")) port)
    (newline port)
    (display (file->string (join-path assets-src-dir "site.css")) port)))

;; Static search behaviour, copied verbatim.
(copy-file (join-path assets-src-dir "search.js")
           (join-path site-assets-dir "search.js"))

(display "site: search index\n")
(emit-site-search-index)
(display "site: index page\n")
(emit-site-index)
(display "site: library pages\n")
(for-each emit-site-lib-page lib-data)
(display "site: tutorials\n")
(emit-site-tutorials-index)
(let loop ((ts tutorials) (prev #f))
  (unless (null? ts)
    (emit-site-tutorial-page (car ts) prev (and (pair? (cdr ts)) (cadr ts)))
    (loop (cdr ts) (car ts))))

(display "done")
(newline)
