#!/bin/zsh
# 审计应用包中每个 Mach-O 的全部架构，命中网络调用时退出 1。
set -euo pipefail

if [[ $# -ne 1 || ! -f "$1/Contents/Info.plist" ]]; then
    echo "用法：$0 <Release .app>" >&2
    exit 2
fi

app=${1:A}
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
main="$app/Contents/MacOS/$executable"
if [[ ! -f "$main" ]]; then
    echo "找不到应用主程序：$main" >&2
    exit 2
fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
find "$app/Contents" -type f -print0 > "$stage/files"

# 同时检查 dyld 绑定项、直接链接、Objective-C 方法名和可静态识别的动态解析名称。
apis='URLSession|NSURLConnection|NSURLDownload|NSURLProtocol|NSNetService|CFHTTP|CFURLAccess|CFNet|CFHost|CFSocket|CF(Read|Write)StreamCreate.*(HTTPRequest|FTPURL)|CFStreamCreatePairWithSocket|(^|[^[:alnum:]_])(nw_|ne_session_|curl_|SSLConnect|SSLHandshake|SSLWrite|SSLRead|DNSService|res_9_|SCNetworkReachability)|^0x[[:xdigit:]]+ "(dataTask|downloadTask|uploadTask|webSocketTask|connectionWithRequest|sendSynchronousRequest|sendAsynchronousRequest)'
posix='[[:space:]]_?(accept|accept4|bind|connect|connectx|disconnectx|freeaddrinfo|getaddrinfo|gethostby(addr|name)(2)?|getnameinfo|getpeername|getsockname|getsockopt|listen|recv|recvfrom|recvmsg|send|sendmsg|sendto|setsockopt|shutdown|socket)([$][[:alnum:]_]+)?([[:space:]]|$)'
frameworks='/(CFNetwork|Network|NetworkExtension|WebKit)\.framework/|/(lib(curl|network|dns_services|ssl)[^/ ]*)\.dylib'

audit_result=0
main_audited=0
count=0
while IFS= read -r -d '' binary; do
    description=$(file -b "$binary")
    [[ "$description" == *Mach-O* ]] || continue
    ((count += 1))
    if [[ "$binary" == "$main" ]]; then
        main_audited=1
    fi

    xcrun dyld_info -imports -linked_dylibs -section __TEXT __objc_methname -dlopens -dlsyms \
        "$binary" > "$stage/metadata"
    if sed '/ \[[^]]*\]:$/d' "$stage/metadata" | grep -Ei "$apis|$posix|$frameworks" > "$stage/hits"; then
        echo "发现联网符号或框架：${binary#$app/}" >&2
        cat "$stage/hits" >&2
        audit_result=1
    else
        grep_status=$?
        if [[ "$grep_status" -ne 1 ]]; then
            exit "$grep_status"
        fi
        echo "通过：${binary#$app/}"
    fi
done < "$stage/files"

if [[ "$main_audited" -ne 1 ]]; then
    echo "应用主程序未纳入 Mach-O 审计：$main" >&2
    exit 2
fi
echo "已审计 $count 个 Mach-O 文件。"
exit "$audit_result"
