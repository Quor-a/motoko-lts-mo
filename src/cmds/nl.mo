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
# nl [file] —— 行号输出（编号右对齐宽度 6，tab 分隔）
fn main() -> i64 {
    let buf: [1048576] byte;
    let path: i64 = 0;
    if argc() > 1 { path = argv(1); }
    let n: i64 = slurp(path, &buf, 1048570);
    if n < 0 { EER("nl: cannot open\\n"); return 1; }
    let ob: [1048576] byte;
    let w: i64 = 0;
    let i: i64 = 0;
    let ls: i64 = 0;
    let no: i64 = 1;
    while i <= n {
        if i == n || load8(&buf + i) == 10 {
            if i > ls {
                let nb: [24] byte;
                ntoa(no, &nb);
                # 右对齐 6 位
                let d: i64 = 6 - strlen(&nb);
                let k: i64 = 0;
                while k < d { store8(&ob + w, 32); w = w + 1; k = k + 1; }
                let q: i64 = 0;
                while q < strlen(&nb) { store8(&ob + w, load8(&nb + q)); w = w + 1; q = q + 1; }
                store8(&ob + w, 9); w = w + 1;
                no = no + 1;
                let q2: i64 = ls;
                while q2 < i { store8(&ob + w, load8(&buf + q2)); w = w + 1; q2 = q2 + 1; }
            }
            if i < n || i > ls { store8(&ob + w, 10); w = w + 1; }
            ls = i + 1;
            if i == n { break; }
        }
        i = i + 1;
    }
    syscall(1, 1, &ob, w, 0, 0, 0);
    return 0;
}
