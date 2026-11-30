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
# wc [-l|-w|-c] [file...]
fn main() -> i64 {
    let wantl: i64 = 0; let wantw: i64 = 0; let wantc: i64 = 0;
    let first: i64 = 1;
    while first < argc() {
        let a: i64 = argv(first);
        if load8(a) == 45 {
            let j: i64 = 1;
            while j < strlen(a) {
                let c: i64 = load8(a + j);
                if c == 108 { wantl = 1; }
                if c == 119 { wantw = 1; }
                if c == 99 { wantc = 1; }
                j = j + 1;
            }
        } else { break; }
        first = first + 1;
    }
    if wantl == 0 && wantw == 0 && wantc == 0 { wantl = 1; wantw = 1; wantc = 1; }
    let buf: [1048576] byte;
    let tl: i64 = 0; let tw: i64 = 0; let tc: i64 = 0;
    let fi: i64 = first;
    if fi >= argc() {
        let n: i64 = slurp(0, &buf, 1048570);
        count(&buf, n, wantl, wantw, wantc, &tl, &tw, &tc);
    }
    while fi < argc() {
        let n: i64 = slurp(argv(fi), &buf, 1048570);
        if n < 0 { emit("wc: cannot open "); emit(argv(fi)); emit("\n"); fi = fi + 1; continue; }
        let l: i64 = 0; let w: i64 = 0; let c: i64 = 0;
        count(&buf, n, wantl, wantw, wantc, &l, &w, &c);
        let nb: [48] byte;
        ntoa(l, &nb); emit(&nb); emit(" ");
        ntoa(w, &nb); emit(&nb); emit(" ");
        ntoa(c, &nb); emit(&nb); emit(" ");
        emit(argv(fi)); emit("\n");
        tl = tl + l; tw = tw + w; tc = tc + c;
        fi = fi + 1;
    }
    if first < argc() && argc() - first > 1 {
        let nb: [48] byte;
        ntoa(tl, &nb); emit(&nb); emit(" ");
        ntoa(tw, &nb); emit(&nb); emit(" ");
        ntoa(tc, &nb); emit(&nb); emit(" total\n");
    }
    return 0;
}
fn count(b: i64, n: i64, wantl: i64, wantw: i64, wantc: i64, pl: i64, pw: i64, pc: i64) -> i64 {
    let l: i64 = 0; let w: i64 = 0; let inw: i64 = 0;
    let i: i64 = 0;
    while i < n {
        let c: i64 = load8(b + i);
        if c == 10 { l = l + 1; }
        let ws: i64 = 0;
        if c == 32 { ws = 1; }
        if c == 9 { ws = 1; }
        if c == 10 { ws = 1; }
        if c == 13 { ws = 1; }
        if ws == 1 {
            inw = 0;
        } else {
            if inw == 0 { w = w + 1; inw = 1; }
        }
        i = i + 1;
    }
    if wantl == 1 { store64(pl, load64(pl) + l); }
    if wantw == 1 { store64(pw, load64(pw) + w); }
    store64(pc, load64(pc) + n);
    return 0;
}
