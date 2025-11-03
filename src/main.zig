const std = @import("std");
const rl = @import("raylib");

const CHIP8_WIDTH = 64;
const CHIP8_HEIGHT = 32;
const SCALE = 20;

const SCREEN_WIDTH = CHIP8_WIDTH * SCALE;
const SCREEN_HEIGHT = CHIP8_HEIGHT * SCALE;

// https://lospec.com/palette-list/1bit-monitor-glow
const FG_COLOR = [_]u8{ 0xf0, 0xf6, 0xf0 };
const BG_COLOR = [_]u8{ 0x22, 0x23, 0x23 };

const Chip8 = struct {
    memory: [4096]u8, // 4kb ram
    // display: [CHIP8_WIDTH * CHIP8_HEIGHT]bool, // 64x32 binary pixels // TODO: Only need 64x32 bits, currently using 64x32 r8g8b8
    display: [CHIP8_WIDTH * CHIP8_HEIGHT * 3]u8,
    pc: u16, // program counter - points at current instruction in memory
    i: u16, // index register - point to locations in memory
    v: [16]u8, // variable registers V0 through VF (0..15), VF is also used as a flag register
    stack: [16]u16,
    delay_timer: u8, // decremented at a rate of 60 Hz until it reaches 0
    sound_timer: u8, // functions like the delay timer and gives off a beeping sound if not 0
};

// TODO: Better zig way to init? what about defaults?
fn init_chip8() Chip8 {
    return std.mem.zeroInit(Chip8, .{ .pc = 0x200 });
}

const EmulatorError = error{
    NotImplemented,
    InvalidInstruction,
};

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
    rl.initWindow(SCREEN_WIDTH, SCREEN_HEIGHT, "raylib+zig");
    defer rl.closeWindow();

    // Set up chip8 texture
    const chip8_image: rl.Image = .{ .data = @ptrCast(&chip8.display), .width = CHIP8_WIDTH, .height = CHIP8_HEIGHT, .format = .uncompressed_r8g8b8, .mipmaps = 1 };
    const chip8_texture = try rl.loadTextureFromImage(chip8_image);
    defer rl.unloadTexture(chip8_texture);

    while (!rl.windowShouldClose()) {
        const instruction: u16 = (@as(u16, chip8.memory[chip8.pc]) << 8) | @as(u16, chip8.memory[chip8.pc + 1]);
        std.debug.print("Instruction: {X:0>4} - ", .{instruction});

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

        switch (nibble1) {
            0x0 => {
                if (instruction == 0x00e0) {
                    std.debug.print("clear screen\n", .{});
                    chip8.display = BG_COLOR ** (CHIP8_WIDTH * CHIP8_HEIGHT);
                    rl.updateTexture(chip8_texture, @ptrCast(&chip8.display));
                } else if (instruction == 0x00ee) {
                    std.debug.print("return from subroutine\n", .{});
                    return EmulatorError.NotImplemented;
                } else {
                    std.debug.print("call machine code routine {X:0>3}\n", .{NNN});
                    return EmulatorError.NotImplemented;
                }
            },
            0x1 => {
                std.debug.print("jump to address {X:0>3}\n", .{NNN});
                chip8.pc = NNN;
            },
            0x2 => {
                std.debug.print("call subrouting at {X:0>3}\n", .{NNN});
                return EmulatorError.NotImplemented;
            },
            0x3 => {
                std.debug.print("skip the next instruction if V{X} == {X:0>2}\n", .{ X, NN });
                return EmulatorError.NotImplemented;
            },
            0x4 => {
                std.debug.print("skip the next instruction if V{X} != {X:0>2}\n", .{ X, NN });
                return EmulatorError.NotImplemented;
            },
            0x5 => {
                // NOTE: does fourth nibble have to equal 0?
                std.debug.assert(nibble4 == 0);
                std.debug.print("skip the next instruction if V{X} == V{X}\n", .{ X, Y });
                return EmulatorError.NotImplemented;
            },
            0x6 => {
                std.debug.print("set V{X} to {X:0>2}\n", .{ X, NN });
                chip8.v[X] = @intCast(NN);
            },
            0x7 => {
                std.debug.print("add {X:0>2} to register V{X}\n", .{ NN, X }); // carry flag is not changed
                chip8.v[X] +%= @intCast(NN);
            },
            0x8 => {
                // NOTE: CHIP-8's opcodes 8XY6 and 8XYE (the bit shift instructions), which were in fact undocumented opcodes in the original interpreter, shifted the value in the register VY and stored the result in VX. The CHIP-48 and SCHIP implementations instead ignored VY, and simply shifted VX.
                // NOTE: (8XY3, 8XY6, 8XY7, 8XYE) In the original CHIP-8 implementation, and also in CHIP-48, I is left incremented after this instruction had been executed. In SCHIP, I is left unmodified.
                switch (nibble4) {
                    0x0 => std.debug.print("V{X} = V{X}\n", .{ X, Y }),
                    0x1 => std.debug.print("V{X} |= V{X}\n", .{ X, Y }),
                    0x2 => std.debug.print("V{X} &= V{X}\n", .{ X, Y }),
                    0x3 => std.debug.print("V{X} ^= V{X}\n", .{ X, Y }),
                    0x4 => std.debug.print("V{X} += V{X}\n", .{ X, Y }), // Adds VY to VX. VF is set to 1 when there's an overflow, and to 0 when there is not
                    0x5 => std.debug.print("V{X} -= V{X}\n", .{ X, Y }), // VY is subtracted from VX. VF is set to 0 when there's an underflow, and 1 when there is not. (i.e. VF set to 1 if VX >= VY and 0 if not).
                    0x6 => std.debug.print("V{X} >>= 1\n", .{X}), // Shifts VX to the right by 1, then stores the least significant bit of VX prior to the shift into VF.
                    0x7 => std.debug.print("V{X} = V{X} - V{X}\n", .{ X, Y, X }), // Sets VX to VY minus VX. VF is set to 0 when there's an underflow, and 1 when there is not. (i.e. VF set to 1 if VY >= VX).
                    0xE => std.debug.print("V{X} << 1\n", .{X}), // Shifts VX to the left by 1, then sets VF to 1 if the most significant bit of VX prior to that shift was set, or to 0 if it was unset.
                    else => return EmulatorError.InvalidInstruction,
                }
                return EmulatorError.NotImplemented;
            },
            0x9 => {
                std.debug.print("skip the next instruction if V{X} != V{X}\n", .{ X, Y });
                return EmulatorError.NotImplemented;
            },
            0xA => {
                std.debug.print("set index register to {X:0>3}\n", .{NNN});
                chip8.i = NNN;
            },
            0xB => {
                std.debug.print("jumps to address {X:0>3} + V0\n", .{NNN}); // pc = V0 + NNN
                return EmulatorError.NotImplemented;
            },
            0xC => {
                std.debug.print("Vx = rand() & NN\n", .{}); // Sets VX to the result of a bitwise and operation on a random number (Typically: 0 to 255) and NN.
                return EmulatorError.NotImplemented;
            },
            0xD => {
                const x = chip8.v[X] & 63;
                const y = chip8.v[Y] & 31;

                // std.debug.print("draw - x: {X:0}, y: {X:0}, n: {X:0}\n", .{ X, Y, N });
                std.debug.print("draw - pos: ({d}, {d}), i: {X:0>4} rows: {d}\n", .{ x, y, chip8.i, N });

                chip8.v[0xF] = 0;

                for (0..N) |row| {
                    if (y + row >= CHIP8_HEIGHT) break; // End at bottom of display

                    const sprite_byte = chip8.memory[chip8.i + row];

                    for (0..8) |bit| {
                        if (x + bit >= CHIP8_WIDTH) break; // Don't wrap - end at edge of display

                        // Get pixel value (on/off - 1bpp) to set
                        const sprite_pixel = (sprite_byte >> @intCast(7 - bit)) & 0x1;

                        // Pixel position
                        const px = x + bit;
                        const py = y + row;

                        // Index into chip8.display (r8g8b8 - 24bpp = 3 bytes per pixel)
                        const index = (py * CHIP8_WIDTH + px) * 3;

                        // Check if pixel in display is FG_COLOR to know if set
                        const is_set = std.mem.eql(u8, FG_COLOR[0..], chip8.display[index..]);

                        if (sprite_pixel == 1) {
                            if (is_set) {
                                chip8.v[0xF] = 1;
                                // XOR off: set to BG
                                chip8.display[index + 0] = BG_COLOR[0];
                                chip8.display[index + 1] = BG_COLOR[1];
                                chip8.display[index + 2] = BG_COLOR[2];
                            } else {
                                // XOR on: set to FG
                                chip8.display[index + 0] = FG_COLOR[0];
                                chip8.display[index + 1] = FG_COLOR[1];
                                chip8.display[index + 2] = FG_COLOR[2];
                            }
                        }
                    }
                }

                rl.updateTexture(chip8_texture, @ptrCast(&chip8.display));
            },
            0xE => {
                switch (NN) {
                    0x9E => std.debug.print("if (key() == Vx)\n", .{}), // Skips the next instruction if the key stored in VX(only consider the lowest nibble) is pressed (usually the next instruction is a jump to skip a code block).
                    0xA1 => std.debug.print("if (key() != Vx)\n", .{}), // Skips the next instruction if the key stored in VX(only consider the lowest nibble) is not pressed (usually the next instruction is a jump to skip a code block).
                    else => return EmulatorError.InvalidInstruction,
                }
                return EmulatorError.NotImplemented;
            },
            0xF => {
                // NOTE: Most CHIP-8 interpreters' FX1E instructions do not affect VF, with one exception: the CHIP-8 interpreter for the Commodore Amiga sets VF to 1 when there is a range overflow (I+VX>0xFFF), and to 0 when there is not.[24] The only known game that depends on this behavior is Spacefight 2091!, while at least one game, Animal Race, depends on VF not being affected.
                switch (NN) {
                    0x07 => std.debug.print("Vx = get_delay()\n", .{}), // Sets VX to the value of the delay timer.
                    0x0A => std.debug.print("Vx = get_key()\n", .{}), // A key press is awaited, and then stored in VX (blocking operation, all instruction halted until next key event, delay and sound timers should continue processing).
                    0x15 => std.debug.print("delay_timer(Vx)\n", .{}), // Sets the delay timer to VX.
                    0x18 => std.debug.print("sound_timer(Vx)\n", .{}), // Sets the sound timer to VX.
                    0x1E => std.debug.print("I += Vx\n", .{}), // Adds VX to I. VF is not affected.
                    0x29 => std.debug.print("I = sprite_addr[Vx]\n", .{}), // Sets I to the location of the sprite for the character in VX(only consider the lowest nibble). Characters 0-F (in hexadecimal) are represented by a 4x5 font.
                    0x33 => std.debug.print("set_BCD(Vx) -- *(I+0) = BCD(3); -- *(I+1) = BCD(2); -- *(I+2) = BCD(1);\n", .{}), // Stores the binary-coded decimal representation of VX, with the hundreds digit in memory at location in I, the tens digit at location I+1, and the ones digit at location I+2.
                    0x55 => std.debug.print("reg_dump(Vx, &I)\n", .{}), // Stores from V0 to VX (including VX) in memory, starting at address I. The offset from I is increased by 1 for each value written, but I itself is left unmodified.
                    0x65 => std.debug.print("reg_load(Vx, &I)\n", .{}), // Fills from V0 to VX (including VX) with values from memory, starting at address I. The offset from I is increased by 1 for each value read, but I itself is left unmodified.
                    else => return EmulatorError.InvalidInstruction,
                }
                return EmulatorError.NotImplemented;
            },
            else => {
                return EmulatorError.InvalidInstruction;
            },
        }

        rl.beginDrawing();
        rl.clearBackground(.pink);
        rl.drawTextureEx(chip8_texture, .{ .x = 0, .y = 0 }, 0, SCALE, .white);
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
//
// In modern CHIP-8 implementations, where the interpreter is running natively outside the 4K memory
// space, there is no need to avoid the lower 512 bytes of memory (0x000-0x1FF), and it is common to
// store font data there.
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
