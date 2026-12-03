#!/usr/bin/env bash
set -euo pipefail

# Build the small audio/fingerprinting libraries not packaged on conda-forge
# for osx-64, explicitly targeting Intel (x86_64) and MACOSX_DEPLOYMENT_TARGET.
#
# Usage:
#   bash tools/build_macos_intel_deps.sh <prefix> [stage_dir]

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <prefix> [stage_dir]" >&2
  exit 1
fi

PREFIX="$1"
STAGE_DIR="${2:-}"
DEPLOY_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
WORK_DIR="${TMPDIR:-/tmp}/tauon-macos-deps-$$"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

LIBSAMPLERATE_VERSION="0.2.2"
WAVPACK_VERSION="5.9.0"
GME_VERSION="0.6.5"
LIBOPENMPT_VERSION="0.8.10"
CHROMAPRINT_VERSION="1.6.2"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$WORK_DIR"
if [[ -n "$STAGE_DIR" ]]; then
  rm -rf "$STAGE_DIR"
  mkdir -p "$STAGE_DIR"
fi

export MACOSX_DEPLOYMENT_TARGET="$DEPLOY_TARGET"
export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig"
export CFLAGS="-arch x86_64 -mmacosx-version-min=${DEPLOY_TARGET} -I${PREFIX}/include"
export CXXFLAGS="-arch x86_64 -mmacosx-version-min=${DEPLOY_TARGET} -I${PREFIX}/include"
export LDFLAGS="-arch x86_64 -mmacosx-version-min=${DEPLOY_TARGET} -L${PREFIX}/lib -Wl,-rpath,@loader_path"

COMMON_CMAKE_ARGS=(
  -G Ninja
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="${PREFIX}"
  -DCMAKE_PREFIX_PATH="${PREFIX}"
  -DCMAKE_OSX_ARCHITECTURES=x86_64
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${DEPLOY_TARGET}"
  -DCMAKE_MACOSX_RPATH=ON
  -DCMAKE_INSTALL_NAME_DIR="@rpath"
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  -DBUILD_SHARED_LIBS=ON
)

install_cmake_build() {
  local build_dir="$1"
  cmake --install "$build_dir"
  if [[ -n "$STAGE_DIR" ]]; then
    DESTDIR="$STAGE_DIR" cmake --install "$build_dir"
  fi
}

echo "==> [1/5] Building libsamplerate ${LIBSAMPLERATE_VERSION}"
curl -fsSL --retry 3 -o "$WORK_DIR/libsamplerate.tar.xz" \
  "https://github.com/libsndfile/libsamplerate/releases/download/${LIBSAMPLERATE_VERSION}/libsamplerate-${LIBSAMPLERATE_VERSION}.tar.xz"
mkdir -p "$WORK_DIR/libsamplerate"
tar --strip-components=1 -xf "$WORK_DIR/libsamplerate.tar.xz" -C "$WORK_DIR/libsamplerate"
cmake -S "$WORK_DIR/libsamplerate" -B "$WORK_DIR/libsamplerate-build" \
  "${COMMON_CMAKE_ARGS[@]}" \
  -DBUILD_TESTING=OFF \
  -DLIBSAMPLERATE_EXAMPLES=OFF
cmake --build "$WORK_DIR/libsamplerate-build" -j "$JOBS"
install_cmake_build "$WORK_DIR/libsamplerate-build"

echo "==> [2/5] Building WavPack ${WAVPACK_VERSION}"
curl -fsSL --retry 3 -o "$WORK_DIR/wavpack.tar.xz" \
  "https://github.com/dbry/WavPack/releases/download/${WAVPACK_VERSION}/wavpack-${WAVPACK_VERSION}.tar.xz"
mkdir -p "$WORK_DIR/wavpack"
tar --strip-components=1 -xf "$WORK_DIR/wavpack.tar.xz" -C "$WORK_DIR/wavpack"
cmake -S "$WORK_DIR/wavpack" -B "$WORK_DIR/wavpack-build" \
  "${COMMON_CMAKE_ARGS[@]}" \
  -DWAVPACK_BUILD_PROGRAMS=OFF \
  -DWAVPACK_BUILD_DOCS=OFF \
  -DWAVPACK_BUILD_COOLEDIT_PLUGIN=OFF \
  -DWAVPACK_BUILD_WINAMP_PLUGIN=OFF \
  -DBUILD_TESTING=OFF
cmake --build "$WORK_DIR/wavpack-build" -j "$JOBS"
install_cmake_build "$WORK_DIR/wavpack-build"

echo "==> [3/5] Building game-music-emu (libgme) ${GME_VERSION}"
curl -fsSL --retry 3 -o "$WORK_DIR/gme.tar.gz" \
  "https://github.com/libgme/game-music-emu/archive/refs/tags/${GME_VERSION}.tar.gz"
mkdir -p "$WORK_DIR/gme"
tar --strip-components=1 -xf "$WORK_DIR/gme.tar.gz" -C "$WORK_DIR/gme"
cmake -S "$WORK_DIR/gme" -B "$WORK_DIR/gme-build" \
  "${COMMON_CMAKE_ARGS[@]}" \
  -DBUILD_TESTING=OFF \
  -DGME_BUILD_EXAMPLES=OFF \
  -DGME_BUILD_TESTING=OFF \
  -DGME_BUILD_FRAMEWORK=OFF
cmake --build "$WORK_DIR/gme-build" -j "$JOBS"
install_cmake_build "$WORK_DIR/gme-build"

echo "==> [4/5] Building libopenmpt ${LIBOPENMPT_VERSION}"
curl -fsSL --retry 3 -o "$WORK_DIR/libopenmpt.tar.gz" \
  "https://lib.openmpt.org/files/libopenmpt/src/libopenmpt-${LIBOPENMPT_VERSION}+release.autotools.tar.gz"
mkdir -p "$WORK_DIR/libopenmpt"
tar --strip-components=1 -xf "$WORK_DIR/libopenmpt.tar.gz" -C "$WORK_DIR/libopenmpt"
(
  cd "$WORK_DIR/libopenmpt"
  ./configure \
    --prefix="${PREFIX}" \
    --enable-shared \
    --disable-static \
    --disable-openmpt123 \
    --disable-examples \
    --disable-tests \
    --without-portaudio \
    --without-portaudiocpp \
    --without-sndfile \
    --without-flac
  make -j "$JOBS"
  make install
  if [[ -n "$STAGE_DIR" ]]; then
    make DESTDIR="$STAGE_DIR" install
  fi
)

echo "==> [5/5] Building Chromaprint ${CHROMAPRINT_VERSION}"
curl -fsSL --retry 3 -o "$WORK_DIR/chromaprint.tar.gz" \
  "https://github.com/acoustid/chromaprint/archive/refs/tags/v${CHROMAPRINT_VERSION}.tar.gz"
mkdir -p "$WORK_DIR/chromaprint"
tar --strip-components=1 -xf "$WORK_DIR/chromaprint.tar.gz" -C "$WORK_DIR/chromaprint"
cmake -S "$WORK_DIR/chromaprint" -B "$WORK_DIR/chromaprint-build" \
  "${COMMON_CMAKE_ARGS[@]}" \
  -DBUILD_TOOLS=OFF \
  -DBUILD_TESTS=OFF \
  -DFFT_LIB=vdsp
cmake --build "$WORK_DIR/chromaprint-build" -j "$JOBS"
install_cmake_build "$WORK_DIR/chromaprint-build"

echo "==> Verifying pkg-config resolution in ${PREFIX}"
pkg-config --modversion \
  samplerate \
  wavpack \
  opusfile \
  vorbisfile \
  libmpg123 \
  flac \
  libopenmpt \
  libgme \
  libjxl \
  gobject-introspection-1.0 \
  pango \
  librsvg-2.0
