#!/bin/bash
# 在 Mac 上运行：构建未签名 IPA（Payload/Huobao.app）
set -e
cd "$(dirname "$0")"
xcodebuild -project Huobao.xcodeproj -scheme Huobao -configuration Release \
  -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
APP=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' | head -1)
rm -rf Payload huobao-unsigned.ipa
mkdir Payload
cp -R "$APP" Payload/
zip -qry huobao-unsigned.ipa Payload
echo "已生成 huobao-unsigned.ipa（未签名，不能直接安装，需自签/企业签/TestFlight）"
