      // why_guides.svh: programs for why.svh.  SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
      // Up to four instructions open the PMP, and the next four write satp: Sv39 with a table at 0x80001000
      80: Program = {32'h30046073, 32'h30446073};                      // csrsi mie, 8; csrsi mstatus, 8; any
      81: begin                                                        // the same; auipc x1, 1; sd x1, 60(x1), which crosses a line
        Program = {32'h0210be23, 32'h00001097, 32'h30046073, 32'h30446073};
      end
      82, 86: begin // MPRV with MPP = U; auipc x3, 1; ld x2, 0(x3)
        Program = {32'h0001b103, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      83: begin // MPP = S; mepc; mret; sinval.vma x0, x5
        Program = {32'h16500073, 32'h30200073, 32'h34119073, 32'h00001197, 32'h3000a073, 32'h28b01093, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      84: begin // MPRV with MPP = U; auipc x3, 1; ld x2, 0(x3); satp.MODE = Sv48 without a fence
        Program = {32'h18029073, 32'h2bc29293, 32'h0001b103, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      85: begin // mepc = 0x801ffff4; mret; wfi in user mode, the third instruction from the end of a megapage
        Program = {32'h10500073, 32'h30200073, 32'h34119073, 32'hff418193, 32'h802001b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      87: begin // mepc = 0x801ffffc; mret; beq x0, x0, -16 in user mode, the last instruction of a megapage
        Program = {32'hfe0008e3, 32'h30200073, 32'h34119073, 32'hffc18193, 32'h802001b7, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      88: begin // as 86 with menvcfg.PBMTE = 1
        Program = {32'h0001b103, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h30a31073, 32'h2be01313, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      89: begin // auipc x5, 0; pmpcfg0 = locked, NAPOT, R and W but not X; ld x2, 52(x5): the fetch hits in the cache and faults, and its bits are a load across a line
        Program = {32'h0342b103, 32'h3a031073, 32'h09b00313, 32'h00000297, 32'h3b009073, 32'hfff00093};
      end
      // for mutants.sh.  90: as 83 with sfence.vma x0, x5.  91: open the PMP; satp = Sv39 with a table at 0x81000000; MPRV with MPP = U;
      // ld x2, 0(x0); MPRV off; satp.MODE = Sv48; sfence.vma; MPRV on; ld x2, 0(x0).  92: as 85 in supervisor mode
      90: begin
        Program = {32'h12500073, 32'h30200073, 32'h34119073, 32'h00001197, 32'h3000a073, 32'h28b01093, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      91: begin
        Program = {32'h00003103, 32'h3000a073, 32'h12000073, 32'h18029073, 32'h2bc29293, 32'h3000b073, 32'h00003103, 32'h3000a073, 32'h000200b7, 32'h18029073, 32'h2bf29293, 32'h000812b7, 32'h3a0fd073, 32'h3b009073, 32'hfff00093};
      end
      92: begin
        Program = {32'h10500073, 32'h30200073, 32'h34119073, 32'hff418193, 32'h802001b7, 32'h3000a073, 32'h28b01093, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      93: begin // as 63 in ../coreall/covers.svh: ADUE = 1, and a store sets the A and D bits
        Program = {32'h0021b023, 32'h00001197, 32'h3000a073, 32'h000200b7, 32'h30a31073, 32'h2bd01313, 32'h18029073, 32'h2bf29293, 32'h00c2d293, 32'h00001297, 32'h3a011073, 32'h01f00113, 32'h3b009073, 32'hfff00093};
      end
      // for good programs.  94: open the PMP; mideleg and mie = all; satp = Sv39 with a table at 0x81000000; MPP = S; mret to 0; wfi; any.  95: sinval.vma x0, x0; any
      94: Program = {32'h10500073, 32'h30200073, 32'h3000a073, 32'h28b01093, 32'h18029073, 32'h2bf29293, 32'h000812b7, 32'h30409073, 32'h30309073, 32'h3a0fd073, 32'h3b009073, 32'hfff00093};
      95: Program = {32'h16000073, 32'h30200073, 32'h3000a073, 32'h28b01093, 32'h18029073, 32'h2bf29293, 32'h000812b7, 32'h3a0fd073, 32'h3b009073, 32'hfff00093};
