
///////////////////////////////////////////
// trigger.sv
//
// Written: David_Harris@hmc.edu 14 March 2026 & Pclark@hmc.edu 10 Nov 2026
// Modified:
//
// Purpose: Sdtrig trigger match logic: privilege, context, and per-type matches
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module trigger import cvw::*; #(parameter cvw_t P) (
  input  logic                      clk, reset,
  // privilege and context
  input  logic [1:0]                PrivilegeModeW,
  input  logic [P.XLEN-1:0]         SATP_REGW,                    // ASID
  input  logic [P.XLEN-1:0]         TCONTROL_REGW, SCONTEXT_REGW, MCONTEXT_REGW,
  // trigger CSRs
  input  var logic [P.XLEN-1:0]     TDATA1_REGW[P.NUM_TRIGGERS],
  input  var logic [3:0]            TypeM[P.NUM_TRIGGERS],        // tdata1 type field
  input  logic [P.NUM_TRIGGERS-1:0] ChainedM,                     // mcontrol6 with chain = 1
  input  var logic [P.XLEN-1:0]     TDATA2_REGW[P.NUM_TRIGGERS],
  input  var logic [P.XLEN-1:0]     TDATA3_REGW[P.NUM_TRIGGERS],
  // traps
  input  logic                      InstrValidM, InstrValidNotFlushedM,
  input  logic                      TrapM, InterruptM, ExceptionM,
  input  logic [4:0]                CauseM,
  input  logic                      StallW,
  input  logic                      STrapM,                       // trap into S mode
  // Memory stage matches
  input  logic [P.XLEN-1:0]         PCM, IEUAdrM, WriteDataM,
  input  logic [31:0]               InstrOrigM,
  input  logic [2:0]                Funct3M,
  input  logic [1:0]                MemRWM,
  input  logic [3:0]                CMOpM,
  input  logic                      FpLoadStoreM,
  // Writeback stage load data matches
  input  logic                      InstrValidW,
  input  logic [P.XLEN-1:0]         IEUAdrW,
  input  logic [P.LLEN-1:0]         ReadDataW,
  input  logic [2:0]                Funct3W,
  input  logic [1:0]                MemRWW,
  input  logic [3:0]                CMOpW,
  input  logic                      FpLoadStoreW,
  // outputs
  output logic [P.NUM_TRIGGERS-1:0] MatchM, SetPendingM, FireM,
  output logic [P.NUM_TRIGGERS-1:0] WStageTrigger,                // load data trigger: matches in W
  output logic                      InstrTriggerM,                // execute, icount, itrigger, or etrigger
  output logic                      ZeroTvalTriggerM,             // icount, itrigger, or etrigger: xtval = 0
  output logic                      DataTriggerM,                 // load/store
  output logic                      WStageTriggerM,               // load data
  output logic [P.XLEN-1:0]         WStageTvalM,                  // load data xtval
  output logic                      TriggerM                      // any breakpoint
);

  ///////////////////////////////////////////
  // Signals
  ///////////////////////////////////////////

  // privilege
  logic [P.NUM_TRIGGERS-1:0] MEnM, SEnM, UEnM;      // trigger enabled in M, S, U mode
  logic [P.NUM_TRIGGERS-1:0] PrivEnabledM;

  // context
  logic [P.NUM_TRIGGERS-1:0] mmatch, smatch, ContextMatchM;
  logic [P.ASID_BITS-1:0]    SATP_ASID;

  // mcontrol6
  logic [2:0]                size[P.NUM_TRIGGERS], sizeval[P.NUM_TRIGGERS];
  logic [3:0]                match[P.NUM_TRIGGERS];
  logic [P.XLEN-1:0]         matchval[P.NUM_TRIGGERS], napotmask[P.NUM_TRIGGERS];
  logic [P.XLEN-1:0]         datamask[P.NUM_TRIGGERS], cmpval[P.NUM_TRIGGERS], cmptdata2[P.NUM_TRIGGERS];
  logic [P.NUM_TRIGGERS-1:0] select, execute, store, load, rawmatch, matchen, sizematch, valmatch;
  logic [P.NUM_TRIGGERS-1:0] matcheq, matchnapot, matchge, matchmasklow, matchmaskhigh;
  logic [P.NUM_TRIGGERS-1:0] mcontrol6match;
  logic [P.XLEN-1:0]         TrigIEUAdr[P.NUM_TRIGGERS];
  logic [1:0]                TrigMemRW[P.NUM_TRIGGERS];
  logic [2:0]                TrigFunct3[P.NUM_TRIGGERS];
  logic [3:0]                TrigCMOp[P.NUM_TRIGGERS];
  logic [P.NUM_TRIGGERS-1:0] TrigInstrValid, TrigQuad;

  // trigger match
  logic [P.NUM_TRIGGERS-1:0] TypeMatchM;
  logic [31:0]               CauseOneHotM;          // CauseM is 5 bits, so it selects only tdata2[31:0]
  logic [P.NUM_TRIGGERS-1:0] MControl6FireM, ICountFireM, InterruptTriggerFireM, ExceptionTriggerFireM;
  // pending
  logic [P.NUM_TRIGGERS-1:0] ICountPendingM;
  logic [13:0]               ICountCountM[P.NUM_TRIGGERS];
  logic [P.NUM_TRIGGERS-1:0] InterruptTriggerSetM, InterruptTriggerClearM, NextInterruptTriggerPendingM, InterruptTriggerPendingM;
  logic [P.NUM_TRIGGERS-1:0] ExceptionTriggerSetM, ExceptionTriggerClearM, NextExceptionTriggerPendingM, ExceptionTriggerPendingM;
  logic                      HandlerInstrM;         // first handler instruction
  // load data
  logic                      WStageMatch, WStagePending, WStageHit;
  logic [P.XLEN-1:0]         WStageTvalPending;

  ///////////////////////////////////////////
  // Privilege
  ///////////////////////////////////////////

  always_comb
    for (int i = 0; i < P.NUM_TRIGGERS; i++) begin
      // Enable bits
      case (TypeM[i])
        MCONTROL6_TYPE: begin
          MEnM[i]  = TDATA1_REGW[i][6];
          SEnM[i]  = TDATA1_REGW[i][4];
          UEnM[i]  = TDATA1_REGW[i][3];
        end
        ICOUNT_TYPE, ITRIGGER_TYPE, ETRIGGER_TYPE: begin
          MEnM[i]  = TDATA1_REGW[i][9];
          SEnM[i]  = TDATA1_REGW[i][7];
          UEnM[i]  = TDATA1_REGW[i][6];
        end
        default: begin // never match privilege
          MEnM[i] = 0; SEnM[i] = 0; UEnM[i] = 0;
        end
      endcase
      // Privilege match
      PrivEnabledM[i] = (PrivilegeModeW == P.M_MODE  & MEnM[i] & TCONTROL_REGW[3]) |
                        (PrivilegeModeW == P.S_MODE  & SEnM[i])   |
                        (PrivilegeModeW == P.U_MODE  & UEnM[i]);
    end

  ///////////////////////////////////////////
  // Context (tdata3)
  ///////////////////////////////////////////

  // ASID
  assign SATP_ASID = SATP_REGW[P.ASID_BASE+P.ASID_BITS-1:P.ASID_BASE];
  // Context match
  // mhselect is only 0 or 4 without H; sselect is ignored without S
  if (P.XLEN == 32) begin
    always_comb
      for (int i = 0; i < P.NUM_TRIGGERS; i++) begin
        casez (TDATA3_REGW[i][25:23])                                        // tdata3.mhselect
          3'b000: mmatch[i] = 1;                                             // ignore mhvalue
          3'b100: mmatch[i] = (MCONTEXT_REGW[5:0] == TDATA3_REGW[i][31:26]); // mcontext
          default: mmatch[i] = 0;                                            // reserved values don't match
        endcase
        if (P.S_SUPPORTED)
          case (TDATA3_REGW[i][1:0])                                                                 // tdata3.sselect
            2'b00: smatch[i] = 1;                                                                    // ignore svalue
            2'b01: smatch[i] = ((SCONTEXT_REGW[7:0]  == TDATA3_REGW[i][9:2])   | TDATA3_REGW[i][18]) &
                              ((SCONTEXT_REGW[15:8] == TDATA3_REGW[i][17:10]) | TDATA3_REGW[i][19]); // scontext
            2'b10: smatch[i] = (SATP_ASID == TDATA3_REGW[i][P.ASID_BITS+1:2]);                       // asid
            default: smatch[i] = 0;                                                                  // reserved values don't match
          endcase
        else smatch[i] = 1;
        ContextMatchM[i] = mmatch[i] & smatch[i];
      end
  end else begin
    always_comb
      for (int i = 0; i < P.NUM_TRIGGERS; i++) begin
        casez (TDATA3_REGW[i][50:48])                                         // tdata3.mhselect
          3'b000: mmatch[i] = 1;                                              // ignore mhvalue
          3'b100: mmatch[i] = (MCONTEXT_REGW[12:0] == TDATA3_REGW[i][63:51]); // mcontext
          default: mmatch[i] = 0;                                             // reserved values don't match
        endcase
        if (P.S_SUPPORTED)
          case (TDATA3_REGW[i][1:0])                                                                    // tdata3.sselect
            2'b00: smatch[i] = 1;                                                                       // ignore svalue
            2'b01: smatch[i] = ((SCONTEXT_REGW[7:0]   == TDATA3_REGW[i][9:2])   | TDATA3_REGW[i][36]) &
                                ((SCONTEXT_REGW[15:8]  == TDATA3_REGW[i][17:10]) | TDATA3_REGW[i][37]) &
                                ((SCONTEXT_REGW[23:16] == TDATA3_REGW[i][25:18]) | TDATA3_REGW[i][38]) &
                                ((SCONTEXT_REGW[31:24] == TDATA3_REGW[i][33:26]) | TDATA3_REGW[i][39]); // scontext
            2'b10: smatch[i] = (SATP_ASID == TDATA3_REGW[i][P.ASID_BITS+1:2]);                          // asid
            default: smatch[i] = 0;                                                                     // reserved values don't match
          endcase
        else smatch[i] = 1;
        ContextMatchM[i] = mmatch[i] & smatch[i];
      end
  end

  ///////////////////////////////////////////
  // mcontrol6
  ///////////////////////////////////////////

  always_comb begin
    for (int i = 0; i < P.NUM_TRIGGERS; i++) begin
      // Fields
      size[i] = TDATA1_REGW[i][18:16];
      match[i] = TDATA1_REGW[i][10:7];
      select[i] = TDATA1_REGW[i][21];
      execute[i] = TDATA1_REGW[i][2];
      store[i] = TDATA1_REGW[i][1];
      load[i] = TDATA1_REGW[i][0];

      // load data matches use W stage
      WStageTrigger[i]   = ({select[i], execute[i], store[i], load[i]} == 4'b1001) & (TypeM[i] == MCONTROL6_TYPE);
      TrigMemRW[i]       = WStageTrigger[i] ? MemRWW      : MemRWM;
      TrigFunct3[i]      = WStageTrigger[i] ? Funct3W     : Funct3M;
      TrigCMOp[i]        = WStageTrigger[i] ? CMOpW       : CMOpM;
      TrigIEUAdr[i]      = WStageTrigger[i] ? IEUAdrW     : IEUAdrM;
      TrigInstrValid[i]  = WStageTrigger[i] ? InstrValidW : InstrValidM;
      TrigQuad[i]        = P.Q_SUPPORTED & TrigFunct3[i][2] & (WStageTrigger[i] ? FpLoadStoreW : FpLoadStoreM); // flq/fsq

      // Match enable
      // AMOs are both loads and stores
      matchen[i] = TrigInstrValid[i] & (execute[i] | (store[i] & (TrigMemRW[i][0] | (|TrigCMOp[i] & ~select[i]))) | (load[i] & TrigMemRW[i][1])); // CBOs match as stores, address only

      // Match value
      casez ({select[i], execute[i], store[i], load[i]})
        4'b01??: matchval[i] = PCM;                               // Execute Address
        4'b001?: matchval[i] = TrigIEUAdr[i];                     // Store address
        4'b0001: matchval[i] = TrigIEUAdr[i];                     // LoadAddress
        4'b11??: matchval[i] = {{(P.XLEN-32){1'b0}}, InstrOrigM}; // Instruction, as encoded (16 or 32 bits)
        4'b101?: matchval[i] = WriteDataM;                        // Store Data
        4'b1001: matchval[i] = ReadDataW[P.XLEN-1:0];             // Load Data
        default: matchval[i] = '0;                                // no type selected
      endcase

      // Access size
      if (execute[i]) sizeval[i] = (InstrOrigM[1:0] != 2'b11) ? 3'd2 : 3'd3; // 16-bit compressed or 32-bit instruction
      else if (TrigQuad[i]) sizeval[i] = 3'd6;                               // 128 bits
      else if ((load[i] | store[i]) & ~|TrigCMOp[i])
        case (TrigFunct3[i][1:0])
          2'b00:   sizeval[i] = 3'd1; // 8 bits
          2'b01:   sizeval[i] = 3'd2; // 16 bits
          2'b10:   sizeval[i] = 3'd3; // 32 bits
          default: sizeval[i] = 3'd5; // 64 bits
        endcase
      else sizeval[i] = 3'b0;                                  // CBOs have no size
      sizematch[i] = (size[i] == 0) | (size[i] == sizeval[i]); // size matches or "any" is selected

      // Data mask
      // Data compares use only the access's bits; address compares use all XLEN bits
      if (select[i])
        case (sizeval[i])
          3'd1:    datamask[i] = {{(P.XLEN-8){1'b0}},  {8{1'b1}}};   // 8 bits
          3'd2:    datamask[i] = {{(P.XLEN-16){1'b0}}, {16{1'b1}}};  // 16 bits
          3'd3:    datamask[i] = {{(P.XLEN-32){1'b0}}, {32{1'b1}}};  // 32 bits
          default: datamask[i] = '1;                                 // 64 bits, or no access
        endcase
      else datamask[i] = '1;
      cmpval[i]    = matchval[i]    & datamask[i];
      cmptdata2[i] = TDATA2_REGW[i] & datamask[i];

      // Compare
      matcheq[i]       = (cmpval[i] == cmptdata2[i]);
      napotmask[i]     = ~(cmptdata2[i] ^ (cmptdata2[i] + 1)) | ({P.XLEN{1'b1}} << P.MCONTROL6_MASKMAX6); // bits above the lowest 0 are compared, range capped at 2^maskmax6
      matchnapot[i]    = ((cmpval[i] & napotmask[i]) == (cmptdata2[i] & napotmask[i]));
      matchge[i]       = (cmpval[i] >= cmptdata2[i]);
      matchmasklow[i]  = (cmpval[i][P.XLEN/2-1:0]      & TDATA2_REGW[i][P.XLEN-1:P.XLEN/2]) == TDATA2_REGW[i][P.XLEN/2-1:0];
      matchmaskhigh[i] = (cmpval[i][P.XLEN-1:P.XLEN/2] & TDATA2_REGW[i][P.XLEN-1:P.XLEN/2]) == TDATA2_REGW[i][P.XLEN/2-1:0];
      // Match mode
      case (match[i])
        4'b0000: valmatch[i] = matcheq[i];        // equal
        4'b0001: valmatch[i] = matchnapot[i];     // napot
        4'b0010: valmatch[i] = matchge[i];        // ge
        4'b0011: valmatch[i] = ~matchge[i];       // lt
        4'b0100: valmatch[i] = matchmasklow[i];   // masklow
        4'b0101: valmatch[i] = matchmaskhigh[i];  // mask high
        4'b1000: valmatch[i] = ~matcheq[i];       // not equal
        4'b1001: valmatch[i] = ~matchnapot[i];    // not napot
        4'b1100: valmatch[i] = ~matchmasklow[i];  // not masklow
        4'b1101: valmatch[i] = ~matchmaskhigh[i]; // not maskhigh
        default: valmatch[i] = 0;                 // reserved
      endcase

      // Raw match
      rawmatch[i] = matchen[i] & valmatch[i] & sizematch[i];
    end
  end
  // Chain
  // Chains are at most 2 long, so trigger i is gated only by trigger i-1
  always_comb begin
    mcontrol6match[0] = rawmatch[0];
    for (int i = 1; i < P.NUM_TRIGGERS; i++)
      mcontrol6match[i] = rawmatch[i] & (~ChainedM[i-1] | rawmatch[i-1]);
  end

  ///////////////////////////////////////////
  // Trigger match
  ///////////////////////////////////////////

  // Cause decode
  assign CauseOneHotM = 32'b1 << CauseM;

  // Itrigger / etrigger break on the first handler instruction; an interrupt goes first
  assign HandlerInstrM = InstrValidM & ~InterruptM & (PrivilegeModeW != P.M_MODE);

  always_comb
    for (int i = 0; i < P.NUM_TRIGGERS; i++) begin
      TypeMatchM[i] = 0;
      // Type match
      case (TypeM[i])
        MCONTROL6_TYPE: begin
          TypeMatchM[i] = mcontrol6match[i];
        end
        ICOUNT_TYPE: begin
          // Icount decrements when instruction retires or traps
          TypeMatchM[i] = InstrValidNotFlushedM | (TrapM & ~StallW);
        end
        ITRIGGER_TYPE: begin
          TypeMatchM[i] = InterruptM & |(TDATA2_REGW[i][31:0] & CauseOneHotM);
        end
        ETRIGGER_TYPE: begin
          TypeMatchM[i] = ExceptionM & ~InterruptM & |(TDATA2_REGW[i][31:0] & CauseOneHotM);
        end
        default: TypeMatchM[i] = 0;
      endcase

      // Trigger Match
      MatchM[i] = TypeMatchM[i] & PrivEnabledM[i] & ContextMatchM[i];

      // Pending Logic
      // Icount
      ICountPendingM[i] = TDATA1_REGW[i][8];
      ICountCountM[i]   = TDATA1_REGW[i][23:10];
      SetPendingM[i]    = (TypeM[i] == ICOUNT_TYPE) & MatchM[i] & (ICountCountM[i] == 14'd1);
      // Itrigger:
      InterruptTriggerSetM[i]         = (TypeM[i] == ITRIGGER_TYPE) & MatchM[i] & STrapM;
      InterruptTriggerClearM[i]       = (TypeM[i] != ITRIGGER_TYPE) | (InterruptTriggerPendingM[i] & HandlerInstrM & ~StallW);
      NextInterruptTriggerPendingM[i] = InterruptTriggerSetM[i] | (InterruptTriggerPendingM[i] & ~InterruptTriggerClearM[i]);
      // Etrigger:
      ExceptionTriggerSetM[i]         = (TypeM[i] == ETRIGGER_TYPE) & MatchM[i] & STrapM;
      ExceptionTriggerClearM[i]       = (TypeM[i] != ETRIGGER_TYPE) | (ExceptionTriggerPendingM[i] & HandlerInstrM & ~StallW);
      NextExceptionTriggerPendingM[i] = ExceptionTriggerSetM[i] | (ExceptionTriggerPendingM[i] & ~ExceptionTriggerClearM[i]);

      // Trigger Fire Logic
      MControl6FireM[i]        = (TypeM[i] == MCONTROL6_TYPE) & mcontrol6match[i] & PrivEnabledM[i] & ContextMatchM[i] & ~ChainedM[i];
      ICountFireM[i]           = (TypeM[i] == ICOUNT_TYPE) & ICountPendingM[i] & PrivEnabledM[i] & InstrValidM;
      InterruptTriggerFireM[i] = (TypeM[i] == ITRIGGER_TYPE) & InterruptTriggerPendingM[i] & HandlerInstrM;
      ExceptionTriggerFireM[i] = (TypeM[i] == ETRIGGER_TYPE) & ExceptionTriggerPendingM[i] & HandlerInstrM;
      case (TypeM[i])
        MCONTROL6_TYPE: FireM[i] = MControl6FireM[i];
        ICOUNT_TYPE:    FireM[i] = ICountFireM[i];
        ITRIGGER_TYPE:  FireM[i] = InterruptTriggerFireM[i];
        ETRIGGER_TYPE:  FireM[i] = ExceptionTriggerFireM[i];
        default:        FireM[i] = 1'b0; // disabled
      endcase
    end

  // Pending registers
  flopr #(P.NUM_TRIGGERS) InterruptTriggerReg(clk, reset, NextInterruptTriggerPendingM, InterruptTriggerPendingM);
  flopr #(P.NUM_TRIGGERS) ExceptionTriggerReg(clk, reset, NextExceptionTriggerPendingM, ExceptionTriggerPendingM);

  ///////////////////////////////////////////
  // Load data breakpoint
  ///////////////////////////////////////////

  // Load data matches in W, so it traps on the next valid instruction in M
  // Hit
  assign WStageMatch = |(MControl6FireM & WStageTrigger);
  assign WStageHit   = WStageMatch | WStagePending;

  // Hold hit until a trap, and the first hit's load address
  flopr   #(1)      WStagePendingReg(clk, reset, WStageHit & ~TrapM, WStagePending);
  flopenr #(P.XLEN) WStageTvalReg(clk, reset, WStageMatch & ~WStagePending, IEUAdrW, WStageTvalPending);

  // Break
  assign WStageTriggerM = WStageHit & InstrValidM;
  assign WStageTvalM    = WStagePending ? WStageTvalPending : IEUAdrW;

  ///////////////////////////////////////////
  // Breakpoint outputs
  ///////////////////////////////////////////

  // icount, itrigger, etrigger
  assign ZeroTvalTriggerM = |(ICountFireM | InterruptTriggerFireM | ExceptionTriggerFireM);
  // above, or execute
  assign InstrTriggerM    = |(MControl6FireM & ~WStageTrigger & execute) | ZeroTvalTriggerM;
  // load/store; instruction triggers go first
  assign DataTriggerM     = (|(MControl6FireM & ~WStageTrigger & ~execute) | WStageTriggerM) & ~InstrTriggerM;
  // any
  assign TriggerM         = InstrTriggerM | DataTriggerM;

endmodule
