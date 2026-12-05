
sed -i "s/192.168.1.1/${LAN_IP}/g" package/base-files/files/bin/config_generate
sed -i "s/hostname='OpenWrt'/hostname='LEDE'/" package/base-files/files/bin/config_generate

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

# DIY script part2 - 编译中配置：下载OpenClash核心/规则文件（编译阶段自动部署）
# 1. 创建OpenClash核心目录（不存在则创建，确保目录结构完整）
[ -d files/etc/openclash/core ] || mkdir -p files/etc/openclash/core
# 2. 定义各类文件下载地址（保留你原地址，适配x86_64架构）
CLASH_META_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/dev/meta/clash-linux-amd64-v1.tar.gz"
COUNTRY_URL="https://raw.githubusercontent.com/alecthw/mmdb_china_ip_list/release/lite/Country.mmdb"
GEOIP_URL="https://raw.githubusercontent.com/Loyalsoldier/v2ray-rules-dat/release/geoip.dat"
GEOSITE_URL="https://raw.githubusercontent.com/Loyalsoldier/v2ray-rules-dat/release/geosite.dat"
# 3. 下载并部署文件（静默下载，适配编译脚本无交互执行）
echo -e "\033[32m开始下载OpenClash Meta核心及规则文件...\033[0m"
wget -qO- $CLASH_META_URL | tar xOz > files/etc/openclash/core/clash_meta
wget -qO- $COUNTRY_URL > files/etc/openclash/Country.mmdb
wget -qO- $GEOIP_URL > files/etc/openclash/GeoIP.dat
wget -qO- $GEOSITE_URL > files/etc/openclash/GeoSite.dat
# 4. 赋予核心文件执行权限（确保OpenClash能正常启动核心）
chmod +x files/etc/openclash/core/clash*
# 5. 下载完成提示（方便编译时查看执行状态）
echo -e "\033[32m✅ OpenClash核心、Country.mmdb、GeoIP.dat、GeoSite.dat 下载部署完成！\033[0m"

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
