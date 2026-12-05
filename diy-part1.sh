#!/bin/bash
# 在 feeds update 之前执行
# git clone --depth=1 https://github.com/jerrykuku/luci-theme-argon.git package/luci-theme-argon
git clone --depth=1 -b master https://github.com/vernesong/OpenClash.git /tmp/OpenClash
mkdir -p package/luci-app-openclash
cp -rf /tmp/OpenClash/luci-app-openclash/* package/luci-app-openclash/
