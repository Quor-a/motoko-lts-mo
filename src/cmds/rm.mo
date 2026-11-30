# motoko LTS coreutil (Mo 语言原生实现)
# rm [-r] [-f] file... —— 文件删除与目录递归删除
# 递归策略：每层先收集全部条目（dir.mo 全局句柄，不能边遍历边递归），再逐条删。
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn scopy(d: ptr, s: ptr, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n { store8(d + i, load8(s + i)); i = i + 1; }
    return 0;
}

var HP: i64 = 0;
var ENN: i64 = 0;
var P1: [1024] byte = 0;
var RC: i64 = 0;
fn heap_rm_init() -> i64 {
    let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
    syscall(12, cur + 33554432, 0, 0, 0, 0, 0);
    HP = cur + 65536;
    return 0;
}
fn hp_alloc(n: i64) -> i64 {
    let p: i64 = HP;
    HP = HP + n;
    return p;
}

fn list_dir(path: ptr, ents: i64, ett: i64) -> i64 {
    ENN = 0;
    let fd: i64 = syscall(2, path, 65536, 0, 0, 0, 0);   # O_RDONLY|O_DIRECTORY(65536)
    if fd < 0 { return 0 - 1; }
    let name: [256] byte = 0;
    let ty: i64 = 0;
    # 手写 getdents64 循环（避免依赖 dir.mo 的全局游标被递归破坏）
    let dbuf: [65536] byte = 0;
    let dlen: i64 = 0;
    let dpos: i64 = 0;
    while 1 == 1 {
        if dpos >= dlen {
            dlen = syscall(217, fd, dbuf, 65536, 0, 0, 0);
            dpos = 0;
            if dlen <= 0 { break; }
        }
        let base: i64 = dbuf + dpos;
        let reclen: i64 = load8(base + 16) + load8(base + 17) * 256;
        if reclen == 0 { break; }
        store8(ett + ENN, load8(base + 18));
        let i: i64 = 0;
        while load8(base + 19 + i) != 0 {
            store8(&name + i, load8(base + 19 + i));
            i = i + 1;
        }
        store8(&name + i, 0);
        dpos = dpos + reclen;
        if load8(&name) == 46 {
            if load8(&name + 1) == 0 { continue; }
            if load8(&name + 1) == 46 {
                if load8(&name + 2) == 0 { continue; }
            }
        }
        scopy(ents + ENN, &name, strlen(&name) + 1);
        ENN = ENN + strlen(&name) + 1;
        if ENN >= 262000 { break; }
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    return ENN;
}

fn pathjoin(out: ptr, a: ptr, b: ptr) -> i64 {
    let n: i64 = strlen(a);
    scopy(out, a, n);
    store8(out + n, 47);
    scopy(out + n + 1, b, strlen(b));
    store8(out + n + strlen(b) + 1, 0);
    return 0;
}

var RSTK: [24] i64 = 0;
var RTSTK: [24] i64 = 0;
var RNSTK: [24] i64 = 0;
var RKSTK: [24] i64 = 0;
var RDSTK: [24] i64 = 0;
var RDEPTH: i64 = 0;

fn rm_dir(p: ptr) -> i64 {
    RDEPTH = RDEPTH + 1;
    # p 可能是调用者的 P1 全局缓冲（别名）：拷到本层独立基址
    RDSTK[RDEPTH] = hp_alloc(1024);
    scopy(RDSTK[RDEPTH], p, strlen(p));
    store8(RDSTK[RDEPTH] + strlen(p), 0);
    RSTK[RDEPTH] = hp_alloc(262144);
    RTSTK[RDEPTH] = hp_alloc(8192);
    RNSTK[RDEPTH] = list_dir(RDSTK[RDEPTH], RSTK[RDEPTH], RTSTK[RDEPTH]);
    if RNSTK[RDEPTH] < 0 {
        RDEPTH = RDEPTH - 1;
        return 0;
    }
    RKSTK[RDEPTH] = 0;
    while RKSTK[RDEPTH] < RNSTK[RDEPTH] {
        let nm: ptr = RSTK[RDEPTH] + RKSTK[RDEPTH];
        pathjoin(&P1, RDSTK[RDEPTH], nm);
        if load8(RTSTK[RDEPTH] + RKSTK[RDEPTH]) == 4 {
            rm_dir(&P1);
        } else {
            if syscall(87, &P1, 0, 0, 0, 0, 0) < 0 { RC = 1; }
        }
        RKSTK[RDEPTH] = RKSTK[RDEPTH] + strlen(nm) + 1;
    }
    HP = RSTK[RDEPTH];
    if syscall(84, RDSTK[RDEPTH], 512, 0, 0, 0, 0) < 0 { RC = 1; }   # rmdir（第二实参=AT_REMOVEDIR，x86 忽略，a64 unlinkat flags）
    RDEPTH = RDEPTH - 1;
    return 0;
}

fn is_dirp(p: ptr) -> i64 {
    let fd: i64 = syscall(2, p, 65536, 0, 0, 0, 0);   # O_RDONLY|O_DIRECTORY(65536)
    if fd < 0 { return 0; }
    syscall(3, fd, 0, 0, 0, 0, 0);
    return 1;
}

fn main() -> i64 {
    heap_rm_init();
    RC = 0;
    let rec: i64 = 0;
    let force: i64 = 0;
    let first: i64 = 1;
    while first < argc() {
        if (load8(argv(first)) == 45) && (strlen(argv(first)) > 1) {
            let a: i64 = argv(first);
            let j: i64 = 1;
            while j < strlen(a) {
                if load8(a + j) == 114 { rec = 1; }
                if load8(a + j) == 102 { force = 1; }
                j = j + 1;
            }
            first = first + 1;
        } else {
            break;
        }
    }
    if first >= argc() { EER("usage: rm [-r] [-f] file...\n"); return 1; }
    let i: i64 = first;
    while i < argc() {
        let p: ptr = argv(i);
        if is_dirp(p) == 1 {
            if rec == 0 {
                EER("rm: cannot remove '");
                EER(p);
                EER("': Is a directory\n");
                RC = 1;
            } else {
                rm_dir(p);
            }
        } else {
            if syscall(87, p, 0, 0, 0, 0, 0) < 0 {
                if force == 0 {
                    EER("rm: cannot remove '");
                    EER(p);
                    EER("': No such file or directory\n");
                    RC = 1;
                }
            }
        }
        i = i + 1;
    }
    return RC;
}
