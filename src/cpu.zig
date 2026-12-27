const std = @import("std");
const TEXT_START = @import("memory.zig").TEXT_START;

pub const Register = enum(u8) {
    zero = 0,
    at,
    v0,
    v1,
    a0,
    a1,
    a2,
    a3,
    t0,
    t1,
    t2,
    t3,
    t4,
    t5,
    t6,
    t7,
    s0,
    s1,
    s2,
    s3,
    s4,
    s5,
    s6,
    s7,
    t8,
    t9,
    k0,
    k1,
    gp,
    sp,
    fp,
    ra,
};

pub const REGISTER_MAP = blk: {
    const field_names = @typeInfo(Register).@"enum".field_names;
    var kvs: [field_names.len]struct { []const u8, u8 } = undefined;

    for (field_names, 0..) |name, i| {
        kvs[i] = .{ name, i };
    }

    break :blk std.StaticStringMap(u8).initComptime(kvs);
};

pub fn parseReg(noalias name: []const u8) ?u8 {
    if (name.len < 2 or name[0] != '$') return null;

    const r = name[1..];
    if (REGISTER_MAP.get(r)) |reg| return reg;
    const num = std.fmt.parseInt(u8, r, 10) catch return null;
    return if (num < 32) num else null;
}

pub const Cpu = struct {
    regs: [32]u32,
    fregs: [32]f32,
    pc: u32,

    pub fn init() Cpu {
        var cpu = Cpu{
            .regs = @splat(0),
            .fregs = @splat(0),
            .pc = TEXT_START,
        };
        cpu.regs[@intFromEnum(Register.sp)] = @import("memory.zig").STACK_START; // stack pointer
        return cpu;
    }
};
