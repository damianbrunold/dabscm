;; (scm image) — decoding, resizing and encoding raster images.
;;
;; An image is width x height pixels of straight (not premultiplied) RGBA,
;; 8 bits per channel, rows top to bottom: the pixel format of (scm raster)
;; canvases, so images and canvases convert into each other. Decoding reads
;; PNG (every colour type and bit depth, palettes, transparency,
;; interlacing), JPEG (baseline and progressive; grayscale, YCbCr, RGB,
;; CMYK), GIF (all frames, interlacing, transparency) and BMP (1 to 32 bits,
;; bit fields, RLE); JPEGs are turned upright by their EXIF orientation, as
;; browsers show them. Encoding writes PNG (via (scm png)), baseline JPEG
;; and BMP. GIF and BMP are done here in Scheme.
;;
;; The pixel work (decoding, resizing, orientation, JPEG encoding) is
;; native code (scm-java ImageCodec.java, scm-csharp ImageCodec.cs, the
;; same algorithms); headers and EXIF are read here.

(define-library (scm image)
  (import (scheme base)
          (scheme cxr)
          (scheme file)
          (srfi 151)
          (scm png)
          (only (scm raster)
                make-canvas
                canvas-width
                canvas-height
                canvas-pixels))
  (export canvas->image
          gif-frames
          image->bmp
          image->canvas
          image->jpeg
          image->png
          image-crop
          image-decode
          image-fit
          image-height
          image-info
          image-orient
          image-pixels
          image-read
          image-resize
          image-width
          image?
          make-image)
  (begin

    (define image-decode-rgba (%primitive "image-decode-rgba"))
    (define image-resize-rgba (%primitive "image-resize-rgba"))
    (define image-orient-rgba (%primitive "image-orient-rgba"))
    (define rgba->jpeg (%primitive "rgba->jpeg"))

    (define-record-type image
      (%make-image width height pixels)
      image?
      (width image-width)
      (height image-height)
      (pixels image-pixels))

    (define (make-image width height . pixels)
      "Syntax: (make-image width height [pixels])
Library: (scm image)
Description: An image of width x height pixels: pixels is a bytevector
  of straight RGBA, 4 bytes per pixel, rows top to bottom (default:
  transparent black). image-width, image-height and image-pixels return
  the parts; the pixels are shared, not copied.
Example:
  (image-width (make-image 3 2)) => 3"
      (let
          ((px (if (pair? pixels)
                   (car pixels)
                   (make-bytevector (* width height 4) 0))))
        (unless
            (and (exact-integer? width)
                 (exact-integer? height)
                 (> width 0)
                 (> height 0))
          (error "make-image: bad size" width height))
        (unless (= (bytevector-length px) (* width height 4))
          (error "make-image: pixels must be width * height * 4 bytes"
                 (bytevector-length px)))
        (%make-image width height px)))

    ;; --- headers ------------------------------------------------------

    (define (u8 bv i) (bytevector-u8-ref bv i))
    (define (u16be bv i) (+ (* 256 (u8 bv i)) (u8 bv (+ i 1))))
    (define (u32be bv i) (+ (* 65536 (u16be bv i)) (u16be bv (+ i 2))))
    (define (u16le bv i) (+ (u8 bv i) (* 256 (u8 bv (+ i 1)))))
    (define (u32le bv i) (+ (u16le bv i) (* 65536 (u16le bv (+ i 2)))))

    (define (png? bv)
      (and (>= (bytevector-length bv) 24)
           (= (u8 bv 0) #x89)
           (= (u8 bv 1) 80)
           (= (u8 bv 2) 78)
           (= (u8 bv 3) 71)))

    (define (jpeg? bv)
      (and (>= (bytevector-length bv) 4)
           (= (u8 bv 0) #xFF)
           (= (u8 bv 1) #xD8)))

    ;; The EXIF orientation (1-8) in an APP1 segment from start to end, or #f.
    (define (exif-orientation bv start end)
      (and (>= (- end start) 14)
           (= (u8 bv start) 69)
           (= (u8 bv (+ start 1)) 120) ; "Ex"
           (= (u8 bv (+ start 2)) 105)
           (= (u8 bv (+ start 3)) 102) ; "if"
           (let* ((tiff (+ start 6))
                  (le? (= (u8 bv tiff) 73)) ; "II"
                  (r16 (lambda (i) (if le? (u16le bv i) (u16be bv i))))
                  (r32 (lambda (i) (if le? (u32le bv i) (u32be bv i))))
                  (ifd (+ tiff (r32 (+ tiff 4)))))
             (and (< (+ ifd 2) end)
                  (let ((n (r16 ifd)))
                    (let loop ((k 0))
                      (and (< k n)
                           (let ((e (+ ifd 2 (* 12 k))))
                             (and (<= (+ e 12) end)
                                  (if (= (r16 e) #x0112)
                                      (let ((o (r16 (+ e 8))))
                                        (and (<= 1 o 8) o))
                                      (loop (+ k 1))))))))))))

    ;; JPEG: (width height orientation) from the frame header and EXIF.
    (define (jpeg-header bv)
      (let ((n (bytevector-length bv)))
        (let loop ((i 2) (orientation 1))
          (cond ((>= (+ i 4) n) #f)
                ((not (= (u8 bv i) #xFF)) (loop (+ i 1) orientation))
                (else (let ((m (u8 bv (+ i 1))))
                        (cond ((or (= m #xFF) (= m #x01) (<= #xD0 m #xD7))
                               (loop (+ i 1) orientation))
                              ((or (= m #xD9) (= m #xDA)) #f)
                              (else (let ((len (u16be bv (+ i 2))))
                                      (cond
                                       ((and (<= #xC0 m #xCF)
                                             (not (memv m '(#xC4 #xC8 #xCC))))
                                        (and
                                         (< (+ i 8) n)
                                         (list (u16be bv (+ i 7))
                                               (u16be bv (+ i 5))
                                               orientation)))
                                       ((= m #xE1)
                                        (loop
                                         (+ i 2 len)
                                         (or
                                          (exif-orientation
                                           bv
                                           (+ i 4)
                                           (min n (+ i 2 len)))
                                          orientation)))
                                       (else
                                        (loop (+ i 2 len)
                                              orientation))))))))))))

    (define (image-info bv)
      "Syntax: (image-info bytevector)
Library: (scm image)
Description: What the headers of an image file say, without decoding
  it: an alist ((format . png | jpeg | gif | bmp) (width . w) (height . h)
  (orientation . 1-8)), width and height as stored (before orientation),
  or #f if bytevector is not an image of these formats.
Example:
  (image-info (image->png (make-image 3 2)))
  => ((format . png) (width . 3) (height . 2) (orientation . 1))"
      (cond ((png? bv)
             `((format . png)
               (width . ,(u32be bv 16))
               (height . ,(u32be bv 20))
               (orientation . 1)))
            ((gif? bv)
             `((format . gif)
               (width . ,(u16le bv 6))
               (height . ,(u16le bv 8))
               (orientation . 1)))
            ((bmp? bv)
             (let ((core? (= (u32le bv 14) 12)))
               `((format . bmp)
                 (width . ,(if core? (u16le bv 18) (s32le bv 18)))
                 (height . ,(abs (if core? (u16le bv 20) (s32le bv 22))))
                 (orientation . 1))))
            ((jpeg? bv)
             (let ((h (jpeg-header bv)))
               (and h
                    `((format . jpeg)
                      (width . ,(car h))
                      (height . ,(cadr h))
                      (orientation . ,(caddr h))))))
            (else #f)))

    ;; --- GIF and BMP (pure Scheme) ---------------------------------------

    (define (gif? bv)
      (and (>= (bytevector-length bv) 13)
           (= (u8 bv 0) 71)
           (= (u8 bv 1) 73)
           (= (u8 bv 2) 70) ; "GIF"
           (= (u8 bv 3) 56)
           (memv (u8 bv 4) '(55 57))
           (= (u8 bv 5) 97)))

    (define (bmp? bv)
      (and (>= (bytevector-length bv) 26) (= (u8 bv 0) 66) (= (u8 bv 1) 77))) ; "BM"

    (define (s32le bv i)
      (let ((v (u32le bv i))) (if (>= v 2147483648) (- v 4294967296) v)))

    (define (check-size who w h max-pixels)
      (unless (and (> w 0) (> h 0))
        (error (string-append who ": bad size") w h))
      (when (> (* w h) max-pixels)
        (error (string-append who ": too many pixels") (* w h))))

    ;; GIF: the logical screen, its global palette, and the frames, as a
    ;; list of ((left top width height) indices palette transparent
    ;; disposal delay-ms)
    (define (gif-parse bv max-pixels)
      (let* ((n (bytevector-length bv))
             (sw (u16le bv 6))
             (sh (u16le bv 8))
             (packed (u8 bv 10))
             (gct-size (if (zero? (bitwise-and packed #x80))
                           0
                           (expt 2 (+ 1 (bitwise-and packed 7)))))
             (gct (and (> gct-size 0)
                       (bytevector-copy bv 13 (+ 13 (* 3 gct-size))))))
        (define (need i k)
          (when (> (+ i k) n) (error "gif: the data is cut short")))
        ;; the data of the sub-blocks at i: (bytevector . next)
        (define (sub-blocks i)
          (let loop ((i i) (acc '()))
            (need i 1)
            (let ((len (u8 bv i)))
              (if (= len 0)
                  (cons (apply bytevector-append (reverse acc)) (+ i 1))
                  (begin
                    (need (+ i 1) len)
                    (loop (+ i 1 len)
                          (cons (bytevector-copy bv (+ i 1) (+ i 1 len))
                                acc)))))))
        (check-size "gif" sw sh max-pixels)
        (let loop ((i (+ 13 (* 3 gct-size)))
                   (frames '())
                   (gce #f))
          (cond ((>= i n) (list sw sh (reverse frames)))
                ((= (u8 bv i) #x3B) (list sw sh (reverse frames)))
                ((= (u8 bv i) #x21)
                 (need i 2)
                 (let ((label (u8 bv (+ i 1))))
                   (if (and (= label #xF9) (< (+ i 7) n))
                       (let* ((p (u8 bv (+ i 3)))
                              (next (cdr (sub-blocks (+ i 2)))))
                         (loop next frames
                               (list (bitwise-and (arithmetic-shift p -2) 7)
                                     (* 10 (u16le bv (+ i 4)))
                                     (and (odd? p) (u8 bv (+ i 6))))))
                       (loop (cdr (sub-blocks (+ i 2))) frames gce))))
                ((= (u8 bv i) #x2C)
                 (need i 10)
                 (let* ((left (u16le bv (+ i 1)))
                        (top (u16le bv (+ i 3)))
                        (w (u16le bv (+ i 5)))
                        (h (u16le bv (+ i 7)))
                        (p (u8 bv (+ i 9)))
                        (lct-size (if (zero? (bitwise-and p #x80))
                                      0
                                      (expt 2 (+ 1 (bitwise-and p 7)))))
                        (lct (and (> lct-size 0)
                                  (begin
                                    (need (+ i 10) (* 3 lct-size))
                                    (bytevector-copy
                                     bv
                                     (+ i 10)
                                     (+ i 10 (* 3 lct-size))))))
                        (j (+ i 10 (* 3 lct-size)))
                        (_ (need j 1))
                        (min-size (u8 bv j))
                        (data (sub-blocks (+ j 1)))
                        (palette (or lct gct
                                     (error
                                      "gif: a frame without a palette")))
                        (_ (check-size "gif" (max w 1) (max h 1) max-pixels))
                        (indices (lzw-decode (car data) min-size (* w h)))
                        (indices (if (zero? (bitwise-and p #x40))
                                     indices
                                     (deinterlace indices w h))))
                   (loop (cdr data)
                         (cons (list (list left top w h)
                                     indices
                                     palette
                                     (and gce (caddr gce))
                                     (if gce (car gce) 0)
                                     (if gce (cadr gce) 0))
                               frames)
                         #f)))
                (else (error "gif: an unknown block" (u8 bv i)))))))

    ;; GIF's LZW: the first count indices of data
    (define (lzw-decode data min-size count)
      (when (or (< min-size 1) (> min-size 11))
        (error "gif: bad LZW code size" min-size))
      (let* ((out (make-bytevector count 0))
             (clear (expt 2 min-size))
             (end (+ clear 1))
             (prefix (make-vector 4096 0))
             (suffix (make-bytevector 4096 0))
             (first-of (make-bytevector 4096 0))
             (lens (make-vector 4096 0))
             (n (bytevector-length data)))
        ;; writes the string of code at pos, returns its length
        (define (emit! code pos)
          (let ((len (vector-ref lens code)))
            (let loop ((c code)
                       (k (- (+ pos len) 1)))
              (when (>= k pos)
                (when (< k count)
                  (bytevector-u8-set! out k (bytevector-u8-ref suffix c)))
                (loop (vector-ref prefix c) (- k 1))))
            len))
        (do ((k 0 (+ k 1))) ((= k clear))
          (bytevector-u8-set! suffix k k)
          (bytevector-u8-set! first-of k k)
          (vector-set! lens k 1))
        ;; codes are read least significant bit first from a bit buffer
        (let loop ((i 0)
                   (acc 0)
                   (nbits 0)
                   (size (+ min-size 1))
                   (next (+ clear 2))
                   (old #f)
                   (pos 0))
          (cond ((>= pos count) out)
                ((< nbits size)
                 (if (>= i n)
                     out
                     (loop (+ i 1)
                           (bitwise-ior
                            acc
                            (arithmetic-shift (bytevector-u8-ref data i)
                                              nbits))
                           (+ nbits 8)
                           size
                           next
                           old
                           pos)))
                (else (let ((code (bitwise-and
                                   acc
                                   (- (arithmetic-shift 1 size) 1)))
                            (acc (arithmetic-shift acc (- size)))
                            (nbits (- nbits size)))
                        (cond ((= code clear)
                               (loop i acc nbits
                                     (+ min-size 1)
                                     (+ clear 2)
                                     #f
                                     pos))
                              ((= code end) out)
                              ((not old)
                               (when (>= code next)
                                 (error "gif: bad LZW data"))
                               (loop i acc nbits size next code
                                     (+ pos (emit! code pos))))
                              (else (when (> code next)
                                      (error "gif: bad LZW data"))
                                    (let*
                                        ((known? (< code next))
                                         (first
                                          (bytevector-u8-ref
                                           first-of
                                           (if known? code old)))
                                         (pos2
                                          (if
                                           known?
                                           (+ pos (emit! code pos))
                                           (let ((l (emit! old pos)))
                                             (when (< (+ pos l) count)
                                               (bytevector-u8-set! out
                                                                   (+ pos l)
                                                                   first))
                                             (+ pos l 1)))))
                                      (if
                                       (< next 4096)
                                       (begin
                                         (vector-set! prefix next old)
                                         (bytevector-u8-set! suffix next
                                                             first)
                                         (bytevector-u8-set!
                                          first-of
                                          next
                                          (bytevector-u8-ref first-of old))
                                         (vector-set!
                                          lens
                                          next
                                          (+ 1 (vector-ref lens old)))
                                         (let ((next (+ next 1)))
                                           (loop
                                            i
                                            acc
                                            nbits
                                            (if
                                             (and
                                              (= next
                                                 (arithmetic-shift 1 size))
                                              (< size 12))
                                             (+ size 1)
                                             size)
                                            next
                                            code
                                            pos2)))
                                       (loop i acc nbits size next code
                                             pos2)))))))))))

    (define (deinterlace indices w h)
      (let ((out (make-bytevector (* w h) 0)))
        (let loop ((passes '((0 . 8) (4 . 8) (2 . 4) (1 . 2))) (src 0))
          (if (null? passes)
              out
              (let row ((y (caar passes))
                        (src src))
                (if (>= y h)
                    (loop (cdr passes) src)
                    (begin
                      (bytevector-copy! out (* y w) indices src (+ src w))
                      (row (+ y (cdar passes)) (+ src w)))))))))

    ;; draws a frame onto the canvas (RGBA, sw x sh)
    (define (gif-draw! canvas sw sh frame)
      (let* ((rect (car frame))
             (left (car rect))
             (top (cadr rect))
             (w (caddr rect))
             (h (cadddr rect))
             (indices (cadr frame))
             (palette (caddr frame))
             (colors (quotient (bytevector-length palette) 3))
             (transparent (cadddr frame))
             ;; the palette as RGBA, 256 entries; missing and transparent
             ;; entries are marked by alpha 0
             (rgba (make-bytevector 1024 0))
             (cw (max 0 (min w (- sw left)))))
        (do ((k 0 (+ k 1))) ((= k colors))
          (unless (eqv? k transparent)
            (bytevector-u8-set! rgba
                                (* 4 k)
                                (bytevector-u8-ref palette (* 3 k)))
            (bytevector-u8-set! rgba
                                (+ 1 (* 4 k))
                                (bytevector-u8-ref palette (+ 1 (* 3 k))))
            (bytevector-u8-set! rgba
                                (+ 2 (* 4 k))
                                (bytevector-u8-ref palette (+ 2 (* 3 k))))
            (bytevector-u8-set! rgba (+ 3 (* 4 k)) 255)))
        (do ((y 0 (+ y 1))) ((or (= y h) (>= (+ top y) sh)))
          (let ((src (* y w))
                (dst (* 4 (+ (* (+ top y) sw) left))))
            (do ((x 0 (+ x 1))) ((= x cw))
              (let ((k (* 4 (bytevector-u8-ref indices (+ src x)))))
                (unless (zero? (bytevector-u8-ref rgba (+ k 3)))
                  (bytevector-copy! canvas
                                    (+ dst (* 4 x))
                                    rgba
                                    k
                                    (+ k 4)))))))))

    (define (gif-clear! canvas sw sh rect)
      (let ((left (car rect))
            (top (cadr rect))
            (w (caddr rect))
            (h (cadddr rect)))
        (do ((y top (+ y 1))) ((or (= y (+ top h)) (>= y sh)))
          (do ((x left (+ x 1))) ((or (= x (+ left w)) (>= x sw)))
            (let ((o (* 4 (+ (* y sw) x))))
              (do ((k 0 (+ k 1))) ((= k 4))
                (bytevector-u8-set! canvas (+ o k) 0)))))))

    ;; the composited frames: a list of (image . delay-ms)
    (define (gif-composite parsed)
      (let* ((sw (car parsed))
             (sh (cadr parsed))
             (canvas (make-bytevector (* sw sh 4) 0)))
        (let loop ((frames (caddr parsed))
                   (acc '()))
          (if (null? frames)
              (reverse acc)
              (let* ((f (car frames))
                     (disposal (list-ref f 4))
                     (saved (and (= disposal 3) (bytevector-copy canvas))))
                (gif-draw! canvas sw sh f)
                (let
                    ((shown (cons (%make-image sw sh (bytevector-copy canvas))
                                  (list-ref f 5))))
                  (case disposal
                    ((2) (gif-clear! canvas sw sh (car f)))
                    ((3) (bytevector-copy! canvas 0 saved)))
                  (loop (cdr frames) (cons shown acc))))))))

    (define (gif-frames bv . opts)
      "Syntax: (gif-frames bytevector [option ...])
Library: (scm image)
Description: Decodes all frames of a GIF, also animated ones: a list of
  (image . delay-ms), each image the whole picture as shown at that
  frame (frames drawn over each other, by their disposal methods).
  Options as for image-decode.
Example:
  (length (gif-frames (read-file \"spinner.gif\"))) => 12"
      (unless (gif? bv) (error "gif-frames: not a GIF"))
      (gif-composite (gif-parse bv
                                (opt opts 'max-pixels default-max-pixels))))

    (define (gif-decode bv max-pixels)
      (let* ((parsed (gif-parse bv max-pixels))
             (frames (caddr parsed)))
        (if (null? frames)
            (%make-image (car parsed)
                         (cadr parsed)
                         (make-bytevector (* 4 (car parsed) (cadr parsed)) 0))
            (caar (gif-composite (list (car parsed)
                                       (cadr parsed)
                                       (list (car frames))))))))

    ;; BMP
    (define (mask-shift m)
      (if (zero? m)
          0
          (let loop ((s 0))
            (if (odd? (arithmetic-shift m (- s))) s (loop (+ s 1))))))

    (define (mask-max m) (arithmetic-shift m (- (mask-shift m))))

    (define (mask-bits m)
      (let loop ((x (mask-max m))
                 (k 0))
        (if (zero? x) k (loop (arithmetic-shift x -1) (+ k 1)))))

    (define (masked v m)
      ;; the channel of v under mask m, widened to 8 bits by repeating its
      ;; bits (5 bits abcde become abcdeabc), as decoders do
      (if (zero? m)
          0
          (let ((x (arithmetic-shift (bitwise-and v m) (- (mask-shift m))))
                (k (mask-bits m)))
            (if (>= k 8)
                (arithmetic-shift x (- 8 k))
                (let loop ((acc 0) (have 0))
                  (if (>= have 8)
                      (arithmetic-shift acc (- 8 have))
                      (loop (bitwise-ior (arithmetic-shift acc k) x)
                            (+ have k))))))))

    (define (bmp-decode bv max-pixels)
      (let* ((n (bytevector-length bv))
             (offset (u32le bv 10))
             (hsize (u32le bv 14))
             (core? (= hsize 12))
             (w (if core? (u16le bv 18) (s32le bv 18)))
             (h0 (if core? (u16le bv 20) (s32le bv 22)))
             (top-down? (< h0 0))
             (h (abs h0))
             (bpp (if core? (u16le bv 24) (u16le bv 28)))
             (compression (if core? 0 (u32le bv 30)))
             (colors-used (if (or core? (< hsize 40)) 0 (u32le bv 46)))
             ;; right after the 40 bytes of BITMAPINFOHEADER, in V4/V5 or not
             (masks-at 54)
             (masks (cond ((and (memv compression '(3 6))
                                (>= (+ masks-at 12) n))
                           (error "bmp: the data is cut short"))
                          ((memv compression '(3 6))
                           (list (u32le bv masks-at)
                                 (u32le bv (+ masks-at 4))
                                 (u32le bv (+ masks-at 8))
                                 (if (or (= compression 6) (>= hsize 56))
                                     (u32le bv (+ masks-at 12))
                                     0)))
                          ((= bpp 16) '(#x7C00 #x3E0 #x1F 0))
                          (else '(#xFF0000 #xFF00 #xFF 0))))
             (palette-at (+ 14 hsize
                            (if (and (= hsize 40) (= compression 3))
                                12
                                (if (and (= hsize 40) (= compression 6))
                                    16
                                    0))))
             (entry (if core? 3 4))
             (palette-count (if (<= bpp 8)
                                (if (> colors-used 0)
                                    colors-used
                                    (expt 2 bpp))
                                0))
             (out (begin
                    (check-size "bmp" w h max-pixels)
                    (make-bytevector (* w h 4) 0)))
             (stride (* 4 (quotient (+ (* bpp w) 31) 32))))
        (define (set-px! x y r g b a)
          (let ((o (* 4 (+ (* (if top-down? y (- h 1 y)) w) x))))
            (bytevector-u8-set! out o r)
            (bytevector-u8-set! out (+ o 1) g)
            (bytevector-u8-set! out (+ o 2) b)
            (bytevector-u8-set! out (+ o 3) a)))
        (define (palette-px! x y k)
          (if (< k palette-count)
              (let ((p (+ palette-at (* entry k))))
                (when (> (+ p 3) n) (error "bmp: the data is cut short"))
                (set-px! x y (u8 bv (+ p 2)) (u8 bv (+ p 1)) (u8 bv p) 255))
              (set-px! x y 0 0 0 255)))
        (unless (memv bpp '(1 4 8 16 24 32))
          (error "bmp: unsupported bit depth" bpp))
        (unless (memv compression '(0 1 2 3 6))
          (error "bmp: unsupported compression" compression))
        (cond ((memv compression '(1 2))
               ;; RLE8 / RLE4: rows are stored bottom-up
               (let ((rle4? (= compression 2)))
                 (let loop ((i offset) (x 0) (y 0))
                   (when (and (< (+ i 1) n) (< y h))
                     (let ((a (u8 bv i))
                           (b (u8 bv (+ i 1))))
                       (cond ((> a 0)
                              (do ((k 0 (+ k 1))) ((= k a))
                                (when (< (+ x k) w)
                                  (palette-px!
                                   (+ x k)
                                   y
                                   (if rle4?
                                       (if (even? k)
                                           (arithmetic-shift b -4)
                                           (bitwise-and b 15))
                                       b))))
                              (loop (+ i 2) (+ x a) y))
                             ((= b 0) (loop (+ i 2) 0 (+ y 1)))
                             ((= b 1) #t)
                             ((= b 2)
                              (loop (+ i 4)
                                    (+ x (u8 bv (+ i 2)))
                                    (+ y (u8 bv (+ i 3)))))
                             (else
                              ;; b pixels as they are, padded to 16 bits
                              (let ((bytes (if rle4? (quotient (+ b 1) 2) b)))
                                (do ((k 0 (+ k 1))) ((= k b))
                                  (when (< (+ x k) w)
                                    (palette-px!
                                     (+ x k)
                                     y
                                     (if
                                      rle4?
                                      (let
                                          ((v (u8 bv (+ i 2 (quotient k 2)))))
                                        (if (even? k)
                                            (arithmetic-shift v -4)
                                            (bitwise-and v 15)))
                                      (u8 bv (+ i 2 k))))))
                                (loop (+ i 2 bytes (if (odd? bytes) 1 0))
                                      (+ x b)
                                      y)))))))))
              (else (when (> (+ offset (* stride h)) n)
                      (error "bmp: the data is cut short"))
                    (let ((rm (car masks))
                          (gm (cadr masks))
                          (bm (caddr masks))
                          (am (cadddr masks)))
                      (do ((y 0 (+ y 1))) ((= y h))
                        (let ((row (+ offset (* y stride))))
                          (do ((x 0 (+ x 1))) ((= x w))
                            (case bpp
                              ((1 4 8)
                               (let* ((bit (* x bpp))
                                      (byte (u8 bv (+ row (quotient bit 8))))
                                      (k
                                       (bitwise-and
                                        (arithmetic-shift
                                         byte
                                         (- (remainder bit 8) (- 8 bpp)))
                                        (- (expt 2 bpp) 1))))
                                 (palette-px! x y k)))
                              ((24)
                               (let ((p (+ row (* 3 x))))
                                 (set-px! x y
                                          (u8 bv (+ p 2))
                                          (u8 bv (+ p 1))
                                          (u8 bv p)
                                          255)))
                              (else (let
                                        ((v
                                          (if (= bpp 16)
                                              (u16le bv (+ row (* 2 x)))
                                              (u32le bv (+ row (* 4 x))))))
                                      (set-px!
                                       x
                                       y
                                       (masked v rm)
                                       (masked v gm)
                                       (masked v bm)
                                       (if (zero? am)
                                           255
                                           (masked v am))))))))))))
        (%make-image w h out)))

    (define (image->bmp img)
      "Syntax: (image->bmp image)
Library: (scm image)
Description: Encodes image as a BMP file (32 bits per pixel with alpha,
  BITMAPV4HEADER), as a bytevector.
Example:
  (image-width (image-decode (image->bmp (make-image 3 2)))) => 3"
      (let* ((w (image-width img))
             (h (image-height img))
             (px (image-pixels img))
             (size (* 4 w h))
             (bv (make-bytevector (+ 14 108 size) 0)))
        (define (put32! i v)
          (bytevector-u8-set! bv i (bitwise-and v 255))
          (bytevector-u8-set! bv
                              (+ i 1)
                              (bitwise-and (arithmetic-shift v -8) 255))
          (bytevector-u8-set! bv
                              (+ i 2)
                              (bitwise-and (arithmetic-shift v -16) 255))
          (bytevector-u8-set! bv
                              (+ i 3)
                              (bitwise-and (arithmetic-shift v -24) 255)))
        (bytevector-u8-set! bv 0 66)
        (bytevector-u8-set! bv 1 77)
        (put32! 2 (bytevector-length bv))
        (put32! 10 122)
        (put32! 14 108)
        (put32! 18 w)
        (put32! 22 h)
        (bytevector-u8-set! bv 26 1)
        (bytevector-u8-set! bv 28 32)
        (put32! 30 3)
        (put32! 34 size)
        (put32! 38 2835)
        (put32! 42 2835)
        (put32! 54 #xFF0000)
        (put32! 58 #xFF00)
        (put32! 62 #xFF)
        (put32! 66 #xFF000000)
        (put32! 70 #x57696E20) ; "Win " colour space
        (do ((y 0 (+ y 1))) ((= y h))
          (do ((x 0 (+ x 1))) ((= x w))
            (let ((s (* 4 (+ (* (- h 1 y) w) x)))
                  (d (+ 122 (* 4 (+ (* y w) x)))))
              (bytevector-u8-set! bv d (bytevector-u8-ref px (+ s 2)))
              (bytevector-u8-set! bv (+ d 1) (bytevector-u8-ref px (+ s 1)))
              (bytevector-u8-set! bv (+ d 2) (bytevector-u8-ref px s))
              (bytevector-u8-set! bv
                                  (+ d 3)
                                  (bytevector-u8-ref px (+ s 3))))))
        bv))

    ;; --- decoding -----------------------------------------------------

    (define (opt opts key default)
      (let ((p (assq key opts))) (if p (cdr p) default)))

    (define default-max-pixels 50000000)

    (define (image-decode bv . opts)
      "Syntax: (image-decode bytevector [option ...])
Library: (scm image)
Description: Decodes a PNG, JPEG, GIF or BMP image. Options:
  (max-pixels . n) refuses images of more than n pixels before decoding
  them (default 50 000 000: about 200 MB of pixels); (orient . #f) keeps
  a JPEG as stored instead of turning it upright by its EXIF
  orientation. A GIF gives its first frame (gif-frames gives all).
  Signals an error for data that is not a well-formed image, or uses what
  the decoder does not support (arithmetic coding, lossless JPEG, 12-bit
  samples, BMPs with embedded JPEG or PNG).
Example:
  (image-width (image-decode (image->png (make-image 3 2)))) => 3"
      (let ((max-pixels (opt opts 'max-pixels default-max-pixels)))
        (cond ((gif? bv) (gif-decode bv max-pixels))
              ((bmp? bv) (bmp-decode bv max-pixels))
              (else (let* ((r (image-decode-rgba bv max-pixels))
                           (img (%make-image (car r) (cadr r) (caddr r)))
                           (info (and (opt opts 'orient #t)
                                      (jpeg? bv)
                                      (image-info bv)))
                           (o (if info (cdr (assq 'orientation info)) 1)))
                      (if (= o 1) img (image-orient img o)))))))

    (define (read-file path)
      (call-with-port (open-binary-input-file path)
        (lambda (p)
          (let loop ((chunks '()))
            (let ((b (read-bytevector 65536 p)))
              (if (eof-object? b)
                  (apply bytevector-append (reverse chunks))
                  (loop (cons b chunks))))))))

    (define (image-read path . opts)
      "Syntax: (image-read path [option ...])
Library: (scm image)
Description: Reads and decodes the PNG, JPEG, GIF or BMP file at path;
  options as for image-decode.
Example:
  (image-width (image-read \"photo.jpg\")) => 4032"
      (apply image-decode (read-file path) opts))

    ;; --- transformations ----------------------------------------------

    (define (image-orient img orientation)
      "Syntax: (image-orient image orientation)
Library: (scm image)
Description: The image turned and mirrored by an EXIF orientation: 1 as
  is, 2 mirrored, 3 turned 180 degrees, 4 flipped, 5 transposed, 6 turned
  90 degrees clockwise, 7 transversed, 8 turned 90 degrees
  counterclockwise. 5 to 8 swap width and height.
Example:
  (image-width (image-orient (make-image 3 2) 6)) => 2"
      (if (= orientation 1)
          img
          (let
              ((px (image-orient-rgba (image-pixels img)
                                      (image-width img)
                                      (image-height img)
                                      orientation)))
            (if (>= orientation 5)
                (%make-image (image-height img) (image-width img) px)
                (%make-image (image-width img) (image-height img) px)))))

    (define (image-resize img width height . method)
      "Syntax: (image-resize image width height [method])
Library: (scm image)
Description: The image scaled to width x height pixels. method is 'box
  (each new pixel the average of the area it covers: sharp, right for
  shrinking) or 'bilinear (smoother, right for enlarging); the default is
  'box when the image shrinks in both directions, else 'bilinear.
  Transparent pixels do not darken their neighbours.
Example:
  (image-height (image-resize (make-image 400 300) 200 150)) => 150"
      (unless
          (and (exact-integer? width)
               (exact-integer? height)
               (> width 0)
               (> height 0))
        (error "image-resize: bad size" width height))
      (let
          ((m (if (pair? method)
                  (car method)
                  (if (and (<= width (image-width img))
                           (<= height (image-height img)))
                      'box
                      'bilinear))))
        (if (and (= width (image-width img)) (= height (image-height img)))
            img
            (%make-image width height
                         (image-resize-rgba (image-pixels img)
                                            (image-width img)
                                            (image-height img)
                                            width
                                            height
                                            m)))))

    (define (image-fit img max-width max-height)
      "Syntax: (image-fit image max-width max-height)
Library: (scm image)
Description: The image shrunk to fit into max-width x max-height,
  keeping its aspect ratio (each side at least 1 pixel); an image that
  fits already is returned as it is, never enlarged. For thumbnails and
  downscaled copies.
Example:
  (let ((t (image-fit (make-image 4000 3000) 400 400)))
    (list (image-width t) (image-height t)))  => (400 300)"
      (let ((w (image-width img))
            (h (image-height img)))
        (if (and (<= w max-width) (<= h max-height))
            img
            (let ((s (min (/ max-width w) (/ max-height h))))
              (image-resize img
                            (max 1 (min max-width (exact (round (* w s)))))
                            (max 1
                                 (min max-height
                                      (exact (round (* h s))))))))))

    (define (image-crop img x y width height)
      "Syntax: (image-crop image x y width height)
Library: (scm image)
Description: The width x height part of the image whose top-left pixel
  is at column x, row y. The part must lie within the image.
Example:
  (image-width (image-crop (make-image 10 10) 2 2 5 3)) => 5"
      (unless
          (and (exact-integer? x)
               (exact-integer? y)
               (exact-integer? width)
               (exact-integer? height)
               (>= x 0)
               (>= y 0)
               (> width 0)
               (> height 0)
               (<= (+ x width) (image-width img))
               (<= (+ y height) (image-height img)))
        (error "image-crop: the part is not within the image" x y width
               height))
      (let ((src (image-pixels img))
            (dst (make-bytevector (* width height 4)))
            (stride (* 4 (image-width img))))
        (do ((row 0 (+ row 1))) ((= row height))
          (let ((s (+ (* (+ y row) stride) (* 4 x))))
            (bytevector-copy! dst (* row width 4) src s (+ s (* 4 width)))))
        (%make-image width height dst)))

    ;; --- encoding and canvases ----------------------------------------

    (define (image->png img)
      "Syntax: (image->png image)
Library: (scm image)
Description: The image as a PNG file (bytevector, RGBA).
Example:
  (bytevector-u8-ref (image->png (make-image 1 1)) 1) => 80"
      (png-encode-rgba (image-width img)
                       (image-height img)
                       (image-pixels img)))

    (define (image->jpeg img . quality)
      "Syntax: (image->jpeg image [quality])
Library: (scm image)
Description: The image as a baseline JPEG file (bytevector) at quality 1
  to 100 (default 85); transparent parts become white.
Example:
  (bytevector-u8-ref (image->jpeg (make-image 8 8)) 0) => 255"
      (rgba->jpeg (image-pixels img)
                  (image-width img)
                  (image-height img)
                  (if (pair? quality) (car quality) 85)))

    (define (image->canvas img)
      "Syntax: (image->canvas image)
Library: (scm image)
Description: A (scm raster) canvas with a copy of the image's pixels, to
  draw on.
Example:
  (canvas-width (image->canvas (make-image 3 2))) => 3"
      (let ((c (make-canvas (image-width img) (image-height img))))
        (bytevector-copy! (canvas-pixels c) 0 (image-pixels img))
        c))

    (define (canvas->image canvas)
      "Syntax: (canvas->image canvas)
Library: (scm image)
Description: An image with a copy of a (scm raster) canvas's pixels.
Example:
  (image-height (canvas->image (make-canvas 3 2))) => 2"
      (%make-image (canvas-width canvas)
                   (canvas-height canvas)
                   (bytevector-copy (canvas-pixels canvas))))))
