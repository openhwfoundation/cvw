//////////////////////////////////////////
// cvw.sv
//
// Written:  David Harris David_Harris@hmc.edu 27 January 2023
// Modified: Rose Thompson, James Stine, Naiche Whyte-Aguayo, Kevin Kim, Jordan Carlin
//
// Purpose: Package defining the cvw_t configuration structure.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2023-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Using global `define statements isn't ideal in a large SystemVerilog system because
// of the risk of `define name conflicts across different subsystems.
// Instead, CORE-V-Wally loads the appropriate configuration one time and places it in a package
// that is referenced by all Wally modules but not by other subsystems.

`ifndef CVW_T

`define CVW_T 1

package cvw;

  // Branch direction predictor selected by BPRED_TYPE
  typedef enum logic [2:0] {
    BP_TWOBIT       = 3'd0,
    BP_GSHARE       = 3'd1,
    BP_GLOBAL       = 3'd2,
    BP_GSHARE_BASIC = 3'd3,
    BP_GLOBAL_BASIC = 3'd4,
    BP_LOCAL_BASIC  = 3'd5,
    BP_STATIC       = 3'd6   // no BTB; Decode predicts JAL and backward branches taken
  } bpred_type_t;

  // Sdtrig breakpoint reentrancy (UDB SDTRIG_BREAKPOINT_REENTRANCY)
  typedef enum logic [1:0] {
    NO_REENTRANCY_SUPPORT = 2'd0,
    USE_INTERRUPT_ENABLES = 2'd1,
    USE_TCONTROL          = 2'd2
  } breakpoint_reentrancy_t;

  // Shared constants; some are unused in configurations that omit the hardware using them
  /* verilator lint_off UNUSEDPARAM */

  // Page type of a TLB entry or page table walk leaf
  localparam logic [2:0] KILOPAGE = 3'd0;
  localparam logic [2:0] MEGAPAGE = 3'd1;
  localparam logic [2:0] GIGAPAGE = 3'd2;
  localparam logic [2:0] TERAPAGE = 3'd3;
  localparam logic [2:0] PETAPAGE = 3'd4;

  // Sdtrig tdata1 types
  localparam logic [3:0] ICOUNT_TYPE    = 4'b0011;
  localparam logic [3:0] ITRIGGER_TYPE  = 4'b0100;
  localparam logic [3:0] ETRIGGER_TYPE  = 4'b0101;
  localparam logic [3:0] MCONTROL6_TYPE = 4'b0110;
  localparam logic [3:0] DISABLED_TYPE  = 4'b1111;

  // Bit positions in the one-hot cache management operation CMOp
  localparam CMO_INVAL = 0; // cbo.inval
  localparam CMO_CLEAN = 1; // cbo.clean
  localparam CMO_FLUSH = 2; // cbo.flush
  localparam CMO_ZERO  = 3; // cbo.zero

  // Bit positions in the one-hot instruction class IClass {call, return, jump, branch}
  localparam ICLASS_BRANCH = 0;
  localparam ICLASS_JUMP   = 1;
  localparam ICLASS_RETURN = 2;
  localparam ICLASS_CALL   = 3;

  // FPU postprocessor operation select PostProcSel
  localparam logic [1:0] POSTPROC_CVT = 2'b00; // conversion
  localparam logic [1:0] POSTPROC_DIV = 2'b01; // divide or square root
  localparam logic [1:0] POSTPROC_FMA = 2'b10; // fused multiply-add, add, subtract, multiply

  // FP rounding modes Frm
  localparam logic [2:0] RM_RNE = 3'b000; // round to nearest, ties to even
  localparam logic [2:0] RM_RTZ = 3'b001; // round towards zero
  localparam logic [2:0] RM_RDN = 3'b010; // round down, towards negative infinity
  localparam logic [2:0] RM_RUP = 3'b011; // round up, towards positive infinity
  localparam logic [2:0] RM_RMM = 3'b100; // round to nearest, ties to max magnitude
  localparam logic [2:0] RM_DYN = 3'b111; // dynamic: use the frm field of fcsr

  /* verilator lint_on UNUSEDPARAM */

typedef struct packed {
  int           XLEN;     // Machine width (32 or 64)
  logic         IEEE754;  // IEEE754 NaN handling (0 = use RISC-V NaN propagation instead)
  int           MISA;     // Machine Instruction Set Architecture
  int           AHBW;     // AHB bus width (usually = XLEN)
  int           RAM_LATENCY; // Latency to stress AHB
  logic         BURST_EN; // Support AHB Burst Mode

  // RISC-V Features
  logic         ZICSR_SUPPORTED;
  logic         ZIFENCEI_SUPPORTED;
  logic [11:0]  COUNTERS;
  logic         ZICNTR_SUPPORTED;
  logic         ZIHPM_SUPPORTED;
  logic         ZFH_SUPPORTED;
  logic         ZFA_SUPPORTED;
  logic         SSTC_SUPPORTED;
  logic         VIRTMEM_SUPPORTED;
  logic         SVPBMT_SUPPORTED;
  logic         SVNAPOT_SUPPORTED;
  logic         SVINVAL_SUPPORTED;
  logic         SVADU_SUPPORTED;
  logic         SV32_SUPPORTED;
  logic         SV39_SUPPORTED;
  logic         SV48_SUPPORTED;
  logic         SV57_SUPPORTED;
  logic         VECTORED_INTERRUPTS_SUPPORTED;
  logic         BIGENDIAN_SUPPORTED;
  logic         ZMMUL_SUPPORTED;
  logic         ZICBOM_SUPPORTED;
  logic         ZICBOZ_SUPPORTED;
  logic         ZICBOP_SUPPORTED;
  logic         ZICCLSM_SUPPORTED;
  logic         ZICOND_SUPPORTED;
  logic         ZAAMO_SUPPORTED;
  logic         ZALRSC_SUPPORTED;

  // Microarchitectural Features
  logic         BUS_SUPPORTED;
  logic         DCACHE_SUPPORTED;
  logic         ICACHE_SUPPORTED;

  // TLB configuration.  Entries should be a power of 2
  int           ITLB_ENTRIES;
  int           DTLB_ENTRIES;

  // Cache configuration.  Sizes should be a power of two
  // typical configuration 4 ways, 4096 bytes per way, 256 bit or more lines
  int           DCACHE_NUMWAYS;
  int           DCACHE_WAYSIZEINBYTES;
  int           DCACHE_LINELENINBITS;
  int           ICACHE_NUMWAYS;
  int           ICACHE_WAYSIZEINBYTES;
  int           ICACHE_LINELENINBITS;
  int           CACHE_SRAMLEN;

  // Integer Divider Configuration
  // IDIV_BITSPERCYCLE must be 1, 2, or 4
  int           IDIV_BITSPERCYCLE;
  logic         IDIV_ON_FPU;

  // Legal number of PMP entries are 0, 16, or 64
  int           PMP_ENTRIES;
  int           PMP_G; // grain

  // Address space
  logic [63:0]  RESET_VECTOR;

  // WFI Timeout Wait
  int           WFI_TIMEOUT_BIT;

  // Peripheral Addresses
  // Peripheral memory space extends from BASE to BASE+RANGE
  // Range should be a thermometer code with 0's in the upper bits and 1s in the lower bits
  logic         DTIM_SUPPORTED;
  logic [63:0]  DTIM_BASE;
  logic [63:0]  DTIM_RANGE;
  logic         IROM_SUPPORTED;
  logic [63:0]  IROM_BASE;
  logic [63:0]  IROM_RANGE;
  logic         BOOTROM_SUPPORTED;
  logic [63:0]  BOOTROM_BASE;
  logic [63:0]  BOOTROM_RANGE;
  logic         BOOTROM_PRELOAD;
  logic         UNCORE_RAM_SUPPORTED;
  logic [63:0]  UNCORE_RAM_BASE;
  logic [63:0]  UNCORE_RAM_RANGE;
  logic         UNCORE_RAM_PRELOAD;
  logic         EXT_MEM_SUPPORTED;
  logic [63:0]  EXT_MEM_BASE;
  logic [63:0]  EXT_MEM_RANGE;
  logic         EXT_IO_SUPPORTED;   // I/O window inside EXT_MEM: not cacheable, not idempotent
  logic [63:0]  EXT_IO_BASE;
  logic [63:0]  EXT_IO_RANGE;
  logic         CLINT_SUPPORTED;
  logic [63:0]  CLINT_BASE;
  logic [63:0]  CLINT_RANGE;
  logic         GPIO_SUPPORTED;
  logic [63:0]  GPIO_BASE;
  logic [63:0]  GPIO_RANGE;
  logic         UART_SUPPORTED;
  logic [63:0]  UART_BASE;
  logic [63:0]  UART_RANGE;
  logic         PLIC_SUPPORTED;
  logic [63:0]  PLIC_BASE;
  logic [63:0]  PLIC_RANGE;
  logic         SDC_SUPPORTED;
  logic [63:0]  SDC_BASE;
  logic [63:0]  SDC_RANGE;
  logic         SPI_SUPPORTED;
  logic [63:0]  SPI_BASE;
  logic [63:0]  SPI_RANGE;
  logic         PWM_SUPPORTED;
  logic [63:0]  PWM_BASE;
  logic [63:0]  PWM_RANGE;

  // Test modes

  // Tie GPIO outputs back to inputs
  logic         GPIO_LOOPBACK_TEST;
  logic         SPI_LOOPBACK_TEST;

  // Hardware configuration
  int           UART_PRESCALE;
  int           PWM_WIDTH;

  // Interrupt configuration
  int           PLIC_NUM_SRC;
  logic         PLIC_NUM_SRC_LT_32;
  int           PLIC_GPIO_ID;
  int           PLIC_UART_ID;
  int           PLIC_SPI_ID;
  int           PLIC_SDC_ID;
  int           PLIC_PWM_ID;

  logic         BPRED_SUPPORTED;
  bpred_type_t  BPRED_TYPE;
  int           BPRED_NUM_LHR;
  int           BPRED_SIZE;
  int           BTB_SIZE;
  int           RAS_SIZE;
  logic         INSTR_CLASS_PRED; // is class predictor enabled

  // FPU division architecture
  int           RADIX;
  int           DIVCOPIES;

  // bit manipulation
  logic         ZBA_SUPPORTED;
  logic         ZBB_SUPPORTED;
  logic         ZBC_SUPPORTED;
  logic         ZBS_SUPPORTED;

  // compressed
  logic         ZCA_SUPPORTED;
  logic         ZCB_SUPPORTED;
  logic         ZCD_SUPPORTED;
  logic         ZCF_SUPPORTED;

  // Cryptography
  logic         ZBKB_SUPPORTED;
  logic         ZBKC_SUPPORTED;
  logic         ZBKX_SUPPORTED;
  logic         ZKND_SUPPORTED;
  logic         ZKNE_SUPPORTED;
  logic         ZKNH_SUPPORTED;
  logic         ZKN_SUPPORTED;

  // Memory synthesis configuration
  logic         USE_SRAM;
  logic         LATCH_BASED_REGISTERFILE;

  // constants defining different privilege modes
  // defined in Table 1.1 of the privileged spec
  logic [1:0]   M_MODE;
  logic [1:0]   S_MODE;
  logic [1:0]   U_MODE;

  // Virtual Memory Constants
  int           VPN_SEGMENT_BITS;
  int           VPN_BITS;
  int           PPN_BITS;
  int           PA_BITS;
  int           SVMODE_BITS;
  int           ASID_BASE;
  int           ASID_BITS;

  // constants to check SATP_MODE against
  // defined in Table 4.3 of the privileged spec
  logic [3:0]   NO_TRANSLATE;
  logic [3:0]   SV32;
  logic [3:0]   SV39;
  logic [3:0]   SV48;
  logic [3:0]   SV57;

  // supported extensions and privilege modes
  logic         A_SUPPORTED;
  logic         B_SUPPORTED;
  logic         C_SUPPORTED;
  logic         D_SUPPORTED;
  logic         E_SUPPORTED;
  logic         F_SUPPORTED;
  logic         I_SUPPORTED;
  logic         M_SUPPORTED;
  logic         Q_SUPPORTED;
  logic         S_SUPPORTED;
  logic         U_SUPPORTED;

  // logarithm of XLEN, used for number of index bits to select
  int           LOG_XLEN;

  // Number of 64 bit PMP Configuration Register entries (or pairs of 32 bit entries)
  int           PMPCFG_ENTRIES;

  // Floating point constants for Quad, Double, Single, and Half precisions
  int           Q_LEN;
  int           Q_NE;
  int           Q_NF;
  int           Q_BIAS;
  logic [1:0]   Q_FMT;
  int           D_LEN;
  int           D_NE;
  int           D_NF;
  int           D_BIAS;
  logic [1:0]   D_FMT;
  int           S_LEN;
  int           S_NE;
  int           S_NF;
  int           S_BIAS;
  logic [1:0]   S_FMT;
  int           H_LEN;
  int           H_NE;
  int           H_NF;
  int           H_BIAS;
  logic [1:0]   H_FMT;

  // Floating point length FLEN and number of exponent (NE) and fraction (NF) bits
  int           FLEN;
  int           LOGFLEN;
  int           NE;
  int           NF;
  logic [1:0]   FMT;
  int           BIAS;

  // Floating point constants needed for FPU parameterization
  int           FPSIZES;
  int           FMTBITS;
  int           LEN1;
  int           NE1;
  int           NF1;
  logic [1:0]   FMT1;
  int           BIAS1;
  int           LEN2;
  int           NE2;
  int           NF2;
  logic [1:0]   FMT2;
  int           BIAS2;

  // largest length in IEU/FPU
  int           CVTLEN;
  int           LLEN;
  int           LOGCVTLEN;
  int           NORMSHIFTSZ;
  int           LOGNORMSHIFTSZ;
  int           FMALEN;

  // division constants
  int           LOGR;
  int           RK;
  int           FPDUR;
  int           DURLEN;
  int           DIVb;
  int           DIVBLEN;
  // integer division/remainder constants
  int           INTDIVb;

  // Sdtrig: names follow the UDB SDTRIG_* parameters without the prefix
  logic                        SDTRIG_SUPPORTED;
  int                          NUM_TRIGGERS;
  logic [15:0]                 ACTION_LEGAL_VALUES;
  breakpoint_reentrancy_t      BREAKPOINT_REENTRANCY;
  int                          MAX_CHAIN_LENGTH;
  logic                        M_WRITABLE;
  logic                        S_WRITABLE;
  logic                        U_WRITABLE;
  logic                        VS_WRITABLE;
  logic                        VU_WRITABLE;
  logic [63:0]                 ICOUNT_SUPPORTED_TRIGGERS;
  logic                        ICOUNT_COUNT_HARDWIRED_1;
  int                          ICOUNT_COUNT_WIDTH;
  logic                        ICOUNT_SELF_WRITE_SETS_PENDING;
  logic [63:0]                 ITRIGGER_SUPPORTED_TRIGGERS;
  logic [63:0]                 ITRIGGER_SUPPORTED_INTERRUPTS;
  logic [63:0]                 ETRIGGER_SUPPORTED_TRIGGERS;
  logic [63:0]                 ETRIGGER_SUPPORTED_EXCEPTIONS;
  logic [63:0]                 MCONTROL6_SUPPORTED_TRIGGERS;
  logic                        MCONTROL6_EXECUTE_WRITABLE;
  logic                        MCONTROL6_LOAD_WRITABLE;
  logic                        MCONTROL6_STORE_WRITABLE;
  logic                        MCONTROL6_SELECT_WRITABLE;
  int                          MCONTROL6_MASKMAX6;
  logic [15:0]                 MCONTROL6_MATCH_LEGAL_VALUES;
  logic [7:0]                  MCONTROL6_SIZE_LEGAL_VALUES;
  logic                        TEXTRA_MHSELECT_MCONTEXT_MATCH;
  logic                        TEXTRA_MHSELECT_VMID_MATCH;
  int                          TEXTRA_MHVALUE_LEN;
  logic                        TEXTRA_SBYTEMASK_WRITABLE;
  logic                        TEXTRA_SSELECT_ASID_MATCH;
  logic                        TEXTRA_SSELECT_SCONTEXT_MATCH;
  int                          TEXTRA_SVALUE_LEN;
  logic                        TDATA2_IMPLEMENTED;
  logic                        TDATA3_IMPLEMENTED;
  logic                        TCONTROL_IMPLEMENTED;
  logic                        MCONTEXT_IMPLEMENTED;
  logic                        SCONTEXT_IMPLEMENTED;
  logic                        HCONTEXT_IMPLEMENTED;
  int                          DBG_SCONTEXT_WIDTH;
  int                          DBG_HCONTEXT_WIDTH;

} cvw_t;

endpackage

`endif
