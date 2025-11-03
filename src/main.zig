const std = @import("std");
const rl = @import("raylib");

const DEBUG_PRINT = false;
const KEYMAP_PRINT = false;

const CHIP8_WIDTH = 64;
const CHIP8_HEIGHT = 32;
const CHIP8_PIXEL_COUNT = CHIP8_WIDTH * CHIP8_HEIGHT;
const SCALE = 16;

const SCREEN_WIDTH = CHIP8_WIDTH * SCALE;
const SCREEN_HEIGHT = CHIP8_HEIGHT * SCALE + 400;

const Pixel = struct {
    r: u8,
    g: u8,
    b: u8,
};
// https://lospec.com/palette-list/1bit-monitor-glow
const FG_COLOR: Pixel = .{ .r = 0xf0, .g = 0xf6, .b = 0xf0 };
const BG_COLOR: Pixel = .{ .r = 0x22, .g = 0x23, .b = 0x23 };
const HOT_PINK: Pixel = .{ .r = 255, .g = 109, .b = 194 };

const CHIP8_MEMORY_SIZE = 4096;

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
const CHIP8_FONT_OFFSET = 0x050;

// Could probably pack all data into the 4kb memory
const Chip8 = struct {
    memory: [CHIP8_MEMORY_SIZE]u8, // 4kb ram
    display: [CHIP8_PIXEL_COUNT]bool, // 64x32 pixels - u1?
    pc: u16, // program counter - points at current instruction in memory
    i: u16, // index register - point to locations in memory
    v: [16]u8, // variable registers V0 through VF (0..15), VF is also used as a flag register
    delay_timer: u8, // decremented at a rate of 60 Hz until it reaches 0
    sound_timer: u8, // functions like the delay timer and gives off a beeping sound if not 0
    stack: [16]u16,
    sp: u8, // stack pointer
    system: System,
    keymap: [16]bool, // keypad state (0x0–0xF) - true if down false if up
    display_dirty: bool,

    pub fn init(system: System) Chip8 {
        return std.mem.zeroInit(Chip8, .{ .pc = 0x200, .system = system });
    }

    pub fn load_font(self: *Chip8, font: [80]u8) void {
        @memcpy(self.memory[CHIP8_FONT_OFFSET .. font.len + CHIP8_FONT_OFFSET], font[0..font.len]);
    }

    pub fn reset(self: *Chip8, system: System) void {
        @memset(self.memory[0..], 0);
        @memset(self.display[0..], false);
        self.pc = 0x200;
        self.i = 0;
        @memset(self.v[0..], 0);
        self.delay_timer = 0;
        self.sound_timer = 0;
        @memset(self.stack[0..], 0);
        self.sp = 0;
        self.system = system;
        @memset(self.keymap[0..], false);
        self.display_dirty = false;
    }
};

const EmulatorError = error{
    // NotImplemented,
    InvalidInstruction,
    StackOverflow,
    StackUnderflow,
    MemoryOverflow,
};

// TODO: Extract config into its own struct, things like system, and wrapping vs clipping, etc

// http://devernay.free.fr/hacks/chip8/C8TECH10.HTM
// https://github.com/Timendus/chip8-test-suite?tab=readme-ov-file#quirks-test
// https://tobiasvl.github.io/blog/write-a-chip-8-emulator/#8xy6-and-8xye-shift
// https://www.laurencescotford.net/2020/07/19/chip-8-on-the-cosmac-vip-arithmetic-and-logic-instructions/
const System = enum(u8) {
    CHIP_8,
    SUPER_CHIP,
    XO_CHIP,
    // --
    // Programs beginning at 0x600 are intended for the ETI 660 computer
    // --
    // COSMAC_VIP, // put the value of VY into VX, and then shifted the value in VX 1 bit to the right (8XY6) or left (8XYE). VY was not affected, but the flag register VF would be set to the bit that was shifted out
    // CHIP_48, // they shifted VX in place, and ignored the Y completely
    // SUPER_CHIP, // they shifted VX in place, and ignored the Y completely
    // --
    // 1 - CHIP-8
    // 2 - SUPER-CHIP with modern behaviour
    // 3 - XO-CHIP
    // 4 - SUPER-CHIP with legacy behaviour
};

const DelayTimer = struct {
    timer: std.time.Timer,
    accum: u64,
    interval_ns: u64,

    pub fn init(fps: u32) !DelayTimer {
        return DelayTimer{
            .timer = try std.time.Timer.start(),
            .accum = 0,
            .interval_ns = std.time.ns_per_s / fps,
        };
    }

    pub fn tick(self: *DelayTimer) bool {
        self.accum += self.timer.lap();
        if (self.accum >= self.interval_ns) {
            self.accum -= self.interval_ns;
            return true;
        }
        return false;
    }
};

var global_state: struct {
    selected_rom_index: usize,
    chip8_running: bool,
    random: std.Random,
} = .{
    .selected_rom_index = 0,
    .chip8_running = false,
    .random = undefined,
};

const roms = [_]struct { name: [:0]const u8, path: []const u8 }{
    .{ .name = "Default IBM Logo", .path = "roms/IBM Logo.ch8" },
    .{ .name = "1-chip8-logo", .path = "roms/test-suite/bin/1-chip8-logo.ch8" },
    .{ .name = "2-ibm-logo", .path = "roms/test-suite/bin/2-ibm-logo.ch8" },
    .{ .name = "3-corax+", .path = "roms/test-suite/bin/3-corax+.ch8" },
    .{ .name = "4-flags", .path = "roms/test-suite/bin/4-flags.ch8" },
    .{ .name = "5-quirks", .path = "roms/test-suite/bin/5-quirks.ch8" },
    .{ .name = "6-keypad", .path = "roms/test-suite/bin/6-keypad.ch8" },
    .{ .name = "7-beep", .path = "roms/test-suite/bin/7-beep.ch8" },
    .{ .name = "8-scrolling", .path = "roms/test-suite/bin/8-scrolling.ch8" },
};

pub fn main() !void {
    // var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    // defer _ = gpa.deinit();
    // const allocator = gpa.allocator();

    // // Parse rom path from cli: i.e. `zig build run -- 'roms/IBM Logo.ch8'`
    // const rom_path = try get_rom_path_from_cli_args(allocator);
    // defer allocator.free(rom_path);

    // Raylib init
    rl.setTargetFPS(700); // a standard speed of around 700 CHIP-8 instructions per second fits well enough for most CHIP-8 programs
    rl.setTraceLogLevel(.warning);
    rl.initWindow(SCREEN_WIDTH, SCREEN_HEIGHT, "raylib+zig");
    defer rl.closeWindow();

    // Textures for key states
    const key_down_tex = try rl.loadTexture("sprites/keys_down.png");
    defer rl.unloadTexture(key_down_tex);
    const key_up_tex = try rl.loadTexture("sprites/keys_up.png");
    defer rl.unloadTexture(key_up_tex);

    // Set up chip8 texture
    var chip8_pixels = [_]Pixel{HOT_PINK} ** (CHIP8_PIXEL_COUNT); // Init chip8 pixels to hot pink for debug
    const chip8_image: rl.Image = .{
        .data = @ptrCast(&chip8_pixels),
        .width = CHIP8_WIDTH,
        .height = CHIP8_HEIGHT,
        .format = .uncompressed_r8g8b8,
        .mipmaps = 1,
    };
    const chip8_texture = try rl.loadTextureFromImage(chip8_image);
    defer rl.unloadTexture(chip8_texture);

    // Simple 60 Hz timer
    var delay_timer = try DelayTimer.init(60);

    // RNG
    var prng = std.Random.DefaultPrng.init(@intCast(std.time.timestamp()));
    global_state.random = prng.random();

    // Init chip8
    var chip8 = Chip8.init(.CHIP_8);
    chip8.load_font(CHIP8_FONT);

    while (!rl.windowShouldClose()) {
        if (rl.isKeyPressed(.u)) {
            // Load selected rom and start it
            chip8.reset(.CHIP_8);
            const rom_path = roms[global_state.selected_rom_index].path;
            const rom_size = try load_rom(rom_path, &chip8, false);

            global_state.chip8_running = true;

            if (DEBUG_PRINT) std.debug.print("ROM path = '{s}'\n", .{rom_path});
            if (DEBUG_PRINT) print_memory(&chip8, rom_size, false);
        }
        if (rl.isKeyPressed(.i)) {
            // Stop rom
            global_state.chip8_running = false;
            @memset(chip8_pixels[0..], HOT_PINK);
            rl.updateTexture(chip8_texture, @ptrCast(&chip8_pixels));
        }
        if (rl.isKeyPressed(.j)) {
            global_state.selected_rom_index += 1;
            if (global_state.selected_rom_index >= roms.len) global_state.selected_rom_index = 0;
        }
        if (rl.isKeyPressed(.k)) {
            if (global_state.selected_rom_index == 0) {
                global_state.selected_rom_index = roms.len - 1;
            } else {
            global_state.selected_rom_index -= 1;
            }
        }

        // Update and process chip8
        if (global_state.chip8_running) {
        update_chip8_timers(&chip8, &delay_timer);
        update_chip8_input(&chip8);
        try chip8_execute(&chip8);
        }

        // Update chip8 render if chip8 display changed
        if (chip8.display_dirty) {
            for (0..CHIP8_PIXEL_COUNT) |i| {
                chip8_pixels[i] = if (chip8.display[i]) FG_COLOR else BG_COLOR;
            }
            rl.updateTexture(chip8_texture, @ptrCast(&chip8_pixels));
            chip8.display_dirty = false;
        }

        // Render to screen
        rl.beginDrawing();
        rl.clearBackground(.dark_gray);

        // Render chip8
        rl.drawTextureEx(chip8_texture, .{ .x = 0, .y = 0 }, 0, SCALE, .white);

        // Render keymap
        const offset_x = 0 + 16;
        const offset_y = CHIP8_HEIGHT * SCALE + 16 + 50;
        const key_tint: rl.Color = if (global_state.chip8_running) .white else .gray;
        for (0..16) |key| {
            const tex = if (chip8.keymap[key]) key_down_tex else key_up_tex;
            const x_index = key % 4;
            const y_index = key / 4;
            const x: f32 = @floatFromInt(x_index * 64);
            const y: f32 = @floatFromInt(y_index * 64);
            rl.drawTexturePro(tex, .{ .x = x, .y = y, .width = 64, .height = 64 }, .{ .x = offset_x + x, .y = offset_y + y, .width = 64, .height = 64 }, .{ .x = 0, .y = 0 }, 0, key_tint);
        }
        // const system_name = std.enums.tagName(System, chip8.system) orelse "Unknown";
        // rl.drawText(system_name, 300 + 16, CHIP8_HEIGHT * SCALE + 16, 24, .black);

        // Render rom state
        if (global_state.chip8_running) {
            rl.drawText("RUNNING", 0 + 16 + 12, CHIP8_HEIGHT * SCALE + 16, 48, .green);
        } else {
            rl.drawText("STOPPED", 0 + 16 + 12, CHIP8_HEIGHT * SCALE + 16, 48, .red);
        }

        // Render instructions
        rl.drawText("Press `U` to start selected rom", 300 + 16, CHIP8_HEIGHT * SCALE + 16 + 26 * 0, 24, .black);
        rl.drawText("Press `I` to stop rom", 300 + 16, CHIP8_HEIGHT * SCALE + 16 + 26 * 1, 24, .black);
        rl.drawText("Press `J` to scrol down rom list", 300 + 16, CHIP8_HEIGHT * SCALE + 16 + 26 * 2, 24, .black);
        rl.drawText("Press `K` to scrol up rom list", 300 + 16, CHIP8_HEIGHT * SCALE + 16 + 26 * 3, 24, .black);

        // TODO: Render rom carousel
        rl.drawText(roms[global_state.selected_rom_index].name, 300 + 16, CHIP8_HEIGHT * SCALE + 16 + 200, 24, .black);

        // Render fps
        rl.drawFPS(10, 10);

        rl.endDrawing();
    }
}

fn update_chip8_timers(chip8: *Chip8, timer: *DelayTimer) void {
    if (timer.tick()) {
        if (chip8.delay_timer > 0) chip8.delay_timer -= 1;
        if (chip8.sound_timer > 0) chip8.sound_timer -= 1;
    }
}

fn update_chip8_input(chip8: *Chip8) void {
    // Get Input
    // TODO: Settable keymap
    // 0 1 2 3
    // 4 5 6 7
    // 8 9 A B
    // C D E F
    chip8.keymap[0x0] = rl.isKeyDown(.one);
    chip8.keymap[0x1] = rl.isKeyDown(.two);
    chip8.keymap[0x2] = rl.isKeyDown(.three);
    chip8.keymap[0x3] = rl.isKeyDown(.four);
    chip8.keymap[0x4] = rl.isKeyDown(.q);
    chip8.keymap[0x5] = rl.isKeyDown(.w);
    chip8.keymap[0x6] = rl.isKeyDown(.e);
    chip8.keymap[0x7] = rl.isKeyDown(.r);
    chip8.keymap[0x8] = rl.isKeyDown(.a);
    chip8.keymap[0x9] = rl.isKeyDown(.s);
    chip8.keymap[0xA] = rl.isKeyDown(.d);
    chip8.keymap[0xB] = rl.isKeyDown(.f);
    chip8.keymap[0xC] = rl.isKeyDown(.z);
    chip8.keymap[0xD] = rl.isKeyDown(.x);
    chip8.keymap[0xE] = rl.isKeyDown(.c);
    chip8.keymap[0xF] = rl.isKeyDown(.v);
    // // 1 2 3 C
    // // 4 5 6 D
    // // 7 8 9 E
    // // A 0 B F
    // chip8.keymap[0x1] = rl.isKeyDown(.one);
    // chip8.keymap[0x2] = rl.isKeyDown(.two);
    // chip8.keymap[0x3] = rl.isKeyDown(.three);
    // chip8.keymap[0xC] = rl.isKeyDown(.four);
    // chip8.keymap[0x4] = rl.isKeyDown(.q);
    // chip8.keymap[0x5] = rl.isKeyDown(.w);
    // chip8.keymap[0x6] = rl.isKeyDown(.e);
    // chip8.keymap[0xD] = rl.isKeyDown(.r);
    // chip8.keymap[0x7] = rl.isKeyDown(.a);
    // chip8.keymap[0x8] = rl.isKeyDown(.s);
    // chip8.keymap[0x9] = rl.isKeyDown(.d);
    // chip8.keymap[0xE] = rl.isKeyDown(.f);
    // chip8.keymap[0xA] = rl.isKeyDown(.z);
    // chip8.keymap[0x0] = rl.isKeyDown(.x);
    // chip8.keymap[0xB] = rl.isKeyDown(.c);
    // chip8.keymap[0xF] = rl.isKeyDown(.v);

    if (KEYMAP_PRINT) std.debug.print("Keymap: [", .{});
    for (chip8.keymap, 0..) |down, i| {
        const val: u8 = if (down) 1 else 0;
        if (KEYMAP_PRINT) std.debug.print("{d}", .{val});
        if (i < chip8.keymap.len - 1) if (KEYMAP_PRINT) std.debug.print(", ", .{});
    }
    if (KEYMAP_PRINT) std.debug.print("]\n", .{});
}

fn chip8_execute(chip8: *Chip8) !void {
    const instruction: u16 = (@as(u16, chip8.memory[chip8.pc]) << 8) | @as(u16, chip8.memory[chip8.pc + 1]);
    chip8.pc += 2; // increment pc - some opcodes decrement or set it

    if (DEBUG_PRINT) std.debug.print("Instruction: {X:0>4} - ", .{instruction});

    // TODO: Super Chip-48 Instructions
    // 00Cn - SCD nibble
    // 00FB - SCR
    // 00FC - SCL
    // 00FD - EXIT
    // 00FE - LOW
    // 00FF - HIGH
    // Dxy0 - DRW Vx, Vy, 0
    // Fx30 - LD HF, Vx
    // Fx75 - LD R, Vx
    // Fx85 - LD Vx, R

    const nibble1 = (instruction >> 12) & 0xF;
    const nibble2 = (instruction >> 8) & 0xF;
    const nibble3 = (instruction >> 4) & 0xF;
    const nibble4 = (instruction >> 0) & 0xF;

    const X = nibble2;
    const Y = nibble3;
    const N = nibble4;
    const NN = instruction & 0x00FF;
    const NNN = instruction & 0x0FFF;

    switch (nibble1) {
        0x0 => {
            if (instruction == 0x00e0) {
                if (DEBUG_PRINT) std.debug.print("clear screen\n", .{});
                @memset(chip8.display[0..], false);
                chip8.display_dirty = true;
            } else if (instruction == 0x00ee) {
                if (DEBUG_PRINT) std.debug.print("return from subroutine\n", .{});

                if (chip8.sp == 0) return EmulatorError.StackUnderflow;

                chip8.sp -= 1;
                chip8.pc = chip8.stack[chip8.sp];
            } else {
                std.debug.print("[WARNING] call machine code routine {X:0>3}\n", .{NNN});
            }
        },
        0x1 => {
            if (DEBUG_PRINT) std.debug.print("jump to address {X:0>3}\n", .{NNN});
            chip8.pc = NNN;
        },
        0x2 => {
            if (DEBUG_PRINT) std.debug.print("call subroutine at {X:0>3}\n", .{NNN});

            if (chip8.sp >= chip8.stack.len) return EmulatorError.StackOverflow;

            chip8.stack[chip8.sp] = chip8.pc;
            chip8.sp += 1;
            chip8.pc = NNN;
        },
        0x3 => {
            if (DEBUG_PRINT) std.debug.print("skip the next instruction if V{X} == {X:0>2}\n", .{ X, NN });
            if (chip8.v[X] == NN) chip8.pc += 2;
        },
        0x4 => {
            if (DEBUG_PRINT) std.debug.print("skip the next instruction if V{X} != {X:0>2}\n", .{ X, NN });
            if (chip8.v[X] != NN) chip8.pc += 2;
        },
        0x5 => {
            if (DEBUG_PRINT) std.debug.print("skip the next instruction if V{X} == V{X}\n", .{ X, Y });
            if (chip8.v[X] == chip8.v[Y]) chip8.pc += 2;
        },
        0x6 => {
            if (DEBUG_PRINT) std.debug.print("set V{X} to {X:0>2}\n", .{ X, NN });
            chip8.v[X] = @truncate(NN);
        },
        0x7 => {
            if (DEBUG_PRINT) std.debug.print("add {X:0>2} to register V{X}\n", .{ NN, X }); // carry flag is not changed
            chip8.v[X] +%= @truncate(NN); // takes care of overflow
        },
        0x8 => {
            // NOTE: CHIP-8's opcodes 8XY6 and 8XYE (the bit shift instructions), which were in fact undocumented opcodes in the original interpreter, shifted the value in the register VY and stored the result in VX. The CHIP-48 and SCHIP implementations instead ignored VY, and simply shifted VX.
            // TODO: (8XY3, 8XY6, 8XY7, 8XYE) In the original CHIP-8 implementation, and also in CHIP-48, I is left incremented after this instruction had been executed. In SCHIP, I is left unmodified.
            switch (nibble4) {
                0x0 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} = V{X}\n", .{ X, Y });
                    chip8.v[X] = chip8.v[Y];
                },
                0x1 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} |= V{X}\n", .{ X, Y });
                    chip8.v[X] |= chip8.v[Y];
                },
                0x2 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} &= V{X}\n", .{ X, Y });
                    chip8.v[X] &= chip8.v[Y];
                },
                0x3 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} ^= V{X}\n", .{ X, Y });
                    chip8.v[X] ^= chip8.v[Y];
                },

                0x4 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} += V{X}\n", .{ X, Y }); // Adds VY to VX. VF is set to 1 when there's an overflow, and to 0 when there is not
                    const result = @addWithOverflow(chip8.v[X], chip8.v[Y]);
                    chip8.v[X] = result[0];
                    chip8.v[0xF] = result[1];
                },
                0x5 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} -= V{X}\n", .{ X, Y }); // VY is subtracted from VX. VF is set to 0 when there's an underflow, and 1 when there is not. (i.e. VF set to 1 if VX >= VY and 0 if not).
                    const result = @subWithOverflow(chip8.v[X], chip8.v[Y]);
                    chip8.v[X] = result[0];
                    chip8.v[0xF] = 1 - result[1];
                },
                0x7 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} = V{X} - V{X}\n", .{ X, Y, X }); // Sets VX to VY minus VX. VF is set to 0 when there's an underflow, and 1 when there is not. (i.e. VF set to 1 if VY >= VX).
                    const result = @subWithOverflow(chip8.v[Y], chip8.v[X]);
                    chip8.v[X] = result[0];
                    chip8.v[0xF] = 1 - result[1];
                },

                // FIXME: Failing test-suite/4-flags.ch8
                0x6 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} >>= 1\n", .{X});

                    if (chip8.system == .CHIP_8) {
                        chip8.v[0xF] = chip8.v[Y] & 0x01; // LSB of VY
                        chip8.v[X] = chip8.v[Y] >> 1;
                    } else {
                        chip8.v[0xF] = chip8.v[X] & 0x01; // LSB of VX
                        chip8.v[X] >>= 1;
                    }
                },
                0xE => {
                    if (DEBUG_PRINT) std.debug.print("V{X} <<= 1\n", .{X});

                    if (chip8.system == .CHIP_8) {
                        chip8.v[0xF] = (chip8.v[Y] >> 7) & 0x01; // MSB of VY
                        chip8.v[X] = chip8.v[Y] << 1;
                    } else {
                        chip8.v[0xF] = (chip8.v[X] >> 7) & 0x01; // MSB of VX
                        chip8.v[X] <<= 1;
                    }
                },

                else => return EmulatorError.InvalidInstruction,
            }
        },
        0x9 => {
            if (DEBUG_PRINT) std.debug.print("skip the next instruction if V{X} != V{X}\n", .{ X, Y });
            if (chip8.v[X] != chip8.v[Y]) chip8.pc += 2;
        },
        0xA => {
            if (DEBUG_PRINT) std.debug.print("set index register to {X:0>3}\n", .{NNN});
            chip8.i = NNN;
        },
        0xB => {
            if (DEBUG_PRINT) std.debug.print("jumps to address {X:0>3} + V0\n", .{NNN}); // pc = V0 + NNN
            chip8.pc = chip8.v[0] + NNN;
        },
        0xC => {
            if (DEBUG_PRINT) std.debug.print("Vx = rand() & NN\n", .{}); // Sets VX to the result of a bitwise and operation on a random number (Typically: 0 to 255) and NN.
            const rand_byte: u8 = global_state.random.int(u8);
            const nn: u8 = @truncate(NN);
            chip8.v[X] = rand_byte & nn;
        },
        0xD => {
            const x = chip8.v[X] & 63;
            const y = chip8.v[Y] & 31;

            if (DEBUG_PRINT) std.debug.print("draw - pos: ({d}, {d}), i: {X:0>4} rows: {d}\n", .{ x, y, chip8.i, N });

            chip8.v[0xF] = 0;

            for (0..N) |row| {
                if (y + row >= CHIP8_HEIGHT) break; // End at bottom of display

                const sprite_byte = chip8.memory[chip8.i + row];

                for (0..8) |bit| {
                    if (x + bit >= CHIP8_WIDTH) break; // Don't wrap - end at edge of display
                    // Pixel position
                    // const px = x + bit;
                    const px = (x + bit) % CHIP8_WIDTH; // TODO: Wrap?
                    const py = y + row;
                    const index = px + py * CHIP8_WIDTH;

                    const sprite_pixel = (sprite_byte >> @intCast(7 - bit)) & 0x1;
                    chip8.v[0xF] |= @intFromBool(chip8.display[index] and sprite_pixel == 1);
                    chip8.display[index] ^= sprite_pixel == 1;
                }
            }

            chip8.display_dirty = true;
        },
        0xE => {
            switch (NN) {
                0x9E => {
                    const key = chip8.v[X] & 0xF;
                    if (DEBUG_PRINT) std.debug.print("key = chip8.v[{X}] = {d} -  IS pressed: {}\n", .{ X, key, chip8.keymap[key] }); // Skips the next instruction if the key stored in VX(only consider the lowest nibble) is pressed (usually the next instruction is a jump to skip a code block).
                    if (chip8.keymap[key]) chip8.pc += 2;
                },
                0xA1 => {
                    const key = chip8.v[X] & 0xF;
                    if (DEBUG_PRINT) std.debug.print("key = chip8.v[{X}] = {d} - NOT pressed: {}\n", .{ X, key, !chip8.keymap[key] }); // Skips the next instruction if the key stored in VX(only consider the lowest nibble) is not pressed (usually the next instruction is a jump to skip a code block).
                    if (!chip8.keymap[key]) chip8.pc += 2;
                },
                else => return EmulatorError.InvalidInstruction,
            }
        },
        0xF => {
            // TODO: Most CHIP-8 interpreters' FX1E instructions do not affect VF, with one exception: the CHIP-8 interpreter for the Commodore Amiga sets VF to 1 when there is a range overflow (I+VX>0xFFF), and to 0 when there is not.[24] The only known game that depends on this behavior is Spacefight 2091!, while at least one game, Animal Race, depends on VF not being affected.
            switch (NN) {
                0x0A => {
                    // TODO: On the original COSMAC VIP, the key was only registered when it was pressed and then released.
                    if (DEBUG_PRINT) std.debug.print("WAITING FOR KEYPRESS", .{});
                    var key = false;
                    for (0..16) |i| {
                        key = chip8.keymap[i];
                        if (key) {
                            chip8.v[X] = @truncate(i);

                            if (DEBUG_PRINT) std.debug.print("V{X} = get_key() = 0x{X}", .{ X, i });

                            break;
                        }
                    }
                    if (!key) {
                        chip8.pc -= 2; // don't increment pc if key not pressed
                    }
                    if (DEBUG_PRINT) std.debug.print("\n", .{});
                },

                0x07 => {
                    if (DEBUG_PRINT) std.debug.print("V{X} = get_delay() = {d}\n", .{ instruction, X, chip8.v[X] }); // Sets VX to the value of the delay timer.
                    chip8.v[X] = chip8.delay_timer;
                },
                0x15 => {
                    if (DEBUG_PRINT) std.debug.print("delay_timer(V{X}={d})\n", .{ instruction, X, chip8.v[X] }); // Sets the delay timer to VX.
                    chip8.delay_timer = chip8.v[X];
                },
                0x18 => {
                    if (DEBUG_PRINT) std.debug.print("sound_timer(V{X}={d})\n", .{ instruction, X, chip8.v[X] }); // Sets the sound timer to VX.
                    chip8.sound_timer = chip8.v[X];
                },

                0x1E => {
                    if (DEBUG_PRINT) std.debug.print("I += Vx\n", .{}); // Adds VX to I. VF is not affected.
                    if (chip8.i + chip8.v[X] >= CHIP8_MEMORY_SIZE) return EmulatorError.MemoryOverflow;
                    chip8.i += chip8.v[X];
                },
                0x29 => {
                    const character = chip8.v[X] & 0xF;
                    std.debug.print("I = memory[FONT_OFFSET({X:0>3}) + V{X}({X})] = char: {X}\n", .{ CHIP8_FONT_OFFSET, X, chip8.v[X], character }); // Sets I to the location of the sprite for the character in VX(only consider the lowest nibble). Characters 0-F (in hexadecimal) are represented by a 4x5 font.
                    chip8.i = chip8.memory[CHIP8_FONT_OFFSET + character];
                },
                0x33 => {
                    if (DEBUG_PRINT) std.debug.print("set_BCD(V{X}) = {d}\n", .{ X, chip8.v[X] }); // Get digits of decimal value for VX and store in memory

                    const value = chip8.v[X];
                    chip8.memory[chip8.i + 0] = value / 100; // hundreds
                    chip8.memory[chip8.i + 1] = (value / 10) % 10; // tens
                    chip8.memory[chip8.i + 2] = value % 10; // ones
                },
                0x55 => {
                    if (DEBUG_PRINT) std.debug.print("reg_dump(Vx, &I)\n", .{}); // Stores from V0 to VX (including VX) in memory, starting at address I. The offset from I is increased by 1 for each value written, but I itself is left unmodified.
                    if (chip8.i + X >= chip8.memory.len) return EmulatorError.MemoryOverflow;

                    for (0..X + 1) |i| {
                        chip8.memory[chip8.i + i] = chip8.v[i];
                    }
                },
                0x65 => {
                    if (DEBUG_PRINT) std.debug.print("reg_load(Vx, &I)\n", .{}); // Fills from V0 to VX (including VX) with values from memory, starting at address I. The offset from I is increased by 1 for each value read, but I itself is left unmodified.
                    if (chip8.i + X >= chip8.memory.len) return EmulatorError.MemoryOverflow;

                    for (0..X + 1) |i| {
                        chip8.v[i] = chip8.memory[chip8.i + i];
                    }
                },
                else => return EmulatorError.InvalidInstruction,
            }
        },
        else => return EmulatorError.InvalidInstruction,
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

fn load_rom(rom_path: []const u8, chip8: *Chip8, clear_memory: bool) !usize {
    const rom_file = try std.fs.cwd().openFile(rom_path, .{});
    defer rom_file.close();

    const rom_size = try rom_file.getEndPos();
    if (rom_size > CHIP8_MEMORY_SIZE - 0x200) return error.FileTooBig;

    if (clear_memory) @memset(chip8.memory[0x200..], 0);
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
//
// http://devernay.free.fr/hacks/chip8/C8TECH10.HTM#2.1
//
// https://multigesture.net/articles/how-to-write-an-emulator-chip-8-interpreter/
// 0x000-0x1FF - Chip 8 interpreter (contains font set in emu)
// 0x050-0x0A0 - Used for the built in 4x5 pixel font set (0-F)
// 0x200-0xFFF - Program ROM and work RAM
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
