#!/bin/bash
# diy-part2.sh : feeds install 之后执行
# 运行前请修改下面变量
VPN_DOMAIN="vpn.example.com"
VPN_USER="user1"
VPN_PASS="ChangeMe-Strong-Password"
LAN_IP="192.168.81.1"
VPN_POOL="10.10.10.0/24"

sed -i "s/192.168.1.1/${LAN_IP}/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='OpenWrt'/hostname='OpenWrt-ESXi'/" package/base-files/files/bin/config_generate

# 预置 network 配置 (lan: eth0-2 桥接, wan: eth3)
mkdir -p files/etc/config
cat > files/etc/config/network <<'EOF_NET'
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1'
	option netmask '255.0.0.0'

config globals 'globals'
	option packet_steering '1'

config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'eth0'
	list ports 'eth1'
	list ports 'eth2'

config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '192.168.81.1'
	option netmask '255.255.255.0'
	option ip6assign '60'
	option ip6ifaceid 'random'

config interface 'wan'
	option device 'eth3'
	option proto 'dhcp'

config interface 'wan6'
	option proto 'dhcpv6'
	option device 'eth3'
	option reqaddress 'try'
	option reqprefix 'auto'
EOF_NET

# OpenClash Meta 内核
mkdir -p files/etc/openclash/core
curl -fsSL https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-amd64.tar.gz \
  | tar -xz -C files/etc/openclash/core || true
[ -f files/etc/openclash/core/clash ] && mv files/etc/openclash/core/clash files/etc/openclash/core/clash_meta
chmod +x files/etc/openclash/core/clash_meta 2>/dev/null || true

# swanctl 配置
mkdir -p files/etc/swanctl/conf.d files/etc/swanctl/x509 files/etc/swanctl/x509ca files/etc/swanctl/private
cat > files/etc/swanctl/conf.d/android.conf <<EOF_SWAN
connections {
  android {
    version = 2
    fragmentation = yes
    local_addrs = %any
    pools = vpnpool
    send_cert = always
    dpd_delay = 30s
    proposals = aes256-sha256-modp2048,aes128-sha1-modp1024
    local {
      auth = pubkey
      certs = server.pem
      id = ${VPN_DOMAIN}
    }
    remote {
      auth = eap-mschapv2
      eap_id = %any
    }
    children {
      net {
        local_ts = 0.0.0.0/0
        esp_proposals = aes256-sha256,aes128-sha1
        dpd_action = clear
      }
    }
  }
}
pools {
  vpnpool {
    addrs = ${VPN_POOL}
    dns = ${LAN_IP}
  }
}
secrets {
  eap-${VPN_USER} {
    id = ${VPN_USER}
    secret = "${VPN_PASS}"
  }
}
EOF_SWAN
chmod 600 files/etc/swanctl/conf.d/android.conf

# OpenClash 自定义防火墙脚本
mkdir -p files/etc/openclash/custom
cat > files/etc/openclash/custom/openclash_custom_firewall_rules.sh <<EOF_OCFW
#!/bin/sh
for c in openclash openclash_mangle; do
  nft insert rule inet fw4 \$c ip daddr { 192.168.0.0/16, ${VPN_POOL} } counter return 2>/dev/null
done
nft insert rule inet fw4 openclash_mangle_output udp sport { 500, 4500 } counter return 2>/dev/null
# nft add rule inet fw4 srcnat ip saddr ${VPN_POOL} ip daddr 192.168.81.0/24 masquerade
exit 0
EOF_OCFW
chmod +x files/etc/openclash/custom/openclash_custom_firewall_rules.sh

# 首次开机配置
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99-custom <<EOF_UCI
#!/bin/sh
printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > /etc/sysctl.d/99-bbr.conf

add_rule() {
  uci add firewall rule >/dev/null
  uci set firewall.@rule[-1].name="\$1"
  uci set firewall.@rule[-1].src="\$2"
  [ -n "\$3" ] && uci set firewall.@rule[-1].src_ip="\$3"
  [ -n "\$4" ] && uci set firewall.@rule[-1].dest="\$4"
  [ -n "\$5" ] && uci set firewall.@rule[-1].dest_ip="\$5"
  [ -n "\$6" ] && uci set firewall.@rule[-1].dest_port="\$6"
  uci set firewall.@rule[-1].proto="\$7"
  uci set firewall.@rule[-1].target='ACCEPT'
}
add_rule Allow-IKE        wan ''            ''  ''            '500 4500' udp
add_rule Allow-ESP        wan ''            ''  ''            ''         esp
add_rule VPN-to-Router    wan ${VPN_POOL}   ''  ''            ''         'tcp udp icmp'
add_rule VPN-to-LAN       wan ${VPN_POOL}   lan ''            ''         all
add_rule VPN-to-WAN       wan ${VPN_POOL}   wan ''            ''         all
add_rule LAN-to-VPN       lan ''            wan ${VPN_POOL}   ''         all

for i in 0 1 2 3; do
  [ "\$(uci -q get firewall.@zone[\$i].name)" = wan ] && uci set firewall.@zone[\$i].mtu_fix='1'
done
uci commit firewall

if [ -f /etc/config/openclash ]; then
  uci -q delete openclash.config.lan_ac_black_ips
  uci set openclash.config.lan_ac_mode='0'
  uci set openclash.config.en_mode='fake-ip'
  uci set openclash.config.enable_redirect_dns='1'
  uci set openclash.config.router_self_proxy='0'
  uci commit openclash
fi

/etc/init.d/ipsec enable 2>/dev/null
exit 0
EOF_UCI
chmod +x files/etc/uci-defaults/99-custom
