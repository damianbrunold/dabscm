# Scm Library Reference

New to dabscm or Scheme? Start with the [tutorials](tutorials/README.md).

## R7RS Standard Libraries

| Library | Description |
|---------|-------------|
| [`(scheme base)`](libraries/scheme-base.md) | R7RS base library — core forms and procedures |
| [`(scheme case-lambda)`](libraries/scheme-case-lambda.md) | Case-lambda for multi-arity procedures |
| [`(scheme char)`](libraries/scheme-char.md) | Character classification and case operations |
| [`(scheme complex)`](libraries/scheme-complex.md) | Complex number arithmetic |
| [`(scheme cxr)`](libraries/scheme-cxr.md) | Compositions of car and cdr up to 4 levels deep |
| [`(scheme eval)`](libraries/scheme-eval.md) | Evaluation of Scheme expressions |
| [`(scheme file)`](libraries/scheme-file.md) | File-based port operations |
| [`(scheme inexact)`](libraries/scheme-inexact.md) | Inexact number operations and trigonometry |
| [`(scheme lazy)`](libraries/scheme-lazy.md) | Lazy evaluation and promises |
| [`(scheme load)`](libraries/scheme-load.md) | Loading Scheme source files |
| [`(scheme process-context)`](libraries/scheme-process-context.md) | Process exit and context |
| [`(scheme r5rs)`](libraries/scheme-r5rs.md) | Full R5RS compatibility library |
| [`(scheme read)`](libraries/scheme-read.md) | Reading Scheme data from ports |
| [`(scheme repl)`](libraries/scheme-repl.md) | REPL environment access |
| [`(scheme time)`](libraries/scheme-time.md) | Timestamps and time formatting |
| [`(scheme write)`](libraries/scheme-write.md) | Writing and displaying values to ports |

## SRFI Libraries

| Library | Description |
|---------|-------------|
| [`(srfi 1)`](libraries/srfi-1.md) | SRFI-1 — List library: fold, any, every, take, drop, iota, lset ops |
| [`(srfi 2)`](libraries/srfi-2.md) | SRFI-2 — and-let*: short-circuiting let |
| [`(srfi 8)`](libraries/srfi-8.md) | SRFI-8 — receive: binding multiple values |
| [`(srfi 9)`](libraries/srfi-9.md) | SRFI-9 — Record types (re-export from scheme base) |
| [`(srfi 13)`](libraries/srfi-13.md) | SRFI-13 — String library: predicate-based string operations |
| [`(srfi 14)`](libraries/srfi-14.md) | SRFI-14 — Character sets: predicate-wrapped char-set type |
| [`(srfi 18)`](libraries/srfi-18.md) | SRFI-18 — Multithreading: threads, mutexes, condition variables |
| [`(srfi 19)`](libraries/srfi-19.md) | SRFI-19 — Time data types and procedures: time, date, Julian Day, formatting |
| [`(srfi 26)`](libraries/srfi-26.md) | SRFI-26 — cut/cute: partial application via slot notation |
| [`(srfi 27)`](libraries/srfi-27.md) | SRFI-27 — Sources of random bits: random integers and reals, seedable random sources |
| [`(srfi 28)`](libraries/srfi-28.md) | SRFI-28 — Basic format strings |
| [`(srfi 39)`](libraries/srfi-39.md) | SRFI-39 — Parameter objects (re-export from scheme base) |
| [`(srfi 48)`](libraries/srfi-48.md) | SRFI-48 — Intermediate format strings: display, write, numeric bases, pretty-print |
| [`(srfi 64)`](libraries/srfi-64.md) | SRFI-64 — A Scheme API for test suites |
| [`(srfi 69)`](libraries/srfi-69.md) | SRFI-69 — Basic hash tables with eq?/eqv?/equal? support |
| [`(srfi 95)`](libraries/srfi-95.md) | SRFI-95 — Sorting and merging: polymorphic sort, merge with optional key |
| [`(srfi 98)`](libraries/srfi-98.md) | SRFI-98 — Environment variables |
| [`(srfi 111)`](libraries/srfi-111.md) | SRFI-111 — Boxes: mutable single-value containers |
| [`(srfi 125)`](libraries/srfi-125.md) | SRFI-125 — Intermediate hash tables: comparator-based hash tables with mapping, folding, and set operations |
| [`(srfi 128)`](libraries/srfi-128.md) | SRFI-128 — Comparators: bundled type-test, equality, ordering, and hash procedures |
| [`(srfi 132)`](libraries/srfi-132.md) | SRFI-132 — Sort libraries: list/vector sort, merge, select, median |
| [`(srfi 133)`](libraries/srfi-133.md) | SRFI-133 — Vector libraries |
| [`(srfi 151)`](libraries/srfi-151.md) | SRFI-151 — Bitwise operations: logic, shifts, fields, and folds on exact integers |
| [`(srfi 158)`](libraries/srfi-158.md) | SRFI-158 — Generators and accumulators: lazy sequences, composable pipelines, and value collectors |
| [`(srfi 194)`](libraries/srfi-194.md) | SRFI-194 — Random data generators: uniform and non-uniform distributions as generators |
| [`(srfi 271)`](libraries/srfi-271.md) | SRFI-271 — Random ports: cryptographically random bytes as a binary input port |
| [`(srfi 271 determinized)`](libraries/srfi-271-determinized.md) | SRFI-271 — Determinized random ports: seedable ports with saveable state (ChaCha20) |
| [`(srfi 271 determinized chacha20)`](libraries/srfi-271-determinized-chacha20.md) | SRFI-271 — Determinized random ports using ChaCha20 |
| [`(srfi 271 randomized)`](libraries/srfi-271-randomized.md) | SRFI-271 — Randomized random ports (same as (srfi 271)) |

## Scm Extension Libraries

| Library | Description |
|---------|-------------|
| [`(scm archive)`](libraries/scm-archive.md) | Archive and compression — tar, gzip, bzip2, xz, and zip operations |
| [`(scm args)`](libraries/scm-args.md) | Declarative command-line argument parsing — options, flags, positionals, typed values |
| [`(scm bytevector)`](libraries/scm-bytevector.md) | Multi-byte integers and IEEE floats in bytevectors, either byte order |
| [`(scm cfb)`](libraries/scm-cfb.md) | Compound File Binary (OLE2) reading — the container of .msg, .doc, .xls |
| [`(scm charset)`](libraries/scm-charset.md) | Character sets of mail and older documents — windows-1252, iso-8859-x, utf-16 |
| [`(scm codec)`](libraries/scm-codec.md) | MIME transfer encodings — quoted-printable, lenient base64 |
| [`(scm compile)`](libraries/scm-compile.md) | Compiler introspection, bytecode access, and type predicates |
| [`(scm compression)`](libraries/scm-compression.md) | Data compression and decompression |
| [`(scm crypto jwt)`](libraries/scm-crypto-jwt.md) | JSON Web Tokens — HS, RS, PS and ES algorithms, claims checks, JWKS |
| [`(scm crypto keys)`](libraries/scm-crypto-keys.md) | Keys as PEM and JWK — reading OpenSSL keys, JWKS, key information |
| [`(scm crypto otp)`](libraries/scm-crypto-otp.md) | One-time passwords — TOTP and HOTP for authenticator apps, base32, otpauth URIs |
| [`(scm crypto password)`](libraries/scm-crypto-password.md) |  |
| [`(scm crypto token)`](libraries/scm-crypto-token.md) |  |
| [`(scm crypto)`](libraries/scm-crypto.md) | Hashes, HMAC, ciphers, signatures (RSA, ECDSA), random bytes, Base64 and hex |
| [`(scm csv)`](libraries/scm-csv.md) | CSV parsing |
| [`(scm data cluster)`](libraries/scm-data-cluster.md) | Similarity, graphs and clustering — cosine/Jaccard, k-NN graphs, Louvain, hclust, k-means |
| [`(scm data core)`](libraries/scm-data-core.md) | Data-frame base — missing value na, calendar dates, type inference |
| [`(scm data expr)`](libraries/scm-data-expr.md) | Column expressions for data-frame verbs — vocabulary and compiler |
| [`(scm data format)`](libraries/scm-data-format.md) | Number, percent and date formatting with thousands separators |
| [`(scm data frame)`](libraries/scm-data-frame.md) | Column-oriented data frames — construction, access, printing |
| [`(scm data io)`](libraries/scm-data-io.md) | Data frames from and to CSV, XLSX, JSON, s-expression lines, SQL results, shapefiles, GeoJSON |
| [`(scm data plot)`](libraries/scm-data-plot.md) | ggplot-style charts and maps rendered to SVG, PNG and PDF |
| [`(scm data r)`](libraries/scm-data-r.md) | Translating analysis code between R (tidyverse) and (scm data), both ways |
| [`(scm data report)`](libraries/scm-data-report.md) | Reports with tables and charts rendered to HTML, Markdown and PDF |
| [`(scm data stats)`](libraries/scm-data-stats.md) | Descriptive statistics — quantiles, correlation, frequency tables, regression |
| [`(scm data tests)`](libraries/scm-data-tests.md) | Distributions and hypothesis tests as in R — t, Wilcoxon, chi-squared, Fisher, lm, … |
| [`(scm data verbs)`](libraries/scm-data-verbs.md) | dplyr/tidyr-style data-frame verbs — where, mutate, summarise, joins, pivots |
| [`(scm data)`](libraries/scm-data.md) | Data analysis in one import — frames, verbs, stats, tests, IO, charts, maps, reports |
| [`(scm database migrations)`](libraries/scm-database-migrations.md) | Forward-only SQL migration runner |
| [`(scm database postgres)`](libraries/scm-database-postgres.md) | PostgreSQL client — queries, cursors, pools, TLS (sslmode), postgres:// URIs |
| [`(scm database sqlserver)`](libraries/scm-database-sqlserver.md) | SQL Server database connectivity |
| [`(scm datetime)`](libraries/scm-datetime.md) | Date and time operations |
| [`(scm deb webapp)`](libraries/scm-deb-webapp.md) | Debian package for a dabscm web application (systemd, /opt + /etc + /var/lib) |
| [`(scm deb)`](libraries/scm-deb.md) | Debian packages in pure Scheme — tar, ar and .deb writers |
| [`(scm dict)`](libraries/scm-dict.md) | Dictionary / associative map operations |
| [`(scm doc)`](libraries/scm-doc.md) | Documentation access |
| [`(scm duration)`](libraries/scm-duration.md) | Duration string parsing and formatting (seconds, minutes, hours, days) |
| [`(scm feed)`](libraries/scm-feed.md) | Atom and RSS 2.0 feed parsing |
| [`(scm fonts dejavu)`](libraries/scm-fonts-dejavu.md) | DejaVu Sans and Sans Bold glyph outlines (Latin, Greek, Cyrillic), built in for text rendering |
| [`(scm fonts inter)`](libraries/scm-fonts-inter.md) | Inter Regular and Black glyph outlines (Latin, Greek, Cyrillic) with ZH design features, built in for text rendering |
| [`(scm fonts roboto-slab)`](libraries/scm-fonts-roboto-slab.md) | Roboto Slab Regular and Bold glyph outlines (Latin, Greek, Cyrillic), built in for text rendering |
| [`(scm fonts)`](libraries/scm-fonts.md) | Fonts by family name from font files: the dabscm-fonts package or any directory or zip of .ttf files |
| [`(scm fs-find)`](libraries/scm-fs-find.md) | Filesystem traversal and reporting — find-file, tree, du, df, xargs |
| [`(scm fs)`](libraries/scm-fs.md) | Filesystem operations — paths, directories, files |
| [`(scm geiser)`](libraries/scm-geiser.md) |  |
| [`(scm geo shapefile)`](libraries/scm-geo-shapefile.md) | Reading ESRI shapefiles and dBASE tables |
| [`(scm geo topojson)`](libraries/scm-geo-topojson.md) | TopoJSON: writing with shared arcs, simplification and quantization; reading |
| [`(scm geo topology)`](libraries/scm-geo-topology.md) | Planar graphs of polygon layers — overlay, dissolve, gap and sliver cleanup |
| [`(scm geo)`](libraries/scm-geo.md) | Planar geometry of features — rings, areas, simplification, label points, GeoJSON |
| [`(scm glob)`](libraries/scm-glob.md) | Filename globbing and pattern matching |
| [`(scm html builder)`](libraries/scm-html-builder.md) | SXML-shaped HTML5 builder with automatic escaping |
| [`(scm html parser)`](libraries/scm-html-parser.md) | Forgiving HTML parser producing SXML, as browsers read pages |
| [`(scm html)`](libraries/scm-html.md) | HTML escaping, unescaping and tag stripping |
| [`(scm image)`](libraries/scm-image.md) | Image decoding (PNG, JPEG, GIF, BMP), resizing, cropping, EXIF orientation, PNG, JPEG and BMP encoding |
| [`(scm ini)`](libraries/scm-ini.md) | INI, .env and Java .properties files — reading, writing, editing in place |
| [`(scm io)`](libraries/scm-io.md) | Extended I/O — formatting, port utilities, property lists |
| [`(scm json simple)`](libraries/scm-json-simple.md) | High-level JSON codec — parse and serialize JSON as Scheme data |
| [`(scm json)`](libraries/scm-json.md) | JSON file reading |
| [`(scm kv)`](libraries/scm-kv.md) | Embedded key-value database in one file — transactions, ordered keys, crash-safe commits |
| [`(scm list)`](libraries/scm-list.md) | Extended list operations — higher-order, sorting, accessors |
| [`(scm log)`](libraries/scm-log.md) | Structured single-line logging — levels, fields, journald and JSON, rotating files |
| [`(scm macro)`](libraries/scm-macro.md) | Non-standard macros and meta-programming utilities |
| [`(scm markdown)`](libraries/scm-markdown.md) | Markdown parser and HTML renderer (CommonMark subset with GitHub's extensions) |
| [`(scm match)`](libraries/scm-match.md) | Pattern matching |
| [`(scm math)`](libraries/scm-math.md) | Math constants and non-standard numeric operations |
| [`(scm mbox)`](libraries/scm-mbox.md) | Reading mbox mail folders, one message at a time |
| [`(scm mime)`](libraries/scm-mime.md) | Reading e-mail — headers, addresses, MIME parts, body text, attachments |
| [`(scm module)`](libraries/scm-module.md) | Module system — import, export, search paths, introspection |
| [`(scm net email)`](libraries/scm-net-email.md) |  |
| [`(scm net http client)`](libraries/scm-net-http-client.md) | HTTP client — GET, POST, and other request methods |
| [`(scm net http cookies)`](libraries/scm-net-http-cookies.md) | HTTP cookie header parsing and Set-Cookie formatting |
| [`(scm net http forms)`](libraries/scm-net-http-forms.md) | application/x-www-form-urlencoded form and query parsing |
| [`(scm net http middleware)`](libraries/scm-net-http-middleware.md) |  |
| [`(scm net http multipart)`](libraries/scm-net-http-multipart.md) | multipart/form-data parsing (RFC 7578) |
| [`(scm net http request)`](libraries/scm-net-http-request.md) | HTTP request construction and accessors |
| [`(scm net http response)`](libraries/scm-net-http-response.md) | HTTP response construction and accessors |
| [`(scm net http route)`](libraries/scm-net-http-route.md) | HTTP request routing for servers |
| [`(scm net http server)`](libraries/scm-net-http-server.md) | HTTP server — listen, accept, and serve requests |
| [`(scm net http session)`](libraries/scm-net-http-session.md) |  |
| [`(scm net http static)`](libraries/scm-net-http-static.md) |  |
| [`(scm net imap)`](libraries/scm-net-imap.md) | IMAP client — mailboxes, search, fetch, flags, move, append; TLS and OAuth 2.0 |
| [`(scm net-remote)`](libraries/scm-net-remote.md) | Remote operations — curl, wget, ssh, scp, rsync |
| [`(scm net smtp)`](libraries/scm-net-smtp.md) |  |
| [`(scm net sockets)`](libraries/scm-net-sockets.md) | TCP and Unix domain sockets — listen, accept, connect |
| [`(scm net websocket)`](libraries/scm-net-websocket.md) | WebSocket client and server — also in HTTP servers via http-websocket-upgrade |
| [`(scm odf reader)`](libraries/scm-odf-reader.md) | OpenDocument reading — text, sheets, slides, properties (ODT/ODS/ODP) |
| [`(scm odf spreadsheet)`](libraries/scm-odf-spreadsheet.md) | ODF spreadsheet creation (ODS format) |
| [`(scm odf writer)`](libraries/scm-odf-writer.md) | ODF text document creation (ODT format) |
| [`(scm ooxml docprops-reader)`](libraries/scm-ooxml-docprops-reader.md) | Document properties reading — title, author, dates of DOCX/XLSX/PPTX |
| [`(scm ooxml docprops)`](libraries/scm-ooxml-docprops.md) | Document properties (docProps) for XLSX/DOCX |
| [`(scm ooxml excel-reader)`](libraries/scm-ooxml-excel-reader.md) | Excel workbook reading (OOXML/XLSX format) |
| [`(scm ooxml excel template)`](libraries/scm-ooxml-excel-template.md) |  |
| [`(scm ooxml excel)`](libraries/scm-ooxml-excel.md) | Excel workbook and worksheet creation (OOXML/XLSX format) |
| [`(scm ooxml presentation-reader)`](libraries/scm-ooxml-presentation-reader.md) | PowerPoint text reading — slides, titles, notes (OOXML/PPTX format) |
| [`(scm ooxml presentation)`](libraries/scm-ooxml-presentation.md) |  |
| [`(scm ooxml word-reader)`](libraries/scm-ooxml-word-reader.md) | Word document text reading (OOXML/DOCX format) |
| [`(scm ooxml word)`](libraries/scm-ooxml-word.md) | Word document creation (OOXML/DOCX format) |
| [`(scm outlook msg)`](libraries/scm-outlook-msg.md) | Outlook .msg reading — mails with recipients, bodies, attachments |
| [`(scm package)`](libraries/scm-package.md) | Installing and publishing packages: scm install, scm pkg |
| [`(scm pdf edit)`](libraries/scm-pdf-edit.md) | PDF editing — merge, split, extract, delete, rotate pages; overlays, stamps, n-up |
| [`(scm pdf reader)`](libraries/scm-pdf-reader.md) | PDF reading — objects, pages, info, outline; xref streams, repair, decryption |
| [`(scm pdf text)`](libraries/scm-pdf-text.md) | PDF text extraction — page text in reading order, lines, glyph positions |
| [`(scm pdf)`](libraries/scm-pdf.md) | PDF document creation — pages, drawing, fonts, text flow, TTF embedding, images, links, outlines |
| [`(scm png)`](libraries/scm-png.md) | PNG image writing — grayscale, RGB, and RGBA |
| [`(scm profiling)`](libraries/scm-profiling.md) | Execution profiling and performance measurement |
| [`(scm qr)`](libraries/scm-qr.md) | QR code encoding — PNG, SVG, and ASCII output |
| [`(scm random access)`](libraries/scm-random-access.md) | Random-access file I/O — seek, read, write, truncate |
| [`(scm raster)`](libraries/scm-raster.md) | Anti-aliased 2D rasterization — paths, fills, strokes, dashes, PNG output |
| [`(scm reloader)`](libraries/scm-reloader.md) |  |
| [`(scm repl)`](libraries/scm-repl.md) | REPL support — completions, syntax info, core form names |
| [`(scm rtf)`](libraries/scm-rtf.md) | RTF reading — text, HTML encapsulated by Outlook, compressed RTF |
| [`(scm scaffold starters)`](libraries/scm-scaffold-starters.md) | The starter applications' files (generated) |
| [`(scm scaffold)`](libraries/scm-scaffold.md) | New applications from the starters: scm new-app |
| [`(scm source format)`](libraries/scm-source-format.md) | Source formatter behind scm fmt — Emacs indentation, import/export sorting |
| [`(scm source lint)`](libraries/scm-source-lint.md) | Static checker behind scm lint — bindings, imports, arity, idioms, conventions |
| [`(scm source)`](libraries/scm-source.md) | Lossless Scheme source reader (CST with comments), import resolution, tool config |
| [`(scm store)`](libraries/scm-store.md) | Immutable on-disk indexed record store |
| [`(scm string)`](libraries/scm-string.md) | Extended string operations — search, split, trim, convert, Unicode normalization |
| [`(scm svg core)`](libraries/scm-svg-core.md) | SVG parsing shared by the renderers — XML, CSS cascade, transforms, paths, paints |
| [`(scm svg pdf)`](libraries/scm-svg-pdf.md) | SVG drawn on PDF pages as vectors, with embedded fonts |
| [`(scm svg raster)`](libraries/scm-svg-raster.md) | SVG rendering to a raster canvas or PNG — shapes, paths, CSS, text, patterns |
| [`(scm sxml)`](libraries/scm-sxml.md) | XML as SXML trees — reading documents, XPath-style queries, writing XML |
| [`(scm sysadmin)`](libraries/scm-sysadmin.md) | System administration toolkit aggregating fs, archive, remote, logging, and more |
| [`(scm system)`](libraries/scm-system.md) | System info, environment variables, processes, pipes, signals |
| [`(scm templating)`](libraries/scm-templating.md) | Text templating with variable substitution |
| [`(scm terminal)`](libraries/scm-terminal.md) | Terminal control — colors, cursor, raw mode |
| [`(scm test)`](libraries/scm-test.md) | Test framework — SRFI-64 runner with summary reporting |
| [`(scm text layout)`](libraries/scm-text-layout.md) |  |
| [`(scm text)`](libraries/scm-text.md) | Text processing utilities — awk, sed, grep, cut, sort, diff, and more |
| [`(scm timezone)`](libraries/scm-timezone.md) | Time zones of the tz database (TZif) and POSIX rules — offsets, DST, local times to UTC |
| [`(scm tnef)`](libraries/scm-tnef.md) | TNEF (winmail.dat) reading — the attachments and text Outlook packs inside |
| [`(scm toml)`](libraries/scm-toml.md) | TOML reading and writing |
| [`(scm truetype)`](libraries/scm-truetype.md) | TrueType font reading — glyph outlines, advances, kerning, OpenType features, text as paths |
| [`(scm uri)`](libraries/scm-uri.md) | URIs (RFC 3986) — parsing, building, resolving, query strings, percent-encoding |
| [`(scm xml)`](libraries/scm-xml.md) | XML file reading and navigation |
| [`(scm yaml)`](libraries/scm-yaml.md) | YAML 1.2 reading and writing — mappings as alists, anchors, merge keys, documents |
| [`(scm zip)`](libraries/scm-zip.md) | ZIP archive creation and entry writing |
