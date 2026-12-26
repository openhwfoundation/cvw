// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// One call of the official try_step.  Returns whether the hart waits after it.

val wally_step : (bool, bool) -> bool
function wally_step(waiting, exit_wait) = {
  // A waiting hart has executed WFI in an earlier step
  hart_state =
    if waiting then HART_WAITING(WAIT_WFI, struct {
      fetch_privilege          = cur_privilege,
      fetch_trigger_reentrance = false,
      fetched_instruction      = WFI(),
      executed_instruction     = Some(WFI()),
      instbits                 = 0x10500073,
      compressed               = false,
    })
    else HART_ACTIVE();
  try_step(0, exit_wait)
}
