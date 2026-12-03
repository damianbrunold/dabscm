## Overview

`(scm ooxml presentation-reader)` reads the text of PowerPoint (`.pptx`)
files: the slides in the order of the presentation, each with its title (from
a title placeholder), its paragraphs from all shapes, tables and groups, and
its speaker notes. Pictures, charts and formatting are not read.
`(scm ooxml presentation)` writes presentations.

## Common uses

```scheme
(import (scm ooxml presentation-reader))

(define p (read-presentation "Strategie.pptx"))
(for-each (lambda (s)
            (display (slide-number s)) (display ": ")
            (display (or (slide-title s) "")) (newline))
          (presentation-slides p))
(presentation-text p)          ; all text and notes, for indexing
```
