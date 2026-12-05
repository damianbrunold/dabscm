# Acknowledgments

This file documents third-party code included in the dabscm Scheme
interpreter, as well as the academic works and algorithms that influenced
its design.

dabscm is licensed under the MIT License (see `LICENSE` in the repository
root).

## Third-Party Code

### Pattern Matching Library

- **File:** `scm-lib/libraries/scm-match.sld`
- **Author:** Alex Shinn
- **License:** Public Domain

> "This code is written by Alex Shinn and placed in the Public Domain.
> All warranties are disclaimed."

This is the well-known `match.scm` pattern matching library, also distributed
with Chibi-Scheme.

### DejaVu Fonts

- **File:** `scm-lib/libraries/scm-fonts-dejavu.sld`
- **Source:** DejaVu Sans and DejaVu Sans Bold, <https://dejavu-fonts.github.io/>
- **License:** Bitstream Vera license (DejaVu changes are in the Public Domain)

The glyph outlines, advances and kerning pairs of about 260 characters
(ASCII, Latin-1, Windows-1252, some typographic characters, and
superscript and subscript digits) are
extracted from the fonts by `notes/gen-font.scm dejavu`, so that
`(scm svg raster)` can draw text without a font file. The licence, which
allows such subsets as long as the fonts are not called "Bitstream" or
"Vera", is reproduced in full at the top of the file.

### Inter

- **File:** `scm-lib/libraries/scm-fonts-inter.sld`
- **Source:** Inter 4.1, Regular and Black, <https://github.com/rsms/inter>
- **Author:** The Inter Project Authors
- **License:** SIL Open Font License 1.1 (no Reserved Font Name)

The glyph outlines, advances and GPOS kerning of the same characters as
the DejaVu subset, with the OpenType features `ss07 ss08 cv03 cv04 cv10
tnum` applied, extracted by `notes/gen-font.scm inter`. These are the
features the canton of Zurich's web design system prescribes for Inter,
plus tabular figures. The licence is reproduced in full at the top of the
file; as Inter declares no Reserved Font Name, the subset keeps the name.

### Roboto Slab

- **File:** `scm-lib/libraries/scm-fonts-roboto-slab.sld`
- **Source:** Roboto Slab 2.002, Regular and Bold, <https://github.com/googlefonts/robotoslab>
- **Author:** The Roboto Slab Project Authors (Christian Robertson)
- **License:** Apache License 2.0; Roboto Slab is a trademark of Google

The glyph outlines, advances and GPOS kerning of those of the DejaVu
subset's characters the fonts have (Roboto Slab has no arrows and only
some superscript digits), extracted by `notes/gen-font.scm roboto-slab`.
The licence is reproduced in full at the top of the file.

### dabscm-fonts

- **Files:** `fonts/manifest.scm`, built by `package-fonts.scm` into the
  separate `dabscm-fonts` package (not part of the interpreter)
- **Fonts:** Inter, Roboto, Roboto Slab, Source Serif 4, JetBrains Mono,
  Noto Sans, Noto Serif, Carlito, IBM Plex Sans, Serif and Mono
- **Licenses:** SIL Open Font License 1.1; Roboto Slab under the Apache
  License 2.0

The upstream TrueType files, unchanged, each pinned in the manifest by
URL and SHA-256, with each family's licence beside its files. Carlito
declares the Reserved Font Name "Carlito"; the package ships its files
unmodified, under that name.

### Rasterization algorithm

- **File:** `scm-lib/libraries/scm-raster.sld`

The coverage accumulation (exact signed area per pixel, summed along each
row) follows the approach of Raph Levien's font-rs renderer.

### SRFI-26 (`cut` / `cute`)

- **File:** `scm-lib/libraries/srfi-26.sld`
- **Author:** Sebastian Egner (original reference implementation)
- **License:** Public Domain

The implementation of `cut` and `cute` is based on the SRFI-26 reference
implementation by Sebastian Egner. The reference implementation was placed in
the Public Domain by the author.

### SRFI-11 `let-values`

- **Location:** within `scm-lib/libraries/scheme-base.sld`
- **Author:** Lars T Hansen (original reference implementation)

The `let-values` and `let*-values` macros are based on the SRFI-11 reference
implementation by Lars T Hansen.

### SRFI-9 `define-record-type`

- **Location:** within `scm-lib/libraries/scheme-base.sld`
- **Author:** Richard Kelsey (original reference implementation)

The `define-record-type` macro and supporting record infrastructure are based
on the SRFI-9 reference implementation by Richard Kelsey.

### SRFI-19 Reference Test Suite

- **File:** `scm-tests/tests/tests_srfi_19.scm` (partial)
- **Author:** Will Fitzgerald (original reference implementation and test suite)
- **License:** Public Domain

The SRFI-19 test suite includes tests adapted from the reference implementation's
test suite by Will Fitzgerald, covering TAI-UTC leap second boundary edge cases,
ISO 8601 week number calculations, and date formatting directives.

### Chibi-Scheme R7RS Test Suite

- **File:** `scm-tests/tests/tests_chibi_r7rs_tests.scm`
- **Source:** `tests/r7rs-tests.scm` of <https://github.com/ashinn/chibi-scheme>,
  in step with upstream commit 0c842ff2d3 (2026-11-17)
- **Author:** Alex Shinn
- **License:** BSD 3-clause (reproduced at the top of the file)

The R7RS conformance test suite is adapted from the Chibi-Scheme project by
Alex Shinn: `test` became `test-equal`, floating-point results use
`test-approximate`. Tests that dabscm answers differently on purpose carry a
comment.

### SRFI-64 Meta Test Suite

- **File:** `scm-tests/tests/tests_srfi_64_meta.scm`
- **Source:** `srfi-64-test.scm` of
  <https://github.com/scheme-requests-for-implementation/srfi-64>
- **Author:** Per Bothner
- **License:** MIT (reproduced at the top of the file)

The SRFI's own test suite for test runners, groups, skips and expected
failures, run against `(srfi 64)` unchanged except for the imports and test
8.3.1 (see the file).

### SRFI Reference Test Suites

- **Files:** `scm-tests/tests/tests_srfi_N_reference.scm` for SRFI 14, 19,
  26, 27, 48, 125, 128, 132, 133, 151, 158 and 194
- **Source:** the test files of the SRFI repositories,
  <https://github.com/scheme-requests-for-implementation/srfi-N>
- **Authors:** Olin Shivers (14, 132), Neodesic Corporation (19), Sebastian
  Egner (26, 27), Hamayama and Kenneth A Dickey (48), William D Clinger (125,
  132), John Cowan (128, 133, 151, 158, 194), Taylor Campbell (133), Shiro
  Kawai and Thomas Gilray (158), Arvydas Silanskas, Linas Vepstas and
  Bradley J Lucier (194)
- **License:** MIT (each file reproduces its notice)

Each file says how it was adapted: the original framework replaced by
SRFI 64, and what was left out or is expected to fail, and why.

### SRFI-48 (Intermediate Format Strings)

- **File:** `scm-lib/libraries/srfi-48.sld`
- **Authors:** Kenneth A Dickey (reference implementation), Hamayama
  (corrections of 2017)
- **License:** MIT

`format` follows the reference implementation, with ~Y passed to dabscm's
pretty printer.

### Chibi-Scheme SRFI and Division Tests

- **Files:** `scm-tests/tests/tests_srfi_N_chibi.scm` for SRFI 1, 2, 18, 69
  and 95, and `scm-tests/tests/tests_division_chibi.scm`
- **Source:** `lib/srfi/N/test.sld` and `tests/division-tests.scm` of
  <https://github.com/ashinn/chibi-scheme>
- **Author:** Alex Shinn
- **License:** BSD 3-clause (reproduced at the top of each file)

### SRFI-1 (List Library)

- **File:** `scm-lib/libraries/srfi-1.sld`
- **Author:** Olin Shivers (original reference implementation)
- **License:** MIT

The list processing library is based on the SRFI-1 reference implementation
by Olin Shivers. The code has been adapted to work within the R7RS library
system with docstrings added for the project's documentation infrastructure.

### SRFI-13 (String Library)

- **File:** `scm-lib/libraries/srfi-13.sld`
- **Author:** Olin Shivers (original reference implementation)
- **License:** BSD / MIT (MIT Scheme portions)

The string processing library is based on the SRFI-13 reference implementation
by Olin Shivers. The code has been adapted to work within the R7RS library
system with docstrings added for the project's documentation infrastructure.

### SRFI-27 (Sources of Random Bits)

- **File:** `scm-lib/libraries/srfi-27.sld`
- **Author:** Sebastian Egner (original reference implementation)
- **License:** MIT (Copyright (C) Sebastian Egner (2002))

The random source library is a port of the SRFI-27 reference implementation
of Pierre L'Ecuyer's MRG32k3a generator by Sebastian Egner (the generic part
and the 54-bit integer back end). `random-source-randomize!` was changed to
seed from the operating system's cryptographic random number generator.

### SRFI-194 (Random Data Generators)

- **Files:** `scm-lib/libraries/srfi-194.sld`, `scm-tests/tests/tests_srfi_194.scm` (partial)
- **Authors:** Arvydas Silanskas, Bradley J Lucier, Linas Vepštas, John Cowan
  (reference implementation and test suite)
- **License:** MIT

The random data generators are a port of the SRFI-194 reference
implementation, including the Zipf (ZRI) and sphere/ellipsoid/ball
generators. Some tests are adapted from its test suite.

## SRFI Implementations

The following 26 SRFIs are implemented: 1, 2, 8, 9, 13, 14, 18, 19, 26, 27,
28, 39, 48, 64, 69, 95, 98, 111, 125, 128, 132, 133, 151, 158, 194, 271.

Except for SRFI-1, SRFI-9, SRFI-13, SRFI-26, SRFI-27, SRFI-194, and the
SRFI-11 `let-values` noted above, these are original implementations written for this project, not
copies of the SRFI reference implementations. The SRFI specifications are published by the Scheme
community at <https://srfi.schemers.org/>.

## Algorithmic Inspirations

The following works influenced the design of the interpreter. No code was
copied from these sources.

- **Peter Norvig**, *Paradigms of Artificial Intelligence Programming* (1992).
  Inspired the compiler structure.

- **Matthew Flatt**, "Binding as Sets of Scopes" (POPL 2016).
  The macro expander implements Flatt's sets-of-scopes algorithm for hygiene.

## Standards

This project implements R7RS-small (Revised^7 Report on the Algorithmic
Language Scheme). The specification is available at
<https://small.r7rs.org/>.
