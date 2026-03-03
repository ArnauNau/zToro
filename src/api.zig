const std = @import("std");
const domain = @import("domain.zig");

pub const default_api_base_url = "https://public-api.etoro.com";

const portfolio_path = "/api/v1/trading/info/real/pnl";
const instrument_metadata_path = "/api/v1/market-data/instruments?instrumentIds={d}";
const instrument_types_path = "/api/v1/market-data/instrument-types";
const ansi_reset = "\x1b[0m";
const ansi_dim = "\x1b[2m";

pub fn getRequiredEnv(allocator: std.mem.Allocator, key: []const u8, missing_error: anyerror) ![]u8 {
    return std.process.getEnvVarOwned(allocator, key) catch |err| switch (err) {
        error.EnvironmentVariableNotFound => return missing_error,
        else => return err,
    };
}

pub fn getOptionalEnvOwned(allocator: std.mem.Allocator, key: []const u8) !?[]u8 {
    return std.process.getEnvVarOwned(allocator, key) catch |err| switch (err) {
        error.EnvironmentVariableNotFound => null,
        else => return err,
    };
}

pub fn generateRequestId(allocator: std.mem.Allocator) ![]u8 {
    var bytes: [16]u8 = undefined;
    std.crypto.random.bytes(&bytes);

    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    return std.fmt.allocPrint(
        allocator,
        "{x:0>2}{x:0>2}{x:0>2}{x:0>2}-{x:0>2}{x:0>2}-{x:0>2}{x:0>2}-{x:0>2}{x:0>2}-{x:0>2}{x:0>2}{x:0>2}{x:0>2}{x:0>2}{x:0>2}",
        .{
            bytes[0],  bytes[1],  bytes[2],  bytes[3],
            bytes[4],  bytes[5],  bytes[6],  bytes[7],
            bytes[8],  bytes[9],  bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15],
        },
    );
}

pub fn fetchPortfolio(
    allocator: std.mem.Allocator,
    client: *std.http.Client,
    base_url: []const u8,
    headers: []const std.http.Header,
    debug_http: bool,
    stderr: *std.Io.Writer,
) !std.json.Parsed(std.json.Value) {
    const request_url = try std.fmt.allocPrint(allocator, "{s}{s}", .{ base_url, portfolio_path });
    defer allocator.free(request_url);

    const response_body = try fetchJsonBody(allocator, client, request_url, headers, debug_http, stderr);
    defer allocator.free(response_body.body);

    if (response_body.status != .ok) {
        try printHttpFailure(stderr, response_body.status, response_body.body);
        return error.UnexpectedHttpStatus;
    }

    return std.json.parseFromSlice(std.json.Value, allocator, response_body.body, .{});
}

pub fn fetchInstrumentDetails(
    allocator: std.mem.Allocator,
    client: *std.http.Client,
    base_url: []const u8,
    headers: []const std.http.Header,
    debug_http: bool,
    stderr: *std.Io.Writer,
    instrument_id: i64,
) !domain.InstrumentDetails {
    const metadata_url = try std.fmt.allocPrint(allocator, "{s}" ++ instrument_metadata_path, .{ base_url, instrument_id });
    defer allocator.free(metadata_url);

    const metadata_body = try fetchJsonBody(allocator, client, metadata_url, headers, debug_http, stderr);
    defer allocator.free(metadata_body.body);

    if (metadata_body.status != .ok) return .{};

    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, metadata_body.body, .{});
    defer parsed.deinit();

    const metadata = domain.firstObjectFromResponse(parsed.value) orelse return .{};

    var details: domain.InstrumentDetails = .{};
    errdefer details.deinit(allocator);

    if (domain.stringFromObjectKeys(metadata, &.{
        "instrumentDisplayName",
        "displayName",
        "symbolFull",
        "internalSymbolFull",
        "name",
    })) |value| {
        details.display_name = try allocator.dupe(u8, value);
    }

    if (domain.stringFromObjectKeys(metadata, &.{
        "symbolFull",
        "internalSymbolFull",
        "symbol",
        "ticker",
    })) |value| {
        details.symbol = try allocator.dupe(u8, value);
    }

    const type_id = domain.intFromObjectKeys(metadata, &.{
        "instrumentTypeId",
        "instrumentTypeID",
        "assetClassId",
    }) orelse return details;

    details.type_label = try fetchInstrumentTypeLabel(allocator, client, base_url, headers, debug_http, stderr, type_id);
    return details;
}

const FetchedBody = struct {
    status: std.http.Status,
    body: []u8,
};

fn fetchInstrumentTypeLabel(
    allocator: std.mem.Allocator,
    client: *std.http.Client,
    base_url: []const u8,
    headers: []const std.http.Header,
    debug_http: bool,
    stderr: *std.Io.Writer,
    type_id: i64,
) !?[]u8 {
    const types_url = try std.fmt.allocPrint(allocator, "{s}{s}", .{ base_url, instrument_types_path });
    defer allocator.free(types_url);

    const types_body = try fetchJsonBody(allocator, client, types_url, headers, debug_http, stderr);
    defer allocator.free(types_body.body);

    if (types_body.status != .ok) return null;

    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, types_body.body, .{});
    defer parsed.deinit();

    const items = domain.firstArrayFromResponse(parsed.value) orelse return null;
    for (items) |item| {
        if (item != .object) continue;

        const item_type_id = domain.intFromObjectKeys(item, &.{
            "instrumentTypeId",
            "instrumentTypeID",
            "id",
        }) orelse continue;
        if (item_type_id != type_id) continue;

        const label = domain.stringFromObjectKeys(item, &.{
            "displayName",
            "instrumentTypeName",
            "name",
        }) orelse continue;
        return try allocator.dupe(u8, label);
    }

    return null;
}

fn fetchJsonBody(
    allocator: std.mem.Allocator,
    client: *std.http.Client,
    request_url: []const u8,
    headers: []const std.http.Header,
    debug_http: bool,
    stderr: *std.Io.Writer,
) !FetchedBody {
    var response_body: std.Io.Writer.Allocating = .init(allocator);
    defer response_body.deinit();

    if (debug_http) {
        try printDebugRequest(stderr, .GET, request_url, headers);
    }

    const result = try client.fetch(.{
        .location = .{ .url = request_url },
        .method = .GET,
        .response_writer = &response_body.writer,
        .extra_headers = headers,
    });

    if (debug_http) {
        try printDebugResponse(stderr, result.status, response_body.written());
    }

    return .{
        .status = result.status,
        .body = try allocator.dupe(u8, response_body.written()),
    };
}

fn printHttpFailure(stderr: *std.Io.Writer, status: std.http.Status, body: []const u8) !void {
    const trimmed_body = std.mem.trim(u8, body, " \r\n\t");
    try stderr.print("eToro API returned HTTP {d} ({s}).\n", .{ @intFromEnum(status), @tagName(status) });
    if (trimmed_body.len != 0) {
        try stderr.print("{s}\n", .{trimmed_body});
    }
}

fn printDebugRequest(stderr: *std.Io.Writer, method: std.http.Method, request_url: []const u8, headers: []const std.http.Header) !void {
    try stderr.print("{s}>>> {s} {s}{s}\n", .{ ansi_dim, @tagName(method), request_url, ansi_reset });
    for (headers) |header| {
        if (isSensitiveHeader(header.name)) {
            try stderr.print("{s}>>> {s}: <redacted ({d} chars)>{s}\n", .{ ansi_dim, header.name, header.value.len, ansi_reset });
        } else {
            try stderr.print("{s}>>> {s}: {s}{s}\n", .{ ansi_dim, header.name, header.value, ansi_reset });
        }
    }
    try stderr.flush();
}

fn printDebugResponse(stderr: *std.Io.Writer, status: std.http.Status, body: []const u8) !void {
    try stderr.print("{s}<<< HTTP {d} ({s}){s}\n", .{ ansi_dim, @intFromEnum(status), @tagName(status), ansi_reset });
    if (body.len == 0) {
        try stderr.print("{s}<<< <empty body>{s}\n", .{ ansi_dim, ansi_reset });
    } else {
        try stderr.print("{s}<<< {s}{s}\n", .{ ansi_dim, body, ansi_reset });
    }
    try stderr.flush();
}

fn isSensitiveHeader(name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, "x-api-key") or
        std.ascii.eqlIgnoreCase(name, "x-user-key");
}
