const rl = @import("raylib");

pub fn main() anyerror!void {
    const screenWidth = 1200;
    const screenHeight = 800;

    rl.setTargetFPS(60);
    rl.initWindow(screenWidth, screenHeight, "raylib+zig test");
    defer rl.closeWindow();

    while (!rl.windowShouldClose()) {
        rl.beginDrawing();
        rl.clearBackground(.ray_white);
        rl.endDrawing();
    }
}
