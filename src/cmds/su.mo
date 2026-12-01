# su —— 切换用户（r13：基于 lib/auth.mo；root 免密，他人验目标用户密码）
import "io.mo";
import "str.mo";
import "auth.mo";

var SU_BUF: [1024] byte = 0;
var SU_PW: [128] byte = 0;
var SU_ARG: i64 = 0;
var SU_N: i64 = 0;
var SU_C: i64 = 0;
var SU_CHAR: i64 = 0;
var SU_URAND: [8] byte = 0;
var SU_UID: i64 = 0;

fn su_read_line(fd: i64, buf: i64, maxn: i64) -> i64 {
    SU_N = 0;
    SU_C = 0;
    while SU_N < maxn - 1 {
        SU_C = syscall(0, fd, &SU_URAND, 1, 0, 0, 0);
        if SU_C <= 0 { break; }
        SU_CHAR = load8(&SU_URAND);
        if SU_CHAR == 10 { break; }
        if SU_CHAR == 13 { break; }
        store8(buf + SU_N, SU_CHAR);
        SU_N = SU_N + 1;
    }
    store8(buf + SU_N, 0);
    return SU_N;
}

fn main() -> i64 {
    heap_init();
    if argc() >= 2 {
        SU_ARG = argv(1);
        strcpy(&SU_BUF, SU_ARG);
    } else {
        strcpy(&SU_BUF, "root");
    }
    if au_passwd_lookup(&SU_BUF) != 0 {
        print("su: unknown user: ");
        print(&SU_BUF);
        print_nl();
        return 1;
    }
    SU_UID = syscall(102, 0, 0, 0, 0, 0, 0);
    if SU_UID != 0 {
        # 非 root：验证目标用户密码
        print("password: ");
        SU_N = su_read_line(0, &SU_PW, 128);
        print_nl();
        if au_verify(&SU_BUF, &SU_PW) != 0 {
            print("su: authentication failed\n");
            return 1;
        }
    }
    # root 或验证通过：切身份 + home + shell
    syscall(106, AU_GID, 0, 0, 0, 0, 0);
    syscall(105, AU_UID, 0, 0, 0, 0, 0);
    syscall(80, &AU_HOME, 0, 0, 0, 0, 0);
    SU_ARG = &AU_SHELL;
    syscall(59, SU_ARG, 0, 0, 0, 0, 0);
    print("su: exec shell failed\n");
    return 1;
}
