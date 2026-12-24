#!/bin/bash
set -e
P=${1:?Pfad zu packages/just_audio/android}; JH=${JAVA_HOME:?}; W="-Wall -Wextra -Wno-unused-parameter -Wno-sign-compare -O2 -fPIC -ffunction-sections -fdata-sections -I$JH/include -I$JH/include/linux"
cd /tmp/ndk
L="libavformat/libavformat.a libavcodec/libavcodec.a libswresample/libswresample.a libavutil/libavutil.a"
gcc $W -I/tmp/ffsrc -Ib_host -c $P/native/musly_decoder.c -o host.o
(cd b_host && gcc -shared -Wl,-Bsymbolic -Wl,--gc-sections -Wl,--version-script=$P/native/exports.map ../host.o $L -lm -lpthread -o ../libmusly_decoder.so)
clang --target=aarch64-linux-android24 -nostdlibinc -isystem sys/include $W -mno-outline-atomics -fstack-protector-strong -I/tmp/ffsrc -Ib_arm -c $P/native/musly_decoder.c -o arm.o
mkdir -p $P/src/main/jniLibs/arm64-v8a
(cd b_arm && ld.lld -shared -m aarch64linux -Bsymbolic --gc-sections -z max-page-size=16384 -z common-page-size=16384 -z defs -z relro -z now -z noexecstack --build-id=sha1 --hash-style=both -s -soname libmusly_decoder.so --version-script=$P/native/exports.map -L /tmp/ndk/sys/lib ../arm.o $L -lm -lc -o $P/src/main/jniLibs/arm64-v8a/libmusly_decoder.so)
ls -la $P/src/main/jniLibs/arm64-v8a libmusly_decoder.so
