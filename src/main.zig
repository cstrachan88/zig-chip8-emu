const std = @import("std");

const Chip8 = @import("chip8.zig");
const System = @import("system.zig");

pub fn main() !void {
    // For high performance (but very few safety features!), std.heap.c_allocator may be considered. This,however, has the disadvantage of requiring linking Libc, which can be done with -lc.
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();

    // NOTE: Since chip8 memory is variable, use allocator
    const allocator = gpa.allocator();

    var system = try System.init(800, 600, true);
    defer system.deinit();

    // TODO: Add other quirks and things for the different chip8 systems
    const chip8_options = Chip8.Options{
        .memory_size = 4 * 0x400, // 2kb, 4kb, 64kb (chip8 used 2kb/4kb, superchip uses 4kb, xo-chip up to 64kb)
        .program_start = 0x200,
        .stack_size = 12, // 12 originally, 16 common
        // The final 352 bytes of memory were reserved for “variables and screen refresh” (ie. the CHIP-8 “registers”, stack and a frame buffer). On a COSMAC VIP with 2048 bytes of RAM, this means addresses 0700 to 07FF were reserved; with 4096 bytes of RAM, 0E90 to 0FFF were reserved.
    };

    const chip8 = try Chip8.init(chip8_options, true, allocator);
    defer chip8.deinit(allocator);

    _ = try chip8.load_rom("roms/IBM Logo.ch8", false);

    while (!system.should_close) {
        system.handle_window_events();
        system.render();
        // TODO: Set input
        // TODO: Decrement timer
        // TODO: Execute (~700 cycles per second OR 11 instructions per 60 Hz)
        // TODO: Render
    }

    std.debug.print("Done.\n", .{});
}
