; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
; yosys-smtbmc needs argument types that are one word
(define-sort BV64 () (_ BitVec 64))
(define-sort BV128 () (_ BitVec 128))
(define-sort BV304 () (_ BitVec 304))
(declare-fun f_mul128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_div64 (BV64 BV64) (_ BitVec 64))
(declare-fun f_mod64 (BV64 BV64) (_ BitVec 64))
(declare-fun f_div128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_mod128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_sdiv128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_smod128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_mul304 (BV304 BV304) (_ BitVec 304))
%%
