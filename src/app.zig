const std = @import("std");
const api = @import("api.zig");
const credentials = @import("credentials.zig");
const domain = @import("domain.zig");
const ui = @import("ui.zig");

pub const RunOptions = struct {
    debug_http: bool = false,
    interactive: bool = true,
};

pub const CliAction = union(enum) {
    tui: RunOptions,
    run: RunOptions,
    login,
    logout,
    status,
    help,
};

pub fn runWithOptions(options: RunOptions, io: ui.Io) !void {
    var session = try Session.init(options, io);
    defer session.deinit();
    try session.renderPortfolioSummary();
}

pub fn runTuiWithOptions(options: RunOptions, io: ui.Io, input: *std.Io.Reader) !void {
    var session = try Session.init(options, io);
    defer session.deinit();

    while (true) {
        try ui.renderHome(io.out, options.debug_http);
        const choice = (try readLine(input)) orelse return;

        if (std.mem.eql(u8, choice, "1")) {
            try session.renderPortfolioSummary();
            _ = try readLine(input);
            continue;
        }

        if (std.mem.eql(u8, choice, "2")) {
            try ui.renderInstrumentPrompt(io.out);
            const raw_id = (try readLine(input)) orelse return;
            if (raw_id.len == 0) continue;

            const instrument_id = std.fmt.parseInt(i64, raw_id, 10) catch {
                try ui.renderTransientMessage(io.out, "Invalid input", "Instrument ID must be a whole number.");
                _ = try readLine(input);
                continue;
            };

            var details = try session.lookupInstrument(instrument_id);
            defer details.deinit(session.allocator);
            try ui.renderInstrumentDetailsScreen(io.out, instrument_id, details);
            _ = try readLine(input);
            continue;
        }

        if (std.mem.eql(u8, choice, "q") or std.mem.eql(u8, choice, "Q")) return;

        try ui.renderTransientMessage(io.out, "Unknown option", "Select 1, 2, or q.");
        _ = try readLine(input);
    }
}

pub fn runLogin(io: ui.Io, input: *std.Io.Reader) !void {
    if (!credentials.keychainSupported()) return error.KeychainUnsupported;

    const allocator = std.heap.page_allocator;

    try ui.writeCredentialPrompt(io.out, credentials.label(.api_key), credentials.envVarName(.api_key));
    const api_key = try readSecretLine(allocator, io, input);
    defer allocator.free(api_key);
    if (api_key.len == 0) return error.EmptySecret;

    try ui.writeCredentialPrompt(io.out, credentials.label(.user_key), credentials.envVarName(.user_key));
    const user_key = try readSecretLine(allocator, io, input);
    defer allocator.free(user_key);
    if (user_key.len == 0) return error.EmptySecret;

    try credentials.storeCredential(allocator, .api_key, api_key);
    try credentials.storeCredential(allocator, .user_key, user_key);

    try ui.writeCredentialSaved(io.out);
    try io.out.flush();
}

pub fn runLogout(io: ui.Io) !void {
    const allocator = std.heap.page_allocator;
    if (!credentials.keychainSupported()) return error.KeychainUnsupported;

    try credentials.deleteCredential(allocator, .api_key);
    try credentials.deleteCredential(allocator, .user_key);

    try ui.writeCredentialDeleted(io.out);
    try io.out.flush();
}

pub fn runStatus(io: ui.Io) !void {
    const allocator = std.heap.page_allocator;

    const api_key_presence = try credentials.presence(allocator, .api_key);
    const user_key_presence = try credentials.presence(allocator, .user_key);

    try ui.writeCredentialStatus(io.out, api_key_presence, user_key_presence, credentials.keychainSupported());
    try io.out.flush();
}

pub fn parseCliAction(args: []const []const u8) !CliAction {
    var options: RunOptions = .{};
    var mode: enum { default, login, logout, status } = .default;

    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "login")) {
            if (mode != .default) return error.InvalidArgument;
            mode = .login;
            continue;
        }
        if (std.mem.eql(u8, arg, "logout")) {
            if (mode != .default) return error.InvalidArgument;
            mode = .logout;
            continue;
        }
        if (std.mem.eql(u8, arg, "status")) {
            if (mode != .default) return error.InvalidArgument;
            mode = .status;
            continue;
        }
        if (std.mem.eql(u8, arg, "--debug") or std.mem.eql(u8, arg, "--debug-http")) {
            if (mode != .default) return error.InvalidArgument;
            options.debug_http = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--once")) {
            if (mode != .default) return error.InvalidArgument;
            options.interactive = false;
            continue;
        }
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            return .help;
        }
        return error.InvalidArgument;
    }

    switch (mode) {
        .login => return .login,
        .logout => return .logout,
        .status => return .status,
        .default => {},
    }
    if (options.interactive) return .{ .tui = options };
    return .{ .run = options };
}

const Session = struct {
    allocator: std.mem.Allocator,
    options: RunOptions,
    io: ui.Io,
    client: std.http.Client,
    base_url_owned: ?[]u8,
    api_key: []u8,
    user_key: []u8,
    request_id: []u8,
    base_url: []const u8,
    headers: [5]std.http.Header,

    fn init(options: RunOptions, io: ui.Io) !Session {
        const allocator = std.heap.page_allocator;
        const api_key = try credentials.loadCredential(allocator, .api_key) orelse return error.MissingApiKey;
        errdefer allocator.free(api_key);

        const user_key = try credentials.loadCredential(allocator, .user_key) orelse return error.MissingUserKey;
        errdefer allocator.free(user_key);

        const base_url_owned = try api.getOptionalEnvOwned(allocator, "ETORO_API_BASE_URL");
        errdefer if (base_url_owned) |value| allocator.free(value);

        const request_id = try api.generateRequestId(allocator);
        errdefer allocator.free(request_id);

        const base_url = std.mem.trimRight(u8, base_url_owned orelse api.default_api_base_url, "/");

        return .{
            .allocator = allocator,
            .options = options,
            .io = io,
            .client = .{ .allocator = allocator },
            .base_url_owned = base_url_owned,
            .api_key = api_key,
            .user_key = user_key,
            .request_id = request_id,
            .base_url = base_url,
            .headers = .{
                .{ .name = "accept", .value = "application/json" },
                .{ .name = "x-api-key", .value = api_key },
                .{ .name = "x-user-key", .value = user_key },
                .{ .name = "x-request-id", .value = request_id },
                .{ .name = "user-agent", .value = "ztoro/0.1" },
            },
        };
    }

    fn deinit(self: *Session) void {
        self.client.deinit();
        if (self.base_url_owned) |value| self.allocator.free(value);
        self.allocator.free(self.api_key);
        self.allocator.free(self.user_key);
        self.allocator.free(self.request_id);
    }

    fn renderPortfolioSummary(self: *Session) !void {
        var portfolio = try api.fetchPortfolio(
            self.allocator,
            &self.client,
            self.base_url,
            &self.headers,
            self.options.debug_http,
            self.io.err,
        );
        defer portfolio.deinit();

        const stats = try domain.computePortfolioStats(portfolio.value);
        var largest_details: domain.InstrumentDetails = .{};
        defer largest_details.deinit(self.allocator);

        if (stats.largest_instrument_id) |instrument_id| {
            largest_details = api.fetchInstrumentDetails(
                self.allocator,
                &self.client,
                self.base_url,
                &self.headers,
                self.options.debug_http,
                self.io.err,
                instrument_id,
            ) catch .{};
        }

        if (self.options.interactive) {
            try ui.renderPortfolioScreen(self.io.out, stats, largest_details);
        } else {
            try ui.writePortfolioReport(self.io.out, stats, largest_details);
            try self.io.out.flush();
        }
    }

    fn lookupInstrument(self: *Session, instrument_id: i64) !domain.InstrumentDetails {
        return api.fetchInstrumentDetails(
            self.allocator,
            &self.client,
            self.base_url,
            &self.headers,
            self.options.debug_http,
            self.io.err,
            instrument_id,
        );
    }
};

fn readLine(input: *std.Io.Reader) !?[]const u8 {
    const line = try input.takeDelimiter('\n');
    const raw = line orelse return null;
    return std.mem.trimRight(u8, raw, "\r");
}

fn readSecretLine(allocator: std.mem.Allocator, io: ui.Io, input: *std.Io.Reader) ![]u8 {
    const stdin_file = std.fs.File.stdin();
    var disabled_echo = false;
    var original_term: std.posix.termios = undefined;

    if (credentials.keychainSupported() and std.posix.isatty(stdin_file.handle)) {
        original_term = try std.posix.tcgetattr(stdin_file.handle);
        var hidden_term = original_term;
        hidden_term.lflag.ECHO = false;
        try std.posix.tcsetattr(stdin_file.handle, .FLUSH, hidden_term);
        disabled_echo = true;
    }
    defer if (disabled_echo) std.posix.tcsetattr(stdin_file.handle, .FLUSH, original_term) catch {};

    const line = (try readLine(input)) orelse return error.EndOfStream;
    if (disabled_echo) {
        try io.out.print("\n", .{});
        try io.out.flush();
    }
    return allocator.dupe(u8, line);
}

test "parse cli action" {
    const action = try parseCliAction(&.{ "ztoro", "--debug" });

    switch (action) {
        .tui => |options| {
            try std.testing.expect(options.debug_http);
            try std.testing.expect(options.interactive);
        },
        .run => return error.TestUnexpectedResult,
        .login => return error.TestUnexpectedResult,
        .logout => return error.TestUnexpectedResult,
        .status => return error.TestUnexpectedResult,
        .help => return error.TestUnexpectedResult,
    }
}

test "parse cli help" {
    const action = try parseCliAction(&.{ "ztoro", "--help" });

    switch (action) {
        .help => {},
        .tui => return error.TestUnexpectedResult,
        .run => return error.TestUnexpectedResult,
        .login => return error.TestUnexpectedResult,
        .logout => return error.TestUnexpectedResult,
        .status => return error.TestUnexpectedResult,
    }
}

test "parse cli once" {
    const action = try parseCliAction(&.{ "ztoro", "--once" });

    switch (action) {
        .run => |options| try std.testing.expect(!options.interactive),
        .tui => return error.TestUnexpectedResult,
        .login => return error.TestUnexpectedResult,
        .logout => return error.TestUnexpectedResult,
        .status => return error.TestUnexpectedResult,
        .help => return error.TestUnexpectedResult,
    }
}

test "parse cli login" {
    const action = try parseCliAction(&.{ "ztoro", "login" });
    switch (action) {
        .login => {},
        else => return error.TestUnexpectedResult,
    }
}
