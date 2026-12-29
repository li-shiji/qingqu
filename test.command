#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
base=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/.build/ModuleCache")
core=(Sources/Links.swift Sources/Parser.swift Sources/Network.swift Sources/Transfer.swift)
swiftc "$base[@]" "$core[@]" Sources/WebAssist.swift Sources/Transcript.swift Tests/Checks.swift -o .build/checks
.build/checks
if [[ "${1:-}" == "--speech" ]]; then
    command -v ffmpeg >/dev/null || { echo "制作开发测试样本需要 FFmpeg"; exit 1; }
    tmp="$(mktemp -d "$PWD/.build/voices.XXXXXXXX")"
    /usr/bin/say -v Tingting -o "$tmp/sample.aiff" '大家好，欢迎使用轻取。今天我们测试一下视频下载和语音转写功能。下载完成以后，系统会自动生成逐字稿。'
    ffmpeg -loglevel error -f lavfi -i color=c=navy:s=320x240:d=32:r=6 -i "$tmp/sample.aiff" -c:v libx264 -c:a aac -ar 44100 -ac 2 -shortest -movflags +faststart "$tmp/mandarin.mp4"
    ffmpeg -loglevel error -stream_loop 7 -i "$tmp/mandarin.mp4" -c copy "$tmp/long.mp4"
    ffmpeg -loglevel error -f lavfi -i color=c=black:s=320x240:d=4:r=8 -f lavfi -i anullsrc=sample_rate=44100:channel_layout=stereo -c:v libx264 -c:a aac -shortest "$tmp/silent.mp4"
    ffmpeg -loglevel error -i "$tmp/mandarin.mp4" -an -c:v copy "$tmp/mute.mp4"
    swiftc "$base[@]" "$core[@]" Sources/Transcript.swift Sources/Queue.swift Tests/SpeechCheck.swift -o .build/check-speech
    .build/check-speech "$tmp"
elif (( $# > 0 )); then
    swiftc "$base[@]" "$core[@]" Tests/Probe.swift -o .build/probe-tool
    .build/probe-tool "$@"
fi
