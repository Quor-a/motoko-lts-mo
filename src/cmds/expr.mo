# motoko LTS coreutil: expr — 整数与字符串表达式求值
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn emitc(c: i64) -> i64 { let b: [2] byte; store8(&b, c); store8(&b + 1, 0); syscall(1, 1, &b, 1, 0, 0, 0); return 0; }
fn streq(a: i64, b: i64) -> i64 {
    let i: i64 = 0;
    while i < 100000 {
        let ca: i64 = load8(a + i);
        let cb: i64 = load8(b + i);
        if ca != cb { return 0; }
        if ca == 0 { return 1; }
        i = i + 1;
    }
    return 0;
}
fn stoi(s: i64) -> i64 {
    let n: i64 = 0;
    let i: i64 = 0;
    let neg: i64 = 0;
    if load8(s) == 45 { neg = 1; i = 1; }
    while i < 64 {
        let c: i64 = load8(s + i);
        if c < 48 || c > 57 { if neg == 1 { return 0 - n; } return n; }
        n = n * 10 + (c - 48);
        i = i + 1;
    }
    if neg == 1 { return 0 - n; }
    return n;
}
fn isnum(s: i64) -> i64 {
    let i: i64 = 0;
    if load8(s) == 45 { i = 1; }
    if load8(s + i) == 0 { return 0; }
    while i < 32 {
        let c: i64 = load8(s + i);
        if c == 0 { return 1; }
        if c < 48 || c > 57 { return 0; }
        i = i + 1;
    }
    return 0;
}
fn emitnum(n: i64) -> i64 {
    let b: [24] byte;
    let i: i64 = 0;
    let neg: i64 = 0;
    let v: i64 = n;
    if v == 0 { emitc(48); return 0; }
    if v < 0 { neg = 1; v = 0 - v; }
    while v > 0 {
        let d: i64 = v - (v / 10) * 10;
        store8(&b + i, 48 + d);
        i = i + 1;
        v = v / 10;
    }
    if neg == 1 { emitc(45); }
    let j: i64 = 0;
    while j < i {
        emitc(load8(&b + i - 1 - j));
        j = j + 1;
    }
    return 0;
}
fn main() -> i64 {
    let n: i64 = argc() - 1;
    # 两参形式：expr length STR
    if n == 2 {
        if streq(argv(1), "length") == 1 { emitnum(strlen(argv(2))); emitc(10); return 0; }
    }
    if n < 3 { emit("expr: too few arguments\n"); return 2; }
    let a: i64 = argv(1);
    let op: i64 = argv(2);
    let b: i64 = argv(3);
    if n != 3 { EER("expr: syntax error\n"); return 2; }
    # 字符串运算
    if streq(op, ":") == 1 { emit("expr: regex not supported\n"); return 2; }
    if streq(op, "length") == 1 { emitnum(strlen(b)); emitc(10); return 0; }
    # 算术（双目必须都是整数）
    if streq(op, "+") == 1 || streq(op, "-") == 1 || streq(op, "*") == 1 || streq(op, "/") == 1 || streq(op, "%") == 1 {
        if isnum(a) == 0 || isnum(b) == 0 { emit("expr: non-integer argument\n"); return 2; }
        let x: i64 = stoi(a);
        let y: i64 = stoi(b);
        if streq(op, "+") == 1 { emitnum(x + y); emitc(10); return 0; }
        if streq(op, "-") == 1 { emitnum(x - y); emitc(10); return 0; }
        if streq(op, "*") == 1 { emitnum(x * y); emitc(10); return 0; }
        if streq(op, "/") == 1 {
            if y == 0 { emit("expr: division by zero\n"); return 2; }
            emitnum(x / y); emitc(10); return 0;
        }
        if streq(op, "%") == 1 {
            if y == 0 { emit("expr: division by zero\n"); return 2; }
            emitnum(x - (x / y) * y); emitc(10); return 0;
        }
    }
    # 比较（数值优先，否则字符串比较）
    if streq(op, "=") == 1 || streq(op, "==") == 1 || streq(op, "!=") == 1 || streq(op, ">") == 1 || streq(op, ">=") == 1 || streq(op, "<") == 1 || streq(op, "<=") == 1 {
        let lt: i64 = 0;
        let gt: i64 = 0;
        if isnum(a) == 1 && isnum(b) == 1 {
            let x: i64 = stoi(a);
            let y: i64 = stoi(b);
            if x < y { lt = 1; }
            if x > y { gt = 1; }
        } else {
            let i: i64 = 0;
            while i < 100000 {
                let ca: i64 = load8(a + i);
                let cb: i64 = load8(b + i);
                if ca < cb { lt = 1; break; }
                if ca > cb { gt = 1; break; }
                if ca == 0 { break; }
                i = i + 1;
            }
        }
        if streq(op, "=") == 1 || streq(op, "==") == 1 { if lt == 0 && gt == 0 { emitc(49); } else { emitc(48); } emitc(10); return 0; }
        if streq(op, "!=") == 1 { if lt != 0 || gt != 0 { emitc(49); } else { emitc(48); } emitc(10); return 0; }
        if streq(op, "<") == 1 { if lt == 1 { emitc(49); } else { emitc(48); } emitc(10); return 0; }
        if streq(op, "<=") == 1 { if gt == 0 { emitc(49); } else { emitc(48); } emitc(10); return 0; }
        if streq(op, ">") == 1 { if gt == 1 { emitc(49); } else { emitc(48); } emitc(10); return 0; }
        if streq(op, ">=") == 1 { if lt == 0 { emitc(49); } else { emitc(48); } emitc(10); return 0; }
    }
    EER("expr: syntax error\n");
    return 2;
}
