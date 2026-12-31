# rp09_tproxy v1.0.0

小米 BE7200 Pro（型号代码 RP09）的 xt_TPROXY 补丁包：6 个内核模块 + 2 个 iptables 扩展。

**适用环境：小米 BE7200 Pro（RP09）｜固件 1.0.36｜固件：1.0.44 ｜ Linux 6.6.47 aarch64｜iptables 1.6.2**

本包已经过 @orangeyoo(https://github.com/orangeyoo/Wiro-Xiaomi-Router-iStoreOS-OpenWrt-WiFi7/commits?author=orangeyoo) 实机验证测试通过1.0.36，1.0.44与 BE10000 Pro 1.1.7皆能正常使用并稳定运行。

> **非官方** 本包按实际设备的 ABI 编译，不修改内核镜像。
>
> 本包不含任何 SSH 解锁工具。使用它不要求禁用系统防火墙；只读查看规则时用 `XTABLES_LIBDIR` 指向下面的目录即可。

发布及验证日期：2026-12-25。完整的测试记录见 `docs/TEST-REPORT.md。

## 包里有什么

```text
rp09_tproxy/
├── README.md                        本文件
├── LICENSE                          GPL-2.0 许可全文
├── LICENSE.Linux-syscall-note       Linux 系统调用例外
├── SHA256SUMS                       文件校验和
├── kmods/
│   ├── nf_socket_ipv4.ko
│   ├── nf_socket_ipv6.ko
│   ├── nf_tproxy_ipv4.ko
│   ├── nf_tproxy_ipv6.ko
│   ├── xt_socket.ko
│   └── xt_TPROXY.ko
├── xtables/
│   ├── libxt_TPROXY.so
│   └── libxt_socket.so
├── load_kmods.sh                   幂等加载脚本（开机 include 调用）
├── scripts/
│   └── make_xtables_dir.sh          给 XTABLES_LIBDIR 目录补齐系统自带扩展的符号链接
├── source/                          复现用资料（不是运行必需）
│   ├── README.md                    来源、哈希、构建说明
│   ├── skbuff.h.patch               唯一改动的内核源文件
│   ├── config.device                设备原始 /proc/config.gz 保存的配置
│   ├── config.build                 实际用于编译的 .config
│   ├── structcheck.c                sizeof / offset 检查用的小模块源码
│   └── upstream/                    QCA 上游补丁参考
└── docs/
    ├── RELEASE-ARTICLE.md           发布文章
    └── TEST-REPORT.md               测试记录（包括未验证项）
```

## 安装

以下命令在路由器上运行。假设你把发布包上传到了 `/tmp/`。**换固件、换型号不要继续。**

### 1. 解包

```sh
cd /data
tar -xzf /tmp/rp09-tproxy-k6.6.47-fw1.0.36-v1.0.0.tar.gz
cd /data/rp09_tproxy
```

解包后路径应为 `/data/rp09_tproxy/`。如果已经有旧目录，先自行备份。

### 2. 生成 XTABLES_LIBDIR

路由器系统自带的 `/usr/lib/iptables` 在只读 squashfs 里。这个脚本会在 `/data/rp09_tproxy/xtables/` 里为系统原有扩展补符号链接，同时保留包里的两个新插件：

```sh
sh /data/rp09_tproxy/scripts/make_xtables_dir.sh
```

### 3. 立即加载一次模块并检查

```sh
sh /data/rp09_tproxy/load_kmods.sh
cat /data/rp09_tproxy/load.log
grep -E '^(xt_TPROXY|xt_socket|nf_socket_ipv4|nf_socket_ipv6|nf_tproxy_ipv4|nf_tproxy_ipv6) ' /proc/modules
```

应能看到 6 个模块。`load_kmods.sh` 会先检查 `/proc/modules`，已加载的就跳过；加载顺序固定。若失败，脚本会写 `ERROR ...` 到 `load.log` 并以 0 退出，避免影响 firewall 初始化（此时请看 log）。

### 4. 开机自动加载（UCI firewall include）

```sh
uci -q delete firewall.rp09_tproxy
uci set firewall.rp09_tproxy=include
uci set firewall.rp09_tproxy.type='script'
uci set firewall.rp09_tproxy.path='/data/rp09_tproxy/load_kmods.sh'
uci set firewall.rp09_tproxy.enabled='1'
uci set firewall.rp09_tproxy.reload='1'
uci set firewall.rp09_tproxy.family='any'
uci reorder firewall.rp09_tproxy=0
uci commit firewall
```

这一节只执行加载模块的脚本，**不添加或移动任何防火墙/NAT 规则**。放在 `firewall` 的最前面是为了让模块先于代理软件自己的规则就绪。

### 5. 给代理软件的 iptables 提供 XTABLES_LIBDIR

本机验证了 ShellCrash 和 Wiro-OpenClash 两条链。不用某个软件就跳过对应步骤。

**ShellCrash**：在它读取的 `/data/other_vol/ShellCrash/configs/command.env` 里加一行（只加一次）：

```sh
grep -q '^export XTABLES_LIBDIR=/data/rp09_tproxy/xtables$' /data/other_vol/ShellCrash/configs/command.env || \
  echo 'export XTABLES_LIBDIR=/data/rp09_tproxy/xtables' >> /data/other_vol/ShellCrash/configs/command.env
```

**Wiro-OpenClash**：它的 iptables 包装器已经把自己的库目录固定为 `/host/data/other/wiro/test-hostipt/iptables-host16`（宿主路径是 `/data/other/wiro/test-hostipt/iptables-host16`）。把两个扩展复制进去：

```sh
cp /data/rp09_tproxy/xtables/libxt_TPROXY.so \
   /data/rp09_tproxy/xtables/libxt_socket.so \
   /data/other/wiro/test-hostipt/iptables-host16/
```

其它 OpenClash 安装方式请先看它调用 iptables 时的 `XTABLES_LIBDIR`，把两个 .so 放到该目录；不是 Wiro 这套目录结构时不要照抄路径。

做手工检查时，终端里也要先：

```sh
export XTABLES_LIBDIR=/data/rp09_tproxy/xtables
```

如果没有 export，iptables 可能报 `Can't find library for target TPROXY`，`-L` 里也会把 TPROXY 显示成 unknown target data；这不是模块故障。

### 6. 重启验证

重启后：

```sh
tail -n 3 /data/rp09_tproxy/load.log
grep -c TPROXY /proc/net/ip_tables_targets
grep -E '^(xt_TPROXY|xt_socket|nf_socket_ipv4|nf_socket_ipv6|nf_tproxy_ipv4|nf_tproxy_ipv6) ' /proc/modules
```

`load.log` 中每次开机应新增一行 `OK loaded all 6 ...`。随后启动代理，在它的 TPROXY 模式下看 mangle 规则计数器是否增长，以及联网是否正常。用 ShellCrash 时：`iptables -t mangle -S | grep TPROXY`，确认有 `--on-port` / `--tproxy-mark`，并用 `iptables -t mangle -L -v -n` 看计数。

## 这个包为什么不是“下载即用”的通用模块

上游 6.6.47 的 `struct sk_buff` 在普通配置下是 224 字节；这台 RP09 1.0.36 的内核是 **232 字节**。差的 4 字节在 `sk_buff` 的 headers 尾部。只按主线头文件编出的 6 个模块可以成功 insmod、iptables 语法也能过，但真实流量一进入 TPROXY 路径就触发 HLOS Panic 并重启。

修复方法是在 `include/linux/skbuff.h` 的 `mac_header` 后加一个 4 字节的占位字段，命名 `__vendor_skb_field`（这个名字是按偏移量取的，真实厂商字段名未知），同时纳入两个 QCA 上游补丁中的 `sk_buff` 位域改动。修改后 `sizeof(struct sk_buff)==232`，抽查的 `tail/end/head/data/truesize/users/extensions` 偏移与 vmlinux 反汇编一致。唯一改动的内核源文件就是 `include/linux/skbuff.h`，完整 diff 在 `source/skbuff.h.patch`。

这也意味着：除非你的固件与内核与上面完全一样，不要加载这些模块。**没有 CONFIG_MODVERSIONS 的 CRC 检查可以帮你拦住 ABI 不匹配。**

## 验证范围与限制

已确认：

- 6 个模块可按顺序加载/卸载；两个 xtables 扩展能加载；
- IPv4 TCP TPROXY 真实往返成功；OpenClash、ShellCrash 的 TPROXY 模式都有计数增长与成功联网；
- 写入 UCI firewall include 后，重启后 6 个模块自动加载；ShellCrash 随后 TPROXY 正常；
- 测试过程中无 panic。

未确认或未做：UDP 真实流量（规则建立了，测试时计数器为 0）、IPv6 真实流量、`xt_socket` 的透明 socket 功能、长时间稳定性和高负载、多客户端、其它固件版本。详见 `docs/TEST-REPORT.md` 的“未验证/不要外推”一节。

## 卸载

```sh
uci -q delete firewall.rp09_tproxy
uci commit firewall
# 从 ShellCrash 的 command.env 删掉那行 export XTABLES_LIBDIR=...
# 从 Wiro-OpenClash 的 iptables-host16 目录删掉两个 libxt_*.so
rm -rf /data/rp09_tproxy
reboot
```

已加载的模块在重启前仍在内存里；重启后配置不再引用它们即可。不要在校验不通过的设备上“先试一下”。

## 许可与对应源码

内核模块和 xtables 插件按 **GPL-2.0** 提供。Linux 部分的对应源码是 Linux v6.6.47 + 本包的 `source/skbuff.h.patch` + `source/config.build`；iptables 部分是 iptables 1.6.2 的未修改源码。版本、下载地址、SHA-256 和复现命令见 `source/README.md`。`source/COPYING.iptables` 是 iptables 的 GPL-2.0 文本。

两个 QCA 上游补丁来自 [qosmio/openwrt-ipq](https://github.com/qosmio/openwrt-ipq) 的 `24.10-nss` 分支（commit `2a9a39243cf39a053b25286826be711505605029`），只用于追溯 `sk_buff` 位域的来源；它们不是本包的唯一改动，详见 source/README.md。

## 快速检查

```sh
# 适用版本
uname -r                    # 6.6.47
iptables --version          # iptables v1.6.2
# 核心证据
grep TPROXY /proc/net/ip_tables_targets
export XTABLES_LIBDIR=/data/rp09_tproxy/xtables
iptables -t mangle -S | grep TPROXY
```

如果你在别的固件上读到 224 字节的结论，或者 iptables 是别的版本，先停下来。这个包是一次实测的产物，不是通用解决方案。

参考与致谢：Linux v6.6.47、iptables 1.6.2、qosmio/openwrt-ipq（24.10-nss，commit 2a9a39243cf39a053b25286826be711505605029）。本包不包含小米官方源码。


@fantasy8080 太硬核了！反汇编定位 `struct sk_buff` 那 4 字节偏移并打通 `xt_TPROXY` 的工作量非常扎实，非常感谢开源贡献！

我们已在刚刚发布的 **[v1.1.1](https://github.com/orangeyoo/Wiro-Xiaomi-Router-iStoreOS-OpenWrt-WiFi7/releases/tag/v1.1.1)** 中正式集成了你的 [`rp09-tproxy`](https://github.com/fantasy8080/rp09-tproxy)（GPL-2.0，已在 `ATTRIBUTION.md` 与 Release Notes 中完整署名致谢），并顺手把手头所有原厂固件解包做了底层 ABI 核验，同步分享一个好消息给你：

1. **BE7200 Pro (`RP09`) `1.0.44` 与 `1.0.36` 内核代码 100% 逐字节一致**：解包比对两个固件的 14.74 MB 未压缩 `vmlinux`，除 Jenkins 主机名、编译时间戳与 20 字节 GNU Build-ID 共 96 字节外，全部指令段、`IKCONFIG`、`sk_buff` 布局及 `usr/sbin/xtables-multi` 完全相同，因此 `1.0.44` 也可以 100% 安全共用这套模块。
2. **BE10000 Pro (`RP04`) `1.1.7` (`Linux 6.6.47`) 同样 ABI 匹配**：同为 `6.6.47` + `OpenWrt GCC 13.3.0` + 逐字节一致的 `xtables-multi`，`IKCONFIG` 仅差 22 行 NVMe/USB 开关、0 项网络/SKB/并发差异，`sizeof(sk_buff)=232` / `data=208` 机器码特征一致。
3. **严格三重门控**：`wiro-ctl` 启动时仅对 `RP09:1.0.36:6.6.47`、`RP09:1.0.44:6.6.47`、`RP04:1.1.7:6.6.47` 自动加载 6 个 `.ko` 并通过 `wiro-iptables-wrap` 透明挂载 `libxt_TPROXY.so` / `libxt_socket.so`；BE6500 Pro (`RD08` `5.4.213`) / BE10000 / BE7000 及其他未核验固件自动安全跳过，绝不误加载；同时也兼容用户自放 `/data/rp09_tproxy`。

再次感谢你的深度排障和开源模块！
