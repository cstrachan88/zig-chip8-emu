const Self = @This();

const std = @import("std");

const main = @import("main.zig");

pub const Chip8Error = error{
    RomTooBig,
    InvalidInstruction,
    StackUnderflow,
    StackOverflow,
    MemoryOverflow,
};

pub const Chip8System = enum {
    CHIP_8,
    SUPER_CHIP,
    XO_CHIP,
};

// TODO: Add other quirks for the chip8 systems
pub const Options = struct {
    memory_size:   usize, // 2kb, 4kb, 64kb
    program_start: u16,   // 0x200, ...
    stack_size:    usize, // 12, 16, ...
    display_w:     u8,    // 64, 128
    display_h:     u8,    // 32, 48, 64
    font_offset:   u16,   // 0x0000, 0x0050, ...

    // Quirks
    clear_display_on_init:   bool, // Some systems leave the display (and memory) uninitialized before loading
    sound_beep_on_one:       bool, // Sound timer beeps when non-zero, but COSMAC VIP ignores a value of 1
    shift_uses_vy:           bool, // 8XY6/8XYE: true = shift VY into VX, false = shift VX in place
    load_store_increments_i: bool, // FX55/FX65: true = increment I, false = leave I unchanged
    logic_resets_vf:         bool, // 8XY1/8XY2/8XY3: true = reset VF to 0, false = leave VF unchanged
    clip_sprites:            bool, // DXYN: true = clip sprites at screen edges, false = wrap around
    jump_uses_vx:            bool, // BNNN: true = jump to NNN + VX (X = high nibble), false = jump to NNN + V0
    wait_for_vblank:         bool, // DXYN: true = wait for vblank after draw (max 60 sprites/sec), false = draw immediately

    pub fn init(system: Chip8System) Options {
        switch (system) {
            .CHIP_8 => return .{
                .memory_size = 4096,
                .program_start = 0x200,
                .stack_size = 12,
                .display_w = 64,
                .display_h = 32,
                .font_offset = 0x0050,
                .clear_display_on_init = true,
                .sound_beep_on_one = false,
                .shift_uses_vy = true,
                .load_store_increments_i = true,
                .logic_resets_vf = true,
                .clip_sprites = true,
                .jump_uses_vx = false,
                .wait_for_vblank = true,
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
    sound_timer: u8,     // functions like the delay timer and gives off a sound if >0 (>1 based on system)
    v:           [16]u8, // variable registers V0 through VF (0..15), VF is used as a flag register
};

const CHIP8_FONT = [_]u8{
    0xF0, 0x90, 0x90, 0x90, 0xF0, // 0
    0x20, 0x60, 0x20, 0x20, 0x70, // 1
    0xF0, 0x10, 0xF0, 0x80, 0xF0, // 2
    0xF0, 0x10, 0xF0, 0x10, 0xF0, // 3
    0x90, 0x90, 0xF0, 0x10, 0x10, // 4
    0xF0, 0x80, 0xF0, 0x10, 0xF0, // 5
    0xF0, 0x80, 0xF0, 0x90, 0xF0, // 6
    0xF0, 0x10, 0x20, 0x40, 0x40, // 7
    0xF0, 0x90, 0xF0, 0x90, 0xF0, // 8
    0xF0, 0x90, 0xF0, 0x10, 0xF0, // 9
    0xF0, 0x90, 0xF0, 0x90, 0x90, // A
    0xE0, 0x90, 0xE0, 0x90, 0xE0, // B
    0xF0, 0x80, 0x80, 0x80, 0xF0, // C
    0xE0, 0x90, 0x90, 0x90, 0xE0, // D
    0xF0, 0x80, 0xF0, 0x80, 0xF0, // E
    0xF0, 0x80, 0xF0, 0x80, 0x80, // F
};

// Struct members: ----------------------------------------------------------------

ctx: *main.Context,

cpu: Cpu,

memory: []u8,

display: []u8,
display_w: u8,
display_h: u8,
display_dirty: bool,

font_offset: u16,

key_state: [16]bool, // hex keys 0 - F
prev_key_state: [16]bool,

infinite_loop: bool, // If in infinite loop, don't bother executing more commands

// Quirks
sound_beep_on_one: bool,
shift_uses_vy: bool,
load_store_increments_i: bool,
logic_resets_vf: bool,
clip_sprites: bool,
jump_uses_vx: bool,
wait_for_vblank: bool,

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
        .font_offset = options.font_offset,
        .key_state = [_]bool{false} ** 16,
        .prev_key_state = [_]bool{false} ** 16,
        .infinite_loop = false,
        .sound_beep_on_one = options.sound_beep_on_one,
        .shift_uses_vy = options.shift_uses_vy,
        .load_store_increments_i = options.load_store_increments_i,
        .logic_resets_vf = options.logic_resets_vf,
        .clip_sprites = options.clip_sprites,
        .jump_uses_vx = options.jump_uses_vx,
        .wait_for_vblank = options.wait_for_vblank,
    };
    errdefer self.deinit();

    if (clear_memory) @memset(self.memory, 0);

    // NOTE: If display is in memory, track this properly
    if (options.clear_display_on_init) @memset(self.display, 0);

    // Load font
    @memcpy(self.memory[options.font_offset..][0..CHIP8_FONT.len], CHIP8_FONT[0..CHIP8_FONT.len]);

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

// Returns true if should wait for next frame (vblank), false to continue executing
pub fn execute(self: *Self) !bool {
    if (self.infinite_loop) return true;

    const instruction: u16 = (@as(u16, self.memory[self.cpu.pc]) << 8) | @as(u16, self.memory[self.cpu.pc + 1]);
    self.cpu.pc += 2; // increment pc - some instructions decrement or set it

    // std.debug.print("instruction: {X:0>4}", .{instruction});
    // defer std.debug.print("\n", .{});

    const opcode = (instruction >> 12) & 0xF; // nibble 1
    const X = (instruction >> 8) & 0xF; // nibble 2
    const Y = (instruction >> 4) & 0xF; // nibble 3
    const N = (instruction >> 0) & 0xF; // nibble 4
    const KK: u8 = @truncate(instruction);
    const NNN = instruction & 0x0FFF;

    switch (opcode) {
        0x0 => {
            switch (NNN) {
                0x0E0 => {
                    @memset(self.display, 0);
                    self.display_dirty = true;
                },
                0x0EE => {
                    if (self.cpu.sp == 0) return Chip8Error.StackUnderflow;
                    self.cpu.sp -= 1;
                    self.cpu.pc = self.cpu.stack[self.cpu.sp];
                },
                else => return Chip8Error.InvalidInstruction,
            }
        },
        0x1 => {
            if (self.cpu.pc - 2 == NNN) {
                // std.debug.print(" - infinte loop", .{});
                self.infinite_loop = true;
            }
            self.cpu.pc = NNN;
        },
        0x2 => {
            if (self.cpu.sp >= self.cpu.stack.len) return Chip8Error.StackOverflow;
            self.cpu.stack[self.cpu.sp] = self.cpu.pc;
            self.cpu.sp += 1;
            self.cpu.pc = NNN;
        },
        0x3 => {
            if (self.cpu.v[X] == KK) self.cpu.pc += 2;
        },
        0x4 => {
            if (self.cpu.v[X] != KK) self.cpu.pc += 2;
        },
        0x5 => {
            if (self.cpu.v[X] == self.cpu.v[Y]) self.cpu.pc += 2;
        },
        0x6 => {
            self.cpu.v[X] = KK;
        },
        0x7 => {
            self.cpu.v[X] +%= KK;
        },
        0x8 => {
            switch (N) {
                0x0 => {
                    self.cpu.v[X] = self.cpu.v[Y];
                },
                0x1 => {
                    self.cpu.v[X] |= self.cpu.v[Y];
                    if (self.logic_resets_vf) self.cpu.v[0xF] = 0;
                },
                0x2 => {
                    self.cpu.v[X] &= self.cpu.v[Y];
                    if (self.logic_resets_vf) self.cpu.v[0xF] = 0;
                },
                0x3 => {
                    self.cpu.v[X] ^= self.cpu.v[Y];
                    if (self.logic_resets_vf) self.cpu.v[0xF] = 0;
                },
                0x4 => {
                    const result = @addWithOverflow(self.cpu.v[X], self.cpu.v[Y]);
                    self.cpu.v[X] = result[0];
                    self.cpu.v[0xF] = result[1];
                },
                0x5 => {
                    const result = @subWithOverflow(self.cpu.v[X], self.cpu.v[Y]);
                    self.cpu.v[X] = result[0];
                    self.cpu.v[0xF] = 1 - result[1];
                },
                0x6 => {
                    const value = if (self.shift_uses_vy) self.cpu.v[Y] else self.cpu.v[X];
                    const lsb = value & 1;
                    self.cpu.v[X] = value >> 1;
                    self.cpu.v[0xF] = lsb;
                },
                0x7 => {
                    const result = @subWithOverflow(self.cpu.v[Y], self.cpu.v[X]);
                    self.cpu.v[X] = result[0];
                    self.cpu.v[0xF] = 1 - result[1];
                },
                0xE => {
                    const value = if (self.shift_uses_vy) self.cpu.v[Y] else self.cpu.v[X];
                    const msb = (value >> 7) & 1;
                    self.cpu.v[X] = value << 1;
                    self.cpu.v[0xF] = msb;
                },
                else => return Chip8Error.InvalidInstruction,
            }
        },
        0x9 => {
            if (self.cpu.v[X] != self.cpu.v[Y]) self.cpu.pc += 2;
        },
        0xA => {
            self.cpu.i = NNN;
        },
        0xB => {
            const offset = if (self.jump_uses_vx) self.cpu.v[X] else self.cpu.v[0];
            self.cpu.pc = offset + NNN;
        },
        0xC => {
            const rand_byte: u8 = self.ctx.random.int(u8);
            self.cpu.v[X] = rand_byte & KK;
        },
        0xD => {
            const x = self.cpu.v[X] % self.display_w;
            const y = self.cpu.v[Y] % self.display_h;

            self.cpu.v[0xF] = 0;

            for (0..N) |row| {
                const py = if (self.clip_sprites) y + row else (y + row) % self.display_h;
                if (py >= self.display_h) break; // Clip vertically

                const sprite_byte = self.memory[self.cpu.i + row];

                for (0..8) |col| {
                    const px = if (self.clip_sprites) x + col else (x + col) % self.display_w;
                    if (px >= self.display_w) break; // Clip horizontally

                    const sprite_pixel = (sprite_byte >> @intCast(7 - col)) & 1;
                    if (sprite_pixel == 0) continue;

                    const pixel_index = px + py * self.display_w;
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

            if (self.wait_for_vblank) return true;
        },
        0xE => {
            switch (KK) {
                0x9E => {
                    const key = self.cpu.v[X] & 0xF;
                    if (self.key_state[key]) self.cpu.pc += 2;
                },
                0xA1 => {
                    const key = self.cpu.v[X] & 0xF;
                    if (!self.key_state[key]) self.cpu.pc += 2;
                },
                else => return Chip8Error.InvalidInstruction,
            }
        },
        0xF => {
            switch (KK) {
                0x07 => {
                    self.cpu.v[X] = self.cpu.delay_timer;
                },
                0x0A => {
                    // NOTE: Fx0A will trigger if a key is already held when this instruction occurs and then released
                    var key: i8 = -1;
                    for (0..self.key_state.len) |i| {
                        if (self.prev_key_state[i] and !self.key_state[i]) {
                            key = @intCast(i);
                            break;
                        }
                    }
                    if (key == -1) {
                        self.cpu.pc -= 2;
                        return true;
                    }
                    self.cpu.v[X] = @intCast(key);
                },
                0x15 => {
                    self.cpu.delay_timer = self.cpu.v[X];
                },
                0x18 => {
                    self.cpu.sound_timer = self.cpu.v[X];
                },
                0x1E => {
                    if (self.cpu.i + self.cpu.v[X] >= self.memory.len) return Chip8Error.MemoryOverflow;
                    self.cpu.i += self.cpu.v[X];
                },
                0x29 => {
                    const sprite_idx = self.cpu.v[X] & 0xF;
                    self.cpu.i = self.font_offset + 5 * sprite_idx;
                },
                0x33 => {
                    const value = self.cpu.v[X];
                    self.memory[self.cpu.i + 0] = value / 100; // hundreds
                    self.memory[self.cpu.i + 1] = (value / 10) % 10; // tens
                    self.memory[self.cpu.i + 2] = value % 10; // ones
                },
                0x55 => {
                    if (self.cpu.i + X >= self.memory.len) return Chip8Error.MemoryOverflow;
                    const count = X + 1;
                    @memcpy(self.memory[self.cpu.i..][0..count], self.cpu.v[0..count]);
                    if (self.load_store_increments_i) self.cpu.i += count;
                },
                0x65 => {
                    if (self.cpu.i + X >= self.memory.len) return Chip8Error.MemoryOverflow;
                    const count = X + 1;
                    @memcpy(self.cpu.v[0..count], self.memory[self.cpu.i..][0..count]);
                    if (self.load_store_increments_i) self.cpu.i += count;
                },
                else => return Chip8Error.InvalidInstruction,
            }
        },
        else => return Chip8Error.InvalidInstruction,
    }

    return false;
}
