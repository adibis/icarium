// CDC-010 silent: a plain data mux picks the enable of a latch-based
// clock gate. Its inputs come from flops in two asynchronous domains,
// but it selects an enable value, never a clock, so it is no clock mux.
// The cb-side flop is static configuration, so its crossing is excused.
module good_enable_data_mux (
    input  logic ca,
    input  logic cb,
    input  logic sel,
    input  logic d0,
    input  logic d1,
    output logic q
);
  logic r0, s, en_l;
  (* cdc_static *) logic r1;
  always_ff @(posedge ca) r0 <= d0;
  always_ff @(posedge cb) r1 <= d1;
  always_ff @(posedge ca) s <= sel;
  wire en = s ? r1 : r0;
  always_latch if (!ca) en_l = en;
  wire gclk = ca & en_l;
  always_ff @(posedge gclk) q <= d0;
endmodule
