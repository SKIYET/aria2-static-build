#!/bin/bash -e

# This script is for static cross compiling
# Linux/musl: abcfy2/musl-cross-toolchain-ubuntu:${CROSS_HOST}
#   with ALLOCATOR=default_malloc|gperftools|mimalloc|jemalloc
# Windows/MinGW: abcfy2/mingw-cross-toolchain-ubuntu:${CROSS_HOST}
#   with ALLOCATOR=default_malloc
# E.g: docker run --rm -v `git rev-parse --show-toplevel`:/build -e ALLOCATOR=default_malloc abcfy2/musl-cross-toolchain-ubuntu:arm-unknown-linux-musleabi /build/build_with_malloc.sh
# Artifacts will copy to the same directory.

set -o pipefail

# value from: https://hub.docker.com/repository/docker/abcfy2/musl-cross-toolchain-ubuntu/tags
# export CROSS_HOST="${CROSS_HOST:-arm-unknown-linux-musleabi}"
# value from openssl source: ./Configure LIST
case "${CROSS_HOST}" in
  arm*linux*)
    export OPENSSL_COMPILER=linux-armv4
    ;;
  aarch64*linux*)
    export OPENSSL_COMPILER=linux-aarch64
    ;;
  mips64*linux*)
    export OPENSSL_COMPILER=linux64-mips64
    ;;
  mips*linux* | mipsel*linux*)
    export OPENSSL_COMPILER=linux-mips32
    ;;
  x86_64*linux*)
    export OPENSSL_COMPILER=linux-x86_64
    ;;
  i?86*linux*)
    export OPENSSL_COMPILER=linux-x86
    ;;
  s390x*linux*)
    export OPENSSL_COMPILER=linux64-s390x
    ;;
  loongarch64*linux*)
    export OPENSSL_COMPILER=linux64-loongarch64
    ;;
  x86_64*mingw*)
    export OPENSSL_COMPILER=mingw64
    ;;
  i686*mingw*)
    export OPENSSL_COMPILER=mingw
    ;;
  *)
    export OPENSSL_COMPILER=gcc
    ;;
esac

export USE_ZLIB_NG="${USE_ZLIB_NG:-1}"
ALLOCATOR="${ALLOCATOR:-}"
MIMALLOC_VER="${MIMALLOC_VER:-3.7.2}"
GPERFTOOLS_VER="${GPERFTOOLS_VER:-2.19.3}"
JEMALLOC_VER="${JEMALLOC_VER:-5.4.0}"

case "${ALLOCATOR}" in
  default|default_malloc)
    USE_TCMALLOC=0
    USE_MIMALLOC=0
    USE_JEMALLOC=0
    ;;
  gperftools)
    USE_TCMALLOC=1
    USE_MIMALLOC=0
    USE_JEMALLOC=0
    ;;
  mimalloc)
    USE_TCMALLOC=0
    USE_MIMALLOC=1
    USE_JEMALLOC=0
    ;;
  jemalloc)
    USE_TCMALLOC=0
    USE_MIMALLOC=0
    USE_JEMALLOC=1
    ;;
  *)
    echo "ERROR: set ALLOCATOR=default_malloc, ALLOCATOR=gperftools, ALLOCATOR=mimalloc, or ALLOCATOR=jemalloc." >&2
    exit 1
    ;;
esac
export USE_TCMALLOC USE_MIMALLOC USE_JEMALLOC

# The MinGW build currently uses the default allocator only. The allocator
# variants are validated on Linux/musl; keep Windows explicit so it cannot
# silently attempt an unsupported combination.
case "${CROSS_HOST}" in
  *mingw*)
    case "${ALLOCATOR}" in
      default|default_malloc)
        ;;
      *)
        echo "ERROR: Windows/MinGW build supports only ALLOCATOR=default_malloc (Linux allocator variants are not enabled for MinGW)." >&2
        exit 1
        ;;
    esac
    ;;
esac

retry() {
  # max retry 15 times
  try=30
  # sleep 30s every retry
  sleep_time=30
  for i in $(seq ${try}); do
    echo "executing with retry: $@" >&2
    if eval "$@"; then
      return 0
    else
      echo "execute '$@' failed, tries: ${i}" >&2
      sleep ${sleep_time}
    fi
  done
  echo "execute '$@' failed" >&2
  return 1
}

source /etc/os-release
# Ubuntu mirror for local building
if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
  if [ -f "/etc/apt/sources.list.d/ubuntu.sources" ]; then
    cat >/etc/apt/sources.list.d/ubuntu.sources <<EOF
Types: deb
URIs: http://mirrors.cernet.edu.cn/ubuntu/
Suites: ${UBUNTU_CODENAME} ${UBUNTU_CODENAME}-updates ${UBUNTU_CODENAME}-backports ${UBUNTU_CODENAME}-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
  else
    cat >/etc/apt/sources.list <<EOF
deb http://mirrors.cernet.edu.cn/ubuntu/ ${UBUNTU_CODENAME} main restricted universe multiverse
deb http://mirrors.cernet.edu.cn/ubuntu/ ${UBUNTU_CODENAME}-updates main restricted universe multiverse
deb http://mirrors.cernet.edu.cn/ubuntu/ ${UBUNTU_CODENAME}-backports main restricted universe multiverse
deb http://mirrors.cernet.edu.cn/ubuntu/ ${UBUNTU_CODENAME}-security main restricted universe multiverse
EOF
  fi
fi

export DEBIAN_FRONTEND=noninteractive

# keep debs in container for store cache in docker volume
rm -f /etc/apt/apt.conf.d/*
echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' >/etc/apt/apt.conf.d/01keep-debs
echo -e 'Acquire::https::Verify-Peer "false";\nAcquire::https::Verify-Host "false";' >/etc/apt/apt.conf.d/99-trust-https

apt update
apt install -y g++ \
  make \
  libtool \
  jq \
  pkgconf \
  file \
  tcl \
  autoconf \
  automake \
  autopoint \
  patch \
  wget \
  git \
  bzip2 \
  unzip

BUILD_ARCH="$(gcc -dumpmachine)"
TARGET_ARCH="${CROSS_HOST%%-*}"
TARGET_HOST="${CROSS_HOST#*-}"
case "${TARGET_ARCH}" in
  "armel"*)
    TARGET_ARCH=armel
    ;;
  "arm"*)
    TARGET_ARCH=arm
    ;;
  i?86*)
    TARGET_ARCH=i386
    ;;
esac
case "${TARGET_HOST}" in
  *"mingw"*)
    TARGET_HOST=Windows
    apt update
    apt install -y wine
    export WINEPREFIX=/tmp/
    RUNNER_CHECKER="wine"
    ;;
  *)
    TARGET_HOST=Linux
    apt install -y "qemu-user"
    RUNNER_CHECKER="qemu-${TARGET_ARCH}"
    ;;
esac

export PATH="${CROSS_ROOT}/bin:${PATH}"
export CROSS_PREFIX="${CROSS_ROOT}/${CROSS_HOST}"
export PKG_CONFIG_LIBDIR="${CROSS_PREFIX}/lib64/pkgconfig:${CROSS_PREFIX}/lib/pkgconfig"
export LDFLAGS="-L${CROSS_PREFIX}/lib64 -L${CROSS_PREFIX}/lib -s -static --static"
export CFLAGS="-I${CROSS_PREFIX}/include"
export CC="${CROSS_HOST}-cc"
export CXX="${CROSS_HOST}-c++"
export CPP="${CROSS_HOST}-cpp"

SELF_DIR="$(dirname "$(realpath "${0}")")"
BUILD_INFO="${SELF_DIR}/build_info.md"

# Create download cache directory
mkdir -p "${SELF_DIR}/downloads/"
export DOWNLOADS_DIR="${SELF_DIR}/downloads"

if [ x"${USE_ZLIB_NG}" = x1 ]; then
  ZLIB=zlib-ng
else
  ZLIB=zlib
fi
if [ x"${USE_LIBRESSL}" = x1 ]; then
  SSL=LibreSSL
else
  SSL=OpenSSL
fi
ALLOCATOR_TITLE=""
if [ x"${USE_TCMALLOC}" = x1 ]; then
  ALLOCATOR_TITLE=" [gperftools]"
elif [ x"${USE_MIMALLOC}" = x1 ]; then
  ALLOCATOR_TITLE=" [mimalloc]"
elif [ x"${USE_JEMALLOC}" = x1 ]; then
  ALLOCATOR_TITLE=" [jemalloc]"
fi

echo "## Build Info - ${CROSS_HOST} with ${SSL} and ${ZLIB}${ALLOCATOR_TITLE}" >"${BUILD_INFO}"
echo "Building using these dependencies:" >>"${BUILD_INFO}"

prepare_cmake() {
  if ! which cmake &>/dev/null; then
    cmake_latest_ver="$(retry wget -qO- --compression=auto https://cmake.org/download/ \| grep "'Latest Release'" \| sed -r "'s/.*Latest Release\s*\((.+)\).*/\1/'" \| head -1)"
    cmake_binary_url="https://github.com/Kitware/CMake/releases/download/v${cmake_latest_ver}/cmake-${cmake_latest_ver}-linux-x86_64.tar.gz"
    cmake_sha256_url="https://github.com/Kitware/CMake/releases/download/v${cmake_latest_ver}/cmake-${cmake_latest_ver}-SHA-256.txt"
    if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
      cmake_binary_url="https://gh-proxy.org/${cmake_binary_url}"
      cmake_sha256_url="https://gh-proxy.org/${cmake_sha256_url}"
    fi
    if [ -f "${DOWNLOADS_DIR}/cmake-${cmake_latest_ver}-linux-x86_64.tar.gz" ]; then
      cd "${DOWNLOADS_DIR}"
      cmake_sha256="$(retry wget -qO- --compression=auto "${cmake_sha256_url}")"
      if ! echo "${cmake_sha256}" | grep "cmake-${cmake_latest_ver}-linux-x86_64.tar.gz" | sha256sum -c; then
        rm -f "${DOWNLOADS_DIR}/cmake-${cmake_latest_ver}-linux-x86_64.tar.gz"
      fi
    fi
    if [ ! -f "${DOWNLOADS_DIR}/cmake-${cmake_latest_ver}-linux-x86_64.tar.gz" ]; then
      retry wget -cT10 -O "${DOWNLOADS_DIR}/cmake-${cmake_latest_ver}-linux-x86_64.tar.gz" "${cmake_binary_url}"
    fi
    tar -zxf "${DOWNLOADS_DIR}/cmake-${cmake_latest_ver}-linux-x86_64.tar.gz" -C /usr/local --strip-components 1
  fi
  cmake --version
}

prepare_ninja() {
  if ! which ninja &>/dev/null; then
    ninja_ver="$(retry wget -qO- --compression=auto https://ninja-build.org/ \| grep "'The last Ninja release is'" \| sed -r "'s@.*<b>(.+)</b>.*@\1@'" \| head -1)"
    ninja_binary_url="https://github.com/ninja-build/ninja/releases/download/${ninja_ver}/ninja-linux.zip"
    if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
      ninja_binary_url="https://gh-proxy.org/${ninja_binary_url}"
    fi
    if [ ! -f "${DOWNLOADS_DIR}/ninja-${ninja_ver}-linux.zip" ]; then
      rm -f "${DOWNLOADS_DIR}/ninja-${ninja_ver}-linux.zip.part"
      retry wget -cT10 -O "${DOWNLOADS_DIR}/ninja-${ninja_ver}-linux.zip.part" "${ninja_binary_url}"
      mv -fv "${DOWNLOADS_DIR}/ninja-${ninja_ver}-linux.zip.part" "${DOWNLOADS_DIR}/ninja-${ninja_ver}-linux.zip"
    fi
    unzip -d /usr/local/bin "${DOWNLOADS_DIR}/ninja-${ninja_ver}-linux.zip"
  fi
  echo "Ninja version $(ninja --version)"
}

prepare_zlib() {
  if [ x"${USE_ZLIB_NG}" = x"1" ]; then
    zlib_ng_latest_tag="$(retry wget -qO- --compression=auto https://api.github.com/repos/zlib-ng/zlib-ng/releases \| jq -r "'.[0].tag_name'")"
    zlib_ng_latest_url="https://github.com/zlib-ng/zlib-ng/archive/refs/tags/${zlib_ng_latest_tag}.tar.gz"
    if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
      zlib_ng_latest_url="https://gh-proxy.org/${zlib_ng_latest_url}"
    fi
    if [ ! -f "${DOWNLOADS_DIR}/zlib-ng-${zlib_ng_latest_tag}.tar.gz" ]; then
      retry wget -cT10 -O "${DOWNLOADS_DIR}/zlib-ng-${zlib_ng_latest_tag}.tar.gz.part" "${zlib_ng_latest_url}"
      mv -fv "${DOWNLOADS_DIR}/zlib-ng-${zlib_ng_latest_tag}.tar.gz.part" "${DOWNLOADS_DIR}/zlib-ng-${zlib_ng_latest_tag}.tar.gz"
    fi
    mkdir -p "/usr/src/zlib-ng-${zlib_ng_latest_tag}"
    tar -zxf "${DOWNLOADS_DIR}/zlib-ng-${zlib_ng_latest_tag}.tar.gz" --strip-components=1 -C "/usr/src/zlib-ng-${zlib_ng_latest_tag}"
    cd "/usr/src/zlib-ng-${zlib_ng_latest_tag}"
    rm -fr build
    cmake -B build \
      -G Ninja \
      -DBUILD_SHARED_LIBS=OFF \
      -DZLIB_COMPAT=ON \
      -DCMAKE_SYSTEM_NAME="${TARGET_HOST}" \
      -DCMAKE_INSTALL_PREFIX="${CROSS_PREFIX}" \
      -DCMAKE_C_COMPILER="${CROSS_HOST}-cc" \
      -DCMAKE_SYSTEM_PROCESSOR="${TARGET_ARCH}" \
      -DBUILD_TESTING=OFF
    cmake --build build
    cmake --install build
    zlib_ng_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/zlib.pc")"
    echo "- zlib-ng: ${zlib_ng_ver}, source: ${zlib_ng_latest_url:-cached zlib-ng}" >>"${BUILD_INFO}"
    # Fix mingw build sharedlibdir lost issue
    sed -i 's@^sharedlibdir=.*@sharedlibdir=${libdir}@' "${CROSS_PREFIX}/lib/pkgconfig/zlib.pc"
  else
    zlib_tag="$(retry wget -qO- --compression=auto https://zlib.net/ \| grep -i "'<FONT.*FONT>'" \| sed -r "'s/.*zlib\s*([^<]+).*/\1/'" \| head -1)"
    zlib_latest_url="https://zlib.net/zlib-${zlib_tag}.tar.xz"
    if [ ! -f "${DOWNLOADS_DIR}/zlib-${zlib_tag}.tar.gz" ]; then
      retry wget -cT10 -O "${DOWNLOADS_DIR}/zlib-${zlib_tag}.tar.gz.part" "${zlib_latest_url}"
      mv -fv "${DOWNLOADS_DIR}/zlib-${zlib_tag}.tar.gz.part" "${DOWNLOADS_DIR}/zlib-${zlib_tag}.tar.gz"
    fi
    mkdir -p "/usr/src/zlib-${zlib_tag}"
    tar -Jxf "${DOWNLOADS_DIR}/zlib-${zlib_tag}.tar.gz" --strip-components=1 -C "/usr/src/zlib-${zlib_tag}"
    cd "/usr/src/zlib-${zlib_tag}"
    if [ x"${TARGET_HOST}" = xWindows ]; then
      make -f win32/Makefile.gcc BINARY_PATH="${CROSS_PREFIX}/bin" INCLUDE_PATH="${CROSS_PREFIX}/include" LIBRARY_PATH="${CROSS_PREFIX}/lib" SHARED_MODE=0 PREFIX="${CROSS_HOST}-" -j$(nproc) install
    else
      CHOST="${CROSS_HOST}" ./configure --prefix="${CROSS_PREFIX}" --static
      make -j$(nproc)
      make install
    fi
    zlib_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/zlib.pc")"
    echo "- zlib: ${zlib_ver}, source: ${zlib_latest_url:-cached zlib}" >>"${BUILD_INFO}"
  fi
}

prepare_xz() {
  # Download from github release (now breakdown)
  # xz_release_info="$(retry wget -qO- --compression=auto https://api.github.com/repos/tukaani-project/xz/releases \| jq -r "'[.[] | select(.prerelease == false)][0]'")"
  # xz_tag="$(printf '%s' "${xz_release_info}" | jq -r '.tag_name')"
  # xz_archive_name="$(printf '%s' "${xz_release_info}" | jq -r '.assets[].name | select(endswith("tar.xz"))')"
  # xz_latest_url="https://github.com/tukaani-project/xz/releases/download/${xz_tag}/${xz_archive_name}"
  # if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
  #   xz_latest_url="https://gh-proxy.org/${xz_latest_url}"
  # fi
  # Download from sourceforge
  xz_tag="$(retry wget -qO- --compression=auto https://sourceforge.net/projects/lzmautils/files/ \| grep -i \'span class=\"sub-label\"\' \| head -1 \| sed -r "'s/.*xz-(.+)\.tar\.gz.*/\1/'")"
  xz_latest_url="https://sourceforge.net/projects/lzmautils/files/xz-${xz_tag}.tar.xz"
  if [ ! -f "${DOWNLOADS_DIR}/xz-${xz_tag}.tar.xz" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/xz-${xz_tag}.tar.xz.part" "${xz_latest_url}"
    mv -fv "${DOWNLOADS_DIR}/xz-${xz_tag}.tar.xz.part" "${DOWNLOADS_DIR}/xz-${xz_tag}.tar.xz"
  fi
  mkdir -p "/usr/src/xz-${xz_tag}"
  tar -Jxf "${DOWNLOADS_DIR}/xz-${xz_tag}.tar.xz" --strip-components=1 -C "/usr/src/xz-${xz_tag}"
  cd "/usr/src/xz-${xz_tag}"
  ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-silent-rules --enable-static --disable-shared --disable-xz --disable-xzdec --disable-lzmadec --disable-lzmainfo --disable-scripts --disable-doc
  make -j$(nproc)
  make install
  xz_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/liblzma.pc")"
  echo "- xz: ${xz_ver}, source: ${xz_latest_url:-cached xz}" >>"${BUILD_INFO}"
}

prepare_ssl() {
  if [ x"${USE_LIBRESSL}" = x1 ]; then
    # libressl
    libressl_tag="$(retry wget -qO- --compression=auto https://www.libressl.org/index.html \| grep "'release is'" \| tail -1 \| sed -r "'s/.* (.+)<.*>$/\1/'")"
    libressl_latest_url="https://cloudflare.cdn.openbsd.org/pub/OpenBSD/LibreSSL/libressl-${libressl_tag}.tar.gz"
    if [ ! -f "${DOWNLOADS_DIR}/libressl-${libressl_tag}.tar.gz" ]; then
      retry wget -cT10 -O "${DOWNLOADS_DIR}/libressl-${libressl_tag}.tar.gz.part" "${libressl_latest_url}"
      mv -fv "${DOWNLOADS_DIR}/libressl-${libressl_tag}.tar.gz.part" "${DOWNLOADS_DIR}/libressl-${libressl_tag}.tar.gz"
    fi
    mkdir -p "/usr/src/libressl-${libressl_tag}"
    tar -zxf "${DOWNLOADS_DIR}/libressl-${libressl_tag}.tar.gz" --strip-components=1 -C "/usr/src/libressl-${libressl_tag}"
    cd "/usr/src/libressl-${libressl_tag}"
    if [ ! -f "./configure" ]; then
      ./autogen.sh
    fi
    ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-silent-rules --enable-static --disable-shared --disable-tests --with-openssldir=/etc/ssl
    make -j$(nproc)
    make install_sw
    libressl_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/openssl.pc")"
    echo "- libressl: ${libressl_ver}, source: ${libressl_latest_url:-cached libressl}" >>"${BUILD_INFO}"
  else
    # openssl
    openssl_filename="$(retry wget -qO- --compression=auto https://openssl-library.org/source/ \| grep -o "'>openssl-3\(\.[0-9]*\)*tar.gz<'" \| grep -o "'[^>]*.tar.gz'" \| sort -nr \| head -1)"
    openssl_ver="$(echo "${openssl_filename}" | sed -r 's/openssl-(.+)\.tar\.gz/\1/')"
    openssl_latest_url="https://github.com/openssl/openssl/releases/download/openssl-${openssl_ver}/${openssl_filename}"
    if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
      openssl_latest_url="https://gh-proxy.org/${openssl_latest_url}"
    fi
    if [ ! -f "${DOWNLOADS_DIR}/openssl-${openssl_ver}.tar.gz" ]; then
      retry wget -cT10 -O "${DOWNLOADS_DIR}/openssl-${openssl_ver}.tar.gz.part" "${openssl_latest_url}"
      mv -fv "${DOWNLOADS_DIR}/openssl-${openssl_ver}.tar.gz.part" "${DOWNLOADS_DIR}/openssl-${openssl_ver}.tar.gz"
    fi
    mkdir -p "/usr/src/openssl-${openssl_ver}"
    tar -zxf "${DOWNLOADS_DIR}/openssl-${openssl_ver}.tar.gz" --strip-components=1 -C "/usr/src/openssl-${openssl_ver}"
    cd "/usr/src/openssl-${openssl_ver}"
    CC="cc" ./Configure -static --cross-compile-prefix="${CROSS_HOST}-" --prefix="${CROSS_PREFIX}" no-apps "${OPENSSL_COMPILER}" --openssldir=/etc/ssl
    make -j$(nproc)
    make install_sw
    openssl_ver="$(grep Version: "${CROSS_PREFIX}"/lib*/pkgconfig/openssl.pc)"
    echo "- openssl: ${openssl_ver}, source: ${openssl_latest_url:-cached openssl}" >>"${BUILD_INFO}"
  fi
}

prepare_libiconv() {
  libiconv_base="https://mirrors.kernel.org/gnu"
  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
    libiconv_base="https://mirrors.cernet.edu.cn/gnu"
  fi
  libiconv_tag="$(retry wget -qO- --compression=auto "${libiconv_base}/libiconv/" \| grep -i "'libiconv-.*\.tar\.gz'" \| sed -r "'s/.*libiconv-([^<]+)\.tar\.gz.*/\1/'" \| sort -Vr \| head -1)"
  libiconv_latest_url="${libiconv_base}/libiconv/libiconv-${libiconv_tag}.tar.gz"
  if [ ! -f "${DOWNLOADS_DIR}/libiconv-${libiconv_tag}.tar.gz" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/libiconv-${libiconv_tag}.tar.gz.part" "${libiconv_latest_url}"
    mv -fv "${DOWNLOADS_DIR}/libiconv-${libiconv_tag}.tar.gz.part" "${DOWNLOADS_DIR}/libiconv-${libiconv_tag}.tar.gz"
  fi
  mkdir -p "/usr/src/libiconv-${libiconv_tag}"
  tar -zxf "${DOWNLOADS_DIR}/libiconv-${libiconv_tag}.tar.gz" --strip-components=1 -C "/usr/src/libiconv-${libiconv_tag}"
  cd "/usr/src/libiconv-${libiconv_tag}"
  ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-silent-rules --enable-static --disable-shared
  make -j$(nproc)
  make install-lib
  echo "- libiconv: ${libiconv_tag}, source: ${libiconv_latest_url:-cached libiconv}" >>"${BUILD_INFO}"
}

prepare_libxml2() {
  libxml2_latest_url="$(retry wget -qO- --compression=auto 'https://gitlab.gnome.org/api/graphql' --header="'Content-Type: application/json'" --post-data="'{\"query\":\"query {project(fullPath:\\\"GNOME/libxml2\\\"){releases(sort:RELEASED_AT_DESC){nodes{assets{links{nodes{directAssetUrl}}}}}}}\"}'" \| jq -r "'.data.project.releases.nodes | map(select(.assets.links.nodes | length > 0)) | .[0].assets.links.nodes[0].directAssetUrl'")"
  libxml2_tag="$(echo "${libxml2_latest_url}" | sed -r 's/.*libxml2-(.+).tar.*/\1/')"
  libxml2_filename="$(echo "${libxml2_latest_url}" | sed -r 's/.*(libxml2-(.+).tar.*)/\1/')"
  if [ ! -f "${DOWNLOADS_DIR}/${libxml2_filename}" ]; then
    retry wget -c -O "${DOWNLOADS_DIR}/${libxml2_filename}.part" "${libxml2_latest_url}"
    mv -fv "${DOWNLOADS_DIR}/${libxml2_filename}.part" "${DOWNLOADS_DIR}/${libxml2_filename}"
  fi
  mkdir -p "/usr/src/libxml2-${libxml2_tag}"
  tar -axf "${DOWNLOADS_DIR}/${libxml2_filename}" --strip-components=1 -C "/usr/src/libxml2-${libxml2_tag}"
  cd "/usr/src/libxml2-${libxml2_tag}"
  ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-silent-rules --without-python --without-icu --enable-static --disable-shared
  make -j$(nproc)
  make install
  libxml2_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/"libxml-*.pc)"
  echo "- libxml2: ${libxml2_ver}, source: ${libxml2_latest_url:-cached libxml2}" >>"${BUILD_INFO}"
}

prepare_sqlite() {
  sqlite_tag="$(retry wget -qO- --compression=auto https://www.sqlite.org/index.html \| sed -nr "'s/.*>Version (.+)<.*/\1/p'")"
  sqlite_latest_url="https://github.com/sqlite/sqlite/archive/refs/tags/version-${sqlite_tag}.tar.gz"
  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
    sqlite_latest_url="https://gh-proxy.org/${sqlite_latest_url}"
  fi
  if [ ! -f "${DOWNLOADS_DIR}/sqlite-${sqlite_tag}.tar.gz" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/sqlite-${sqlite_tag}.tar.gz.part" "${sqlite_latest_url}"
    mv -fv "${DOWNLOADS_DIR}/sqlite-${sqlite_tag}.tar.gz.part" "${DOWNLOADS_DIR}/sqlite-${sqlite_tag}.tar.gz"
  fi
  mkdir -p "/usr/src/sqlite-${sqlite_tag}"
  tar -zxf "${DOWNLOADS_DIR}/sqlite-${sqlite_tag}.tar.gz" --strip-components=1 -C "/usr/src/sqlite-${sqlite_tag}"
  cd "/usr/src/sqlite-${sqlite_tag}"
  if [ x"${TARGET_HOST}" = x"Windows" ]; then
    if [ ! -f "${CROSS_PREFIX}/lib/libsqlite3.a" ]; then
      ln -sv libsqlite3.lib "${CROSS_PREFIX}/lib/libsqlite3.a"
    fi
    SQLITE_EXT_CONF="--disable-load-extension"
  fi
  ./configure --build="${BUILD_ARCH}" --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-static --disable-shared ${SQLITE_EXT_CONF}
  make -j$(nproc)
  make install
  sqlite_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/"sqlite*.pc)"
  echo "- sqlite: ${sqlite_ver}, source: ${sqlite_latest_url:-cached sqlite}" >>"${BUILD_INFO}"
}

prepare_c_ares() {
  cares_latest_tag="$(retry wget -qO- --compression=auto https://api.github.com/repos/c-ares/c-ares/releases \| jq -r "'.[0].tag_name'")"
  cares_ver="${cares_latest_tag#v}"
  cares_latest_url="https://github.com/c-ares/c-ares/releases/download/${cares_latest_tag}/c-ares-${cares_ver}.tar.gz"
  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
    cares_latest_url="https://gh-proxy.org/${cares_latest_url}"
  fi
  if [ ! -f "${DOWNLOADS_DIR}/c-ares-${cares_ver}.tar.gz" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/c-ares-${cares_ver}.tar.gz.part" "${cares_latest_url}"
    mv -fv "${DOWNLOADS_DIR}/c-ares-${cares_ver}.tar.gz.part" "${DOWNLOADS_DIR}/c-ares-${cares_ver}.tar.gz"
  fi
  mkdir -p "/usr/src/c-ares-${cares_ver}"
  tar -zxf "${DOWNLOADS_DIR}/c-ares-${cares_ver}.tar.gz" --strip-components=1 -C "/usr/src/c-ares-${cares_ver}"
  cd "/usr/src/c-ares-${cares_ver}"
  if [ ! -f "./configure" ]; then
    autoreconf -i
  fi
  ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-static --disable-shared --enable-silent-rules --disable-tests
  make -j$(nproc)
  make install
  cares_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/libcares.pc")"
  echo "- c-ares: ${cares_ver}, source: ${cares_latest_url:-cached c-ares}" >>"${BUILD_INFO}"
}

prepare_libssh2() {
  libssh2_tag="$(retry wget -qO- --compression=auto https://libssh2.org/ \| sed -nr "'s@.*libssh2 ([^<]*).*released on.*@\1@p'")"
  libssh2_latest_url="https://libssh2.org/download/libssh2-${libssh2_tag}.tar.xz"
  if [ ! -f "${DOWNLOADS_DIR}/libssh2-${libssh2_tag}.tar.xz" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/libssh2-${libssh2_tag}.tar.xz.part" "${libssh2_latest_url}"
    mv -fv "${DOWNLOADS_DIR}/libssh2-${libssh2_tag}.tar.xz.part" "${DOWNLOADS_DIR}/libssh2-${libssh2_tag}.tar.xz"
  fi
  mkdir -p "/usr/src/libssh2-${libssh2_tag}"
  tar -Jxf "${DOWNLOADS_DIR}/libssh2-${libssh2_tag}.tar.xz" --strip-components=1 -C "/usr/src/libssh2-${libssh2_tag}"
  cd "/usr/src/libssh2-${libssh2_tag}"
  ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-static --disable-shared --enable-silent-rules --disable-examples-build
  make -j$(nproc)
  make install
  libssh2_ver="$(grep Version: "${CROSS_PREFIX}/lib/pkgconfig/libssh2.pc")"
  echo "- libssh2: ${libssh2_ver}, source: ${libssh2_latest_url:-cached libssh2}" >>"${BUILD_INFO}"
}

prepare_tcmalloc() {
  tcmalloc_ver="${GPERFTOOLS_VER}"
  tcmalloc_archive="gperftools-${tcmalloc_ver}.tar.gz"
  tcmalloc_url="https://github.com/gperftools/gperftools/releases/download/gperftools-${tcmalloc_ver}/${tcmalloc_archive}"
  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
    tcmalloc_url="https://gh-proxy.org/${tcmalloc_url}"
  fi
  if [ ! -f "${DOWNLOADS_DIR}/${tcmalloc_archive}" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/${tcmalloc_archive}.part" "${tcmalloc_url}"
    mv -fv "${DOWNLOADS_DIR}/${tcmalloc_archive}.part" "${DOWNLOADS_DIR}/${tcmalloc_archive}"
  fi
  rm -rf "/usr/src/gperftools-${tcmalloc_ver}"
  mkdir -p "/usr/src/gperftools-${tcmalloc_ver}"
  tar -zxf "${DOWNLOADS_DIR}/${tcmalloc_archive}" --strip-components=1 -C "/usr/src/gperftools-${tcmalloc_ver}"
  cd "/usr/src/gperftools-${tcmalloc_ver}"
  # --enable-minimal builds and installs libtcmalloc_minimal only. It does not
  # compile the profilers or the stacktrace code, so libunwind is unnecessary.
  # Both the library and its libstdc++ runtime are linked statically into aria2.
  ./configure \
    --host="${CROSS_HOST}" \
    --build="${BUILD_ARCH}" \
    --prefix="${CROSS_PREFIX}" \
    --enable-static \
    --disable-shared \
    --enable-minimal \
    --disable-debugalloc \
    --disable-libunwind \
    --disable-tests
  make -j"$(nproc)"
  make install
  if ! pkg-config --exists libtcmalloc_minimal; then
    echo "ERROR: libtcmalloc_minimal.pc was not found after installing gperftools" >&2
    exit 1
  fi
  tcmalloc_version="$(pkg-config --modversion libtcmalloc_minimal)"
  echo "- tcmalloc: gperftools ${tcmalloc_version} (libtcmalloc_minimal, static, libunwind disabled), source: ${tcmalloc_url:-cached gperftools}" >>"${BUILD_INFO}"
}

prepare_mimalloc() {
  if [ x"${USE_MIMALLOC}" != x1 ]; then
    return 0
  fi
  mimalloc_ver="${MIMALLOC_VER}"
  mimalloc_archive="mimalloc-v${mimalloc_ver}-source.tar.gz"
  mimalloc_url="https://github.com/microsoft/mimalloc/releases/download/v${mimalloc_ver}/${mimalloc_archive}"
  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
    mimalloc_url="https://gh-proxy.org/${mimalloc_url}"
  fi
  if [ ! -f "${DOWNLOADS_DIR}/${mimalloc_archive}" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/${mimalloc_archive}.part" "${mimalloc_url}"
    mv -fv "${DOWNLOADS_DIR}/${mimalloc_archive}.part" "${DOWNLOADS_DIR}/${mimalloc_archive}"
  fi
  rm -rf "/usr/src/mimalloc-${mimalloc_ver}"
  mkdir -p "/usr/src/mimalloc-${mimalloc_ver}"
  tar -zxf "${DOWNLOADS_DIR}/${mimalloc_archive}" --strip-components=1 -C "/usr/src/mimalloc-${mimalloc_ver}"
  cd "/usr/src/mimalloc-${mimalloc_ver}"
  rm -rf build
  # Build only the static library. MI_OVERRIDE=ON makes libmimalloc.a provide
  # the standard malloc/free entry points, so aria2 can use it by adding the
  # static package libraries to LIBS (there is no --with-mimalloc in aria2).
  # MI_OVERRIDE_CXX is disabled because libstdc++ still provides new/delete,
  # which ultimately call malloc() and therefore use mimalloc as well.
  # MI_LIBC_MUSL is required for musl-based targets.
  cmake -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME="${TARGET_HOST}" \
    -DCMAKE_SYSTEM_PROCESSOR="${TARGET_ARCH}" \
    -DCMAKE_C_COMPILER="${CROSS_HOST}-cc" \
    -DCMAKE_CXX_COMPILER="${CROSS_HOST}-c++" \
    -DCMAKE_INSTALL_PREFIX="${CROSS_PREFIX}" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_INSTALL_INCLUDEDIR=include \
    -DMI_BUILD_SHARED=OFF \
    -DMI_BUILD_STATIC=ON \
    -DMI_BUILD_OBJECT=OFF \
    -DMI_BUILD_TESTS=OFF \
    -DMI_INSTALL_TOPLEVEL=ON \
    -DMI_OVERRIDE=ON \
    -DMI_OVERRIDE_CXX=OFF \
    -DMI_LIBC_MUSL=ON \
    -DMI_OPT_ARCH=OFF \
    -DMI_NO_LIB_SUFFIX=ON
  cmake --build build
  cmake --install build
  if ! pkg-config --exists mimalloc; then
    echo "ERROR: mimalloc.pc was not found after installing mimalloc" >&2
    exit 1
  fi
  mimalloc_libdir="$(pkg-config --variable=libdir mimalloc)"
  if [ ! -f "${mimalloc_libdir}/libmimalloc.a" ]; then
    echo "ERROR: static libmimalloc.a was not found in ${mimalloc_libdir}" >&2
    exit 1
  fi
  mimalloc_pkg_ver="$(pkg-config --modversion mimalloc)"
  echo "- mimalloc: ${mimalloc_pkg_ver} (static, MI_OVERRIDE=ON, MI_OVERRIDE_CXX=OFF, MI_LIBC_MUSL=ON), source: ${mimalloc_url:-cached mimalloc}" >>"${BUILD_INFO}"
}

prepare_jemalloc() {
  if [ x"${USE_JEMALLOC}" != x1 ]; then
    return 0
  fi
  jemalloc_ver="${JEMALLOC_VER}"
  jemalloc_archive="jemalloc-${jemalloc_ver}.tar.bz2"
  jemalloc_url="https://github.com/jemalloc/jemalloc/releases/download/${jemalloc_ver}/${jemalloc_archive}"
  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
    jemalloc_url="https://gh-proxy.org/${jemalloc_url}"
  fi
  if [ ! -f "${DOWNLOADS_DIR}/${jemalloc_archive}" ]; then
    retry wget -cT10 -O "${DOWNLOADS_DIR}/${jemalloc_archive}.part" "${jemalloc_url}"
    mv -fv "${DOWNLOADS_DIR}/${jemalloc_archive}.part" "${DOWNLOADS_DIR}/${jemalloc_archive}"
  fi
  rm -rf "/usr/src/jemalloc-${jemalloc_ver}"
  mkdir -p "/usr/src/jemalloc-${jemalloc_ver}"
  tar -xjf "${DOWNLOADS_DIR}/${jemalloc_archive}" --strip-components=1 -C "/usr/src/jemalloc-${jemalloc_ver}"
  cd "/usr/src/jemalloc-${jemalloc_ver}"
  # Build only the static allocator. aria2's configure has a native
  # --with-jemalloc option; the private static dependencies are supplied via
  # LIBS by --libs --static jemalloc (see build_aria2).
  ./configure \
    --host="${CROSS_HOST}" \
    --build="${BUILD_ARCH}" \
    --prefix="${CROSS_PREFIX}" \
    --enable-static \
    --disable-shared \
    --enable-silent-rules \
    --disable-doc
  make -j"$(nproc)"
  make install
  if ! pkg-config --exists jemalloc; then
    echo "ERROR: jemalloc.pc was not found after installing jemalloc" >&2
    exit 1
  fi
  jemalloc_libdir="$(pkg-config --variable=libdir jemalloc)"
  if [ ! -f "${jemalloc_libdir}/libjemalloc.a" ]; then
    echo "ERROR: static libjemalloc.a was not found in ${jemalloc_libdir}" >&2
    exit 1
  fi
  jemalloc_pkg_ver="$(pkg-config --modversion jemalloc)"
  echo "- jemalloc: ${jemalloc_pkg_ver} (static, --with-jemalloc), source: ${jemalloc_url:-cached jemalloc}" >>"${BUILD_INFO}"
}

build_aria2() {
  if [ -n "${ARIA2_VER}" ]; then
    aria2_tag="${ARIA2_VER}"
  else
    aria2_tag=master
    # Check download cache whether expired
#    if [ -f "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz" ]; then
#      cached_file_ts="$(stat -c '%Y' "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz")"
#      current_ts="$(date +%s)"
#      if [ "$((current_ts - "${cached_file_ts}"))" -gt 86400 ]; then
#        echo "Delete expired aria2 archive file cache..."
#        rm -f "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz"
#      fi
#    fi
  fi

#  if [ -n "${ARIA2_VER}" ]; then
#    aria2_latest_url="https://github.com/aria2/aria2/releases/download/release-${ARIA2_VER}/aria2-${ARIA2_VER}.tar.gz"
#  else
#    aria2_latest_url="https://github.com/aria2/aria2/archive/master.tar.gz"
#  fi
#  if [ x"${USE_CHINA_MIRROR}" = x1 ]; then
#    aria2_latest_url="https://gh-proxy.com/${aria2_latest_url}"
#  fi

#  if [ ! -f "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz" ]; then
#    retry wget -cT10 -O "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz.part" "${aria2_latest_url}"
#    mv -fv "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz.part" "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz"
#  fi
  mkdir -p "/usr/src/aria2-${aria2_tag}"
  git config --global user.email "i@mail.skiyet.com"
  git clone --recursive -j$(nproc) --depth 1 --config http.sslVerify=false https://github.com/aria2/aria2.git "/usr/src/aria2-${aria2_tag}"
  #tar -zxf "${DOWNLOADS_DIR}/aria2-${aria2_tag}.tar.gz" --strip-components=1 -C "/usr/src/aria2-${aria2_tag}"
  cd "/usr/src/aria2-${aria2_tag}"
  mkdir ./tmp
  cd ./tmp
  wget --no-check-certificate -qO Aria2-Static-Build-WithTCmalloc.zip https://github.com/SKIYET/Aria2-Static-Build-WithTCmalloc/archive/refs/heads/main.zip 
  unzip Aria2-Static-Build-WithTCmalloc.zip -d ./Aria2-Static-Build-WithTCmalloc
  mv ./Aria2-Static-Build-WithTCmalloc/Aria2-Static-Build-WithTCmalloc-main/patch ../patch
    cd ..
  rm -rf ./tmp
  git am ./patch/aria2-000*.patch
  if [ x"${TARGET_HOST}" = xWindows ]; then
  #ARIA2_EXT_CONF='--without-openssl'
  git am ./patch/aria2-OnlyWin-000*.patch
  # else
  #   ARIA2_EXT_CONF='--with-ca-bundle=/etc/ssl/certs/ca-certificates.crt'
  fi
  if [ ! -f ./configure ]; then
    autoreconf -i
  fi
  ARIA2_EXT_CONF=""
  ALLOCATOR_STATIC_LIBS=""
  if [ x"${USE_TCMALLOC}" = x1 ]; then
    ARIA2_EXT_CONF="--with-tcmalloc"
  fi
  if [ x"${USE_MIMALLOC}" = x1 ]; then
    # pkg-config --static includes mimalloc and its static-only dependencies
    # (for example -lpthread, -lrt and -latomic when required).
    ALLOCATOR_STATIC_LIBS="$(pkg-config --libs --static mimalloc)"
  fi
  if [ x"${USE_JEMALLOC}" = x1 ]; then
    ARIA2_EXT_CONF="--with-jemalloc"
    # --with-jemalloc makes configure link jemalloc, but a static link also
    # needs jemalloc's private dependencies (pthread, dl, m, ...).
    ALLOCATOR_STATIC_LIBS="$(pkg-config --libs --static jemalloc)"
  fi
  # aria2's configure has no --with-mimalloc option. Putting libmimalloc in
  # LIBS makes the final static link resolve malloc/free from libmimalloc.a
  # before the libc fallback, since automake appends LIBS after the objects.
  # jemalloc uses --with-jemalloc, and its static dependencies are in LIBS too.
  LIBS="${ALLOCATOR_STATIC_LIBS} ${LIBS}" ./configure --host="${CROSS_HOST}" --prefix="${CROSS_PREFIX}" --enable-static --disable-shared --enable-silent-rules --without-wintls ${ARIA2_EXT_CONF} ARIA2_STATIC=yes
  make -j$(nproc)
  make install
  echo "- aria2: source: ${aria2_latest_url:-cached aria2}" >>"${BUILD_INFO}"
  echo >>"${BUILD_INFO}"
}

get_build_info() {
  echo "============= ARIA2 VER INFO ==================="
  ARIA2_VER_INFO="$("${RUNNER_CHECKER}" "${CROSS_PREFIX}/bin/aria2c"* --version 2>/dev/null)"
  echo "${ARIA2_VER_INFO}"
  echo "================================================"

  echo "aria2 version info:" >>"${BUILD_INFO}"
  echo '```txt' >>"${BUILD_INFO}"
  echo "${ARIA2_VER_INFO}" >>"${BUILD_INFO}"
  echo '```' >>"${BUILD_INFO}"
}

test_build() {
  # get release
  cp -fv "${CROSS_PREFIX}/bin/"aria2* "${SELF_DIR}"
  echo "============= ARIA2 TEST DOWNLOAD =============="
  "${RUNNER_CHECKER}" "${CROSS_PREFIX}/bin/aria2c"* -t 10 --console-log-level=debug --http-accept-gzip=true https://github.com/ -d /tmp -o test
  echo "================================================"
}

verify_tcmalloc() {
  if [ x"${USE_TCMALLOC}" != x1 ]; then
    return 0
  fi
  aria2_bins=( "${CROSS_PREFIX}"/bin/aria2c* )
  if [ ! -f "${aria2_bins[0]}" ]; then
    echo "ERROR: aria2c binary was not found in ${CROSS_PREFIX}/bin" >&2
    exit 1
  fi
  if ! grep -q 'TCMALLOC_MAX_TOTAL_THREAD_CACHE_BYTES' < <(strings "${aria2_bins[@]}"); then
    echo "ERROR: tcmalloc was enabled, but libtcmalloc_minimal was not linked into aria2c" >&2
    exit 1
  fi
  if [ x"${TARGET_HOST}" = xLinux ]; then
    aria2_file_info="$(LC_ALL=C file "${aria2_bins[0]}")"
    if [[ "${aria2_file_info}" != *"statically linked"* ]]; then
      echo "ERROR: aria2c is not a statically linked executable" >&2
      echo "${aria2_file_info}" >&2
      exit 1
    fi
  fi
  echo "TCMALLOC CHECK OK: libtcmalloc_minimal is statically linked into aria2c"
}

verify_mimalloc() {
  if [ x"${USE_MIMALLOC}" != x1 ]; then
    return 0
  fi
  aria2_bins=( "${CROSS_PREFIX}"/bin/aria2c* )
  if [ ! -f "${aria2_bins[0]}" ]; then
    echo "ERROR: aria2c binary was not found in ${CROSS_PREFIX}/bin" >&2
    exit 1
  fi
  if ! grep -q 'MIMALLOC_' < <(strings "${aria2_bins[@]}"); then
    echo "ERROR: mimalloc was requested, but libmimalloc was not linked into aria2c" >&2
    exit 1
  fi
  if [ x"${TARGET_HOST}" = xLinux ]; then
    aria2_file_info="$(LC_ALL=C file "${aria2_bins[0]}")"
    if [[ "${aria2_file_info}" != *"statically linked"* ]]; then
      echo "ERROR: aria2c is not a statically linked executable" >&2
      echo "${aria2_file_info}" >&2
      exit 1
    fi
  fi
  echo "MIMALLOC CHECK OK: libmimalloc.a is statically linked into aria2c"
}

verify_jemalloc() {
  if [ x"${USE_JEMALLOC}" != x1 ]; then
    return 0
  fi
  aria2_bins=( "${CROSS_PREFIX}"/bin/aria2c* )
  if [ ! -f "${aria2_bins[0]}" ]; then
    echo "ERROR: aria2c binary was not found in ${CROSS_PREFIX}/bin" >&2
    exit 1
  fi
  if ! grep -q 'jemalloc_bg_thd' < <(strings "${aria2_bins[@]}"); then
    echo "ERROR: jemalloc was requested, but libjemalloc was not linked into aria2c" >&2
    exit 1
  fi
  if [ x"${TARGET_HOST}" = xLinux ]; then
    aria2_file_info="$(LC_ALL=C file "${aria2_bins[0]}")"
    if [[ "${aria2_file_info}" != *"statically linked"* ]]; then
      echo "ERROR: aria2c is not a statically linked executable" >&2
      echo "${aria2_file_info}" >&2
      exit 1
    fi
  fi
  echo "JEMALLOC CHECK OK: libjemalloc.a is statically linked into aria2c"
}

prepare_cmake
prepare_ninja
prepare_zlib
prepare_xz
prepare_ssl
prepare_libiconv
prepare_libxml2
prepare_sqlite
prepare_c_ares
prepare_libssh2
if [ x"${USE_TCMALLOC}" = x1 ]; then
  prepare_tcmalloc
fi
prepare_mimalloc
prepare_jemalloc
build_aria2
verify_tcmalloc
verify_mimalloc
verify_jemalloc
get_build_info
# mips test will hang, I don't know why. So I just ignore test failures.
case "${CROSS_HOST}" in
  mips*linux* | mips64*linux*)
    echo "Skipping test_build for MIPS architecture"
    ;;
  *)
    test_build
    ;;
esac

# get release
cp -fv "${CROSS_PREFIX}/bin/"aria2* "${SELF_DIR}"
