///////////////////////////////////////////
// wallyTracer.sv
//
// A component of the Wally configurable RISC-V project.
// Implements a RISC-V Verification Interface (RVVI)
// to support functional coverage and lockstep simulation.
//
// Copyright (C) 2021 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

`define STD_LOG 0
`define PRINT_PC_INSTR 0
`define PRINT_MOST 0
`define PRINT_ALL 0
`define PRINT_CSRS 0

// RVVI's csr_wb says the instruction in Writeback wrote a CSR, even when the value did not change.  A
// CSR is written as its instruction leaves the Memory stage, so carry the CSR's Memory-stage write
// enable to Writeback with the instruction.
`define CONNECT_CSR_WE(name, addr, val, we) \
  logic Write``name``W; \
  flopenr #(1) Write``name``WReg (clk, reset, ~StallW, we, Write``name``W); \
  assign rvvi.csr[0][0][addr]    = val; \
  assign rvvi.csr_wb[0][0][addr] = valid & Write``name``W;

// Most CSRs follow a regular naming scheme: the register is <unit>.<name>_REGW, written when
// <unit>.Write<name>M is asserted
`define CONNECT_CSR(name, addr, unit) \
  `CONNECT_CSR_WE(name, addr, testbench.dut.core.priv.priv.csr.unit.name``_REGW, testbench.dut.core.priv.priv.csr.unit.Write``name``M)

// CSRs no instruction can write
`define CONNECT_CSR_RO(name, addr, val) \
  assign rvvi.csr[0][0][addr]    = val; \
  assign rvvi.csr_wb[0][0][addr] = 1'b0;

module wallyTracer import cvw::*; #(parameter cvw_t P) (rvviTrace rvvi);
  /* verilator lint_off WIDTHEXPAND */ // CSRs narrower than 64 bits zero-extend into the RVVI CSR array

  localparam NUM_REGS = P.E_SUPPORTED ? 16 : 32;
  localparam NUM_CSRS = 4096;

  // wally specific signals
  logic                  reset;
  logic                  clk;
  logic                  Slot0InstrValidD, InstrValidE;
  logic                  StallF, StallD;
  logic [1:0]            STATUS_SXL, STATUS_UXL;
  logic [P.XLEN-1:0]     PCNextF, PCF, PCD, PCE, PCM, PCW;
  logic [31:0]           InstrRawD, InstrRawE, InstrRawM, InstrRawW;
  logic                  InstrValidM, InstrValidW;
  // Superscalar slot 1: its own instruction, PC, and the bit saying it really issued
  logic [31:0]           Slot1InstrRawD, Instr1RawE, Instr1RawM, Instr1RawW;
  logic [P.XLEN-1:0]     Instr1PCD, Instr1PCE, Instr1PCM, Instr1PCW;
  logic                  Slot1IssueD, Slot1IssueE, Slot1IssueM, Slot1IssueW;
  logic                  valid1;
  logic                  StallE, StallM, StallW;
  logic                  GatedStallW;
  logic                  FlushD, FlushE, FlushM, FlushW;
  logic                  TrapM, TrapW;
  logic                  HaltM, HaltW;
  logic [1:0]            PrivilegeModeW;
  logic [P.XLEN-1:0]     rf[NUM_REGS];
  logic [NUM_REGS-1:0]   rf_wb;
  logic [4:0]            rf_a3;
  logic                  rf_we3;
  logic [4:0]            rf_a6;                  // superscalar slot 1's write port
  logic                  rf_we6;
  logic [NUM_REGS-1:0]   rf1_wb;
  logic [P.FLEN-1:0]     frf[32];
  logic [31:0]           frf_wb;
  logic [4:0]            frf_a4;
  logic                  frf_we4;
  logic                  CSRWriteM, CSRWriteW;
  logic [11:0]           CSRAdrM, CSRAdrW;
  logic                  InterruptM, InterruptW;
  logic                  valid;
  logic [P.XLEN-1:0]     order;

  assign clk = testbench.dut.clk;
  //  assign InstrValidF = testbench.dut.core.ieu.InstrValidF;  // not needed yet
  assign Slot0InstrValidD    = testbench.dut.core.Slot0InstrValidD;
  assign InstrValidE    = testbench.dut.core.InstrValidE;
  assign InstrValidM    = testbench.dut.core.InstrValidM;
  assign InstrRawD      = testbench.dut.core.ifu.InstrRawD;
  assign PCNextF        = testbench.dut.core.ifu.PCNextF;
  assign PCF            = testbench.dut.core.ifu.PCF;
  assign PCD            = testbench.dut.core.ifu.PCD;
  assign PCE            = testbench.dut.core.ifu.PCE;
  assign PCM            = testbench.dut.core.ifu.PCM;
  assign reset          = testbench.reset;
  assign StallF         = testbench.dut.core.StallF;
  assign StallD         = testbench.dut.core.StallD;
  assign StallE         = testbench.dut.core.StallE;
  assign StallM         = testbench.dut.core.StallM;
  assign StallW         = testbench.dut.core.StallW;
  assign GatedStallW    = testbench.dut.core.lsu.GatedStallW;
  assign FlushD         = testbench.dut.core.FlushD;
  assign FlushE         = testbench.dut.core.FlushE;
  assign FlushM         = testbench.dut.core.FlushM;
  assign FlushW         = testbench.dut.core.FlushW;
  assign TrapM          = testbench.dut.core.TrapM;
  assign HaltM          = testbench.EndTest;
  if (P.ZICSR_SUPPORTED) begin
    assign PrivilegeModeW = testbench.dut.core.priv.priv.privmode.PrivilegeModeW;
    assign STATUS_SXL     = testbench.dut.core.priv.priv.csr.csrsr.STATUS_SXL;
    assign STATUS_UXL     = testbench.dut.core.priv.priv.csr.csrsr.STATUS_UXL;
    assign InterruptM     = testbench.dut.core.priv.priv.InterruptM;
  end else begin
    assign PrivilegeModeW = 2'b11;
    assign STATUS_SXL     = 0;
    assign STATUS_UXL     = 0;
    assign InterruptM     = 0;
  end


  // CSR connections
  if (P.ZICSR_SUPPORTED) begin
    // The CSRs below that do not follow the regular naming scheme have their write enables spelled out.
    // mstatus has several: a CSR write to mstatus or sstatus, a trap, an mret or sret, and floating-point
    // state setting FS to Dirty.  sstatus is a view of mstatus, written by all of these except a trap to
    // M-mode and an mret, which change only M-mode fields.
    logic CSRMWriteM, CSRSWriteM;                  // the instruction in Memory writes CSRAdrM as an M / S-mode CSR
    logic SSTATUSWriteM, MSTATUSWriteM;
    assign CSRMWriteM    = testbench.dut.core.priv.priv.csr.CSRMWriteM;
    assign CSRSWriteM    = testbench.dut.core.priv.priv.csr.CSRSWriteM;
    assign SSTATUSWriteM = testbench.dut.core.priv.priv.csr.WriteMSTATUSM | testbench.dut.core.priv.priv.csr.WriteSSTATUSM |
                           testbench.dut.core.priv.priv.csr.STrapM | testbench.dut.core.priv.priv.csr.sretM |
                           testbench.dut.core.priv.priv.csr.FRegWriteM | testbench.dut.core.priv.priv.csr.WriteFRMM |
                           testbench.dut.core.priv.priv.csr.SetOrWriteFFLAGSM;
    assign MSTATUSWriteM = SSTATUSWriteM | testbench.dut.core.priv.priv.csr.MTrapM | testbench.dut.core.priv.priv.csr.mretM;

    // M-mode trap CSRs
    `CONNECT_CSR_WE(MSTATUS, 12'h300, testbench.dut.core.priv.priv.csr.csrm.MSTATUS_REGW, MSTATUSWriteM);
    `CONNECT_CSR(MEDELEG, 12'h302, csrm);
    `CONNECT_CSR(MIDELEG, 12'h303, csrm);
    // sie and sip are mie and mip seen through mideleg, so a write to sie also writes mie
    `CONNECT_CSR_WE(MIE, 12'h304, testbench.dut.core.priv.priv.csr.csrm.MIE_REGW,
                    testbench.dut.core.priv.priv.csr.csri.WriteMIEM | testbench.dut.core.priv.priv.csr.csri.WriteSIEM);
    `CONNECT_CSR(MTVEC, 12'h305, csrm);
    `CONNECT_CSR(MSCRATCH, 12'h340, csrm);
    `CONNECT_CSR(MEPC, 12'h341, csrm);
    `CONNECT_CSR(MCAUSE, 12'h342, csrm);
    `CONNECT_CSR(MTVAL, 12'h343, csrm);

    // mip and sip also follow the interrupt inputs, which have no write enable, so they are reported
    // written when an instruction writes them or when their value changes.
    logic [P.XLEN-1:0] MIP, SIP, MIPReportedW, SIPReportedW;
    logic              WriteMIPW, WriteSIPW;
    assign MIP = testbench.dut.core.priv.priv.csr.csrm.MIP_REGW;
    assign SIP = MIP & 12'h222 & testbench.dut.core.priv.priv.csr.csrm.MIDELEG_REGW;
    flopenr #(1)      WriteMIPWReg (clk, reset, ~StallW, testbench.dut.core.priv.priv.csr.csri.WriteMIPM |
                                    testbench.dut.core.priv.priv.csr.csri.WriteSIPM, WriteMIPW);
    flopenr #(1)      WriteSIPWReg (clk, reset, ~StallW, testbench.dut.core.priv.priv.csr.csri.WriteMIPM |
                                    testbench.dut.core.priv.priv.csr.csri.WriteSIPM | testbench.dut.core.priv.priv.csr.csrm.WriteMIDELEGM, WriteSIPW);
    flopenr #(P.XLEN) MIPReportedReg (clk, reset, valid, MIP, MIPReportedW);
    flopenr #(P.XLEN) SIPReportedReg (clk, reset, valid, SIP, SIPReportedW);
    assign rvvi.csr[0][0][12'h344]    = MIP;
    assign rvvi.csr_wb[0][0][12'h344] = valid & (WriteMIPW | (MIP != MIPReportedW));

    // S-mode trap CSRs
    if (P.S_SUPPORTED) begin
      `CONNECT_CSR_WE(SSTATUS, 12'h100, testbench.dut.core.priv.priv.csr.csrs.csrs.SSTATUS_REGW, SSTATUSWriteM);
      `CONNECT_CSR_WE(SIE, 12'h104, testbench.dut.core.priv.priv.csr.csrm.MIE_REGW & 12'h222 & testbench.dut.core.priv.priv.csr.csrm.MIDELEG_REGW,
                      testbench.dut.core.priv.priv.csr.csri.WriteMIEM | testbench.dut.core.priv.priv.csr.csri.WriteSIEM |
                      testbench.dut.core.priv.priv.csr.csrm.WriteMIDELEGM);
      `CONNECT_CSR(STVEC, 12'h105, csrs.csrs);
      `CONNECT_CSR(SSCRATCH, 12'h140, csrs.csrs);
      `CONNECT_CSR(SEPC, 12'h141, csrs.csrs);
      `CONNECT_CSR(SCAUSE, 12'h142, csrs.csrs);
      `CONNECT_CSR(STVAL, 12'h143, csrs.csrs);
      assign rvvi.csr[0][0][12'h144]    = SIP;
      assign rvvi.csr_wb[0][0][12'h144] = valid & (WriteSIPW | (SIP != SIPReportedW));
    end

    // Virtual Memory CSRs
    // WriteSATPM leaves out a write of an unsupported MODE, which has no effect but is still a write
    if (P.VIRTMEM_SUPPORTED) begin
      `CONNECT_CSR_WE(SATP, 12'h180, testbench.dut.core.priv.priv.csr.csrs.csrs.SATP_REGW, CSRSWriteM & (CSRAdrM == 12'h180));
    end

    // Floating-Point CSRs
    // An instruction that accrues exception flags also writes fflags.  fcsr is frm and fflags together.
    if (P.F_SUPPORTED) begin
      `CONNECT_CSR_WE(FFLAGS, 12'h001, testbench.dut.core.priv.priv.csr.csru.csru.FFLAGS_REGW, testbench.dut.core.priv.priv.csr.SetOrWriteFFLAGSM);
      `CONNECT_CSR(FRM, 12'h002, csru.csru);
      `CONNECT_CSR_WE(FCSR, 12'h003, {testbench.dut.core.priv.priv.csr.csru.csru.FRM_REGW, testbench.dut.core.priv.priv.csr.csru.csru.FFLAGS_REGW},
                      testbench.dut.core.priv.priv.csr.WriteFRMM | testbench.dut.core.priv.priv.csr.SetOrWriteFFLAGSM);
    end

    // Counters / Performance Monitoring CSRs
    if (P.U_SUPPORTED) begin
      `CONNECT_CSR(MCOUNTEREN, 12'h306, csrm);
    end
    if (P.S_SUPPORTED) begin
      `CONNECT_CSR(SCOUNTEREN, 12'h106, csrs.csrs);
    end
    `CONNECT_CSR(MCOUNTINHIBIT, 12'h320, csrm);
    // mhpmevent3-31 not connected (232-33F)
    if (P.ZICNTR_SUPPORTED) begin
      // mcycle and minstret are written when they count as well as by an instruction
      `CONNECT_CSR_WE(MCYCLE, 12'hB00, testbench.dut.core.priv.priv.csr.counters.HPMCOUNTER_REGW[0],
                      testbench.dut.core.priv.priv.csr.counters.WriteHPMCOUNTERM[0] | testbench.dut.core.priv.priv.csr.counters.CounterInc[0]);
      `CONNECT_CSR_WE(MINSTRET, 12'hB02, testbench.dut.core.priv.priv.csr.counters.HPMCOUNTER_REGW[2],
                      testbench.dut.core.priv.priv.csr.counters.WriteHPMCOUNTERM[2] | testbench.dut.core.priv.priv.csr.counters.CounterInc[2]);
      // mhpmcounter3-31 not connected (B03-B1F)
      // cycle, time, instret not connected (C00-C02)
      // hpmcounter3-31 not connected (C03-C1F)
    end

    // Machine Information Registers and Configuration CSRs
    // misa is hardwired, so writing it has no effect and it has no write enable.  menvcfg's write enable
    // is in an unnamed generate block, so decode it here.
    `CONNECT_CSR_WE(MISA, 12'h301, testbench.dut.core.priv.priv.csr.csrm.MISA_REGW, CSRMWriteM & (CSRAdrM == 12'h301));
    `CONNECT_CSR_WE(MENVCFG, 12'h30A, testbench.dut.core.priv.priv.csr.csrm.MENVCFG_REGW[P.XLEN-1:0], CSRMWriteM & (CSRAdrM == 12'h30A));
    `CONNECT_CSR_RO(MSECCFG, 12'h747, 0); // mseccfg
    `CONNECT_CSR_RO(MVENDORID, 12'hF11, 0); //mvendorid
    `CONNECT_CSR_RO(MARCHID, 12'hF12, 0); // marchid
    `CONNECT_CSR_RO(MIMPID, 12'hF13, {{P.XLEN-12{1'b0}}, 12'h100}); // mimpid
    `CONNECT_CSR_RO(MHARTID, 12'hF14, testbench.dut.core.priv.priv.csr.csrm.MHARTID_REGW);
    `CONNECT_CSR_RO(MCONFIGPTR, 12'hF15, 0); //mconfigptr

    // Supervisor Information Registers and Configuration CSRs
    if (P.S_SUPPORTED) begin
      `CONNECT_CSR(SENVCFG, 12'h10A, csrs.csrs);
    end

    // Sstc CSRs
    if (P.SSTC_SUPPORTED) begin
      `CONNECT_CSR_WE(STIMECMP, 12'h14D, testbench.dut.core.priv.priv.csr.csrs.csrs.STIMECMP_REGW[P.XLEN-1:0], testbench.dut.core.priv.priv.csr.csrs.csrs.WriteSTIMECMPM);
      if (P.XLEN == 32) begin
        `CONNECT_CSR_WE(STIMECMPH, 12'h15D, testbench.dut.core.priv.priv.csr.csrs.csrs.STIMECMP_REGW[63:32], testbench.dut.core.priv.priv.csr.csrs.csrs.WriteSTIMECMPHM);
      end
    end

    // Zkr CSRs
    // seed not connected (015)

    // extra M mode CSRs for RV32
    if (P.XLEN == 32) begin
      `CONNECT_CSR_WE(MSTATUSH, 12'h310, testbench.dut.core.priv.priv.csr.csrsr.MSTATUSH_REGW, testbench.dut.core.priv.priv.csr.WriteMSTATUSHM);
      `CONNECT_CSR_WE(MENVCFGH, 12'h31A, testbench.dut.core.priv.priv.csr.csrm.MENVCFGH_REGW, CSRMWriteM & (CSRAdrM == 12'h31A));
      `CONNECT_CSR_RO(MSECCFGH, 12'h757, 0); // mseccfgh
    end
  end

  // PMP CSRs.  The per-entry write enables leave out a locked entry, which a write leaves unchanged,
  // so decode the address here.
  if (P.PMP_ENTRIES > 0) begin
    localparam inc = P.XLEN == 32 ? 4 : 8;
    // PMPCFG CSRs (space is 0-15 3a0 - 3af)
    for (genvar pmpCfgID = 0; pmpCfgID < P.PMP_ENTRIES; pmpCfgID += inc) begin
      logic [P.XLEN-1:0] pmp;
      localparam int i4 = pmpCfgID / 4;
      if (P.XLEN == 32) begin
        // For RV32, only access 4 entries
        assign pmp = {testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+3],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+2],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+1],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+0]};
      end else begin
        // For RV64, access all 8 entries
        assign pmp = {testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+7],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+6],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+5],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+4],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+3],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+2],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+1],
                      testbench.dut.core.priv.priv.csr.csrm.PMPCFG_ARRAY_REGW[pmpCfgID+0]};
      end
      `CONNECT_CSR_WE(PMPCFG, 12'h3A0 + i4, pmp, testbench.dut.core.priv.priv.csr.CSRMWriteM & (CSRAdrM == 12'h3A0 + i4));
    end

    // PMPADDR CSRs 3B0 to 3EF
    // pmpaddr reads back aligned to the grain its pmpcfg's A field selects, so writing that pmpcfg writes it too
    for (genvar pmpAddrID = 0; pmpAddrID < P.PMP_ENTRIES; pmpAddrID++) begin
      localparam logic [11:0] CfgAdr = P.XLEN == 32 ? 12'h3A0 + pmpAddrID/4 : 12'h3A0 + 2*(pmpAddrID/8);
      `CONNECT_CSR_WE(PMPADDR, 12'h3B0 + pmpAddrID, testbench.dut.core.priv.priv.csr.csrm.PMPADDR_ARRAY_REGW[pmpAddrID],
                      testbench.dut.core.priv.priv.csr.CSRMWriteM & (CSRAdrM == 12'h3B0 + pmpAddrID | CSRAdrM == CfgAdr));
    end
  end

  // Integer register file.  The IEU's name depends on the build, and only the superscalar register
  // file has a second write port (a6/we6/wd6), so the taps are generated per build.
  logic [P.XLEN-1:0] rf_wd3;
  logic              rf_samerd;
  logic [P.XLEN-1:0] FusedResultW;   // the sum a fused add would have written, from the IEU's IFResultW
  assign rf[0] = 0;
  if (P.SUPERSCALAR_SUPPORTED) begin : rfsuper
    for(genvar index = 1; index < NUM_REGS; index += 1)
      assign rf[index] = testbench.dut.core.ieusuper.ieu.dp.regf.rf[index];
    assign rf_a3  = testbench.dut.core.ieusuper.ieu.dp.regf.a3;
    assign rf_we3 = testbench.dut.core.ieusuper.ieu.dp.regf.we3;
    // The second write port belongs to slot 1, so its write is reported against slot 1's record and
    // must not be attributed to slot 0.
    assign rf_a6  = testbench.dut.core.ieusuper.ieu.dp.regf.a6;
    assign rf_we6 = testbench.dut.core.ieusuper.ieu.dp.regf.we6;
    assign rf_wd3 = testbench.dut.core.ieusuper.ieu.dp.regf.wd3;
    assign FusedResultW = testbench.dut.core.ieusuper.ieu.dp.IFResultW;
  end else begin : rfscalar
    for(genvar index = 1; index < NUM_REGS; index += 1)
      assign rf[index] = testbench.dut.core.scalarieu.ieu.dp.regf.rf[index];
    assign rf_a3  = testbench.dut.core.scalarieu.ieu.dp.regf.a3;
    assign rf_we3 = testbench.dut.core.scalarieu.ieu.dp.regf.we3;
    assign rf_a6  = '0;     // single-issue: no second write port
    assign rf_we6 = 1'b0;
    assign rf_wd3 = testbench.dut.core.scalarieu.ieu.dp.regf.wd3;
    assign FusedResultW = '0;   // fusion does not exist in single issue
  end
  // When both slots write the same register, the register file ends the cycle holding slot 1's value,
  // so slot 0's record must report what slot 0 wrote, taken from its own write port.
  assign rf_samerd = rf_we3 & rf_we6 & (rf_a3 == rf_a6);
  // A fused indexed load (ieu.sv) retires two instructions but writes rd once, on slot 0's port, with the
  // load data.  The add's record reports the sum it would have written, which is still in IFResultW, and
  // the load's record reports the write.  Slot1IssueW is low when the pair was replayed unfused: then slot 0
  // really did write the sum, and the load has not retired.
  logic FuseW, FusedW;
  flopenrc #(1) FuseWReg(clk, reset, FlushW, ~StallW, testbench.dut.core.FuseM, FuseW);
  assign FusedW = FuseW & Slot1IssueW;

  always_comb begin
    rf_wb = 0;
    if(rf_we3)
      rf_wb[rf_a3] = 1'b1;
  end

  always_comb begin
    rf1_wb <= 0;
    if(rf_we6)
      rf1_wb[rf_a6] <= 1'b1;
  end

  // Floating-point register file
  if (P.F_SUPPORTED) begin
    assign frf_a4  = testbench.dut.core.fpu.fpu.fregfile.a4;
    assign frf_we4 = testbench.dut.core.fpu.fpu.fregfile.we4;
    for(genvar index = 0; index < 32; index += 1)
      assign frf[index] = testbench.dut.core.fpu.fpu.fregfile.rf[index];
  end else begin
    assign frf_a4  = '0;
    assign frf_we4 = 0;
    for(genvar index = 0; index < 32; index += 1)
      assign frf[index] = '0;
  end

  always_comb begin
    frf_wb = 0;
    if(frf_we4)
      frf_wb[frf_a4] = 1'b1;
  end

  // CSR writes
  if (P.ZICSR_SUPPORTED) begin : csrwrites
    assign CSRAdrM   = testbench.dut.core.priv.priv.csr.CSRAdrM;
    assign CSRWriteM = testbench.dut.core.priv.priv.csr.CSRWriteM;
  end else begin : nocsrwrites
    assign CSRAdrM   = '0;
    assign CSRWriteM = 1'b0;
  end

  // Superscalar slot 1.  Slot1InstrRawD is the undecompressed slot 1 instruction and Instr1PCD its
  // address; both are already registered into Decode by the IFU.  Slot1IssueW comes from the core rather
  // than being re-derived here, so the record is emitted exactly when the hardware committed slot 1.
  assign Slot1InstrRawD = testbench.dut.core.ifu.Instr1RawD;
  assign Instr1PCD  = testbench.dut.core.ifu.Instr1PCD;
  assign Slot1IssueW    = testbench.dut.core.ifu.Issue1W;

  // pipeline to writeback stage
  flopenrc #(32)    InstrRawEReg (clk, reset, FlushE, ~StallE, InstrRawD, InstrRawE);
  flopenrc #(32)    InstrRawMReg (clk, reset, FlushM, ~StallM, InstrRawE, InstrRawM);
  flopenrc #(32)    InstrRawWReg (clk, reset, FlushW & ~TrapM, ~StallW, InstrRawM, InstrRawW);
  flopenrc #(P.XLEN)PCWReg       (clk, reset, FlushW & ~TrapM, ~StallW, PCM, PCW);
  flopenrc #(1)     InstrValidMReg (clk, reset, FlushW & ~TrapM, ~StallW, InstrValidM, InstrValidW);
  // Slot 1's instruction and PC follow slot 0's path so the two records line up in the same cycle
  flopenrc #(32)    Instr1RawEReg(clk, reset, FlushE, ~StallE, Slot1InstrRawD, Instr1RawE);
  flopenrc #(32)    Instr1RawMReg(clk, reset, FlushM, ~StallM, Instr1RawE, Instr1RawM);
  flopenrc #(32)    Instr1RawWReg(clk, reset, FlushW & ~TrapM, ~StallW, Instr1RawM, Instr1RawW);
  flopenrc #(P.XLEN) Instr1PCEReg(clk, reset, FlushE, ~StallE, Instr1PCD, Instr1PCE);
  flopenrc #(P.XLEN) Instr1PCMReg(clk, reset, FlushM, ~StallM, Instr1PCE, Instr1PCM);
  flopenrc #(P.XLEN) Instr1PCWReg(clk, reset, FlushW & ~TrapM, ~StallW, Instr1PCM, Instr1PCW);
  flopenrc #(1)     TrapWReg (clk, reset, 1'b0, ~StallW, TrapM, TrapW);
  flopenrc #(1)     InterruptWReg (clk, reset, 1'b0, ~StallW, InterruptM, InterruptW);
  flopenrc #(1)     HaltWReg (clk, reset, 1'b0, ~StallW, HaltM, HaltW);

  flopenrc #(12)    CSRAdrWReg (clk, reset, FlushW, ~StallW, CSRAdrM, CSRAdrW);
  flopenrc #(1)     CSRWriteWReg (clk, reset, FlushW, ~StallW, CSRWriteM, CSRWriteW);

`ifdef FCOV
  // For VM Verification.  Only functional coverage samples these signals, and only a core with virtual
  // memory has the walker and TLBs they come from, so build them only then.
  logic [P.XLEN-1:0]       IVAdrW, DVAdrW;                       // virtual address of the fetch / data access
  logic [P.PA_BITS-1:0]    IPAW, DPAW;                           // physical address of the fetch / data access
  logic [P.XLEN-1:0]       IPTEW, DPTEW;                         // page table entry the fetch / data access used
  logic [1:0]              IPageTypeW, DPageTypeW;               // page type the fetch / data access used
  logic                    ReadAccessW, WriteAccessW, ExecuteAccessW;

  if (P.VIRTMEM_SUPPORTED) begin : vm
    logic                    SelHPTW, HPTWUpdateDA, DA_updated, capture_PTE;
    logic                    HPTWWalkDone;                       // last cycle of a walk
    logic                    DTLBWalk;                           // the walk under way serves the DTLB, else the ITLB
    logic                    InstrFaultM;                        // the fetch of the instruction in Memory faulted
    logic [P.XLEN-1:0]       IVAdrM, DVAdrM;
    logic [P.PA_BITS-1:0]    IPAF, IPAD, IPAE, IPAM, DPAM;
    logic [P.XLEN-1:0]       IPTEF, IPTED, IPTEE, IPTEM, DPTEM;
    logic [1:0]              IPageTypeF, IPageTypeD, IPageTypeE, IPageTypeM, DPageTypeM;
    logic                    ReadAccessM, WriteAccessM;
    logic [P.XLEN-1:0]       IPTEHPTWF, DPTEHPTWM;               // PTE of the last walk for each TLB
    logic [1:0]              IPageTypeHPTWF, DPageTypeHPTWM;     // page type of the last walk for each TLB
    logic                    ITLBHitF, DTLBHitM;                 // access hit its TLB while translating
    logic [P.XLEN-1:0]       ITLBPTEF, DTLBPTEM;                 // page table entry the TLB hit on
    logic [2:0]              IHitPageTypeF, DHitPageTypeM;       // page type of the entry the TLB hit on
    logic                    IWalkedF, DWalkedM;                 // this access ran its own page table walk
    logic [P.XLEN-1:0]       IPTEAccessF, DPTEAccessM;           // page table entry this access used
    logic [1:0]              IPageTypeAccessF, DPageTypeAccessM; // page type this access used
    logic                    SpillSaveF;                         // first half of a spilled fetch is done
    logic [P.PA_BITS-1:0]    IPARptF;                            // fetch physical address reported
    logic [P.XLEN-1:0]       IPTERptF;                           // fetch page table entry reported
    logic [1:0]              IPageTypeRptF;                      // fetch page type reported

    assign SelHPTW        = testbench.dut.core.lsu.hptw.hptw.SelHPTW;
    assign HPTWUpdateDA   = testbench.dut.core.lsu.hptw.hptw.HPTWUpdateDA;
    assign HPTWWalkDone   = testbench.dut.core.lsu.hptw.hptw.WalkDone;
    // Take the data access's own address and type from ahead of the walker's multiplexers.  While the
    // walker owns the LSU (a DTLB walk chains straight into a pending ITLB walk, and the fault the DTLB
    // walk found traps the access during the ITLB walk), the DMMU sees the walker's reads.  In that
    // case report the virtual address as the physical one, as a walk that ends in FAULT does.
    assign DVAdrM         = testbench.dut.core.lsu.IEUAdrExtM[P.XLEN-1:0];
    assign IPAF           = testbench.dut.core.ifu.immu.immu.PhysicalAddress;
    assign DPAM           = SelHPTW ? testbench.dut.core.lsu.IEUAdrExtM[P.PA_BITS-1:0] : testbench.dut.core.lsu.dmmu.dmmu.PhysicalAddress;
    assign ReadAccessM    = testbench.dut.core.lsu.MemRWM[1];
    assign WriteAccessM   = testbench.dut.core.lsu.MemRWM[0];
    assign IPTEF          = testbench.dut.core.ifu.immu.immu.PTE;
    assign DPTEM          = testbench.dut.core.lsu.dmmu.dmmu.PTE;
    assign IPageTypeF     = testbench.dut.core.ifu.immu.immu.PageTypeWriteVal[1:0]; // RVVI page types are 2 bits
    assign DPageTypeM     = testbench.dut.core.lsu.dmmu.dmmu.PageTypeWriteVal[1:0];
    assign DTLBWalk       = testbench.dut.core.lsu.hptw.hptw.DTLBWalk;
    // The entry each TLB hit on, for an access that did not have to walk.  TLBHit alone is not
    // qualified by translation being on, so pair it with Translate the way tlbcontrol does.
    assign ITLBHitF       = testbench.dut.core.ifu.immu.immu.tlb.tlb.TLBHit & testbench.dut.core.ifu.immu.immu.tlb.tlb.Translate;
    assign DTLBHitM       = testbench.dut.core.lsu.dmmu.dmmu.tlb.tlb.TLBHit & testbench.dut.core.lsu.dmmu.dmmu.tlb.tlb.Translate;
    assign ITLBPTEF       = testbench.dut.core.ifu.immu.immu.tlb.tlb.tlbram.PageTableEntry;
    assign DTLBPTEM       = testbench.dut.core.lsu.dmmu.dmmu.tlb.tlb.tlbram.PageTableEntry;
    assign IHitPageTypeF  = testbench.dut.core.ifu.immu.immu.tlb.tlb.HitPageType;
    assign DHitPageTypeM  = testbench.dut.core.lsu.dmmu.dmmu.tlb.tlb.HitPageType;

    // 'DA_updated' is a sticky bit that latches when HPTWUpdateDA asserts, so a walk reports the PTE as it
    // was read rather than with the A and D bits the walker then sets.  It clears at the end of each walk,
    // because a DTLB walk can chain straight into a pending ITLB walk without the walker going idle.
    flopenrc #(1)         UpdDAReg (clk, reset, ~SelHPTW | HPTWWalkDone, 1'b1, (HPTWUpdateDA | DA_updated), DA_updated);
    // Capture the PTE and page type the walker reaches, separately for each TLB, since one DTLB walk
    // can be followed by an ITLB walk before the access it served leaves the Memory stage.
    assign capture_PTE = SelHPTW & ~DA_updated;
    flopenr #(P.XLEN)     IPTEFReg (clk, reset, capture_PTE & ~DTLBWalk, IPTEF, IPTEHPTWF);           //PTE for IMMU
    flopenr #(P.XLEN)     DPTEMReg (clk, reset, capture_PTE & DTLBWalk, DPTEM, DPTEHPTWM);            //PTE for DMMU
    flopenr #(2)          IPageTypeFReg (clk, reset, capture_PTE & ~DTLBWalk, IPageTypeF, IPageTypeHPTWF); //PageType for IMMU
    flopenr #(2)          DPageTypeMReg (clk, reset, capture_PTE & DTLBWalk, DPageTypeM, DPageTypeHPTWM);  //PageType for DMMU

    // A walk serves the access that missed its TLB, and the walker's port carries that PTE only
    // while the walk runs.  Remember which stage each walk served, so that access keeps reporting
    // the PTE the walker fetched: with Svadu the walker sets the A and D bits on the way, and the
    // entry it then writes to the TLB no longer matches what the test put in the page table.  The
    // stage holds until the access leaves it, which is the same edge the registers below sample on.
    // The second half of a spilled fetch translates on its own, so it starts afresh.
    always @(posedge clk)
      if (reset)                     DWalkedM <= 1'b0;
      else if (SelHPTW & DTLBWalk)   DWalkedM <= 1'b1;
      else if (~StallW)              DWalkedM <= 1'b0;
    always @(posedge clk)
      if (reset)                     IWalkedF <= 1'b0;
      else if (SelHPTW & ~DTLBWalk)  IWalkedF <= 1'b1;
      else if (~StallD | SpillSaveF) IWalkedF <= 1'b0;

    // Report the page table entry and page type the access actually used: those of its own walk, else
    // those of the TLB entry it hit.  An access that hits the TLB never touches the walker, so it must
    // not carry whatever page was walked last.  An access that used no translation (translation off, a
    // prefetch hint that does not look up the TLB, or a trap raised before translation, such as a
    // misaligned access when misaligned faults take priority) reports zero: no PTE was read.  An RV64
    // TLB entry keeps only the OR of PTE[60:54], in bit 60 (see tlbramline).
    assign IPTEAccessF = IWalkedF ? IPTEHPTWF : ITLBHitF ? ITLBPTEF : '0;
    assign DPTEAccessM = DWalkedM ? DPTEHPTWM : DTLBHitM ? DTLBPTEM : '0;
    // A walk that faults traps the data access in the walk's last cycle, before the register above has
    // captured that cycle's page type, so pass it through: it is the level whose PTE the walk was reading.
    assign IPageTypeAccessF = IWalkedF ? IPageTypeHPTWF : ITLBHitF ? IHitPageTypeF[1:0] : '0;
    assign DPageTypeAccessM = DWalkedM ? ((SelHPTW & DTLBWalk) ? DPageTypeM : DPageTypeHPTWM) : DTLBHitM ? DHitPageTypeM[1:0] : '0;

    // A 32-bit instruction that crosses a fetch boundary is fetched and translated in two halves, and
    // the second half's fetch is the one in flight when the instruction leaves Fetch.  Report the
    // instruction's own address, PC, with its translation, unless the second half faulted; then report
    // the second half, as xtval does.  The IFU takes a spill only when the first half fetches cleanly,
    // so a fault during a spill is always on the second half.  Only compressed instructions spill.
    if (P.ZCA_SUPPORTED) begin : spill
      logic                    SelSpillF;                          // second half of a spilled fetch is being fetched
      logic                    ISecondHalfFaultF;                  // the second half of a spilled fetch faulted, so report it
      logic [P.PA_BITS-1:0]    IPAFirstHalfF;                      // first half's physical address
      logic [P.XLEN-1:0]       IPTEFirstHalfF;                     // first half's page table entry
      logic [1:0]              IPageTypeFirstHalfF;                // first half's page type
      assign SpillSaveF = testbench.dut.core.ifu.Spill.spill.SpillSaveF;
      assign SelSpillF  = testbench.dut.core.ifu.Spill.SelSpillF;
      assign ISecondHalfFaultF = SelSpillF & testbench.dut.core.ifu.IFUFaultF;
      flopenr #(P.PA_BITS)  IPAFirstHalfReg (clk, reset, SpillSaveF, IPAF, IPAFirstHalfF);
      flopenr #(P.XLEN)     IPTEFirstHalfReg (clk, reset, SpillSaveF, IPTEAccessF, IPTEFirstHalfF);
      flopenr #(2)          IPageTypeFirstHalfReg (clk, reset, SpillSaveF, IPageTypeAccessF, IPageTypeFirstHalfF);
      assign {IPARptF, IPTERptF, IPageTypeRptF} = (SelSpillF & ~ISecondHalfFaultF) ?
             {IPAFirstHalfF, IPTEFirstHalfF, IPageTypeFirstHalfF} : {IPAF, IPTEAccessF, IPageTypeAccessF};
    end else begin : nospill
      assign SpillSaveF = 1'b0;
      assign {IPARptF, IPTERptF, IPageTypeRptF} = {IPAF, IPTEAccessF, IPageTypeAccessF};
    end

    // The fetch's virtual address is the PC, or PCSpillM (PC+2 after a spill) when the second half
    // faulted, which is the address xtval reports.  The IFU already pipelines both.
    assign InstrFaultM = testbench.dut.core.priv.priv.InstrPageFaultM | testbench.dut.core.priv.priv.InstrAccessFaultM |
                         testbench.dut.core.priv.priv.HPTWInstrPageFaultM | testbench.dut.core.priv.priv.HPTWInstrAccessFaultM;
    assign IVAdrM = InstrFaultM ? testbench.dut.core.ifu.PCSpillM : PCM;
    flopenr #(P.XLEN)     IVAdrWReg (clk, reset, ~StallW, IVAdrM, IVAdrW); //Virtual Address for IMMU
    flopenr #(P.XLEN)     DVAdrWReg (clk, reset, ~StallW, DVAdrM, DVAdrW); //Virtual Address for DMMU

    flopenr #(P.PA_BITS)  IPADReg (clk, reset, ~StallD, IPARptF, IPAD); //Physical Address for IMMU
    flopenr #(P.PA_BITS)  IPAEReg (clk, reset, ~StallE, IPAD, IPAE); //Physical Address for IMMU
    flopenr #(P.PA_BITS)  IPAMReg (clk, reset, ~StallM, IPAE, IPAM); //Physical Address for IMMU
    flopenr #(P.PA_BITS)  IPAWReg (clk, reset, ~StallW, IPAM, IPAW); //Physical Address for IMMU
    flopenr #(P.PA_BITS)  DPAWReg (clk, reset, ~StallW, DPAM, DPAW); //Physical Address for DMMU

    flopenr #(P.XLEN)     IPTEDReg (clk, reset, ~StallD, IPTERptF, IPTED);      //PTE for IMMU
    flopenr #(P.XLEN)     IPTEEReg (clk, reset, ~StallE, IPTED, IPTEE);         //PTE for IMMU
    flopenr #(P.XLEN)     IPTEMReg (clk, reset, ~StallM, IPTEE, IPTEM);         //PTE for IMMU
    flopenr #(P.XLEN)     IPTEWReg (clk, reset, ~StallW, IPTEM, IPTEW);         //PTE for IMMU
    flopenr #(P.XLEN)     DPTEWReg (clk, reset, ~StallW, DPTEAccessM, DPTEW);   //PTE for DMMU

    flopenr #(2)     IPageTypeDReg (clk, reset, ~StallD, IPageTypeRptF, IPageTypeD); //PageType (kilo, mega, giga, tera) from IMMU
    flopenr #(2)     IPageTypeEReg (clk, reset, ~StallE, IPageTypeD, IPageTypeE); //PageType (kilo, mega, giga, tera) from IMMU
    flopenr #(2)     IPageTypeMReg (clk, reset, ~StallM, IPageTypeE, IPageTypeM); //PageType (kilo, mega, giga, tera) from IMMU
    flopenr #(2)     IPageTypeWReg (clk, reset, ~StallW, IPageTypeM, IPageTypeW); //PageType (kilo, mega, giga, tera) from IMMU
    flopenr #(2)     DPageTypeWReg (clk, reset, ~StallW, DPageTypeAccessM, DPageTypeW); //PageType (kilo, mega, giga, tera) from DMMU

    flopenr #(1)  ReadAccessWReg    (clk, reset, ~StallW, ReadAccessM, ReadAccessW);   //LoadAccess
    flopenr #(1)  WriteAccessWReg   (clk, reset, ~StallW, WriteAccessM, WriteAccessW); //StoreAccess
    assign ExecuteAccessW = 1'b1; // every instruction is fetched, and the IMMU checks each fetch for execute permission
  end else begin : novm
    assign {IVAdrW, DVAdrW, IPAW, DPAW, IPTEW, DPTEW, IPageTypeW, DPageTypeW} = '0;
    assign {ReadAccessW, WriteAccessW, ExecuteAccessW} = '0;
  end

  assign rvvi.virt_adr_i[0][0]     = IVAdrW;
  assign rvvi.virt_adr_d[0][0]     = DVAdrW;
  assign rvvi.phys_adr_i[0][0]     = IPAW;
  assign rvvi.phys_adr_d[0][0]     = DPAW;
  assign rvvi.read_access[0][0]    = ReadAccessW;
  assign rvvi.write_access[0][0]   = WriteAccessW;
  assign rvvi.execute_access[0][0] = ExecuteAccessW;
  assign rvvi.pte_i[0][0]          = IPTEW;
  assign rvvi.pte_d[0][0]          = DPTEW;
  assign rvvi.ppn_i[0][0]          = IPTEW[P.PPN_BITS+9:10]; // the PPN field of the PTE reported
  assign rvvi.ppn_d[0][0]          = DPTEW[P.PPN_BITS+9:10];
  assign rvvi.page_type_i[0][0]    = IPageTypeW;
  assign rvvi.page_type_d[0][0]    = DPageTypeW;
`endif

  // Initially connecting the writeback stage signals, but may need to use M stage
  // and gate on ~FlushW.


  // count the number of valid instructions to provide ordering to RVVI tracer
  // Two instructions can retire in one cycle, so order advances by one or two.  Slot 0 keeps the
  // lower number: within a bundle slot 1 is the later instruction in program order.
  // Start at 1: ImperasDV's trace2api uses order 0 as "no event yet" when sorting a cycle's
  // retirements, so a dual-issued first bundle numbered 0/1 drops slot 0 and reports a mismatch.
  always @(posedge clk)
    if (reset) order <= 1;
    else if (valid) order <= order + (valid1 ? 64'd2 : 64'd1);

  assign valid  = ((InstrValidW | TrapW) & ~StallW) & ~reset;
  // Slot 1 retires only alongside slot 0, and never on a trap: a trap squashes the whole bundle and
  // that cycle's record belongs to the trapping instruction.
  assign valid1 = valid & Slot1IssueW & ~TrapW;
  assign rvvi.clk = clk;
  assign rvvi.valid[0][0]    = valid;
  assign rvvi.order[0][0]    = order;
  assign rvvi.insn[0][0]     = InstrRawW;
  assign rvvi.pc_rdata[0][0] = PCW;
  assign rvvi.trap[0][0]     = TrapW;
  assign rvvi.halt[0][0]     = HaltW;
  assign rvvi.intr[0][0]     = InterruptW;
  assign rvvi.mode[0][0]     = PrivilegeModeW;
  assign rvvi.mode_virt[0][0] = 1'b0;  // no hypervisor, so never in a virtual mode
  assign rvvi.debug_mode[0][0] = 1'b0; // no debug mode
  assign rvvi.ixl[0][0]      = PrivilegeModeW == 2'b11 ? 2'b10 :
                               PrivilegeModeW == 2'b01 ? STATUS_SXL : STATUS_UXL;
  assign rvvi.pc_wdata[0][0] = ~FlushW ? PCM :
                               ~FlushM ? PCE :
                               ~FlushE ? PCD :
                               ~FlushD ? PCF : PCNextF;

  for(genvar index = 0; index < NUM_REGS; index += 1) begin
    assign rvvi.x_wdata[0][0][index] = (rf_samerd & (rf_a3 == index)) ? rf_wd3 :
                                       (FusedW & (rf_a3 == index)) ? FusedResultW : rf[index];
    assign rvvi.x_wb[0][0][index]    = rf_wb[index];
  end
  for(genvar index = 0; index < 32; index += 1) begin
    assign rvvi.f_wdata[0][0][index] = frf[index];
    assign rvvi.f_wb[0][0][index]    = frf_wb[index];
  end

  // Superscalar slot 1 fills the second retirement record, [0][1].  It is always the instruction
  // right after slot 0 and the issue rules restrict it to a plain ALU operation, so it never traps,
  // halts, takes an interrupt, changes privilege, writes a CSR or touches a floating-point register.
  assign rvvi.valid[0][1]    = valid1;
  assign rvvi.order[0][1]    = order + 64'd1;
  assign rvvi.insn[0][1]     = Instr1RawW;
  assign rvvi.pc_rdata[0][1] = Instr1PCW;
  assign rvvi.trap[0][1]     = 1'b0;
  assign rvvi.halt[0][1]     = 1'b0;
  assign rvvi.intr[0][1]     = 1'b0;
  assign rvvi.mode[0][1]     = PrivilegeModeW;
  assign rvvi.ixl[0][1]      = rvvi.ixl[0][0];
  // Slot 1 may branch, so its next PC is the next instruction still in the pipeline, as for slot 0.
  assign rvvi.pc_wdata[0][1] = rvvi.pc_wdata[0][0];

  for(genvar index = 0; index < NUM_REGS; index += 1) begin
    assign rvvi.x_wdata[0][1][index] = rf[index];
    assign rvvi.x_wb[0][1][index]    = rf1_wb[index] | (FusedW & rf_wb[index]);
  end
  for(genvar index = 0; index < 32; index += 1) begin
    assign rvvi.f_wdata[0][1][index] = frf[index];
    assign rvvi.f_wb[0][1][index]    = '0;
  end
  // Slot 1 never writes a CSR, but the fields still have to be driven or the reference model would
  // compare against X.  Mirror slot 0's values with no writeback flagged.
  assign rvvi.csr[0][1]    = rvvi.csr[0][0];
  assign rvvi.csr_wb[0][1] = '0;

  // *** implementation only cancel? so sc does not clear?
  assign rvvi.lrsc_cancel[0][0] = 0;

  integer index2;

  string  instrWName;
  int     file;
  string  LogFile;
  if(`STD_LOG) begin
    instrNameDecTB #(P.XLEN) NameDecoder(rvvi.insn[0][0], instrWName);
    initial begin
      LogFile = "logs/boottrace.log";
      file = $fopen(LogFile, "w");
    end
  end

  always_ff @(posedge clk) begin
    if(valid) begin
      if(`STD_LOG) begin
        $fwrite(file, "%016x, %08x, %s\t\t", rvvi.pc_rdata[0][0], rvvi.insn[0][0], instrWName);
        for(index2 = 0; index2 < NUM_REGS; index2 += 1) begin
          if(rvvi.x_wb[0][0][index2]) begin
            $fwrite(file, "rf[%02d] = %016x ", index2, rvvi.x_wdata[0][0][index2]);
          end
        end
      end
      for(index2 = 0; index2 < 32; index2 += 1) begin
        if(rvvi.f_wb[0][0][index2]) begin
          $fwrite(file, "frf[%02d] = %016x ", index2, rvvi.f_wdata[0][0][index2]);
        end
      end
      for(index2 = 0; index2 < NUM_CSRS; index2 += 1) begin
        if(rvvi.csr_wb[0][0][index2]) begin
          $fwrite(file, "csr[%03x] = %016x ", index2, rvvi.csr[0][0][index2]);
        end
      end
      $fwrite(file, "\n");
      if(`PRINT_PC_INSTR & !(`PRINT_ALL | `PRINT_MOST))
        $display("order = %08d, PC = %08x, insn = %08x", rvvi.order[0][0], rvvi.pc_rdata[0][0], rvvi.insn[0][0]);
      else if(`PRINT_MOST & !`PRINT_ALL)
        $display("order = %08d, PC = %010x, insn = %08x, trap = %1d, halt = %1d, intr = %1d, mode = %1x, ixl = %1x, pc_wdata = %010x, x%02d = %016x, f%02d = %016x, csr%03x = %016x",
                 rvvi.order[0][0], rvvi.pc_rdata[0][0], rvvi.insn[0][0], rvvi.trap[0][0], rvvi.halt[0][0], rvvi.intr[0][0], rvvi.mode[0][0], rvvi.ixl[0][0], rvvi.pc_wdata[0][0], rf_a3, rvvi.x_wdata[0][0][rf_a3], frf_a4, rvvi.f_wdata[0][0][frf_a4], CSRAdrW, rvvi.csr[0][0][CSRAdrW]);
      else if(`PRINT_ALL) begin
        $display("order = %08d, PC = %08x, insn = %08x, trap = %1d, halt = %1d, intr = %1d, mode = %1x, ixl = %1x, pc_wdata = %08x",
                 rvvi.order[0][0], rvvi.pc_rdata[0][0], rvvi.insn[0][0], rvvi.trap[0][0], rvvi.halt[0][0], rvvi.intr[0][0], rvvi.mode[0][0], rvvi.ixl[0][0], rvvi.pc_wdata[0][0]);
        for(index2 = 0; index2 < NUM_REGS; index2 += 1) begin
          $display("x%02d = %08x", index2, rvvi.x_wdata[0][0][index2]);
        end
        for(index2 = 0; index2 < 32; index2 += 1) begin
          $display("f%02d = %08x", index2, rvvi.f_wdata[0][0][index2]);
        end
      end
      // Need to figure out how to print values on change if they are not in a large array
      // if (`PRINT_CSRS) begin
      //   for(index2 = 0; index2 < NUM_CSRS; index2 += 1) begin
      //     if((rvvi.csr[0][0][index2] != CSRArrayOld[index2])) begin
      //       $display("%t: CSR %03x = %x", $time(), index2, rvvi.csr[0][0][index2]);
      //     end
      //   end
      // end
    end
  end
  /* verilator lint_on WIDTHEXPAND */
endmodule
