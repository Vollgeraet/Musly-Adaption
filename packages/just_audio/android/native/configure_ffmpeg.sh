#!/bin/bash
# $1 = arm64 | host
DEC="aac aac_latm ac3 eac3 alac als amrnb amrwb ape atrac1 atrac3 atrac3al atrac3p atrac3pal atrac9 cook dca dolby_e dsd_lsbf dsd_lsbf_planar dsd_msbf dsd_msbf_planar dst flac g723_1 g729 gsm gsm_ms mace3 mace6 mlp truehd mp1float mp2float mp3float mpc7 mpc8 nellymoser opus qcelp qdm2 ra_144 ra_288 ralf shorten sipr sonic tak truespeech tta twinvq vorbis wavpack wmalossless wmapro wmav1 wmav2 wmavoice xma1 xma2 pcm_* adpcm_*"
DEM="aa aac aax ac3 adx aea aiff amr amrnb amrwb ape asf ast au avi caf dff iff dsf dts dtshd eac3 flac flv gsm live_flv loas matroska mlp mov mp3 mpc mpc8 mpegps mpegts mmf nut ogg oma pcm_* qcp rm shorten sox tak truehd tta voc w64 wav wsd wv xa xwma rso sbg vqf"
PAR="aac aac_latm ac3 amr cook dca dolby_e flac g723_1 g729 gsm mlp mpegaudio opus sipr tak vorbis xma"
A="--disable-everything --disable-programs --disable-doc --disable-avdevice --disable-avfilter --disable-swscale --disable-postproc --disable-network --disable-autodetect --disable-debug --disable-encoders --disable-muxers --disable-protocols --disable-hwaccels --disable-bsfs --enable-swresample --enable-pic --enable-static --disable-shared --enable-small=no"
A="${A/--enable-small=no/}"
for d in $DEC; do A="$A --enable-decoder=$d"; done
for d in $DEM; do A="$A --enable-demuxer=$d"; done
for d in $PAR; do A="$A --enable-parser=$d"; done
if [ "$1" = arm64 ]; then
  S=/tmp/ndk/sys
  X="--target=aarch64-linux-android24"
  exec /tmp/ffsrc/configure $A --enable-cross-compile --target-os=android --arch=aarch64 --cpu=armv8-a \
   --cc="clang $X" --cxx="clang++ $X" --as="clang $X" --ld=/tmp/ndk/ldwrap.sh --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --strip=llvm-strip \
   --extra-cflags="-nostdlibinc -isystem $S/include -O2 -ffunction-sections -fdata-sections -mno-outline-atomics -fstack-protector-strong" 
else exec /tmp/ffsrc/configure $A --extra-cflags="-ffunction-sections -fdata-sections"; fi
