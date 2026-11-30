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
# base64 [-d] [file] —— 标准 base64 编码/解码
fn main() -> i64 {
    let dec: i64 = 0;
    let first: i64 = 1;
    if argc() > 1 {
        if streq(argv(1), "-d") == 1 { dec = 1; first = 2; }
    }
    let buf: [262144] byte;
    let path: i64 = 0;
    if first < argc() { path = argv(first); }
    let n: i64 = slurp(path, &buf, 262100);
    if n < 0 { EER("base64: cannot open\n"); return 1; }
    const_tab();
    if dec == 0 {
        # 编码：3 字节 -> 4 字符
        let ob: [400000] byte;
        let w: i64 = 0;
        let i: i64 = 0;
        while i + 2 < n {
            let b0: i64 = load8(&buf + i);
            let b1: i64 = load8(&buf + i + 1);
            let b2: i64 = load8(&buf + i + 2);
            store8(&ob + w, tab(b0 / 4)); w = w + 1;
            store8(&ob + w, tab((b0 - (b0 / 4) * 4) * 16 + b1 / 16)); w = w + 1;
            store8(&ob + w, tab((b1 - (b1 / 16) * 16) * 4 + b2 / 64)); w = w + 1;
            store8(&ob + w, tab(b2 - (b2 / 64) * 64)); w = w + 1;
            i = i + 3;
            if w % 76 == 0 { store8(&ob + w, 10); w = w + 1; }
        }
        let rem: i64 = n - i;
        if rem == 1 {
            let b0: i64 = load8(&buf + i);
            store8(&ob + w, tab(b0 / 4)); w = w + 1;
            store8(&ob + w, tab((b0 - (b0 / 16) * 16) * 16)); w = w + 1;
            store8(&ob + w, 61); w = w + 1;
            store8(&ob + w, 61); w = w + 1;
        }
        if rem == 2 {
            let b0: i64 = load8(&buf + i);
            let b1: i64 = load8(&buf + i + 1);
            store8(&ob + w, tab(b0 / 4)); w = w + 1;
            store8(&ob + w, tab((b0 - (b0 / 4) * 4) * 16 + b1 / 16)); w = w + 1;
            store8(&ob + w, tab((b1 - (b1 / 16) * 16) * 4)); w = w + 1;
            store8(&ob + w, 61); w = w + 1;
        }
        store8(&ob + w, 10); w = w + 1;
        syscall(1, 1, &ob, w, 0, 0, 0);
        return 0;
    }
    # 解码
    let ob: [400000] byte;
    let w: i64 = 0;
    let acc: i64 = 0;
    let bits: i64 = 0;
    let i: i64 = 0;
    while i < n {
        let c: i64 = load8(&buf + i);
        let v: i64 = 0 - 1;
        if c >= 65 && c <= 90 { v = c - 65; }
        if c >= 97 && c <= 122 { v = c - 97 + 26; }
        if c >= 48 && c <= 57 { v = c - 48 + 52; }
        if c == 43 { v = 62; }
        if c == 47 { v = 63; }
        if v >= 0 {
            acc = acc * 64 + v;
            bits = bits + 6;
            if bits >= 8 {
                bits = bits - 8;
                let byte: i64 = acc / pow2(bits);
                acc = acc - byte * pow2(bits);
                if byte < 256 { store8(&ob + w, byte); w = w + 1; }
            }
        }
        i = i + 1;
    }
    syscall(1, 1, &ob, w, 0, 0, 0);
    return 0;
}
var TB: [64] byte;
fn const_tab() -> i64 {
    let i: i64 = 0;
    while i < 26 { store8(&TB + i, 65 + i); i = i + 1; }
    while i < 52 { store8(&TB + i, 71 + i); i = i + 1; }
    while i < 62 { store8(&TB + i, i - 4); i = i + 1; }
    store8(&TB + 62, 43);
    store8(&TB + 63, 47);
    return 0;
}
fn tab(v: i64) -> i64 { return load8(&TB + v); }
fn pow2(b: i64) -> i64 {
    let r: i64 = 1;
    let i: i64 = 0;
    while i < b { r = r * 2; i = i + 1; }
    return r;
}
