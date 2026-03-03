const std = @import("std");
const domain = @import("domain.zig");

const ansi_reset = "\x1b[0m";
const ansi_green = "\x1b[32m";
const ansi_red = "\x1b[31m";

pub const Io = struct {
    out: *std.Io.Writer,
    err: *std.Io.Writer,
};

pub fn printTitle(out: *std.Io.Writer) !void {
    try out.print("\x1b[1;32mzToro{s}\n", .{ansi_reset});
}

pub fn printUsage(out: *std.Io.Writer) !void {
    try out.print(
        \\Usage: ztoro [--debug]
        \\  --debug, --debug-http  Print the HTTP request and raw response
        \\  -h, --help             Show this help
        \\
    , .{});
}

pub fn printError(stderr: *std.Io.Writer, err: anyerror) !void {
    switch (err) {
        error.MissingApiKey => try stderr.print("Set ETORO_API_KEY before running the app.\n", .{}),
        error.MissingUserKey => try stderr.print("Set ETORO_USER_KEY before running the app.\n", .{}),
        error.InvalidPortfolioShape => try stderr.print("The API response did not include recognizable portfolio data.\n", .{}),
        error.InvalidArgument => try stderr.print("Unknown flag. Run with --help for usage.\n", .{}),
        error.UnexpectedHttpStatus => {},
        else => try stderr.print("error: {s}\n", .{@errorName(err)}),
    }
}

pub fn writePortfolioReport(
    stdout: *std.Io.Writer,
    stats: domain.PortfolioStats,
    largest_details: domain.InstrumentDetails,
) !void {
    try stdout.print("eToro Real Portfolio\n", .{});
    try stdout.print("Positions: {d}\n", .{stats.positions});
    try stdout.print("Invested:  {d:.2}\n", .{stats.invested});
    try stdout.print("Holdings:  {d:.2}\n", .{stats.market_value});
    if (stats.cash) |cash| {
        try stdout.print("Cash:      {d:.2}\n", .{cash});
        try stdout.print("Net value: {d:.2}\n", .{stats.market_value + cash});
    }
    if (stats.pnl_pct) |pnl_pct| {
        const pct_color = if (pnl_pct > 0) ansi_green else if (pnl_pct < 0) ansi_red else "";
        const pct_reset = if (pct_color.len != 0) ansi_reset else "";
        try stdout.print("P/L:       {d:.2} ({s}{d:.2}%{s})\n", .{ stats.pnl, pct_color, pnl_pct, pct_reset });
    } else {
        try stdout.print("P/L:       {d:.2}\n", .{stats.pnl});
    }
    try stdout.print("Winners:   {d}\n", .{stats.winners});
    try stdout.print("Losers:    {d}\n", .{stats.losers});
    try stdout.print("Flat:      {d}\n", .{stats.flat});

    if (largest_details.display_name) |display_name| {
        if (largest_details.symbol) |symbol| {
            try stdout.print("Largest instrument: {s} ({s})\n", .{ display_name, symbol });
        } else {
            try stdout.print("Largest instrument: {s}\n", .{display_name});
        }
    } else if (stats.largest_label.len != 0) {
        try stdout.print("Largest instrument: {s}\n", .{stats.largest_label});
    } else if (stats.largest_instrument_id) |instrument_id| {
        try stdout.print("Largest instrument: instrument #{d}\n", .{instrument_id});
    }

    if (stats.largest_market_value > 0) {
        const resolved_label = largestReportLabel(stats, largest_details);
        if (resolved_label) |label| {
            if (stats.largest_weight_pct) |weight| {
                try stdout.print("Largest position: {s} ({d:.2}, {d:.2}% of holdings)\n", .{
                    label,
                    stats.largest_market_value,
                    weight,
                });
            } else {
                try stdout.print("Largest position: {s} ({d:.2})\n", .{ label, stats.largest_market_value });
            }
        } else if (stats.largest_instrument_id) |instrument_id| {
            if (stats.largest_weight_pct) |weight| {
                try stdout.print("Largest position: instrument #{d} ({d:.2}, {d:.2}% of holdings)\n", .{
                    instrument_id,
                    stats.largest_market_value,
                    weight,
                });
            } else {
                try stdout.print("Largest position: instrument #{d} ({d:.2})\n", .{ instrument_id, stats.largest_market_value });
            }
        } else {
            if (stats.largest_weight_pct) |weight| {
                try stdout.print("Largest position: Unnamed ({d:.2}, {d:.2}% of holdings)\n", .{
                    stats.largest_market_value,
                    weight,
                });
            } else {
                try stdout.print("Largest position: Unnamed ({d:.2})\n", .{stats.largest_market_value});
            }
        }

        if (largest_details.type_label) |type_label| {
            try stdout.print("Instrument type:   {s}\n", .{type_label});
        }
    }

    try stdout.flush();
}

fn largestReportLabel(stats: domain.PortfolioStats, largest_details: domain.InstrumentDetails) ?[]const u8 {
    if (stats.largest_label.len != 0) return stats.largest_label;
    if (largest_details.symbol) |value| return value;
    if (largest_details.display_name) |value| return value;
    return null;
}
