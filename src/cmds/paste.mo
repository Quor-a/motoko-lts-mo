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
# 读整个文件到堆缓冲（path 0 = stdin）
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
# paste [-d CHAR] file1 file2 —— 逐行并排（本版固定两文件，tab 默认分隔）
fn main() -> i64 {
    let delim: i64 = 9;
    let f1: i64 = 0;
    let f2: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if streq(a, "-d") == 1 { i = i + 1; delim = load8(argv(i)); }
        else { if f1 == 0 { f1 = a; } else { if f2 == 0 { f2 = a; } } }
        i = i + 1;
    }
    if f1 == 0 || f2 == 0 { emit("paste: need two files (use - for stdin)\\n"); return 1; }
    let b1: [524288] byte;
    let b2: [524288] byte;
    let p1: i64 = f1;
    let p2: i64 = f2;
    if streq(f1, "-") == 1 { p1 = 0; }
    if streq(f2, "-") == 1 { p2 = 0; }
    let n1: i64 = slurp(p1, &b1, 524280);
    let n2: i64 = slurp(p2, &b2, 524280);
    if n1 < 0 || n2 < 0 { EER("paste: cannot open\\n"); return 1; }
    let ob: [1048576] byte;
    let w: i64 = 0;
    let q1: i64 = 0;
    let q2: i64 = 0;
    while q1 < n1 || q2 < n2 {
        # 行 1
        while q1 < n1 && load8(&b1 + q1) != 10 { store8(&ob + w, load8(&b1 + q1)); w = w + 1; q1 = q1 + 1; }
        if q1 < n1 { q1 = q1 + 1; }
        store8(&ob + w, delim); w = w + 1;
        # 行 2
        while q2 < n2 && load8(&b2 + q2) != 10 { store8(&ob + w, load8(&b2 + q2)); w = w + 1; q2 = q2 + 1; }
        if q2 < n2 { q2 = q2 + 1; }
        store8(&ob + w, 10); w = w + 1;
    }
    syscall(1, 1, &ob, w, 0, 0, 0);
    return 0;
}
