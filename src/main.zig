const std = @import("std");
const rl = @import("raylib");

const CHIP8_WIDTH = 64;
const CHIP8_HEIGHT = 32;
const SCALE = 20;

const SCREEN_WIDTH = CHIP8_WIDTH * SCALE;
const SCREEN_HEIGHT = CHIP8_HEIGHT * SCALE;

// https://lospec.com/palette-list
const FG_COLOR: rl.Color = .{ .r = 0xff, .g = 0x00, .b = 0xff, .a = 0xff };
const BG_COLOR: rl.Color = .{ .r = 0x12, .g = 0x12, .b = 0x20, .a = 0xff };

const Chip8 = struct {
    memory: [4096]u8, // 4kb ram
    display: [CHIP8_WIDTH * CHIP8_HEIGHT]bool, // 64x32 binary pixels
    pc: u16, // program counter - points at current instruction in memory
    i: u16, // index register - point to locations in memory
    v: [16]u8, // variable registers V0 through VF (0..15), VF is also used as a flag register
    stack: [16]u16,
    delay_timer: u8, // decremented at a rate of 60 Hz until it reaches 0
    sound_timer: u8, // functions like the delay timer and gives off a beeping sound if not 0
};
// TODO: Better zig way to init? what about defaults?
fn init_chip8() Chip8 {
    // return Chip8{
    //     .memory = [_]u8{0} ** 4096,
    //     .display = [_]bool{false} ** (CHIP8_WIDTH * CHIP8_HEIGHT),
    //     .pc = 0x200,
    //     .i = 0,
    //     .v = [_]u8{0} ** 16,
    //     .stack = [_]u16{0} ** 16,
    //     .delay_timer = 0, // 255?
    //     .sound_timer = 0, // 255?
    // };

    // var chip8 = std.mem.zeroes(Chip8);
    // chip8.pc = 0x200;
    // return chip8;

    return std.mem.zeroInit(Chip8, .{ .pc = 0x200 });
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();

    const allocator = gpa.allocator();

    // Parse rom path from cli: i.e. `zig build run -- 'roms/IBM Logo.ch8'`
    const rom_path = try get_rom_path_from_cli_args(allocator);
    defer allocator.free(rom_path);

    // Load rom into chip8 memory
    var chip8 = init_chip8();
    const rom_size = try load_rom(rom_path, &chip8);

    // Print rom bytes
    std.debug.print("ROM path = '{s}'\n", .{rom_path});
    print_memory(&chip8, rom_size, false);

    // Raylib init
    rl.setTargetFPS(60);
    rl.setTraceLogLevel(.warning);
    rl.initWindow(SCREEN_WIDTH, SCREEN_HEIGHT, "raylib+zig test");
    defer rl.closeWindow();

    // Set up chip8 texture
    const chip8_render = try rl.loadRenderTexture(CHIP8_WIDTH, CHIP8_HEIGHT);
    rl.beginTextureMode(chip8_render);
    rl.clearBackground(BG_COLOR);
    rl.endTextureMode();

    while (!rl.windowShouldClose()) {
        const instruction: u16 =
            (@as(u16, chip8.memory[chip8.pc]) << 8) |
            @as(u16, chip8.memory[chip8.pc + 1]);
        std.debug.print("Instruction: {X:0>4}\n", .{instruction});

        chip8.pc += 2;

        const nibble1 = (instruction >> 12) & 0xF;
        const nibble2 = (instruction >> 8) & 0xF;
        const nibble3 = (instruction >> 4) & 0xF;
        const nibble4 = (instruction >> 0) & 0xF;

        const X = nibble2;
        const Y = nibble3;
        const N = nibble4;
        const NNN = instruction & 0x0FFF;
        const NN = instruction & 0x00FF;

        // 00E0 (clear screen)
        // 1NNN (jump)
        // 6XNN (set register VX)
        // 7XNN (add value to register VX)
        // ANNN (set index register I)
        // DXYN (display/draw)
        switch (nibble1) {
            0x0 => {
                if (instruction == 0x00e0) std.debug.print("clear screen\n", .{});
            },
            0x1 => {
                std.debug.print("jump to {X:0>3}\n", .{NNN});
            },
            0x6 => {
                std.debug.print("set register V{X} to {X:0>2}\n", .{ X, NN });
            },
            0x7 => {
                std.debug.print("add {X:0>2} to register V{X}\n", .{ NN, X });
            },
            0xA => {
                std.debug.print("set index register to {X:0>3}\n", .{NNN});
            },
            0xD => {
                std.debug.print("draw - x: {X:0}, y: {X:0}, n: {X:0}\n", .{ X, Y, N });
            },
            else => {
                break;
            },
        }

        // TODO: Just use and update image instead of render texture?
        rl.beginDrawing();
        rl.clearBackground(.blank);
        rl.drawTextureEx(chip8_render.texture, .{ .x = 0, .y = 0 }, 0, SCALE, .white);
        rl.endDrawing();
    }
}

fn get_rom_path_from_cli_args(allocator: std.mem.Allocator) ![:0]const u8 {
    var args = try std.process.argsWithAllocator(allocator);
    defer args.deinit();

    _ = args.next(); // Skip program name

    if (args.next()) |rom_path| {
        return try clone_to_null_terminated(allocator, rom_path);
    } else {
        return error.InvalidArguments;
    }
}

// Need this on windows to have null terminated path for loading
fn clone_to_null_terminated(allocator: std.mem.Allocator, bytes: []const u8) ![:0]const u8 {
    var buffer = try allocator.alloc(u8, bytes.len + 1);
    @memcpy(buffer[0..bytes.len], bytes);
    buffer[bytes.len] = 0;
    return buffer[0..bytes.len :0];
}

fn load_rom(rom_path: [:0]const u8, chip8: *Chip8) !usize {
    const rom_file = try std.fs.cwd().openFile(rom_path, .{});
    defer rom_file.close();

    const rom_size = try rom_file.getEndPos();
    if (rom_size > 4096 - 0x200) return error.FileTooBig;

    // TODO: Should I zero out the memory first? I.e. when loading multiple roms
    _ = try rom_file.readAll(chip8.memory[0x200..]);

    return rom_size;
}

// https://en.wikipedia.org/wiki/CHIP-8#Memory
// the CHIP-8 interpreter itself occupies the first 512 bytes of the memory space on these machines.
// For this reason, most programs written for the original system begin at memory location 512 (0x200)
// and do not access any of the memory below the location 512 (0x200). The uppermost 256 bytes
// (0xF00-0xFFF) are reserved for display refresh, and the 96 bytes below that (0xEA0-0xEFF) were
// reserved for the call stack, internal use, and other variables.
fn print_memory(chip8: *const Chip8, rom_size: usize, print_reserved: bool) void {
    const bytes_per_line = 16;

    if (print_reserved) {
        std.debug.print("--- Reserved Memory (0x000–0x1FF) ---\n", .{});
        for (chip8.memory[0..0x200], 0..) |byte, i| {
            if (i % bytes_per_line == 0) {
                std.debug.print("[0x {X:0>3}-{X:0>3}] ", .{ i, i + bytes_per_line - 1 });
            }
            std.debug.print("{X:0>2} ", .{byte});
            if ((i + 1) % bytes_per_line == 0) std.debug.print("\n", .{});
        }
    }

    std.debug.print("--- ROM Region (0x200–0x{X}) ---\n", .{0x200 + rom_size - 1});
    for (chip8.memory[0x200 .. 0x200 + rom_size], 0..) |byte, i| {
        const addr = 0x200 + i;
        if (i % bytes_per_line == 0) {
            std.debug.print("[0x {X:0>3}-{X:0>3}] ", .{ addr, addr + bytes_per_line - 1 });
        }
        std.debug.print("{X:0>2} ", .{byte});
        if ((i + 1) % bytes_per_line == 0) std.debug.print("\n", .{});
    }

    std.debug.print("\n", .{});
}
