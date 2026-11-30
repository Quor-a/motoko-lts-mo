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
# xargs CMD —— 读 stdin 空白分词，把全部 token 追加到 CMD 后 execve（进程被替换）
# 如实限制：无 fork，单次 execve 替换本进程；不支持 -I/-n/-0
fn main() -> i64 {
    if argc() < 2 { emit("xargs: missing command\\n"); return 1; }
    let buf: [1048576] byte;
    let n: i64 = 0;
    while n < 1048500 {
        let k: i64 = syscall(0, 0, &buf + n, 32768, 0, 0, 0);
        if k <= 0 { break; }
        n = n + 1;
        n = n - 1;
        n = n + k;
    }
    # 构造 argv：CMD + tokens
    let av: [8192] i64;
    let k: i64 = 0;
    let base: i64 = 1;
    while base < argc() {
        store64(&av + k * 8, argv(base));
        k = k + 1;
        base = base + 1;
    }
    let i: i64 = 0;
    while i < n {
        while i < n && (load8(&buf + i) == 32 || load8(&buf + i) == 9 || load8(&buf + i) == 10) { i = i + 1; }
        if i >= n { break; }
        if k >= 8190 { EER("xargs: too many args\\n"); return 1; }
        store64(&av + k * 8, &buf + i);
        k = k + 1;
        while i < n && load8(&buf + i) != 32 && load8(&buf + i) != 9 && load8(&buf + i) != 10 {
            i = i + 1;
        }
        store8(&buf + i, 0);
        i = i + 1;
    }
    store64(&av + k * 8, 0);
    # execvp 语义：不含 '/' 时依次尝试 /usr/bin、/bin
    if load8(load64(&av)) != 47 {
        let pbuf: [4096] byte;
        let pre: i64 = "/usr/bin/";
        let q: i64 = 0;
        while load8(pre + q) != 0 { store8(&pbuf + q, load8(pre + q)); q = q + 1; }
        let c: i64 = 0;
        while load8(load64(&av) + c) != 0 { store8(&pbuf + q + c, load8(load64(&av) + c)); c = c + 1; }
        store8(&pbuf + q + c, 0);
        store64(&av, &pbuf);
        let er2: i64 = syscall(59, &pbuf, &av, 0, 0, 0, 0);
        let pre2: i64 = "/bin/";
        let q2: i64 = 0;
        while load8(pre2 + q2) != 0 { store8(&pbuf + q2, load8(pre2 + q2)); q2 = q2 + 1; }
        let q3: i64 = 0;
        while q3 <= c { store8(&pbuf + q2 + q3, load8(load64(&av) + q3)); q3 = q3 + 1; }
        store64(&av, &pbuf);
        let er3: i64 = syscall(59, &pbuf, &av, 0, 0, 0, 0);
    }
    EER("xargs: exec failed\\n");
    return 127;
}
