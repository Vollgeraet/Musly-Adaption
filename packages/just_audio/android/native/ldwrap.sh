#!/bin/bash
# Ersetzt den Linker-Aufruf ueber clang: kein crt, nur die Android-Bibliotheken.
a=(); o=a.out
for x in "$@"; do case "$x" in -Wl,*) IFS=, read -ra p <<<"${x#-Wl,}"; a+=("${p[@]}");; -target|--target=*|-march=*|-mcpu=*|-f*|-O*|-std=*|-pie|-pthread|-Qunused-arguments|-nostdlib*|-isystem|-lpthread|-lrt|-latomic) ;; *) a+=("$x");; esac; done
exec ld.lld -m aarch64linux -L /tmp/ndk/sys/lib -e main "${a[@]}" -lc -lm -ldl
