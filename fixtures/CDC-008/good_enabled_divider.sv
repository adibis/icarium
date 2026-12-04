// CDC-008 silent: a divider reads its own output to compute its next
// state. The divider flop generates the clock that q runs on; its
// feedback mux is how it counts, not a clock sampled as data.
module good_enabled_divider (
    input  logic ca,
    input  logic en,
    input  logic d,
    output logic q
);
  logic div;
  always_ff @(posedge ca) if (en) div <= !div;
  always_ff @(posedge div) q <= d;
endmodule
