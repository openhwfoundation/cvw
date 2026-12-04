// tb_ebu_arb_n.sv -- self-checking testbench for ebu_arb_n
//   vlog -sv ebu_arb_n.sv tb_ebu_arb_n.sv
//   vsim -c tb_ebu_arb_n -do "run -all; quit"
module tb_ebu_arb_n;
  localparam int N  = 4;
  localparam int WW = 4;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic            reset = 1'b1;
  logic [1:0]      mode  = '0;
  logic [N*WW-1:0] wflat = '0;
  logic [N-1:0]    req   = '0;
  logic            busy, start;
  logic [N-1:0]    gnt;

  ebu_arb_n #(.N(N), .WW(WW)) dut (
    .clk(clk), .reset(reset), .mode(mode), .weight_flat(wflat),
    .req(req), .busy(busy), .start(start), .gnt(gnt));

  // bus model: launch whenever a grant is presented and the bus is free,
  // keep the bus busy for 1..3 cycles
  assign start = !busy && (gnt != '0);

  int           left;
  int           errors = 0;
  int           seq[$];
  logic [N-1:0] last_g;

  function automatic int idx_of(input logic [N-1:0] o);
    int r;
    r = 0;
    for (int i = 0; i < N; i++) if (o[i]) r = i;
    return r;
  endfunction

  always_ff @(posedge clk) begin
    if (reset) begin
      busy   <= 1'b0;
      left   <= 0;
      last_g <= '0;
    end else if (start) begin
      busy   <= 1'b1;
      left   <= $urandom_range(1, 3);
      last_g <= gnt;
      seq.push_back(idx_of(gnt));
    end else if (busy) begin
      if (left <= 1) busy <= 1'b0;
      left <= left - 1;
    end
  end

  // always-on checks
  always @(posedge clk) if (!reset) begin
    if ((gnt & (gnt - 1'b1)) != '0) begin
      errors++; $error("grant not one-hot: %b", gnt);
    end
    if (!busy && (gnt & ~req) != '0) begin
      errors++; $error("grant %b to a non-requester (req=%b)", gnt, req);
    end
    if (!busy && req != '0 && gnt == '0) begin
      errors++; $error("idle bus, requests pending (req=%b), no grant", req);
    end
    if (busy && gnt != last_g) begin
      errors++; $error("grant changed mid-transaction: %b -> %b", last_g, gnt);
    end
  end

  task automatic do_reset();
    @(negedge clk);
    reset = 1'b1;
    req   = '0;
    repeat (3) @(negedge clk);
    reset = 1'b0;
  endtask

  task automatic run_phase(input string name, input logic [1:0] m,
                           input logic [N-1:0] r, input int ntx,
                           input int pat[]);
    int guard;
    int bad;
    do_reset();
    seq.delete();
    @(negedge clk);
    mode = m;
    req  = r;
    guard = 0;
    while (seq.size() < ntx && guard < 100*ntx) begin
      @(negedge clk);
      guard++;
    end
    req = '0;
    while (busy) @(negedge clk);
    bad = 0;
    if (seq.size() < ntx) bad = 1;
    else for (int k = 0; k < ntx; k++)
      if (seq[k] != pat[k % pat.size()]) bad++;
    if (bad != 0) begin
      errors++;
      $error("%s: sequence mismatch", name);
      $display("  got: %p", seq);
    end else
      $display("PASS  %s", name);
  endtask

  initial begin
    wflat = {4'd1, 4'd2, 4'd1, 4'd3};   // w3=1 w2=2 w1=1 w0=3

    run_phase("fixed, all request",        2'd0, 4'b1111, 10, '{0});
    run_phase("fixed, agents 2,3 request", 2'd0, 4'b1100, 10, '{2});
    run_phase("RR, all request",           2'd1, 4'b1111, 16, '{0,1,2,3});
    run_phase("RR, agent 2 idle",          2'd1, 4'b1011, 15, '{0,1,3});
    run_phase("WRR 3:1:2:1, all request",  2'd2, 4'b1111, 21, '{0,0,0,1,2,2,3});
    run_phase("WRR 3:1:2:1, agent 2 idle", 2'd2, 4'b1011, 20, '{0,0,0,1,3});

    wflat = {4'd1, 4'd1, 4'd1, 4'd1};
    run_phase("WRR all weights 1 == RR",   2'd2, 4'b1111, 16, '{0,1,2,3});

    // random stress: assertions above do the checking
    do_reset();
    for (int c = 0; c < 4000; c++) begin
      @(negedge clk);
      if (c % 250 == 0) begin
        mode  = $urandom_range(0, 2);
        wflat = $urandom();
      end
      req = $urandom();
    end
    req = '0;
    while (busy) @(negedge clk);
    $display("PASS  random stress (%0d transactions)", seq.size());

    if (errors == 0) $display("ALL PASS");
    else             $fatal(1, "%0d error(s)", errors);
    $finish;
  end
endmodule
