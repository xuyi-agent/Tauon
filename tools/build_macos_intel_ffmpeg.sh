#!/usr/bin/env bash
set -euo pipefail

# Build a compact, self-contained, audio-only x86_64 FFmpeg binary targeting
# MACOSX_DEPLOYMENT_TARGET (default 13.0) with zero external video/media dylibs.
#
# Usage:
#   bash tools/build_macos_intel_ffmpeg.sh <output_dir>

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <output_dir>" >&2
  exit 1
fi

OUT_DIR="$1"
DEPLOY_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
FFMPEG_VERSION="7.1.1"
WORK_DIR="${TMPDIR:-/tmp}/tauon-ffmpeg-build-$$"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$WORK_DIR" "$OUT_DIR"

echo "==> Downloading FFmpeg ${FFMPEG_VERSION}"
curl -fsSL --retry 3 -o "$WORK_DIR/ffmpeg.tar.xz" \
  "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz"
mkdir -p "$WORK_DIR/src"
tar --strip-components=1 -xf "$WORK_DIR/ffmpeg.tar.xz" -C "$WORK_DIR/src"

export MACOSX_DEPLOYMENT_TARGET="$DEPLOY_TARGET"
# Clear conda/Homebrew compiler/linker paths so FFmpeg links strictly against macOS system libs.
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS PKG_CONFIG_PATH CMAKE_PREFIX_PATH LIBRARY_PATH CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH

SDK_PATH="$(xcrun --show-sdk-path)"
ARCH_FLAGS="-arch x86_64 -mmacosx-version-min=${DEPLOY_TARGET} -isysroot ${SDK_PATH}"

echo "==> Configuring audio-only static FFmpeg (x86_64, macOS ${DEPLOY_TARGET}+)"
(
  cd "$WORK_DIR/src"
  ./configure \
    --prefix="$WORK_DIR/install" \
    --arch=x86_64 \
    --target-os=darwin \
    --cc="/usr/bin/clang" \
    --pkg-config=false \
    --extra-cflags="${ARCH_FLAGS}" \
    --extra-ldflags="${ARCH_FLAGS}" \
    --enable-static \
    --disable-shared \
    --enable-small \
    --disable-debug \
    --disable-doc \
    --disable-ffplay \
    --disable-ffprobe \
    --disable-autodetect \
    --enable-zlib \
    --enable-securetransport \
    --disable-everything \
    --enable-decoder=aac,aac_latm,ac3,alac,als,amrnb,amrwb,ape,atrac1,atrac3,atrac3al,atrac3p,atrac3pal,cook,dca,dsd_lsbf,dsd_lsbf_planar,dsd_msbf,dsd_msbf_planar,eac3,flac,g722,gsm,gsm_ms,mlp,mp1,mp1float,mp2,mp2float,mp3,mp3float,mp3adu,mp3adufloat,mp3on4,mp3on4float,mpc7,mpc8,opus,pcm_alaw,pcm_bluray,pcm_dvd,pcm_f16le,pcm_f24le,pcm_f32be,pcm_f32le,pcm_f64be,pcm_f64le,pcm_mulaw,pcm_s8,pcm_s8_planar,pcm_s16be,pcm_s16be_planar,pcm_s16le,pcm_s16le_planar,pcm_s24be,pcm_s24daud,pcm_s24le,pcm_s24le_planar,pcm_s32be,pcm_s32le,pcm_s32le_planar,pcm_u8,pcm_u16be,pcm_u16le,pcm_u24be,pcm_u24le,pcm_u32be,pcm_u32le,ra_144,ra_288,ralf,shorten,sipr,speex,tak,truehd,tta,vorbis,wavpack,wmalossless,wmapro,wmav1,wmav2,wmavoice,mjpeg,png \
    --enable-encoder=pcm_f32le,pcm_s16le,pcm_s24le,pcm_s32le,flac,alac,aac,opus,vorbis,mp2,wavpack,mjpeg,png \
    --enable-demuxer=aac,ac3,aiff,amr,ape,asf,au,caf,concat,data,dsf,dts,dtshd,eac3,ffmetadata,flac,flv,hls,iff,image2,matroska,mlp,mov,mp3,mpc,mpc8,mpegps,mpegts,ogg,oma,pcm_f32le,pcm_s16le,pcm_s24le,pcm_s32le,rm,shorten,tak,truehd,tta,wav,wv \
    --enable-muxer=adts,aiff,caf,ffmetadata,flac,ipod,matroska,mp3,mp4,null,ogg,opus,pcm_f32le,pcm_s16le,pcm_s24le,pcm_s32le,wav \
    --enable-parser=aac,aac_latm,ac3,dca,flac,mpegaudio,opus,tak,vorbis \
    --enable-bsf=aac_adtstoasc,extract_extradata \
    --enable-filter=abuffer,abuffersink,aformat,anull,anullsink,anullsrc,apad,aresample,asetnsamples,asetpts,asetrate,astats,atrim,channelmap,channelsplit,ebur128,loudnorm,pan,silencedetect,volume \
    --enable-protocol=concat,crypto,data,file,hls,http,httpproxy,https,pipe,tcp,tls,udp
  make -j "$JOBS" ffmpeg
  strip -x ffmpeg
  cp ffmpeg "$OUT_DIR/ffmpeg"
)

chmod +x "$OUT_DIR/ffmpeg"
echo "==> Built minimal audio-only FFmpeg:"
ls -lh "$OUT_DIR/ffmpeg"
otool -L "$OUT_DIR/ffmpeg"
if otool -L "$OUT_DIR/ffmpeg" | tail -n +2 | grep -qvE '^\s+(/System/Library/|/usr/lib/)'; then
  echo "ERROR: FFmpeg linked a non-system dylib!" >&2
  exit 1
fi
"$OUT_DIR/ffmpeg" -version | head -n 3
