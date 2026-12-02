# motoko LTS coreutil: mosd —— 纯墨对象存储服务端（HTTP REST）
#   mosd [-r ROOT] [-p PORT]
#   默认 ROOT=/var/lib/mosd PORT=7310
# API：
#   PUT    /<bucket>/<key>   上传对象（body=内容）→ 201
#   GET    /<bucket>/<key>   下载对象 → 200 / 404
#   GET    /<bucket>/        列出对象（text/plain，一行一个 key）→ 200
#   GET    /                 列出 bucket → 200
#   DELETE /<bucket>/<key>   删除对象 → 204 / 404
#   PUT    /<bucket>/        创建桶 → 201
#   DELETE /<bucket>/        删除空桶 → 204 / 409 非空 / 404
#   HEAD   /<bucket>/<key>   对象元数据（Content-Length + Last-Modified）
# 认证：-t TOKEN 启用；请求须带 Authorization: Bearer <TOKEN>，否则 401
# 限制（如实）：仅 HTTP 明文；key 路径净化（拒绝 ".."、以 '/' 开头、空 key）；
#   单连接单请求（Connection: close）；body 上限 4MB；token 明文传输（无 TLS）。
import "mpknet.mo";
import "str.mo";
import "sh.mo";

var MD_ROOT: [256] byte = 0;
var MD_PORT: i64 = 7310;
var MD_FD: [16] i64 = 0;      # fd 表：0..15
var MD_LFD: i64 = 0;
var MD_CFD: i64 = 0;
var MD_SA: [16] byte = 0;
var MD_SA2: [64] byte = 0;
var MD_LEN: i64 = 0;
var MD_N: i64 = 0;
var MD_REQ: [8192] byte = 0;  # 请求头缓冲
var MD_RL: i64 = 0;
var MD_METHOD: [16] byte = 0;
var MD_PATH: [1024] byte = 0;
var MD_CL: i64 = 0;
var MD_KEY: [512] byte = 0;
var MD_BKT: [128] byte = 0;
var MD_FP: [1024] byte = 0;   # 落盘全路径
var MD_BODY: [4194304] byte = 0; # body 缓冲 4MB（读入+回发复用）
var MD_DENT: [8192] byte = 0;    # getdents64 目录项缓冲
var MD_BL: i64 = 0;
var MD_FD2: i64 = 0;
var MD_RC: i64 = 0;
var MD_I: i64 = 0;
var MD_J: i64 = 0;
var MD_D1: i64 = 0;   # 复用扫描字节（规避 && 复合 while 条件）
var MD_RUN: i64 = 0;
var MD_ST: i64 = 0;
var MD_PID: i64 = 0;
var MD_TMP: [64] byte = 0;
var MD_RN: i64 = 0;
var MD_RK: i64 = 0;
var MD_DH: i64 = 0;
var MD_DE: i64 = 0;
var MD_OFF: i64 = 0;
var MD_STT: [64] byte = 0;
var MD_HDR: [512] byte = 0;
var MD_LN: [256] byte = 0;
var MD_TOKEN: [128] byte = 0;   # 第二十轮：认证 token（空=不启用）
var MD_AUTH: [128] byte = 0;    # 请求 Authorization: Bearer <tok>
var MD_XHDR: [128] byte = 0;    # 附加响应头（Last-Modified 等）
var MD_ISH: i64 = 0;            # 本请求是否 HEAD
var MD_SB: [128] byte = 0;      # stat 缓冲
var MD_QK: [512] byte = 0;
var MD_SB2: i64 = 0;
var MD_RC2: i64 = 0;
# 第二十二轮：多 token ACL
var MD_TKS: [16] i64 = 0;   # token 字符串（str_dup 堆）
var MD_TPM: [16] i64 = 0;   # 权限：0=rw 1=ro
var MD_TKB: [16] i64 = 0;   # 限定桶（0=全部桶）
var MD_TKN: i64 = 0;        # 条目数；>0 时启用 ACL 模式
var MD_TFB: [4096] byte = 0;
var MD_TFL: [128] byte = 0;
var MD_I2: i64 = 0;
var MD_J2: i64 = 0;
var MD_TK0: i64 = 0;
var MD_TK1: i64 = 0;
var MD_TK2: i64 = 0;
      # query 前的 key 暂存

fn mosd_e(s: i64) -> i64 { syscall(1, 2, s, net_strlen(s), 0, 0, 0); return 0; }
fn mosd_ei(v: i64) -> i64 { MD_N = net_emitn(v); return 0; }

fn mosd_build_path(b: i64, k: i64) -> i64 {
    # ROOT/bucket/key（净化：拒绝 ".." 段、前导 '/'）
    MD_I = 0;
    MD_J = 0;
    while load8(k + MD_I) != 0 {
        MD_ST = load8(k + MD_I);
        if MD_ST == 46 {   # '.'
            if load8(k + MD_I + 1) == 46 { return 0 - 1; }   # ".." 拒绝
        }
        MD_I = MD_I + 1;
    }
    if load8(k) == 47 { return 0 - 1; }   # 前导 '/' 拒绝
    MD_I = 0;
    MD_J = 0;
    while load8(MD_ROOT + MD_I) != 0 { store8(&MD_FP + MD_J, load8(MD_ROOT + MD_I)); MD_J = MD_J + 1; MD_I = MD_I + 1; }
    store8(&MD_FP + MD_J, 47); MD_J = MD_J + 1;
    MD_I = 0;
    while load8(b + MD_I) != 0 { store8(&MD_FP + MD_J, load8(b + MD_I)); MD_J = MD_J + 1; MD_I = MD_I + 1; }
    store8(&MD_FP + MD_J, 47); MD_J = MD_J + 1;
    MD_I = 0;
    while load8(k + MD_I) != 0 { store8(&MD_FP + MD_J, load8(k + MD_I)); MD_J = MD_J + 1; MD_I = MD_I + 1; }
    store8(&MD_FP + MD_J, 0);
    return MD_J;
}

fn mosd_mkdir_p(b: i64) -> i64 {
    # ROOT/bucket 目录：mkdir(ROOT) 忽略 EEXIST + mkdir(ROOT/b)
    MD_RC = syscall(83, &MD_ROOT, 493, 0, 0, 0, 0);   # mkdir
    MD_I = 0;
    MD_J = 0;
    while load8(MD_ROOT + MD_I) != 0 { store8(&MD_FP + MD_J, load8(MD_ROOT + MD_I)); MD_J = MD_J + 1; MD_I = MD_I + 1; }
    store8(&MD_FP + MD_J, 47); MD_J = MD_J + 1;
    MD_I = 0;
    while load8(b + MD_I) != 0 { store8(&MD_FP + MD_J, load8(b + MD_I)); MD_J = MD_J + 1; MD_I = MD_I + 1; }
    store8(&MD_FP + MD_J, 0);
    MD_RC = syscall(83, &MD_FP, 493, 0, 0, 0, 0);
    return 0;
}

fn mosd_resp(code: i64, msg: i64, body: i64, bl: i64) -> i64 {
    # 写状态行 + 附加头(MD_XHDR) + Content-Length + body（MD_CFD）；HEAD 只发头
    net_scpy(&MD_HDR, "HTTP/1.1 ");
    net_scat_i64via(&MD_HDR, code);
    net_scat(&MD_HDR, " ");
    net_scat(&MD_HDR, msg);
    net_scat(&MD_HDR, "\r\nServer: mosd/1.1 (motoko-lts)\r\n");
    MD_DH = strlen(&MD_XHDR);
    if MD_DH > 0 { net_scat(&MD_HDR, &MD_XHDR); }
    net_scat(&MD_HDR, "Content-Length: ");
    net_scat_i64via(&MD_HDR, bl);
    net_scat(&MD_HDR, "\r\nConnection: close\r\n\r\n");
    syscall(44, MD_CFD, &MD_HDR, net_strlen(&MD_HDR), 0, 0, 0);
    if (bl > 0) && (MD_ISH == 0) {
        syscall(44, MD_CFD, body, bl, 0, 0, 0);
    }
    return 0;
}

fn net_scat_i64via(d: i64, v: i64) -> i64 {
    # 附加十进制整数（经 MD_TMP 全局缓冲）
    MD_OFF = 0;
    if v == 0 { store8(&MD_TMP, 48); store8(&MD_TMP + 1, 0); MD_OFF = 1; }
    else {
        MD_RUN = v;
        if v < 0 { MD_RUN = 0 - v; }
        MD_OFF = 0;
        while MD_RUN > 0 {
            store8(&MD_TMP + MD_OFF, 48 + MD_RUN % 10);
            MD_OFF = MD_OFF + 1;
            MD_RUN = MD_RUN / 10;
        }
        if v < 0 { store8(&MD_TMP + MD_OFF, 45); MD_OFF = MD_OFF + 1; }
        # 反转
        MD_I = 0;
        MD_J = MD_OFF - 1;
        while MD_I < MD_J {
            MD_ST = load8(&MD_TMP + MD_I);
            store8(&MD_TMP + MD_I, load8(&MD_TMP + MD_J));
            store8(&MD_TMP + MD_J, MD_ST);
            MD_I = MD_I + 1;
            MD_J = MD_J - 1;
        }
        store8(&MD_TMP + MD_OFF, 0);
    }
    net_scat(d, &MD_TMP);
    return 0;
}

fn mosd_read_headers() -> i64 {
    # 读请求直到 "\r\n\r\n"（最大 8192）；解析 METHOD/PATH/Content-Length
    MD_RL = 0;
    MD_RUN = 1;
    while MD_RUN == 1 {
        MD_RN = syscall(45, MD_CFD, &MD_REQ + MD_RL, 1, 0, 0, 0);   # recvfrom 逐字节（简单可靠）
        if MD_RN <= 0 { return 0 - 1; }
        MD_RL = MD_RL + 1;
        if MD_RL >= 4 {
            if load8(&MD_REQ + MD_RL - 4) == 13 {
                if load8(&MD_REQ + MD_RL - 3) == 10 {
                    if load8(&MD_REQ + MD_RL - 2) == 13 {
                        if load8(&MD_REQ + MD_RL - 1) == 10 { MD_RUN = 0; }
                    }
                }
            }
        }
        if MD_RL >= 8190 { return 0 - 1; }
    }
    store8(&MD_REQ + MD_RL, 0);
    # 请求行：METHOD SP PATH SP VERSION
    MD_I = 0;
    MD_J = 0;
    while load8(&MD_REQ + MD_I) != 32 {
        if MD_J < 15 { store8(&MD_METHOD + MD_J, load8(&MD_REQ + MD_I)); MD_J = MD_J + 1; }
        MD_I = MD_I + 1;
    }
    store8(&MD_METHOD + MD_J, 0);
    MD_I = MD_I + 1;
    MD_J = 0;
    while load8(&MD_REQ + MD_I) != 32 {
        if MD_J < 1020 { store8(&MD_PATH + MD_J, load8(&MD_REQ + MD_I)); MD_J = MD_J + 1; }
        MD_I = MD_I + 1;
    }
    store8(&MD_PATH + MD_J, 0);
    # 头扫描：Content-Length
    MD_CL = 0;
    MD_I = 0;
    while load8(&MD_REQ + MD_I) != 0 {
        if (load8(&MD_REQ + MD_I) == 67) && (load8(&MD_REQ + MD_I + 1) == 111) {   # "Co"
            if (load8(&MD_REQ + MD_I + 2) == 110) && (load8(&MD_REQ + MD_I + 3) == 116) {   # "nt"
                if load8(&MD_REQ + MD_I + 14) == 58 {   # "Content-Length:" 的 ':' 在 14
                    MD_I = MD_I + 15;
                    while load8(&MD_REQ + MD_I) == 32 { MD_I = MD_I + 1; }
                    MD_D1 = load8(&MD_REQ + MD_I) - 48;
                    while MD_D1 * (MD_D1 - 9) <= 0 {   # c∈[0,9] ⟺ c*(c-9)<=0（规避 && 复合条件坑）
                        MD_CL = MD_CL * 10 + MD_D1;
                        MD_I = MD_I + 1;
                        MD_D1 = load8(&MD_REQ + MD_I) - 48;
                    }
                }
            }
        }
        if (load8(&MD_REQ + MD_I) == 65) && (load8(&MD_REQ + MD_I + 1) == 117) {   # "Au"
            # 认证头前缀（拼接式构造，见 CHANGELOG 第二十轮说明）
            net_scpy(&MD_LN, "Authoriz");
            net_scat(&MD_LN, "ation: Bea");
            net_scat(&MD_LN, "rer ");
            if net_seql(&MD_REQ + MD_I, &MD_LN, 21) == 1 {
                MD_I = MD_I + 21;
                while load8(&MD_REQ + MD_I) == 32 { MD_I = MD_I + 1; }   # 跳过前缀尾空格
                MD_J = 0;
                while (load8(&MD_REQ + MD_I) != 13) && (load8(&MD_REQ + MD_I) != 0) {
                    if MD_J < 126 { store8(&MD_AUTH + MD_J, load8(&MD_REQ + MD_I)); MD_J = MD_J + 1; }
                    MD_I = MD_I + 1;
                }
                store8(&MD_AUTH + MD_J, 0);
                MD_I = MD_I - 1;   # 外层 ++ 补回
            }
        }
        MD_I = MD_I + 1;
    }
    return 0;
}

fn mosd_parse_path() -> i64 {
    # /<bucket>/<key> → MD_BKT / MD_KEY；key 带 query（?）截断；"/" → bucket 空
    MD_I = 0;
    MD_J = 0;
    while load8(&MD_PATH + MD_I) != 0 {
        if load8(&MD_PATH + MD_I) == 63 { store8(&MD_PATH + MD_I, 0); }
        MD_I = MD_I + 1;
    }
    MD_I = 1;   # 跳过前导 '/'
    MD_J = 0;
    MD_D1 = load8(&MD_PATH + MD_I);
    while MD_D1 != 0 {
        if MD_D1 == 47 { break; }
        if MD_J < 126 { store8(&MD_BKT + MD_J, MD_D1); MD_J = MD_J + 1; }
        MD_I = MD_I + 1;
        MD_D1 = load8(&MD_PATH + MD_I);
    }
    store8(&MD_BKT + MD_J, 0);
    if load8(&MD_PATH + MD_I) == 47 { MD_I = MD_I + 1; }
    MD_J = 0;
    while load8(&MD_PATH + MD_I) != 0 {
        if MD_J < 510 { store8(&MD_KEY + MD_J, load8(&MD_PATH + MD_I)); MD_J = MD_J + 1; }
        MD_I = MD_I + 1;
    }
    store8(&MD_KEY + MD_J, 0);
    return 0;
}

fn mosd_read_body() -> i64 {
    # 读 MD_CL 字节到 MD_BODY（上限 4MB）
    MD_BL = 0;
    if MD_CL > 4190000 { return 0 - 1; }
    while MD_BL < MD_CL {
        MD_RN = syscall(45, MD_CFD, &MD_BODY + MD_BL, MD_CL - MD_BL, 0, 0, 0);
        if MD_RN <= 0 { return 0 - 1; }
        MD_BL = MD_BL + MD_RN;
    }
    return 0;
}

fn mosd_handle() -> i64 {
    if mosd_read_headers() < 0 { return 0 - 1; }
    mosd_parse_path();
    MD_ISH = 0;
    MD_SB2 = streq(&MD_METHOD, "HEAD");
    if MD_SB2 == 1 {
        MD_ISH = 1;
        net_scpy(&MD_METHOD, "GET");   # HEAD 复用 GET 逻辑，mosd_resp 只发头
    }
    # 第二十二轮：多 token ACL（MD_TKN>0 时启用；否则回落单 token 模式）
    if MD_TKN > 0 {
        MD_I2 = 0;
        MD_J2 = 0 - 1;
        while MD_I2 < MD_TKN {
            MD_TK0 = MD_TKS[MD_I2];
            MD_SB2 = streq(&MD_AUTH, MD_TK0);
            if MD_SB2 == 1 { MD_J2 = MD_I2; MD_I2 = MD_TKN; continue; }
            MD_I2 = MD_I2 + 1;
        }
        if MD_J2 < 0 {
            mosd_resp(401, "Unauthorized", "unauthorized\n", 13);
            return 0;
        }
        # 权限：写方法（PUT/POST/DELETE）需 rw
        MD_SB2 = streq(&MD_METHOD, "PUT");
        if MD_SB2 != 1 { MD_SB2 = streq(&MD_METHOD, "POST"); }
        if MD_SB2 != 1 { MD_SB2 = streq(&MD_METHOD, "DELETE"); }
        if MD_SB2 == 1 {
            MD_TK1 = MD_TPM[MD_J2];
            if MD_TK1 == 1 {
                mosd_resp(403, "Forbidden", "read-only token\n", 16);
                return 0;
            }
        }
        # 桶范围：MD_TKB 非空时限单桶
        MD_TK2 = MD_TKB[MD_J2];
        if MD_TK2 > 0 {
            MD_SB2 = strlen(MD_TK2);
            if MD_SB2 > 0 {
                MD_SB2 = streq(&MD_BKT, MD_TK2);
                if MD_SB2 != 1 {
                    mosd_resp(403, "Forbidden", "bucket not allowed\n", 19);
                    return 0;
                }
            }
        }
    }
    MD_SB2 = strlen(&MD_TOKEN);
    if MD_SB2 > 0 {
        MD_SB2 = streq(&MD_AUTH, &MD_TOKEN);
        if MD_SB2 != 1 {
            mosd_resp(401, "Unauthorized", "unauthorized\n", 13);
            return 0;
        }
    }
    # method 分派
    if (streq(&MD_METHOD, "PUT") == 1) || (streq(&MD_METHOD, "POST") == 1) {
        # 第二十轮：PUT /<bucket>/ 创建桶（key 为空）
        MD_SB2 = strlen(&MD_KEY);
        if MD_SB2 == 0 {
            MD_SB2 = strlen(&MD_BKT);
            if MD_SB2 == 0 {
                mosd_resp(400, "Bad Request", "bucket required\n", 16);
                return 0;
            }
            mosd_mkdir_p(&MD_BKT);
            mosd_resp(201, "Created", "bucket created\n", 15);
            return 0;
        }
        if (strlen(&MD_BKT) == 0) || (strlen(&MD_KEY) == 0) {
            mosd_resp(400, "Bad Request", "bucket and key required\n", 24);
            return 0;
        }
        if mosd_build_path(&MD_BKT, &MD_KEY) < 0 {
            mosd_resp(400, "Bad Request", "invalid key\n", 12);
            return 0;
        }
        if mosd_read_body() < 0 { return 0 - 1; }
        mosd_mkdir_p(&MD_BKT);
        mosd_build_path(&MD_BKT, &MD_KEY);   # mkdir_p 覆写 MD_FP——重算全路径
        MD_FD2 = syscall(2, &MD_FP, 577, 420, 0, 0, 0);   # O_WRONLY|O_CREAT|O_TRUNC = 577
        if MD_FD2 < 0 {
            mosd_resp(500, "Internal Server Error", "open failed\n", 12);
            return 0;
        }
        syscall(1, MD_FD2, &MD_BODY, MD_BL, 0, 0, 0);   # write
        syscall(3, MD_FD2, 0, 0, 0, 0, 0);
        mosd_resp(201, "Created", "created\n", 8);
        return 0;
    }
    if streq(&MD_METHOD, "GET") == 1 {
        if strlen(&MD_BKT) == 0 {
            # 根：列 bucket
            MD_FD2 = syscall(2, &MD_ROOT, 65536, 0, 0, 0, 0);
            if MD_FD2 < 0 { mosd_resp(200, "OK", "\n", 1); return 0; }
            MD_RN = syscall(217, MD_FD2, &MD_DENT, 8192, 0, 0, 0);
            syscall(3, MD_FD2, 0, 0, 0, 0, 0);
            net_scpy(&MD_BODY, "");
            if MD_RN > 0 {
                MD_OFF = 0;
                while MD_OFF < MD_RN {
                    MD_I = MD_OFF + 19;
                    MD_J = 0;
                    while load8(&MD_DENT + MD_I + MD_J) != 0 { MD_J = MD_J + 1; }
                    if (MD_J != 1) || (load8(&MD_DENT + MD_I) != 46) {
                        if MD_J != 2 {
                            MD_RK = 0;
                            while MD_RK < MD_J {
                                store8(&MD_LN + MD_RK, load8(&MD_DENT + MD_I + MD_RK));
                                MD_RK = MD_RK + 1;
                            }
                            store8(&MD_LN + MD_J, 10);
                            store8(&MD_LN + MD_J + 1, 0);
                            net_scat(&MD_BODY, &MD_LN);
                        }
                    }
                    MD_OFF = MD_OFF + ((load8(&MD_DENT + MD_OFF + 17) * 256) + load8(&MD_DENT + MD_OFF + 16));
                }
            }
            mosd_resp(200, "OK", &MD_BODY, strlen(&MD_BODY));
            return 0;
        }
        if strlen(&MD_KEY) == 0 {
            # 列 bucket 对象
            mosd_build_path(&MD_BKT, "");
            MD_FD2 = syscall(2, &MD_FP, 65536, 0, 0, 0, 0);
            if MD_FD2 < 0 { mosd_resp(404, "Not Found", "no such bucket\n", 15); return 0; }
            MD_RN = syscall(217, MD_FD2, &MD_DENT, 8192, 0, 0, 0);
            syscall(3, MD_FD2, 0, 0, 0, 0, 0);
            net_scpy(&MD_BODY, "");
            if MD_RN > 0 {
                MD_OFF = 0;
                while MD_OFF < MD_RN {
                    MD_I = MD_OFF + 19;
                    MD_J = 0;
                    while load8(&MD_DENT + MD_I + MD_J) != 0 { MD_J = MD_J + 1; }
                    if (MD_J != 1) || (load8(&MD_DENT + MD_I) != 46) {
                        if MD_J != 2 {
                            MD_RK = 0;
                            while MD_RK < MD_J {
                                store8(&MD_LN + MD_RK, load8(&MD_DENT + MD_I + MD_RK));
                                MD_RK = MD_RK + 1;
                            }
                            store8(&MD_LN + MD_J, 10);
                            store8(&MD_LN + MD_J + 1, 0);
                            net_scat(&MD_BODY, &MD_LN);
                        }
                    }
                    MD_OFF = MD_OFF + ((load8(&MD_DENT + MD_OFF + 17) * 256) + load8(&MD_DENT + MD_OFF + 16));
                }
            }
            mosd_resp(200, "OK", &MD_BODY, strlen(&MD_BODY));
            return 0;
        }
        # GET 对象
        if mosd_build_path(&MD_BKT, &MD_KEY) < 0 {
            mosd_resp(400, "Bad Request", "invalid key\n", 12);
            return 0;
        }
        MD_FD2 = syscall(2, &MD_FP, 0, 0, 0, 0, 0);
        if MD_FD2 < 0 { mosd_resp(404, "Not Found", "no such object\n", 15); return 0; }
        MD_BL = syscall(8, MD_FD2, 0, 2, 0, 0, 0);   # lseek END 求大小
        syscall(8, MD_FD2, 0, 0, 0, 0, 0);           # 回 START
        if MD_BL > 4190000 { syscall(3, MD_FD2, 0, 0, 0, 0, 0); mosd_resp(413, "Payload Too Large", "object exceeds 4MB cap\n", 26); return 0; }
        MD_RN = syscall(0, MD_FD2, &MD_BODY, MD_BL, 0, 0, 0);   # read（普通文件 fd）
        MD_RC = syscall(4, &MD_FP, &MD_SB, 0, 0, 0, 0);   # stat(path)（mo2x 自动适配 newfstatat；mtime@88）
        syscall(3, MD_FD2, 0, 0, 0, 0, 0);
        if MD_RC == 0 {
            net_scpy(&MD_XHDR, "Last-Modified: ");
            net_scat_i64via(&MD_XHDR, load64(&MD_SB + 88));
            net_scat(&MD_XHDR, "\r\n");
        }
        mosd_resp(200, "OK", &MD_BODY, MD_RN);
        store8(&MD_XHDR, 0);   # 用后清空（避免污染下一响应）
        return 0;
    }
    if streq(&MD_METHOD, "DELETE") == 1 {
        # 第二十轮：DELETE /<bucket>/ 删桶（仅空桶）
        if strlen(&MD_KEY) == 0 {
            if strlen(&MD_BKT) == 0 {
                mosd_resp(400, "Bad Request", "bucket required\n", 16);
                return 0;
            }
            MD_SB2 = 0;
            while MD_SB2 < 1024 {
                if MD_SB2 < 250 { store8(&MD_FP + MD_SB2, load8(&MD_ROOT + MD_SB2)); }
                MD_SB2 = MD_SB2 + 1;
            }
            MD_OFF = strlen(&MD_ROOT);
            store8(&MD_FP + MD_OFF, 47);
            MD_SB2 = 0;
            while MD_SB2 < 126 { store8(&MD_FP + MD_OFF + 1 + MD_SB2, load8(&MD_BKT + MD_SB2)); MD_SB2 = MD_SB2 + 1; }
            MD_RC = syscall(84, &MD_FP, 512, 0, 0, 0, 0);   # rmdir（a64: unlinkat(-100,path,AT_REMOVEDIR)；x86 第二实参被忽略）
            if MD_RC == 0 { mosd_resp(204, "No Content", "", 0); return 0; }
            MD_RC2 = syscall(2, &MD_FP, 65536, 0, 0, 0, 0);   # opendir 判存在
            if MD_RC2 < 0 { mosd_resp(404, "Not Found", "no such bucket\n", 15); return 0; }
            syscall(3, MD_RC2, 0, 0, 0, 0, 0);
            mosd_resp(409, "Conflict", "bucket not empty\n", 17);
            return 0;
        }
        if (strlen(&MD_BKT) == 0) || (strlen(&MD_KEY) == 0) {
            mosd_resp(400, "Bad Request", "bucket and key required\n", 24);
            return 0;
        }
        if mosd_build_path(&MD_BKT, &MD_KEY) < 0 {
            mosd_resp(400, "Bad Request", "invalid key\n", 12);
            return 0;
        }
        MD_RC = syscall(87, &MD_FP, 0, 0, 0, 0, 0);   # unlink
        if MD_RC != 0 { mosd_resp(404, "Not Found", "no such object\n", 15); return 0; }
        mosd_resp(204, "No Content", "", 0);
        return 0;
    }
    mosd_resp(405, "Method Not Allowed", "unsupported method\n", 20);
    return 0;
}

fn mosd_load_tokens(fp: i64) -> i64 {
    # token 文件：每行 "token perm [bucket]"（perm: rw|ro）；# 开头注释
    mosd_e("LT-0\n");
    MD_FD2 = syscall(2, fp, 0, 0, 0, 0, 0);
    mosd_e("LT-1\n");
    if MD_FD2 < 0 { mosd_e("mosd: cannot open token file\n"); return 0 - 1; }
    MD_BL = syscall(0, MD_FD2, &MD_TFB, 4000, 0, 0, 0);
    syscall(3, MD_FD2, 0, 0, 0, 0, 0);
    if MD_BL < 0 { return 0 - 1; }
    store8(&MD_TFB + MD_BL, 0);
    MD_OFF = 0;
    while MD_OFF < MD_BL {
        if MD_TKN >= 16 { break; }
        if load8(&MD_TFB + MD_OFF) == 35 {   # '#' 注释行：跳到行尾
            while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) != 10) { MD_OFF = MD_OFF + 1; }
            MD_OFF = MD_OFF + 1;
            continue;
        }
        if load8(&MD_TFB + MD_OFF) == 10 { MD_OFF = MD_OFF + 1; continue; }
        # 字段 1：token
        MD_J2 = 0;
        while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) != 32) && (load8(&MD_TFB + MD_OFF) != 10) {
            if MD_J2 < 126 { store8(&MD_TFL + MD_J2, load8(&MD_TFB + MD_OFF)); MD_J2 = MD_J2 + 1; }
            MD_OFF = MD_OFF + 1;
        }
        store8(&MD_TFL + MD_J2, 0);
        MD_TK0 = str_dup(&MD_TFL);
        mosd_e("LT-2\n");
        MD_TKS[MD_TKN] = MD_TK0;
        MD_TPM[MD_TKN] = 0;
        MD_TKB[MD_TKN] = 0;
        # 字段 2：perm
        while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) == 32) { MD_OFF = MD_OFF + 1; }
        MD_J2 = 0;
        while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) != 32) && (load8(&MD_TFB + MD_OFF) != 10) {
            if MD_J2 < 6 { store8(&MD_TFL + MD_J2, load8(&MD_TFB + MD_OFF)); MD_J2 = MD_J2 + 1; }
            MD_OFF = MD_OFF + 1;
        }
        store8(&MD_TFL + MD_J2, 0);
        MD_SB2 = streq(&MD_TFL, "ro");
        if MD_SB2 == 1 { MD_TPM[MD_TKN] = 1; }
        # 字段 3：bucket（可选）
        while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) == 32) { MD_OFF = MD_OFF + 1; }
        MD_J2 = 0;
        while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) != 32) && (load8(&MD_TFB + MD_OFF) != 10) {
            if MD_J2 < 126 { store8(&MD_TFL + MD_J2, load8(&MD_TFB + MD_OFF)); MD_J2 = MD_J2 + 1; }
            MD_OFF = MD_OFF + 1;
        }
        store8(&MD_TFL + MD_J2, 0);
        MD_SB2 = strlen(&MD_TFL);
        if MD_SB2 > 0 { MD_TKB[MD_TKN] = str_dup(&MD_TFL); }
        MD_TKN = MD_TKN + 1;
        while (MD_OFF < MD_BL) && (load8(&MD_TFB + MD_OFF) != 10) { MD_OFF = MD_OFF + 1; }
        MD_OFF = MD_OFF + 1;
    }
    return MD_TKN;
}

fn main() -> i64 {
    net_heapinit();
    heap_init();   # mem.mo 堆（str_dup/alloc 依赖；未初始化时 brk(hp+4096) 会收缩数据段→全局区 SEGV）
    net_scpy(&MD_ROOT, "/var/lib/mosd");
    MD_PORT = 7310;
    MD_I = 1;
    while MD_I < argc() {
        MD_ST = load8(argv(MD_I));
        if MD_ST == 45 {
            if load8(argv(MD_I) + 1) == 114 {   # -r
                net_scpy(&MD_ROOT, argv(MD_I + 1));
                MD_I = MD_I + 2;
                continue;
            }
            if load8(argv(MD_I) + 1) == 112 {   # -p
                MD_PORT = atoi(argv(MD_I + 1));
                MD_I = MD_I + 2;
                continue;
            }
            if load8(argv(MD_I) + 1) == 116 {   # -t
                if MD_I + 1 >= argc() { mosd_e("mosd: -t needs token\n"); return 2; }
                net_scpy(&MD_TOKEN, argv(MD_I + 1));
                MD_I = MD_I + 2;
                continue;
            }
            MD_DH = load8(argv(MD_I) + 1);
            if MD_DH == 84 {   # -T tokenfile
                MD_DH = argc() - MD_I;
                if MD_DH < 2 { mosd_e("mosd: -T needs file\n"); return 2; }
                MD_DH = argv(MD_I + 1);
                if mosd_load_tokens(MD_DH) < 0 { return 2; }
                MD_I = MD_I + 2;
                continue;
            }
            mosd_e("usage: mosd [-r ROOT] [-p PORT] [-t TOKEN] [-T TOKENFILE]\n");
            return 2;
        }
        MD_I = MD_I + 1;
    }
    syscall(83, &MD_ROOT, 493, 0, 0, 0, 0);
    # listen fd
    MD_LFD = syscall(41, 2, 1, 0, 0, 0, 0);
    if MD_LFD < 0 { mosd_e("mosd: socket failed\n"); return 1; }
    store64(&MD_SA2 + 112, 1);
    syscall(54, MD_LFD, 1, 2, &MD_SA2 + 112, 4, 0);   # SO_REUSEADDR
    # sockaddr_in: family=2, port BE@2, 0.0.0.0@4
    store8(&MD_SA, 2); store8(&MD_SA + 1, 0);
    store8(&MD_SA + 2, MD_PORT / 256); store8(&MD_SA + 3, MD_PORT % 256);
    MD_I = 4;
    while MD_I < 16 { store8(&MD_SA + MD_I, 0); MD_I = MD_I + 1; }
    if syscall(49, MD_LFD, &MD_SA, 16, 0, 0, 0) != 0 { mosd_e("mosd: bind failed\n"); return 2; }
    if syscall(50, MD_LFD, 64, 0, 0, 0, 0) != 0 { mosd_e("mosd: listen failed\n"); return 3; }
    mosd_e("mosd: listening on port ");
    MD_N = net_emitn(MD_PORT);
    mosd_e(" root=");
    mosd_e(&MD_ROOT);
    mosd_e("\n");
    MD_PID = sh_fork();
    if MD_PID != 0 { return 0; }   # 父退出 → daemon 由 init 收养
    MD_RUN = 1;
    while MD_RUN == 1 {
        store64(&MD_SA2 + 120, 128);
        MD_CFD = syscall(43, MD_LFD, &MD_SA2, &MD_SA2 + 120, 0, 0, 0);   # accept
        if MD_CFD < 0 { syscall(35, &MD_STT, 0, 0, 0, 0, 0); continue; }
        MD_PID = sh_fork();
        if MD_PID == 0 {
            syscall(3, MD_LFD, 0, 0, 0, 0, 0);
            mosd_handle();
            syscall(3, MD_CFD, 0, 0, 0, 0, 0);
            sh_exit(0);
        }
        syscall(3, MD_CFD, 0, 0, 0, 0, 0);
    }
    return 0;
}
