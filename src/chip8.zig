const Self = @This();

const std = @import("std");

const main = @import("main.zig");

pub const Chip8Error = error{
    RomTooBig,
    NotImplemented,
};

pub const Chip8System = enum {
    CHIP_8,
    SUPER_CHIP,
    XO_CHIP,
};

// TODO: Add other quirks for the chip8 systems
pub const Options = struct {
    memory_size:           usize, // 2kb, 4kb, 64kb
    program_start:         u16,   // 0x200, ...
    stack_size:            usize, // 12, 16, ...
    display_w:             u8,    // 64, 128
    display_h:             u8,    // 32, 48, 64
    sound_beep_on_one:     bool,
    clear_display_on_init: bool,

    pub fn init(system: Chip8System) Options {
        switch (system) {
            .CHIP_8 => return .{
                .memory_size = 4096,
                .program_start = 0x200,
                .stack_size = 12,
                .display_w = 64,
                .display_h = 32,
                .sound_beep_on_one = false,
                .clear_display_on_init = true,
            },
            else => return std.mem.zeroes(Options),
        }
    }
};

// TODO: stack, display, registers in memory?
pub const Cpu = struct {
    pc:          u16,    // program counter - points at current instruction in memory
    i:           u16,    // index register - point to locations in memory
    stack:       [16]u16,
    sp:          u8,     // stack pointer
    delay_timer: u8,     // decremented at a rate of 60 Hz until it reaches 0
    sound_timer: u8,     // functions like the delay timer and gives off a sound if not 0 (>1 based on system)
    v:           [16]u8, // variable registers V0 through VF (0..15), VF is used as a flag register
};

// Struct members: ----------------------------------------------------------------

ctx: *main.Context,

cpu: Cpu,

memory: []u8,

display: []u8,
display_w: u8,
display_h: u8,
display_dirty: bool,

key_state: [16]bool, // hex keys 0 - F

infinite_loop: bool, // If in infinite loop, don't bother executing more commands

// --------------------------------------------------------------------------------

pub fn init(options: Options, clear_memory: bool, ctx: *main.Context) !Self {
    var self = Self{
        .ctx = ctx,
        .cpu = std.mem.zeroInit(Cpu, .{ .pc = options.program_start }),
        .memory = try ctx.allocator.alloc(u8, options.memory_size),
        .display = try ctx.allocator.alloc(u8, @as(u16, options.display_w) * @as(u16, options.display_h) / 8), // 1bpp
        .display_w = options.display_w,
        .display_h = options.display_h,
        .display_dirty = true,
        .key_state = [_]bool{false} ** 16,
        .infinite_loop = false,
    };
    errdefer self.deinit();

    if (options.clear_display_on_init) @memset(self.display, 0);

    if (clear_memory) @memset(self.memory, 0);

    return self;
}

pub fn deinit(self: *const Self) void {
    self.ctx.allocator.free(self.memory);
    self.ctx.allocator.free(self.display);
}

pub fn load_rom(self: *const Self, rom_path: []const u8, clear_memory: bool) !u64 {
    const rom_file = try std.fs.cwd().openFile(rom_path, .{});
    defer rom_file.close();

    const rom_size = try rom_file.getEndPos();

    if (rom_size > self.memory.len - self.cpu.pc) return Chip8Error.RomTooBig;

    if (clear_memory) @memset(self.memory[self.cpu.pc + rom_size ..], 0);
    _ = try rom_file.readAll(self.memory[self.cpu.pc..]);

    return rom_size;
}

pub fn decrement_timers(self: *Self) void {
    if (self.cpu.delay_timer > 0) self.cpu.delay_timer -= 1;
    if (self.cpu.sound_timer > 0) self.cpu.sound_timer -= 1;
}

pub fn execute(self: *Self) !void {
    if (self.infinite_loop) return;

    const instruction: u16 = (@as(u16, self.memory[self.cpu.pc]) << 8) | @as(u16, self.memory[self.cpu.pc + 1]);
    self.cpu.pc += 2; // increment pc - some instructions decrement or set it

    std.debug.print("instruction: {X:0>4}", .{instruction});
    defer std.debug.print("\n", .{});

    const opcode = (instruction >> 12) & 0xF; // nibble 1
    const X = (instruction >> 8) & 0xF; // nibble 2
    const Y = (instruction >> 4) & 0xF; // nibble 3
    const N = (instruction >> 0) & 0xF; // nibble 4
    const KK: u8 = @truncate(instruction);
    const NNN = instruction & 0x0FFF;

    switch (opcode) {
        0x0 => {
            if (instruction == 0x00e0) {
                @memset(self.display, 0);
                self.display_dirty = true;
            } else {
                return Chip8Error.NotImplemented;
            }
        },
        0x1 => { // DONE
            if (self.cpu.pc - 2 == NNN) {
                std.debug.print(" - infinte loop", .{});
                self.infinite_loop = true;
            }
            self.cpu.pc = NNN;
        },
        0x6 => { // DONE
            self.cpu.v[X] = KK;
        },
        0x7 => { // DONE
            // NOTE: Carry flag not changed
            self.cpu.v[X] +%= KK;
        },
        0xA => { // DONE
            self.cpu.i = NNN;
        },
        0xC => { // DONE
            const rand_byte: u8 = self.ctx.random.int(u8);
            self.cpu.v[X] = rand_byte & KK;
        },
        0xD => { // DONE
            const x = self.cpu.v[X] % self.display_w;
            const y = self.cpu.v[Y] % self.display_h;

            self.cpu.v[0xF] = 0;

            for (0..N) |row| {
                if (y + row >= self.display_h) break;

                const sprite_byte = self.memory[self.cpu.i + row];

                for (0..8) |col| {
                    if (x + col >= self.display_w) break;

                    const sprite_pixel = (sprite_byte >> @intCast(7 - col)) & 1;
                    if (sprite_pixel == 0) continue;

                    const pixel_index = (x + col) + (y + row) * self.display_w;
                    const byte_idx = pixel_index / 8;
                    const bit_idx: u3 = @intCast(pixel_index % 8);
                    const bit_mask: u8 = @as(u8, 1) << (7 - bit_idx);

                    // Check if pixel will be turned off (collision)
                    if ((self.display[byte_idx] & bit_mask) != 0) {
                        self.cpu.v[0xF] = 1;
                    }

                    // XOR the pixel
                    self.display[byte_idx] ^= bit_mask;
                }
            }

            self.display_dirty = true;
        },
        else => return Chip8Error.NotImplemented,
    }
}
