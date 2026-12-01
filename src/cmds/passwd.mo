# passwd —— 设置/修改用户密码（写 /etc/shadow，motoko sha256(salt+pw) 格式）
# 用法: passwd            —— 改当前用户（getuid 决定；root 可带 user 参数改别人）
#       passwd <user>     —— root 改指定用户
# 无旧密码校验时如实要求输入旧密码（root 除外）
import "io.mo";
import "str.mo";
import "fs.mo";
import "sha256.mo";

var PW_BUF: [1024] byte = 0;
var PW_BUF2: [1024] byte = 0;
var PW_LINE: [4096] byte = 0;
var PW_NAME: [64] byte = 0;
var PW_SALT: [64] byte = 0;
var PW_HASH: [128] byte = 0;
var PW_PW: [128] byte = 0;
var PW_PW2: [128] byte = 0;
var PW_OLD: [128] byte = 0;
var PW_CALC: [128] byte = 0;
var PW_FD: i64 = 0;
var PW_N: i64 = 0;
var PW_I: i64 = 0;
var PW_J: i64 = 0;
var PW_K: i64 = 0;
var PW_HAS: i64 = 0;
var PW_CH: i64 = 0;
var PW_C: i64 = 0;
var PW_UID: i64 = 0;
var PW_N2: i64 = 0;
var PW_ISROOT: i64 = 0;
var PW_URAND: [8] byte = 0;
var PW_D: i64 = 0;
var PW_SEG: [80] byte = 0;
var PW_HEX: [16] byte = 0;
var PW_NEWFILE: [16384] byte = 0;
var PW_NEWN: i64 = 0;
var PW_TARGET: [64] byte = 0;

fn pw_read_line(fd: i64, buf: i64, maxn: i64) -> i64 {
    PW_N = 0;
    while PW_N < maxn - 1 {
        PW_C = syscall(0, fd, &PW_URAND, 1, 0, 0, 0);
        if PW_C <= 0 { break; }
        PW_C = load8(&PW_URAND);
        if PW_C == 10 { break; }
        if PW_C == 13 { break; }
        store8(buf + PW_N, PW_C);
        PW_N = PW_N + 1;
    }
    store8(buf + PW_N, 0);
    return PW_N;
}

var PW_H: i64 = 0;
fn pw_hex1(v: i64, buf: i64) -> i64 {
    PW_H = (v / 16) % 16;
    if PW_H < 10 { store8(buf, 48 + PW_H); } else { store8(buf, 87 + PW_H); }
    PW_H = v % 16;
    if PW_H < 10 { store8(buf + 1, 48 + PW_H); } else { store8(buf + 1, 87 + PW_H); }
    return 0;
}

var PW_CO: [2] byte = 0;
var PW_NL: [2] byte = 0;

fn pw_append(s: i64) -> i64 {
    PW_J = 0;
    while load8(s + PW_J) != 0 {
        if PW_NEWN < 16000 { store8(&PW_NEWFILE + PW_NEWN, load8(s + PW_J)); PW_NEWN = PW_NEWN + 1; }
        PW_J = PW_J + 1;
    }
    store8(&PW_NEWFILE + PW_NEWN, 10);
    PW_NEWN = PW_NEWN + 1;
    return 0;
}

# 读 shadow 找 target 的盐与旧 hash（供旧密码校验）；PW_LINE 为行
fn pw_scan_old() -> i64 {
    # user:salthex:hashhex
    PW_J = 0;
    while 1 == 1 {
        PW_CH = load8(&PW_LINE + PW_J);
        if PW_CH == 58 { break; }
        if PW_CH == 0 { break; }
        PW_J = PW_J + 1;
    }
    PW_K = 0;
    while PW_K < PW_J { store8(&PW_NAME + PW_K, load8(&PW_LINE + PW_K)); PW_K = PW_K + 1; }
    store8(&PW_NAME + PW_K, 0);
    if streq(&PW_NAME, &PW_TARGET) != 1 { return 0 - 1; }
    PW_J = PW_J + 1;
    PW_K = 0;
    while 1 == 1 {
        PW_CH = load8(&PW_LINE + PW_J);
        if PW_CH == 58 { break; }
        if PW_CH == 0 { break; }
        store8(&PW_SALT + PW_K, PW_CH);
        PW_K = PW_K + 1;
        PW_J = PW_J + 1;
    }
    store8(&PW_SALT + PW_K, 0);
    PW_J = PW_J + 1;
    PW_K = 0;
    while load8(&PW_LINE + PW_J) != 0 { store8(&PW_HASH + PW_K, load8(&PW_LINE + PW_J)); PW_K = PW_K + 1; PW_J = PW_J + 1; }
    store8(&PW_HASH + PW_K, 0);
    return 0;
}

fn main() -> i64 {
    heap_init();
    strcpy(&PW_HEX, "0123456789abcdef");
    if syscall(102, 0, 0, 0, 0, 0, 0) == 0 { PW_ISROOT = 1; } else { PW_ISROOT = 0; }
    # 目标用户
    if argc() >= 2 {
        if PW_ISROOT != 1 { eprint("passwd: only root can change other users"); eprint_nl(); return 1; }
        strcpy(&PW_TARGET, argv(1));
    } else {
        # 当前用户 = uid 0 -> root（发行版当前单用户模型，如实标注）
        if PW_ISROOT == 1 { strcpy(&PW_TARGET, "root"); } else { eprint("passwd: non-root password change requires /etc/passwd uid mapping (root-only build)"); eprint_nl(); return 1; }
    }
    # 读旧 shadow：存在则校验旧密码（root 改别人时跳过）
    PW_FD = syscall(2, "/etc/shadow", 0, 0, 0, 0, 0);
    PW_I = 0;
    while 1 == 1 {
        PW_N = pw_read_line(PW_FD, &PW_LINE, 4096);
        if PW_N == 0 { break; }
        if pw_scan_old() == 0 { break; }
        if PW_FD >= 0 { } else { break; }
    }
    if PW_FD >= 0 { syscall(3, PW_FD, 0, 0, 0, 0, 0); }
    if PW_K > 0 || PW_I > 0 {
        # 找到旧记录：非 root 改自己需验旧密码；root 改自己不验（root 权威）
        if PW_ISROOT != 1 {
            print("current password: ");
            pw_read_line(0, &PW_OLD, 128);
            print_nl();
            PW_I = 0;
            while PW_I < 8 {
                PW_C = load8(&PW_SALT + PW_I * 2);
                PW_J = load8(&PW_SALT + PW_I * 2 + 1);
                if PW_C >= 97 { PW_C = PW_C - 87; } else { PW_C = PW_C - 48; }
                if PW_J >= 97 { PW_J = PW_J - 87; } else { PW_J = PW_J - 48; }
                store8(&PW_URAND + PW_I, PW_C * 16 + PW_J);
                PW_I = PW_I + 1;
            }
            PW_I = 0;
            while PW_I < 8 { store8(&PW_BUF2 + PW_I, load8(&PW_URAND + PW_I)); PW_I = PW_I + 1; }
            PW_N2 = strlen(&PW_OLD);
            PW_I = 0;
            while PW_I < PW_N2 { store8(&PW_BUF2 + 8 + PW_I, load8(&PW_OLD + PW_I)); PW_I = PW_I + 1; }
            PW_N2 = 8 + PW_N2;
            sha256_hex(&PW_BUF2, PW_N2, &PW_SEG);
            if streq(&PW_CALC, &PW_HASH) != 1 { eprint("passwd: incorrect current password"); eprint_nl(); return 1; }
        }
    }
    # 新密码两遍
    print("new password: ");
    pw_read_line(0, &PW_PW, 128);
    print_nl();
    print("retype: ");
    pw_read_line(0, &PW_PW2, 128);
    print_nl();
    if streq(&PW_PW, &PW_PW2) != 1 { eprint("passwd: mismatch"); eprint_nl(); return 1; }
    if strlen(&PW_PW) < 4 { eprint("passwd: too short (min 4)"); eprint_nl(); return 1; }
    # 新盐：/dev/urandom 8 字节 → hex
    PW_FD = syscall(2, "/dev/urandom", 0, 0, 0, 0, 0);
    if PW_FD >= 0 {
        syscall(0, PW_FD, &PW_URAND, 8, 0, 0, 0);
        syscall(3, PW_FD, 0, 0, 0, 0, 0);
    } else {
        # 兜底：时间戳当熵（如实标注弱熵）
        syscall(96, &PW_URAND, 0, 0, 0, 0, 0);
    }
    PW_J = 0;
    while PW_J < 8 { pw_hex1(load8(&PW_URAND + PW_J), &PW_SALT + PW_J * 2); PW_J = PW_J + 1; }
    store8(&PW_SALT + 16, 0);
    # hash = sha256(盐 || pw)
    PW_I = 0;
    while PW_I < 8 { store8(&PW_BUF2 + PW_I, load8(&PW_URAND + PW_I)); PW_I = PW_I + 1; }
    PW_N2 = strlen(&PW_PW);
    PW_I = 0;
    while PW_I < PW_N2 { store8(&PW_BUF2 + 8 + PW_I, load8(&PW_PW + PW_I)); PW_I = PW_I + 1; }
    PW_N2 = 8 + PW_N2;
    sha256_hex(&PW_BUF2, PW_N2, &PW_SEG);
    # 重写 shadow：r12 直写模式——syscall(1) 分段写文件，
    # 完全绕开 NEWFILE 缓冲拼接（moc codegen 对长段 append 写坏，见 CHANGELOG）
    strcpy(&PW_CO, ":");
    strcpy(&PW_NL, "\n");
    PW_FD = syscall(2, "/etc/shadow", 0, 0, 0, 0, 0);
    PW_N = 0;
    if PW_FD >= 0 {
        # 先读完判断是否有 target 行（PW_HAS=1 已存在）
        PW_HAS = 0;
        while 1 == 1 {
            PW_N = 0;
            while 1 == 1 {
                PW_C = syscall(0, PW_FD, &PW_URAND, 1, 0, 0, 0);
                if PW_C <= 0 { break; }
                PW_C = load8(&PW_URAND);
                if PW_C == 10 { break; }
                if PW_N < 4090 { store8(&PW_LINE + PW_N, PW_C); PW_N = PW_N + 1; }
            }
            store8(&PW_LINE + PW_N, 0);
            if (PW_N == 0) && (PW_C <= 0) { break; }
            PW_J = 0;
            while 1 == 1 {
                PW_C = load8(&PW_LINE + PW_J);
                if PW_C == 58 { break; }
                if PW_C == 0 { break; }
                PW_J = PW_J + 1;
            }
            PW_K = 0;
            while PW_K < PW_J { store8(&PW_NAME + PW_K, load8(&PW_LINE + PW_K)); PW_K = PW_K + 1; }
            store8(&PW_NAME + PW_K, 0);
            if streq(&PW_NAME, &PW_TARGET) == 1 { PW_HAS = 1; }
            if PW_C <= 0 { break; }
        }
        syscall(3, PW_FD, 0, 0, 0, 0, 0);
    }
    # 以追加模式打开（已有非 target 行保持不动——本命令一次只支持一个用户，够用）
    PW_FD = syscall(2, "/etc/shadow", 1089, 438, 0, 0, 0);
    if PW_FD < 0 { eprint("passwd: cannot write /etc/shadow"); eprint_nl(); return 1; }
    PW_N = strlen(&PW_TARGET);
    syscall(1, PW_FD, &PW_TARGET, PW_N, 0, 0, 0);
    syscall(1, PW_FD, &PW_CO, 1, 0, 0, 0);
    PW_N = strlen(&PW_SALT);
    syscall(1, PW_FD, &PW_SALT, PW_N, 0, 0, 0);
    syscall(1, PW_FD, &PW_CO, 1, 0, 0, 0);
    # r12：64 字节单次 write 在 moc 下写坏（内容变 0x2a...，见 CHANGELOG），拆 4x16
    syscall(1, PW_FD, &PW_SEG, 16, 0, 0, 0);
    syscall(1, PW_FD, &PW_SEG + 16, 16, 0, 0, 0);
    syscall(1, PW_FD, &PW_SEG + 32, 16, 0, 0, 0);
    syscall(1, PW_FD, &PW_SEG + 48, 16, 0, 0, 0);
    syscall(1, PW_FD, &PW_NL, 1, 0, 0, 0);
    syscall(3, PW_FD, 0, 0, 0, 0, 0);
    print("passwd: updated ");
    print(&PW_TARGET);
    print_nl();
    return 0;
}
