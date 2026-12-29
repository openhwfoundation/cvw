// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// tlb_on.svh: tlb_on_model.sv beside tlb.sv, included at the end of tlb_refine.sv with -DONMODEL.  With the RTL's answer as its free value, the model gives
// the same answer in every cycle.  Page and ASID are arbitrary, so what holds for a lookup of this page holds for every lookup.
  logic [P.XLEN+40:0]     TwinInputs;
  logic [P.PA_BITS+4:0]   ModelAnswer, TwinAnswer;
  logic                   ModelTranslate, TwinTranslate, OfPage, KeptOfPage;
  tlb_on #(.P(P), .TLB_ENTRIES(ENTRIES), .ITLB(`SIDE)) model(.TLBPAdr(ModelAnswer[P.PA_BITS-1:0]), .PBMemoryType(ModelAnswer[P.PA_BITS+1:P.PA_BITS]), .UpdateDA(ModelAnswer[P.PA_BITS+2]),
    .TLBPageFault(ModelAnswer[P.PA_BITS+3]), .TLBMiss(ModelAnswer[P.PA_BITS+4]), .Translate(ModelTranslate), .*);
  assign OfPage     = VPN == Page & SATP_ASID == ASID;
  assign KeptOfPage = model.KeptInputs[56:12] == Page & model.KeptInputs[93:78] == ASID;             // Inputs of tlb_refine.sv

  // a second lookup in the same entries, for the inputs that the model has kept
  assign TwinInputs = model.Kept & ~TLBWrite ? model.KeptInputs : Inputs;
  logic [3:0]             TwinMode, TwinCMOp;
  logic [15:0]            TwinASID;
  logic [63:0]            TwinVAdr;
  logic [1:0]             TwinPriv;
  logic                   TwinMXR, TwinSUM, TwinPBMTE, TwinADUE, TwinRead, TwinWrite, TwinOff, TwinFlush;
  assign {TwinMode, TwinASID, TwinMXR, TwinSUM, TwinPBMTE, TwinADUE, TwinPriv, TwinRead, TwinWrite, TwinCMOp, TwinOff, TwinFlush, TwinVAdr} = TwinInputs;
  tlb_twin #(.P(P), .TLB_ENTRIES(ENTRIES), .ITLB(`SIDE)) twin(.SATP_MODE(TwinMode), .SATP_ASID(TwinASID), .STATUS_MXR(TwinMXR), .STATUS_SUM(TwinSUM), .ENVCFG_PBMTE(TwinPBMTE), .ENVCFG_ADUE(TwinADUE),
    .EffectivePrivilegeModeW(TwinPriv), .ReadAccess(TwinRead), .WriteAccess(TwinWrite), .CMOpM(TwinCMOp), .DisableTranslation(TwinOff), .VAdr(TwinVAdr),
    .TLBPAdr(TwinAnswer[P.PA_BITS-1:0]), .PBMemoryType(TwinAnswer[P.PA_BITS+1:P.PA_BITS]), .UpdateDA(TwinAnswer[P.PA_BITS+2]), .TLBPageFault(TwinAnswer[P.PA_BITS+3]),
    .TLBMiss(TwinAnswer[P.PA_BITS+4]), .Translate(TwinTranslate), .*);
  logic                   model_covers, Quiet2;                             // Quiet2: the last lookup was in the last cycle
  always_ff @(posedge clk) Quiet2 <= ~DisableTranslation;
  logic [ENTRIES-1:0]     TwinSame;
  for (genvar i = 0; i < ENTRIES; i++) begin : both
    assign TwinSame[i] = twin.tlbcam.camlines[i].Valid == rtl.tlbcam.camlines[i].Valid & twin.tlbcam.camlines[i].PageType == rtl.tlbcam.camlines[i].PageType &
      twin.tlbcam.camlines[i].Key == rtl.tlbcam.camlines[i].Key & twin.tlbram.tlbramline[i].genblk1.ptereg == rtl.tlbram.tlbramline[i].genblk1.ptereg;
  end
  always_comb begin
    pick_answer: assume (model.AnyAnswer == Answer);                        // no promise of the RTL: it chooses the free value of the model
    if (~reset) begin
      inv_twin:    assert (&TwinSame);
      if (model.Kept & KeptOfPage & ~TLBWrite & ~TLBFlush) inv_kept: assert (TwinAnswer == model.KeptAnswer);
      if (model.Kept) inv_keptflush: assert (~model.KeptInputs[64]);
      inv_emptied2: assert (model.Emptied == Emptied);
      if (model.Filled & model.FillPTE[0]) inv_filled2: assert (~model_covers | Filled & Has & HasPTE == model.FillPTE & HasType == model.FillType);
      if (model.Filled) inv_fillpte: assert (model.FillPTE[0] & model.FillType <= 4);
      thm_on_translate: assert (ModelTranslate == Translate);
      if (OfPage) thm_on: assert (ModelAnswer == Answer);
      cov_same:    cover (model.Same & Lookup & ~TLBMiss & OfPage & ~Quiet2);
      cov_fill:    cover (~model.Same & model.Filled & model.Covers & Lookup & ~TLBMiss & OfPage);
    end
  end
  tlb_covers #(P) mcovers(.KeyVPN(model.FillVPN), .KeyASID(model.FillASID), .PTE_G(model.FillPTE[5]), .Napot(model.FillPTE[63] & model.FillPTE[13:10] == 4'b1000), .PageType(model.FillType),
    .Page, .ASID, .Covers(model_covers));
