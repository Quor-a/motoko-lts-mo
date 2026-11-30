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
    while v > 0 {
        let d: i64 = v - (v / 10) * 10;
        store8(buf + i, 48 + d);
        i = i + 1;
        v = v / 10;
    }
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
# od [-x] [file] —— 十六进制转储（-x = 2 字节组；默认 1 字节组，每行 16 字节）
fn hex1(c: i64, ob: i64, w: i64) -> i64 {
    let hi: i64 = c / 16;
    let lo: i64 = c - hi * 16;
    let hc: i64 = 48;
    if hi < 10 { hc = 48 + hi; } else { hc = 87 + hi; }
    store8(ob + w, hc);
    let lc: i64 = 48;
    if lo < 10 { lc = 48 + lo; } else { lc = 87 + lo; }
    store8(ob + w + 1, lc);
    return w + 2;
}
fn main() -> i64 {
    let two: i64 = 0;
    let path: i64 = 0;
    let i: i64 = 1;
    while i < argc() {
        let a: i64 = argv(i);
        if streq(a, "-x") == 1 { two = 1; }
        else { path = a; }
        i = i + 1;
    }
    let buf: [1048576] byte;
    let fd: i64 = 0;
    if path != 0 { fd = syscall(2, path, 0, 0); if fd < 0 { emit("od: cannot open\\n"); return 1; } }
    let n: i64 = 0;
    while n < 1048500 {
        let k: i64 = syscall(0, fd, &buf + n, 32768, 0, 0, 0);
        if k <= 0 { break; }
        n = n + k;
    }
    if path != 0 { syscall(3, fd, 0, 0, 0, 0, 0); }
    let ob: [2097152] byte;
    let w: i64 = 0;
    let off: i64 = 0;
    while off < n {
        # 偏移前缀（7 位十六进制）
        let hv: i64 = off;
        let digits: [8] byte;
        let di: i64 = 0;
        while di < 7 {
            let d: i64 = hv - (hv / 16) * 16;
            store8(&digits + di, d);
            di = di + 1;
            hv = hv / 16;
        }
        store8(&ob + w, 48); w = w + 1;
        store8(&ob + w, 48); w = w + 1;
        store8(&ob + w, 48); w = w + 1;
        store8(&ob + w, 48); w = w + 1;
        let dj: i64 = 6;
        while dj >= 0 {
            let v: i64 = load8(&digits + dj);
            let c: i64 = 48;
            if v < 10 { c = 48 + v; } else { c = 87 + v; }
            store8(&ob + w, c);
            w = w + 1;
            dj = dj - 1;
        }
        store8(&ob + w, 32); w = w + 1;
        # 数据
        if two == 1 {
            # -x：每 2 字节一组，4 位十六进制
            let j: i64 = 0;
            while j < 16 && off + j < n {
                w = hex1(load8(&buf + off + j), &ob, w);
                if off + j + 1 < n { w = hex1(load8(&buf + off + j + 1), &ob, w); } else { store8(&ob + w, 48); store8(&ob + w + 1, 48); w = w + 2; }
                store8(&ob + w, 32); w = w + 1;
                j = j + 2;
            }
        } else {
            let j: i64 = 0;
            while j < 16 && off + j < n {
                w = hex1(load8(&buf + off + j), &ob, w);
                store8(&ob + w, 32); w = w + 1;
                j = j + 1;
            }
        }
        store8(&ob + w, 10); w = w + 1;
        off = off + 16;
    }
    syscall(1, 1, &ob, w, 0, 0, 0);
    return 0;
}
