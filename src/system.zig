const Self = @This();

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

const RGFW_TRUE: u8 = 1;
const RGFW_FALSE: u8 = 0;

win: *c.RGFW_window,
should_close: bool,

pub fn init(window_w: i32, window_h: i32, vsync: bool) !Self {
    const win = c.RGFW_createWindow("zig + rgfw", 0, 0, window_w, window_h, c.RGFW_windowCenter | c.RGFW_windowOpenGL);
    if (win == null) return error.WindowCreationFailed;

    // TODO: errdefer

    // Window settings
    c.RGFW_window_swapInterval_OpenGL(win, @intFromBool(vsync));

    const self = Self{
        .win = win.?,
        .should_close = false,
    };
    return self;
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

pub fn render(self: Self) void {
    c.glClearColor(1.0, 1.0, 1.0, 1.0);
    c.glClear(c.GL_COLOR_BUFFER_BIT | c.GL_DEPTH_BUFFER_BIT);

    c.glBegin(c.GL_TRIANGLES);
        c.glColor3f(1.0, 0.0, 0.0); c.glVertex2f(-0.6, -0.75);
        c.glColor3f(0.0, 1.0, 0.0); c.glVertex2f(0.6, -0.75);
        c.glColor3f(0.0, 0.0, 1.0); c.glVertex2f(0.0, 0.75);
    c.glEnd();

    c.RGFW_window_swapBuffers_OpenGL(self.win);
    c.glFlush();
}

pub fn deinit(self: Self) void {
    c.RGFW_window_close(self.win);
}
