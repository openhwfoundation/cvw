######################################################################
# WALLY-debug-dtm_dtmcs_dtmhardreset_op
# Rule dtm_dtmcs_dtmhardreset_op: "Writing 1 to this bit does a
#   hard reset of the DTM, causing the DTM to forget about any
#   outstanding DMI transactions, and returning all registers and
#   internal state to their reset value."
# 1) Registers: leaves the result of a dmi read of data0 in dmi and
#    writes dtmhardreset. The very next dtmcs capture must read the
#    reset value (no wait for the DMI crossing to be cleared), and dmi
#    must capture its reset value (address 0, data 0, op 0).
# 2) Sticky busy error: after dtmhardreset, dmistat and dmi.op read 0.
# 3) Outstanding transaction: a write of dmcontrol.dmactive is
#    accepted and then held in the DTM by a core reset
#    (dmi_hold_in_reset). dtmhardreset is written while it is held,
#    then the core reset is released. The core reset cleared dmactive,
#    so dmactive must still read 0: the write was forgotten. dtmcs
#    reads its reset value afterwards.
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
dmi_scan $DM_DATA0 0x8badf00d 2
dmi_scan $DM_DATA0 0 1
dtmcs_write [expr {1 << 17}]
dtm_dr 32 0
dtm_check 0xffffffff $WALLY_DTMCS
dtm_ir $IR_DMI
dmi_scan 0 0 0
dtm_check 0x1ffffffffff 0

dmi_make_sticky $DM_DATA0
dtmcs_write [expr {1 << 17}]
dtm_dr 32 0
dtm_check 0xffffffff $WALLY_DTMCS
dtm_ir $IR_DMI
dmi_scan 0 0 0
dtm_check 0x1ffffffffff 0

dtm_restore_dmi
dmi_hold_in_reset $DM_DMCONTROL 0x00000001 2
dtmcs_write [expr {1 << 17}]
dtm_sysreset 0
dtm_dr 32 0
dtm_check 0xffffffff $WALLY_DTMCS
dtm_restore_dmi
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0x00000001 0
dmi_wr $DM_DMCONTROL 0x00000001
dtm_restore_dmi
halt_hart
finish_test $objdump_file [expr {3 - $ISA32}]
