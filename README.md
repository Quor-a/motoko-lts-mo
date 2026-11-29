# motoko LTS

用**墨语言 (mo-lang)** 开发的 Linux / 安卓发行版，对标 Ubuntu 24.04 LTS。
完整命令集：Ubuntu 缺的命令自己开发；用户态全部 Mo 原生实现，零假实现、逐项实测。

## 仓库内容

| 目录/文件 | 说明 |
|---|---|
| `bin/moc`、`bin/seed` | 墨语言编译器（自举不动点 moc1≡moc2≡bin/moc，2.3MB）与 seed 解释器 |
| `lib/*.mo` | 墨语言标准库（90 个模块：io/str/dir/sh/fs/mem/big/archive/ed25519/aes/sha256/json/http…） |
| `src/cmds/*.mo` | 29 个 Mo 原生 coreutils（uname/seq/cat/ls/grep/head/ps…） |
| `src/mpkg.mo` | 三合一包管理器：墨语言 .mo 包 + Ubuntu .deb + Alpine .apk |
| `src/mosh.mo` | 墨语言 shell（管道、`;`、引号、外部命令、退出码） |
| `mkrootfs.sh` | x86-64 rootfs 构建（29 cmds + mpkg + mosh，借 Ubuntu bash 兼容层） |
| `mkrootfs-aarch64.sh` | aarch64 纯 Mo rootfs（无 bash，mosh 默认 shell，/bin/sh → mosh） |
| `xbuild-aarch64.sh` | aarch64 交叉编译全链路（mo2x → C → 静态 ELF，qemu 冒烟） |
| `deploy-android.sh` | 安卓部署：Termux 传输包（34KB 全套）/ adb 直推 |

## 快速开始

```bash
# x86-64 rootfs（默认用仓库内 bin/moc；也可 MOC=/path/to/moc）
bash mkrootfs.sh
chroot rootfs /usr/bin/mosh        # 登录 shell 即 mosh

# aarch64 交叉（需 aarch64-linux-gnu-gcc + qemu-user-static）
bash xbuild-aarch64.sh
bash mkrootfs-aarch64.sh
chroot rootfs-aarch64 /usr/bin/mosh

# 安卓
bash deploy-android.sh tar         # 生成 motoko-android.tar.gz（Termux 解包安装）
```

## mpkg（包管理）

```bash
mpkg install foo.deb --root=/      # Ubuntu .deb
mpkg install bar.apk --root=/      # Alpine .apk
mpkg install baz.mo --root=/       # 墨语言 .mo 包
mpkg list --root=/
```
已知限制（如实标注）：不支持 data.tar.xz/zst；不做依赖解析；apk 不验签。

## 特性

- **自举闭环**：seed → moc1 → moc2 ≡ bin/moc（不动点）
- **全静态 aarch64 产物**：freestanding ELF，无 bionic/glibc 依赖，安卓免 root 可用
- **回归**：526/526 测试全绿（含 ed25519 大数堆水位管理）
- **ps**：/proc 全解析（PID + COMM）
- **date**：与 `date -u` 逐秒一致

上游（编译器/语言本体）：https://github.com/Quor-a/mo-lang
