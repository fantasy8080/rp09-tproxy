# 来源与复现

本目录只用于记录本包如何来的，**运行不需要它**。它不包含 Linux 或 iptables 的完整源代码、也不包含设备固件；请按下面的地址下载同版本源码，再应用本包提供的补丁/配置。

## 结论先行：我们到底改了什么

- 内核：Linux **v6.6.47** 原版。**唯一**修改的源文件是 include/linux/skbuff.h，见 skbuff.h.patch。
- iptables：**1.6.2** 原版源码，没有改动任何 .c；只生成一个 xtables-version.h 来补版本宏。两个扩展 .so 用 1.6.2 自带的 extensions/libxt_TPROXY.c 与 extensions/libxt_socket.c 编译。
- 没有动内核镜像、启动流程、设备固件、已有模块或厂商 binary。所有模块从内核源代码里缺的那几个目标文件编出来。
- 编译时用的 .config 见 config.build，设备的原始配置见 config.device。二者有差异，原因见下面。

> source/upstream 里是参考用的上游原补丁，**不是**要直接套在 6.6.47 上的完整补丁。实际应用的改动已经被整理进 skbuff.h.patch。别把两个整个 QCA 补丁套上去。

## 下载与哈希

本包只记录实际下载的文件名和校验值。所有哈希都是 SHA-256，除非另注。

| 文件 | 大小（字节） | SHA-256 |
|---|---:|---|
| linux-6.6.47.tar.xz（kernel.org） | 140308580 | d43376c9e9eaa92bb1b926054bd160d329c58a62d64bd65fe1222c11c6564f50 |
| iptables-1.6.2.tar.bz2（netfilter） | 639785 | 55d02dfa46263343a401f297d44190f2a3e5113c8933946f094ed40237053733 |
| musl-1.2.5.tar.gz（musl.libc.org） | 1080786 | a9a118bbe84d8764da0ea0d28b3ab3fae8477fc7e4085d90102b8596fc7c75e4 |
| linux-libc-dev_6.1.195-1_arm64.deb（Debian，只取 usr/include） | 2538772 | 7ffbc27802c8b90b26edab2158a50f44d9d6ad729412875cf1f16234692d459d |
| arm-gnu-toolchain-13.3.rel1-darwin-arm64-aarch64-none-elf.tar.xz | 77694220 | 8aa5d4e4e8e073c652a964ff73bb82cf9db9844e60de6acbb596cfaba06db4b9 |
| make-4.4.1.tar.gz（GNU make，macOS 上用） | 2348200 | dd16fb1d67bfab79a72f5e8390735c49e3e8e70b4945a15ab1f81ddb78658fb3 |

下载地址：
- Linux: https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.47.tar.xz
- iptables: https://www.netfilter.org/projects/iptables/files/iptables-1.6.2.tar.bz2
- musl: https://musl.libc.org/releases/musl-1.2.5.tar.gz
- Arm toolchain: https://developer.arm.com/downloads/-/arm-gnu-toolchain-downloads （13.3.rel1，darwin-arm64，aarch64-none-elf）
- make: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz
- linux-libc-dev: Debian 软件包 linux-libc-dev，Version 6.1.195-1，Architecture arm64。

文件源补丁的哈希：
- source/upstream/0981-1-qca-skb_recycler-support.patch：74717b89c94f7688efdd6038726169b470addf8d176b6dd8a20ed99abe4db908
- source/upstream/0603-1-qca-nss-clients-add-qdisc-support.patch：58f4a20d502af5d1e1a0319ee479f60cd1b1907b847025156ce7d10fab4150c7
- 来源 https://github.com/qosmio/openwrt-ipq ，分支 24.10-nss ，commit 2a9a39243cf39a053b25286826be711505605029 ，路径 target/linux/qualcommax/patches-6.6/ 。

实际编译机上的 Linux 源码 tar 解包后的 include/linux/skbuff.h 的 SHA-256 是
338c5d639c7d0b7f93a0f32d01a0a7a2a7afb5f3e7beec02f9df14b9b8ff5b43，
应用 skbuff.h.patch 之后就是包里 kmods 的编译用头。可以这样检查：

```sh
tar -xf linux-6.6.47.tar.xz linux-6.6.47/include/linux/skbuff.h
sha256sum linux-6.6.47/include/linux/skbuff.h   # 应等于上面的原版哈希
cd linux-6.6.47 && patch -p1 --dry-run < ../skbuff.h.patch
```

## 为什么要补 4 字节

设备在 /proc/config.gz 里配置的是 Linux 6.6.47，但 struct sk_buff 实际是 **232** 字节；一个用主线配置外加 TPROXY 六项的本地编译结果是 **224** 字节。原版 6.6.47 头文件里没有任何已知配置项能补出这 4 字节。

我们只能从设备的 vmlinux 二进制反汇编找 offsets：设备里 skb_init 的 kmem_cache_create_usercopy 的第 3 个参数是 0xe8（232）；recycler 位域在偏移 132；data 在 208，head 在 200，etc. 与本地 224 相比，从 tail 起所有成员都向后移了 4 字节，而开头字段不变。真名字找不到，所以用 __vendor_skb_field 作占位名。这个名字不代表小米的真实字段名。加在 mac_header 后、KCOV 前，是因为偏移对照要求它落在 headers 那一段末尾。

另外，来自 QCA 24.10-nss 的两个 patch 会对 sk_buff 添加 recycler/qdisc 位域，这些位域被并入这份 skbuff.h 改动。注意 config.build 里**没有** CONFIG_SKB_RECYCLER=y：主线 6.6.47 没有这个 Kconfig 项，olddefconfig 把设备的厂商符号丢掉了。头文件中的位域仍无条件存在，以保持与设备相同的布局。单靠这两个 QCA 补丁并不会把 sizeof(sk_buff) 变成 232，4 字节占位字段才是那一项。

structcheck.c 是用于检查 sizeof 和 offset 的最小模块源码，不是运行模块。其检查结果记录：sizeof(struct sk_buff)==232；tail=188、end=192、head=200、data=208、truesize=216、users=220、extensions=224；nf_conn=248；nf_conntrack_expect=208（后两项与原版相同）。

## 配置

- config.device：设备 /proc/config.gz 解压出来的原始配置（163397 字节）。名称不是原厂名，只是方便保存。
- config.build：本次编译实际用的 .config（158412 字节）。

config.build 不是对 config.device 的逐字复制。设备带有若干厂商私有 Kconfig 符号（如 MIWIFI_*、SKB_RECYCLER 等），它们在主线 6.6.47 的 Kconfig 里并不存在；跑 olddefconfig 时这些符号会被丢掉。此外，配置中 GCC 版本也不同（设备是 OpenWrt GCC 13.3.0，本地是 Arm GNU 13.3.1）。这些差异是本包的一个已知不确定点；成功实测的是用 config.build 编出来的模块。

我们启用（m）的六项是：

```ini
CONFIG_NETFILTER_XT_TARGET_TPROXY=m
CONFIG_NETFILTER_XT_MATCH_SOCKET=m
CONFIG_NF_SOCKET_IPV4=m
CONFIG_NF_TPROXY_IPV4=m
CONFIG_NF_SOCKET_IPV6=m
CONFIG_NF_TPROXY_IPV6=m
```

config.build 里还有关键设置：CONFIG_MODVERSIONS 未设、CONFIG_MODULE_SIG 未设、CONFIG_RANDSTRUCT_NONE=y、CONFIG_DEBUG_INFO=y、CONFIG_GCC_PLUGINS 未设、CONFIG_KALLSYMS_ALL 未设、CONFIG_NET_CLS_ACT=y、CONFIG_NET_SCHED=y、CONFIG_NET_XGRESS=y。**CONFIG_SKB_RECYCLER 在 config.build 中没有定义**（上游 6.6.47 没有对应 Kconfig）；设备配置里的厂商项在 olddefconfig 时被丢掉，但头文件中的相关位域仍存在。所以模块没有版本 CRC 可以替你发现 ABI 差异——只能靠手动认准固件版本。

## 编译内核模块（复现）

环境：Linux x86_64 或 macOS arm64；GNU make 4.4.1；Arm GNU Toolchain 13.3.Rel1 的 aarch64-none-elf-*（在 macOS 上用这组工具链能跨编 aarch64 Linux 内核模块）。这里在 macOS 上编的。我们另外准备了 glibc 的 elf.h 放到 hostinclude/（macOS 缺它，后续 scripts/sorttable.c 要用）。

```sh
# 1. 解包 Linux 源码，应用唯一补丁并安装编译配置
tar -xf linux-6.6.47.tar.xz
cd linux-6.6.47
patch -p1 < ../skbuff.h.patch
cp ../config.build .config

# 2. 用交叉工具链编译 6 个内核模块目标
export PATH="$PWD/../arm-gnu-toolchain-13.3.rel1-darwin-arm64-aarch64-none-elf/bin:$PATH"
make ARCH=arm64 CROSS_COMPILE=aarch64-none-elf- \
  HOSTCFLAGS="-I$PWD/../hostinclude" KBUILD_MODPOST_WARN=1 -j4 \
  net/netfilter/xt_TPROXY.ko \
  net/netfilter/xt_socket.ko \
  net/ipv4/netfilter/nf_socket_ipv4.ko \
  net/ipv4/netfilter/nf_tproxy_ipv4.ko \
  net/ipv6/netfilter/nf_tproxy_ipv6.ko \
  net/ipv6/netfilter/nf_socket_ipv6.ko
```

说明：
- HOSTCFLAGS 的 hostinclude 是 macOS 宿主借来的 glibc 头文件目录（不是内核配置的一部分）。Linux 主机上不需要它。
- KBUILD_MODPOST_WARN=1 因为只编这 6 个对象，没有整套 vmlinux；modpost 对缺失符号只能警告。模块 .ko 里 depends= 的元数据受此影响；load_kmods.sh 的 nf_socket_* -> nf_tproxy_* -> xt_socket -> xt_TPROXY 顺序保证依赖已就绪（这些模块不依赖 modpost 生成的 depends 字段）。
- 没有 KCFLAGS 之类的额外定义。structcheck 的编译才会加 KCFLAGS，不属于最终模块。
- 6 个 .ko 均为 aarch64 ELF relocatable、license=GPL、vermagic 为 "6.6.47 SMP preempt mod_unload aarch64"，带 DWARF 未 strip。所以体积较大。

## 编译 xtables 用户态插件（复现）

工具用同一套 aarch64-none-elf-gcc，以及 musl 1.2.5 生成的少量头、Debian linux-libc-dev 6.1.195-1 的 arm64 内核 UAPI 头。编译目录 iptables-1.6.2。iptables 上游源码未改。

关键注意点（踩过的坑）：
1. 不用跑 iptables 的 configure。手动提供 include/xtables-version.h，内容为：
   ```c
   #define XTABLES_VERSION "libxtables.so.12"
   #define XTABLES_VERSION_CODE 12
   ```
2. musl 头一次性生成：
   ```sh
   cd musl-1.2.5
   make obj/include/bits/alltypes.h obj/include/bits/syscall.h
   ```
3. 必须分两步：先 -c 得到 .o，再用 aarch64-none-elf-gcc -nostdlib -shared 链接。直接 -shared 会带 newlib crt，.so 会多出 __libc_init_array、main、atexit 之类未定义符号，加载器解不开。最终两个 .so 只依赖 libxtables 运行时提供的符号：
   - libxt_TPROXY.so: ntohs, printf, puts, xtables_ip6addr_to_numeric, xtables_ipaddr_to_numeric, xtables_option_parse, xtables_register_targets
   - libxt_socket.so: printf, puts, xtables_option_parse, xtables_register_matches
   它们没有 DT_NEEDED；由 iptables/libxtables 进程 dlopen 后解符号。
4. 编译命令的结构（CFLAGS 需要 -O2 -fPIC -DPIC，以及用来展开扩展的 ARRAY_SIZE 宏）：
   ```sh
   GCCINC=$(aarch64-none-elf-gcc -print-file-name=include)
   CFLAGS="-nostdinc -isystem $GCCINC \
     -isystem $MUSL/obj/include -isystem $MUSL/include \
     -isystem $MUSL/arch/aarch64 -isystem $MUSL/arch/generic \
     -isystem $DEBHDR/usr/include -isystem $DEBHDR/usr/include/aarch64-linux-gnu \
     -Iinclude -I. -O2 -fPIC -DPIC '-DARRAY_SIZE(a)=(sizeof(a)/sizeof((a)[0]))'"
   aarch64-none-elf-gcc $CFLAGS -D_INIT=libxt_TPROXY_init \
     -c extensions/libxt_TPROXY.c -o build-plugins/libxt_TPROXY.o
   aarch64-none-elf-gcc -nostdlib -shared -o build-plugins/libxt_TPROXY.so \
     build-plugins/libxt_TPROXY.o
   # libxt_socket 同样处理，把 TPROXY 换成 socket
   ```
   DEBHDR 是解包 linux-libc-dev 的 usr 目录所在的目录（里面是 include/）。编译中只有 __ALIGN_KERNEL redefined 警告。
5. ELF 的 .comment 是 Arm GNU Toolchain 13.3.Rel1 13.3.1 20240614；有 8 字节 .init_array，用于构造函数注册 target/match。

两个 .so 安装时复制到路由器 iptables 的 XTABLES_LIBDIR（包里有现成的；见根目录 README.md）。根 README 的 make_xtables_dir.sh 负责在路由器上给系统原有 iptables 扩展补符号链接，避免把 XTABLES_LIBDIR 指向一个只有两个文件的目录而丢其他扩展。

## 上游补丁说明

source/upstream/ 保存了两个原始补丁与单独截出来的 skbuff.h 片段（后缀 .hunk）。两个原始补丁来自 qosmio/openwrt-ipq 的 24.10-nss 分支，commit 见上。它们针对的是另一份源码树；我们只用其中对 include/linux/skbuff.h 的 bitfield 改动，并手工整理进 skbuff.h.patch（因此 skbuff.h.patch 的上下文是 6.6.47 原生头，不是上游补丁原文）。不要直接把 0981/0603 整份 apply 到 6.6.47。

## 许可

- Linux 内核及内核模块：GPL-2.0（根目录 LICENSE）。
- iptables 及两个用户态插件：GPL-2.0（source/COPYING.iptables）。
- 对应的内核源码 = Linux v6.6.47 原版 + 本包 skbuff.h.patch + config.build；对应的 iptables 源码 = iptables 1.6.2 原版 + 本目录记录的版本头/编译选项。原始 tar 可从上面地址获得并核对哈希。

本包由一次真实设备实测总结而来，不是小米或上游官方支持。涉及硬件可变数据的序列号、MAC、密码和备份均未包含在发布包内。
