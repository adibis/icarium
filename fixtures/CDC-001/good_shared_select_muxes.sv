// CDC-001 silent: two clock muxes on one select always take the same
// leg, so flops behind them share a clock in every mode. Both legs
// are asynchronous to each other, but no flop sees one while its
// neighbor sees the other.
module good_shared_select_muxes (
    input  logic ca,
    input  logic cb,
    (* cdc_static *) input logic mode,
    output logic q
);
  wire g0 = mode ? cb : ca;
  wire g1 = mode ? cb : ca;
  logic r;
  always_ff @(posedge g0) r <= !r;
  always_ff @(posedge g1) q <= r;
endmodule
