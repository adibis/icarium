// CDC-008 fires: the divider's next-state logic reads clock ca as
// data. The divider output clocks q, but that makes the divider flop
// a clock source, not its D cone part of the clock network.
module bad_clock_in_divider_logic (
    input  logic ca,
    input  logic en,
    input  logic d,
    output logic q
);
  logic div;
  always_ff @(posedge ca) div <= !div & (ca | en);
  always_ff @(posedge div) q <= d;
endmodule
