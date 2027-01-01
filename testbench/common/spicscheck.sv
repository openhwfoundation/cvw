///////////////////////////////////////////
// spicscheck.sv
//
// Purpose: Check that the SPI chip selects do not change while a frame is being sent, which software cannot see
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module spicscheck(
  input logic       PCLK, PRESETn,
  input logic       Transmitting,
  input logic [3:0] SPICS
);

  logic       TransmittingD;
  logic [3:0] SPICSD;

  always_ff @(posedge PCLK) begin
    TransmittingD <= Transmitting & PRESETn;
    SPICSD        <= SPICS;
    if (PRESETn & Transmitting & TransmittingD & (SPICS != SPICSD)) begin
      $display("Error: SPI chip selects changed from %b to %b during a frame at %0t", SPICSD, SPICS, $time);
      $fatal(1);
    end
  end
endmodule

bind spi_apb spicscheck spicscheck(.PCLK, .PRESETn, .Transmitting, .SPICS);
