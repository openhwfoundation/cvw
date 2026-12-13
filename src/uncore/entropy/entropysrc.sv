///////////////////////////////////////////
// entropysrc.sv
//
// Written: Sisi Wang siswang@hmc.edu 20 Nov 2026
// Modified:
//
// Purpose: Entropy Source Wrapper Module
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Licensed under the Solderpad Hardware License v 2.1 (the “License”); you may not use this file
// except in compliance with the License, or, at your option, the Apache License version 2.0. You
// may obtain a copy of the License at
//
// https://solderpad.org/licenses/SHL-2.1/
//
// Unless required by applicable law or agreed to in writing, any work distributed under the
// License is distributed on an “AS IS” BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND,
// either express or implied. See the License for the specific language governing permissions
// and limitations under the License.
///////////////////////////////////////////

module entropysrc (
    input logic         clk, reset,
    input logic         ESReady,             // seed slot can accept a word
    output logic        ESValid,             // source has a word; a word moves when ESValid & ESReady
    output logic [15:0] ESBits,              // the word
    output logic        ESBist, ESDead       // source self-testing
);

    entropystub entropystub(
        .clk, .reset, .ESReady, .ESValid, .ESBits, .ESBist, .ESDead
    );

endmodule
