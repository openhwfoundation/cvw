######################################################################
# WALLY-debug-dtm_jtag_ir_reset
# Rule dtm_jtag_ir_reset: "When the TAP is reset, IR must default
#   to 00001, selecting the IDCODE instruction."
# Selects dtmcs, resets the TAP with TMS high (Test-Logic-Reset),
# then scans 32 DR bits without an IR scan: they must be Wally's
# IDCODE.
# Then the same for TRST, which "initializes the JTAG DTM
# asynchronously" (Table 18): from IR = dtmcs, and then for both TAP
# resets with TCK 5 times faster than clk and a dmi read still in
# flight. Only IR = IDCODE is checked. The spec doesn't say what a TAP
# reset does to the rest of the DTM (Wally clears it like dtmhardreset;
# that is a Wally design choice, not checked here), so afterwards the
# test only waits out the crossing and clears any sticky error.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dtm.tcl
source testvectors/lib/dtmcdc.tcl
tv_rule
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"

dtm_ir $IR_DTMCS
dtm_tlr
# OpenOCD won't drscan after Test-Logic-Reset (it marks the TAP as in
# BYPASS), so only the testbench scans. Expected: the IDCODE register,
# Wally's preset value (Spike's is 0xdeadbeef).
dtm_dr_unscanned 32 0
dtm_check 0xffffffff $WALLY_IDCODE

# TRST from IR = dtmcs
dtm_ir $IR_DTMCS
dtm_trst
dtm_dr_unscanned 32 0
dtm_check 0xffffffff $WALLY_IDCODE

# Test-Logic-Reset and TRST with a read in flight
dtm_ir $IR_DMI
dmi_scan $DM_DATA1 0x3c3c3c3c 2
dmi_scan 0 0 0
cdc_fast
foreach reset {dtm_tlr dtm_trst} {
    dtm_ir $IR_DMI
    dtm_rti 0
    dmi_scan $DM_DATA1 0 1
    $reset
    dtm_dr_unscanned 32 0
    dtm_check 0xffffffff $WALLY_IDCODE
    dtm_settle
    dtmcs_write [expr {1 << 16}]
}

cdc_normal
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
