#!/bin/bash
# Make disposable test data locally. Never package synthesized voices.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local
fixture() {
    say -v "$2" -r "$3" -o ".local/$1.aiff" "$4"
    afconvert -f WAVE -d LEI16@48000 -c 1 ".local/$1.aiff" ".local/$1.wav"
}
fixture zh Tingting 185 '你好，请问明天下午三点可以开会吗？'
fixture en Samantha 175 'Can we meet at three tomorrow afternoon?'
fixture de Anna 175 'Können wir uns morgen um drei Uhr treffen?'
fixture mixed Tingting 225 '小明，我不是说星期五。[[slnc 800]] 下午两点半，咱们用 WeChat 聊，好吗？'
