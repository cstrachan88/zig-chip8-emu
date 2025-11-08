const Self = @This();

pub fn init() Self {
    var self = Self{};
    errdefer self.deinit();
    return self;
}

pub fn deinit(self: Self) void {
    _ = self;
}
