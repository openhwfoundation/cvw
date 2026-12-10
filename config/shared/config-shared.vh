//max function
`define max(a,b) (((a) > (b)) ? (a) : (b))

// constants defining different privilege modes
// defined in Table 1.1 of the privileged spec
localparam M_MODE  = (2'b11);
localparam S_MODE  = (2'b01);
localparam U_MODE  = (2'b00);

// Virtual Memory Constants
localparam VIRTMEM_SUPPORTED = (SV32_SUPPORTED | SV39_SUPPORTED);
localparam VPN_SEGMENT_BITS = (XLEN == 32 ? 32'd10 : 32'd9);
localparam VPN_BITS = (SV57_SUPPORTED ? (5*VPN_SEGMENT_BITS) :
                       SV48_SUPPORTED ? (4*VPN_SEGMENT_BITS) :
                       SV39_SUPPORTED ? (3*VPN_SEGMENT_BITS) :
                                        (2*VPN_SEGMENT_BITS));
localparam PPN_BITS    = (XLEN==32 ? 32'd22 : 32'd44);
localparam PA_BITS     = (XLEN==32 ? 32'd34 : 32'd56);
localparam SVMODE_BITS = (XLEN==32 ? 32'd1  : 32'd4);
localparam ASID_BASE   = (XLEN==32 ? 32'd22 : 32'd44);
localparam ASID_BITS   = (XLEN==32 ? 32'd9  : 32'd16);

// constants to check SATP_MODE against
// defined in Table 4.3 of the privileged spec
localparam NO_TRANSLATE = 4'd0;
localparam SV32 = 4'd1;
localparam SV39 = 4'd8;
localparam SV48 = 4'd9;
localparam SV57 = 4'd10;

// macros to define supported modes
localparam logic I_SUPPORTED = (!E_SUPPORTED);
localparam logic A_SUPPORTED = (ZAAMO_SUPPORTED & ZALRSC_SUPPORTED);
localparam logic B_SUPPORTED = ((ZBA_SUPPORTED & ZBB_SUPPORTED & ZBS_SUPPORTED));
localparam logic C_SUPPORTED = ZCA_SUPPORTED & (D_SUPPORTED ? ZCD_SUPPORTED : 1) & (F_SUPPORTED ? ((XLEN == 32) ? ZCF_SUPPORTED : 1) : 1);
localparam logic ZKN_SUPPORTED = (ZBKB_SUPPORTED & ZBKC_SUPPORTED & ZBKX_SUPPORTED & ZKND_SUPPORTED & ZKNE_SUPPORTED & ZKNH_SUPPORTED);
localparam logic V_SUPPORTED = ZVE64D_SUPPORTED & (VLEN >= 32'd128);   // V requires Zve64d and Zvl128b

// Configure MISA based on supported extensions
localparam MISA = {6'b0, 4'b0, V_SUPPORTED, U_SUPPORTED, 1'b0, S_SUPPORTED, 1'b0, Q_SUPPORTED, 3'b0, M_SUPPORTED, 3'b0, I_SUPPORTED, 2'b0,
                   F_SUPPORTED, E_SUPPORTED, D_SUPPORTED, C_SUPPORTED, B_SUPPORTED, A_SUPPORTED};

// logarithm of XLEN, used for number of index bits to select
localparam LOG_XLEN = (XLEN == 32 ? 32'd5 : 32'd6);

// Number of 64 bit PMP Configuration Register entries (or pairs of 32 bit entries)
localparam PMPCFG_ENTRIES = (PMP_ENTRIES/32'd8);

// Floating point register width FLEN (longest supported format); the FPU derives its other constants in fpu-config-shared.vh
localparam FLEN = Q_SUPPORTED ? 32'd128 : D_SUPPORTED ? 32'd64 : 32'd32;
localparam LLEN = `max($unsigned(FLEN), $unsigned(XLEN));

// Vector floating point support
localparam logic VF_SUPPORTED = ZVE32F_SUPPORTED | ZVE64F_SUPPORTED;

// *** change 64 to the max vector element length
localparam VPU_LSU_EU = 32'd1;  // exactly one vector LSU interface; not user configurable
localparam VPU_EU = VPU_INT_EU + VPU_FP_EU + VPU_LSU_EU;  // *** change the name to VPU_EU
// vector unit constants
localparam ELEN = (ZVE64X_SUPPORTED | ZVE64F_SUPPORTED | ZVE64D_SUPPORTED) ? 32'd64 : 32'd32;
localparam VPU_LSU_BLEN = ELEN * VPU_LSU_LANES;
localparam VPU_INT_BLEN = ELEN * VPU_INT_LANES;
localparam VPU_INT_NO_MUL_BLEN = ELEN * VPU_INT_NO_MUL_LANES;
localparam VPU_FP_BLEN = ELEN * VPU_FP_LANES;
localparam VPU_INT_MAX_BEATS = VLEN/VPU_INT_BLEN;
localparam VPU_BLEN = VPU_INT_BLEN;    // VRF bank width, shared by all EU types *** should be across int and float
localparam VPU_BANKS = VLEN/VPU_BLEN;  // VRF banks
localparam VPU_QUEUESIZE = VPU_EU * 4;
localparam VPU_QUEUEDEPTH = $clog2(VPU_QUEUESIZE);
