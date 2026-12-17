######################################################################
# WALLY-debug-dm_access_memory_optional
# Rule dm_access_memory_optional: "Debug Modules may optionally
# implement this command and may support read and write access to
# memory locations when the selected hart is running or halted."
#
# Wally does not implement Access Memory (cmdtype 2): a 32-bit read
# gives cmderr=2.
######################################################################
log_output "${BUILD_DIR}/log/${TEST_NAME}.log"
debug_level 3
init
poll off
source testvectors/lib/rules.tcl
source testvectors/lib/dmabs.tcl
tv_rule
set objdump_file "${BUILD_DIR}/${TEST_NAME}.elf.objdump"

halt_hart
set a [get_address $objdump_file fpr_init]
# Put the address in data1, which is arg1 on RV32, so Spike's access has a
# valid address. With address 0, Spike faults (cmderr 3), and on RV32 its
# fault path leaves s1 corrupted, which broke the signature. Wally doesn't
# support Access Memory, so it reports cmderr 2 either way.
dmi_wr $DM_DATA1 [expr {$a & 0xffffffff}]
cmd_wait [expr {(2 << 24) | (2 << 20)}]
# Spec: "Debug Modules may optionally implement this command", and an
# unsupported command gives cmderr 2. Wally does not implement it;
# Spike does.
check_cmderr 2

clear_cmderr
finish_test $objdump_file $XSZ
