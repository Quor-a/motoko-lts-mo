# 墨语言多形态验证（同一份 demo.mo）

| 形态 | 生成方式 | 验证 |
|---|---|---|
| 静态 freestanding ELF | `mo2x demo.mo cfs` + gcc -static -nostdlib | rootfs 内运行 ✓ |
| 动态链接 ELF | `mo2x demo.mo c` + gcc（默认动态，libc.so.6） | x86 运行 ✓ |
| aarch64 动态 PIE | `mo2x demo.mo c` + aarch64-linux-gnu-gcc | qemu + glibc 运行 ✓ |
| 共享库 .so | `mo2x demo.mo cso` + gcc -shared -fPIC | ctypes: fact(6)=720, add=42, greet ✓ |
| C 可链接 .o | `gcc -c demo_so.c` | C caller 调 fact(7)=5040 ✓ |
| 解释器形态 | `seed demo.mo`（直接跑源码） | seed 既有能力 |

demo_a64.c/demo_so.c 为 mo2x 生成的 C；libdemo.so/demo.o/caller/demo_a64_dyn 为对应产物。
