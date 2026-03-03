const std = @import("std");
const ztoro = @import("ztoro");

pub fn main() void {
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.fs.File.stdout().writer(&stdout_buffer);
    var stderr_buffer: [4096]u8 = undefined;
    var stderr_writer = std.fs.File.stderr().writer(&stderr_buffer);
    const io: ztoro.Io = .{
        .out = &stdout_writer.interface,
        .err = &stderr_writer.interface,
    };

    ztoro.printTitle(io.out) catch {};
    io.out.flush() catch {};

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
            ztoro.printUsage(io.out) catch {};
            io.out.flush() catch {};
            return;
        },
        .run => |options| ztoro.runWithOptions(options, io) catch |err| {
            ztoro.printError(io.err, err) catch {};
            io.err.flush() catch {};
            std.process.exit(1);
        },
    }

    io.err.flush() catch {};
}
