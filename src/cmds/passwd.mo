# passwd —— 设置/修改用户密码（r13 瘦身：逻辑抽 lib/auth.mo；shadow 写入走
# au_shadow_write 完整替换语义——.shadow.new 逐行复制+rename 覆盖，修复 r12
# 直写版只追加不替换导致的旧行残留/丢失问题）
import "io.mo";
import "str.mo";
import "auth.mo";

var PW_BUF: [1024] byte = 0;
var PW_PW: [128] byte = 0;
var PW_PW2: [128] byte = 0;
var PW_OLD: [128] byte = 0;
var PW_TARGET: [64] byte = 0;
var PW_ISROOT: i64 = 0;
var PW_FD: i64 = 0;
var PW_N: i64 = 0;
var PW_C: i64 = 0;
var PW_CHAR: i64 = 0;
var PW_URAND: [8] byte = 0;
var PW_ARG: i64 = 0;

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

fn main() -> i64 {
    heap_init();
    if argc() >= 2 {
        PW_ARG = argv(1);
        strcpy(&PW_TARGET, PW_ARG);
    } else {
        # 无参：改当前用户（读 /proc/self 简化——直接要求 root 或指定用户名）
        strcpy(&PW_TARGET, "root");
    }
    PW_ISROOT = syscall(102, 0, 0, 0, 0, 0, 0);
    if PW_ISROOT != 0 {
        # 非 root：只能改自己，且必须先验当前密码
        if pw_check_self(&PW_TARGET) == 1 {
            print("passwd: only root can change other users\n");
            return 1;
        }
        print("current password: ");
        PW_N = pw_read_line(0, &PW_OLD, 128);
        print_nl();
        if au_verify(&PW_TARGET, &PW_OLD) != 0 {
            print("passwd: incorrect current password\n");
            return 1;
        }
    }
    print("new password: ");
    PW_N = pw_read_line(0, &PW_PW, 128);
    print_nl();
    if strlen(&PW_PW) < 4 { print("passwd: password too short\n"); return 1; }
    print("retype: ");
    PW_N = pw_read_line(0, &PW_PW2, 128);
    print_nl();
    if streq(&PW_PW, &PW_PW2) != 1 { print("passwd: mismatch\n"); return 1; }
    if au_set_password(&PW_TARGET, &PW_PW) != 0 {
        print("passwd: cannot write /etc/shadow\n");
        return 1;
    }
    print("passwd: updated ");
    print(&PW_TARGET);
    print_nl();
    return 0;
}

# target 是否等于调用者自身用户名：非 root 场景按 uid 在 passwd 反查
fn pw_check_self(target: i64) -> i64 {
    # 非 root 只允许改自己：用 getuid 反查 passwd 用户名比较
    AU_UID = syscall(102, 0, 0, 0, 0, 0, 0);
    if au_passwd_lookup(target) != 0 { return 1; }
    if AU_UID == syscall(102, 0, 0, 0, 0, 0, 0) { return 0 - 1; }
    return 1;
}
