######################################################################
# WALLY-debug-csr-read-sweep
#
# Regression test for abstract-command CSR reads (Access Register,
# regno 0x0000-0x0fff): reads every CSR that both Wally's debug64 /
# debug32 configuration and Spike implement, and checks that each read
# succeeds (cmderr = 0) and returns Spike's value.
#
# The program gives the writable CSRs distinct values first (see
# WALLY-debug-csr-read-sweep.S). A few CSRs legitimately read
# differently on Wally and Spike; those are checked with a mask, or
# for cmderr only.
#
# Not read: CSRs only one side implements (Wally: hpmcounter3-31,
# stimecmp; Spike: scontext, mcontext, tdata3, dscratch0/1 and PMP
# entries 16-63). CSRs neither implements aren't read either; their
# cmderr is covered by WALLY-debug-dm_access_register_nonexistent_reg.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dmabs.tcl
source testvectors/lib/dtm.tcl
tv_rule
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"

# Over 600 DMI accesses with the hart halted: run TCK 4 times slower
# than clk (as the dmicdc tests do), so the test ends well before the
# testbench watchdog, which ends a test whose PC hasn't moved for
# 1M cycles.
dtm_tck 20

proc range {a b} {
    set l {}
    for {set i $a} {$i <= $b} {incr i} { lappend l $i }
    return $l
}

# CSRs that read the same on Wally and Spike
set exact [concat \
    {0x001 0x002 0x003} \
    {0x100 0x104 0x105 0x106 0x10a 0x140 0x141 0x142 0x143 0x144 0x180} \
    {0x300 0x301 0x302 0x303 0x304 0x305 0x306 0x30a} \
    [range 0x323 0x33f] {0x340 0x341 0x342 0x343} \
    [range 0x3b0 0x3bf] \
    {0x7a0 0x7a2 0x7b0 0x7b1} \
    {0xb00} [range 0xb02 0xb1f] {0xc00 0xc02} \
    {0xf14 0xf15}]
if {$ISA32} {
    # pmpcfg0-3 for 16 entries; the high halves of mstatus, menvcfg
    # and the counters
    set exact [concat $exact [range 0x3a0 0x3a3] {0x310 0x31a} \
        {0xb80} [range 0xb82 0xb9f] {0xc80 0xc81 0xc82}]
} else {
    # pmpcfg0 and pmpcfg2 for 16 entries
    set exact [concat $exact {0x3a0 0x3a2}]
}

# CSRs that differ in some bits: {csr mask}, where mask selects the
# bits compared
#   mcountinhibit (0x320): WARL; Spike keeps only CY and IR
#   mip (0x344):           Spike has MTIP pending
#   tdata1 (0x7a1):        type (the top 4 bits) is 15 on Spike, 0 on Wally
set msb [expr {$ISA32 ? 31 : 63}]
set masked [list \
    [list 0x320 0x5] \
    [list 0x344 [expr {~0x80}]] \
    [list 0x7a1 [expr {(1 << ($msb - 3)) - 1}]]]

# CSRs checked for cmderr only: time (0xc01) runs with the wall clock;
# tinfo (0x7a4), mvendorid, marchid and mimpid (0xf11-0xf13) are
# implementation-specific
set cmderr_only {0xc01 0x7a4 0xf11 0xf12 0xf13}

# Read csr with an XLEN-wide Access Register command; check cmderr = 0
# and the mask bits of the value (data0, and data1 on RV64) against
# Spike. A half of the value with no mask bits isn't read.
proc read_csr {csr mask} {
    global XSZ DM_DATA0 DM_DATA1
    cmd_wait [access_reg_cmd $csr $XSZ 0]
    check_cmderr 0
    set lo [expr {$mask & 0xffffffff}]
    set hi [expr {($mask >> 32) & 0xffffffff}]
    if {$lo != 0} {
        dmi_rd $DM_DATA0
        tv_check $DM_DATA0 $lo
    }
    if {$XSZ == 3 && $hi != 0} {
        dmi_rd $DM_DATA1
        tv_check $DM_DATA1 $hi
    }
}

halt_hart
foreach csr $exact { read_csr $csr -1 }
foreach m $masked { read_csr [lindex $m 0] [lindex $m 1] }
foreach csr $cmderr_only { read_csr $csr 0 }
finish_test $objdump_file $XSZ
