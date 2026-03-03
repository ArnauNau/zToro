const std = @import("std");
const api = @import("api.zig");
const domain = @import("domain.zig");
const ui = @import("ui.zig");

pub const RunOptions = struct {
    debug_http: bool = false,
};

pub const CliAction = union(enum) {
    run: RunOptions,
    help,
};

pub fn runWithOptions(options: RunOptions, io: ui.Io) !void {
    const allocator = std.heap.page_allocator;

    const api_key = try api.getRequiredEnv(allocator, "ETORO_API_KEY", error.MissingApiKey);
    defer allocator.free(api_key);

    const user_key = try api.getRequiredEnv(allocator, "ETORO_USER_KEY", error.MissingUserKey);
    defer allocator.free(user_key);

    const base_url_owned = try api.getOptionalEnvOwned(allocator, "ETORO_API_BASE_URL");
    defer if (base_url_owned) |value| allocator.free(value);

    const base_url = std.mem.trimRight(u8, base_url_owned orelse api.default_api_base_url, "/");
    const request_id = try api.generateRequestId(allocator);
    defer allocator.free(request_id);

    var client: std.http.Client = .{ .allocator = allocator };
    defer client.deinit();

    const extra_headers = [_]std.http.Header{
        .{ .name = "accept", .value = "application/json" },
        .{ .name = "x-api-key", .value = api_key },
        .{ .name = "x-user-key", .value = user_key },
        .{ .name = "x-request-id", .value = request_id },
        .{ .name = "user-agent", .value = "ztoro/0.1" },
    };

    var portfolio = try api.fetchPortfolio(
        allocator,
        &client,
        base_url,
        &extra_headers,
        options.debug_http,
        io.err,
    );
    defer portfolio.deinit();

    const stats = try domain.computePortfolioStats(portfolio.value);
    var largest_details: domain.InstrumentDetails = .{};
    defer largest_details.deinit(allocator);

    if (stats.largest_instrument_id) |instrument_id| {
        largest_details = api.fetchInstrumentDetails(
            allocator,
            &client,
            base_url,
            &extra_headers,
            options.debug_http,
            io.err,
            instrument_id,
        ) catch .{};
    }

    try ui.writePortfolioReport(io.out, stats, largest_details);
}

pub fn parseCliAction(args: []const []const u8) !CliAction {
    var options: RunOptions = .{};

    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--debug") or std.mem.eql(u8, arg, "--debug-http")) {
            options.debug_http = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            return .help;
        }
        return error.InvalidArgument;
    }

    return .{ .run = options };
}

test "parse cli action" {
    const action = try parseCliAction(&.{ "ztoro", "--debug" });

    switch (action) {
        .run => |options| try std.testing.expect(options.debug_http),
        .help => return error.TestUnexpectedResult,
    }
}

test "parse cli help" {
    const action = try parseCliAction(&.{ "ztoro", "--help" });

    switch (action) {
        .help => {},
        .run => return error.TestUnexpectedResult,
    }
}
