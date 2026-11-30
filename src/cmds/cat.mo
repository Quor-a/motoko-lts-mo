# motoko LTS coreutil (Mo 语言原生实现)
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s)); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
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
        if c < 48 { if c != 0 { if neg == 1 { return 0 - n; } return n; } if neg == 1 { return 0 - n; } return n; }
        if c > 57 { if neg == 1 { return 0 - n; } return n; }
        n = n * 10 + (c - 48);
        i = i + 1;
    }
    if neg == 1 { return 0 - n; } return n;
}
# cat [-n] [文件...] —— 无参读 stdin；-n 行号
fn emitc(c: i64) -> i64 { let b: [2] byte; store8(&b, c); syscall(1, 1, &b, 1, 0, 0, 0); return 0; }
fn emitn(v: i64) -> i64 {
    let d: [24] byte;
    let i: i64 = 24;
    if v == 0 { i = i - 1; store8(&d + i, 48); }
    while v > 0 { i = i - 1; store8(&d + i, 48 + v - (v / 10) * 10); v = v / 10; }
    syscall(1, 1, &d + i, 24 - i, 0, 0, 0);
    return 0;
}
fn catfd(fd: i64, numbered: i64) -> i64 {
    let buf: [8192] byte;
    let carry: [8192] byte;   # 行跨块时的行缓冲
    let cn: i64 = 0;
    let lineno: i64 = 0;
    while 1 == 1 {
        let n: i64 = syscall(0, fd, buf, 8192);
        if n <= 0 { break; }
        if numbered == 0 {
            syscall(1, 1, buf, n, 0, 0, 0);
        } else {
            let i: i64 = 0;
            while i < n {
                if cn == 0 { lineno = lineno + 1; emitn(lineno); emitc(9); }
                if load8(buf + i) == 10 {
                    syscall(1, 1, carry, cn, 0, 0, 0);
                    syscall(1, 1, buf + i, 1, 0, 0, 0);
                    cn = 0;
                } else {
                    store8(&carry + cn, load8(buf + i));
                    cn = cn + 1;
                }
                i = i + 1;
            }
        }
    }
    if numbered == 1 {
        if cn > 0 { syscall(1, 1, carry, cn, 0, 0, 0); }
    }
    return 0;
}
fn main() -> i64 {
    let numbered: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if load8(a) == 45 {
            if load8(a + 1) == 110 { numbered = 1; i = i + 1; continue; }
            EER("cat: invalid option\n"); return 2;
        }
        break;
    }
    while i < argc() {
        let fd: i64 = syscall(2, argv(i), 0, 0);
        if fd < 0 { EER("cat: cannot open "); EER(argv(i)); EEC(10); i = i + 1; continue; }
        catfd(fd, numbered);
        syscall(3, fd, 0, 0, 0, 0, 0);
        i = i + 1;
    }
    if i == 1 { catfd(0, numbered); }
    return 0;
}
