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
# env —— 打印环境变量（读 /proc/self/environ；env CMD 则 execve 替换进程）
fn main() -> i64 {
    # 有命令参数？-> 构造 argv 传 execve（本工具被替换，无需 fork）
    if argc() > 1 && load8(argv(1)) != 45 {
        let av: [64] i64;
        let k: i64 = 0;
        let i: i64 = 1;
        while i < argc() {
            store64(&av + k * 8, argv(i));
            k = k + 1;
            i = i + 1;
        }
        store64(&av + k * 8, 0);
        let er: i64 = syscall(59, argv(1), &av, 0, 0, 0, 0);
        EER("env: exec failed\\n");
        return 127;
    }
    let buf: [262144] byte;
    let n: i64 = slurp("/proc/self/environ", &buf, 262100);
    if n < 0 { EER("env: cannot read environ\\n"); return 1; }
    # NUL 分隔 → 换行输出
    let i: i64 = 0;
    while i < n {
        let c: i64 = load8(&buf + i);
        if c == 0 { emitc(10); } else { emitc(c); }
        i = i + 1;
    }
    return 0;
}
