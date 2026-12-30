///////////////////////////////////////////
// privdec.sv
//
// Written:  David Harris David_Harris@hmc.edu 9 January 2021
// Modified: Rose Thompson, Jinghe Yu, Domenico Ottolia, Katherine Parry
//
// Purpose: Privileged instruction decoder.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module privdec import cvw::*; #(parameter cvw_t P) (
  input  logic         clk, reset,
  input  logic         StallM,                              // Memory stage stalled: the wfi or wrs stays in M
  input  logic [31:7]  InstrM,                              // privileged instruction function field
  input  logic         PrivilegedM,                         // is this a privileged instruction (from IEU controller)
  input  logic         IllegalIEUFPUInstrM,                 // Not a legal IEU instruction
  input  logic         IllegalCSRAccessM,                   // Not a legal CSR access
  input  logic [1:0]   PrivilegeModeW,                      // current privilege level
  input  logic         STATUS_TSR, STATUS_TVM, STATUS_TW,   // status bits
  input  logic         ReservationValidW,                   // a reservation is held; Zawrs wrs only waits while this is set
  input  logic         IntPendingM,                         // a locally enabled interrupt is pending: ends any wait
  input  logic         CommittedM,                          // LSU busy: with a wfi or wrs in M, a page table walk for the fetch behind it
  output logic         IllegalInstrFaultM,                  // Illegal instruction
  output logic         EcallFaultM, BreakpointFaultM,       // Ecall or breakpoint; traps without retiring
  output logic         sretM, mretM, RetM,                  // return instructions
  output logic         WaitM,                               // wfi or wrs in M is waiting: stall the pipeline
  output logic         WaitedM,                             // wfi or wrs in M has waited (not a delayed WaitM): it retires before an interrupt is taken
  output logic         sfencevmaM,                          // invalidate TLB entries: sfence.vma, sinval.vma (and sfence.w.inval, sfence.inval.ir unless TLB_EXACT_FENCE_INVAL)
  output logic         sfencevmaAllM,                       // sfence.vma with rs2=x0: flush all TLB entries including global
  output logic         sfencevmaAdrM                        // sfence.vma with rs1!=x0: flush only entries that translate the address in rs1
);

  logic                rs1zeroM, rdzeroM;                   // rs1 / rd field = 0
  logic                IllegalPrivilegedInstrM;             // privileged instruction isn't a legal one or in legal mode
  logic                wfiM, wrsntoM, wrsstoM;              // wfi, Zawrs wrs.nto / wrs.sto instructions
  logic                TWTimeoutM;                          // mstatus.TW time limit reached: illegal instruction
  logic                STOTimeoutM;                         // wrs.sto short timeout reached: complete
  logic                WaitedNextM;                         // WaitedM for the next cycle
  logic                ebreakM, ecallM;                     // ebreak / ecall instructions
  logic                sinvalvmaM;                          // sinval.vma
  logic                presfencevmaM;                       // sfence.vma before checking privilege mode
  logic                sfencewinvalM, sfenceinvalirM;       // sfence.w.inval, sfence.inval.ir
  logic                vmaM;                                // sfence.vma or sinval.vma
  logic                fenceinvalM;                         // sfence.w.inval or sfence.inval.ir
  logic                vmafenceM;                           // sfence.vma, sinval.vma, sfence.w.inval or sfence.inval.ir, permitted in this mode

  ///////////////////////////////////////////
  // Decode privileged instructions
  ///////////////////////////////////////////

  assign rs1zeroM =    InstrM[19:15] == 5'b0;
  assign rdzeroM  =    InstrM[11:7]  == 5'b0;

  // svinval instructions
  assign sinvalvmaM     = (InstrM[31:25] ==  7'b0001011)                 & rdzeroM;
  assign sfencewinvalM  = (InstrM[31:20] == 12'b000110000000) & rs1zeroM & rdzeroM;
  assign sfenceinvalirM = (InstrM[31:20] == 12'b000110000001) & rs1zeroM & rdzeroM;
  assign presfencevmaM  = (InstrM[31:25] ==  7'b0001001)                 & rdzeroM;
  assign vmaM           =  presfencevmaM | (sinvalvmaM & P.SVINVAL_SUPPORTED);      // sfence.vma or sinval.vma
  assign fenceinvalM    = (sfencewinvalM | sfenceinvalirM) & P.SVINVAL_SUPPORTED;   // sfence.w.inval or sfence.inval.ir

  assign sretM =      PrivilegedM & (InstrM[31:20] == 12'b000100000010) & rs1zeroM & P.S_SUPPORTED &
                      (PrivilegeModeW == P.M_MODE | PrivilegeModeW == P.S_MODE & ~STATUS_TSR);
  assign mretM =      PrivilegedM & (InstrM[31:20] == 12'b001100000010) & rs1zeroM & (PrivilegeModeW == P.M_MODE);
  assign RetM =       sretM | mretM;
  assign ecallM =     PrivilegedM & (InstrM[31:20] == 12'b000000000000) & rs1zeroM;
  assign ebreakM =    PrivilegedM & (InstrM[31:20] == 12'b000000000001) & rs1zeroM;
  assign wfiM =       PrivilegedM & (InstrM[31:20] == 12'b000100000101) & rs1zeroM;
  assign wrsntoM =    P.ZAWRS_SUPPORTED & PrivilegedM & (InstrM[31:20] == 12'b000000001101) & rs1zeroM;
  assign wrsstoM =    P.ZAWRS_SUPPORTED & PrivilegedM & (InstrM[31:20] == 12'b000000011101) & rs1zeroM;

  assign vmafenceM = PrivilegedM & P.VIRTMEM_SUPPORTED &
                     ((PrivilegeModeW == P.M_MODE & (vmaM | fenceinvalM)) |
                      (PrivilegeModeW == P.S_MODE & (vmaM & ~STATUS_TVM | fenceinvalM))); // sfence.w.inval & sfence.inval.ir not affected by TVM
  // sinval.vma invalidates the TLB like sfence.vma.  With exact invalidation, each sinval.vma has already
  // invalidated exactly the entries it names, so sfence.w.inval and sfence.inval.ir leave the TLB alone:
  // stores and page-table walks are in order, and sfence.inval.ir flushes the younger instructions (controller).
  // Otherwise they flush the whole TLB.
  assign sfencevmaM = vmafenceM & ~(fenceinvalM & P.TLB_EXACT_FENCE_INVAL);
  // rs2 (InstrM[24:20]) = x0 means flush all ASIDs including global mappings; rs2 != x0 flushes only the
  // non-global (G=0) entries of the ASID in rs2.  rs1 (InstrM[19:15]) != x0 flushes only entries that translate
  // the address in rs1.  sfence.w.inval and sfence.inval.ir (encoded with rs1 = x0) flush everything.
  assign sfencevmaAllM = sfencevmaM & (~|InstrM[24:20] | fenceinvalM);
  assign sfencevmaAdrM = sfencevmaM & |InstrM[19:15];

  ///////////////////////////////////////////
  // Wait: wfi (Privileged Spec 3.3.3, mstatus.TW 3.1.6.6) and Zawrs wrs.nto / wrs.sto
  // The waiting wfi or wrs stays in M while WaitM stalls the whole pipeline, so the instruction
  // in W keeps forwarding.  The wait ends when a locally enabled interrupt is pending (any
  // privilege level, regardless of global enables), when a wrs has no reservation (with one hart
  // only an interrupt or a timeout can end a wrs wait once it holds one), when wrs.sto reaches its
  // short timeout (WRSSTO_TIMEOUT_BIT; it then completes), or when the mstatus.TW time limit raises
  // an illegal instruction (WFI_TIMEOUT_BIT for wfi, WRSNTO_TIMEOUT_BIT for wrs.nto).  wrs.nto,
  // unlike wfi, does not trap in U mode when TW = 0.
  ///////////////////////////////////////////

  assign WaitM = (wfiM | (wrsntoM | wrsstoM) & ReservationValidW) & ~IntPendingM & ~TWTimeoutM & ~STOTimeoutM;

  // Counter of waiting cycles, held while the wfi or wrs stays in M and cleared when M advances,
  // so it never outlives its instruction.  It saturates at WAIT_TIMEOUT_BIT, the largest limit in use.
  if (P.U_SUPPORTED | P.ZAWRS_SUPPORTED) begin : waitcnt
    logic [P.WAIT_TIMEOUT_BIT:0] WaitCount, WaitCountNext;
    logic                        NTOLimitM, WFILimitM;      // a wrs.nto or wfi has a time limit, and its trap may be taken
    assign WaitCountNext = StallM ? WaitCount + {{P.WAIT_TIMEOUT_BIT{1'b0}}, WaitM & ~WaitCount[P.WAIT_TIMEOUT_BIT]} : '0;
    flopr #(P.WAIT_TIMEOUT_BIT+1) waitcountreg(clk, reset, WaitCountNext, WaitCount);
    // The trap waits for the end of a page table walk for the fetch behind the wfi or wrs, which it would cut off.
    // The count goes on during that walk, so the limit is reached at any count of at least 2^TIMEOUT_BIT.
    assign NTOLimitM   = STATUS_TW & PrivilegeModeW != P.M_MODE & ~CommittedM;
    assign WFILimitM   = NTOLimitM | (P.S_SUPPORTED & PrivilegeModeW == P.U_MODE & ~CommittedM);
    assign TWTimeoutM  = wfiM    & WFILimitM & (|(WaitCount >> P.WFI_TIMEOUT_BIT)) | // exclusion-tag: pmd-tw-timeout
                         wrsntoM & NTOLimitM & (|(WaitCount >> P.WRSNTO_TIMEOUT_BIT));
    assign STOTimeoutM = wrsstoM & WaitCount[P.WRSSTO_TIMEOUT_BIT];
  end else assign {TWTimeoutM, STOTimeoutM} = '0;

  // Set once the wfi or wrs in M has waited, and held until M advances.  An interrupt that ends the wait is then
  // taken on the next instruction (mepc = pc + 4), while one already enabled and pending is taken on the wfi
  // or wrs itself.  This is not WaitM delayed a cycle: the cycle the wait ends, M can still be stalled for
  // another reason (IFU or external stall), and the instruction must keep WaitedM until it moves to W.
  assign WaitedNextM = StallM & (WaitM | WaitedM);
  flopr #(1) waitedreg(clk, reset, WaitedNextM, WaitedM);

  ///////////////////////////////////////////
  // Extract exceptions by name and handle them
  ///////////////////////////////////////////

  assign BreakpointFaultM = ebreakM; // could have other causes from a debugger
  assign EcallFaultM = ecallM;

  ///////////////////////////////////////////
  // Fault on illegal instructions
  ///////////////////////////////////////////

  assign IllegalPrivilegedInstrM = PrivilegedM & ~(sretM | mretM | ecallM | ebreakM | wfiM | wrsntoM | wrsstoM | vmafenceM);
  assign IllegalInstrFaultM = IllegalIEUFPUInstrM | IllegalPrivilegedInstrM | IllegalCSRAccessM | TWTimeoutM;
endmodule
