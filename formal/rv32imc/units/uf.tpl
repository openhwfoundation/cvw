; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
; yosys-smtbmc needs argument types that are one word
(define-sort BV32 () (_ BitVec 32))
(define-sort BV64 () (_ BitVec 64))
(define-sort BV128 () (_ BitVec 128))
(declare-fun f_mul64 (BV64 BV64) (_ BitVec 64))
(declare-fun f_div32 (BV32 BV32) (_ BitVec 32))
(declare-fun f_mod32 (BV32 BV32) (_ BitVec 32))
(declare-fun f_div128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_mod128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_sdiv128 (BV128 BV128) (_ BitVec 128))
(declare-fun f_smod128 (BV128 BV128) (_ BitVec 128))
%%
