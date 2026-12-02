# motoko LTS coreutil: mos —— 纯墨对象存储客户端
#   mos put <http://host[:port]/bucket/key> <file>   上传
#   mos get <url> [-o OUT]                            下载
#   mos ls  <http://host[:port]/bucket>               列对象（无 key/bucket 列 bucket）
#   mos del <http://host[:port]/bucket/key>           删除
#   mos head <url>                                    对象元数据（HEAD）
#   mos mkdir <http://host[:port]/bucket>             创建桶
#   mos rmdir <http://host[:port]/bucket>             删除空桶
# 认证：-t TOKEN（服务端 -t TOKEN 启用时必须）
# 限制（如实）：仅 HTTP 明文；body 上限 4MB。
import "mpknet.mo";
import "str.mo";
import "sh.mo";

var MC_URL: [512] byte = 0;
var MC_HOST: [128] byte = 0;
var MC_PATH: [512] byte = 0;
var MC_PORT: i64 = 0;
var MC_METHOD: [16] byte = 0;
var MC_FILE: [256] byte = 0;
var MC_OUT: [256] byte = 0;
var MC_REQ: [4096] byte = 0;
var MC_SA: [16] byte = 0;
var MC_BODY: [4194304] byte = 0;   # 4MB body 缓冲
var MC_BL: i64 = 0;
var MC_FD: i64 = 0;
var MC_N: i64 = 0;
var MC_I: i64 = 0;
var MC_J: i64 = 0;
var MC_RUN: i64 = 0;
var MC_ST: i64 = 0;
var MC_CODE: i64 = 0;
var MC_HDRN: i64 = 0;
var MC_RN: i64 = 0;
var MC_HL: i64 = 0;    # 响应头长（body = MC_BL - MC_HL）
var MC_CL: i64 = 0;
var MC_TMP: [4096] byte = 0;
var MC_FFD: i64 = 0;
var MC_TOKEN: [128] byte = 0;   # 第二十轮：Bearer token
var MC_ISH: i64 = 0;            # head 命令：只打印响应头
var load_cmd2: i64 = 0;
var MC_ARGP: i64 = 0;
var MC_ARGP2: i64 = 0;
var MC_CONN: i64 = 0;         # 命令分派逐字符比较暂存（规避长 && 链）


fn mos_parse_url(u: i64) -> i64 {
    # http://host[:port]/path
    MC_I = 0;
    if net_seql(u, "http://", 7) == 1 { MC_I = 7; }
    MC_J = 0;
    while (load8(u + MC_I) != 0) && (load8(u + MC_I) != 47) && (load8(u + MC_I) != 58) {
        if MC_J < 126 { store8(&MC_HOST + MC_J, load8(u + MC_I)); MC_J = MC_J + 1; }
        MC_I = MC_I + 1;
    }
    store8(&MC_HOST + MC_J, 0);
    MC_PORT = 80;
    if load8(u + MC_I) == 58 {
        MC_I = MC_I + 1;
        MC_PORT = 0;
        while (load8(u + MC_I) != 0) && (load8(u + MC_I) != 47) {
            MC_PORT = MC_PORT * 10 + (load8(u + MC_I) - 48);
            MC_I = MC_I + 1;
        }
    }
    MC_J = 0;
    while load8(u + MC_I) != 0 {
        if MC_J < 510 { store8(&MC_PATH + MC_J, load8(u + MC_I)); MC_J = MC_J + 1; }
        MC_I = MC_I + 1;
    }
    store8(&MC_PATH + MC_J, 0);
    if strlen(&MC_PATH) == 0 { net_scpy(&MC_PATH, "/"); }
    return 0;
}

fn mos_connect() -> i64 {
    let ip: i64 = net_ip_from_str(&MC_HOST);
    if ip < 0 { net_emiterr("mos: only numeric host supported (client-side dns limit)\n"); return 0 - 1; }
    MC_FD = syscall(41, 2, 1, 0, 0, 0, 0);
    if MC_FD < 0 { net_emiterr("mos: socket failed\n"); return 0 - 1; }
    net_mk_sa(ip, MC_PORT);
    if syscall(42, MC_FD, &NET_SA, 16, 0, 0, 0) < 0 {
        net_emiterr("mos: connect failed\n");
        syscall(3, MC_FD, 0, 0, 0, 0, 0);
        return 0 - 1;
    }
    return MC_FD;
}

fn mos_send_req(body: i64, bl: i64) -> i64 {
    net_scpy(&MC_REQ, &MC_METHOD);
    net_scat(&MC_REQ, " ");
    net_scat(&MC_REQ, &MC_PATH);
    net_scat(&MC_REQ, " HTTP/1.1\r\nHost: ");
    net_scat(&MC_REQ, &MC_HOST);
    net_scat(&MC_REQ, "\r\nUser-Agent: mos/1.1 (motoko-lts)\r\nConnection: close\r\n");
    if strlen(&MC_TOKEN) > 0 {
        net_scat(&MC_REQ, "Authorization: Bearer ");
        net_scat(&MC_REQ, &MC_TOKEN);
        net_scat(&MC_REQ, "\r\n");
    }
    if bl >= 0 {
        net_scat(&MC_REQ, "Content-Length: ");
        MC_I = 0;
        MC_RUN = bl;
        if MC_RUN == 0 { store8(&MC_TMP, 48); MC_I = 1; }
        while MC_RUN > 0 {
            store8(&MC_TMP + MC_I, 48 + MC_RUN % 10);
            MC_I = MC_I + 1;
            MC_RUN = MC_RUN / 10;
        }
        MC_ST = strlen(&MC_REQ);   # 数字写入基址（strlen 漂移坑：写入后重算会错位）
        MC_J = 0;
        while MC_J < MC_I {
            store8(&MC_REQ + MC_ST + MC_J, load8(&MC_TMP + MC_I - 1 - MC_J));
            MC_J = MC_J + 1;
        }
        store8(&MC_REQ + MC_ST + MC_I, 0);
        net_scat(&MC_REQ, "\r\n");
    }
    net_scat(&MC_REQ, "\r\n");
    if syscall(44, MC_FD, &MC_REQ, strlen(&MC_REQ), 0, 0, 0) < 0 {
        net_emiterr("mos: send failed\n");
        return 0 - 1;
    }
    if bl > 0 {
        MC_I = 0;
        while MC_I < bl {
            MC_N = bl - MC_I;
            if MC_N > 65536 { MC_N = 65536; }
            MC_J = syscall(44, MC_FD, body + MC_I, MC_N, 0, 0, 0);
            if MC_J < 0 {
                net_emiterr("mos: body send failed\n");
                return 0 - 1;
            }
            MC_I = MC_I + MC_J;
        }
    }
    return 0;
}

fn mos_read_resp() -> i64 {
    # 读全部响应到 MC_BODY（头+body），解析状态码与 Content-Length
    MC_HDRN = 0;
    MC_RUN = 1;
    while MC_RUN == 1 {
        MC_RN = syscall(45, MC_FD, &MC_BODY + MC_HDRN, 65536, 0, 0, 0);
        if MC_RN <= 0 { break; }
        MC_HDRN = MC_HDRN + MC_RN;
        if MC_HDRN >= 4194000 { break; }
    }
    store8(&MC_BODY + MC_HDRN, 0);
    # 状态码
    MC_I = 0;
    while (load8(&MC_BODY + MC_I) != 32) && (MC_I < 16) { MC_I = MC_I + 1; }
    MC_I = MC_I + 1;
    MC_CODE = 0;
    while (load8(&MC_BODY + MC_I) >= 48) && (load8(&MC_BODY + MC_I) <= 57) {
        MC_CODE = MC_CODE * 10 + (load8(&MC_BODY + MC_I) - 48);
        MC_I = MC_I + 1;
    }
    # 头结束位置
    MC_J = 0;
    while MC_J < MC_HDRN - 3 {
        if (load8(&MC_BODY + MC_J) == 13) && (load8(&MC_BODY + MC_J + 1) == 10) {
            if (load8(&MC_BODY + MC_J + 2) == 13) && (load8(&MC_BODY + MC_J + 3) == 10) { break; }
        }
        MC_J = MC_J + 1;
    }
    MC_HL = MC_J + 4;      # 头长
    MC_BL = MC_HDRN;       # 总接收
    return 0;
}

fn mos_cmd_put() -> i64 {
    MC_FFD = syscall(2, &MC_FILE, 0, 0, 0, 0, 0);
    if MC_FFD < 0 { net_emiterr("mos: cannot open "); net_emiterr(&MC_FILE); net_emiterr("\n"); return 1; }
    MC_BL = syscall(8, MC_FFD, 0, 2, 0, 0, 0);
    syscall(8, MC_FFD, 0, 0, 0, 0, 0);
    if MC_BL > 4000000 { net_emiterr("mos: file exceeds 4MB client cap\n"); return 1; }
    MC_RN = syscall(0, MC_FFD, &MC_BODY, MC_BL, 0, 0, 0);
    syscall(3, MC_FFD, 0, 0, 0, 0, 0);
    MC_CL = MC_RN;   # 上传字节数快照（read_resp 会覆写 MC_RN）
    if mos_connect() < 0 { return 1; }
    net_scpy(&MC_METHOD, "PUT");
    if mos_send_req(&MC_BODY, MC_RN) < 0 { return 1; }
    mos_read_resp();
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    if MC_CODE == 201 {
        net_emit("mos: stored "); net_emitn(MC_CL); net_emit(" bytes -> "); net_emit(&MC_PATH); net_emit("\n");
        return 0;
    }
    net_emiterr("mos: put failed rc="); net_emitn(MC_CODE); net_emiterr("\n");
    return 1;
}

fn mos_cmd_get() -> i64 {
    if mos_connect() < 0 { return 1; }
    net_scpy(&MC_METHOD, "GET");
    if mos_send_req(0, 0 - 1) < 0 { return 1; }
    mos_read_resp();
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    if MC_CODE != 200 {
        net_emiterr("mos: get failed rc="); net_emitn(MC_CODE); net_emiterr("\n");
        return 1;
    }
    MC_FFD = syscall(2, &MC_OUT, 577, 448, 0, 0, 0);
    if MC_FFD < 0 { net_emiterr("mos: cannot create "); net_emiterr(&MC_OUT); net_emiterr("\n"); return 1; }
    syscall(1, MC_FFD, &MC_BODY + MC_HL, MC_BL - MC_HL, 0, 0, 0);
    syscall(3, MC_FFD, 0, 0, 0, 0, 0);
    net_emit("mos: got "); net_emitn(MC_BL - MC_HL); net_emit(" bytes -> "); net_emit(&MC_OUT); net_emit("\n");
    return 0;
}

fn mos_cmd_ls() -> i64 {
    if mos_connect() < 0 { return 1; }
    net_scpy(&MC_METHOD, "GET");
    if mos_send_req(0, 0 - 1) < 0 { return 1; }
    mos_read_resp();
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    if MC_CODE != 200 {
        net_emiterr("mos: ls failed rc="); net_emitn(MC_CODE); net_emiterr("\n");
        return 1;
    }
    syscall(1, 1, &MC_BODY + MC_HL, MC_BL - MC_HL, 0, 0, 0);
    return 0;
}

fn mos_cmd_head() -> i64 {
    # HEAD <url>：打印响应头（含 Content-Length / Last-Modified）
    net_scpy(&MC_METHOD, "HEAD");
    MC_CONN = mos_connect();
    if MC_CONN < 0 { return 1; }
    if mos_send_req(&MC_BODY, 0 - 1) != 0 { return 1; }
    if mos_read_resp() != 0 { return 1; }
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    MC_I = 0;
    while MC_I < MC_HL {
        MC_J = 0;
        while (MC_I + MC_J < MC_HL) && (load8(&MC_BODY + MC_I + MC_J) != 13) {
            MC_J = MC_J + 1;
        }
        syscall(1, 1, &MC_BODY + MC_I, MC_J, 0, 0, 0);
        syscall(1, 1, "\n", 1, 0, 0, 0);
        MC_I = MC_I + MC_J + 2;
    }
    return 0;
}

fn mos_cmd_mkdir() -> i64 {
    # PUT <url>（url 形如 http://host[:port]/bucket）→ PUT /bucket/
    net_scpy(&MC_METHOD, "PUT");
    MC_N = strlen(&MC_PATH);
    MC_ST = load8(&MC_PATH + MC_N - 1);
    if MC_ST != 47 { net_scat(&MC_PATH, "/"); }
    MC_CONN = mos_connect();
    if MC_CONN < 0 { return 1; }
    if mos_send_req(&MC_BODY, 0 - 1) != 0 { return 1; }
    if mos_read_resp() != 0 { return 1; }
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    net_emitn(MC_CODE);
    syscall(1, 1, "\n", 1, 0, 0, 0);
    if MC_CODE == 201 { return 0; }
    return 1;
}

fn mos_cmd_rmdir() -> i64 {
    # DELETE <url>（url 形如 http://host[:port]/bucket）→ DELETE /bucket/
    net_scpy(&MC_METHOD, "DELETE");
    MC_N = strlen(&MC_PATH);
    MC_ST = load8(&MC_PATH + MC_N - 1);
    if MC_ST != 47 { net_scat(&MC_PATH, "/"); }
    MC_CONN = mos_connect();
    if MC_CONN < 0 { return 1; }
    if mos_send_req(&MC_BODY, 0 - 1) != 0 { return 1; }
    if mos_read_resp() != 0 { return 1; }
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    if MC_CODE == 204 { return 0; }
    net_emiterr("mos: rmdir failed rc="); net_emitn(MC_CODE); net_emiterr("\n");
    return 1;
}

fn mos_cmd_del() -> i64 {
    if mos_connect() < 0 { return 1; }
    net_scpy(&MC_METHOD, "DELETE");
    if mos_send_req(0, 0 - 1) < 0 { return 1; }
    mos_read_resp();
    syscall(3, MC_FD, 0, 0, 0, 0, 0);
    if (MC_CODE == 204) || (MC_CODE == 404) {
        net_emit("mos: deleted rc="); net_emitn(MC_CODE); net_emit("\n");
        return 0;
    }
    net_emiterr("mos: del failed rc="); net_emitn(MC_CODE); net_emiterr("\n");
    return 1;
}

fn main() -> i64 {
    net_heapinit();
    if argc() < 2 {
        net_emiterr("usage: mos put|get|ls|del <url> [args]\n");
        return 2;
    }
    MC_ST = load8(argv(1));
    MC_ARGP = argv(1);   # argv 落全局（局部指针算术偏移坑：load8(cmdp+2) 读到 +4）
    let cmdp: i64 = MC_ARGP;
    let urlp: i64 = 0;
    MC_I = 2;
    while MC_I < argc() {
        let a: i64 = argv(MC_I);
        if (load8(a) == 45) && (load8(a + 1) == 111) {   # -o
            if MC_I + 1 >= argc() { net_emiterr("mos: -o needs file\n"); return 2; }
            net_scpy(&MC_OUT, argv(MC_I + 1));
            MC_I = MC_I + 2;
            continue;
        }
        if (load8(a) == 45) && (load8(a + 1) == 116) {   # -t token
            if MC_I + 1 >= argc() { net_emiterr("mos: -t needs token\n"); return 2; }
            net_scpy(&MC_TOKEN, argv(MC_I + 1));
            MC_I = MC_I + 2;
            continue;
        }
        if (load8(a) == 45) && (load8(a + 1) == 102) {   # -f
            if MC_I + 1 >= argc() { net_emiterr("mos: -f needs file\n"); return 2; }
            net_scpy(&MC_FILE, argv(MC_I + 1));
            MC_I = MC_I + 2;
            continue;
        }
        if urlp == 0 { urlp = a; }
        else { if strlen(&MC_FILE) == 0 { net_scpy(&MC_FILE, a); } }   # 第二个位置参数 = put 源文件
        MC_I = MC_I + 1;
    }
    if urlp == 0 { net_emiterr("mos: url required\n"); return 2; }
    mos_parse_url(urlp);
    # get 默认输出：PATH 尾段
    if strlen(&MC_OUT) == 0 {
        MC_I = strlen(&MC_PATH) - 1;
        MC_J = MC_I;
        while (MC_I >= 0) && (load8(&MC_PATH + MC_I) != 47) { MC_I = MC_I - 1; }
        MC_I = MC_I + 1;
        MC_J = 0;
        while MC_I < strlen(&MC_PATH) {
            store8(&MC_OUT + MC_J, load8(&MC_PATH + MC_I));
            MC_J = MC_J + 1;
            MC_I = MC_I + 1;
        }
        store8(&MC_OUT + MC_J, 0);
    }
    if load8(cmdp) == 112 {   # p -> put
        if (load8(cmdp + 1) == 117) && (load8(cmdp + 2) == 116) { return mos_cmd_put(); }
    }
    if load8(cmdp) == 103 {   # g -> get
        if (load8(cmdp + 1) == 101) && (load8(cmdp + 2) == 116) { return mos_cmd_get(); }
    }
    if (load8(cmdp) == 108) && (load8(cmdp + 1) == 115) { return mos_cmd_ls(); }   # ls
    if (load8(cmdp) == 100) && (load8(cmdp + 1) == 101) && (load8(cmdp + 2) == 108) { return mos_cmd_del(); }   # del
    MC_ARGP = argv(1);
    if streq(MC_ARGP, "head") == 1 { return mos_cmd_head(); }
    if streq(MC_ARGP, "mkdir") == 1 { return mos_cmd_mkdir(); }
    if streq(MC_ARGP, "rmdir") == 1 { return mos_cmd_rmdir(); }
    net_emiterr("mos: unknown command\n");
    return 2;
}
