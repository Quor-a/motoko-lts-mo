# motoko LTS coreutil (Mo 语言原生实现)
# cp [-r] src... dst —— 文件复制与目录递归复制
# 递归策略：每层先用 dir_open/dir_next 收集全部条目并 dir_close（dir.mo 用全局
# 句柄，不能边遍历边递归），再逐条递归。
# 已知限制（如实）：symlink 复制为跟随后的普通文件（不做链接保持）；不保留
# 权限/时间戳（dst 用默认 0644/0755）。
import "dir.mo";

fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn scopy(d: ptr, s: ptr, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n { store8(d + i, load8(s + i)); i = i + 1; }
    return 0;
}

# 条目块用堆 bump 分配（每层独立，父层遍历时子层递归不覆盖）
var HP: i64 = 0;
var ENN: i64 = 0;
var ESTK: [24] i64 = 0;
var ETSTK: [24] i64 = 0;
var ENSTK: [24] i64 = 0;
var EKSTK: [24] i64 = 0;
var DSTK: [24] i64 = 0;
var SSTK: [24] i64 = 0;
var DEPTH: i64 = 0;
fn heap_cp_init() -> i64 {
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
var CPBUF: [65536] byte = 0;
var P1: [1024] byte = 0;
var P2: [1024] byte = 0;
var RC: i64 = 0;

# 列目录：条目写入 ents（NUL 分隔）/ett（d_type），返回名字区字节数（-1 打不开）
fn list_dir(path: ptr, ents: i64, ett: i64) -> i64 {
    ENN = 0;
    if dir_open(path) < 0 { return 0 - 1; }
    let name: [256] byte = 0;
    let ty: i64 = 0;
    while dir_next(&name, &ty) == 1 {
        let l: i64 = strlen(&name);
        scopy(ents + ENN, &name, l + 1);
        store8(ett + ENN, ty);
        ENN = ENN + l + 1;
        if ENN >= 262000 { break; }
    }
    dir_close();
    return ENN;
}

fn cp_file(s: ptr, d: ptr) -> i64 {
    let f: i64 = syscall(2, s, 0, 0, 0, 0, 0);
    if f < 0 { EER("cp: cannot open "); EER(s); EER("\n"); RC = 1; return 1; }
    let t: i64 = syscall(2, d, 577, 438, 0, 0, 0);
    if t < 0 {
        EER("cp: cannot open "); EER(d); EER("\n");
        syscall(3, f, 0, 0, 0, 0, 0);
        RC = 1;
        return 1;
    }
    while 1 == 1 {
        let n: i64 = syscall(0, f, CPBUF, 65536, 0, 0, 0);
        if n <= 0 { break; }
        let w: i64 = syscall(1, t, CPBUF, n, 0, 0, 0);
        if w < n { EER("cp: write error\n"); RC = 1; }
    }
    syscall(3, f, 0, 0, 0, 0, 0);
    syscall(3, t, 0, 0, 0, 0, 0);
    return 0;
}

fn pathjoin(out: ptr, a: ptr, b: ptr) -> i64 {
    let n: i64 = strlen(a);
    scopy(out, a, n);
    store8(out + n, 47);
    scopy(out + n + 1, b, strlen(b));
    store8(out + n + strlen(b) + 1, 0);
    return 0;
}

fn cp_dir(s: ptr, d: ptr) -> i64 {
    syscall(83, d, 493, 0, 0, 0, 0);   # mkdir dst（已存在则忽略错误）
    # 递归状态走全局深度栈（Mo 嵌套调用破坏调用者局部变量，标量也不保）
    DEPTH = DEPTH + 1;
    # s/d 可能是调用者的 P1/P2 全局缓冲（别名）：各拷到本层独立基址
    SSTK[DEPTH] = hp_alloc(1024);
    scopy(SSTK[DEPTH], s, strlen(s));
    store8(SSTK[DEPTH] + strlen(s), 0);
    DSTK[DEPTH] = hp_alloc(1024);
    scopy(DSTK[DEPTH], d, strlen(d));
    store8(DSTK[DEPTH] + strlen(d), 0);
    ESTK[DEPTH] = hp_alloc(262144);
    ETSTK[DEPTH] = hp_alloc(8192);
    ENSTK[DEPTH] = list_dir(SSTK[DEPTH], ESTK[DEPTH], ETSTK[DEPTH]);
    if ENSTK[DEPTH] < 0 {
        EER("cp: cannot open "); EER(s); EER("\n");
        RC = 1;
        DEPTH = DEPTH - 1;
        return 1;
    }
    EKSTK[DEPTH] = 0;
    while EKSTK[DEPTH] < ENSTK[DEPTH] {
        let nm: ptr = ESTK[DEPTH] + EKSTK[DEPTH];
        pathjoin(&P1, SSTK[DEPTH], nm);
        pathjoin(&P2, DSTK[DEPTH], nm);
        if load8(ETSTK[DEPTH] + EKSTK[DEPTH]) == 4 {
            cp_dir(&P1, &P2);
        } else {
            cp_file(&P1, &P2);
        }
        EKSTK[DEPTH] = EKSTK[DEPTH] + strlen(nm) + 1;
    }
    HP = ESTK[DEPTH];
    DEPTH = DEPTH - 1;
    return 0;
}

fn is_dirp(p: ptr) -> i64 {
    let fd: i64 = syscall(2, p, 65536, 0, 0, 0, 0);   # O_RDONLY|O_DIRECTORY(65536)
    if fd < 0 { return 0; }
    syscall(3, fd, 0, 0, 0, 0, 0);
    return 1;
}

fn basename_of(p: ptr, out: ptr) -> i64 {
    let n: i64 = strlen(p);
    let i: i64 = n - 1;
    while i > 0 {
        if load8(p + i) == 47 { i = i + 1; break; }
        i = i - 1;
    }
    if i < 0 { i = 0; }
    scopy(out, p + i, n - i);
    store8(out + (n - i), 0);
    return 0;
}

fn main() -> i64 {
    heap_cp_init();
    RC = 0;
    let rec: i64 = 0;
    let first: i64 = 1;
    while first < argc() {
        if (load8(argv(first)) == 45) && (strlen(argv(first)) > 1) {
            let a: i64 = argv(first);
            let j: i64 = 1;
            while j < strlen(a) {
                if load8(a + j) == 114 { rec = 1; }
                j = j + 1;
            }
            first = first + 1;
        } else {
            break;
        }
    }
    # 需要 src dst（src 可多个，dst 为目录）
    if argc() - first < 2 { EER("usage: cp [-r] src... dst\n"); return 1; }
    let dst: ptr = argv(argc() - 1);
    let dstdir: i64 = is_dirp(dst);
    if argc() - first > 2 {
        if dstdir == 0 { emit("cp: target is not a directory\n"); return 1; }
    }
    let si: i64 = first;
    while si < argc() - 1 {
        let s: ptr = argv(si);
        let db: [1024] byte = 0;
        if dstdir == 1 {
            basename_of(s, &db);
            pathjoin(&P2, dst, &db);
        } else {
            scopy(&P2, dst, strlen(dst));
            store8(&P2 + strlen(dst), 0);
        }
        if is_dirp(s) == 1 {
            if rec == 0 {
                EER("cp: -r not specified; omitting directory ");
                EER(s);
                EER("\n");
                RC = 1;
            } else {
                cp_dir(s, &P2);
            }
        } else {
            cp_file(s, &P2);
        }
        si = si + 1;
    }
    return RC;
}
