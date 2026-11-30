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
# tr [-d SET1] [-s] SET1 [SET2] —— 字符替换/删除/压缩（支持 a-z 区间）
fn expand(setp: i64, out: i64) -> i64 {
    let n: i64 = 0;
    let i: i64 = 0;
    let m: i64 = strlen(setp);
    while i < m {
        let c: i64 = load8(setp + i);
        if c == 92 && i + 1 < m {
            let d: i64 = load8(setp + i + 1);
            if d == 110 { store8(out + n, 10); n = n + 1; i = i + 2; continue; }
            if d == 116 { store8(out + n, 9); n = n + 1; i = i + 2; continue; }
            if d == 92 { store8(out + n, 92); n = n + 1; i = i + 2; continue; }
        }
        if i + 2 < m && load8(setp + i + 1) == 45 && load8(setp + i + 2) >= c {
            let r: i64 = c;
            while r <= load8(setp + i + 2) { store8(out + n, r); n = n + 1; r = r + 1; }
            i = i + 3;
            continue;
        }
        store8(out + n, c);
        n = n + 1;
        i = i + 1;
    }
    store8(out + n, 0);
    return n;
}
fn main() -> i64 {
    let del: i64 = 0;
    let squeeze: i64 = 0;
    let s1: i64 = 0;
    let s2: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if streq(a, "-d") == 1 { del = 1; i = i + 1; s1 = argv(i); i = i + 1; continue; }
        if streq(a, "-s") == 1 { squeeze = 1; i = i + 1; continue; }
        if s1 == 0 { s1 = a; }
        else { if s2 == 0 { s2 = a; } }
        i = i + 1;
    }
    if s1 == 0 { emit("tr: missing operand\n"); return 1; }
    let e1: [512] byte;
    let e2: [512] byte;
    let n1: i64 = expand(s1, &e1);
    let n2: i64 = 0;
    if s2 != 0 { n2 = expand(s2, &e2); }
    if s2 != 0 && n2 > 0 && n2 < n1 { n1 = n2; }  # tr 语义：SET2 尾字符重复
    let buf: [262144] byte;
    let n: i64 = slurp(0, &buf, 262100);
    let outb: [262144] byte;
    let w: i64 = 0;
    let last: i64 = 0 - 1;
    let i2: i64 = 0;
    while i2 < n {
        let c: i64 = load8(&buf + i2);
        let j: i64 = 0;
        let hit: i64 = 0 - 1;
        while j < n1 {
            if load8(&e1 + j) == c { hit = j; j = n1; continue; }
            j = j + 1;
        }
        let oc: i64 = c;
        if hit >= 0 {
            if del == 1 { i2 = i2 + 1; continue; }
            if n2 > 0 { oc = load8(&e2 + hit); }
            else { oc = c; }
        }
        if squeeze == 1 && w > 0 && oc == last && hit >= 0 { i2 = i2 + 1; continue; }
        store8(&outb + w, oc);
        last = oc;
        w = w + 1;
        i2 = i2 + 1;
    }
    store8(&outb + w, 0);
    syscall(1, 1, &outb, w, 0, 0, 0);
    return 0;
}
