// SPDX-License-Identifier: Apache-2.0

test {
    _ = @import("cli_args_test.zig");
    _ = @import("cli_elaborate_test.zig");
    _ = @import("clock_trace_test.zig");
    _ = @import("crossing_test.zig");
    _ = @import("crossing_stream_test.zig");
    _ = @import("ir_bits_test.zig");
    _ = @import("ir_path_test.zig");
    _ = @import("ir_load_test.zig");
    _ = @import("ir_names_test.zig");
    _ = @import("ir_stats_test.zig");
    _ = @import("reset_trace_test.zig");
    _ = @import("reset_chains_test.zig");
    _ = @import("sdc_tokens_test.zig");
    _ = @import("sdc_commands_test.zig");
    _ = @import("sdc_model_test.zig");
    _ = @import("sync_table_test.zig");
    _ = @import("rule_cdc001_test.zig");
    _ = @import("rule_chain_test.zig");
    _ = @import("rule_misc_test.zig");
    _ = @import("rule_rdc_test.zig");
    _ = @import("rule_retain_test.zig");
    _ = @import("report_findings_test.zig");
    _ = @import("report_group_test.zig");
    _ = @import("report_text_test.zig");
    _ = @import("report_sarif_test.zig");
    _ = @import("report_clockmap_test.zig");
    _ = @import("report_resetmap_test.zig");
    _ = @import("suppress_waivers_test.zig");
    _ = @import("suppress_pragmas_test.zig");
    _ = @import("suppress_baseline_test.zig");
    _ = @import("suppress_scan_test.zig");
    _ = @import("sync_hints_test.zig");
    _ = @import("suppress_meridian_test.zig");
    _ = @import("report_toon_test.zig");
}
