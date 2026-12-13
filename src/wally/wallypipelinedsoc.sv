///////////////////////////////////////////
// wallypipelinedsoc.sv
//
// Written:  David Harris David_Harris@hmc.edu 6 November 2020
// Modified: Rose Thompson, Jacob Pease, Ben Bracker, Naiche Whyte-Aguayo
//
// Purpose: System on chip: core and uncore.
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2020-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module wallypipelinedsoc import cvw::*; #(parameter cvw_t P) (
  input  logic                 clk,
  input  logic                 reset_ext,       // external asynchronous reset pin
  output logic                 reset,           // reset synchronized to clk to prevent races on release
  // AHB Interface
  input  logic [P.AHBW-1:0]    HRDATAEXT,
  input  logic                 HREADYEXT, HRESPEXT,
  output logic                 HSELEXT,
  // fpga debug signals
  input  logic                 ExternalStall,
  // outputs to external memory, shared with uncore memory
  output logic                 HCLK, HRESETn,
  output logic [P.PA_BITS-1:0] HADDR,
  output logic [P.AHBW-1:0]    HWDATA,
  output logic [P.XLEN/8-1:0]  HWSTRB,
  output logic                 HWRITE,
  output logic [2:0]           HSIZE,
  output logic [2:0]           HBURST,
  output logic [3:0]           HPROT,
  output logic [1:0]           HTRANS,
  output logic                 HMASTLOCK,
  output logic                 HREADY,
  // I/O Interface
  input  logic                 TIMECLK,         // optional for CLINT MTIME counter
  input  logic [31:0]          GPIOIN,          // inputs from GPIO
  output logic [31:0]          GPIOOUT,         // output values for GPIO
  output logic [31:0]          GPIOEN,          // output enables for GPIO
  input  logic                 UARTSin,         // UART serial data input
  output logic                 UARTSout,        // UART serial data output
  input  logic                 SPIIn,           // SPI pins in
  output logic                 SPIOut,          // SPI pins out
  output logic [3:0]           SPICS,           // SPI chip select pins
  output logic                 SPICLK,          // SPI clock
  input  logic                 SDCIn,           // SDC DATA[0]     to     SPI DI
  output logic                 SDCCmd,          // SDC CMD         from   SPI DO
  output logic [3:0]           SDCCS,           // SDC Card Detect from   SPI CS
  output logic                 SDCCLK,          // SDC Clock       from   SPI Clock
  output logic [3:0]           PWMGPIO          // PWM GPIO output
);

  // Uncore signals
  logic [P.AHBW-1:0]          HRDATA;            // from AHB mux in uncore
  logic                       HRESP;             // response from AHB
  logic                       MTimerInt, MSwInt; // timer and software interrupts from CLINT
  logic [63:0]                MTIME_CLINT;       // from CLINT to CSRs
  logic                       MExtInt, SExtInt;  // from PLIC
  logic                       ESValid;           // Entropy Source (ES) has a word
  logic [15:0]                ESBits;            // the word from ES
  logic                       ESBist, ESDead;    // ES self-testing / broken
  logic                       ESReady;           // seed slot can accept a word from the ES

  // synchronize reset to SOC clock domain
  synchronizer resetsync(.clk, .d(reset_ext), .q(reset));

  // instantiate processor and internal memories
  wallypipelinedcore #(P) core(.clk, .reset,
    .MTimerInt, .MExtInt, .SExtInt, .MSwInt, .MTIME_CLINT,
    .HRDATA, .HREADY, .HRESP, .HCLK, .HRESETn, .HADDR, .HWDATA, .HWSTRB,
    .HWRITE, .HSIZE, .HBURST, .HPROT, .HTRANS, .HMASTLOCK, .ExternalStall,
    .ESValid, .ESBist, .ESBits, .ESDead, .ESReady
  );

  // instantiate entropy source if Zkr is supported
  if (P.ZKR_SUPPORTED) begin : entropysrcgen
    entropysrc entropysrc(.clk, .reset, .ESReady, .ESValid, .ESBits, .ESBist, .ESDead);
  end else begin
    assign {ESValid, ESBist, ESBits, ESDead} = '0;
  end

  // instantiate uncore if a bus interface exists
  if (P.BUS_SUPPORTED) begin : uncoregen
    uncore #(P) uncore(.HCLK, .HRESETn, .TIMECLK,
      .HADDR, .HWDATA, .HWSTRB, .HWRITE, .HSIZE, .HBURST, .HPROT, .HTRANS, .HMASTLOCK, .HRDATAEXT,
      .HREADYEXT, .HRESPEXT, .HRDATA, .HREADY, .HRESP, .HSELEXT,
      .MTimerInt, .MSwInt, .MExtInt, .SExtInt, .GPIOIN, .GPIOOUT, .GPIOEN, .UARTSin,
      .UARTSout, .MTIME_CLINT, .SPIIn, .SPIOut, .SPICS, .SPICLK, .SDCIn, .SDCCmd, .SDCCS, .SDCCLK, .PWMGPIO);
  end else begin
    assign {HRDATA, HREADY, HRESP, HSELEXT, MTimerInt, MSwInt, MExtInt, SExtInt,
            MTIME_CLINT, GPIOOUT, GPIOEN, UARTSout, SPIOut, SPICS, SPICLK, SDCCmd, SDCCS, SDCCLK, PWMGPIO} = '0;
  end

endmodule
