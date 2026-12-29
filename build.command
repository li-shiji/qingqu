#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
cache="$PWD/.build/ModuleCache"
target="$(uname -m)-apple-macosx14.0"
opts=(-swift-version 5 -target "$target" -module-cache-path "$cache")
stage="$(mktemp -d "$PWD/.build/app.XXXXXXXX")"
app="$stage/轻取.app"
bin="$app/Contents/MacOS/Qingqu"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
echo "正在编译轻取…"
swiftc "$opts[@]" -Osize -whole-module-optimization -Xlinker -dead_strip Sources/*.swift -o "$bin"
strip -x -S "$bin"
swiftc "$opts[@]" Sources/Brand.swift Tests/Render.swift -o "$stage/draw-icon"
"$stage/draw-icon" "$stage/Qingqu.iconset" --icon
iconutil -c icns "$stage/Qingqu.iconset" -o "$app/Contents/Resources/Qingqu.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/轻取.zip"
if [[ -e 轻取.app ]]; then
    if [[ ! -f 轻取.app/Contents/Info.plist || "$(plutil -extract CFBundleIdentifier raw -o - 轻取.app/Contents/Info.plist)" != local.qingqu.mac ]]; then
        echo "同名应用已存在。编译结果保存在 $app"
        exit 1
    fi
    mv 轻取.app "$stage/previous.app"
fi
mv "$app" ./轻取.app
mv "$stage/轻取.zip" ./轻取.zip
echo "已生成 $PWD/轻取.app"
du -sh 轻取.app 轻取.zip
