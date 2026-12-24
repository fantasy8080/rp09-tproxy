# 小米 BE7200 Pro 补上 xt_TPROXY：一次内核结构体 4 字节的教训

2026-12-25 · Linux 内核 / iptables / 小米路由器

这台小米 BE7200 Pro（型号代码 RP09，固件 1.0.36，内核 6.6.47，aarch64）上，OpenClash 和 ShellCrash 都能跑，TUN 模式也能用。但它们的 TPROXY 模式一直起不来：不是规则不会写，而是内核里根本没有 xt_TPROXY、xt_socket 和 nf_tproxy 这几样东西。

这次把这个缺口补上了。过程不复杂，但中间踩了一个很典型的坑：**模块能 insmod、iptables 规则也能加，不代表内核的 ABI 对得上。** 第一次让流量进 TPROXY，路由器就 HLOS Panic 重启了。最后定位到 struct sk_buff 相差 4 字节，补上后通过实测，也做了重启自动加载。

这个包不是小米官方发布，也不适合别的固件照抄。下面把过程、依据和边界写清楚。

## 缺的到底是哪几样

TPROXY 不是改改 iptables 就完事，它要三块东西一起工作：

1. 内核的 nf_tproxy、nf_socket 和 xt_TPROXY、xt_socket 模块；
2. 用户态的 libxt_TPROXY.so、libxt_socket.so，让 iptables 认识这两个扩展；
3. 代理软件自己的 TPROXY 规则、fwmark 和策略路由。

第三块 OpenClash / ShellCrash 本来就会做。缺的是前两块。设备 /proc/config.gz 里，NF_TPROXY_IPV4、NF_TPROXY_IPV6、XT_TARGET_TPROXY、XT_MATCH_SOCKET、NFT_TPROXY 都没有打开，也没有对应的 .ko。其它地方拿来的 6.6.73 内核模块根本挂不上，vermagic 也不一样。

我以 Linux 6.6.47 主线和设备的 /proc/config.gz 为底，打开六个选项：NETFILTER_XT_TARGET_TPROXY、NETFILTER_XT_MATCH_SOCKET、NF_SOCKET_IPV4、NF_SOCKET_IPV6、NF_TPROXY_IPV4、NF_TPROXY_IPV6，编出 nf_socket_ipv4.ko、nf_socket_ipv6.ko、nf_tproxy_ipv4.ko、nf_tproxy_ipv6.ko、xt_socket.ko、xt_TPROXY.ko。

两个用户态插件来自 iptables 1.6.2 自带的 extensions/libxt_TPROXY.c 和 extensions/libxt_socket.c。iptables 的源文件一个字没改；用同一套 Arm GNU Toolchain 13.3 编成 .so 后，放进 XTABLES_LIBDIR 即可。这里也踩了个小坑：直接加 -shared 链接会把 newlib 的 crt 带进去，.so 里冒出 __libc_init_array、main 之类的未定义符号，加载不了；先 -c 再 -nostdlib -shared 就干净了。

六个模块加载时必须注意顺序：nf_socket_ipv4 → nf_socket_ipv6 → nf_tproxy_ipv4 → nf_tproxy_ipv6 → xt_socket → xt_TPROXY。装好后，iptables 能打印 TPROXY 的 --on-port、--tproxy-mark，规则也能加进去。

## 第一次上机：insmod 成功，第一口流量就 Panic

那天晚上第一次测试。模块全部加载成功，iptables 也接受了规则；一条只匹配单个 LAN 客户端、目的端口 39451 的 TCP TPROXY 规则挂到 mangle PREROUTING，再配一条带 fwmark 的 ip rule 指向 local 路由表。

客户端第一次 connect，路由器就掉了。重连后看 uptime 归零，dmesg 里写着：

```text
ipq_debug: reset_reason : HLOS Panic[0x6]
```

/sys/kernel/debug/reset_reason 是 0x6，panic_on_oops=1。问题不是“模块被内核拒绝”：insmod 是成功的，iptables 也能解析参数。是真正有流量进入模块代码时，内核崩了。

可惜没拿到调用栈。内核没开 pstore，没有 last_kmsg；crash 和 crash_syslog 两个 MTD 分区读出全是 0xFF。只能从“上一条规则 0 包、第一次流量前后就重启”这个时间关系，加上 insmod 成功，判断是运行时 ABI 不匹配。

## 4 字节的真相

接下来从结构体大小入手。

/sys/kernel/slab/skbuff_head_cache/object_size 显示的是 **232**；而在本地，用 6.6.47 源码和相同配置编出的 structcheck 显示 sizeof(struct sk_buff) 是 **224**。差的不是指针、也不是对齐；反汇编设备 vmlinux 后看到，skb_init 传给 kmem_cache_create_usercopy 的 size 是 0xe8，也就是 232。偏移也整体后移了 4 字节：本地 head=192、end=188，设备上是 head=200、end=192；users 本地 212，设备 220。

又排除了几个常见嫌疑人：

- CONFIG_RANDSTRUCT_NONE=y，没有结构体随机化；
- CONFIG_GCC_PLUGINS 没开；
- MODVERSIONS、MODULE_SIG 都没开——所以 insmod 不会用 CRC 帮你发现 ABI 不一致，这也是第一次没有立刻报错的原因；
- 两个来自 QCA 24.10-nss 的 skbuff.h 补丁单独加进去，sizeof 仍是 224；
- nf_conn 248、nf_conntrack_expect 208 等抽查对象都对得上，问题集中在 sk_buff。

最后一招：在 include/linux/skbuff.h 的 mac_header 后、KCOV 前加一个 4 字节字段，让 tail 之后所有成员的偏移整体后移 4。字段要叫什么不知道，就叫 **__vendor_skb_field** 吧。此名只是按偏移推出来的占位名，**不是**小米内部的真实字段名，也没有任何官方文档可查。

我还把 QCA 那两个 skbuff.h 里的 tc_skip_classify_offload / recycler / qdisc 位域并了进去。它们单独不能解释 4 字节，但设备的 sk_buff 布局里确实有对应位置。加了占位字段后，structcheck 给出 sizeof=232，tail=188、end=192、head=200、data=208、truesize=216、users=220、extensions=224，和设备反汇编一致。

然后重编六个 .ko，重传，重新加载。同一条 TPROXY 规则，同一条测试连接——客户端发出 hello-tproxy，收到 TPROXY_TEST_OK，connect 约 0.004 秒；uptime 连续，boot_id 不变，dmesg 无异常。

这次测试还有一个容易踩的坑：第一次 ip rule 的优先级排在 main 表后面，流量还是走默认路由，connect 超时。把 rule 的优先级放到 32766 之前才有用。这跟结构体无关，但配 TPROXY 时值得记住。

## 让它重启后仍然可用

临时能跑之后，做了持久化：

- /data/rp09_tproxy/kmods/ 放六个 .ko；
- /data/rp09_tproxy/xtables/ 放两个 libxt_*.so，并为 /usr/lib/iptables 下原有扩展补符号链接，保证 XTABLES_LIBDIR 指向这里时不会丢其它 iptables 扩展；
- load_kmods.sh 按固定顺序 insmod，已在 /proc/modules 的模块跳过，日志写 load.log；
- 给 /etc/config/firewall 加一个 UCI include，开机时在 firewall 阶段先运行加载脚本。这个 include 只加载模块，**没有添加或移动任何过滤/NAT/TPROXY 规则**；
- ShellCrash：在它读取的 command.env 里加 export XTABLES_LIBDIR=/data/rp09_tproxy/xtables；
- Wiro-OpenClash：把两个 .so 拷进它固定使用的 iptables-host16 目录（这是 Wiro 这套安装的路径）。

验证时用户重启了路由器。boot_id 变了，load.log 新增一行对应新 boot_id 的“OK loaded all 6”，六个模块自动出现；启动 OpenClash 的 TPROXY 模式后，规则计数增长；再换 ShellCrash 的 TProxy 模式，能看到 shellcrash_mark 链里 TPROXY 计数从 800 多包继续涨到 1338 包。两次都没有再触发 panic。

## 验证了什么，没验证什么

确认过的是：6 个模块可以按序加载和卸载；两个 xtables 插件能加载；IPv4 TCP 的 TPROXY 能完成真实往返；OpenClash 与 ShellCrash 的 TPROXY 模式都成功联网并且有规则计数；重启后自动加载链路和 ShellCrash 的 TPROXY 都再次工作。

没有确认的：UDP 真实数据路径（规则存在，但测试时 UDP 计数器都是 0）、IPv6 流量、xt_socket 的透明 socket 功能；以及长时间稳定性、并发、高负载、多客户端。本文只适用于 BE7200 Pro 的 1.0.36 / 6.6.47 / iptables 1.6.2。其它固件，尤其 1.0.44，不要试。**没有 MODVERSIONS 的保护，错误的 sk_buff 布局不会在 insmod 时被拦住，只会等流量进来时崩。**

## 发布包

发布包 rp09-tproxy-k6.6.47-fw1.0.36-v1.0.0 里是 6 个内核模块、2 个 xtables 插件、持久化加载脚本、可选的 UCI 安装步骤，以及 source/ 里的构建配置、唯一的内核头文件补丁和来源哈希。对应的源码是 Linux 6.6.47（唯一改动 include/linux/skbuff.h）和未修改的 iptables 1.6.2，按 GPL-2.0 提供。QCA 的参考补丁来自 qosmio/openwrt-ipq 的 24.10-nss 分支。完整测试记录在 docs/TEST-REPORT.md，安装步骤在根 README.md。

如果只是想复现：从 README 的“安装”一节开始；如果要重新编译，source/README.md 里有完整的哈希、工具链和命令。

最后说句实话：这不是一个可以到处搬运的通用模块。它是一次针对特定固件 ABI 的修补。找到那 4 字节靠的是 vmlinux 反汇编和反复验证，而补上它的代价，就是永远要记得先看清固件版本。

---

参考与致谢：Linux v6.6.47、iptables 1.6.2、[qosmio/openwrt-ipq](https://github.com/qosmio/openwrt-ipq)（24.10-nss，commit 2a9a39243cf39a053b25286826be711505605029）。本包不包含小米官方源码，也不代表小米官方。
