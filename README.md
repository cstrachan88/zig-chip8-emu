# CHIP-8 Emulator in Zig

This project is a minimal, dependency-free [CHIP-8](https://en.wikipedia.org/wiki/CHIP-8) interpreter written in [Zig](https://ziglang.org/) from scratch. Goal is to explore systems programming and emulator architecture.

![ibm_logo.jpg](imgs/ibm_logo.png)

## Roms

Testing against the [chip8-test-suite](https://github.com/Timendus/chip8-test-suite) by [Timendus](https://github.com/Timendus/):

- [x] 1-chip8-logo.ch8
- [x] 2-ibm-logo.ch8
- [x] 3-corax+.ch8
- [ ] 4-flags.ch8
  - 8XY6 ✓ ✓ ✕
  - 8XYE ✓ ✓ ✕
- [ ] 5-quirks.ch8
  - [ ] CHIP-8
    - VF-RESET: OFF ✕
    - MEMORY: OFF ✕
    - DISP.WAIT: ON ✓
    - CLIPPING: ON ✓
    - SHIFTING: OFF ✓
    - JUMPING: OFF ✓
  - [ ] SUPER-CHIP
    - ✕
  - [ ] XO-CHIP
    - ✕
- [ ] 6-keypad.ch8
  - Key Down ✓
  - Key Up ✓
  - Key Pressed ✕
- [ ] 7-beep.ch8
  - ✕
- [ ] 8-scrolling.ch8
  - ✕

## Resources

- <http://devernay.free.fr/hacks/chip8/C8TECH10.HTM>
- <https://en.wikipedia.org/wiki/CHIP-8>
