# `dmicdc` reset and replay: scenario walkthrough

This walks through how the DTM/DMI crossing in Wally handles each reset scenario, in signal order, with the code that does each step.

- **Line numbers** refer to the version of the files this document was written against. They will drift as the files change; the signal names are the stable reference. `dmicdc.md` has the design rationale.
- **Files:**
  - `src/debug/dmicdc.sv`: the crossing, replay, and `Busy`.
  - `src/debug/dtm.sv`: `ReqSend`, `DTMClear`, `Sticky`, `DMINextReg`, `dmistat`.
  - `src/debug/dmi_reset_ctrl_half.sv`, `dmi_reset_fsm.sv`, `echo.sv`, `sync2.sv`: the four-phase isolate/clear handshake.
  - `src/debug/syncr.sv`: the toggle synchronizers.

Notation:
- `dmicdc:NNN` and `dtm:NNN` are line numbers in those files.
- "edge" means a rising TCK edge unless it says clk.
- Cycle counts are approximate. The synchronizer latencies are 2 flops for `syncr`, and 3–4 cycles for `sync2` (2 flops plus a stability check).

---

## 0. Background: the reset handshake

Each clock domain has a `dmi_reset_ctrl_half` instance:
- `tckrst` on TCK, whose asynchronous `aresetn` is `trstn` (its synchronous `reset` is 0);
- `dmrst` on clk, whose synchronous `reset` is the system `reset` (its `aresetn` is 1).

Each instance contains two parts:
- **An FSM (`dmi_reset_fsm`)** that runs sequences this side starts: IDLE 00 → ISOLATE 01 → CLEAR 11 → POST_CLEAR 10 → IDLE. It advances only when the other side echoes the same phase.
  - It leaves IDLE on `Start && Echo == IDLE`.
  - It is forced into ISOLATE while its `aresetn` (asynchronous) or `reset` (synchronous) is asserted.
- **An echo (`echo`)** that follows the other side's FSM phase (through `sync2`) and sends it back.

The outputs combine both parts (`dmi_reset_ctrl_half.sv:27-28`):

```systemverilog
assign Isolate = FsmIsolate | EchoIsolate;
assign Clear   = FsmClear   | EchoClear;
```

So `Isolate` on a side is high when that side is running its own sequence, or echoing a sequence the other side started. The two FSM/echo pairs (TCK FSM with clk echo, clk FSM with TCK echo) are independent, so a TCK-side sequence and a core-side sequence can run at the same time.

When an FSM returns to IDLE, it keeps `Isolate` high until the other side's echo is back at IDLE (`dmi_reset_fsm.sv:69`, `Isolate = (Echo != IDLE)`). One consequence matters later:
- **At the end of a sequence the core started,** the TCK side stops isolating as soon as it sees the core FSM reach IDLE.
- **The core side stays isolated a few clk cycles longer,** until it sees the TCK echo reach IDLE.

What each phase does to the crossing:

| Phase | TCK side | clk side |
|---|---|---|
| ISOLATE | `Isolate` blocks launches (`LaunchBlocked`) and drops responses (`RspValid`) | `DMIsolate` blocks `DMIVALID` and `AckEn`, and freezes `ReqToggleClkPrev` |
| CLEAR | `Clear` resets `ReqToggle` (`dmicdc:167`), `acksync` and `AckToggleTckPrev` (`dmicdc:190-191`) | `DMClear` resets `reqsync`, `ReqToggleClkPrev` and `AckToggle` (`dmicdc:168, 172, 185`) |
| POST_CLEAR | still isolated | still isolated |

`ReqHold` (`dmicdc:163`) and `RspData`/`RspOp` (`dmicdc:186`) are never reset. They're bundled data, sampled only after a toggle edge.

---

## 1. Signal reference

### Transaction state (TCK side)

| Signal | Code | Meaning |
|---|---|---|
| `ReqSend` | `dtm:148` `UpdateDMI & ~Sticky & (op is RD or WR)` | The debugger's Update-DR hands over an access that must be carried out (its Capture-DR reported not-busy, or `Sticky` would be set) |
| `ReqHold` | `dmicdc:163` loaded on `ReqNew \| ReqDefer` | `{addr, data, op}` of the current access; drives `DMIADDR`/`DMIDATA`/`DMIOP` |
| `ReqToggle` | `dmicdc:167` flips on `ReqLaunch`, reset by `Clear` | The request edge sent to clk |
| `AckToggleTck` | `dmicdc:190` `syncr` of `AckToggle`, reset by `Clear` | The response edge received from clk |
| `AckToggleTckPrev` | `dmicdc:191` | `AckToggleTck` delayed one TCK; detects the response edge |
| in flight | `ReqToggle ^ AckToggleTck` | Launched, response not back yet |
| response cycle | `AckToggleTck ^ AckToggleTckPrev` | The one TCK cycle in which the response arrives |
| `InFlight` | `dmicdc:141` in flight `\|` response cycle | Wider than in flight: also covers a response arriving in the cycle `Isolate` rises |
| `ReplayPend` | `dmicdc:153-156` | An access is held in `ReqHold` waiting for launch |
| `Outstanding` | `dmicdc:142` `ReplayPend \|` in flight | Accepted, not completed |

### Reset state (TCK side)

| Signal | Code | Meaning |
|---|---|---|
| `DTMHardReset` | `dtm:154` `UpdateDTMCS & dtmcs[17]` | The debugger wrote `dtmhardreset` = 1 (one TCK cycle) |
| `DTMClear` | `dtm:161` `DTMHardReset \| (~resetn & ResetnQ)` | One-cycle TCK-side reset request: `dtmhardreset`, or entry to Test-Logic-Reset |
| `DTMClearHold` | `dmicdc:96-99` | `DTMClear` held until the TCK FSM leaves IDLE; drives `tckrst.Start` |
| `PhaseOut` | `tckrst` FSM state | Non-zero while the TCK FSM runs its own sequence. TRST forces it to ISOLATE |
| `TckResetActive` | `dmicdc:127` `DTMClearHold \| (PhaseOut != IDLE)` | A TCK-side reset is pending or running |
| `TckResetTail` | `dmicdc:128-131` | The TCK FSM is back in IDLE, but `Isolate` is still high; clears on the first cycle `Isolate` is low |
| `TckReset` | `dmicdc:132` `TckResetActive \| TckResetTail` | The whole TCK-side reset, from request to the end of isolation |
| `Isolate` | `tckrst` | Any sequence, from either side, is isolating the TCK side |
| `Clear` | `tckrst` | CLEAR phase on the TCK side |

A core-initiated sequence has no signal of its own. It is `Isolate` while `TckReset` is low.

### Decisions

| Signal | Code | Meaning |
|---|---|---|
| `LaunchBlocked` | `dmicdc:143` `Isolate \| DTMClearHold \| Outstanding` | A request can't go out now |
| `ReqNew` | `dmicdc:145` `ReqSend & ~LaunchBlocked` | Launch straight away |
| `ReqDefer` | `dmicdc:146` `ReqSend & LaunchBlocked` | Accept, load `ReqHold`, set `ReplayPend` |
| `Replay` | `dmicdc:149` `ReplayPend & ~Isolate & ~TckResetActive` | Launch the held access |
| `ReqLaunch` | `dmicdc:150` `ReqNew \| Replay` | Flip `ReqToggle` |
| `RspValid` | `dmicdc:194` `~Isolate & ~DTMClearHold &` response cycle | Deliver the response to the DTM |
| `Busy` | `dmicdc:196` `TckReset ? ReplayPend : LaunchBlocked` | Reported busy |

### DTM side (`dtm.sv`)

| Signal | Code | Meaning |
|---|---|---|
| `Sticky` | `dtm:180` set by `CaptureDMI & Busy`; cleared by `~resetn \| DMIReset \| DTMHardReset` | Sticky busy error. While it's set, `ReqSend` is blocked and `op` reads 3 |
| `DMINextReg` | `dtm:193-203` | The value the next `dmi` Capture-DR shows. Cleared by TRST, `~resetn` or `DTMHardReset`; loaded with the response on `RspValid`; loaded with addr/data on `ReqSend` |
| `DMIStatus` | `dtm:205` `(Sticky \| Busy) ? 3 : RspValid ? RspOp : DMINextReg[1:0]` | `dmi.op` at capture and `dtmcs.dmistat` |

---

## 2. N: normal access (no reset)

1. **Capture-DR of `dmi`:** `CaptureDMI` = 1 and `Busy` = 0.
   - `stickyreg` doesn't set (`dtm:180`).
   - The capture shows `DMINext`, the previous result (`dtm:206`).
2. **Update-DR:** `ReqSend` = 1 (`dtm:148`).
   - `LaunchBlocked` = 0, so `ReqNew` = 1 (`dmicdc:145`) and `ReqLaunch` = 1 (`dmicdc:150`).
   - On the edge:
     - `ReqHold` ← `dmi` (`dmicdc:163`);
     - `ReqToggle` flips (`dmicdc:167`);
     - `DMINextReg[addr,data]` ← `dmi` (`dtm:200`).
3. **Next cycle:** in flight = 1, so `Outstanding` = 1, `LaunchBlocked` = 1 and `Busy` = 1 (`TckReset` = 0).
4. **clk side:**
   - `reqsync` passes the edge on after 2 clk (`dmicdc:168`).
   - `DMIVALID` = 1 for one clk (`dmicdc:174`), and `ReqToggleClkPrev` catches up (`dmicdc:172`).
   - The DM answers with `DMIRSPVALID`. `AckEn` = 1 (`dmicdc:183`), so `AckToggle` flips and `RspData`/`RspOp` load (`dmicdc:185-188`).
5. **TCK side:** `acksync` passes the edge on after 2 TCK, so `AckToggleTck` = `ReqToggle`. In flight = 0, so `Busy` = 0.
   - In that same cycle the response cycle is high, so `RspValid` = 1 (`dmicdc:194`) and `DMINextReg[33:0]` ← `{NextData, RspOp}` (`dtm:198-199`).
   - Next cycle, `AckToggleTckPrev` catches up and `RspValid` drops.
6. **Next Capture-DR:**
   - **After step 5:** it shows the result with `op` = 0.
   - **Before step 5:** `Busy` = 1, so `Sticky` is set and `op` = 3. The debugger must `dmireset` and retry. That's ordinary busy.

---

## 3. Core-initiated resets: replay

Core reset means the system `reset`, which drives `dmrst.reset`.

The sequence, in order:
1. `reset` asserts, which puts the clk FSM into ISOLATE on the next clk edge. `DMIsolate` = 1, and `DMPhase` = ISOLATE.
2. The TCK echo receives `DMPhase` through `sync2` (3–4 TCK), then raises `EchoIsolate`, so `Isolate` = 1 on TCK. It echoes ISOLATE back.
3. The clk FSM stays in ISOLATE while `reset` is held. After `reset` releases, it sees the echo and goes to CLEAR.
   - `DMClear` resets the clk side.
   - The TCK echo follows: `Clear` = 1 resets the TCK side.
4. Both sides go through POST_CLEAR, then the clk FSM returns to IDLE.
5. The TCK echo sees IDLE, so `EchoIsolate` = 0 and `Isolate` = 0 on TCK. It echoes IDLE.
6. A few clk later, the clk FSM sees the echo IDLE, so `DMIsolate` = 0.

Throughout, `TckResetActive` = 0, because `PhaseOut` stays IDLE and `DTMClearHold` = 0, and `TckResetTail` = 0. So `TckReset` = 0 and **`Busy` = `LaunchBlocked`, which includes `Isolate`**.

### C1: core reset, nothing outstanding

1. `Isolate` = 1, so `LaunchBlocked` = 1 and `Busy` = 1 (`dmicdc:143, 196`).
2. **A `dmi` Capture-DR during the sequence:** `CaptureDMI & Busy`, so `Sticky` = 1 and `op` = 3 (`dtm:180, 205`).
3. **Its Update-DR:** `ReqSend` = 0 because `Sticky` is set (`dtm:148`), so nothing is accepted.
4. **A `dtmcs` capture:** `dmistat` = 3.
5. **After the sequence:** `Isolate` = 0 and `Busy` = 0. The debugger does `dmireset` and retries.

The spec leaves accesses during an external reset undefined, and refusing them with busy is allowed. Test: `dmicdc-reset` section 1.

### C2: core reset lands between Capture-DR and Update-DR (`lostop`)

1. **Capture-DR:** `Busy` = 0, so `Sticky` stays 0 and the capture reports not-busy.
2. The core reset starts; after the `sync2` delay, `Isolate` = 1 on TCK.
3. **Update-DR:** `ReqSend` = 1 (`Sticky` = 0). `LaunchBlocked` = 1 through `Isolate`, so:
   - `ReqNew` = 0 and `ReqDefer` = 1 (`dmicdc:146`);
   - on the edge, `ReqHold` ← `dmi`, `ReplayPend` ← 1 (`dmicdc:156`) and `DMINextReg[addr,data]` ← `dmi` (`dtm:200`).
4. **During the sequence:** `Busy` = `LaunchBlocked` = 1, through both `Isolate` and `ReplayPend`. `Clear` resets the toggles; `ReqHold` keeps the access.
5. **Sequence ends:** `Isolate` = 0 and `TckResetActive` = 0, so `Replay` = 1 (`dmicdc:149`) and `ReqLaunch` = 1. On the edge, `ReqToggle` flips and `ReplayPend` ← 0 (`dmicdc:155`).
6. **clk side:**
   - The edge reaches `ReqToggleClk`. If `DMIsolate` is still high (the core leaves isolation a few clk after the TCK side), `ReqToggleClkPrev` holds (`dmicdc:172`), so the edge waits instead of being absorbed.
   - When `DMIsolate` = 0, `DMIVALID` = 1 and the freshly reset DM runs the access.
7. The response comes back as in N steps 4–5. `Busy` stays high through `ReqHold` → in flight → response, and drops when `RspValid` delivers.

**Before replay:** step 3 dropped the access (`ReqLaunch` was gated by `~Busy & ~Isolate`) and nothing recorded it, so the next capture read `op` = 0 with stale data. That violated the spec's `dmcontrol`-during-reset rule.

**Edge case:** if `Isolate` hasn't risen on TCK by Update-DR (the core reset started but `sync2` hasn't passed it yet), the access launches normally, and C3 handles it.

### C3: core reset while an access is in flight (`inflight`)

1. The access launched normally (N steps 1–2), so in flight = 1.
2. The core reset starts:
   - `DMIsolate` = 1 at once, which blocks `DMIVALID` (if the request edge hadn't reached the DM yet) and `AckEn` (if the DM hadn't answered yet).
   - A few TCK later, `Isolate` = 1 on TCK.
3. **First cycle with `Isolate` = 1 on TCK:** `Isolate & InFlight & ~TckReset` = 1, so `ReplayPend` ← 1 (`dmicdc:156`).
4. `Clear` and `DMClear` reset both toggles and all synchronizers. In flight goes to 0, but `ReplayPend` = 1 keeps `Outstanding`, and so `Busy`, high.
5. Steps 5–7 of C2: `Replay` relaunches `ReqHold` against the reset DM.

**Why `InFlight` includes the response cycle:** say the response edge reaches `AckToggleTck` in exactly the cycle `Isolate` rises.
- In flight is already 0 (the toggles match), but `RspValid` = 0 because `~Isolate` blocks it, so the result is never delivered.
- The response-cycle term `AckToggleTck ^ AckToggleTckPrev` keeps `InFlight` = 1 for that cycle, so step 3 still sets `ReplayPend`.

**The case the DM already executed:** if the DM ran the access but its response was blocked or cleared, the replay runs it a second time, on a DM that has just been reset. That's harmless for reads. A write lands on the reset DM. Most writes are ignored while `dmactive` = 0, but a write that sets `dmactive` would take effect.

### C4: core reset after the response was delivered

1. `RspValid` = 1 in cycle t (`Isolate` = 0), so the access completed and `DMINextReg` has the result.
2. In cycle t+1, `AckToggleTckPrev` = `AckToggleTck` and in flight = 0, so `InFlight` = 0.
3. `Isolate` rises at t+1 or later. `Isolate & InFlight` = 0, so nothing is replayed.
4. During the sequence, `Busy` = 1 through `Isolate` (C1). Afterwards the captured result is still in `DMINextReg`, because a core reset doesn't clear it (only TRST, `~resetn` and `DTMHardReset` do).

---

## 4. TCK-side resets: forget

The TCK-side resets are `dtmhardreset`, Test-Logic-Reset and TRST. From the cycle after `DTMClear` (or from TRST) until `Isolate` ends, `TckReset` = 1, so **`Busy` = `ReplayPend`**. Only an access the debugger starts during the reset is reported as busy.

The TCK-started sequence, in order:
1. `DTMClear` = 1. On the edge, `DTMClearHold` ← 1 (`dmicdc:98`), so `TckResetActive` = 1 and `TckReset` = 1.
2. The TCK FSM sees `Start && Echo == IDLE` and goes to ISOLATE on the next edge. `Isolate` = 1 and `PhaseOut` = ISOLATE.
3. On the following edge, `DTMClearHold` ← 0, because `PhaseOut` is no longer IDLE (`dmicdc:99`). `TckResetActive` stays 1 through `PhaseOut`.
4. The clk echo receives ISOLATE through `sync2`: `DMIsolate` = 1, and it echoes ISOLATE. The TCK FSM goes to CLEAR, and `Clear` = 1.
5. The clk echo follows with CLEAR: `DMClear` = 1. Then both sides go through POST_CLEAR, and the TCK FSM returns to IDLE, so `PhaseOut` = IDLE and `TckResetActive` = 0.
6. The TCK FSM in IDLE keeps `Isolate` = 1 until the clk echo returns to IDLE. `TckResetTail` = 1 covers these cycles (`dmicdc:130`).
7. The clk echo returns to IDLE, so `DMIsolate` = 0. A few TCK later the TCK FSM sees it, and `Isolate` = 0. On that edge `TckResetTail` ← 0 (`dmicdc:131`), so `TckReset` = 0.

**`DTMClearHold` and a second request:** `DTMClearHold` waits in IDLE only while `Echo != IDLE`. That's the TCK FSM's own tail, so a second `DTMClear` during the tail of the first starts a second sequence once the first is fully done. A core-initiated sequence does **not** make it wait; see O2.

### T1: `dtmhardreset`, nothing outstanding

1. **Update-DR of `dtmcs` with bit 17 set:** `DTMHardReset` = 1, so `DTMClear` = 1 (`dtm:154, 161`). On that edge:
   - `Sticky` ← 0 (`dtm:180`, synchronous reset);
   - `DMINextReg` ← 0 (`dtm:196-197`);
   - `DTMClearHold` ← 1 (`dmicdc:98`);
   - `ReplayPend` ← 0 (`dmicdc:155`; it was already 0).
2. **Next cycle on:** `TckReset` = 1 and `ReplayPend` = 0, so `Busy` = 0 (`dmicdc:196`). `DMIStatus` = `DMINextReg[1:0]` = 0 (`dtm:205`).
3. **A `dtmcs` capture now:** `dmistat` = 0, the reset value, as the spec requires.
4. The sequence runs as above, and `Busy` stays 0 throughout.

Test: `dtm_dtmcs_dtmhardreset_op` part 1.

### T2: `dtmhardreset` with an access in flight

1. In flight = 1, so before the write `Busy` = 1.
2. **`DTMClear` edge:** as T1 step 1. `DMINextReg` ← 0, so the in-flight access's address and data are dropped too.
3. **From the next cycle:** `TckReset` = 1 and `ReplayPend` = 0, so `Busy` = 0 even though in flight may still be 1.
4. **No replay:**
   - `Isolate & InFlight & ~TckReset` = 0 (`dmicdc:156`), so `ReplayPend` is never set.
   - Even before `Isolate` rises, `DTMClear` cleared `ReplayPend` on the edge.
5. **The response can't get through,** whenever it arrives:
   - **The `DTMClear` cycle itself:** `DMINextReg`'s `~resetn | DTMHardReset` branch has priority over `RspValid` (`dtm:196`).
   - **The next cycle:** `DTMClearHold` = 1, so `RspValid` = 0 (`dmicdc:194`).
   - **From ISOLATE until the sequence ends:** `Isolate` = 1, so `RspValid` = 0.
   - **After CLEAR:** `Clear` has reset `ReqToggle`, `AckToggleTck` and `AckToggleTckPrev`, and `DMClear` has reset `AckToggle`, so no late edge can arrive.
6. After the sequence, in flight = 0 and `Busy` = 0. The access is gone: the spec's "forget about any outstanding DMI transactions".

The DM may or may not have executed it. The spec leaves that undefined, and the debugger mustn't rely on it either way.

### T3: `dtmhardreset` with an access held

Example: an access was held through a core reset that's still running (C2 or C3), so `ReplayPend` = 1.

1. **`DTMClear` edge:** `ReplayPend` ← 0 (`dmicdc:155`; the clear has priority over the set).
2. **From the next cycle:** `TckReset` = 1, so `Busy` = `ReplayPend` = 0. `Replay` can't fire, because `ReplayPend` = 0.
3. `ReqHold` still contains the access but is never launched again. It's overwritten by the next `ReqNew` or `ReqDefer`.

Test: `dtm_dtmcs_dtmhardreset_op` part 3 (a held `dmactive` write is forgotten, so `dmactive` reads 0).

### T4: the debugger starts an access during a TCK-side reset

1. **`dmi` Capture-DR during the reset:** `Busy` = `ReplayPend` = 0, so `Sticky` stays 0. `DMIStatus` = `DMINextReg[1:0]` = 0, because it was cleared.
2. **Update-DR:** `ReqSend` = 1. `LaunchBlocked` = 1 through `Isolate` or `DTMClearHold`, so `ReqDefer` = 1. On the edge:
   - `ReqHold` ← `dmi`;
   - `ReplayPend` ← 1;
   - `DMINextReg[addr,data]` ← `dmi` (`dtm:200`).
3. **From the next cycle:** `Busy` = `ReplayPend` = 1, so a capture before completion reports busy and sets `Sticky`. That's the normal busy rule for the debugger's own access.
4. **TCK FSM back in IDLE and `Isolate` = 0:** `TckResetActive` = 0, so `Replay` = 1, and the access launches on the edge.
   - `TckResetTail` clears on the same edge, because `~Isolate`, so `TckReset` = 0 from the next cycle.
5. **From then on:** `Busy` = `LaunchBlocked` = in flight, until `RspValid` (N steps 4–5).

`ReqSend` can't arrive in the same cycle as `DTMClear`: `ReqSend` is an Update-DR of `dmi`, while `DTMClear` comes from an Update-DR of `dtmcs` or from Test-Logic-Reset.

Test: `dtm_dtmcs_dmireset_op` (a held access survives `dmireset`).

### T5: Test-Logic-Reset

1. **The TAP enters TLR:** `resetn` = 0. On the first TLR cycle `ResetnQ` = 1 still, so `DTMClear` = `~resetn & ResetnQ` = 1 (`dtm:161`).
2. **On that edge:** `ResetnQ` ← 0, so `DTMClear` = 0 from then on, however long the TAP stays in TLR. Also on that edge:
   - `DTMClearHold` ← 1;
   - `ReplayPend` ← 0;
   - `DMINextReg` ← 0 (`dtm:196`, held at 0 while `resetn` = 0);
   - `Sticky` ← 0 (`dtm:180`, likewise).
3. One sequence runs, as in T1–T3. No DMI scan can happen while the TAP is in TLR, and TLR resets the IR to IDCODE.
4. **The TAP leaves TLR:** `resetn` = 1, and `ResetnQ` follows next edge. Leaving doesn't start another sequence.

**Without the `ResetnQ` edge detector:** `DTMClear` stayed high for as long as the TAP was in TLR, so `DTMClearHold` restarted the sequence each time the FSM returned to IDLE. A restart could still be running when the TAP left TLR.

Test: `dmicdc-tlr-hold`, caught by monitor check (b).

### T6: TRST

1. **`trstn` = 0, asynchronously:**
   - `DTMClearHold` ← 0 (`dmicdc:97`);
   - `TckResetTail` ← 1 (`dmicdc:129`);
   - `ReplayPend` ← 0 (`dmicdc:154`);
   - `ResetnQ` ← 0 (`dtm:159`);
   - `DMINextReg` ← 0 (`dtm:194-195`);
   - the `tckrst` FSM goes to ISOLATE, and its `sync2` and `echo` reset (`aresetn` = `trstn`).

   As a result, `PhaseOut` = ISOLATE, so `TckResetActive` = 1 and `TckReset` = 1, and `Isolate` = 1. `Busy` = `ReplayPend` = 0.
2. **Not reset asynchronously:** `ReqToggle`, `AckToggleTck` and `AckToggleTckPrev` are reset only by `Clear`. That's safe, because `Isolate` is already high, and CLEAR resets them later in the sequence.
3. **TRST also forces the TAP into TLR,** so `resetn` = 0. `Sticky` clears on the first TCK edge (`dtm:180`; this is the minor item noted in the compliance report).
4. **While TRST stays low:** the TCK FSM stays in ISOLATE, and the clk side echoes ISOLATE and is isolated.
5. **When TRST releases (with TCK running):** the sequence continues from ISOLATE, as in the TCK-started sequence from step 4.
6. **After TRST releases:**
   - There's no `DTMClear`: `ResetnQ` was 0 and `resetn` is still 0 in TLR, so no edge is seen.
   - TRST is not also a `Start`, so a second sequence doesn't follow.

`TckResetActive` is high here through `PhaseOut`, with no `DTMClear` and no `DTMClearHold`. That's why the `TckReset` names fit better than `DTMClearing` did.

---

## 5. Overlaps

### O1: a core reset starts during a TCK-side reset

1. `TckReset` = 1 already, so `Busy` = `ReplayPend`.
2. Any access in flight when the TCK reset started was forgotten (T2): `Isolate & InFlight & ~TckReset` = 0.
3. An access accepted during the TCK reset (T4) is held (`ReplayPend` = 1), not in flight, so the core sequence can't disturb it.
4. **The TCK FSM returns to IDLE while the core sequence still runs:** `Isolate` stays 1 through the TCK echo. `TckResetTail` stays 1 until `Isolate` = 0, so the core part isn't reported as busy either.
5. **`Isolate` = 0:** `Replay` launches any held access. `TckResetTail` clears on the same edge.

### O2: a TCK-side reset starts during a core reset

1. The core sequence runs: `Isolate` = 1 (TCK echo), `TckReset` = 0 and `Busy` = 1.
2. **`DTMClear` edge:**
   - `ReplayPend` ← 0, so an access held for core replay is forgotten (T3);
   - `DTMClearHold` ← 1;
   - `Sticky` and `DMINextReg` clear.
3. **Next cycle:** `TckResetActive` = 1, so `Busy` = `ReplayPend` = 0.
4. The TCK FSM leaves IDLE at once. `Echo` here is the clk side's echo of the TCK FSM, which is IDLE, so `Start && Echo == IDLE` holds. The two sequences then run at the same time, each with its own FSM/echo pair.
5. `DTMClearHold` = 1 for its cycle, and `LaunchBlocked` and `RspValid` include it, so nothing gets through before the FSM isolates.
6. **Whichever sequence ends last** decides when `Isolate` drops. `TckResetTail` stays high until then, so `Busy` stays `ReplayPend` the whole time.

---

## 6. Summary

| Situation | `TckReset` | Reported `Busy` | An access accepted before | An access accepted during |
|---|---|---|---|---|
| N: normal | 0 | in flight | completes | (no reset) |
| C1–C4: core reset | 0 | 1 for the whole sequence (`Isolate`) | replayed if wiped (C2, C3); kept if already delivered (C4) | refused with busy and `Sticky` (C1), except when accepted between Capture-DR and Update-DR (C2) |
| T1–T6: TCK-side reset | 1 | `ReplayPend` only | forgotten (T2, T3) | held, launched afterwards (T4) |
| O1: core reset during a TCK reset | 1 | `ReplayPend` only | forgotten | held, launched after both |
| O2: TCK reset during a core reset | 0 → 1 | 1, then `ReplayPend` | forgotten | held, launched after both |

The two rules behind every case:
1. **An access whose Capture-DR reported not-busy is always carried out,** unless a TCK-side reset says to forget it.
2. **`Busy` is reported only for what the debugger would expect to be busy:** its own access still in progress, or a core reset it didn't cause.

---

## 7. What checks each scenario

| Scenario | Test | How it fails if broken |
|---|---|---|
| N | `dtm_dmi_*`, every DM test | Wrong data or `op` at capture |
| C1 | `dmicdc-reset` §1 and §4 | `dmistat`/`op` not busy during reset |
| C2 | `dmicdc-lostop` | Monitor check (a): the capture reports not-busy for an access that never completed |
| C3 | `dmicdc-inflight` | Capture shows `op` = 0 with stale data (13 reset delays swept) |
| C3 safety | monitor check (c) | `Replay` fires while `InFlight` = 1 |
| T1 | `dtm_dtmcs_dtmhardreset_op` part 1 | `dmistat` ≠ 0 straight after the write |
| T2/T3 | `dtm_dtmcs_dtmhardreset_op` parts 2–3 | `Sticky` not cleared, or the held write lands (`dmactive` = 1) |
| T4 | `dtm_dtmcs_dmireset_op` | Held access lost, or reported busy without being held |
| T5 | `dmicdc-tlr-hold` | Monitor check (b): more than one sequence per TLR entry |
| T2, T5, T6 | `dmicdc-reset` §3 | Phantom request or stuck `Busy` after TRST, `dtmhardreset` or TLR while the DM is answering |
