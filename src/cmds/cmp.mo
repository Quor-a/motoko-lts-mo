# motoko LTS coreutil (Mo 语言原生实现)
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
    loop0();
    while off < cap {
        let n: i64 = syscall(0, fd, buf + off, 32768, 0, 0, 0);
        if n <= 0 { break; }
        off = off + n;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    store8(buf + off, 0);
    return off;
}
fn loop0() -> i64 { return 0; }
# cmp f1 f2 —— 逐字节比较，首个差异报 byte N
fn main() -> i64 {
    if argc() < 3 { emit("cmp: need two files\n"); return 2; }
    let b1: [262144] byte;
    let b2: [262144] byte;
    let n1: i64 = slurp(argv(1), &b1, 262100);
    let n2: i64 = slurp(argv(2), &b2, 262100);
    if n1 < 0 || n2 < 0 { EER("cmp: cannot open\n"); return 2; }
    let i: i64 = 0;
    let line: i64 = 1;
    let ldiff: i64 = 0;
    while i < n1 && i < n2 {
        if load8(&b1 + i) == 10 { line = line + 1; }
        if ldiff == 0 {
            if load8(&b1 + i) != load8(&b2 + i) {
                ldiff = 1;
                let nb: [24] byte;
                emit(argv(1)); emit(" "); emit(argv(2)); emit(" differ: char ");
                ntoa(i + 1, &nb); emit(&nb); emit(", line ");
                if load8(&b1 + i) == 10 { line = line - 1; }
                ntoa(line, &nb); emit(&nb); emit("\n");
            }
        }
        i = i + 1;
    }
    if ldiff == 1 { return 1; }
    if n1 != n2 {
        # GNU: EOF on 较短参数名 after line N（报先结束的那个）
        let nb2: [24] byte;
        if n1 < n2 { emit("cmp: EOF on "); emit(argv(1)); } else { emit("cmp: EOF on "); emit(argv(2)); }
        let nshort: i64 = n1;
        if n2 < n1 { nshort = n2; }
        emit(" after byte "); ntoa(nshort, &nb2); emit(", in line "); ntoa(line, &nb2); emit("\n");
        return 1;
    }
    return 0;
}
