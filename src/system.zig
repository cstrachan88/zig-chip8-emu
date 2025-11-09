const Self = @This();

const std = @import("std");

const main = @import("main.zig");

// NOTE: see note below
// const builtin = @import("builtin");

const c = @cImport({
    @cDefine("RGFW_OPENGL", {});
    @cInclude("RGFW.h");
    @cInclude("GL/gl.h");

    // NOTE: Using the switch below means I don't get auto complete from the c libs
    // // Platform‑specific OpenGL header
    // switch (builtin.os.tag) {
    //     .macos => @cInclude("OpenGL/gl.h"),
    //     else => @cInclude("GL/gl.h"),
    // }
});

pub const SystemError = error{
    WindowWidthNotDivisibleBy64,
    WindowCreationFailed,
    TextureCreationFailed,
};

const RGFW_TRUE: u8 = 1;
const RGFW_FALSE: u8 = 0;

// Struct members: ----------------------------------------------------------------

ctx: *main.Context,

should_close: bool,

win: *c.RGFW_window,
tex: c.GLuint,

pixels: []u8,
pixels_w: i32,
pixels_h: i32,

// --------------------------------------------------------------------------------

pub fn init(window_w: i32, chip8_w: i32, chip8_h: i32, ctx: *main.Context) !Self {
    if (@as(u32, @intCast(window_w)) % 64 != 0) return SystemError.WindowWidthNotDivisibleBy64;

    const scale = @divExact(window_w, @as(i32, chip8_w));
    const window_h = scale * @as(i32, chip8_h);

    const win = c.RGFW_createWindow("CHIP-8", 0, 0, window_w, window_h, c.RGFW_windowCenter | c.RGFW_windowOpenGL);
    if (win == null) return SystemError.WindowCreationFailed;

    const tex = try create_texture(chip8_w, chip8_h);

    var self = Self{
        .ctx = ctx,
        .win = win.?,
        .should_close = false,
        .tex = tex,
        .pixels = try ctx.allocator.alloc(u8, @intCast(chip8_w * chip8_h)),
        .pixels_w = chip8_w,
        .pixels_h = chip8_h,
    };
    errdefer self.deinit();

    // Turn off vsync since we want to set 60fps
    c.RGFW_window_swapInterval_OpenGL(win, RGFW_FALSE);

    // // Set up key callback
    // _ = c.RGFW_setKeyCallback(keyfunc);

    // NOTE: viewport and texture never change so just set here
    c.glViewport(0, 0, window_w, window_h);
    c.glBindTexture(c.GL_TEXTURE_2D, self.tex);

    return self;
}

pub fn deinit(self: *const Self) void {
    self.ctx.allocator.free(self.pixels);
    c.glDeleteTextures(1, &self.tex);
    c.RGFW_window_close(self.win);
}

pub fn handle_window_events(self: *Self) void {
    var event: c.RGFW_event = undefined;

    while (c.RGFW_window_checkEvent(self.win, &event) == RGFW_TRUE) {
        switch (event.type) {
            c.RGFW_quit => c.RGFW_window_setShouldClose(self.win, RGFW_TRUE),
            c.RGFW_keyPressed => {
                if (event.key.value == c.RGFW_escape) c.RGFW_window_setShouldClose(self.win, RGFW_TRUE);
            },
            else => {},
        }
    }

    self.should_close = c.RGFW_window_shouldClose(self.win) != RGFW_FALSE;
}

pub fn get_key_state(_: Self) [16]bool {
    var key_state: [16]bool = undefined;

    // 1 2 3 4
    // Q W E R
    // A S D F
    // Z X C V
    key_state[0] = c.RGFW_isKeyDown(c.RGFW_1) == RGFW_TRUE;
    key_state[1] = c.RGFW_isKeyDown(c.RGFW_2) == RGFW_TRUE;
    key_state[2] = c.RGFW_isKeyDown(c.RGFW_3) == RGFW_TRUE;
    key_state[3] = c.RGFW_isKeyDown(c.RGFW_4) == RGFW_TRUE;
    key_state[4] = c.RGFW_isKeyDown(c.RGFW_q) == RGFW_TRUE;
    key_state[5] = c.RGFW_isKeyDown(c.RGFW_w) == RGFW_TRUE;
    key_state[6] = c.RGFW_isKeyDown(c.RGFW_e) == RGFW_TRUE;
    key_state[7] = c.RGFW_isKeyDown(c.RGFW_r) == RGFW_TRUE;
    key_state[8] = c.RGFW_isKeyDown(c.RGFW_a) == RGFW_TRUE;
    key_state[9] = c.RGFW_isKeyDown(c.RGFW_s) == RGFW_TRUE;
    key_state[10] = c.RGFW_isKeyDown(c.RGFW_d) == RGFW_TRUE;
    key_state[11] = c.RGFW_isKeyDown(c.RGFW_f) == RGFW_TRUE;
    key_state[12] = c.RGFW_isKeyDown(c.RGFW_z) == RGFW_TRUE;
    key_state[13] = c.RGFW_isKeyDown(c.RGFW_x) == RGFW_TRUE;
    key_state[14] = c.RGFW_isKeyDown(c.RGFW_c) == RGFW_TRUE;
    key_state[15] = c.RGFW_isKeyDown(c.RGFW_v) == RGFW_TRUE;

    return key_state;
}

pub fn update_display(self: *const Self) void {
    // c.glBindTexture(c.GL_TEXTURE_2D, self.tex);
    c.glTexSubImage2D(c.GL_TEXTURE_2D, 0, 0, 0, self.pixels_w, self.pixels_h, c.GL_LUMINANCE, c.GL_UNSIGNED_BYTE, &self.pixels[0]);
}

pub fn render(self: *const Self) void {
    c.glClearColor(0.2, 0.2, 0.3, 1.0);
    c.glClear(c.GL_COLOR_BUFFER_BIT);

    c.glEnable(c.GL_TEXTURE_2D);
    // c.glBindTexture(c.GL_TEXTURE_2D, self.tex);

    c.glBegin(c.GL_QUADS);
        c.glTexCoord2f(0.0, 1.0); c.glVertex2f(-1.0, -1.0);
        c.glTexCoord2f(1.0, 1.0); c.glVertex2f(1.0, -1.0);
        c.glTexCoord2f(1.0, 0.0); c.glVertex2f(1.0, 1.0);
        c.glTexCoord2f(0.0, 0.0); c.glVertex2f(-1.0, 1.0);
    c.glEnd();

    c.glDisable(c.GL_TEXTURE_2D);

    c.RGFW_window_swapBuffers_OpenGL(self.win);
}

fn create_texture(width: i32, height: i32) !c.GLuint {
    var tex: c.GLuint = 0;
    c.glGenTextures(1, &tex);

    if (tex == 0) return SystemError.TextureCreationFailed;

    c.glBindTexture(c.GL_TEXTURE_2D, tex);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_CLAMP);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_CLAMP);
    c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_LUMINANCE, width, height, 0, c.GL_LUMINANCE, c.GL_UNSIGNED_BYTE, null);
    return tex;
}

// // Key callback function - must use C calling convention
// export fn keyfunc(win: ?*c.RGFW_window, key: c.RGFW_key, keyChar: u8, keyMod: c.RGFW_keymod, repeat: u8, pressed: u8) void {
//     _ = keyChar;
//     _ = keyMod;
//     _ = repeat;
//     _ = win;

//     // if (key == c.RGFW_escape and pressed == RGFW_TRUE) {
//     //     c.RGFW_window_setShouldClose(win, RGFW_TRUE);
//     // }

//     if (key == c.RGFW_w and pressed == RGFW_TRUE) {
//         std.debug.print("W PRESSED\n", .{});
//     }
// }
