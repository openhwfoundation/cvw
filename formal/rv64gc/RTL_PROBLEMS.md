# RTL problems that the rv64gc proof leaves out

<!-- SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 -->

The statement in [README.md](README.md) stops at each of these. All were reproduced in Verilator on unmodified RTL. The issues have the reproducers.
When a fix is merged, the exclusion can go, and the proof has to be run again.

## `WalkMoves`: a fetch goes on during its own page-table walk

[Issue 2253](https://github.com/openhwfoundation/cvw/issues/2253), fix proposed in [PR 2255](https://github.com/openhwfoundation/cvw/pull/2255).
SINVAL.VMA with rs2 other than x0 does not raise `CSRWriteFenceM`, so it does not flush the fetch. In its first cycle in M every ITLB lookup misses, which starts a walk. In the next cycle a global entry, which the fence leaves, answers again, and the fetch goes on.
If the fetch crosses a page, `PCSpillF` moves to the second page in the middle of the walk, and the entry or the fault goes to the wrong page.
Seen: a page fault at a mapped address, and a wrong line in the data cache. `thm_moves` in `mmu` shows that no other instruction does this.

## `ModeMix` (T5): an entry of one paging mode translates another address in another mode

[Issue 2231](https://github.com/openhwfoundation/cvw/issues/2231).
`tlbcamline.sv` ignores VPN[4:3] of the stored key in Sv39, and VPN[4] in Sv48. An entry that was filled in a wider mode, for an address that is not canonical in the current mode, can then match.
Seen: after Sv57 loads 0x80_8000_0000, a load of 0x00_8000_0000 in Sv39 with the same ASID gets the data of the first page. With both entries in the TLB, the load goes to the OR of the two physical addresses.
The ISA lets a hart use an old translation of a given virtual address, but not that of another address. The step "dtlb fails when the paging mode changes" of `mmu` shows it two cycles after reset, and will fail once the RTL is right.

## Traps during `ExternalStall`

These need `ExternalStall` = 1, which only the FPGA tops use (`RVVIStall`).
PRs 2214 and 2251 are proposed for this group. They do not close it: the proof with them applied is not finished, and it has found cases that are left:

- With PR 2214, an interrupt that goes away during the stall can make a store that crosses a cache line lose its first half. `main` does this too, and more often.
- With PR 2251, a store whose fetch faulted waits in M and still makes its access, and a trap can cut off a page-table walk and a bus burst. `main` does not make that access.

The cases that the proof leaves out:

- **`SpillLost`**, item 1 of [issue 2235](https://github.com/openhwfoundation/cvw/issues/2235); see [PR 2251](https://github.com/openhwfoundation/cvw/pull/2251) and [PR 2214](https://github.com/openhwfoundation/cvw/pull/2214). A load or store crosses a cache line, and a trap comes in its second half. `align.sv` clears its state although M is stalled, so the access starts again at the first half while the data cache works with the set of the second half. A store then overwrites a line that the program did not address. The trap CSRs are right, so software does not notice.
- **`Withdrawn`**, [issue 2213](https://github.com/openhwfoundation/cvw/issues/2213); see [PR 2214](https://github.com/openhwfoundation/cvw/pull/2214). An interrupt goes away during the stall, and an instruction is lost. The instruction cache can also compare the fetch with the tags of the set of the trap vector, so that an instruction of another address runs.
- **`LostFault`**, [issue 2254](https://github.com/openhwfoundation/cvw/issues/2254); see [PR 2251](https://github.com/openhwfoundation/cvw/pull/2251). The walker reports a data fault in one cycle. If `ExternalStall` is 1 in that cycle, the trap is dropped and the same walk starts again. With `ExternalStall` = 1 in one cycle of every 11, this repeats without end.

## No harm known

- While FENCE.I is in M, an ITLB walk that reads an uncached entry puts the start of the 64-byte line on the bus, not the address of the entry. No effect on a program was found; `cache/CONTRACT.md` says why. [PR 2186](https://github.com/openhwfoundation/cvw/pull/2186) changes it.
