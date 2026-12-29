; sat.lisp
;
; Purpose: Bit-level proof setup: SAT answers count only when ACL2 has checked their LRAT proof
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "FGL")
(include-book "centaur/fgl/top" :dir :system)
(include-book "rtl/rel11/lib/top" :dir :system)
(local (include-book "arithmetic-5/top" :dir :system))

(define cadical-config ()
  (satlink::make-config :cmdline "cadical-lrat.sh" :verbose nil :mintime 1 :remove-temps t :lrat-check t))
(defattach fgl-satlink-config cadical-config)
(defattach fgl-toplevel-sat-check-config monolithic-sat-without-transforms)

; Bit fields of the RTL library in terms of operations that FGL knows.
(def-fgl-rewrite bits-fgl
  (implies (and (syntaxp (and (integerp i) (integerp j))) (integerp x) (natp j) (natp i) (<= j i))
           (equal (rtl::bits x i j) (loghead (- (1+ i) j) (logtail j x))))
  :hints (("Goal" :in-theory (enable rtl::bits rtl::fl acl2::loghead$inline acl2::logtail$inline acl2::ifloor$inline acl2::imod$inline acl2::expt2$inline))))
(def-fgl-rewrite bitn-fgl
  (implies (and (syntaxp (integerp n)) (integerp x) (natp n))
           (equal (rtl::bitn x n) (loghead 1 (logtail n x))))
  :hints (("Goal" :in-theory (enable rtl::bitn) :use ((:instance bits-fgl (i n) (j n))))))
(def-fgl-rewrite binary-cat-fgl
  (implies (and (syntaxp (and (integerp m) (integerp n))) (integerp x) (integerp y) (posp m) (posp n))
           (equal (rtl::binary-cat x m y n) (logapp n y (loghead m x))))
  :hints (("Goal" :in-theory (enable rtl::binary-cat acl2::logapp acl2::expt2$inline acl2::logtail$inline acl2::ifloor$inline) :use ((:instance bits-fgl (i (1- m)) (j 0)) (:instance bits-fgl (x y) (i (1- n)) (j 0))))))
