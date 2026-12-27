const std = @import("std");
const parseReg = @import("cpu.zig").parseReg;
const Token = @import("tokenizer.zig").Token;
const TokenType = @import("tokenizer.zig").TokenType;

fn parseFReg(noalias name: []const u8) ?u8 {
    if (name.len < 3 or name[0] != '$' or name[1] != 'f') return null;
    const reg = std.fmt.parseInt(u8, name[2..], 10) catch return null;
    return if (reg < 32) reg else null;
}

pub const Instruction = union(enum) {
    Add: struct { rd: u8, rs: u8, rt: u8 },
    Addi: struct { rt: u8, rs: u8, imm: i16 },
    Subi: struct { rt: u8, rs: u8, imm: i16 },
    Lw: struct { rt: u8, base: u8, offset: i16 },
    Sw: struct { rt: u8, base: u8, offset: i16 },
    Andi: struct { rt: u8, rs: u8, imm: u32 },

    Lui: struct { rt: u8, imm: u16 },
    Ori: struct { rt: u8, rs: u8, imm: u16 },
    Syscall: void,

    J: struct { label: []const u8 },
    Jal: struct { label: []const u8 },
    Jr: struct { rs: u8 },
    Beq: struct { rs: u8, rt: u8, label: []const u8 },
    Bne: struct { rs: u8, rt: u8, label: []const u8 },
    Bgez: struct { rs: u8, label: []const u8 },
    Beqz: struct { rs: u8, label: []const u8 },

    Li: struct { rt: u8, imm: i32 },
    La: struct { rt: u8, label: []const u8 },
    Lbu: struct { rt: u8, offset: i16, base: u8 },
    Move: struct { rd: u8, rs: u8 },

    And: struct { rd: u8, rs: u8, rt: u8 },
    Or: struct { rd: u8, rs: u8, rt: u8 },
    Nor: struct { rd: u8, rs: u8, rt: u8 },
    Xor: struct { rd: u8, rs: u8, rt: u8 },
    Mtc1: struct { rt: u8, fs: u8 },
    @"cvt.s.w": struct { fd: u8, fs: u8 },
    @"mov.s": struct { fd: u8, fs: u8 },
    @"mul.s": struct { fd: u8, fs: u8, ft: u8 },
    @"div.s": struct { fd: u8, fs: u8, ft: u8 },
    @"add.s": struct { fd: u8, fs: u8, ft: u8 },
    @"sub.s": struct { fd: u8, fs: u8, ft: u8 },

    Sll: struct { rd: u8, rt: u8, shamt: u5 },
};

pub const OpCode = std.meta.Tag(Instruction);

fn toLowerComptime(comptime input: []const u8) []const u8 {
    comptime {
        var buf: [input.len]u8 = undefined;
        for (input, 0..) |c, i| {
            buf[i] = std.ascii.toLower(c);
        }
        const final = buf;
        return &final;
    }
}

pub const OPCODE_MAP = blk: {
    const field_names = @typeInfo(Instruction).@"union".field_names;
    var kvs: [field_names.len]struct { []const u8, OpCode } = undefined;

    for (field_names, 0..) |name, i| {
        kvs[i] = .{ toLowerComptime(name), @field(OpCode, name) };
    }

    break :blk std.StaticStringMap(OpCode).initComptime(kvs);
};

pub fn decodeEscape(c: u8) ?u8 {
    return switch (c) {
        'n' => '\n',
        't' => '\t',
        'r' => '\r',
        '0' => 0,
        '\\' => '\\',
        '"' => '"',
        '\'' => '\'',
        else => null,
    };
}

fn decodeCharLiteral(lexeme: []const u8) ?u8 {
    if (lexeme.len < 3 or lexeme[0] != '\'' or lexeme[lexeme.len - 1] != '\'') return null;
    if (lexeme.len == 3 and lexeme[1] != '\\') return lexeme[1];
    if (lexeme.len == 4 and lexeme[1] == '\\') return decodeEscape(lexeme[2]);
    return null;
}

inline fn matchToken(tokens: []const Token, idx: *usize, expected: TokenType) ?Token {
    if (idx.* >= tokens.len) return null;
    const t = tokens[idx.*];
    if (t.type == expected) {
        idx.* += 1;
        return t;
    }
    return null;
}

inline fn matchReg(tokens: []const Token, idx: *usize) ?u8 {
    const t = matchToken(tokens, idx, .Register) orelse return null;
    return parseReg(t.lexeme);
}

inline fn matchFReg(tokens: []const Token, idx: *usize) ?u8 {
    const t = matchToken(tokens, idx, .Register) orelse return null;
    return parseFReg(t.lexeme);
}

fn matchImm(tokens: []const Token, idx: *usize, comptime T: type) ?T {
    if (idx.* >= tokens.len) return null;
    const t = tokens[idx.*];

    if (t.type == .Integer) {
        idx.* += 1;
        if (t.lexeme.len >= 3 and t.lexeme[0] == '\'') {
            const ch = decodeCharLiteral(t.lexeme) orelse return null;
            return @intCast(ch);
        }
        return std.fmt.parseInt(T, t.lexeme, 0) catch null;
    }
    if (t.type == .Minus) {
        if (@typeInfo(T).int.signedness == .unsigned) return null;
        idx.* += 1;
        if (idx.* >= tokens.len or tokens[idx.*].type != .Integer) return null;
        const next = tokens[idx.*];
        if (next.lexeme.len >= 1 and next.lexeme[0] == '\'') return null;
        idx.* += 1;
        const val = std.fmt.parseInt(T, next.lexeme, 0) catch return null;
        return std.math.negate(val) catch null;
    }
    if (t.type == .Plus) {
        idx.* += 1;
        if (idx.* >= tokens.len or tokens[idx.*].type != .Integer) return null;
        const next = tokens[idx.*];
        if (next.lexeme.len >= 1 and next.lexeme[0] == '\'') return null;
        idx.* += 1;
        return std.fmt.parseInt(T, next.lexeme, 0) catch null;
    }
    return null;
}

inline fn matchLabel(tokens: []const Token, idx: *usize) ?[]const u8 {
    const t = matchToken(tokens, idx, .Identifier) orelse return null;
    return t.lexeme;
}

inline fn skipComma(tokens: []const Token, idx: *usize) void {
    if (idx.* < tokens.len and tokens[idx.*].type == .Comma) {
        idx.* += 1;
    }
}

const MemOperand = struct {
    rt: u8,
    offset: i16,
    base: u8,
};

fn matchMemOperand(tokens: []const Token, idx: *usize) ?MemOperand {
    const rt = matchReg(tokens, idx) orelse return null;
    skipComma(tokens, idx);
    const offset = matchImm(tokens, idx, i16) orelse return null;
    _ = matchToken(tokens, idx, .LParen) orelse return null;
    const base = matchReg(tokens, idx) orelse return null;
    _ = matchToken(tokens, idx, .RParen) orelse return null;
    return .{ .rt = rt, .offset = offset, .base = base };
}

const RType = struct { rd: u8, rs: u8, rt: u8 };

fn matchRType(tokens: []const Token, idx: *usize) ?RType {
    const rd = matchReg(tokens, idx) orelse return null;
    skipComma(tokens, idx);
    const rs = matchReg(tokens, idx) orelse return null;
    skipComma(tokens, idx);
    const rt = matchReg(tokens, idx) orelse return null;
    return .{ .rd = rd, .rs = rs, .rt = rt };
}

const FType3 = struct { fd: u8, fs: u8, ft: u8 };

fn matchFType3(tokens: []const Token, idx: *usize) ?FType3 {
    const fd = matchFReg(tokens, idx) orelse return null;
    skipComma(tokens, idx);
    const fs = matchFReg(tokens, idx) orelse return null;
    skipComma(tokens, idx);
    const ft = matchFReg(tokens, idx) orelse return null;
    return .{ .fd = fd, .fs = fs, .ft = ft };
}

const FType2 = struct { fd: u8, fs: u8 };

fn matchFType2(tokens: []const Token, idx: *usize) ?FType2 {
    const fd = matchFReg(tokens, idx) orelse return null;
    skipComma(tokens, idx);
    const fs = matchFReg(tokens, idx) orelse return null;
    return .{ .fd = fd, .fs = fs };
}

pub fn decode(tokens: []const Token) ?Instruction {
    if (tokens.len == 0) return null;
    var i: usize = 0;

    const op_token = matchToken(tokens, &i, .Identifier) orelse return null;
    const opcode = OPCODE_MAP.get(op_token.lexeme) orelse return null;

    const instr: Instruction = switch (opcode) {
        .Add => blk: {
            const ops = matchRType(tokens, &i) orelse return null;
            break :blk .{ .Add = .{ .rd = ops.rd, .rs = ops.rs, .rt = ops.rt } };
        },
        .And => blk: {
            const ops = matchRType(tokens, &i) orelse return null;
            break :blk .{ .And = .{ .rd = ops.rd, .rs = ops.rs, .rt = ops.rt } };
        },
        .Or => blk: {
            const ops = matchRType(tokens, &i) orelse return null;
            break :blk .{ .Or = .{ .rd = ops.rd, .rs = ops.rs, .rt = ops.rt } };
        },
        .Nor => blk: {
            const ops = matchRType(tokens, &i) orelse return null;
            break :blk .{ .Nor = .{ .rd = ops.rd, .rs = ops.rs, .rt = ops.rt } };
        },
        .Xor => blk: {
            const ops = matchRType(tokens, &i) orelse return null;
            break :blk .{ .Xor = .{ .rd = ops.rd, .rs = ops.rs, .rt = ops.rt } };
        },
        .Addi => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const imm = matchImm(tokens, &i, i16) orelse return null;
            break :blk .{ .Addi = .{ .rt = rt, .rs = rs, .imm = imm } };
        },
        .Subi => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const imm = matchImm(tokens, &i, i16) orelse return null;
            break :blk .{ .Subi = .{ .rt = rt, .rs = rs, .imm = imm } };
        },
        .Andi => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const imm = matchImm(tokens, &i, u32) orelse return null;
            break :blk .{ .Andi = .{ .rt = rt, .rs = rs, .imm = imm } };
        },
        .Lui => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const imm = matchImm(tokens, &i, u16) orelse return null;
            break :blk .{ .Lui = .{ .rt = rt, .imm = imm } };
        },
        .Ori => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const imm = matchImm(tokens, &i, u16) orelse return null;
            break :blk .{ .Ori = .{ .rt = rt, .rs = rs, .imm = imm } };
        },
        .J => blk: {
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .J = .{ .label = label } };
        },
        .Jr => blk: {
            const rs = matchReg(tokens, &i) orelse return null;
            break :blk .{ .Jr = .{ .rs = rs } };
        },
        .Jal => blk: {
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .Jal = .{ .label = label } };
        },
        .Beq => blk: {
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .Beq = .{ .rs = rs, .rt = rt, .label = label } };
        },
        .Bne => blk: {
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .Bne = .{ .rs = rs, .rt = rt, .label = label } };
        },
        .Bgez => blk: {
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .Bgez = .{ .rs = rs, .label = label } };
        },
        .Beqz => blk: {
            const rs = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .Beqz = .{ .rs = rs, .label = label } };
        },
        .Lw => blk: {
            const ops = matchMemOperand(tokens, &i) orelse return null;
            break :blk .{ .Lw = .{ .rt = ops.rt, .base = ops.base, .offset = ops.offset } };
        },
        .Sw => blk: {
            const ops = matchMemOperand(tokens, &i) orelse return null;
            break :blk .{ .Sw = .{ .rt = ops.rt, .base = ops.base, .offset = ops.offset } };
        },
        .Lbu => blk: {
            const ops = matchMemOperand(tokens, &i) orelse return null;
            break :blk .{ .Lbu = .{ .rt = ops.rt, .offset = ops.offset, .base = ops.base } };
        },
        .Li => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const imm = matchImm(tokens, &i, i32) orelse return null;
            break :blk .{ .Li = .{ .rt = rt, .imm = imm } };
        },
        .La => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const label = matchLabel(tokens, &i) orelse return null;
            break :blk .{ .La = .{ .rt = rt, .label = label } };
        },
        .Move => blk: {
            const rd = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rs = matchReg(tokens, &i) orelse return null;
            break :blk .{ .Move = .{ .rd = rd, .rs = rs } };
        },
        .Sll => blk: {
            const rd = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const shamt = matchImm(tokens, &i, u5) orelse return null;
            break :blk .{ .Sll = .{ .rd = rd, .rt = rt, .shamt = shamt } };
        },
        .Syscall => .{ .Syscall = {} },
        .Mtc1 => blk: {
            const rt = matchReg(tokens, &i) orelse return null;
            skipComma(tokens, &i);
            const fs = matchFReg(tokens, &i) orelse return null;
            break :blk .{ .Mtc1 = .{ .rt = rt, .fs = fs } };
        },
        .@"cvt.s.w" => blk: {
            const ops = matchFType2(tokens, &i) orelse return null;
            break :blk .{ .@"cvt.s.w" = .{ .fd = ops.fd, .fs = ops.fs } };
        },
        .@"mov.s" => blk: {
            const ops = matchFType2(tokens, &i) orelse return null;
            break :blk .{ .@"mov.s" = .{ .fd = ops.fd, .fs = ops.fs } };
        },
        .@"mul.s" => blk: {
            const ops = matchFType3(tokens, &i) orelse return null;
            break :blk .{ .@"mul.s" = .{ .fd = ops.fd, .fs = ops.fs, .ft = ops.ft } };
        },
        .@"div.s" => blk: {
            const ops = matchFType3(tokens, &i) orelse return null;
            break :blk .{ .@"div.s" = .{ .fd = ops.fd, .fs = ops.fs, .ft = ops.ft } };
        },
        .@"add.s" => blk: {
            const ops = matchFType3(tokens, &i) orelse return null;
            break :blk .{ .@"add.s" = .{ .fd = ops.fd, .fs = ops.fs, .ft = ops.ft } };
        },
        .@"sub.s" => blk: {
            const ops = matchFType3(tokens, &i) orelse return null;
            break :blk .{ .@"sub.s" = .{ .fd = ops.fd, .fs = ops.fs, .ft = ops.ft } };
        },
    };

    if (i != tokens.len and tokens[i].type != .EOF) return null;
    return instr;
}

test "decode handles truncated, escaped char, trailing tokens, and negative hex" {
    const Tokenizer = @import("tokenizer.zig").Tokenizer;

    // Truncated immediate should return null, not panic.
    {
        var tok = Tokenizer.init("addi $t0, $t1");
        const tokens = try tok.tokenize(std.testing.allocator);
        defer std.testing.allocator.free(tokens);
        try std.testing.expectEqual(@as(?Instruction, null), decode(tokens));
    }

    // Escaped char literal should decode properly.
    {
        var tok = Tokenizer.init("li $t0, '\\n'");
        const tokens = try tok.tokenize(std.testing.allocator);
        defer std.testing.allocator.free(tokens);
        const instr = decode(tokens) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(@as(i32, '\n'), instr.Li.imm);
    }

    // Negative hex immediate should decode properly.
    {
        var tok = Tokenizer.init("addi $t0, $t1, -0x10");
        const tokens = try tok.tokenize(std.testing.allocator);
        defer std.testing.allocator.free(tokens);
        const instr = decode(tokens) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(@as(i16, -16), instr.Addi.imm);
    }

    // Extra trailing token should fail decode.
    {
        var tok = Tokenizer.init("syscall extra");
        const tokens = try tok.tokenize(std.testing.allocator);
        defer std.testing.allocator.free(tokens);
        try std.testing.expectEqual(@as(?Instruction, null), decode(tokens));
    }
}
