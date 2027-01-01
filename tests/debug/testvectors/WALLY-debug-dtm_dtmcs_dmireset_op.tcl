######################################################################
# WALLY-debug-dtm_dtmcs_dmireset_op
# Rule dtm_dtmcs_dmireset_op: "Writing 1 to this bit clears the
#   sticky error state and resets errinfo, but does not affect
#   outstanding DMI transactions."
# 1) Sticky error state: a read of data0 is followed at once by a
#    capture, which reports busy and makes it sticky (dmi_make_sticky).
#    Long after the read has finished, a capture still reports 3.
#    After dmireset, dtmcs reads errinfo 4 (its reset value), dmistat
#    0 and the W1 bits 0; dmi captures the read's result with op 0,
#    and Update-DR starts operations again.
# 2) Outstanding transaction: a write of dmcontrol.dmactive is
#    accepted and then held in the DTM by a core reset
#    (dmi_hold_in_reset). dmireset is written while it is held, then
#    the core reset is released. The core reset cleared dmactive, so
#    dmactive reads 1 only if the held write was still carried out.
#    Spike is not reset, so these checks use the spec values.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dtm.tcl
tv_rule
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"
dtm_ir $IR_DMI
dmi_scan $DM_DATA0 0x0d15ea5e 2
dmi_make_sticky $DM_DATA0
dtm_rti 64
dmi_scan 0 0 0
dtm_check 0x3 3
dtm_rti 1
dtmcs_write [expr {1 << 16}]
dtm_dr 32 0
dtm_check 0x1f0c00 [expr {4 << 18}]
dtm_ir $IR_DMI
dmi_scan 0 0 0
dtm_check 0x1ffffffffff [dmi_val $DM_DATA0 0x0d15ea5e 0]
dmi_scan $DM_DATA0 0x600df00d 2
dmi_scan $DM_DATA0 0 1
dmi_scan 0 0 0
dtm_check 0x1ffffffffff [dmi_val $DM_DATA0 0x600df00d 0]

dmi_hold_in_reset $DM_DMCONTROL 0x00000001 2
dtmcs_write [expr {1 << 16}]
dtm_sysreset 0
dtm_dr 32 0
dtm_check 0xc00 0
dtm_restore_dmi
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0x00000001 0x00000001
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
