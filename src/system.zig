const Self = @This();

const std = @import("std");
const builtin = @import("builtin");

const c = @cImport({
    @cDefine("RGFW_OPENGL", {});
    @cInclude("RGFW.h");
    // Platform‑specific OpenGL header
    switch (builtin.os.tag) {
        .macos => @cInclude("OpenGL/gl.h"),
        else => @cInclude("GL/gl.h"),
    }
    // @cInclude("GL/gl.h"); // NOTE: Uncomment this to get autocomplete for gl.h

    @cDefine("MA_NO_DECODING", {});
    @cInclude("miniaudio.h");
});

const main = @import("main.zig");

pub const SystemError = error{
    WindowWidthNotDivisibleBy64,
    WindowCreationFailed,
    TextureCreationFailed,
};

const RGFW_TRUE: u8 = 1;
const RGFW_FALSE: u8 = 0;

// pub const Pixel = u8;
// pub const FG_COLOR: Pixel = 0xFF;
// pub const BG_COLOR: Pixel = 0x00;
// const PIXEL_GL_FORMAT = c.GL_LUMINANCE;
// const PIXEL_GL_TYPE = c.GL_UNSIGNED_BYTE;

// https://lospec.com/palette-list/note-2c
pub const Pixel = struct { r: u8, g: u8, b: u8 };
pub const FG_COLOR: Pixel = .{ .r = 0xED, .g = 0xF2, .b = 0xE2 };
pub const BG_COLOR: Pixel = .{ .r = 0x22, .g = 0x2A, .b = 0x3D };
const PIXEL_GL_FORMAT = c.GL_RGB;
const PIXEL_GL_TYPE = c.GL_UNSIGNED_BYTE;

// Struct members: ----------------------------------------------------------------

ctx: *main.Context,

should_close: bool,

win: *c.RGFW_window,
tex: c.GLuint,

pixels: []Pixel,
pixels_w: i32,
pixels_h: i32,

// Audio
audio_initialized: bool,
audio_context: *c.ma_context,
audio_waveform: *c.ma_waveform,
audio_device: *c.ma_device,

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
        .pixels = try ctx.allocator.alloc(Pixel, @intCast(chip8_w * chip8_h)),
        .pixels_w = chip8_w,
        .pixels_h = chip8_h,
        .audio_initialized = false,
        .audio_context = try ctx.allocator.create(c.ma_context),
        .audio_waveform = try ctx.allocator.create(c.ma_waveform),
        .audio_device = try ctx.allocator.create(c.ma_device),
    };
    errdefer self.deinit();

    // Turn off vsync since we want to set 60fps
    c.RGFW_window_swapInterval_OpenGL(win, RGFW_FALSE);

    // NOTE: viewport and texture never change so just set here
    c.glViewport(0, 0, window_w, window_h);
    c.glBindTexture(c.GL_TEXTURE_2D, self.tex);

    try init_audio(&self);

    return self;
}

pub fn deinit(self: *Self) void {
    // Clean up graphics first
    self.ctx.allocator.free(self.pixels);
    c.glDeleteTextures(1, &self.tex);
    c.RGFW_window_close(self.win);

    // Stop audio device if it's running to prevent worker thread from accessing freed memory
    if (self.audio_initialized) {
        if (c.ma_device_is_started(self.audio_device) == c.MA_TRUE) {
            _ = c.ma_device_stop(self.audio_device);
        }
        // Uninit device and waveform to properly clean up worker thread
        c.ma_device_uninit(self.audio_device);
        c.ma_waveform_uninit(self.audio_waveform);
        _ = c.ma_context_uninit(self.audio_context);
    }

    // Free heap-allocated audio structs
    self.ctx.allocator.destroy(self.audio_device);
    self.ctx.allocator.destroy(self.audio_waveform);
    self.ctx.allocator.destroy(self.audio_context);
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

pub fn update_audio(self: *Self, sound_timer: u8) void {
    if (!self.audio_initialized) return;

    const is_playing = c.ma_device_is_started(self.audio_device) == c.MA_TRUE;
    const should_play = sound_timer > 0;

    if (should_play and !is_playing) {
        _ = c.ma_device_start(self.audio_device);
    } else if (!should_play and is_playing) {
        _ = c.ma_device_stop(self.audio_device);
    }
}

pub fn update_display(self: *const Self) void {
    // c.glBindTexture(c.GL_TEXTURE_2D, self.tex);
    c.glTexSubImage2D(c.GL_TEXTURE_2D, 0, 0, 0, self.pixels_w, self.pixels_h, PIXEL_GL_FORMAT, PIXEL_GL_TYPE, &self.pixels[0]);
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
    c.glTexImage2D(c.GL_TEXTURE_2D, 0, PIXEL_GL_FORMAT, width, height, 0, PIXEL_GL_FORMAT, PIXEL_GL_TYPE, null);
    return tex;
}

fn init_audio(self: *Self) !void {
    if (self.audio_initialized) return;

    // Initialize context with default backend
    const context_config = c.ma_context_config_init();
    if (c.ma_context_init(null, 0, &context_config, self.audio_context) != c.MA_SUCCESS) {
        // std.debug.print("Failed to initialize audio context.\n", .{});
        return error.FailedToInitializeContext;
    }

    // Configure device for playback
    var device_config = c.ma_device_config_init(c.ma_device_type_playback);
    device_config.playback.format = c.ma_format_f32;
    device_config.playback.channels = 2;
    device_config.sampleRate = 48000;
    device_config.dataCallback = audio_callback;
    device_config.pUserData = self.audio_waveform;

    if (c.ma_device_init(self.audio_context, &device_config, self.audio_device) != c.MA_SUCCESS) {
        // std.debug.print("Failed to initialize audio device.\n", .{});
        return error.FailedToInitializeDevice;
    }

    // std.debug.print("Audio Device: {s}\n", .{self.audio_device.playback.name});

    // Initialize sine wave generator (440 Hz, 5% amplitude)
    const waveform_config = c.ma_waveform_config_init(self.audio_device.playback.format, self.audio_device.playback.channels, self.audio_device.sampleRate, c.ma_waveform_type_sine, 0.05, 440);
    _ = c.ma_waveform_init(&waveform_config, self.audio_waveform);

    self.audio_initialized = true;
}

export fn audio_callback(pDevice: [*c]c.ma_device, pOutput: ?*anyopaque, pInput: ?*const anyopaque, frameCount: c.ma_uint32) void {
    const waveform: *c.ma_waveform = @ptrCast(@alignCast(pDevice.*.pUserData));
    _ = c.ma_waveform_read_pcm_frames(waveform, pOutput, frameCount, null);
    _ = pInput;
}
