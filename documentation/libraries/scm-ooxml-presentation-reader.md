# `(scm ooxml presentation-reader)`

PowerPoint text reading — slides, titles, notes (OOXML/PPTX format)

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


## Exports

### `presentation-slides`

```
Syntax: (presentation-slides presentation)
Library: (scm ooxml presentation-reader)
Description: Returns the slides of the presentation in order. Read them
  with slide-number, slide-title, slide-paragraphs, slide-text and
  slide-notes.
Example:
  (length (presentation-slides p)) => 12
```

### `presentation-text`

```
Syntax: (presentation-text presentation)
Library: (scm ooxml presentation-reader)
Description: Returns all text of the presentation: for each slide its
  text and its notes, slides separated by an empty line.
Example:
  (presentation-text p) => "Agenda\nIntroduction\n\nResults\n..."
```

### `read-presentation`

```
Syntax: (read-presentation path)
Library: (scm ooxml presentation-reader)
Description: Reads the text of the PowerPoint (.pptx) file at path and
  returns a presentation object; presentation-slides gives its slides
  in order. Pictures, charts and formatting are not read.
Example:
  (map slide-title (presentation-slides (read-presentation "talk.pptx")))
  => ("Agenda" "Results")
```

### `read-presentation-from-bytevector`

```
Syntax: (read-presentation-from-bytevector bv)
Library: (scm ooxml presentation-reader)
Description: Like read-presentation, but reads the bytes of a .pptx file
  from the bytevector bv (through a temporary file).
Example:
  (read-presentation-from-bytevector (zip-bytes))
```

### `slide-notes`

*(no documentation)*

### `slide-number`

*(no documentation)*

### `slide-paragraphs`

*(no documentation)*

### `slide-text`

```
Syntax: (slide-text slide)
Library: (scm ooxml presentation-reader)
Description: Returns the text on the slide, its paragraphs joined by
  newlines (the speaker notes are not included; see slide-notes).
Example:
  (slide-text s) => "Agenda\nIntroduction\nResults"
```

### `slide-title`

*(no documentation)*

