const std = @import("std");
const ztoro = @import("ztoro");

pub fn main() void {
    var stdin_buffer: [1024]u8 = undefined;
    var stdin_reader = std.fs.File.stdin().reader(&stdin_buffer);
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.fs.File.stdout().writer(&stdout_buffer);
    var stderr_buffer: [4096]u8 = undefined;
    var stderr_writer = std.fs.File.stderr().writer(&stderr_buffer);
    const io: ztoro.Io = .{
        .out = &stdout_writer.interface,
        .err = &stderr_writer.interface,
    };

    const allocator = std.heap.page_allocator;
    const args = std.process.argsAlloc(allocator) catch {
        ztoro.printError(io.err, error.OutOfMemory) catch {};
        io.err.flush() catch {};
        std.process.exit(1);
    };
    defer std.process.argsFree(allocator, args);

    const action = ztoro.parseCliAction(args) catch |err| {
        ztoro.printError(io.err, err) catch {};
        io.err.flush() catch {};
        std.process.exit(1);
    };

    switch (action) {
        .help => {
            ztoro.printTitle(io.out) catch {};
            ztoro.printUsage(io.out) catch {};
            io.out.flush() catch {};
            return;
        },
        .login => {
            ztoro.printTitle(io.out) catch {};
            io.out.flush() catch {};
            ztoro.runLogin(io, &stdin_reader.interface) catch |err| {
                ztoro.printError(io.err, err) catch {};
                io.err.flush() catch {};
                std.process.exit(1);
            };
        },
        .logout => {
            ztoro.printTitle(io.out) catch {};
            io.out.flush() catch {};
            ztoro.runLogout(io) catch |err| {
                ztoro.printError(io.err, err) catch {};
                io.err.flush() catch {};
                std.process.exit(1);
            };
        },
        .status => {
            ztoro.printTitle(io.out) catch {};
            io.out.flush() catch {};
            ztoro.runStatus(io) catch |err| {
                ztoro.printError(io.err, err) catch {};
                io.err.flush() catch {};
                std.process.exit(1);
            };
        },
        .tui => |options| ztoro.runTuiWithOptions(options, io, &stdin_reader.interface) catch |err| {
            ztoro.printError(io.err, err) catch {};
            io.err.flush() catch {};
            std.process.exit(1);
        },
        .run => |options| {
            ztoro.printTitle(io.out) catch {};
            io.out.flush() catch {};
            ztoro.runWithOptions(options, io) catch |err| {
            ztoro.printError(io.err, err) catch {};
            io.err.flush() catch {};
            std.process.exit(1);
            };
        },
    }

    io.err.flush() catch {};
}
