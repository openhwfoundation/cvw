######################################################################
# WALLY-debug-dmicdc-reset
#
# Wally-specific: the DMI clock-domain crossing (dmicdc) must survive
# a reset on only one side. TRST and the core reset are decoupled, so
# a two-way isolate-then-clear handshake has to drain in-flight
# traffic without leaving dmistat stuck at busy, inventing a response,
# or running an abstract command twice.
#
# Core-side reset cannot be initiated through Spike, so TV_SYSRESET is
# a testbench-only directive that pulses reset_ext. After a sysreset,
# Spike's DM is still live; checks use an explicit spec value.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dtm.tcl
tv_rule
# Faster TCK for the replay; does not change the system clock.
# 10 (2 clk per TCK) is enough for a steady-state DMI, but after
# a ResetCtrl clear the Update-DR to Capture-DR window (3-4 TCK
# in DMI.write) can miss RspValid and set Sticky. 20 gives margin.
dtm_tck 20
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"
set SZ [expr {3 - $ISA32}]

# dtmcs.dmistat is bits [11:10]; 3 means the DTM is busy.
set DMISTAT_MASK 0xC00
set DMISTAT_BUSY 0xC00

# --------------------------------------------------------------------
# 1) Core-only reset while the DTM is idle, then a DMI access works.
# 4) dmistat = 3 for the duration of the sequence (held reset).
# --------------------------------------------------------------------
# Activate the DM so the crossing is idle and known-good.
dmi_wr $DM_DMCONTROL 0x00000001
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001

# Hold system reset: the core-side FSM is stuck in ISOLATE, so the
# TCK side must raise Isolate and report dmistat = 3. Spike is not
# reset, so the captured Spike dtmcs is idle; the spec value is busy.
dtm_sysreset 1
dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check $DMISTAT_MASK $DMISTAT_BUSY
dtm_sysreset 0
dtm_dr 32 0
dtm_check $DMISTAT_MASK 0

# Wally's DM has been reset; Spike's has not. dmcontrol must read 0,
# then a write of dmactive must stick.
dtm_restore_dmi
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0
dmi_wr $DM_DMCONTROL 0x00000001
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001

# --------------------------------------------------------------------
# 2) Core reset with a DMI request in flight: no stuck Busy, no
#    false RspValid, and a later access still works.
# --------------------------------------------------------------------
# One raw DMI write launches the request at Update-DR. The next line
# pulses reset_ext immediately, with no capturing scan in between.
dtm_ir $IR_DMI
dmi_scan $DM_DMCONTROL 0x00000001 2
dtm_sysreset

dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check $DMISTAT_MASK 0

# The reset wiped the write in flight; dmicdc replays it on the reset
# DM, so by now it has completed and dmistat is 0 (testbench monitor
# check a confirms the write really did complete).
# A NOP scan must not present a leftover response (op = 0).
dtm_ir $IR_DMI
dmi_scan 0 0 0
dtm_check 0x3 0

dtm_restore_dmi
dmi_wr $DM_DMCONTROL 0x00000001
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001

# --------------------------------------------------------------------
# 3) TRST / dtmhardreset / Test-Logic-Reset while the DM is answering.
#    The hart is not reset, so an in-flight abstract command may
#    complete at most once. After recovery, data0 is changed to a
#    poison value; a second read of x5 must match the first (a
#    phantom command would write the poison).
# --------------------------------------------------------------------
halt_hart
abs_write 0x1005 $SZ 0x11111111

proc check_x5_stable {SZ} {
    global DM_DATA0 DM_DATA1 DM_DMSTATUS
    wait_abstract
    set _ [abs_read 0x1005 $SZ]
    dmi_wr $DM_DATA0 0xdeadbeef
    if {$SZ == 3} { dmi_wr $DM_DATA1 0 }
    dmi_rd $DM_DMSTATUS
    set _ [abs_read 0x1005 $SZ]
    tv_same $DM_DATA0
    if {$SZ == 3} { tv_same $DM_DATA1 }
}

# Launch an AAR write of a different value with a single raw DR,
# then immediately enter Test-Logic-Reset.
dmi_wr $DM_DATA0 0x22222222
if {!$ISA32} { dmi_wr $DM_DATA1 0 }
dtm_ir $IR_DMI
dmi_scan $DM_COMMAND [access_reg_cmd 0x1005 $SZ 1] 2
dtm_tlr
dtm_cdc_wait

dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check $DMISTAT_MASK 0
dtm_restore_dmi
# The DM itself was not reset; dmactive should still be on.
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0x00000001 0x00000001
check_x5_stable $SZ

# Same idea with dtmhardreset.
abs_write 0x1005 $SZ 0x11111111
dmi_wr $DM_DATA0 0x33333333
if {!$ISA32} { dmi_wr $DM_DATA1 0 }
dtm_ir $IR_DMI
dmi_scan $DM_COMMAND [access_reg_cmd 0x1005 $SZ 1] 2
dtmcs_write [expr {1 << 17}]
dtm_cdc_wait
dtm_dr 32 0
dtm_check 0xffffffff $WALLY_DTMCS
dtm_restore_dmi
dmi_wr $DM_DMCONTROL 0x00000001
check_x5_stable $SZ

# And with TRST.
abs_write 0x1005 $SZ 0x11111111
dmi_wr $DM_DATA0 0x44444444
if {!$ISA32} { dmi_wr $DM_DATA1 0 }
dtm_ir $IR_DMI
dmi_scan $DM_COMMAND [access_reg_cmd 0x1005 $SZ 1] 2
dtm_trst
dtm_ir $IR_DTMCS
dtm_dr 32 0
dtm_check 0xffffffff $WALLY_DTMCS
dtm_restore_dmi
dmi_wr $DM_DMCONTROL 0x00000001
check_x5_stable $SZ

# Confirm once more that the DM is usable.
dmi_rd $DM_DMCONTROL
tv_check $DM_DMCONTROL 0xffffffff 0x00000001

finish_test $objdump_file $SZ
