# `dmicdc`: DTM–DM clock-domain crossing

Design notes for `src/debug/dmicdc.sv`. The source keeps short comments; this file has the reasoning behind them. `dmicdc-scenarios.md` traces each reset case signal by signal.

## 1. The crossing

- **TCK → clk (request).** A launch flips `ReqToggle`. The clk side synchronizes it with `syncr`, and an edge detector turns the change into a one-cycle `DMIVALID`.
- **clk → TCK (response).** `DMIRSPVALID` flips `AckToggle` and loads `RspData`/`RspOp` on the same edge. The TCK side synchronizes it, and the edge produces a one-cycle `RspValid`.
- **Bundled data.** `ReqHold` and `RspData`/`RspOp` don't pass through synchronizers. They are held stable in their source domain while the toggle is in flight, and sampled only after the edge arrives. These paths have to be timed: their delay must be less than the synchronizer latency. On FPGAs, use `set_max_delay -datapath_only`, not a false path.
- **One access at a time.** `Busy` is high from the launch until the response reaches TCK. It is low in the `RspValid` cycle itself, so a Capture-DR in that cycle already sees the result (`dtm.sv` bypasses `DMINextReg` there).
- **Both ready signals are tied to 1.** The DM drives `DMIREADY` = 1: it accepts a request every cycle and answers the next cycle, so it ignores `DMIRSPREADY`. The crossing drives `DMIRSPREADY` = 1: it always accepts the response, and it ignores `DMIREADY`.
- **`ReqHold` has no reset.** The DM samples it only on `DMIVALID`, which can't happen before a launch has loaded it. A replay launches the value it already holds.

## 2. The reset handshake

TRST and the core reset are independent, so either side can be reset while an access is in flight. Each domain has a `dmi_reset_ctrl_half`, which walks both sides through IDLE → ISOLATE → CLEAR → POST_CLEAR → IDLE.

- **Two ways to start a sequence:**
  - **A reset** forces ISOLATE. On TCK it's `trstn`, through the asynchronous `aresetn` (IEEE 1149.1), so the core side sees the request even if TCK is stopped. On the core it's the system `reset`, through the synchronous `reset` input, like the rest of Wally. That relies on clk running while `reset` is held, which Wally's reset already requires.
  - **`DTMClear` (synchronous, TCK side only)** is a one-cycle pulse from `dtmhardreset` or entry to Test-Logic-Reset. `DTMClearHold` keeps it until the FSM accepts it (`Start && Echo == IDLE`) and leaves IDLE.
    - TRST clears `DTMClearHold`, because `aresetn` has already started the sequence. TRST isn't also a `Start`, or a second sequence would begin when it's released.
    - The core side has no synchronous start (`Start` tied to 0).
- **ISOLATE** stops new traffic on both sides before any handshake flop is cleared:
  - TCK blocks launches (`LaunchBlocked`) and responses (`RspValid`);
  - the core blocks `DMIVALID` and `AckEn`, and freezes the request edge detector.
- **CLEAR** resets the toggle path on both sides, including the two-flop synchronizers, so a leftover edge can't turn into a phantom request or a duplicated abstract command.
- **The echo path is required.** A side's FSM advances only when the other side has finished the same phase (`dmi_reset_fsm.sv`). That's what makes the handshake two-way.
- **The two FSM/echo pairs are independent,** so a TCK-side sequence and a core-side sequence can run at the same time.
- **IsoAck/ClrAck** are tied to 1: the crossing isolates and clears in one cycle. The unused `ClrAck`, `DMClrAck` and `ReqToggleClkMid` declarations are left over from before.

## 3. What each kind of reset does to an access

The two rules:
1. **An access whose Capture-DR reported not-busy is always carried out,** unless a TCK-side reset says to forget it.
2. **`Busy` is reported only for what the debugger would expect to be busy:** its own access still in progress, or a core reset it didn't cause.

### TCK-side resets forget (`TckReset`)

These are `dtmhardreset`, Test-Logic-Reset and TRST.
- **They forget the access.** The spec says `dtmhardreset` makes the DTM "forget about any outstanding DMI transactions" and return to its reset state. So nothing outstanding when they start is replayed (`~TckReset` on the `ReplayPend` set; `DTMClear` clears `ReplayPend`).
- **They aren't reported as busy.** While `TckReset` is high, `Busy = ReplayPend`, so `dmistat` reads its reset value (0) at once.
- **A new access during them is held.** If the debugger starts one, it's accepted, held in `ReqHold` and launched once the sequence is over. Only that access is reported busy, under the normal rule.
- **`TckReset` covers three spans:**
  - the pending start (`DTMClearHold`);
  - the FSM's own phases (`PhaseOut != IDLE`), which TRST also forces through `aresetn`;
  - `TckResetTail`: the IDLE cycles afterwards in which `Isolate` is still high, until the core echoes IDLE.
- **A `DTMClear` during a running TCK-side sequence** sets `DTMClearHold` for one cycle and is merged into that sequence: launches are blocked until it ends anyway, and `DTMClear` itself clears `ReplayPend`, `Sticky` and `DMINextReg`.
- **`DTMClearHold` in `LaunchBlocked` and `RspValid`** covers the cycle before the FSM leaves IDLE, so a forgotten access's response can't get through before `Isolate` rises.

### Core-initiated resets replay

A debugger, and the spec's definition of busy, treat only the scan that captured busy as ignored, and never resend the scan before it. So an access the DTM has accepted must not be dropped silently. A core-reset sequence can wipe an accepted access in three ways:

1. **It starts between that access's Capture-DR and Update-DR.** The capture said not-busy, but `Isolate` is high at Update-DR (`ReqDefer`).
2. **It clears the request while it's in flight.**
3. **It blocks a response that has already arrived.** That's why `InFlight` includes the response cycle `AckToggleTck ^ AckToggleTckPrev`.

In each case the access is kept in `ReqHold` and launched again (`Replay`) once the sequence is over, and `Busy` stays high until it completes.
- **The replay reaches a DM that has just been reset.** That's harmless for reads. A write lands on the reset DM: most writes are ignored while `dmactive` = 0, but a write that sets `dmactive` takes effect.

**Why replay rather than a sticky error.** Setting sticky busy one scan later doesn't help. OpenOCD reads that busy as "this scan was ignored, the previous one is still running", retries from the next scan, and never resends the lost one. Rocket (blocking), Hazard3 (resends after reset) and `riscv-dbg` (busy until `dtmhardreset`) all avoid reporting a lost access as done.

**`ReqDefer` always finds `ReqHold` free.** `ReqSend` requires a Capture-DR that reported not-busy, so either a TCK-side reset is running (not reported busy, and anything earlier was forgotten), or a core sequence started after that capture. Either way nothing is outstanding.

**Nothing is in flight when `Replay` fires.** CLEAR has reset both toggles and synchronizers, and no launch can happen while `ReplayPend` keeps `Busy` high. Monitor check (c) in `testbench/common/debugger.sv` checks this, so a future handshake change can't break it unnoticed.

### Why the request edge detector holds while isolated

`reqtoggleprev` is enabled by `~DMIsolate`. At the end of a core-initiated sequence:
- the TCK side stops isolating as soon as it sees the core FSM reach IDLE;
- the core still waits for the TCK echo of IDLE, a few clk cycles later.

A replay launched in that window would reach `ReqToggleClk` while the core is still isolated. If the edge detector kept tracking, it would absorb the edge, the access would be lost, and `Busy` would stay high forever. Holding it makes the edge wait until isolation ends. Edges from before the sequence can't leak out, because CLEAR resets both the synchronizer and this flop.

### Response path during a reset

- `AckEn` is gated by `~DMIsolate`, so a DM response during isolation flips nothing.
- `RspValid` is gated by `~Isolate` and `~DTMClearHold`.
- CLEAR resets `AckToggle`, `AckToggleTck` and `AckToggleTckPrev`.

`RspData`/`RspOp` hold until the next accepted `DMIRSPVALID`.

## 4. Assumptions and known limitations

- **`trstn` must reset the TCK side at power-up.** `ReplayPend`, the TCK reset FSM, `ReqToggle` and the TAP have no other reset. Without it, `ReplayPend` could power up set, and the first core-reset sequence would launch an unreset `ReqHold` at the DM. Boards with a JTAG header should combine a power-on reset into `trstn` (the Arty A7 does). Boards without one should tie `trstn` low.
- **The held payload can change under a forgotten request if clk is stopped or very slow.** During a TCK-side reset, a deferred access loads `ReqHold` while a forgotten request's toggle may still be on its way to the DM. With clk running at its normal rate, that toggle crosses within about a TCK, long before the IR and DR scans needed to start another access. But if clk is stopped, it can arrive after the new payload is loaded, so the DM runs the new access, and then the replay runs it again. Open.
- **The DMI is busy for the whole external reset.** The core-side FSM is held in ISOLATE while `reset` is asserted, and the DM itself is in reset. The spec allows resetting the DM along with the harts, but it also says `dmcontrol` should stay accessible during an external reset, which this design can't offer.
- **Replay can run an access twice.** If the DM ran it but its response was blocked by isolation, the replay runs it again on the freshly reset DM (§3).
- **`op` = 2 is not sticky.** The DM never returns it today.

## 5. Verification

| Test | Covers |
|---|---|
| `WALLY-debug-dmicdc-reset` | core-only reset, in-flight reset, TRST/`dtmhardreset`/TLR while the DM answers, `dmistat` during reset |
| `WALLY-debug-dmicdc-lostop` | core reset between Capture-DR and Update-DR (monitor check a) |
| `WALLY-debug-dmicdc-inflight` | core reset 0–12 clk after launch |
| `WALLY-debug-dmicdc-tlr-hold` | one sequence per Test-Logic-Reset entry (monitor check b) |
| `WALLY-debug-dtm_dtmcs_dtmhardreset_op`, `dmireset_op` | forget versus hold; `dmistat` = 0 right after `dtmhardreset` |

The monitor in `debugger.sv` checks three things:
- **(a)** an accepted access completes before a capture reports not-busy;
- **(b)** one sequence per trigger;
- **(c)** no `Replay` while `InFlight`.
