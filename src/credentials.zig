const std = @import("std");
const builtin = @import("builtin");

const service_name = "com.ztoro.credentials";

pub const CredentialKind = enum {
    api_key,
    user_key,
};

pub const Presence = struct {
    env_override: bool,
    keychain_item: bool,
};

pub fn envVarName(kind: CredentialKind) []const u8 {
    return switch (kind) {
        .api_key => "ETORO_API_KEY",
        .user_key => "ETORO_USER_KEY",
    };
}

pub fn label(kind: CredentialKind) []const u8 {
    return switch (kind) {
        .api_key => "API key",
        .user_key => "User key",
    };
}

pub fn keychainSupported() bool {
    return builtin.os.tag == .macos;
}

pub fn loadCredential(allocator: std.mem.Allocator, kind: CredentialKind) !?[]u8 {
    if (try getEnvOverrideOwned(allocator, kind)) |value| return value;
    if (!keychainSupported()) return null;
    return loadFromKeychain(allocator, kind);
}

pub fn getEnvOverrideOwned(allocator: std.mem.Allocator, kind: CredentialKind) !?[]u8 {
    return std.process.getEnvVarOwned(allocator, envVarName(kind)) catch |err| switch (err) {
        error.EnvironmentVariableNotFound => null,
        else => return err,
    };
}

pub fn presence(allocator: std.mem.Allocator, kind: CredentialKind) !Presence {
    return .{
        .env_override = try std.process.hasNonEmptyEnvVar(allocator, envVarName(kind)),
        .keychain_item = if (keychainSupported()) try hasKeychainItem(allocator, kind) else false,
    };
}

pub fn storeCredential(allocator: std.mem.Allocator, kind: CredentialKind, value: []const u8) !void {
    if (!keychainSupported()) return error.KeychainUnsupported;

    const result = try std.process.Child.run(.{
        .allocator = allocator,
        .argv = &.{
            "security",
            "add-generic-password",
            "-U",
            "-a",
            envVarName(kind),
            "-s",
            service_name,
            "-w",
            value,
        },
        .max_output_bytes = 16 * 1024,
    });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    switch (result.term) {
        .Exited => |code| {
            if (code == 0) return;
            return error.KeychainCommandFailed;
        },
        else => return error.KeychainCommandFailed,
    }
}

pub fn deleteCredential(allocator: std.mem.Allocator, kind: CredentialKind) !void {
    if (!keychainSupported()) return error.KeychainUnsupported;

    const result = try std.process.Child.run(.{
        .allocator = allocator,
        .argv = &.{
            "security",
            "delete-generic-password",
            "-a",
            envVarName(kind),
            "-s",
            service_name,
        },
        .max_output_bytes = 16 * 1024,
    });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    switch (result.term) {
        .Exited => |code| {
            if (code == 0 or isKeychainNotFound(result.stderr)) return;
            return error.KeychainCommandFailed;
        },
        else => return error.KeychainCommandFailed,
    }
}

fn hasKeychainItem(allocator: std.mem.Allocator, kind: CredentialKind) !bool {
    const result = try std.process.Child.run(.{
        .allocator = allocator,
        .argv = &.{
            "security",
            "find-generic-password",
            "-a",
            envVarName(kind),
            "-s",
            service_name,
            "-w",
        },
        .max_output_bytes = 16 * 1024,
    });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    switch (result.term) {
        .Exited => |code| {
            if (code == 0) return true;
            if (isKeychainNotFound(result.stderr)) return false;
            return error.KeychainCommandFailed;
        },
        else => return error.KeychainCommandFailed,
    }
}

fn loadFromKeychain(allocator: std.mem.Allocator, kind: CredentialKind) !?[]u8 {
    const result = try std.process.Child.run(.{
        .allocator = allocator,
        .argv = &.{
            "security",
            "find-generic-password",
            "-a",
            envVarName(kind),
            "-s",
            service_name,
            "-w",
        },
        .max_output_bytes = 16 * 1024,
    });
    defer allocator.free(result.stderr);

    switch (result.term) {
        .Exited => |code| {
            if (code == 0) {
                defer allocator.free(result.stdout);
                const trimmed = std.mem.trimRight(u8, result.stdout, "\r\n");
                return try allocator.dupe(u8, trimmed);
            }
            defer allocator.free(result.stdout);
            if (isKeychainNotFound(result.stderr)) return null;
            return error.KeychainCommandFailed;
        },
        else => {
            allocator.free(result.stdout);
            return error.KeychainCommandFailed;
        },
    }
}

fn isKeychainNotFound(stderr: []const u8) bool {
    return std.mem.indexOf(u8, stderr, "could not be found") != null or
        std.mem.indexOf(u8, stderr, "could not be found in the keychain") != null or
        std.mem.indexOf(u8, stderr, "The specified item could not be found in the keychain") != null;
}

test "env var metadata" {
    try std.testing.expectEqualStrings("ETORO_API_KEY", envVarName(.api_key));
    try std.testing.expectEqualStrings("ETORO_USER_KEY", envVarName(.user_key));
}
