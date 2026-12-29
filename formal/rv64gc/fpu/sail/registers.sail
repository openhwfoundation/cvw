// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Access to registers and memory for the clauses that extract.py keeps.  Trusted, with begin.sail and step.sail.

function rF(Fregidx(i) : fregidx) -> flenbits = if i == rs1_idx then frs1 else frs2
function wF(_i : fregidx, v : flenbits) -> unit = { fd_we = true; fd_val = v }
function rX(_i : regidx) -> xlenbits = xrs1
// The integer register file, outside the FPU, ignores writes to x0
function wX(_i : regidx, v : xlenbits) -> unit = { xd_we = true; xd_val = v }
overload F = { rF, wF }
overload X = { rX, wX }

function rF_D(i : fregidx) -> bits(64) = F(i)
function wF_H(i : fregidx, v : bits(16)) -> unit = F(i) = nan_box(v)
function wF_S(i : fregidx, v : bits(32)) -> unit = F(i) = nan_box(v)
function wF_D(i : fregidx, v : bits(64)) -> unit = F(i) = v
overload F_H = { wF_H }
overload F_S = { wF_S }
overload F_D = { rF_D, wF_D }

function accrue_fflags(flags : bits(5)) -> unit = accrued = accrued | flags
