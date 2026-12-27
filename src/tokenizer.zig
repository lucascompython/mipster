const std = @import("std");

pub const TokenType = enum {
    Identifier,
    Directive,
    Register,
    Integer,
    Float,
    String,
    Comma,
    Colon,
    LParen,
    RParen,
    Plus,
    Minus,
    Newline,
    Invalid,
    EOF,
};

pub const Token = struct {
    type: TokenType,
    lexeme: []const u8,
    line: u32,
    col: u32,
};

pub const Tokenizer = struct {
    src: []const u8,
    index: usize = 0,
    line: u32 = 1,
    col: u32 = 1,

    pub fn init(src: []const u8) Tokenizer {
        return .{ .src = src };
    }

    /// Allocates and returns all tokens up to and including `.EOF`.
    pub fn tokenize(self: *Tokenizer, allocator: std.mem.Allocator) ![]Token {
        var tokens: std.ArrayList(Token) = .empty;
        errdefer tokens.deinit(allocator);

        while (true) {
            const token = self.next();
            try tokens.append(allocator, token);
            if (token.type == .EOF) break;
        }

        return tokens.toOwnedSlice(allocator);
    }

    /// Returns the next token without heap allocation.
    pub fn next(self: *Tokenizer) Token {
        self.skipWhitespaceAndComments();

        if (self.index >= self.src.len) {
            return .{ .type = .EOF, .lexeme = "", .line = self.line, .col = self.col };
        }

        const start_index = self.index;
        const start_line = self.line;
        const start_col = self.col;
        const c = self.advance();

        return switch (c) {
            ',' => self.makeToken(.Comma, start_index, start_line, start_col),
            ':' => self.makeToken(.Colon, start_index, start_line, start_col),
            '(' => self.makeToken(.LParen, start_index, start_line, start_col),
            ')' => self.makeToken(.RParen, start_index, start_line, start_col),
            '+' => self.makeToken(.Plus, start_index, start_line, start_col),
            '-' => if (std.ascii.isDigit(self.peek()))
                self.scanNumber(start_index, start_line, start_col, true)
            else
                self.makeToken(.Minus, start_index, start_line, start_col),
            '\n' => self.makeToken(.Newline, start_index, start_line, start_col),
            '.' => self.scanDirective(start_index, start_line, start_col),
            '$' => self.scanRegister(start_index, start_line, start_col),
            '"' => self.scanString(start_index, start_line, start_col),
            '\'' => self.scanChar(start_index, start_line, start_col),
            else => {
                if (std.ascii.isDigit(c)) {
                    return self.scanNumber(start_index, start_line, start_col, false);
                }
                if (isIdentStart(c)) {
                    while (isIdentContinue(self.peek())) _ = self.advance();
                    return self.makeToken(.Identifier, start_index, start_line, start_col);
                }
                return self.makeToken(.Invalid, start_index, start_line, start_col);
            },
        };
    }

    inline fn makeToken(self: *const Tokenizer, token_type: TokenType, start_index: usize, start_line: u32, start_col: u32) Token {
        return .{
            .type = token_type,
            .lexeme = self.src[start_index..self.index],
            .line = start_line,
            .col = start_col,
        };
    }

    inline fn advance(self: *Tokenizer) u8 {
        if (self.index >= self.src.len) return 0;
        const c = self.src[self.index];
        self.index += 1;
        if (c == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        return c;
    }

    inline fn peek(self: *const Tokenizer) u8 {
        if (self.index >= self.src.len) return 0;
        return self.src[self.index];
    }

    inline fn peekAt(self: *const Tokenizer, offset: usize) u8 {
        const pos = self.index + offset;
        if (pos >= self.src.len) return 0;
        return self.src[pos];
    }

    inline fn isIdentStart(c: u8) bool {
        return std.ascii.isAlphabetic(c) or c == '_';
    }

    inline fn isIdentContinue(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_' or c == '.';
    }

    fn isBinaryDigit(c: u8) bool {
        return c == '0' or c == '1';
    }

    fn isOctalDigit(c: u8) bool {
        return c >= '0' and c <= '7';
    }

    fn scanDirective(self: *Tokenizer, start_index: usize, start_line: u32, start_col: u32) Token {
        if (!isIdentStart(self.peek()) and !std.ascii.isDigit(self.peek())) {
            return self.makeToken(.Invalid, start_index, start_line, start_col);
        }
        while (isIdentContinue(self.peek())) _ = self.advance();
        return self.makeToken(.Directive, start_index, start_line, start_col);
    }

    fn scanRegister(self: *Tokenizer, start_index: usize, start_line: u32, start_col: u32) Token {
        const reg_start = self.index;
        while (std.ascii.isAlphanumeric(self.peek())) _ = self.advance();
        const token_type: TokenType = if (self.index == reg_start) .Invalid else .Register;
        return self.makeToken(token_type, start_index, start_line, start_col);
    }

    fn scanString(self: *Tokenizer, start_index: usize, start_line: u32, start_col: u32) Token {
        while (true) {
            const c = self.peek();
            if (c == 0 or c == '\n') {
                return self.makeToken(.Invalid, start_index, start_line, start_col);
            }
            _ = self.advance();
            if (c == '"') {
                return self.makeToken(.String, start_index, start_line, start_col);
            }
            if (c == '\\') {
                const escaped = self.peek();
                if (escaped == 0 or escaped == '\n') {
                    return self.makeToken(.Invalid, start_index, start_line, start_col);
                }
                _ = self.advance();
            }
        }
    }

    fn scanChar(self: *Tokenizer, start_index: usize, start_line: u32, start_col: u32) Token {
        const first = self.peek();
        if (first == 0 or first == '\n' or first == '\'') {
            return self.makeToken(.Invalid, start_index, start_line, start_col);
        }
        _ = self.advance();
        if (first == '\\') {
            const escaped = self.peek();
            if (escaped == 0 or escaped == '\n') {
                return self.makeToken(.Invalid, start_index, start_line, start_col);
            }
            _ = self.advance();
        }
        if (self.peek() != '\'') {
            return self.makeToken(.Invalid, start_index, start_line, start_col);
        }
        _ = self.advance();
        return self.makeToken(.Integer, start_index, start_line, start_col);
    }

    fn scanNumber(self: *Tokenizer, start_index: usize, start_line: u32, start_col: u32, is_negative: bool) Token {
        const first_digit = if (is_negative) self.advance() else self.src[start_index];

        if (first_digit == '0') {
            const prefix = self.peek();
            if (prefix == 'x' or prefix == 'X') {
                _ = self.advance();
                return self.scanRadixDigits(start_index, start_line, start_col, std.ascii.isHex);
            }
            if (prefix == 'b' or prefix == 'B') {
                _ = self.advance();
                return self.scanRadixDigits(start_index, start_line, start_col, isBinaryDigit);
            }
            if (prefix == 'o' or prefix == 'O') {
                _ = self.advance();
                return self.scanRadixDigits(start_index, start_line, start_col, isOctalDigit);
            }
        }

        while (std.ascii.isDigit(self.peek())) _ = self.advance();

        if (self.peek() == '.' and std.ascii.isDigit(self.peekAt(1))) {
            _ = self.advance(); // '.'
            while (std.ascii.isDigit(self.peek())) _ = self.advance();
            return self.makeToken(.Float, start_index, start_line, start_col);
        }

        return self.makeToken(.Integer, start_index, start_line, start_col);
    }

    fn scanRadixDigits(
        self: *Tokenizer,
        start_index: usize,
        start_line: u32,
        start_col: u32,
        comptime isValidDigit: fn (u8) bool,
    ) Token {
        const digits_start = self.index;
        while (isValidDigit(self.peek())) _ = self.advance();
        const token_type: TokenType = if (self.index == digits_start) .Invalid else .Integer;
        return self.makeToken(token_type, start_index, start_line, start_col);
    }

    fn skipWhitespaceAndComments(self: *Tokenizer) void {
        while (self.index < self.src.len) {
            switch (self.src[self.index]) {
                ' ', '\t', '\r' => _ = self.advance(),
                '#' => {
                    while (self.index < self.src.len and self.src[self.index] != '\n') {
                        _ = self.advance();
                    }
                },
                else => return,
            }
        }
    }
};

test "tokenizer basic instruction and line tracking" {
    var tokenizer = Tokenizer.init("add $t0, $t1, $t2 # comment: here\nli $t3, -42\n");
    const tokens = try tokenizer.tokenize(std.testing.allocator);
    defer std.testing.allocator.free(tokens);

    const expected = [_]struct { TokenType, []const u8, u32, u32 }{
        .{ .Identifier, "add", 1, 1 },
        .{ .Register, "$t0", 1, 5 },
        .{ .Comma, ",", 1, 8 },
        .{ .Register, "$t1", 1, 10 },
        .{ .Comma, ",", 1, 13 },
        .{ .Register, "$t2", 1, 15 },
        .{ .Newline, "\n", 1, 34 },
        .{ .Identifier, "li", 2, 1 },
        .{ .Register, "$t3", 2, 4 },
        .{ .Comma, ",", 2, 7 },
        .{ .Integer, "-42", 2, 9 },
        .{ .Newline, "\n", 2, 12 },
        .{ .EOF, "", 3, 1 },
    };

    try std.testing.expectEqual(expected.len, tokens.len);
    for (expected, tokens) |exp, tok| {
        try std.testing.expectEqual(exp[0], tok.type);
        try std.testing.expectEqualStrings(exp[1], tok.lexeme);
        try std.testing.expectEqual(exp[2], tok.line);
        try std.testing.expectEqual(exp[3], tok.col);
    }
}

test "tokenizer directives, strings, chars, floats, and radix literals" {
    var tokenizer = Tokenizer.init(".asciiz \"a\\n\\\\b\" 'y' '\\n' 0x80000000 -0x10 0b1010 0o17 3.14 -2.5 cvt.s.w 0($sp)");
    const tokens = try tokenizer.tokenize(std.testing.allocator);
    defer std.testing.allocator.free(tokens);

    const expected = [_]struct { TokenType, []const u8 }{
        .{ .Directive, ".asciiz" },
        .{ .String, "\"a\\n\\\\b\"" },
        .{ .Integer, "'y'" },
        .{ .Integer, "'\\n'" },
        .{ .Integer, "0x80000000" },
        .{ .Integer, "-0x10" },
        .{ .Integer, "0b1010" },
        .{ .Integer, "0o17" },
        .{ .Float, "3.14" },
        .{ .Float, "-2.5" },
        .{ .Identifier, "cvt.s.w" },
        .{ .Integer, "0" },
        .{ .LParen, "(" },
        .{ .Register, "$sp" },
        .{ .RParen, ")" },
        .{ .EOF, "" },
    };

    try std.testing.expectEqual(expected.len, tokens.len);
    for (expected, tokens) |exp, tok| {
        try std.testing.expectEqual(exp[0], tok.type);
        try std.testing.expectEqualStrings(exp[1], tok.lexeme);
    }
}

test "tokenizer reports invalid tokens" {
    const cases = [_][]const u8{
        "\"",
        "'ab'",
        "0x",
        "$",
        "@",
        ".",
    };

    for (cases) |input| {
        var tokenizer = Tokenizer.init(input);
        try std.testing.expectEqual(TokenType.Invalid, tokenizer.next().type);
    }
}
