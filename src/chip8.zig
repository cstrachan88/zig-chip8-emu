const Self = @This();

const std = @import("std");

pub const Chip8Error = error{
    FileTooBig,
};

pub const Options = struct {
    memory_size: usize,
    program_start: u16,
    stack_size: usize,
};

pub const Cpu = struct {
    pc: u16,
};

// Struct members:
cpu: Cpu,
memory: []u8,

pub fn init(options: Options, clear_memory: bool, allocator: std.mem.Allocator) !Self {
    var self = Self{
        .cpu = std.mem.zeroInit(Cpu, .{ .pc = options.program_start }),
        .memory = try allocator.alloc(u8, options.memory_size),
    };

    if (clear_memory) @memset(self.memory, 0);

    errdefer self.deinit();

    return self;
}

pub fn deinit(self: Self, allocator: std.mem.Allocator) void {
    allocator.free(self.memory);
}

pub fn load_rom(self: Self, rom_path: []const u8, clear_memory: bool) !u64 {
    const rom_file = try std.fs.cwd().openFile(rom_path, .{});
    defer rom_file.close();

    const rom_size = try rom_file.getEndPos();

    if (rom_size > self.memory.len - self.cpu.pc) return Chip8Error.FileTooBig;

    if (clear_memory) @memset(self.memory[self.cpu.pc + rom_size ..], 0);
    _ = try rom_file.readAll(self.memory[self.cpu.pc..]);

    return rom_size;
}
