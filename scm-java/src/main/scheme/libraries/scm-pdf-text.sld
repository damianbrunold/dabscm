(define-library (scm pdf text)
  (import (scheme base)
          (scheme inexact)
          (srfi 69)
          (srfi 151)
          (prefix (scm pdf) w:)
          (scm pdf reader))
  (export pdf-page-glyphs
          pdf-page-lines
          pdf-page-text
          pdf-text
          read-pdf-text)
  (begin

    ;; --------------------------------------------------------------
    ;; Text extraction from PDF pages, pure Scheme on (scm pdf reader).
    ;;
    ;; The content streams of a page (and the forms they draw) are run
    ;; through a small interpreter that tracks the graphics and text
    ;; state; every character shown becomes a glyph with its position
    ;; on the page as displayed. Character codes become Unicode through
    ;; the font's /ToUnicode CMap, else its encoding (WinAnsi, MacRoman,
    ;; Standard and /Differences, glyph names after the Adobe Glyph
    ;; List). Glyphs on one baseline make a line, left to right; lines
    ;; go top to bottom, a wide gap becomes a space and a tall one an
    ;; empty line. Columns side by side are not told apart.
    ;; --------------------------------------------------------------

    (define standard-encoding
      '#(#f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f
         #f #f #f #f #f #f #f #f #f #x20 #x21 #x22 #x23 #x24 #x25 #x26 #x2019
         #x28 #x29 #x2A #x2B #x2C #x2D #x2E #x2F #x30 #x31 #x32 #x33 #x34 #x35
         #x36 #x37 #x38 #x39 #x3A #x3B #x3C #x3D #x3E #x3F #x40 #x41 #x42 #x43
         #x44 #x45 #x46 #x47 #x48 #x49 #x4A #x4B #x4C #x4D #x4E #x4F #x50 #x51
         #x52 #x53 #x54 #x55 #x56 #x57 #x58 #x59 #x5A #x5B #x5C #x5D #x5E #x5F
         #x2018 #x61 #x62 #x63 #x64 #x65 #x66 #x67 #x68 #x69 #x6A #x6B #x6C
         #x6D #x6E #x6F #x70 #x71 #x72 #x73 #x74 #x75 #x76 #x77 #x78 #x79 #x7A
         #x7B #x7C #x7D #x7E #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f
         #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #xA1 #xA2 #xA3
         #x2044 #xA5 #x192 #xA7 #xA4 #x27 #x201C #xAB #x2039 #x203A #xFB01
         #xFB02 #f #x2013 #x2020 #x2021 #xB7 #f #xB6 #x2022 #x201A #x201E
         #x201D #xBB #x2026 #x2030 #f #xBF #f #x60 #xB4 #x2C6 #x2DC #xAF #x2D8
         #x2D9 #xA8 #f #x2DA #xB8 #f #x2DD #x2DB #x2C7 #x2014 #f #f #f #f #f
         #f #f #f #f #f #f #f #f #f #f #f #xC6 #f #xAA #f #f #f #f #x141 #xD8
         #x152 #xBA #f #f #f #f #f #xE6 #f #f #f #x131 #f #f #x142 #xF8 #x153
         #xDF #f #f #f #f))

    (define mac-roman-encoding
      '#(#f #xD0 #xF0 #x141 #x142 #x160 #x161 #xDD #xFD #f #f #xDE #xFE #f
         #x17D #x17E #f #f #f #f #f #xBD #xBC #f #xBE #f #f #xA6 #x2212 #xD7
         #f #f #x20 #x21 #x22 #x23 #x24 #x25 #x26 #x27 #x28 #x29 #x2A #x2B
         #x2C #x2D #x2E #x2F #x30 #x31 #x32 #x33 #x34 #x35 #x36 #x37 #x38 #x39
         #x3A #x3B #x3C #x3D #x3E #x3F #x40 #x41 #x42 #x43 #x44 #x45 #x46 #x47
         #x48 #x49 #x4A #x4B #x4C #x4D #x4E #x4F #x50 #x51 #x52 #x53 #x54 #x55
         #x56 #x57 #x58 #x59 #x5A #x5B #x5C #x5D #x5E #x5F #x60 #x61 #x62 #x63
         #x64 #x65 #x66 #x67 #x68 #x69 #x6A #x6B #x6C #x6D #x6E #x6F #x70 #x71
         #x72 #x73 #x74 #x75 #x76 #x77 #x78 #x79 #x7A #x7B #x7C #x7D #x7E #f
         #xC4 #xC5 #xC7 #xC9 #xD1 #xD6 #xDC #xE1 #xE0 #xE2 #xE4 #xE3 #xE5 #xE7
         #xE9 #xE8 #xEA #xEB #xED #xEC #xEE #xEF #xF1 #xF3 #xF2 #xF4 #xF6 #xF5
         #xFA #xF9 #xFB #xFC #x2020 #xB0 #xA2 #xA3 #xA7 #x2022 #xB6 #xDF #xAE
         #xA9 #x2122 #xB4 #xA8 #x2260 #xC6 #xD8 #x221E #xB1 #x2264 #x2265 #xA5
         #xB5 #x2202 #x2211 #x220F #x3C0 #x222B #xAA #xBA #x2126 #xE6 #xF8
         #xBF #xA1 #xAC #x221A #x192 #x2248 #x2206 #xAB #xBB #x2026 #xA0 #xC0
         #xC3 #xD5 #x152 #x153 #x2013 #x2014 #x201C #x201D #x2018 #x2019 #xF7
         #x25CA #xFF #x178 #x2044 #xA4 #x2039 #x203A #xFB01 #xFB02 #x2021 #xB7
         #x201A #x201E #x2030 #xC2 #xCA #xC1 #xCB #xC8 #xCD #xCE #xCF #xCC
         #xD3 #xD4 #xF8FF #xD2 #xDA #xDB #xD9 #x131 #x2C6 #x2DC #xAF #x2D8
         #x2D9 #x2DA #xB8 #x2DD #x2DB #x2C7))

    (define win-ansi-encoding
      '#(#f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f
         #f #f #f #f #f #f #f #f #f #x20 #x21 #x22 #x23 #x24 #x25 #x26 #x27
         #x28 #x29 #x2A #x2B #x2C #x2D #x2E #x2F #x30 #x31 #x32 #x33 #x34 #x35
         #x36 #x37 #x38 #x39 #x3A #x3B #x3C #x3D #x3E #x3F #x40 #x41 #x42 #x43
         #x44 #x45 #x46 #x47 #x48 #x49 #x4A #x4B #x4C #x4D #x4E #x4F #x50 #x51
         #x52 #x53 #x54 #x55 #x56 #x57 #x58 #x59 #x5A #x5B #x5C #x5D #x5E #x5F
         #x60 #x61 #x62 #x63 #x64 #x65 #x66 #x67 #x68 #x69 #x6A #x6B #x6C #x6D
         #x6E #x6F #x70 #x71 #x72 #x73 #x74 #x75 #x76 #x77 #x78 #x79 #x7A #x7B
         #x7C #x7D #x7E #x7F #x20AC #x2022 #x201A #x192 #x201E #x2026 #x2020
         #x2021 #x2C6 #x2030 #x160 #x2039 #x152 #x2022 #x17D #x2022 #x2022
         #x2018 #x2019 #x201C #x201D #x2022 #x2013 #x2014 #x2DC #x2122 #x161
         #x203A #x153 #x2022 #x17E #x178 #xA0 #xA1 #xA2 #xA3 #xA4 #xA5 #xA6
         #xA7 #xA8 #xA9 #xAA #xAB #xAC #xAD #xAE #xAF #xB0 #xB1 #xB2 #xB3 #xB4
         #xB5 #xB6 #xB7 #xB8 #xB9 #xBA #xBB #xBC #xBD #xBE #xBF #xC0 #xC1 #xC2
         #xC3 #xC4 #xC5 #xC6 #xC7 #xC8 #xC9 #xCA #xCB #xCC #xCD #xCE #xCF #xD0
         #xD1 #xD2 #xD3 #xD4 #xD5 #xD6 #xD7 #xD8 #xD9 #xDA #xDB #xDC #xDD #xDE
         #xDF #xE0 #xE1 #xE2 #xE3 #xE4 #xE5 #xE6 #xE7 #xE8 #xE9 #xEA #xEB #xEC
         #xED #xEE #xEF #xF0 #xF1 #xF2 #xF3 #xF4 #xF5 #xF6 #xF7 #xF8 #xF9 #xFA
         #xFB #xFC #xFD #xFE #xFF))

    ;; glyph name -> code point: the Adobe Glyph List for New Fonts
    ;; and a few names common in PDF files
    (define glyph-names
      '(("A" . #x41)
        ("AE" . #xC6)
        ("AEacute" . #x1FC)
        ("Aacute" . #xC1)
        ("Abreve" . #x102)
        ("Acircumflex" . #xC2)
        ("Adieresis" . #xC4)
        ("Agrave" . #xC0)
        ("Alpha" . #x391)
        ("Alphatonos" . #x386)
        ("Amacron" . #x100)
        ("Aogonek" . #x104)
        ("Aring" . #xC5)
        ("Aringacute" . #x1FA)
        ("Atilde" . #xC3)
        ("B" . #x42)
        ("Beta" . #x392)
        ("C" . #x43)
        ("Cacute" . #x106)
        ("Ccaron" . #x10C)
        ("Ccedilla" . #xC7)
        ("Ccircumflex" . #x108)
        ("Cdotaccent" . #x10A)
        ("Chi" . #x3A7)
        ("D" . #x44)
        ("Dcaron" . #x10E)
        ("Dcroat" . #x110)
        ("Delta" . #x2206)
        ("E" . #x45)
        ("Eacute" . #xC9)
        ("Ebreve" . #x114)
        ("Ecaron" . #x11A)
        ("Ecircumflex" . #xCA)
        ("Edieresis" . #xCB)
        ("Edotaccent" . #x116)
        ("Egrave" . #xC8)
        ("Emacron" . #x112)
        ("Eng" . #x14A)
        ("Eogonek" . #x118)
        ("Epsilon" . #x395)
        ("Epsilontonos" . #x388)
        ("Eta" . #x397)
        ("Etatonos" . #x389)
        ("Eth" . #xD0)
        ("Euro" . #x20AC)
        ("F" . #x46)
        ("G" . #x47)
        ("Gamma" . #x393)
        ("Gbreve" . #x11E)
        ("Gcaron" . #x1E6)
        ("Gcircumflex" . #x11C)
        ("Gdotaccent" . #x120)
        ("H" . #x48)
        ("H18533" . #x25CF)
        ("H18543" . #x25AA)
        ("H18551" . #x25AB)
        ("H22073" . #x25A1)
        ("Hbar" . #x126)
        ("Hcircumflex" . #x124)
        ("I" . #x49)
        ("IJ" . #x132)
        ("Iacute" . #xCD)
        ("Ibreve" . #x12C)
        ("Icircumflex" . #xCE)
        ("Idieresis" . #xCF)
        ("Idotaccent" . #x130)
        ("Ifraktur" . #x2111)
        ("Igrave" . #xCC)
        ("Imacron" . #x12A)
        ("Iogonek" . #x12E)
        ("Iota" . #x399)
        ("Iotadieresis" . #x3AA)
        ("Iotatonos" . #x38A)
        ("Itilde" . #x128)
        ("J" . #x4A)
        ("Jcircumflex" . #x134)
        ("K" . #x4B)
        ("Kappa" . #x39A)
        ("L" . #x4C)
        ("Lacute" . #x139)
        ("Lambda" . #x39B)
        ("Lcaron" . #x13D)
        ("Ldot" . #x13F)
        ("Lslash" . #x141)
        ("M" . #x4D)
        ("Mu" . #x39C)
        ("N" . #x4E)
        ("Nacute" . #x143)
        ("Ncaron" . #x147)
        ("Ntilde" . #xD1)
        ("Nu" . #x39D)
        ("O" . #x4F)
        ("OE" . #x152)
        ("Oacute" . #xD3)
        ("Obreve" . #x14E)
        ("Ocircumflex" . #xD4)
        ("Odieresis" . #xD6)
        ("Ograve" . #xD2)
        ("Ohorn" . #x1A0)
        ("Ohungarumlaut" . #x150)
        ("Omacron" . #x14C)
        ("Omega" . #x2126)
        ("Omegatonos" . #x38F)
        ("Omicron" . #x39F)
        ("Omicrontonos" . #x38C)
        ("Oslash" . #xD8)
        ("Oslashacute" . #x1FE)
        ("Otilde" . #xD5)
        ("P" . #x50)
        ("Phi" . #x3A6)
        ("Pi" . #x3A0)
        ("Psi" . #x3A8)
        ("Q" . #x51)
        ("R" . #x52)
        ("Racute" . #x154)
        ("Rcaron" . #x158)
        ("Rfraktur" . #x211C)
        ("Rho" . #x3A1)
        ("S" . #x53)
        ("SF010000" . #x250C)
        ("SF020000" . #x2514)
        ("SF030000" . #x2510)
        ("SF040000" . #x2518)
        ("SF050000" . #x253C)
        ("SF060000" . #x252C)
        ("SF070000" . #x2534)
        ("SF080000" . #x251C)
        ("SF090000" . #x2524)
        ("SF100000" . #x2500)
        ("SF110000" . #x2502)
        ("SF190000" . #x2561)
        ("SF200000" . #x2562)
        ("SF210000" . #x2556)
        ("SF220000" . #x2555)
        ("SF230000" . #x2563)
        ("SF240000" . #x2551)
        ("SF250000" . #x2557)
        ("SF260000" . #x255D)
        ("SF270000" . #x255C)
        ("SF280000" . #x255B)
        ("SF360000" . #x255E)
        ("SF370000" . #x255F)
        ("SF380000" . #x255A)
        ("SF390000" . #x2554)
        ("SF400000" . #x2569)
        ("SF410000" . #x2566)
        ("SF420000" . #x2560)
        ("SF430000" . #x2550)
        ("SF440000" . #x256C)
        ("SF450000" . #x2567)
        ("SF460000" . #x2568)
        ("SF470000" . #x2564)
        ("SF480000" . #x2565)
        ("SF490000" . #x2559)
        ("SF500000" . #x2558)
        ("SF510000" . #x2552)
        ("SF520000" . #x2553)
        ("SF530000" . #x256B)
        ("SF540000" . #x256A)
        ("Sacute" . #x15A)
        ("Scaron" . #x160)
        ("Scedilla" . #x15E)
        ("Scircumflex" . #x15C)
        ("Sigma" . #x3A3)
        ("T" . #x54)
        ("Tau" . #x3A4)
        ("Tbar" . #x166)
        ("Tcaron" . #x164)
        ("Theta" . #x398)
        ("Thorn" . #xDE)
        ("U" . #x55)
        ("Uacute" . #xDA)
        ("Ubreve" . #x16C)
        ("Ucircumflex" . #xDB)
        ("Udieresis" . #xDC)
        ("Ugrave" . #xD9)
        ("Uhorn" . #x1AF)
        ("Uhungarumlaut" . #x170)
        ("Umacron" . #x16A)
        ("Uogonek" . #x172)
        ("Upsilon" . #x3A5)
        ("Upsilon1" . #x3D2)
        ("Upsilondieresis" . #x3AB)
        ("Upsilontonos" . #x38E)
        ("Uring" . #x16E)
        ("Utilde" . #x168)
        ("V" . #x56)
        ("W" . #x57)
        ("Wacute" . #x1E82)
        ("Wcircumflex" . #x174)
        ("Wdieresis" . #x1E84)
        ("Wgrave" . #x1E80)
        ("X" . #x58)
        ("Xi" . #x39E)
        ("Y" . #x59)
        ("Yacute" . #xDD)
        ("Ycircumflex" . #x176)
        ("Ydieresis" . #x178)
        ("Ygrave" . #x1EF2)
        ("Z" . #x5A)
        ("Zacute" . #x179)
        ("Zcaron" . #x17D)
        ("Zdotaccent" . #x17B)
        ("Zeta" . #x396)
        ("a" . #x61)
        ("aacute" . #xE1)
        ("abreve" . #x103)
        ("acircumflex" . #xE2)
        ("acute" . #xB4)
        ("acutecomb" . #x301)
        ("adieresis" . #xE4)
        ("ae" . #xE6)
        ("aeacute" . #x1FD)
        ("agrave" . #xE0)
        ("aleph" . #x2135)
        ("alpha" . #x3B1)
        ("alphatonos" . #x3AC)
        ("amacron" . #x101)
        ("ampersand" . #x26)
        ("angle" . #x2220)
        ("angleleft" . #x2329)
        ("angleright" . #x232A)
        ("anoteleia" . #x387)
        ("aogonek" . #x105)
        ("apple" . #xF8FF)
        ("approxequal" . #x2248)
        ("aring" . #xE5)
        ("aringacute" . #x1FB)
        ("arrowboth" . #x2194)
        ("arrowdblboth" . #x21D4)
        ("arrowdbldown" . #x21D3)
        ("arrowdblleft" . #x21D0)
        ("arrowdblright" . #x21D2)
        ("arrowdblup" . #x21D1)
        ("arrowdown" . #x2193)
        ("arrowleft" . #x2190)
        ("arrowright" . #x2192)
        ("arrowup" . #x2191)
        ("arrowupdn" . #x2195)
        ("arrowupdnbse" . #x21A8)
        ("asciicircum" . #x5E)
        ("asciitilde" . #x7E)
        ("asterisk" . #x2A)
        ("asteriskmath" . #x2217)
        ("at" . #x40)
        ("atilde" . #xE3)
        ("b" . #x62)
        ("backslash" . #x5C)
        ("bar" . #x7C)
        ("beta" . #x3B2)
        ("block" . #x2588)
        ("braceleft" . #x7B)
        ("braceright" . #x7D)
        ("bracketleft" . #x5B)
        ("bracketright" . #x5D)
        ("breve" . #x2D8)
        ("brokenbar" . #xA6)
        ("bullet" . #x2022)
        ("c" . #x63)
        ("cacute" . #x107)
        ("caron" . #x2C7)
        ("carriagereturn" . #x21B5)
        ("ccaron" . #x10D)
        ("ccedilla" . #xE7)
        ("ccircumflex" . #x109)
        ("cdotaccent" . #x10B)
        ("cedilla" . #xB8)
        ("cent" . #xA2)
        ("chi" . #x3C7)
        ("circle" . #x25CB)
        ("circlemultiply" . #x2297)
        ("circleplus" . #x2295)
        ("circumflex" . #x2C6)
        ("club" . #x2663)
        ("colon" . #x3A)
        ("colonmonetary" . #x20A1)
        ("comma" . #x2C)
        ("congruent" . #x2245)
        ("copyright" . #xA9)
        ("currency" . #xA4)
        ("d" . #x64)
        ("dagger" . #x2020)
        ("daggerdbl" . #x2021)
        ("dcaron" . #x10F)
        ("dcroat" . #x111)
        ("degree" . #xB0)
        ("delta" . #x3B4)
        ("diamond" . #x2666)
        ("dieresis" . #xA8)
        ("dieresistonos" . #x385)
        ("divide" . #xF7)
        ("dkshade" . #x2593)
        ("dnblock" . #x2584)
        ("dollar" . #x24)
        ("dong" . #x20AB)
        ("dotaccent" . #x2D9)
        ("dotbelowcomb" . #x323)
        ("dotlessi" . #x131)
        ("dotlessj" . #x237)
        ("dotmath" . #x22C5)
        ("e" . #x65)
        ("eacute" . #xE9)
        ("ebreve" . #x115)
        ("ecaron" . #x11B)
        ("ecircumflex" . #xEA)
        ("edieresis" . #xEB)
        ("edotaccent" . #x117)
        ("egrave" . #xE8)
        ("eight" . #x38)
        ("element" . #x2208)
        ("ellipsis" . #x2026)
        ("emacron" . #x113)
        ("emdash" . #x2014)
        ("emptyset" . #x2205)
        ("endash" . #x2013)
        ("eng" . #x14B)
        ("eogonek" . #x119)
        ("epsilon" . #x3B5)
        ("epsilontonos" . #x3AD)
        ("equal" . #x3D)
        ("equivalence" . #x2261)
        ("estimated" . #x212E)
        ("eta" . #x3B7)
        ("etatonos" . #x3AE)
        ("eth" . #xF0)
        ("exclam" . #x21)
        ("exclamdbl" . #x203C)
        ("exclamdown" . #xA1)
        ("existential" . #x2203)
        ("f" . #x66)
        ("female" . #x2640)
        ("ff" . #xFB00)
        ("ffi" . #xFB03)
        ("ffl" . #xFB04)
        ("fi" . #xFB01)
        ("figuredash" . #x2012)
        ("filledbox" . #x25A0)
        ("filledrect" . #x25AC)
        ("five" . #x35)
        ("fiveeighths" . #x215D)
        ("fl" . #xFB02)
        ("florin" . #x192)
        ("four" . #x34)
        ("fraction" . #x2044)
        ("franc" . #x20A3)
        ("g" . #x67)
        ("gamma" . #x3B3)
        ("gbreve" . #x11F)
        ("gcaron" . #x1E7)
        ("gcircumflex" . #x11D)
        ("gdotaccent" . #x121)
        ("germandbls" . #xDF)
        ("gradient" . #x2207)
        ("grave" . #x60)
        ("gravecomb" . #x300)
        ("greater" . #x3E)
        ("greaterequal" . #x2265)
        ("guillemotleft" . #xAB)
        ("guillemotright" . #xBB)
        ("guilsinglleft" . #x2039)
        ("guilsinglright" . #x203A)
        ("h" . #x68)
        ("hbar" . #x127)
        ("hcircumflex" . #x125)
        ("heart" . #x2665)
        ("hookabovecomb" . #x309)
        ("house" . #x2302)
        ("hungarumlaut" . #x2DD)
        ("hyphen" . #x2D)
        ("hyphentwo" . #x2010)
        ("i" . #x69)
        ("iacute" . #xED)
        ("ibreve" . #x12D)
        ("icircumflex" . #xEE)
        ("idieresis" . #xEF)
        ("igrave" . #xEC)
        ("ij" . #x133)
        ("imacron" . #x12B)
        ("infinity" . #x221E)
        ("integral" . #x222B)
        ("integralbt" . #x2321)
        ("integraltp" . #x2320)
        ("intersection" . #x2229)
        ("invbullet" . #x25D8)
        ("invcircle" . #x25D9)
        ("invsmileface" . #x263B)
        ("iogonek" . #x12F)
        ("iota" . #x3B9)
        ("iotadieresis" . #x3CA)
        ("iotadieresistonos" . #x390)
        ("iotatonos" . #x3AF)
        ("itilde" . #x129)
        ("j" . #x6A)
        ("jcircumflex" . #x135)
        ("k" . #x6B)
        ("kappa" . #x3BA)
        ("kgreenlandic" . #x138)
        ("l" . #x6C)
        ("lacute" . #x13A)
        ("lambda" . #x3BB)
        ("lcaron" . #x13E)
        ("ldot" . #x140)
        ("less" . #x3C)
        ("lessequal" . #x2264)
        ("lfblock" . #x258C)
        ("lira" . #x20A4)
        ("logicaland" . #x2227)
        ("logicalnot" . #xAC)
        ("logicalor" . #x2228)
        ("longs" . #x17F)
        ("lozenge" . #x25CA)
        ("lslash" . #x142)
        ("ltshade" . #x2591)
        ("m" . #x6D)
        ("macron" . #xAF)
        ("male" . #x2642)
        ("middot" . #xB7)
        ("minus" . #x2212)
        ("minute" . #x2032)
        ("mu" . #xB5)
        ("multiply" . #xD7)
        ("musicalnote" . #x266A)
        ("musicalnotedbl" . #x266B)
        ("n" . #x6E)
        ("nacute" . #x144)
        ("napostrophe" . #x149)
        ("nbspace" . #xA0)
        ("ncaron" . #x148)
        ("nine" . #x39)
        ("nonbreakingspace" . #xA0)
        ("notelement" . #x2209)
        ("notequal" . #x2260)
        ("notsubset" . #x2284)
        ("ntilde" . #xF1)
        ("nu" . #x3BD)
        ("numbersign" . #x23)
        ("o" . #x6F)
        ("oacute" . #xF3)
        ("obreve" . #x14F)
        ("ocircumflex" . #xF4)
        ("odieresis" . #xF6)
        ("oe" . #x153)
        ("ogonek" . #x2DB)
        ("ograve" . #xF2)
        ("ohorn" . #x1A1)
        ("ohungarumlaut" . #x151)
        ("omacron" . #x14D)
        ("omega" . #x3C9)
        ("omega1" . #x3D6)
        ("omegatonos" . #x3CE)
        ("omicron" . #x3BF)
        ("omicrontonos" . #x3CC)
        ("one" . #x31)
        ("onedotenleader" . #x2024)
        ("oneeighth" . #x215B)
        ("onehalf" . #xBD)
        ("onequarter" . #xBC)
        ("onethird" . #x2153)
        ("openbullet" . #x25E6)
        ("ordfeminine" . #xAA)
        ("ordmasculine" . #xBA)
        ("orthogonal" . #x221F)
        ("oslash" . #xF8)
        ("oslashacute" . #x1FF)
        ("otilde" . #xF5)
        ("p" . #x70)
        ("paragraph" . #xB6)
        ("parenleft" . #x28)
        ("parenright" . #x29)
        ("partialdiff" . #x2202)
        ("percent" . #x25)
        ("period" . #x2E)
        ("periodcentered" . #xB7)
        ("perpendicular" . #x22A5)
        ("perthousand" . #x2030)
        ("peseta" . #x20A7)
        ("phi" . #x3C6)
        ("phi1" . #x3D5)
        ("pi" . #x3C0)
        ("plus" . #x2B)
        ("plusminus" . #xB1)
        ("prescription" . #x211E)
        ("product" . #x220F)
        ("propersubset" . #x2282)
        ("propersuperset" . #x2283)
        ("proportional" . #x221D)
        ("psi" . #x3C8)
        ("q" . #x71)
        ("question" . #x3F)
        ("questiondown" . #xBF)
        ("quotedbl" . #x22)
        ("quotedblbase" . #x201E)
        ("quotedblleft" . #x201C)
        ("quotedblright" . #x201D)
        ("quoteleft" . #x2018)
        ("quotereversed" . #x201B)
        ("quoteright" . #x2019)
        ("quotesinglbase" . #x201A)
        ("quotesingle" . #x27)
        ("r" . #x72)
        ("racute" . #x155)
        ("radical" . #x221A)
        ("rcaron" . #x159)
        ("reflexsubset" . #x2286)
        ("reflexsuperset" . #x2287)
        ("registered" . #xAE)
        ("revlogicalnot" . #x2310)
        ("rho" . #x3C1)
        ("ring" . #x2DA)
        ("rtblock" . #x2590)
        ("s" . #x73)
        ("sacute" . #x15B)
        ("scaron" . #x161)
        ("scedilla" . #x15F)
        ("scircumflex" . #x15D)
        ("second" . #x2033)
        ("section" . #xA7)
        ("semicolon" . #x3B)
        ("seven" . #x37)
        ("seveneighths" . #x215E)
        ("sfthyphen" . #xAD)
        ("shade" . #x2592)
        ("sigma" . #x3C3)
        ("sigma1" . #x3C2)
        ("similar" . #x223C)
        ("six" . #x36)
        ("slash" . #x2F)
        ("smileface" . #x263A)
        ("space" . #x20)
        ("spade" . #x2660)
        ("sterling" . #xA3)
        ("suchthat" . #x220B)
        ("summation" . #x2211)
        ("sun" . #x263C)
        ("t" . #x74)
        ("tau" . #x3C4)
        ("tbar" . #x167)
        ("tcaron" . #x165)
        ("therefore" . #x2234)
        ("theta" . #x3B8)
        ("theta1" . #x3D1)
        ("thorn" . #xFE)
        ("three" . #x33)
        ("threeeighths" . #x215C)
        ("threequarters" . #xBE)
        ("tilde" . #x2DC)
        ("tildecomb" . #x303)
        ("tonos" . #x384)
        ("trademark" . #x2122)
        ("triagdn" . #x25BC)
        ("triaglf" . #x25C4)
        ("triagrt" . #x25BA)
        ("triagup" . #x25B2)
        ("two" . #x32)
        ("twodotenleader" . #x2025)
        ("twothirds" . #x2154)
        ("u" . #x75)
        ("uacute" . #xFA)
        ("ubreve" . #x16D)
        ("ucircumflex" . #xFB)
        ("udieresis" . #xFC)
        ("ugrave" . #xF9)
        ("uhorn" . #x1B0)
        ("uhungarumlaut" . #x171)
        ("umacron" . #x16B)
        ("underscore" . #x5F)
        ("underscoredbl" . #x2017)
        ("union" . #x222A)
        ("universal" . #x2200)
        ("uogonek" . #x173)
        ("upblock" . #x2580)
        ("upsilon" . #x3C5)
        ("upsilondieresis" . #x3CB)
        ("upsilondieresistonos" . #x3B0)
        ("upsilontonos" . #x3CD)
        ("uring" . #x16F)
        ("utilde" . #x169)
        ("v" . #x76)
        ("w" . #x77)
        ("wacute" . #x1E83)
        ("wcircumflex" . #x175)
        ("wdieresis" . #x1E85)
        ("weierstrass" . #x2118)
        ("wgrave" . #x1E81)
        ("x" . #x78)
        ("xi" . #x3BE)
        ("y" . #x79)
        ("yacute" . #xFD)
        ("ycircumflex" . #x177)
        ("ydieresis" . #xFF)
        ("yen" . #xA5)
        ("ygrave" . #x1EF3)
        ("z" . #x7A)
        ("zacute" . #x17A)
        ("zcaron" . #x17E)
        ("zdotaccent" . #x17C)
        ("zero" . #x30)
        ("zeta" . #x3B6)))

    (define glyph-table
      (let ((t (make-hash-table equal?)))
        (for-each (lambda (e) (hash-table-set! t (car e) (cdr e)))
                  glyph-names)
        t))

    ;; --- small helpers ----------------------------------------------

    (define (code-point->string cp)
      ;; characters beyond U+FFFF go through utf8->string (the JVM
      ;; keeps them as surrogate pairs)
      (if (< cp #x10000)
          (string (integer->char cp))
          (utf8->string (bytevector (+ #xF0 (arithmetic-shift cp -18))
                                    (+ #x80
                                       (bitwise-and (arithmetic-shift cp -12)
                                                    63))
                                    (+ #x80
                                       (bitwise-and (arithmetic-shift cp -6)
                                                    63))
                                    (+ #x80 (bitwise-and cp 63))))))

    (define (hex-digits->number s start end)
      (let loop ((i start) (v 0))
        (if (= i end)
            v
            (let* ((c (char->integer (string-ref s i)))
                   (d (cond ((and (>= c 48) (<= c 57)) (- c 48))
                            ((and (>= c 65) (<= c 70)) (- c 55))
                            ((and (>= c 97) (<= c 102)) (- c 87))
                            (else #f))))
              (and d (loop (+ i 1) (+ (* v 16) d)))))))

    (define (string-index s c)
      (let loop ((i 0))
        (cond ((= i (string-length s)) #f)
              ((char=? (string-ref s i) c) i)
              (else (loop (+ i 1))))))

    (define (split-string s c)
      (let loop ((i 0) (start 0) (acc '()))
        (cond ((= i (string-length s))
               (reverse (cons (substring s start i) acc)))
              ((char=? (string-ref s i) c)
               (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
              (else (loop (+ i 1) start acc)))))

    ;; The text of a glyph name, or #f: the glyph list, uniXXXX...,
    ;; uXXXX[XX], ligatures as a_b, suffixes such as .sc dropped.
    (define (glyph-name->string name)
      (let* ((name (if (symbol? name) (symbol->string name) name))
             (base (let ((dot (string-index name #\.)))
                     (if (and dot (> dot 0)) (substring name 0 dot) name)))
             (parts (map component->string (split-string base #\_))))
        (and (pair? parts)
             (let loop ((ps parts) (acc ""))
               (cond ((null? ps) (and (> (string-length acc) 0) acc))
                     ((car ps) (loop (cdr ps) (string-append acc (car ps))))
                     (else #f))))))

    (define (component->string c)
      (let ((n (string-length c)))
        (cond ((hash-table-ref/default glyph-table c #f)
               =>
               code-point->string)
              ((and (> n 3)
                    (string=? (substring c 0 3) "uni")
                    (= 0 (remainder (- n 3) 4)))
               (let loop ((i 3) (acc ""))
                 (if (= i n)
                     acc
                     (let ((v (hex-digits->number c i (+ i 4))))
                       (and v
                            (not (and (>= v #xD800) (<= v #xDFFF)))
                            (loop (+ i 4)
                                  (string-append acc
                                                 (code-point->string v))))))))
              ((and (>= n 5) (<= n 7) (char=? (string-ref c 0) #\u))
               (let ((v (hex-digits->number c 1 n)))
                 (and v
                      (<= v #x10FFFF)
                      (not (and (>= v #xD800) (<= v #xDFFF)))
                      (code-point->string v))))
              (else #f))))

    ;; Text as extracted: ligatures spelled out, no-break spaces as
    ;; spaces, soft hyphens as hyphens.
    (define (normalize s)
      (if (let loop ((i 0))
            (and (< i (string-length s))
                 (let ((c (char->integer (string-ref s i))))
                   (or (and (>= c #xFB00) (<= c #xFB06))
                       (= c #xA0)
                       (= c #xAD)
                       (loop (+ i 1))))))
          (apply string-append
                 (map (lambda (ch)
                        (case (char->integer ch)
                          ((#xFB00) "ff")
                          ((#xFB01) "fi")
                          ((#xFB02) "fl")
                          ((#xFB03) "ffi")
                          ((#xFB04) "ffl")
                          ((#xFB05 #xFB06) "st")
                          ((#xA0) " ")
                          ((#xAD) "-")
                          (else (string ch))))
                      (string->list s)))
          s))

    ;; --- fonts --------------------------------------------------------

    ;; nbytes: vector first byte -> code length; widths: code -> width
    ;; in thousandths of the font size; unicode: code -> string or #f
    (define-record-type <font>
      (make-font nbytes width unicode)
      font?
      (nbytes font-nbytes)
      (width font-width)
      (unicode font-unicode))

    (define (resolve doc x) (pdf-resolve doc x))

    (define (number-or x default) (if (number? x) x default))

    ;; The codes in bytes: list of (code . length) pairs.
    (define (font-codes font bytes)
      (let ((n (bytevector-length bytes))
            (nb (font-nbytes font)))
        (let loop ((i 0) (acc '()))
          (if (>= i n)
              (reverse acc)
              (let* ((len (max 1
                               (min (- n i)
                                    (vector-ref
                                     nb
                                     (bytevector-u8-ref bytes i)))))
                     (code (let c ((k 0) (v 0))
                             (if (= k len)
                                 v
                                 (c (+ k 1)
                                    (+ (* v 256)
                                       (bytevector-u8-ref bytes (+ i k))))))))
                (loop (+ i len) (cons (cons code len) acc)))))))

    ;; --- CMaps ----------------------------------------------------------

    (define (string-bytes x)
      (if (pdf-string? x) (pdf-string-bytes x) (bytevector)))

    (define (bytes->number bv)
      (let loop ((i 0) (v 0))
        (if (= i (bytevector-length bv))
            v
            (loop (+ i 1) (+ (* v 256) (bytevector-u8-ref bv i))))))

    (define (utf16->string bv)
      (pdf-string->string (pdf-string (bytevector-append
                                       (bytevector #xFE #xFF)
                                       bv))))

    ;; bv with its last two bytes increased by k (a bfrange step)
    (define (bytes-plus bv k)
      (let* ((n (bytevector-length bv))
             (out (bytevector-copy bv)))
        (if (< n 1)
            out
            (let*
                ((v (+ (if (>= n 2) (* 256 (bytevector-u8-ref bv (- n 2))) 0)
                       (bytevector-u8-ref bv (- n 1))
                       k)))
              (bytevector-u8-set! out (- n 1) (bitwise-and v 255))
              (when (>= n 2)
                (bytevector-u8-set! out
                                    (- n 2)
                                    (bitwise-and (arithmetic-shift v -8)
                                                 255)))
              out))))

    ;; Parses a CMap stream: (values nbytes-vector-or-#f unicode-table
    ;; cid-table); the tables map codes to strings and CIDs.
    (define (parse-cmap data)
      (let ((nb #f)
            (uni (make-hash-table eqv?))
            (cid (make-hash-table eqv?)))
        (for-each (lambda (op)
                    (let ((args (cdr op)))
                      (cond ((string=? (car op) "endcodespacerange")
                             (unless nb (set! nb (make-vector 256 1)))
                             (let loop ((a args))
                               (when (and (pair? a) (pair? (cdr a)))
                                 (let ((lo (string-bytes (car a)))
                                       (hi (string-bytes (cadr a))))
                                   (when (> (bytevector-length lo) 0)
                                     (do
                                         ((b (bytevector-u8-ref lo 0)
                                             (+ b 1)))
                                         ((or
                                           (> b 255)
                                           (>
                                            b
                                            (if (> (bytevector-length hi) 0)
                                                (bytevector-u8-ref hi 0)
                                                255))))
                                       (vector-set! nb b
                                                    (bytevector-length lo)))))
                                 (loop (cddr a)))))
                            ((string=? (car op) "endbfchar")
                             (let loop ((a args))
                               (when (and (pair? a) (pair? (cdr a)))
                                 (when (pdf-string? (cadr a))
                                   (hash-table-set!
                                    uni
                                    (bytes->number (string-bytes (car a)))
                                    (utf16->string (string-bytes (cadr a)))))
                                 (when (symbol? (cadr a))
                                   (let ((s (glyph-name->string (cadr a))))
                                     (when s
                                       (hash-table-set!
                                        uni
                                        (bytes->number (string-bytes (car a)))
                                        s))))
                                 (loop (cddr a)))))
                            ((string=? (car op) "endbfrange")
                             (let loop ((a args))
                               (when
                                   (and (pair? a)
                                        (pair? (cdr a))
                                        (pair? (cddr a)))
                                 (let ((lo
                                        (bytes->number
                                         (string-bytes (car a))))
                                       (hi
                                        (bytes->number
                                         (string-bytes (cadr a))))
                                       (dst (caddr a)))
                                   (when (<= (- hi lo) 65535)
                                     (do ((c lo (+ c 1))) ((> c hi))
                                       (cond
                                        ((pdf-string? dst)
                                         (hash-table-set!
                                          uni
                                          c
                                          (utf16->string
                                           (bytes-plus (string-bytes dst)
                                                       (- c lo)))))
                                        ((and
                                          (vector? dst)
                                          (< (- c lo) (vector-length dst))
                                          (pdf-string?
                                           (vector-ref dst (- c lo))))
                                         (hash-table-set!
                                          uni
                                          c
                                          (utf16->string
                                           (string-bytes
                                            (vector-ref dst (- c lo))))))))))
                                 (loop (cdddr a)))))
                            ((string=? (car op) "endcidchar")
                             (let loop ((a args))
                               (when (and (pair? a) (pair? (cdr a)))
                                 (hash-table-set!
                                  cid
                                  (bytes->number (string-bytes (car a)))
                                  (cadr a))
                                 (loop (cddr a)))))
                            ((string=? (car op) "endcidrange")
                             (let loop ((a args))
                               (when
                                   (and (pair? a)
                                        (pair? (cdr a))
                                        (pair? (cddr a)))
                                 (let ((lo
                                        (bytes->number
                                         (string-bytes (car a))))
                                       (hi
                                        (bytes->number
                                         (string-bytes (cadr a)))))
                                   (when
                                       (and (exact-integer? (caddr a))
                                            (<= (- hi lo) 65535))
                                     (do ((c lo (+ c 1))) ((> c hi))
                                       (hash-table-set!
                                        cid
                                        c
                                        (+ (caddr a) (- c lo))))))
                                 (loop (cdddr a))))))))
                  (pdf-content-operations data))
        (values nb uni cid)))

    ;; --- simple fonts -------------------------------------------------------

    (define (encoding-table name)
      (case name
        ((WinAnsiEncoding) win-ansi-encoding)
        ((MacRomanEncoding) mac-roman-encoding)
        ((StandardEncoding) standard-encoding)
        (else #f)))

    ;; code -> string for a simple font without /ToUnicode
    (define (simple-unicode doc fdict)
      (let* ((enc (resolve doc (pdf-dict-ref fdict 'Encoding)))
             (subtype (pdf-dict-ref fdict 'Subtype))
             (base-name (let
                            ((b (resolve doc (pdf-dict-ref fdict 'BaseFont))))
                          (if (symbol? b) (symbol->string b) "")))
             (symbolic? (or (string-contains? base-name "Symbol")
                            (string-contains? base-name "Dingbats")))
             (table (cond ((symbol? enc) (encoding-table enc))
                          ((pdf-dict? enc)
                           (encoding-table
                            (resolve doc (pdf-dict-ref enc 'BaseEncoding))))
                          (else #f)))
             (table (or table
                        (cond (symbolic? #f)
                              ((eq? subtype 'TrueType) win-ansi-encoding)
                              ((eq? subtype 'Type3) #f)
                              (else standard-encoding))))
             (diffs (make-vector 256 #f)))
        (when (pdf-dict? enc)
          (let ((d (resolve doc (pdf-dict-ref enc 'Differences))))
            (when (vector? d)
              (let loop ((i 0) (code 0))
                (when (< i (vector-length d))
                  (let ((x (resolve doc (vector-ref d i))))
                    (cond ((exact-integer? x) (loop (+ i 1) x))
                          ((symbol? x)
                           (when (< -1 code 256) (vector-set! diffs code x))
                           (loop (+ i 1) (+ code 1)))
                          (else (loop (+ i 1) code)))))))))
        (lambda (code)
          (and (< -1 code 256)
               (let ((name (vector-ref diffs code)))
                 (if name
                     (or (glyph-name->string name) (numbered-glyph name code))
                     (let ((cp (and table (vector-ref table code))))
                       (and cp (code-point->string cp)))))))))

    ;; Glyph names that are only letters and the character code (a65,
    ;; g65, cid65), as some producers write for bitmap fonts: the code
    ;; read as Latin-1 corrected to the TeX T1 encoding (fonts like
    ;; these come from TeX), with its ligatures.
    (define (numbered-glyph name code)
      (let* ((s (symbol->string name))
             (n (string-length s))
             (digits (let loop ((i n))
                       (if (and (> i 0)
                                (char-numeric? (string-ref s (- i 1))))
                           (loop (- i 1))
                           i))))
        (and (< digits n)
             (> digits 0)
             (<= digits 3)
             (equal? (string->number (substring s digits n)) code)
             (cond ((and (>= code 32) (< code 127))
                    (string (integer->char code)))
                   ;; T1 differs from Latin-1 in four places
                   ((= code #xD7) (string (integer->char #x152)))
                   ((= code #xDF) "SS")
                   ((= code #xF7) (string (integer->char #x153)))
                   ((= code #xFF) (string (integer->char #xDF)))
                   ((>= code 160) (string (integer->char code)))
                   (else (case code
                           ((#x1B) "ff")
                           ((#x1C) "fi")
                           ((#x1D) "fl")
                           ((#x1E) "ffi")
                           ((#x1F) "ffl")
                           (else #f)))))))

    (define (char-numeric? c) (and (char>=? c #\0) (char<=? c #\9)))

    (define (string-contains? s part)
      (let ((n (string-length s))
            (m (string-length part)))
        (let loop ((i 0))
          (and (<= (+ i m) n)
               (or (string=? (substring s i (+ i m)) part) (loop (+ i 1)))))))

    ;; widths of the standard 14 fonts, through the metrics of (scm pdf)
    (define metrics-doc #f)

    (define (core14-symbol base)
      (let* ((b (let ((plus (string-index base #\+)))
                  (if plus
                      (substring base (+ plus 1) (string-length base))
                      base)))
             (bold? (or (string-contains? b "Bold")
                        (string-contains? b "Black")))
             (italic? (or (string-contains? b "Italic")
                          (string-contains? b "Oblique"))))
        (cond ((or (string-contains? b "Courier") (string-contains? b "Mono"))
               (cond ((and bold? italic?) 'courier-bold-oblique)
                     (bold? 'courier-bold)
                     (italic? 'courier-oblique)
                     (else 'courier)))
              ((or (string-contains? b "Times")
                   (string-contains? b "Serif")
                   (string-contains? b "Georgia")
                   (string-contains? b "Roman"))
               (cond ((and bold? italic?) 'times-bold-italic)
                     (bold? 'times-bold)
                     (italic? 'times-italic)
                     (else 'times-roman)))
              ((string-contains? b "Symbol") 'symbol)
              ((string-contains? b "Dingbats") 'zapf-dingbats)
              (else (cond ((and bold? italic?) 'helvetica-bold-oblique)
                          (bold? 'helvetica-bold)
                          (italic? 'helvetica-oblique)
                          (else 'helvetica))))))

    (define (core14-width-proc base unicode)
      (unless metrics-doc (set! metrics-doc (w:make-pdf)))
      (let ((font (w:pdf-use-font metrics-doc (core14-symbol base)))
            (cache (make-hash-table eqv?)))
        (lambda (code)
          (or (hash-table-ref/default cache code #f)
              (let* ((s (unicode code))
                     (w (if (and s (= (string-length s) 1))
                            (w:pdf-text-width font 1000 s)
                            500)))
                (hash-table-set! cache code w)
                w)))))

    (define (simple-font doc fdict)
      (let* ((first (number-or (resolve doc (pdf-dict-ref fdict 'FirstChar))
                               0))
             (widths (resolve doc (pdf-dict-ref fdict 'Widths)))
             (descriptor (resolve doc (pdf-dict-ref fdict 'FontDescriptor)))
             (missing (number-or (and (pdf-dict? descriptor)
                                      (resolve
                                       doc
                                       (pdf-dict-ref descriptor
                                                     'MissingWidth)))
                                 0))
             (scale (if (eq? (pdf-dict-ref fdict 'Subtype) 'Type3)
                        (let
                            ((m (resolve doc
                                         (pdf-dict-ref fdict 'FontMatrix))))
                          (* 1000
                             (number-or
                              (and (vector? m) (resolve doc (vector-ref m 0)))
                              0.001)))
                        1))
             (to-unicode (to-unicode-table doc fdict))
             (fallback (simple-unicode doc fdict))
             (unicode (if to-unicode
                          (lambda (code)
                            (or (hash-table-ref/default to-unicode code #f)
                                (fallback code)))
                          fallback))
             (width (if (vector? widths)
                        (lambda (code)
                          (let ((i (- code first)))
                            (* scale
                               (if (< -1 i (vector-length widths))
                                   (number-or
                                    (resolve doc (vector-ref widths i))
                                    missing)
                                   missing))))
                        (core14-width-proc
                         (let
                             ((b (resolve doc
                                          (pdf-dict-ref fdict 'BaseFont))))
                           (if (symbol? b) (symbol->string b) "Helvetica"))
                         unicode))))
        (make-font (make-vector 256 1) width unicode)))

    (define (to-unicode-table doc fdict)
      (let ((tu (resolve doc (pdf-dict-ref fdict 'ToUnicode))))
        (and (pdf-stream? tu)
             (guard (e (else #f))
               (let-values
                   (((_nb uni _cid) (parse-cmap (pdf-stream-data tu))))
                 uni)))))

    ;; --- composite fonts ------------------------------------------------------

    (define (cid-widths doc descendant)
      (let ((table (make-hash-table eqv?))
            (w (resolve doc (pdf-dict-ref descendant 'W))))
        (when (vector? w)
          (let loop ((i 0))
            (when (< (+ i 1) (vector-length w))
              (let ((first (resolve doc (vector-ref w i)))
                    (next (resolve doc (vector-ref w (+ i 1)))))
                (cond ((and (exact-integer? first) (vector? next))
                       (do ((k 0 (+ k 1))) ((= k (vector-length next)))
                         (hash-table-set!
                          table
                          (+ first k)
                          (number-or (resolve doc (vector-ref next k)) 0)))
                       (loop (+ i 2)))
                      ((and (exact-integer? first)
                            (exact-integer? next)
                            (< (+ i 2) (vector-length w)))
                       (let
                           ((width (number-or
                                    (resolve doc (vector-ref w (+ i 2)))
                                    0)))
                         (when (<= (- next first) 65535)
                           (do ((c first (+ c 1))) ((> c next))
                             (hash-table-set! table c width))))
                       (loop (+ i 3)))
                      (else (loop (+ i 1))))))))
        table))

    (define (composite-font doc fdict)
      (let* ((enc (resolve doc (pdf-dict-ref fdict 'Encoding)))
             (enc-name (if (symbol? enc) (symbol->string enc) ""))
             (descendant (let
                             ((d (resolve
                                  doc
                                  (pdf-dict-ref fdict 'DescendantFonts))))
                           (resolve doc
                                    (and (vector? d)
                                         (> (vector-length d) 0)
                                         (vector-ref d 0)))))
             (descendant (if (pdf-dict? descendant) descendant (pdf-dict)))
             (dw (number-or (resolve doc (pdf-dict-ref descendant 'DW)) 1000))
             (widths (cid-widths doc descendant))
             (to-unicode (to-unicode-table doc fdict))
             (ucs2? (or (string-contains? enc-name "UCS2")
                        (string-contains? enc-name "UTF16")))
             (nb (make-vector 256 2))
             (cids #f))
        ;; an embedded CMap gives the code lengths and the CIDs
        (when (pdf-stream? enc)
          (guard (e (else #f))
            (let-values (((nb2 _uni cid) (parse-cmap (pdf-stream-data enc))))
              (when nb2 (set! nb nb2))
              (when (> (hash-table-size cid) 0) (set! cids cid)))))
        (let
            ((cid-of (lambda (code)
                       (if cids
                           (hash-table-ref/default cids code code)
                           code))))
          (make-font nb
                     (lambda (code)
                       (hash-table-ref/default widths (cid-of code) dw))
                     (lambda (code)
                       (or (and to-unicode
                                (hash-table-ref/default to-unicode code #f))
                           (and ucs2?
                                (not (and (>= code #xD800) (<= code #xDFFF)))
                                (code-point->string code))))))))

    (define (load-font doc fdict)
      (if (eq? (pdf-dict-ref fdict 'Subtype) 'Type0)
          (composite-font doc fdict)
          (simple-font doc fdict)))

    ;; --- the interpreter -------------------------------------------------------

    (define identity '(1 0 0 1 0 0))

    (define (mat-mul m n)
      (let ((a (list-ref m 0))
            (b (list-ref m 1))
            (c (list-ref m 2))
            (d (list-ref m 3))
            (e (list-ref m 4))
            (f (list-ref m 5))
            (a2 (list-ref n 0))
            (b2 (list-ref n 1))
            (c2 (list-ref n 2))
            (d2 (list-ref n 3))
            (e2 (list-ref n 4))
            (f2 (list-ref n 5)))
        (list (+ (* a a2) (* b c2))
              (+ (* a b2) (* b d2))
              (+ (* c a2) (* d c2))
              (+ (* c b2) (* d d2))
              (+ (* e a2) (* f c2) e2)
              (+ (* e b2) (* f d2) f2))))

    (define (mat-invert m)
      (let* ((a (list-ref m 0))
             (b (list-ref m 1))
             (c (list-ref m 2))
             (d (list-ref m 3))
             (e (list-ref m 4))
             (f (list-ref m 5))
             (det (- (* a d) (* b c))))
        (if (= det 0)
            identity
            (list (/ d det)
                  (/ (- b) det)
                  (/ (- c) det)
                  (/ a det)
                  (/ (- (* c f) (* d e)) det)
                  (/ (- (* b e) (* a f)) det)))))

    (define (translate tx ty) (list 1 0 0 1 tx ty))

    (define (numbers args n)
      (and (>= (length args) n)
           (let loop ((a args) (k 0) (acc '()))
             (if (= k n)
                 (reverse acc)
                 (and (number? (car a))
                      (loop (cdr a) (+ k 1) (cons (car a) acc)))))))

    ;; graphics state: the parts the text needs
    (define-record-type <gstate>
      (make-gstate ctm font size tc tw th tl ts)
      gstate?
      (ctm gs-ctm)
      (font gs-font)
      (size gs-size)
      (tc gs-tc)
      (tw gs-tw)
      (th gs-th)
      (tl gs-tl)
      (ts gs-ts))

    ;; Runs the content data with resources; calls emit with each
    ;; glyph (text x y x-end size) in page space.
    (define (interpret doc data resources ctm fonts emit depth)
      (let ((gs (make-gstate ctm #f 0 0 0 1 0 0))
            (stack '())
            (tm identity)
            (tlm identity))
        (define (set-gs! . changes)
          (let
              ((get (lambda (key default)
                      (let ((e (assq key changes))) (if e (cdr e) default)))))
            (set! gs
                  (make-gstate (get 'ctm (gs-ctm gs))
                               (get 'font (gs-font gs))
                               (get 'size (gs-size gs))
                               (get 'tc (gs-tc gs))
                               (get 'tw (gs-tw gs))
                               (get 'th (gs-th gs))
                               (get 'tl (gs-tl gs))
                               (get 'ts (gs-ts gs))))))
        (define (font-named name)
          (let* ((fdicts (resolve doc (pdf-dict-ref resources 'Font)))
                 (ref (and (pdf-dict? fdicts) (pdf-dict-ref fdicts name)))
                 (key (and (pdf-ref? ref) (pdf-ref-number ref))))
            (or (and key (hash-table-ref/default fonts key #f))
                (let* ((fdict (resolve doc ref))
                       (font (and (pdf-dict? fdict)
                                  (guard (e (else #f))
                                    (load-font doc fdict)))))
                  (when (and key font) (hash-table-set! fonts key font))
                  font))))
        (define (td! tx ty)
          (set! tlm (mat-mul (translate tx ty) tlm))
          (set! tm tlm))
        (define (show! bytes)
          (let ((font (gs-font gs))
                (size (gs-size gs))
                (th (gs-th gs)))
            (when font
              (for-each (lambda (c)
                          (let* ((code (car c))
                                 (w0 ((font-width font) code))
                                 (tx (*
                                      (+
                                       (* (/ (number-or w0 0) 1000) size)
                                       (gs-tc gs)
                                       (if (and (= code 32) (= (cdr c) 1))
                                           (gs-tw gs)
                                           0))
                                      th))
                                 (trm (mat-mul
                                       (mat-mul
                                        (list (* size th)
                                              0
                                              0
                                              size
                                              0
                                              (gs-ts gs))
                                        tm)
                                       (gs-ctm gs)))
                                 (end (mat-mul (mat-mul (translate tx 0) tm)
                                               (gs-ctm gs)))
                                 (text ((font-unicode font) code)))
                            (emit (or text "")
                                  (list-ref trm 4)
                                  (list-ref trm 5)
                                  (list-ref end 4)
                                  (list-ref end 5)
                                  (let ((c (list-ref trm 2))
                                        (d (list-ref trm 3)))
                                    (sqrt (+ (* c c) (* d d)))))
                            (set! tm (mat-mul (translate tx 0) tm))))
                        (font-codes font bytes)))))
        (define (adjust! n)
          (set! tm
                (mat-mul (translate (* (/ (- n) 1000) (gs-size gs) (gs-th gs))
                                    0)
                         tm)))
        (for-each (lambda (op)
                    (let ((name (car op))
                          (args (cdr op)))
                      (cond ((string=? name "q") (set! stack (cons gs stack)))
                            ((string=? name "Q")
                             (when (pair? stack)
                               (set! gs (car stack))
                               (set! stack (cdr stack))))
                            ((string=? name "cm")
                             (let ((m (numbers args 6)))
                               (when m
                                 (set-gs!
                                  (cons 'ctm (mat-mul m (gs-ctm gs)))))))
                            ((string=? name "BT")
                             (set! tm identity)
                             (set! tlm identity))
                            ((string=? name "Tf")
                             (when
                                 (and (= (length args) 2)
                                      (symbol? (car args))
                                      (number? (cadr args)))
                               (set-gs! (cons 'font (font-named (car args)))
                                        (cons 'size (cadr args)))))
                            ((string=? name "Td")
                             (let ((n (numbers args 2)))
                               (when n (td! (car n) (cadr n)))))
                            ((string=? name "TD")
                             (let ((n (numbers args 2)))
                               (when n
                                 (set-gs! (cons 'tl (- (cadr n))))
                                 (td! (car n) (cadr n)))))
                            ((string=? name "Tm")
                             (let ((m (numbers args 6)))
                               (when m
                                 (set! tlm m)
                                 (set! tm m))))
                            ((string=? name "T*") (td! 0 (- (gs-tl gs))))
                            ((string=? name "Tc")
                             (let ((n (numbers args 1)))
                               (when n (set-gs! (cons 'tc (car n))))))
                            ((string=? name "Tw")
                             (let ((n (numbers args 1)))
                               (when n (set-gs! (cons 'tw (car n))))))
                            ((string=? name "Tz")
                             (let ((n (numbers args 1)))
                               (when n (set-gs! (cons 'th (/ (car n) 100))))))
                            ((string=? name "TL")
                             (let ((n (numbers args 1)))
                               (when n (set-gs! (cons 'tl (car n))))))
                            ((string=? name "Ts")
                             (let ((n (numbers args 1)))
                               (when n (set-gs! (cons 'ts (car n))))))
                            ((string=? name "Tj")
                             (when (and (pair? args) (pdf-string? (car args)))
                               (show! (pdf-string-bytes (car args)))))
                            ((string=? name "'")
                             (td! 0 (- (gs-tl gs)))
                             (when (and (pair? args) (pdf-string? (car args)))
                               (show! (pdf-string-bytes (car args)))))
                            ((string=? name "\"")
                             (when (= (length args) 3)
                               (when (number? (car args))
                                 (set-gs! (cons 'tw (car args))))
                               (when (number? (cadr args))
                                 (set-gs! (cons 'tc (cadr args))))
                               (td! 0 (- (gs-tl gs)))
                               (when (pdf-string? (caddr args))
                                 (show! (pdf-string-bytes (caddr args))))))
                            ((string=? name "TJ")
                             (when (and (pair? args) (vector? (car args)))
                               (vector-for-each
                                (lambda (x)
                                  (cond
                                   ((pdf-string? x)
                                    (show! (pdf-string-bytes x)))
                                   ((number? x) (adjust! x))))
                                (car args))))
                            ((string=? name "Do")
                             (when
                                 (and (pair? args)
                                      (symbol? (car args))
                                      (< depth 16))
                               (let* ((xobjects
                                       (resolve
                                        doc
                                        (pdf-dict-ref resources 'XObject)))
                                      (x
                                       (and
                                        (pdf-dict? xobjects)
                                        (resolve
                                         doc
                                         (pdf-dict-ref xobjects
                                                       (car args))))))
                                 (when
                                     (and
                                      (pdf-stream? x)
                                      (eq?
                                       (resolve doc (pdf-dict-ref x 'Subtype))
                                       'Form))
                                   (let*
                                       ((m
                                         (let
                                             ((m
                                               (resolve
                                                doc
                                                (pdf-dict-ref x 'Matrix))))
                                           (if
                                            (and (vector? m)
                                                 (= (vector-length m) 6))
                                            (map
                                             (lambda (v)
                                               (number-or (resolve doc v) 0))
                                             (vector->list m))
                                            identity)))
                                        (res
                                         (let
                                             ((r
                                               (resolve
                                                doc
                                                (pdf-dict-ref x 'Resources))))
                                           (if (pdf-dict? r) r resources)))
                                        (data
                                         (guard (e (else #f))
                                           (pdf-stream-data x))))
                                     (when data
                                       (interpret doc data res
                                                  (mat-mul m (gs-ctm gs))
                                                  fonts
                                                  emit
                                                  (+ depth 1)))))))))))
                  (pdf-content-operations data))))

    ;; --- glyphs to lines ---------------------------------------------------------

    (define (page-of doc page)
      (if (exact-integer? page)
          (let ((pages (pdf-pages doc)))
            (unless (< -1 page (length pages))
              (error "pdf text: no page with index" page))
            (list-ref pages page))
          page))

    ;; page space -> displayed page (origin bottom left)
    (define (page->display page)
      (let* ((box (pdf-page-crop-box page))
             (x0 (car box))
             (y0 (cadr box))
             (w (- (caddr box) x0))
             (h (- (cadddr box) y0)))
        (mat-invert (case (pdf-page-rotation page)
                      ((90) (list 0 1 -1 0 (+ x0 w) y0))
                      ((180) (list -1 0 0 -1 (+ x0 w) (+ y0 h)))
                      ((270) (list 0 -1 1 0 x0 (+ y0 h)))
                      (else (list 1 0 0 1 x0 y0))))))

    (define (apply-point m x y)
      (cons (+ (* (list-ref m 0) x) (* (list-ref m 2) y) (list-ref m 4))
            (+ (* (list-ref m 1) x) (* (list-ref m 3) y) (list-ref m 5))))

    (define (pdf-page-glyphs doc page)
      "Syntax: (pdf-page-glyphs doc page)
Library: (scm pdf text)
Description: The characters shown on page (a page of doc or its index
  from 0), in the order the page draws them, as a list of lists
  (text x y x-end size): text is the character's text (a string, empty
  when the font does not say which character it is; a ligature gives
  several letters), x and y its origin on the baseline and x-end where
  the next character would follow, in points on the page as displayed
  (origin bottom left), size its font size. For reading text that is
  laid out in fields, such as invoices and forms.
Example:
  (car (pdf-page-glyphs doc 0)) => (\"H\" 72.0 769.4 80.7 12.0)"
      (let* ((page (page-of doc page))
             (to-display (page->display page))
             (acc '()))
        (for-each (lambda (stream)
                    (let
                        ((data (guard (e (else #f))
                                 (pdf-stream-data stream))))
                      (when data
                        (interpret doc data
                                   (pdf-page-resources page)
                                   identity
                                   (make-hash-table eqv?)
                                   (lambda (text x y x2 y2 size)
                                     (let
                                         ((p (apply-point to-display x y))
                                          (p2 (apply-point to-display x2 y2)))
                                       (set!
                                        acc
                                        (cons
                                         (list (normalize text)
                                               (inexact (car p))
                                               (inexact (cdr p))
                                               (inexact (car p2))
                                               (inexact size))
                                         acc))))
                                   0))))
                  ;; the content streams of a page are one content stream
                  (list (pdf-stream (pdf-dict)
                                    (apply
                                     bytevector-append
                                     (map
                                      (lambda (s)
                                        (bytevector-append
                                         (or
                                          (guard (e (else #f))
                                            (pdf-stream-data s))
                                          (bytevector))
                                         (bytevector 10)))
                                      (pdf-page-contents page))))))
        (reverse acc)))

    (define (glyph-text g) (car g))
    (define (glyph-x g) (cadr g))
    (define (glyph-y g) (caddr g))
    (define (glyph-x2 g) (cadddr g))
    (define (glyph-size g) (max 1.0 (list-ref g 4)))

    (define (sort-by less? lst)
      (define (merge a b)
        (cond ((null? a) b)
              ((null? b) a)
              ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
              (else (cons (car a) (merge (cdr a) b)))))
      (let sort ((l lst))
        (if (or (null? l) (null? (cdr l)))
            l
            (let split ((l l) (a '()) (b '()))
              (if (null? l)
                  (merge (sort (reverse a)) (sort (reverse b)))
                  (split (cdr l) (cons (car l) b) a))))))

    ;; A run: glyphs drawn one after the other on one baseline.
    (define-record-type <run>
      (make-run glyphs y size x0 x1)
      run?
      (glyphs run-glyphs)
      (y run-y)
      (size run-size)
      (x0 run-x0)
      (x1 run-x1))

    (define (finish-run glyphs)
      (let ((gs (reverse glyphs)))
        (make-run gs
                  (glyph-y (car gs))
                  (apply max (map glyph-size gs))
                  (apply min (map glyph-x gs))
                  (apply max (map glyph-x2 gs)))))

    ;; Glyphs in drawing order make runs: a glyph continues the run when
    ;; it is near its baseline and does not go back.
    (define (glyph-runs glyphs)
      (let loop ((gs glyphs) (current '()) (runs '()))
        (cond ((null? gs)
               (reverse (if (null? current)
                            runs
                            (cons (finish-run current) runs))))
              ((string=? (glyph-text (car gs)) "")
               (loop (cdr gs) current runs))
              ((null? current) (loop (cdr gs) (list (car gs)) runs))
              (else (let* ((g (car gs))
                           (prev (car current))
                           (base (glyph-y (car (reverse current))))
                           (small (min (glyph-size g) (glyph-size prev)))
                           (large (max (glyph-size g) (glyph-size prev)))
                           (gap (- (glyph-x g) (glyph-x2 prev)))
                           ;; right after the previous glyph a raised or lowered
                           ;; one (a superscript, a subscript) still belongs here
                           (tolerance (if (<= gap large)
                                          (* 0.5 large)
                                          (* 0.6 small))))
                      (if (and (<= (abs (- (glyph-y g) base)) tolerance)
                               (>= gap (* -0.6 small)))
                          (loop (cdr gs) (cons g current) runs)
                          (loop (cdr gs)
                                (list g)
                                (cons (finish-run current) runs))))))))

    (define (run-text r)
      (apply string-append (map glyph-text (run-glyphs r))))

    ;; Lines: lists of runs on one baseline, left to right, the lines
    ;; top to bottom. A run that repeats another one on the same place
    ;; (overprinted for a bold look) is left out.
    (define (group-lines glyphs)
      (let
          ((runs (sort-by (lambda (a b) (> (run-y a) (run-y b)))
                          (glyph-runs glyphs))))
        (define (finish line)
          (sort-by (lambda (a b) (< (run-x0 a) (run-x0 b))) line))
        (let loop ((rs runs) (line '()) (acc '()))
          (cond ((null? rs)
                 (reverse (if (null? line) acc (cons (finish line) acc))))
                ((null? line) (loop (cdr rs) (list (car rs)) acc))
                (else (let* ((r (car rs))
                             (first (car (reverse line))))
                        (cond ((> (abs (- (run-y r) (run-y first)))
                                  (* 0.3 (min (run-size r) (run-size first))))
                               (loop (cdr rs)
                                     (list r)
                                     (cons (finish line) acc)))
                              ((let dup ((l line))
                                 (and (pair? l)
                                      (or
                                       (and
                                        (string=? (run-text (car l))
                                                  (run-text r))
                                        (<
                                         (abs (- (run-x0 (car l)) (run-x0 r)))
                                         (* 0.3 (run-size r))))
                                       (dup (cdr l)))))
                               (loop (cdr rs) line acc))
                              (else (loop (cdr rs) (cons r line) acc)))))))))

    (define (string-trim-right s)
      (let loop ((n (string-length s)))
        (if (and (> n 0) (char=? (string-ref s (- n 1)) #\space))
            (loop (- n 1))
            (substring s 0 n))))

    ;; The text of a line: its glyphs in order, a space where the gap
    ;; before a glyph is wide.
    (define (line-text line)
      (let loop ((gs (apply append (map run-glyphs line)))
                 (prev #f)
                 (acc '()))
        (if (null? gs)
            (string-trim-right (apply string-append (reverse acc)))
            (let* ((g (car gs))
                   (space? (and prev
                                (> (- (glyph-x g) (glyph-x2 prev))
                                   (* 0.18
                                      (min (glyph-size g) (glyph-size prev))))
                                (not (char=? (last-char (glyph-text prev))
                                             #\space))
                                (not (char=? (string-ref (glyph-text g) 0)
                                             #\space)))))
              (loop (cdr gs)
                    g
                    (cons (glyph-text g) (if space? (cons " " acc) acc)))))))

    (define (last-char s) (string-ref s (- (string-length s) 1)))

    (define (lines-of doc page)
      (let ((lines (group-lines (pdf-page-glyphs doc page))))
        (let loop ((ls lines) (prev #f) (acc '()))
          (if (null? ls)
              (reverse acc)
              (let* ((line (car ls))
                     (y (run-y (car line)))
                     (size (apply max (map run-size line)))
                     (text (line-text line)))
                ;; a tall gap is an empty line, as between paragraphs
                (loop (cdr ls)
                      (cons y size)
                      (cons text
                            (if (and prev
                                     (> (- (car prev) y)
                                        (* 2.0 (max size (cdr prev)))))
                                (cons "" acc)
                                acc))))))))

    (define (pdf-page-lines doc page)
      "Syntax: (pdf-page-lines doc page)
Library: (scm pdf text)
Description: The text of page (a page of doc or its index from 0) as
  a list of lines, top to bottom: the characters on one baseline left
  to right, a space where they are far apart, an empty line where a
  tall gap separates text (as between paragraphs). Text in columns
  side by side shares lines.
Example: (pdf-page-lines doc 0) => (\"Annual report\" \"\" \"Revenue grew ...\")"
      (lines-of doc page))

    (define (pdf-page-text doc page)
      "Syntax: (pdf-page-text doc page)
Library: (scm pdf text)
Description: The text of page (a page of doc or its index from 0): its
  lines (see pdf-page-lines), each ending in a newline.
Example: (display (pdf-page-text (read-pdf \"letter.pdf\") 0))"
      (apply string-append
             (map (lambda (l) (string-append l "\n")) (lines-of doc page))))

    (define form-feed (string (integer->char 12)))

    (define (pdf-text doc)
      "Syntax: (pdf-text doc)
Library: (scm pdf text)
Description: The text of all pages of doc (see pdf-page-text), with a
  form feed between pages, as pdftotext writes it.
Example: (string-length (pdf-text (read-pdf \"report.pdf\"))) => 48213"
      (let loop ((pages (pdf-pages doc))
                 (acc '()))
        (if (null? pages)
            (apply string-append (reverse acc))
            (loop (cdr pages)
                  (cons (pdf-page-text doc (car pages))
                        (if (null? acc) acc (cons form-feed acc)))))))

    (define (read-pdf-text path . options)
      "Syntax: (read-pdf-text path [options])
Library: (scm pdf text)
Description: The text of the PDF file at path (see pdf-text); options
  as for read-pdf of (scm pdf reader), such as a password.
Example: (read-pdf-text \"report.pdf\") => \"Annual report\\n\\n...\""
      (pdf-text (apply read-pdf path options)))))
