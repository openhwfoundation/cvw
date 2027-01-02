///////////////////////////////////////////
// spi_apb.sv
//
// Written:  Naiche Whyte-Aguayo nwhyteaguayo@g.hmc.edu, Jacob Pease jacobpease@protonmail.com 16 November 2022
// Modified: Rose Thompson
//
// Purpose: SPI controller on APB, after the SiFive FU540-C000 SPI.
//          Not supported: flash read sequencer mode, dual and quad modes.
//          fmt.len = 0 (zero-bit frames) is not supported: it sends a 16-bit frame.  len 9-15 (outside the
//          allowed 0-8) sends len bits; the received value is then not meaningful.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2022-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module spi_apb import cvw::*; #(parameter cvw_t P) (
  input  logic                PCLK, PRESETn,
  input  logic                PSEL,
  input  logic [7:0]          PADDR,
  input  logic [P.XLEN-1:0]   PWDATA,
  input  logic [P.XLEN/8-1:0] PSTRB,
  input  logic                PWRITE,
  input  logic                PENABLE,
  output logic                PREADY,
  output logic [P.XLEN-1:0]   PRDATA,
  output logic                SPIOut,
  input  logic                SPIIn,
  output logic [3:0]          SPICS,
  output logic                SPIIntr,
  output logic                SPICLK
);

  // register map
  localparam SPI_SCKDIV  = 8'h00;
  localparam SPI_SCKMODE = 8'h04;
  localparam SPI_CSID    = 8'h10;
  localparam SPI_CSDEF   = 8'h14;
  localparam SPI_CSMODE  = 8'h18;
  localparam SPI_DELAY0  = 8'h28;
  localparam SPI_DELAY1  = 8'h2C;
  localparam SPI_FMT     = 8'h40;
  localparam SPI_TXDATA  = 8'h48;
  localparam SPI_RXDATA  = 8'h4C;
  localparam SPI_TXMARK  = 8'h50;
  localparam SPI_RXMARK  = 8'h54;
  localparam SPI_IE      = 8'h70;
  localparam SPI_IP      = 8'h74;

  // SPI control registers. Refer to SiFive FU540-C000 manual
  logic [11:0] SckDiv;
  logic [1:0]  SckMode;
  logic [1:0]  ChipSelectID;
  logic [3:0]  ChipSelectDef;
  logic [1:0]  ChipSelectMode;
  logic [15:0] Delay0, Delay1;
  logic [4:0]  Format;
  logic        FormatDir;                          // fmt.dir: 1 = Tx, the receive FIFO is not populated
  logic        FrameDir;                           // fmt.dir of the frame in the shift register
  logic [7:0]  ReceiveData;
  logic [8:0]  TransmitData;
  logic [2:0]  TransmitWatermark, ReceiveWatermark;
  logic [1:0]  InterruptEnable, InterruptPending;

  // Settings in use: a write during a frame takes effect after the frame and its CS release (FE310 19.1)
  logic [11:0] SckDivUsed, SckDivHeld;
  logic [1:0]  SckModeUsed, SckModeHeld;
  logic [1:0]  CSIDUsed, CSIDHeld;
  logic [3:0]  CSDefUsed, CSDefHeld;
  logic        CSOffUsed, CSOffHeld;               // csmode = OFF

  // Bus interface signals
  logic [7:0]  Entry;
  logic        Memwrite;
  logic [31:0] Din, Dout;

  // SPI Controller signals
  logic        SCLKenable;
  logic        EndOfFrame;
  logic        Transmitting;
  logic        InactiveState;
  logic        FrameBusy, CSBusy;                  // Hold the clock settings, hold the CS settings
  logic [3:0]  FrameLength;

  // Starting Transmission and restarting SCLKenable
  logic        ResetSCLKenable;
  logic        CSRelease;                          // write that deasserts a held CS (FE310 19.8)
  logic        TransmitStart;
  logic        TransmitStartD;

  // Transmit Start State Machine Variables
  typedef enum logic [1:0] {READY, START, WAIT} txState;
  txState CurrState, NextState;

  // FIFO Watermark signals - TransmitReadMark = ip[0], ReceiveWriteMark = ip[1]
  logic        TransmitWriteMark, TransmitReadMark, ReceiveWriteMark, ReceiveReadMark;

  // Transmit FIFO Signals
  logic        TransmitFIFOFull, TransmitFIFOEmpty;
  logic        TransmitFIFOWriteInc;
  logic        TransmitFIFOReadInc;                // Increments Tx FIFO read ptr 1 cycle after Tx FIFO is read
  logic [7:0]  TransmitReadData;

  // ReceiveFIFO Signals
  logic        ReceiveFIFOWriteInc;
  logic        ReceiveFIFOReadInc;
  logic        ReceiveFIFOFull, ReceiveFIFOEmpty;

  /* verilator lint_off UNDRIVEN */
  logic [2:0]  TransmitWriteWatermarkLevel, ReceiveReadWatermarkLevel; // unused generic FIFO outputs
  /* verilator lint_on UNDRIVEN */
  logic [7:0]  ReceiveShiftRegEndian;              // Reverses ReceiveShiftReg if Format[2] set (little endian transmission)

  // Shift reg signals
  logic        ShiftEdge;                          // Determines which edge of sck to shift from TransmitReg
  logic        SampleEdge;                         // Determines which edge of sck to sample from ReceiveShiftReg
  logic [7:0]  TransmitReg;                        // Transmit shift register
  logic [7:0]  ReceiveShiftReg;                    // Receive shift register
  logic [7:0]  TransmitDataEndian;                 // Reverses TransmitData from txFIFO if littleendian, since TransmitReg always shifts MSB
  logic [7:0]  TransmitDataReversed;               // TransmitData from txFIFO with bit order reversed
  logic        TransmitLoad;                       // Determines when to load TransmitReg
  logic        TransmitRegLoaded;

  // Shift stuff due to Format register?
  logic        ShiftIn;                            // Determines whether to shift from SPIIn or SPIOut (if SPI_LOOPBACK_TEST)
  logic [3:0]  LeftShiftAmount;                    // Determines left shift amount to left-align data when little endian
  logic [7:0]  ASR;                                // AlignedReceiveShiftReg
  logic [7:0]  ASRReversed;                        // ASR with bit order reversed

  // CS signals
  logic [3:0]  ChipSelectAuto;                     // Assigns ChipSelect value to selected CS signal based on CS ID
  logic [3:0]  ChipSelectInternal;                 // Defines what each ChipSelect signal should be based on transmission status and ChipSelectDef

  // APB access
  assign Entry = {PADDR[7:2], 2'b00};  // 32-bit word-aligned accesses
  assign Memwrite = PWRITE & PENABLE & PSEL;  // Only write in access phase
  assign PREADY = 1'b1;

  // Account for subword read/write circuitry
  // -- Note SPI registers are 32 bits no matter what; access them with LW SW.

  assign Din = PWDATA[31:0];
  if (P.XLEN == 64) assign PRDATA = {Dout, Dout};
  else              assign PRDATA = Dout;

  // Register access
  always_ff @(posedge PCLK)
    if (~PRESETn) begin
      SckDiv <= 12'd3;
      SckMode <= 2'b0;
      ChipSelectID <= 2'b0;
      ChipSelectDef <= 4'b1111;
      ChipSelectMode <= 2'b0;
      Delay0 <= {8'b1, 8'b1};
      Delay1 <= {8'b0, 8'b1};
      Format <= {5'b10000};
      FormatDir <= 1'b0;
      TransmitData <= 9'b0;
      TransmitWatermark <= 3'b0;
      ReceiveWatermark <= 3'b0;
      InterruptEnable <= 2'b0;
      InterruptPending <= 2'b0;
    end else begin // writes
      /* verilator lint_off CASEINCOMPLETE */
      if (Memwrite)
        case (Entry) // register writes
          SPI_SCKDIV:  SckDiv <= Din[11:0];
          SPI_SCKMODE: SckMode <= Din[1:0];
          SPI_CSID:    ChipSelectID <= Din[1:0];
          SPI_CSDEF:   ChipSelectDef <= Din[3:0];
          SPI_CSMODE:  ChipSelectMode <= Din[1:0];
          SPI_DELAY0:  Delay0 <= {Din[23:16], Din[7:0]};
          SPI_DELAY1:  Delay1 <= {Din[23:16], Din[7:0]};
          SPI_FMT:     {Format, FormatDir} <= {Din[19:16], Din[2], Din[3]}; // fmt fields len[19:16], dir[3], endian[2]; proto is not implemented
          SPI_TXDATA:  if (~TransmitFIFOFull) TransmitData[7:0] <= Din[7:0];
          SPI_TXMARK:  TransmitWatermark <= Din[2:0];
          SPI_RXMARK:  ReceiveWatermark <= Din[2:0];
          SPI_IE:      InterruptEnable <= Din[1:0];
        endcase
      /* verilator lint_on CASEINCOMPLETE */

      // According to FU540 spec: Once interrupt is pending, it will remain set until number
      // of entries in tx/rx fifo is strictly more/less than tx/rxmark
      InterruptPending[0] <= TransmitReadMark;
      InterruptPending[1] <= ReceiveWriteMark;

      case (Entry) // flop read data
        SPI_SCKDIV:  Dout <= {20'b0, SckDiv};
        SPI_SCKMODE: Dout <= {30'b0, SckMode};
        SPI_CSID:    Dout <= {30'b0, ChipSelectID};
        SPI_CSDEF:   Dout <= {28'b0, ChipSelectDef};
        SPI_CSMODE:  Dout <= {30'b0, ChipSelectMode};
        SPI_DELAY0:  Dout <= {8'b0, Delay0[15:8], 8'b0, Delay0[7:0]};
        SPI_DELAY1:  Dout <= {8'b0, Delay1[15:8], 8'b0, Delay1[7:0]};
        SPI_FMT:     Dout <= {12'b0, Format[4:1], 12'b0, FormatDir, Format[0], 2'b0};
        SPI_TXDATA:  Dout <= {TransmitFIFOFull, 23'b0, 8'b0};
        // data reads 0 when empty (the manual leaves it invalid), not stale or unwritten FIFO storage
        SPI_RXDATA:  Dout <= {ReceiveFIFOEmpty, 23'b0, ReceiveData[7:0] & {8{~ReceiveFIFOEmpty}}};
        SPI_TXMARK:  Dout <= {29'b0, TransmitWatermark};
        SPI_RXMARK:  Dout <= {29'b0, ReceiveWatermark};
        SPI_IE:      Dout <= {30'b0, InterruptEnable};
        SPI_IP:      Dout <= {30'b0, InterruptPending};
        default:     Dout <= 32'b0;
      endcase
    end

  // SPI Controller module -------------------------------------------
  // This module controls state and timing signals that drive the rest of this module
  assign ResetSCLKenable = Memwrite & (Entry == SPI_SCKDIV) & ~FrameBusy;
  // In HOLD, CS is deasserted when a different value is written to csmode or csid, or a csdef write
  // changes the default of the selected pin
  assign CSRelease = Memwrite & (((Entry == SPI_CSMODE) & (Din[1:0] != ChipSelectMode)) |
                                 ((Entry == SPI_CSID)   & (Din[1:0] != ChipSelectID)) |
                                 ((Entry == SPI_CSDEF)  & (Din[{3'b0, ChipSelectID}] != ChipSelectDef[ChipSelectID])));
  assign FrameLength = Format[4:1];

  spi_controller controller(PCLK, PRESETn,
                            // Transmit Signals
                            TransmitStart, TransmitRegLoaded, ResetSCLKenable, CSRelease,
                            // Register Inputs
                            SckDivUsed, SckModeUsed, ChipSelectMode, Delay0, Delay1, FrameLength,
                            // txFIFO stuff
                            TransmitFIFOEmpty,
                            // Timing
                            SCLKenable, ShiftEdge, SampleEdge, EndOfFrame,
                            // State stuff
                            Transmitting, InactiveState, FrameBusy, CSBusy,
                            // Outputs
                            SPICLK);

  // The registers apply directly at rest.  Between two frames that follow without a pause, only sckdiv changes
  assign {SckDivUsed, SckModeUsed}         = FrameBusy ? {SckDivHeld, SckModeHeld}         : {SckDiv, SckMode};
  assign {CSIDUsed, CSDefUsed, CSOffUsed}  = CSBusy    ? {CSIDHeld, CSDefHeld, CSOffHeld}  : {ChipSelectID, ChipSelectDef, ChipSelectMode[0]};
  flop #(12) sckdivheldreg(PCLK, (EndOfFrame & SCLKenable) ? SckDiv : SckDivUsed, SckDivHeld);
  flop #(2)  sckmodeheldreg(PCLK, SckModeUsed, SckModeHeld);
  flop #(7)  csheldreg(PCLK, {CSIDUsed, CSDefUsed, CSOffUsed}, {CSIDHeld, CSDefHeld, CSOffHeld});

  // Transmit FIFO ---------------------------------------------------

  // txFIFO write increment logic
  flopr #(1) txwincreg(PCLK, ~PRESETn,
                       (Memwrite & (Entry == SPI_TXDATA) & ~TransmitFIFOFull),
                       TransmitFIFOWriteInc);

  // txFIFO read increment logic
  flopenr #(1) txrincreg(PCLK, ~PRESETn, SCLKenable,
                         TransmitStartD | (EndOfFrame & ~TransmitFIFOEmpty),
                         TransmitFIFOReadInc);

  // Check whether TransmitReg has been loaded.
  // We use this signal to prevent returning to the Ready state for TransmitStart
  always_ff @(posedge PCLK) begin
    if (~PRESETn) begin
      TransmitRegLoaded <= 1'b0;
    end else if (TransmitLoad) begin
      TransmitRegLoaded <= 1'b1;
    end else if (ShiftEdge | EndOfFrame) begin
      TransmitRegLoaded <= 1'b0;
    end
  end

  // Setup TransmitStart state machine
  always_ff @(posedge PCLK)
    if (~PRESETn) CurrState <= READY;
    else          CurrState <= NextState;

  // State machine for starting transmissions
  always_comb begin
    case (CurrState)
      READY: if (~TransmitFIFOEmpty & ~Transmitting) NextState = START;
             else NextState = READY;
      START: NextState = WAIT;
      WAIT: if (~Transmitting & ~TransmitRegLoaded) NextState = READY;
            else NextState = WAIT;
      default: NextState = READY;
    endcase
  end

  // Delayed TransmitStart signal for incrementing tx read pointer.
  assign TransmitStart = (CurrState == START);
  always_ff @(posedge PCLK)
    if (~PRESETn) TransmitStartD <= 1'b0;
    else if (TransmitStart) TransmitStartD <= 1'b1;
    else if (SCLKenable) TransmitStartD <= 1'b0;

  // Transmit FIFO
  spi_fifo #(3, 8) txFIFO(PCLK, 1'b1, SCLKenable, PRESETn,
                         TransmitFIFOWriteInc, TransmitFIFOReadInc,
                         TransmitData[7:0],
                         TransmitWriteWatermarkLevel, TransmitWatermark[2:0],
                         TransmitReadData[7:0],
                         TransmitFIFOFull,
                         TransmitFIFOEmpty,
                         TransmitWriteMark, TransmitReadMark);

  // Receive FIFO ----------------------------------------------------

  // Receive FIFO Read Increment register
  // Dequeue only on a read of rxdata, decided in the APB setup phase from the same empty flag that the
  // read returns (Dout is captured at the end of the setup phase)
  flopr #(1) rxfiforincreg(PCLK, ~PRESETn,
                           ((Entry == SPI_RXDATA) & ~ReceiveFIFOEmpty & PSEL & ~PENABLE & ~PWRITE),
                           ReceiveFIFOReadInc);

  // Receive FIFO Write Increment register
  flopenr #(1) rxfifowincreg(PCLK, ~PRESETn, SCLKenable,
                             EndOfFrame & ~FrameDir, ReceiveFIFOWriteInc); // dir = Tx: no receive

  // Receive FIFO
  spi_fifo #(3, 8) rxFIFO(PCLK, SCLKenable, 1'b1, PRESETn,
                         ReceiveFIFOWriteInc, ReceiveFIFOReadInc,
                         ReceiveShiftRegEndian, ReceiveWatermark[2:0],
                         ReceiveReadWatermarkLevel,
                         ReceiveData[7:0],
                         ReceiveFIFOFull,
                         ReceiveFIFOEmpty,
                         ReceiveWriteMark, ReceiveReadMark);

  // Shift Registers --------------------------------------------------
  // Transmit shift register
  assign TransmitLoad = TransmitStart | (EndOfFrame & ~TransmitFIFOEmpty);
  assign TransmitDataReversed = {<<{TransmitReadData[7:0]}};
  assign TransmitDataEndian = Format[0] ? TransmitDataReversed : TransmitReadData[7:0];
  // fmt.dir is captured with each frame, so a fmt write for the next transfer does not change the frame in flight
  flopenr #(1) framedirreg(PCLK, ~PRESETn, TransmitLoad, FormatDir, FrameDir);
  always_ff @(posedge PCLK)
    if (~PRESETn)           TransmitReg <= 8'b0;
    else if (TransmitLoad)  TransmitReg <= TransmitDataEndian;
    else if (ShiftEdge)     TransmitReg <= {TransmitReg[6:0], TransmitReg[0]};

  assign SPIOut = TransmitReg[7];

  // If in loopback mode, receive shift register is connected directly
  // to module's output pins. Else, connected to SPIIn. There are no
  // setup/hold time issues because transmit shift register and receive
  // shift register always shift/sample on opposite edges
  assign ShiftIn = P.SPI_LOOPBACK_TEST ? SPIOut : SPIIn;

  // Receive shift register
  always_ff @(posedge PCLK)
    if (~PRESETn) begin
      ReceiveShiftReg <= 8'b0;
    end else if (SampleEdge) begin
      ReceiveShiftReg <= {ReceiveShiftReg[6:0], ShiftIn};
    end

  // Aligns received data and reverses if little-endian
  assign LeftShiftAmount = 4'h8 - FrameLength;
  assign ASR = ReceiveShiftReg << LeftShiftAmount[2:0];
  assign ASRReversed = {<<{ASR[7:0]}};
  assign ReceiveShiftRegEndian = Format[0] ? ASRReversed : ASR[7:0];

  // Interrupt logic: raise interrupt if any enabled interrupts are pending
  assign SPIIntr = |(InterruptPending & InterruptEnable);

  // Chip select logic
  assign ChipSelectInternal = InactiveState ? CSDefUsed : ~CSDefUsed;
  always_comb
    case (CSIDUsed)
      2'b00: ChipSelectAuto = {CSDefUsed[3], CSDefUsed[2], CSDefUsed[1], ChipSelectInternal[0]};
      2'b01: ChipSelectAuto = {CSDefUsed[3], CSDefUsed[2], ChipSelectInternal[1], CSDefUsed[0]};
      2'b10: ChipSelectAuto = {CSDefUsed[3], ChipSelectInternal[2], CSDefUsed[1], CSDefUsed[0]};
      2'b11: ChipSelectAuto = {ChipSelectInternal[3], CSDefUsed[2], CSDefUsed[1], CSDefUsed[0]};
    endcase
  assign SPICS = CSOffUsed ? CSDefUsed : ChipSelectAuto;

endmodule
