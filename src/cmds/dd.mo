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
    while off < cap {
        let n: i64 = syscall(0, fd, buf + off, 32768, 0, 0, 0);
        if n <= 0 { break; }
        off = off + n;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    store8(buf + off, 0);
    return off;
}
# dd if=X of=Y bs=N count=M
fn opt(name: i64, a: i64) -> i64 {
    # a="bs=512" 形式，name="bs"
    let n: i64 = strlen(name);
    let i: i64 = 0;
    while load8(a + i) != 0 {
        if load8(a + i) == 61 {
            if i == n {
                let s: i64 = a + i + 1;
                let v: i64 = 0;
                let j: i64 = 0;
                while load8(s + j) >= 48 && load8(s + j) <= 57 { v = v * 10 + (load8(s + j) - 48); j = j + 1; }
                if load8(s + j) == 107 { v = v * 1024; }
                if load8(s + j) == 77 { v = v * 1048576; }
                return v;
            }
            return 0 - 1;
        }
        if load8(a + i) != load8(name + i) { return 0 - 1; }
        i = i + 1;
    }
    return 0 - 1;
}
fn main() -> i64 {
    let ifp: i64 = 0;
    let ofp: i64 = 0;
    let bs: i64 = 512;
    let count: i64 = 0 - 1;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        let r: i64 = opt("if", a);
        if r >= 0 { ifp = a + 3; i = i + 1; continue; }
        r = opt("of", a);
        if r >= 0 { ofp = a + 3; i = i + 1; continue; }
        r = opt("bs", a);
        if r > 0 { bs = r; i = i + 1; continue; }
        r = opt("count", a);
        if r >= 0 { count = r; i = i + 1; continue; }
        i = i + 1;
    }
    let fdin: i64 = 0;
    if ifp != 0 { fdin = syscall(2, ifp, 0, 0); if fdin < 0 { EER("dd: cannot open input\n"); return 1; } }
    let flags: i64 = 65 | 128;  # O_WRONLY|O_CREAT|O_TRUNC=513? 实际 65|512=577
    if ofp != 0 { syscall(87, ofp, 0, 0, 0, 0, 0); }
    let fdout: i64 = 1;
    if ofp != 0 {
        fdout = syscall(2, ofp, 577, 432, 0, 0, 0);
        if fdout < 0 { EER("dd: cannot open output\n"); return 1; }
    }
    let buf: [1048576] byte;
    let done: i64 = 0;
    let total: i64 = 0;
    while 1 == 1 {
        if count >= 0 && done >= count { break; }
        let n: i64 = syscall(0, fdin, &buf, bs, 0, 0, 0);
        if n <= 0 { break; }
        syscall(1, fdout, &buf, n, 0, 0, 0);
        total = total + n;
        done = done + 1;
    }
    if ifp != 0 { syscall(3, fdin, 0, 0, 0, 0, 0); }
    if ofp != 0 { syscall(3, fdout, 0, 0, 0, 0, 0); }
    let nb: [24] byte;
    ntoa(done, &nb); emit(&nb);
    emit(" blocks in, ");
    ntoa(total, &nb); emit(&nb);
    emit(" bytes\n");
    return 0;
}
