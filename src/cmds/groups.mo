# groups —— 显示用户所属组（r13）：主组（passwd gid 对应组名）+ /etc/group 成员列表匹配
import "io.mo";
import "str.mo";
import "auth.mo";

var G_TARGET: [64] byte = 0;
var G_GNAME: [64] byte = 0;
var G_MEM: [512] byte = 0;
var G_GID: i64 = 0;
var G_J: i64 = 0;
var G_K: i64 = 0;
var G_N: i64 = 0;
var G_C: i64 = 0;
var G_CH: i64 = 0;
var G_FD: i64 = 0;
var G_FOUND: i64 = 0;
var G_ARG: i64 = 0;

fn main() -> i64 {
    heap_init();
    if argc() >= 2 {
        G_ARG = argv(1);
        strcpy(&G_TARGET, G_ARG);
    } else {
        strcpy(&G_TARGET, "root");
    }
    # 主组：passwd gid -> group 文件里找同 gid 组名
    G_FOUND = 0;
    if au_passwd_lookup(&G_TARGET) == 0 {
        G_GID = AU_GID;
        G_FD = syscall(2, "/etc/group", 0, 0, 0, 0, 0);
        if G_FD >= 0 {
            while 1 == 1 {
                G_N = au_read_line(G_FD, &AU_LINE, 4096);
                if G_N < 0 { break; }
                # 组名
                G_J = 0;
                while 1 == 1 {
                    G_CH = load8(&AU_LINE + G_J);
                    if G_CH == 58 { break; }
                    if G_CH == 0 { break; }
                    store8(&G_GNAME + G_J, G_CH);
                    G_J = G_J + 1;
                }
                store8(&G_GNAME + G_J, 0);
                # gid（第 3 字段，跳过 x: 与成员）
                G_J = G_J + 1;
                G_GID = 0 - 1;
                # 跳过密码字段
                while load8(&AU_LINE + G_J) != 58 { G_J = G_J + 1; }
                G_J = G_J + 1;
                G_C = 0;
                while 1 == 1 {
                    G_CH = load8(&AU_LINE + G_J);
                    if G_CH == 58 { break; }
                    if G_CH == 0 { break; }
                    G_C = G_C * 10 + (G_CH - 48);
                    G_J = G_J + 1;
                }
                if G_C == AU_GID {
                    print(&G_GNAME);
                    G_FOUND = 1;
                }
            }
            syscall(3, G_FD, 0, 0, 0, 0, 0);
        }
    }
    # 附加组：/etc/group 成员列表（第 4 字段逗号分隔）含用户名
    G_FD = syscall(2, "/etc/group", 0, 0, 0, 0, 0);
    if G_FD >= 0 {
        while 1 == 1 {
            G_N = au_read_line(G_FD, &AU_LINE, 4096);
            if G_N < 0 { break; }
            # 组名
            G_J = 0;
            while 1 == 1 {
                G_CH = load8(&AU_LINE + G_J);
                if G_CH == 58 { break; }
                if G_CH == 0 { break; }
                store8(&G_GNAME + G_J, G_CH);
                G_J = G_J + 1;
            }
            store8(&G_GNAME + G_J, 0);
            # 跳过密码与 gid 两个字段
            G_J = G_J + 1;
            while load8(&AU_LINE + G_J) != 58 { G_J = G_J + 1; }
            G_J = G_J + 1;
            while load8(&AU_LINE + G_J) != 58 { G_J = G_J + 1; }
            G_J = G_J + 1;
            # 成员列表逐词匹配
            while 1 == 1 {
                G_CH = load8(&AU_LINE + G_J);
                if G_CH == 0 { break; }
                G_K = 0;
                while 1 == 1 {
                    G_CH = load8(&AU_LINE + G_J);
                    if G_CH == 44 { break; }
                    if G_CH == 0 { break; }
                    if G_K < 60 { store8(&G_MEM + G_K, G_CH); }
                    G_K = G_K + 1;
                    G_J = G_J + 1;
                }
                store8(&G_MEM + G_K, 0);
                if streq(&G_MEM, &G_TARGET) == 1 {
                    print(" ");
                    print(&G_GNAME);
                }
                if G_CH == 0 { break; }
                G_J = G_J + 1;
            }
        }
        syscall(3, G_FD, 0, 0, 0, 0, 0);
    }
    print_nl();
    return 0;
}
