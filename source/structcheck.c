#include <linux/module.h>
#include <linux/skbuff.h>
#include <linux/netfilter.h>
#include <linux/netfilter/x_tables.h>
#include <net/netfilter/nf_conntrack.h>
#include <net/netfilter/nf_conntrack_expect.h>
#include <net/netfilter/nf_conntrack_ecache.h>
#include <net/netfilter/nf_conntrack_zones.h>
struct nf_conn probe_nf_conn;
struct nf_conntrack_expect probe_expect;
struct sk_buff probe_skb;
struct sk_buff_fclones probe_fclone;
struct nf_hook_state probe_nfhs;
struct xt_action_param probe_xtap;
struct xt_table_info probe_xtti;
static int __init sc_init(void) { return 0; }
static void __exit sc_exit(void) {}
module_init(sc_init); module_exit(sc_exit); MODULE_LICENSE("GPL");