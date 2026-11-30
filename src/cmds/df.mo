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
# df —— statfs 每个挂载点（读 /proc/mounts 取挂载点）
# statfs 结构（x86-64/asm-generic 兼容前 88 字节）：
#   0 fstype(8) 8 bsize(8) 16 blocks(8) 24 bfree(8) 32 bavail(8) ...
fn emitcap(mp: i64) -> i64 {
    let sb: [128] byte;
    let r: i64 = syscall(137, mp, &sb, 0, 0, 0, 0);
    if r != 0 { return 0; }
    let bsize: i64 = load64(&sb + 8);
    let blocks: i64 = load64(&sb + 16);
    let bavail: i64 = load64(&sb + 32);
    # statfs 的 blocks/bavail 单位是 bsize 字节 → 先乘再换 MiB
    let used: i64 = (blocks - load64(&sb + 24)) * bsize / 1048576;
    let free: i64 = bavail * bsize / 1048576;
    let nb: [24] byte;
    let w: i64 = 0;
    ntoa(used, &nb); emit(&nb); emit("M");
    w = w + 1;
    emit(" used, ");
    ntoa(free, &nb); emit(&nb); emit("M free  ");
    emit(mp);
    emitc(10);
    return 0;
}
fn mp_div(a: i64, b: i64) -> i64 { return a / b; }
fn main() -> i64 {
    emit("Filesystem capacity summary:\n");
    let buf: [262144] byte;
    let n: i64 = slurp("/proc/mounts", &buf, 262100);
    if n < 0 { EER("df: cannot read /proc/mounts\n"); return 1; }
    # 每行第 2 列是挂载点
    let i: i64 = 0;
    let ls: i64 = 0;
    let seen: [64] i64;
    let ns: i64 = 0;
    while i <= n {
        if i == n || load8(&buf + i) == 10 {
            # 行内找第 2 个空格后的 token
            let sp1: i64 = ls;
            while sp1 < i && load8(&buf + sp1) != 32 { sp1 = sp1 + 1; }
            let st: i64 = sp1 + 1;
            let en: i64 = st;
            while en < i && load8(&buf + en) != 32 { en = en + 1; }
            if en > st && ns < 64 {
                # 去重（bind mount 同点多次出现）
                # dedup 按字符串比较（指针比较对每行独立 token 无效）
                let dup: i64 = 0;
                let k: i64 = 0;
                while k < ns {
                    if streq(&buf + load64(&seen + k * 8), &buf + st) == 1 { dup = 1; k = ns; continue; }
                    k = k + 1;
                }
                if dup == 0 {
                    store8(&buf + en, 0);
                    store64(&seen + ns * 8, st);
                    ns = ns + 1;
                    emitcap(&buf + st);
                }
            }
            ls = i + 1;
            if i == n { break; }
        }
        i = i + 1;
    }
    return 0;
}
