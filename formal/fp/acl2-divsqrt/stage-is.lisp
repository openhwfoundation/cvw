; stage-is.lisp
;
; Purpose: What it means that signals of the RTL are one stage of the model
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "centaur/sv/top" :dir :system)
(include-book "stage")

; {+2, +1, -1, -2}, one hot
(defund hot (q) (case q (2 8) (1 4) (0 0) (-1 2) (otherwise 1)))
; What the bit-level proof of a stage needs of the registers: before digit j the result has only the bits of j digits.
(defund aligned (op j ws wc u um d)
  (if (= j 0) (and (= wc 0) (= u 0) (= um (expt 2 70)) (if (= op 1) (< ws (expt 2 70)) (and (<= (expt 2 70) ws) (< ws (expt 2 71)) (<= (expt 2 70) d))))
    (and (= (loghead (- 72 (* 2 j)) u) 0) (= um (loghead 71 (- u (* 4 (rtl::kk j))))))))
(defund stage-is (op j ws wc u um d dig ws1 wc1 u1 um1)
  (implies (aligned op j ws wc u um d)
           (mv-let (q ws2 wc2 u2 um2) (rtl::stage op j ws wc u d)
             (and (equal dig (hot q)) (equal ws1 ws2) (equal wc1 wc2) (equal u1 u2) (equal um1 um2)))))
(defund wzero (ws wc) (equal (loghead 74 (+ ws wc)) 0))
