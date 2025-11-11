# CHIP-8 Emulator in Zig

![Screenshots of various ROMs running in this emulator](imgs/screenshots_combined.png)

A CHIP-8 interpreter written in [Zig](https://ziglang.org/) with minimal dependencies. This emulator uses [RGFW](https://github.com/ColleagueRiley/RGFW) for windowing/graphics and [miniaudio](https://github.com/mackron/miniaudio) for sound.

This project serves as a sandbox for me to experiment with Zig and learn its fundamentals.

## Features

- Full CHIP-8 instruction set implementation
- Configurable quirk system for accurate emulation of different CHIP-8 variants
- 60 Hz display refresh and timer updates
- Sound support
- Passes the full [Timendus CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) for CHIP-8
- TODO: Custom keyboard input mapping

## Building

```bash
git clone https://github.com/cstrachan88/zig-chip8-emu
cd zig-chip8-emu
zig build
```

This places the `chip8` executable in the `.zig-out/bin/` directory.

## Running

Build and run with a ROM:

```bash
zig build run -- <rom-file>
```

Or use the executable directly:

```bash
.zig-out/bin/chip8 <rom-file>
```

TODO: Pre-built binaries will be available in GitHub releases.

## Configuration

The emulator supports different CHIP-8 variants through a configurable options system. Each variant has specific memory sizes, display dimensions, and behavioral quirks.

```zig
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
}
```

### CHIP-8 (COSMAC VIP)

```zig
.CHIP_8 => return .{
    .memory_size   = 4096,
    .program_start = 0x200,
    .stack_size    = 12,
    .display_w     = 64,
    .display_h     = 32,
    .font_offset   = 0x0050,

    .clear_display_on_init   = true,
    .sound_beep_on_one       = false,
    .shift_uses_vy           = true,
    .load_store_increments_i = true,
    .logic_resets_vf         = true,
    .clip_sprites            = true,
    .jump_uses_vx            = false,
    .wait_for_vblank         = true,
}
```

### TODO: SUPER-CHIP (v1.1)

```zig
.SUPER_CHIP => return .{
    .memory_size   = 4096,
    .stack_size    = 16,
    .display_w     = 128,
    .display_h     = 64,
    // ...
}
```

### TODO: XO-CHIP

```zig
.XO_CHIP => return .{
    .memory_size   = 64 * 0x400, // 64 kb
    .stack_size    = 16,
    .display_w     = 128,
    .display_h     = 64,
    // ...
}
```

## ROMs

The [Timendus CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) and [Chip-8 Program Pack](https://github.com/kripod/chip8-roms) are included as submodules for convenience. Run the below command to download ROMs into the `roms` directory:

```bash
git submodule update --init --recursive
```

Other ROM sources:

- [Chip-8 Public Domain ROMs](https://www.zophar.net/pdroms/chip8.html) from Zophar's Domain
- [Octojam CHIP-8 Archive](https://johnearnest.github.io/chip8Archive/)

## Version History

### v0.2.0

- Fully complete CHIP-8 emulator including all quirks and opcodes for the base system
- Sound emulation

### v0.1.0

- Initial attempt at CHIP-8 emulator
- Used raylib
- ROM loading through selection list
- Key press indicator

## Future Ideas

- CHIP-8 debugger
- CHIP-8 assembler
- CHIP-8 disassembler

## Resources

- [CHIP-8 Technical Reference](http://devernay.free.fr/hacks/chip8/C8TECH10.HTM)
- [CHIP-8 extensions and compatibility](https://chip-8.github.io/extensions/)

## License

This project is licensed under the [MIT License](LICENSE).
