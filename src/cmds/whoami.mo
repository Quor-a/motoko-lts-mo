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
# whoami —— getuid -> /etc/passwd 用户名（无 passwd 则输出 uid）
fn main() -> i64 {
    let uid: i64 = syscall(102, 0, 0, 0, 0, 0, 0);
    let buf: [65536] byte;
    let fd: i64 = syscall(2, "/etc/passwd", 0, 0);
    if fd >= 0 {
        let n: i64 = syscall(0, fd, &buf, 65530, 0, 0, 0);
        syscall(3, fd, 0, 0, 0, 0, 0);
        let i: i64 = 0;
        let ls: i64 = 0;
        while i < n {
            if load8(&buf + i) == 10 {
                # 行范围 [ls, i)：x:uid:...
                let c1: i64 = ls;
                while c1 < i && load8(&buf + c1) != 58 { c1 = c1 + 1; }
                let c2: i64 = c1 + 1;
                let u: i64 = 0;
                while c2 < i && load8(&buf + c2) != 58 {
                    u = u * 10 + (load8(&buf + c2) - 48);
                    c2 = c2 + 1;
                }
                if u == uid {
                    syscall(1, 1, &buf + ls, c1 - ls, 0, 0, 0);
                    emitc(10);
                    return 0;
                }
                ls = i + 1;
            }
            i = i + 1;
        }
    }
    let nb: [24] byte;
    ntoa(uid, &nb);
    emit(&nb); emitc(10);
    return 0;
}
