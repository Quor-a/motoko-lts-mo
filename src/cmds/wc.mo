# motoko LTS coreutil: wc —— 行/词/字节计数（-l -w -c；stdin 与多文件；GNU 顺序）
# GNU 输出顺序固定为 行 词 字节 [文件...]，仅打印请求的列；多文件带 total 行。
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn emitc(c: i64) -> i64 { let b: [2] byte; store8(&b, c); syscall(1, 1, &b, 1, 0, 0, 0); return 0; }
fn ntoa(v: i64, out: i64) -> i64 {
    let d: [24] byte;
    let i: i64 = 24;
    let n: i64 = v;
    if n == 0 { i = i - 1; store8(&d + i, 48); }
    while n > 0 { i = i - 1; store8(&d + i, 48 + n - (n / 10) * 10); n = n / 10; }
    let k: i64 = 0;
    while i < 24 { store8(out + k, load8(&d + i)); k = k + 1; i = i + 1; }
    store8(out + k, 0);
    return 0;
}
# 读入 fd 全部内容到堆 cur（cap 字节），返回字节数
fn slurp_fd(fd: i64, cur: i64, cap: i64) -> i64 {
    let got: i64 = 0;
    while 1 == 1 {
        let k: i64 = syscall(0, fd, cur + got, 65536, 0, 0, 0);
        if k <= 0 { break; }
        got = got + k;
        if got > cap - 131072 { break; }
    }
    return got;
}
# 统计：out[0]=行 out[8]=词 out[16]=字节
fn count(buf: i64, n: i64, out: i64) -> i64 {
    let i: i64 = 0;
    let lines: i64 = 0;
    let words: i64 = 0;
    let inword: i64 = 0;
    while i < n {
        let ch: i64 = load8(buf + i);
        if ch == 10 { lines = lines + 1; }
        if ch == 32 || ch == 9 || ch == 10 {
            inword = 0;
        } else {
            if inword == 0 { words = words + 1; inword = 1; }
        }
        i = i + 1;
    }
    store64(out, lines);
    store64(out + 8, words);
    store64(out + 16, n);
    return 0;
}
fn print_res(res: i64, wantl: i64, wantw: i64, wantc: i64, name: i64, nofile: i64) -> i64 {
    let nb: [48] byte;
    let need: i64 = 0;
    if wantl == 1 { ntoa(load64(res), &nb); emit(&nb); emitc(32); need = 1; }
    if wantw == 1 { ntoa(load64(res + 8), &nb); emit(&nb); emitc(32); need = 1; }
    if wantc == 1 { ntoa(load64(res + 16), &nb); emit(&nb); emitc(32); need = 1; }
    if nofile == 0 {
        emit(name);
    }
    emitc(10);
    return 0;
}
fn main() -> i64 {
    let wantl: i64 = 0;
    let wantw: i64 = 0;
    let wantc: i64 = 0;
    let first: i64 = 1;
    while first < argc() {
        let a: i64 = argv(first);
        if load8(a) == 45 {
            let j: i64 = 1;
            let bad: i64 = 0;
            while j < strlen(a) {
                let c: i64 = load8(a + j);
                if c == 108 { wantl = 1; }
                if c == 119 { wantw = 1; }
                if c == 99 { wantc = 1; }
                if c != 108 { if c != 119 { if c != 99 { bad = 1; } } }
                if bad == 1 { EER("wc: invalid option\n"); return 2; }
                j = j + 1;
            }
        } else { break; }
        first = first + 1;
    }
    if wantl == 0 { if wantw == 0 { if wantc == 0 { wantl = 1; wantw = 1; wantc = 1; } } }
    let fi: i64 = first;
    let nofile: i64 = 0;
    if fi >= argc() { nofile = 1; }
    let multi: i64 = 0;
    if argc() - first > 1 { multi = 1; }
    let res: [3] i64;
    let resb: i64 = &res;
    let tl: i64 = 0;
    let tw: i64 = 0;
    let tc: i64 = 0;
    if nofile == 1 {
        let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
        syscall(12, cur + 4194304, 0, 0, 0, 0, 0);
        let n: i64 = slurp_fd(0, cur, 4194304);
        count(cur, n, resb);
        print_res(resb, wantl, wantw, wantc, 0, 1);
        return 0;
    }
    while fi < argc() {
        let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
        syscall(12, cur + 4194304, 0, 0, 0, 0, 0);
        let fd: i64 = syscall(2, argv(fi), 0, 0, 0, 0, 0);
        if fd < 0 { EER("wc: cannot open "); EER(argv(fi)); EEC(10); fi = fi + 1; continue; }
        let n: i64 = slurp_fd(fd, cur, 4194304);
        syscall(3, fd, 0, 0, 0, 0, 0);
        count(cur, n, resb);
        print_res(resb, wantl, wantw, wantc, argv(fi), 0);
        tl = tl + load64(resb);
        tw = tw + load64(resb + 8);
        tc = tc + load64(resb + 16);
        fi = fi + 1;
    }
    if multi == 1 {
        store64(resb, tl);
        store64(resb + 8, tw);
        store64(resb + 16, tc);
        print_res(resb, wantl, wantw, wantc, "total", 0);
    }
    return 0;
}
