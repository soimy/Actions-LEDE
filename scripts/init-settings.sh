#!/bin/bash

# 默认 LAN 地址为 192.168.0.1，兼容不同源码目录。
for generator in package/base-files/{files,luci,luci2}/bin/config_generate; do
  [ ! -f "$generator" ] || sed -i 's/192\.168\.1\.1/192.168.0.1/g' "$generator"
done

# 给config下的文件增加权限
chmod 644 files/etc/config/*

#更改design主题为白色
# sed -i 's/dark/light/g' feeds/luci/applications/luci-app-design-config/root/etc/config/design

echo "init-settings executed successfully!"
