// ebu_arb_n.sv -- N-agent arbiter for an AHB-Lite master port (e.g. Wally EBU)
//
// mode 0 : fixed priority, lowest index wins
// mode 1 : round-robin
// mode 2 : weighted round-robin (agent i gets up to weight[i] back-to-back
//          transactions per turn; an agent that stops requesting gives up its
//          remaining credit, so the arbiter stays work-conserving)
//
// Contract with the bus FSM (IFU/LSU datapaths are not touched):
//   busy  = a granted transaction is still in flight (address phase through
//           the last data phase / HREADY, and the whole burst if INCR).
//   start = the FSM launches the currently granted transaction this cycle.
//   gnt   = one-hot (or zero) grant. While busy it is frozen at the winner.
module ebu_arb_n #(
  parameter int N  = 4,
  parameter int WW = 4                 // weight width in bits
)(
  input  logic             clk, reset,
  input  logic [1:0]       mode,
  input  logic [N*WW-1:0]  weight_flat,  // weight[i] = weight_flat[i*WW +: WW]
  input  logic [N-1:0]     req,
  input  logic             busy,
  input  logic             start,
  output logic [N-1:0]     gnt
);
  localparam int IW = (N > 1) ? $clog2(N) : 1;

  logic [IW-1:0] ptr;       // RR: first agent to try next
  logic [IW-1:0] cur;       // WRR: agent being served
  logic [WW-1:0] credits;   // WRR: grants left for cur
  logic          have;      // WRR: cur is valid
  logic [N-1:0]  lock;      // winner held while busy
  logic [N-1:0]  pick, pick_wrr;

  // first requester at or after start_idx, wrapping
  function automatic logic [N-1:0] scan(input logic [N-1:0] r, input int start_idx);
    logic [N-1:0] o;
    logic         f;
    int           i;
    o = '0;
    f = 1'b0;
    for (int k = 0; k < N; k++) begin
      i = (start_idx + k) % N;
      if (!f && r[i]) begin
        o[i] = 1'b1;
        f    = 1'b1;
      end
    end
    return o;
  endfunction

  function automatic int idx_of(input logic [N-1:0] o);
    int r;
    r = 0;
    for (int i = 0; i < N; i++) if (o[i]) r = i;
    return r;
  endfunction

  function automatic logic [WW-1:0] wsel(input int i);
    logic [WW-1:0] w;
    w = weight_flat[i*WW +: WW];
    return (w == '0) ? WW'(1) : w;      // weight 0 is treated as 1
  endfunction

  always_comb begin
    if (have && credits != '0 && req[cur]) begin
      pick_wrr      = '0;
      pick_wrr[cur] = 1'b1;
    end else begin
      pick_wrr = scan(req, (int'(cur) + 1) % N);
    end
  end

  always_comb begin
    case (mode)
      2'd0:    pick = scan(req, 0);
      2'd1:    pick = scan(req, int'(ptr));
      default: pick = pick_wrr;
    endcase
  end

  assign gnt = busy ? lock : pick;

  always_ff @(posedge clk) begin
    if (reset) begin
      ptr     <= '0;
      cur     <= IW'(N - 1);   // so the first WRR scan starts at agent 0
      credits <= '0;
      have    <= 1'b0;
      lock    <= '0;
    end else if (start && !busy && pick != '0) begin
      lock <= pick;
      ptr  <= IW'((idx_of(pick) + 1) % N);
      if (mode == 2'd2) begin
        if (have && credits != '0 && pick[cur]) begin
          credits <= credits - 1'b1;                 // continue current turn
        end else begin
          cur     <= IW'(idx_of(pick));              // new turn
          credits <= wsel(idx_of(pick)) - 1'b1;
          have    <= 1'b1;
        end
      end
    end
  end
endmodule
