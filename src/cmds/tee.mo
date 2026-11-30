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
# tee [-a] file... —— stdin 复制到各文件 + stdout
fn main() -> i64 {
    let i: i64 = 1;
    let app: i64 = 0;
    while i < argc() && load8(argv(i)) == 45 && strlen(argv(i)) > 1 {
        if streq(argv(i), "-a") == 1 { app = 1; }
        i = i + 1;
    }
    let nf: i64 = argc() - i;
    let fds: [64] i64;
    let k: i64 = 0;
    while i < argc() {
        let flags: i64 = 65;  # O_WRONLY|O_CREAT
        if app == 1 { flags = 1089; }  # | O_APPEND
        let fd: i64 = syscall(2, argv(i), flags, 432, 0, 0, 0);
        if fd < 0 { EER("tee: cannot open "); EER(argv(i)); EER("\n"); }
        else { store64(&fds + k * 8, fd); k = k + 1; }
        i = i + 1;
    }
    let buf: [65536] byte;
    while 1 == 1 {
        let n: i64 = syscall(0, 0, &buf, 65530, 0, 0, 0);
        if n <= 0 { break; }
        syscall(1, 1, &buf, n, 0, 0, 0);
        let j: i64 = 0;
        while j < k {
            syscall(1, load64(&fds + j * 8), &buf, n, 0, 0, 0);
            j = j + 1;
        }
    }
    let j: i64 = 0;
    while j < k { syscall(3, load64(&fds + j * 8), 0, 0, 0, 0, 0); j = j + 1; }
    return 0;
}
