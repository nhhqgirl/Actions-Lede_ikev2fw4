#!/bin/bash
# gen-certs.sh : 生成 CA、服务器证书和安卓导入文件
# 用法: ./gen-certs.sh vpn.example.com [公网IP]
set -euo pipefail
DOMAIN="${1:?用法: $0 域名 [公网IP]}"
PUBIP="${2:-}"
OUT="./vpn-certs"
mkdir -p "$OUT" && cd "$OUT"

SAN="DNS:${DOMAIN}"
[ -n "$PUBIP" ] && SAN="${SAN},IP:${PUBIP}"

# 1. CA (10 年)
openssl genrsa -out ca.key 4096
openssl req -x509 -new -key ca.key -sha256 -days 3650 \
  -subj "/O=HomeVPN/CN=HomeVPN Root CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -out ca.crt

# 2. 服务器证书 (825 天)
openssl genrsa -out server.key 2048
openssl req -new -key server.key -subj "/O=HomeVPN/CN=${DOMAIN}" -out server.csr
cat > server.ext <<EOF
basicConstraints=CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth,1.3.6.1.5.5.8.2.2
subjectAltName=${SAN}
EOF
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days 825 -extfile server.ext -out server.pem

openssl verify -CAfile ca.crt server.pem
openssl x509 -in server.pem -noout -ext subjectAltName,extendedKeyUsage

# 3. 安卓导入文件 (DER 格式 .crt, 安卓设置里选 "CA 证书")
openssl x509 -in ca.crt -outform DER -out android-ca.crt
cp ca.crt android-ca.pem

# 4. 路由器目录结构
mkdir -p router/x509 router/x509ca router/private
cp server.pem router/x509/server.pem
cp ca.crt     router/x509ca/ca.pem
cp server.key router/private/server.key
chmod 600 router/private/server.key

cat <<MSG

完成。上传到路由器:
  scp -r router/x509 router/x509ca router/private root@192.168.81.1:/etc/swanctl/
  ssh root@192.168.81.1 "chmod 600 /etc/swanctl/private/server.key && /etc/init.d/ipsec restart && swanctl --load-all"

安卓: 把 android-ca.crt 传到手机 -> 设置 > 安全 > 加密与凭据 > 安装证书 > CA 证书
VPN : 类型 IKEv2/IPSec MSCHAPv2, 服务器地址=${DOMAIN}, 选择刚导入的 CA, 填用户名和密码
注意: ca.key 请离线保管,不要放到路由器上。
MSG
