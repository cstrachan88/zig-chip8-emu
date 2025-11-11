const std = @import("std");

const Chip8 = @import("chip8.zig");
const System = @import("system.zig");

const WINDOW_W: i32 = 1024;

pub const Context = struct {
    allocator: std.mem.Allocator,
    random: std.Random,
};

pub fn main() !void {
    // RNG
    var prng = std.Random.DefaultPrng.init(@intCast(std.time.timestamp()));

    // Context passed by address to Chip8 and System
    var ctx = Context{
        .allocator = std.heap.c_allocator,
        .random = prng.random(),
    };

    var args = try std.process.argsWithAllocator(ctx.allocator);
    defer args.deinit();
    _ = args.next(); // Skip the first argument (program name)
    const rom_name = args.next() orelse {
        std.debug.print("ERROR: Please provide a ROM - `chip8 <rom file>`\n", .{});
        return error.MissingRomArgument;
    };
    // const rom_name = "roms/IBM Logo.ch8";
    // const rom_name = "roms/test-suite/bin/1-chip8-logo.ch8";
    // const rom_name = "roms/test-suite/bin/2-ibm-logo.ch8";
    // const rom_name = "roms/test-suite/bin/3-corax+.ch8";
    // const rom_name = "roms/test-suite/bin/4-flags.ch8";
    // const rom_name = "roms/test-suite/bin/5-quirks.ch8";
    // const rom_name = "roms/test-suite/bin/6-keypad.ch8";
    // const rom_name = "roms/test-suite/bin/7-beep.ch8";
    // const rom_name = "roms/test-suite/bin/8-scrolling.ch8";
    // const rom_name = "roms/c8games/BLITZ";
    // const rom_name = "roms/c8games/BRIX";

    std.debug.print("ROM name: {s}\n", .{rom_name});

    // Init chip8 with specified options and load specified rom
    const chip8_options = Chip8.Options.init(.CHIP_8);
    var chip8 = try Chip8.init(chip8_options, true, &ctx);
    defer chip8.deinit();

    // Load rom
    _ = try chip8.load_rom(rom_name, false);

    // Init system window with dimensions scaled up from chip8 display size
    var system = try System.init(WINDOW_W, @as(i32, chip8.display_w), @as(i32, chip8.display_h), &ctx);
    defer system.deinit();

    // Set target render fps (which limits chip8 cpu cycles)
    const target_fps: f64 = 60.0;
    const frame_time_ns: u64 = @intFromFloat(std.time.ns_per_s / target_fps);
    var timer = try std.time.Timer.start();

    while (!system.should_close) {
        const frame_start = timer.read();

        // 1. Set input
        system.handle_window_events();
        set_chip8_key_state_from_system_input(&chip8, &system);

        // 2. Decrement timers and update audio
        chip8.decrement_timers();
        if (chip8.cpu.sound_timer == 1 and !chip8.sound_beep_on_one) {
            system.update_audio(0);
        } else {
            system.update_audio(chip8.cpu.sound_timer);
        }

        // 3. Execute (~700 cycles per second OR 11 instructions per 60 Hz)
        for (0..11) |_| {
            const wait_for_vblank = try chip8.execute();
            if (wait_for_vblank) break;
        }

        // 4. Render
        if (chip8.display_dirty) {
            copy_chip8_framebuffer_to_system(&chip8, &system);
            chip8.display_dirty = false;
        }
        system.update_display();
        system.render();

        // Frame timing
        const frame_elapsed = timer.read() - frame_start;
        if (frame_elapsed < frame_time_ns) {
            std.Thread.sleep(frame_time_ns - frame_elapsed);
        }
    }
}

// TEMPORARY
fn set_chip8_key_state_from_system_input(chip8: *Chip8, system: *const System) void {
    // TODO: Specify chip8 keyboard layout, and specify bindings
    // 1 2 3 4
    // Q W E R
    // A S D F
    // Z X C V
    // =>
    // 1 2 3 C
    // 4 5 6 D
    // 7 8 9 E
    // A 0 B F
    const key_state = system.get_key_state();

    chip8.prev_key_state = chip8.key_state;

    chip8.key_state[0x0] = key_state[13];
    chip8.key_state[0x1] = key_state[0];
    chip8.key_state[0x2] = key_state[1];
    chip8.key_state[0x3] = key_state[2];
    chip8.key_state[0x4] = key_state[4];
    chip8.key_state[0x5] = key_state[5];
    chip8.key_state[0x6] = key_state[6];
    chip8.key_state[0x7] = key_state[8];
    chip8.key_state[0x8] = key_state[9];
    chip8.key_state[0x9] = key_state[10];
    chip8.key_state[0xA] = key_state[12];
    chip8.key_state[0xB] = key_state[14];
    chip8.key_state[0xC] = key_state[3];
    chip8.key_state[0xD] = key_state[7];
    chip8.key_state[0xE] = key_state[11];
    chip8.key_state[0xF] = key_state[15];
}

// TEMPORARY
fn copy_chip8_framebuffer_to_system(chip8: *const Chip8, system: *System) void {
    // chip8 display is 64 x 32 bits (packed into bytes)
    // system display is 64 x 32 bytes (8bpp grayscale)
    const total_pixels = @as(usize, chip8.display_w) * @as(usize, chip8.display_h);

    for (0..total_pixels) |i| {
        const byte_idx = i / 8;
        const bit_idx: u3 = @intCast(i % 8);
        const bit = (chip8.display[byte_idx] >> (7 - bit_idx)) & 1;
        system.pixels[i] = if (bit == 1) System.FG_COLOR else System.BG_COLOR;
    }
}
