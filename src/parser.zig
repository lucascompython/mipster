const std = @import("std");
const Memory = @import("memory.zig").Memory;
const DATA_START = @import("memory.zig").DATA_START;
const TEXT_START = @import("memory.zig").TEXT_START;
const LabelTable = @import("labels.zig").LabelTable;
const Tokenizer = @import("tokenizer.zig").Tokenizer;
const Token = @import("tokenizer.zig").Token;
const inst = @import("instruction.zig");
const Instruction = inst.Instruction;

pub const ParseError = error{
    DataOutOfMemory,
    InvalidDirective,
    InvalidToken,
    InvalidInstruction,
    OutOfMemory,
};

pub const ParsedProgram = struct {
    instructions: []const Instruction,
    labels: LabelTable,
    data_end: u32,
};

const MAX_INSTR_TOKENS = 16;

pub fn parseProgram(allocator: std.mem.Allocator, noalias src: []const u8, noalias mem: *Memory) ParseError!ParsedProgram {
    var tokenizer = Tokenizer.init(src);
    var labels = LabelTable.init(allocator);
    errdefer labels.map.deinit();

    var instructions: std.ArrayList(Instruction) = .empty;
    errdefer instructions.deinit(allocator);

    var in_data = false;
    var in_text = true; // default to text section
    var data_ptr: u32 = DATA_START;
    var pending: ?Token = null;

    while (true) {
        const token = if (pending) |p| blk: {
            pending = null;
            break :blk p;
        } else tokenizer.next();

        switch (token.type) {
            .EOF => break,
            .Newline => continue,
            .Invalid => return error.InvalidToken,
            .Directive => {
                const name = token.lexeme;
                if (std.mem.eql(u8, name, ".data")) {
                    in_data = true;
                    in_text = false;
                } else if (std.mem.eql(u8, name, ".text")) {
                    in_data = false;
                    in_text = true;
                } else if (in_data and std.mem.eql(u8, name, ".asciiz")) {
                    const str_tok = tokenizer.next();
                    if (str_tok.type != .String or str_tok.lexeme.len < 2) {
                        return error.InvalidDirective;
                    }
                    const content = str_tok.lexeme[1 .. str_tok.lexeme.len - 1];
                    data_ptr = try writeAsciiz(mem, data_ptr, content);
                } else if (in_data and std.mem.eql(u8, name, ".space")) {
                    const size_tok = tokenizer.next();
                    if (size_tok.type != .Integer) {
                        return error.InvalidDirective;
                    }
                    const size = std.fmt.parseInt(u32, size_tok.lexeme, 0) catch return error.InvalidDirective;
                    const offset: usize = data_ptr - DATA_START;
                    if (size > mem.data.len - offset) {
                        return error.DataOutOfMemory;
                    }
                    @memset(mem.data[offset..][0..size], 0);
                    data_ptr += size;
                } else {
                    return error.InvalidDirective;
                }
            },
            .Identifier => {
                const next_tok = tokenizer.next();
                if (next_tok.type == .Colon) {
                    if (in_data) {
                        try labels.put(token.lexeme, data_ptr);
                    } else {
                        const addr = TEXT_START + (@as(u32, @intCast(instructions.items.len)) * 4);
                        try labels.put(token.lexeme, addr);
                    }
                    continue;
                }

                if (!in_text) {
                    pending = next_tok;
                    continue;
                }

                var instr_buf: [MAX_INSTR_TOKENS]Token = undefined;
                var len: usize = 0;
                instr_buf[len] = token;
                len += 1;

                var cur = next_tok;
                while (cur.type != .Newline and cur.type != .EOF) : (cur = tokenizer.next()) {
                    if (cur.type == .Invalid) return error.InvalidToken;
                    if (len >= MAX_INSTR_TOKENS) return error.InvalidInstruction;
                    instr_buf[len] = cur;
                    len += 1;
                }

                const instr = inst.decode(instr_buf[0..len]) orelse return error.InvalidInstruction;
                try instructions.append(allocator, instr);
            },
            else => return error.InvalidInstruction,
        }
    }

    return .{
        .instructions = try instructions.toOwnedSlice(allocator),
        .labels = labels,
        .data_end = data_ptr,
    };
}

fn writeAsciiz(noalias mem: *Memory, data_ptr: u32, noalias content: []const u8) ParseError!u32 {
    var cursor = data_ptr;
    var ci: usize = 0;
    while (ci < content.len) : (ci += 1) {
        const offset: usize = cursor - DATA_START;
        if (offset >= mem.data.len) return error.DataOutOfMemory;

        var char = content[ci];
        if (char == '\\' and ci + 1 < content.len) {
            if (inst.decodeEscape(content[ci + 1])) |escaped| {
                char = escaped;
                ci += 1;
            }
        }
        mem.data[offset] = char;
        cursor += 1;
    }

    const term_offset: usize = cursor - DATA_START;
    if (term_offset >= mem.data.len) return error.DataOutOfMemory;
    mem.data[term_offset] = 0;
    return cursor + 1;
}

test "parseProgram handles escaped backslashes and inline labels" {
    const allocator = std.testing.allocator;
    const mem = try allocator.create(Memory);
    defer allocator.destroy(mem);
    mem.* = Memory.init();

    const src =
        \\.data
        \\path: .asciiz "C:\\tmp\n"
        \\buf: .space 4
        \\.text
        \\main: li $t0, 1 # comment: with colon
        \\beq $t0, $zero, main
    ;

    const parsed = try parseProgram(allocator, src, mem);
    defer allocator.free(parsed.instructions);
    var labels = parsed.labels;
    defer labels.map.deinit();

    try std.testing.expectEqual(@as(usize, 2), parsed.instructions.len);
    try std.testing.expectEqualStrings("C:\\tmp\n", mem.data[0..7]);
    try std.testing.expectEqual(@as(u8, 0), mem.data[7]);
    try std.testing.expectEqual(DATA_START + 8, labels.get("buf").?);
    try std.testing.expectEqual(TEXT_START, labels.get("main").?);
    try std.testing.expectEqual(DATA_START + 12, parsed.data_end);
}
