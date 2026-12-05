// CDC-010 fires: a latch-based clock gate's enable comes partly from a
// flop in cb, asynchronous to the gated clock ca. An enable edge from
// cb can land while ca is high and chop gclk into a runt pulse.
module bad_enable_latch_async_source (
    input  logic ca,
    input  logic cb,
    input  logic sel,
    input  logic d0,
    input  logic d1,
    output logic q
);
  logic r0, r1, s, en_l;
  always_ff @(posedge ca) r0 <= d0;
  always_ff @(posedge cb) r1 <= d1;
  always_ff @(posedge ca) s <= sel;
  wire en = s ? r1 : r0;
  always_latch if (!ca) en_l = en;
  wire gclk = ca & en_l;
  always_ff @(posedge gclk) q <= d0;
endmodule
