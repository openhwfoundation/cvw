; rvfp.lisp
;
; Purpose: What RISC-V floating-point instructions must return, stated with exact rational arithmetic
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "rtl/rel11/lib/top" :dir :system)

; A format f is (hp), (sp) or (dp).  rnd rounds a rational to a given precision with no exponent limit;
; drnd rounds it to the spacing of the subnormal numbers of a format.  Both are from Russinoff's library.
; Flags are the fflags bits: NV 16, DZ 8, OF 4, UF 2, NX 1.

(defund rv-mode (rm)
  (case rm (0 'rne) (1 'rtz) (2 'rdn) (3 'rup) (otherwise 'rna)))

(defund qnan (f) (cat 0 1 (1- (expt 2 (1+ (expw f)))) (1+ (expw f)) 0 (1- (sigw f))))

(defund width (f) (+ 1 (expw f) (sigw f)))

; A narrow value in a 64-bit register has ones above it.  Anything else reads as the canonical NaN.
(defund unbox (x f)
  (if (= (width f) 64)
      (bits x 63 0)
    (if (= (bits x 63 (width f)) (1- (expt 2 (- 64 (width f)))))
        (bits x (1- (width f)) 0)
      (qnan f))))

(defund box (x f)
  (if (= (width f) 64)
      x
    (cat (1- (expt 2 (- 64 (width f)))) (- 64 (width f)) x (width f))))

; Round a nonzero rational and encode it.  Tiny means tiny after rounding with an unbounded exponent.
(defund rv-round (u mode f)
  (let* ((r (rnd u mode (prec f)))
         (d (drnd u mode f))
         (sgn (if (< u 0) 1 0)))
    (cond ((> (abs r) (lpn f))
           (mv (if (or (eql mode 'rtz)
                       (and (eql mode 'rdn) (> u 0))
                       (and (eql mode 'rup) (< u 0)))
                   (nencode (* (sgn u) (lpn f)) f)
                 (iencode sgn f))
               5))
          ((< (abs r) (spn f))
           (mv (cond ((= d 0) (zencode sgn f))
                     ((= (abs d) (spn f)) (nencode d f))
                     (t (dencode d f)))
               (if (= d u) 0 3)))
          (t (mv (nencode r f) (if (= r u) 0 1))))))

; x*y+z.  neg-p negates the product and neg-z the addend.
(defund rv-fma (x y z neg-p neg-z mode f)
  (let* ((ps (logxor neg-p (logxor (sgnf x f) (sgnf y f))))
         (zs (logxor neg-z (sgnf z f)))
         (bad (or (and (infp x f) (zerp y f)) (and (zerp x f) (infp y f)))))
    (cond ((or bad (snanp x f) (snanp y f) (snanp z f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f) (nanp z f)) (mv (qnan f) 0))
          ((or (infp x f) (infp y f))
           (if (and (infp z f) (not (= ps zs))) (mv (qnan f) 16) (mv (iencode ps f) 0)))
          ((infp z f) (mv (iencode zs f) 0))
          (t (let ((u (+ (* (if (= neg-p 1) -1 1) (decode x f) (decode y f))
                         (* (if (= neg-z 1) -1 1) (decode z f)))))
               (if (= u 0)
                   (mv (zencode (if (= ps zs) ps (if (eql mode 'rdn) 1 0)) f) 0)
                 (rv-round u mode f)))))))

(defund rv-add (x y neg-y mode f)
  (let* ((xs (sgnf x f))
         (ys (logxor neg-y (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((infp x f)
           (if (and (infp y f) (not (= xs ys))) (mv (qnan f) 16) (mv (iencode xs f) 0)))
          ((infp y f) (mv (iencode ys f) 0))
          (t (let ((u (+ (decode x f) (* (if (= neg-y 1) -1 1) (decode y f)))))
               (if (= u 0)
                   (mv (zencode (if (= xs ys) xs (if (eql mode 'rdn) 1 0)) f) 0)
                 (rv-round u mode f)))))))

(defund rv-mul (x y mode f)
  (let ((ps (logxor (sgnf x f) (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((or (and (infp x f) (zerp y f)) (and (zerp x f) (infp y f))) (mv (qnan f) 16))
          ((or (infp x f) (infp y f)) (mv (iencode ps f) 0))
          ((or (zerp x f) (zerp y f)) (mv (zencode ps f) 0))
          (t (rv-round (* (decode x f) (decode y f)) mode f)))))

; Between formats
(defund rv-cvt-ff (x mode from to)
  (cond ((snanp x from) (mv (qnan to) 16))
        ((nanp x from) (mv (qnan to) 0))
        ((infp x from) (mv (iencode (sgnf x from) to) 0))
        ((zerp x from) (mv (zencode (sgnf x from) to) 0))
        (t (rv-round (decode x from) mode to))))

; Integer (already signed or unsigned) to float
(defund rv-cvt-if (i mode f)
  (if (= i 0) (mv (zencode 0 f) 0) (rv-round i mode f)))

; Round a rational to an integer
(defund rnd-int (u mode)
  (case mode
    (rtz (if (< u 0) (cg u) (fl u)))
    (rdn (fl u))
    (rup (cg u))
    (rna (if (< u 0) (- (fl (+ (- u) 1/2))) (fl (+ u 1/2))))
    (otherwise (cond ((< (- u (fl u)) 1/2) (fl u))
                     ((> (- u (fl u)) 1/2) (cg u))
                     ((evenp (fl u)) (fl u))
                     (t (cg u))))))

; Float to integer in lo..hi.  NaN converts like plus infinity.
(defund rv-cvt-fi (x mode f lo hi)
  (cond ((nanp x f) (mv hi 16))
        ((infp x f) (mv (if (= (sgnf x f) 1) lo hi) 16))
        (t (let* ((u (decode x f)) (r (rnd-int u mode)))
             (cond ((< r lo) (mv lo 16))
                   ((> r hi) (mv hi 16))
                   (t (mv r (if (= r u) 0 1))))))))

(defund rv-class (x f)
  (let ((s (sgnf x f)))
    (cond ((snanp x f) 256)
          ((qnanp x f) 512)
          ((infp x f) (if (= s 1) 1 128))
          ((normp x f) (if (= s 1) 2 64))
          ((denormp x f) (if (= s 1) 4 32))
          (t (if (= s 1) 8 16)))))

; Order of two numbers that are not NaN; infinities are beyond all finite numbers.
(defund rv-lt (x y f)
  (cond ((infp x f) (and (= (sgnf x f) 1) (not (and (infp y f) (= (sgnf y f) 1)))))
        ((infp y f) (= (sgnf y f) 0))
        (t (< (decode x f) (decode y f)))))

(defund rv-eq (x y f)
  (if (or (infp x f) (infp y f)) (= x y) (= (decode x f) (decode y f))))

(defund rv-feq (x y f)
  (if (or (nanp x f) (nanp y f))
      (mv 0 (if (or (snanp x f) (snanp y f)) 16 0))
    (mv (if (rv-eq x y f) 1 0) 0)))

; or-eq chooses fle; quiet chooses the Zfa forms that signal only for signalling NaNs
(defund rv-flt (x y or-eq quiet f)
  (if (or (nanp x f) (nanp y f))
      (mv 0 (if (and quiet (not (snanp x f)) (not (snanp y f))) 0 16))
    (mv (if (or (rv-lt x y f) (and or-eq (rv-eq x y f))) 1 0) 0)))

; fmin and fmax; -0 is less than +0.  prop chooses the Zfa forms, which return NaN if either input is NaN.
(defund rv-minmax (x y max prop f)
  (let ((nv (if (or (snanp x f) (snanp y f)) 16 0)))
    (cond ((and (nanp x f) (or prop (nanp y f))) (mv (qnan f) nv))
          ((nanp x f) (mv y nv))
          ((nanp y f) (mv (if prop (qnan f) x) nv))
          (t (let ((x-less (or (rv-lt x y f)
                               (and (rv-eq x y f) (= (sgnf x f) 1)))))
               (mv (if x-less (if max y x) (if max x y)) nv))))))

(defund rv-sgnj (x y op f)
  (cat (case op
         (0 (sgnf y f))
         (1 (logxor 1 (sgnf y f)))
         (otherwise (logxor (sgnf x f) (sgnf y f))))
       1
       (bits x (- (width f) 2) 0)
       (1- (width f))))
