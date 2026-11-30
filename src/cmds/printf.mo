# motoko LTS coreutil (Mo 语言原生实现)
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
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
fn ntoa(n: i64, buf: i64) -> i64 {
    let i: i64 = 0;
    if n == 0 { store8(buf, 48); store8(buf + 1, 0); return 0; }
    let v: i64 = n;
    let neg: i64 = 0;
    if v < 0 { neg = 1; v = 0 - v; }
    while v > 0 {
        let d: i64 = v - (v / 10) * 10;
        store8(buf + i, 48 + d);
        i = i + 1;
        v = v / 10;
    }
    if neg == 1 { store8(buf + i, 45); i = i + 1; }
    let j: i64 = 0;
    while j < i / 2 {
        let t: i64 = load8(buf + j);
        store8(buf + j, load8(buf + i - 1 - j));
        store8(buf + i - 1 - j, t);
        j = j + 1;
    }
    store8(buf + i, 0);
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
# 读整个文件到堆缓冲（0 fd = stdin）
fn slurp(path: i64, buf: i64, cap: i64) -> i64 {
    let fd: i64 = 0;
    if path != 0 { fd = syscall(2, path, 0, 0); if fd < 0 { return 0 - 1; } }
    let off: i64 = 0;
    while off < cap {
        let n: i64 = syscall(0, fd, buf + off, 32768, 0, 0, 0);
        if n <= 0 { break; }
        off = off + n;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    store8(buf + off, 0);
    return off;
}
# printf FORMAT [args...] —— %s %d %% 与 \\n \\t
fn main() -> i64 {
    if argc() < 2 { return 1; }
    let fmt: i64 = argv(1);
    let ai: i64 = 2;
    let m: i64 = strlen(fmt);
    let i: i64 = 0;
    while i < m {
        let c: i64 = load8(fmt + i);
        if c == 92 && i + 1 < m {
            let d: i64 = load8(fmt + i + 1);
            if d == 110 { emitc(10); i = i + 2; continue; }
            if d == 116 { emitc(9); i = i + 2; continue; }
            if d == 92 { emitc(92); i = i + 2; continue; }
            emitc(c); i = i + 1; continue;
        }
        if c == 37 && i + 1 < m {
            let d: i64 = load8(fmt + i + 1);
            if d == 115 {
                if ai < argc() { emit(argv(ai)); ai = ai + 1; }
                i = i + 2; continue;
            }
            if d == 100 {
                let nb: [24] byte;
                let v: i64 = 0;
                if ai < argc() { v = stoi(argv(ai)); ai = ai + 1; }
                ntoa(v, &nb);
                emit(&nb);
                i = i + 2; continue;
            }
            if d == 37 { emitc(37); i = i + 2; continue; }
        }
        emitc(c);
        i = i + 1;
    }
    return 0;
}
