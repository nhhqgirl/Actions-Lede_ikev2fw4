#!/bin/bash
# 在 feeds install 之后执行
sed -i 's/192.168.1.1/192.168.81.1/g' package/base-files/files/bin/config_generate
sed -i "s/hostname='OpenWrt'/hostname='OpenWrt-ESXi'/" package/base-files/files/bin/config_generate

# OpenClash Meta 内核
mkdir -p files/etc/openclash/core
curl -fsSL https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-amd64.tar.gz \
  | tar -xz -C files/etc/openclash/core
mv files/etc/openclash/core/clash files/etc/openclash/core/clash_meta 2>/dev/null
chmod +x files/etc/openclash/core/clash_meta

# 首次开机脚本
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99-custom <<'EOF'
#!/bin/sh
uci set network.lan.ipaddr='192.168.81.1'
uci set network.lan.netmask='255.255.255.0'
uci commit network

# BBR
echo "net.core.default_qdisc=fq" >> /etc/sysctl.d/99-bbr.conf
echo "net.ipv4.tcp_congestion_control=bbr" >> /etc/sysctl.d/99-bbr.conf

# fw4: IKEv2 放行
uci add firewall rule
uci set firewall.@rule[-1].name='Allow-IKE'
uci set firewall.@rule[-1].src='wan'
uci set firewall.@rule[-1].proto='udp'
uci set firewall.@rule[-1].dest_port='500 4500'
uci set firewall.@rule[-1].target='ACCEPT'

uci add firewall rule
uci set firewall.@rule[-1].name='Allow-ESP'
uci set firewall.@rule[-1].src='wan'
uci set firewall.@rule[-1].proto='esp'
uci set firewall.@rule[-1].target='ACCEPT'

# VPN 客户端池(10.10.10.0/24) 访问路由器(DNS 等)
uci add firewall rule
uci set firewall.@rule[-1].name='VPN-to-Router'
uci set firewall.@rule[-1].src='wan'
uci set firewall.@rule[-1].src_ip='10.10.10.0/24'
uci set firewall.@rule[-1].proto='tcp udp icmp'
uci set firewall.@rule[-1].target='ACCEPT'

# VPN 客户端访问 LAN
uci add firewall rule
uci set firewall.@rule[-1].name='VPN-to-LAN'
uci set firewall.@rule[-1].src='wan'
uci set firewall.@rule[-1].src_ip='10.10.10.0/24'
uci set firewall.@rule[-1].dest='lan'
uci set firewall.@rule[-1].proto='all'
uci set firewall.@rule[-1].target='ACCEPT'

# VPN 客户端访问外网(wan 出口已有 masq)
uci add firewall rule
uci set firewall.@rule[-1].name='VPN-to-WAN'
uci set firewall.@rule[-1].src='wan'
uci set firewall.@rule[-1].src_ip='10.10.10.0/24'
uci set firewall.@rule[-1].dest='wan'
uci set firewall.@rule[-1].proto='all'
uci set firewall.@rule[-1].target='ACCEPT'

uci set firewall.@zone[1].mtu_fix='1'
uci commit firewall

# OpenClash: VPN 网段不走代理
uci -q delete openclash.config.lan_ac_black_ips
uci add_list openclash.config.lan_ac_black_ips='10.10.10.0/24'
uci set openclash.config.lan_ac_mode='0'
uci set openclash.config.operation_mode='fake-ip'
uci set openclash.config.proxy_mode='rule'
uci set openclash.config.en_mode='fake-ip'
uci set openclash.config.enable_redirect_dns='1'
uci set openclash.config.small_flash_memory='0'
uci commit openclash
exit 0
EOF
chmod +x files/etc/uci-defaults/99-custom
