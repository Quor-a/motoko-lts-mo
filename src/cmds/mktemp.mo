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
# mktemp [模板] —— 模板含 XXXXXX 用随机替换；无模板用 /tmp/tmp.XXXXXX
fn main() -> i64 {
    let tpl: [4096] byte;
    if argc() > 1 { copy(argv(1), &tpl); }
    else { copy("/tmp/tmp.XXXXXX", &tpl); }
    let n: i64 = strlen(&tpl);
    if n < 6 || load8(&tpl + n - 1) != 88 { emit("mktemp: too few X\n"); return 1; }
    let xs: i64 = 0;
    while xs < n && load8(&tpl + n - 1 - xs) == 88 { xs = xs + 1; }
    let tv: [16] byte;
    syscall(96, &tv, 0, 0, 0, 0, 0);  # gettimeofday(timeval) 做种子
    let seed: i64 = load64(&tv) * 1000 + load64(&tv + 8) / 1000;
    let tries: i64 = 0;
    while tries < 1000 {
        let j: i64 = 0;
        let v: i64 = seed + tries * 7919;
        while j < xs {
            let d: i64 = v - (v / 62) * 62;
            let c: i64 = 48;
            if d < 26 { c = 65 + d; }
            else { if d < 52 { c = 71 + d; } else { c = 97 + (d - 52); } }
            store8(&tpl + n - 1 - j, c);
            v = v / 62;
            j = j + 1;
        }
        # O_CREAT|O_EXCL|O_WRONLY = 65|128 = 193
        let fd: i64 = syscall(2, &tpl, 193, 432, 0, 0, 0);
        if fd >= 0 {
            syscall(3, fd, 0, 0, 0, 0, 0);
            emit(&tpl); emitc(10);
            return 0;
        }
        tries = tries + 1;
    }
    EER("mktemp: failed\n");
    return 1;
}
fn copy(s: i64, d: i64) -> i64 {
    let i: i64 = 0;
    while load8(s + i) != 0 { store8(d + i, load8(s + i)); i = i + 1; }
    store8(d + i, 0);
    return 0;
}
