# Changes after forking the original code

1.Adding Patch to Aria2

2.Adding code in build_with_malloc.sh to install git before start the compile .

3.The time to schedule the action is changed.

4.Statically link gperftools' `libtcmalloc_minimal` into Linux (musl) aria2 builds.

5.Add an optional static mimalloc build for Linux (musl) with `ALLOCATOR=mimalloc`.

6.Add an optional static jemalloc build for Linux (musl) with `ALLOCATOR=jemalloc`.

7.Use `build_with_malloc.sh` with `ALLOCATOR=default_malloc` for the Windows/MinGW build path instead of `build.sh`.

8.Use `build_with_malloc.sh` with `ALLOCATOR=default_malloc` for the Linux default build path too.

# aria2-static-build

![Build and Release](https://github.com/abcfy2/aria2-static-build/actions/workflows/build_and_release.yml/badge.svg)

aria2 static build using musl that supports many platforms.

## Download

You can download from [Continuous Build](https://github.com/abcfy2/aria2-static-build/releases/tag/continuous) (Weekly build from aria2 master branch with latest dependencies).

Or download from [latest release](https://github.com/abcfy2/aria2-static-build/releases/latest) build (Build from aria2 latest release version).

## GitHub Actions build variants

For every Linux/musl target the workflow builds four allocator variants with OpenSSL. LibreSSL is currently commented out in the `ssl_lib` matrix and can be re-enabled later. The `variant` matrix labels are `default_malloc` (musl default allocator), `gperftools` (tcmalloc), `mimalloc` (mimalloc), and `jemalloc` (jemalloc):

- `build_with_malloc.sh` with `ALLOCATOR=default_malloc` + OpenSSL produces `aria2-<target>_openssl_static.zip`
- `build_with_malloc.sh` with `ALLOCATOR=gperftools` + OpenSSL produces `aria2-<target>_openssl_gperftools_static.zip`
- `build_with_malloc.sh` with `ALLOCATOR=mimalloc` + OpenSSL produces `aria2-<target>_openssl_mimalloc_static.zip`
- `build_with_malloc.sh` with `ALLOCATOR=jemalloc` + OpenSSL produces `aria2-<target>_openssl_jemalloc_static.zip`
- If LibreSSL is re-enabled in the matrix, the corresponding archives get the `_libressl` suffix instead of `_openssl`.

The `ssl_lib` matrix selects the SSL library, and the chosen value is converted to `USE_LIBRESSL` for the build scripts. All Linux/musl variants set `ALLOCATOR` for `build_with_malloc.sh`; `default_malloc` uses `ALLOCATOR=default_malloc`, while `gperftools`, `mimalloc`, and `jemalloc` select their respective allocators. The SSL library is always part of the Linux/musl archive name. The allocator is indicated by the `_gperftools`, `_mimalloc`, or `_jemalloc` suffix; the default malloc variant has no allocator suffix. Each combination builds in a separate job, so their outputs do not overwrite each other. Windows/MinGW targets use `build_with_malloc.sh` with `ALLOCATOR=default_malloc`; jemalloc, gperftools, and mimalloc are not enabled on Windows. Their artifact names are unchanged and they currently build with OpenSSL.

## Android users NOTE

If you are executing in an Android environment (such as x86_64, arm, or aarch64), please follow the official aria2 Android README: https://github.com/aria2/aria2/blob/master/README.android

Here is a sample:

```sh
cat /etc/security/cacerts/* | ./aria2c --ca-certificate=/proc/self/fd/0 --async-dns-server=1.1.1.1 https://github.com/
```

Please note that `getprop net.dns1` does not work since Android 8, so you must set a valid DNS manually.

## https certificates NOTE (Linux Only)

SSL certificates location may vary from different distributions. E.g: Ubuntu uses `/etc/ssl/certs/ca-certificates.crt`, but CentOS uses `/etc/pki/tls/certs/ca-bundle.crt`.

It's impossible to detect the certificate locations in all distributions. See issue: [openssl/openssl#7481](https://github.com/openssl/openssl/issues/7481). Fortunately, most distributions may contain a symbolic link `/etc/ssl/cert.pem` that points to the actual file path.

So I set compile options `--openssldir=/etc/ssl/` for openssl/libressl. Which works for most distributions.

If your environment contains the file `/etc/ssl/openssl.cnf` or `/etc/ssl/cert.pem`, you are lucky and can use my build out of the box.

If your environment does not contain any of these files, you must do one of the following to ensure HTTPS requests work.

- add `--ca-certificate=/path/to/your/certificate` to `aria2c` or set `ca-certificate=/path/to/your/certificate` in `~/.aria2/aria2.conf`. E.g: `./aria2c --ca-certificate=/etc/pki/tls/certs/ca-bundle.crt https://github.com/`
- Or add `SSL_CERT_FILE=/path/to/your/certificate` environment variable before you run `aria2c`. E.g: `export SSL_CERT_FILE=/etc/pki/tls/certs/ca-bundle.crt; ./aria2c https://github.com/` or `SSL_CERT_FILE=/etc/pki/tls/certs/ca-bundle.crt ./aria2c https://github.com/`

> Reference for different distribution certificates locations: https://gitlab.com/probono/platformissues/blob/master/README.md#certificates

## Fedora users NOTE

Fedora's openssl may contains some non-official patches and contains some configurations not support by this build openssl.

For this scenario, you can force set an `OPENSSL_CONF` environment variable to point to an invalid path before run `aria2c`. E.g:

```sh
OPENSSL_CONF=/tmp ./aria2c https://github.com/
```

This will not be interfered with by Fedora's openssl configuration.

## Build locally yourself

Requirements:

- docker

```sh
# default allocator (Linux/musl):
docker run --rm -v `pwd`:/build -e ALLOCATOR=default_malloc abcfy2/musl-cross-toolchain-ubuntu:${CROSS_HOST} bash /build/build_with_malloc.sh

# gperftools/tcmalloc (Linux/musl only):
docker run --rm -v `pwd`:/build -e ALLOCATOR=gperftools abcfy2/musl-cross-toolchain-ubuntu:${CROSS_HOST} bash /build/build_with_malloc.sh

# mimalloc (Linux/musl only):
docker run --rm -v `pwd`:/build -e ALLOCATOR=mimalloc abcfy2/musl-cross-toolchain-ubuntu:${CROSS_HOST} bash /build/build_with_malloc.sh

# jemalloc (Linux/musl only):
docker run --rm -v `pwd`:/build -e ALLOCATOR=jemalloc abcfy2/musl-cross-toolchain-ubuntu:${CROSS_HOST} bash /build/build_with_malloc.sh

# For MinGW/Windows, use build_with_malloc.sh with the default allocator:
docker run --rm -v `pwd`:/build -e ALLOCATOR=default_malloc abcfy2/mingw-cross-toolchain-ubuntu:${CROSS_HOST} bash /build/build_with_malloc.sh
```

The historical `build.sh` remains available for manual compatibility, but the workflows now invoke `build_with_malloc.sh` for both Linux/musl and Windows/MinGW.

> You can also use my GHCR image as alternative: [ghcr.io/abcfy2/musl-cross-toolchain-ubuntu](https://github.com/abcfy2/docker-musl-cross-toolchain-ubuntu/pkgs/container/musl-cross-toolchain-ubuntu) and [ghcr.io/abcfy2/mingw-cross-toolchain-ubuntu](https://github.com/abcfy2/docker-mingw-cross-toolchain-ubuntu/pkgs/container/mingw-cross-toolchain-ubuntu)

All avaliable `CROSS_HOST` can be found in [Tags](https://hub.docker.com/r/abcfy2/musl-cross-toolchain-ubuntu/tags) page.

**NOTE**: Currently I only tested these tags:

- arm-unknown-linux-musleabi
- aarch64-unknown-linux-musl
- loongarch64-unknown-linux-musl
- mips-unknown-linux-musl
- mipsel-unknown-linux-musl
- mips64-unknown-linux-musl
- x86_64-unknown-linux-musl
- i686-unknown-linux-musl

MinGW/Windows targets use `build_with_malloc.sh` with `ALLOCATOR=default_malloc`; the jemalloc, gperftools, and mimalloc variants are Linux/musl only. If you want to build for another platform, you may have to modify `build.sh` or `build_with_malloc.sh` to suit it.

## tcmalloc (gperftools)

Select the gperftools/tcmalloc variant with `ALLOCATOR=gperftools` when using `build_with_malloc.sh`. Linux/musl builds statically link gperftools' `libtcmalloc_minimal` into `aria2c`. gperftools is built with the same musl cross toolchain and `--enable-static --disable-shared --enable-minimal --disable-libunwind`, so the allocator is part of the static `aria2c` binary and nothing is loaded at runtime.

`libunwind` is intentionally not built: `--enable-minimal` does not compile tcmalloc's profilers or stacktrace code, so `libunwind` is not a dependency.

Windows/MinGW builds use `build_with_malloc.sh` with `ALLOCATOR=default_malloc` and do not use tcmalloc. gperftools' Windows CRT patching is preliminary and unreliable (it hangs on 32-bit Windows and crashes under Wine), so it is intentionally excluded from this build.

The build verifies that the final `aria2c` is statically linked on Linux and contains tcmalloc; it fails instead of silently producing a binary without tcmalloc.

## mimalloc

Select the mimalloc variant with `ALLOCATOR=mimalloc` when using `build_with_malloc.sh`. The build script builds mimalloc `3.7.2` by default (`MIMALLOC_VER` overrides it) with `MI_BUILD_SHARED=OFF`, `MI_BUILD_STATIC=ON`, `MI_OVERRIDE=ON`, `MI_OVERRIDE_CXX=OFF`, `MI_LIBC_MUSL=ON`, and architecture-specific `-march` optimizations disabled, so the result is portable across the target architecture. The static `libmimalloc.a` is linked into `aria2c`; `pkg-config --libs --static mimalloc` supplies mimalloc's static-only dependencies (such as pthread, librt, or libatomic when required).

aria2's `configure` has no `--with-mimalloc` option, so the build script passes the static mimalloc libraries through `LIBS` at the end of the link line. The final binary is checked to be statically linked and to contain the mimalloc environment-variable marker (`MIMALLOC_`).

mimalloc is only wired into Linux/musl builds. Windows/MinGW builds use `build_with_malloc.sh` with `ALLOCATOR=default_malloc`. `build_with_malloc.sh` requires exactly one `ALLOCATOR` (`default_malloc` or `default`, `gperftools`, `mimalloc`, or `jemalloc`).

## jemalloc

Select the jemalloc variant with `ALLOCATOR=jemalloc` when using `build_with_malloc.sh`. The build script builds jemalloc `5.4.0` by default (`JEMALLOC_VER` overrides it) as a static library with `--enable-static --disable-shared --disable-doc`, then links `libjemalloc.a` into `aria2c`.

aria2's configure has a native `--with-jemalloc` option. The build script enables it and also passes `pkg-config --libs --static jemalloc` through `LIBS`, so jemalloc's private static dependencies are included. The final Linux binary is checked to be statically linked and to contain the jemalloc marker (`jemalloc_bg_thd`).

jemalloc is only wired into Linux/musl builds. Windows/MinGW builds use `build_with_malloc.sh` with `ALLOCATOR=default_malloc`. The script requires exactly one `ALLOCATOR` (`default_malloc` or `default`, `gperftools`, `mimalloc`, or `jemalloc`).

At runtime, jemalloc-specific options can be set with the standard `MALLOC_CONF` environment variable, for example:

```sh
MALLOC_CONF=background_thread:true,dirty_decay_ms:1000,muzzy_decay_ms:1000 ./aria2c ...
```

You can set more optional environment variables in `docker` command like:

```sh
docker run --rm -v `pwd`:/build -e USE_ZLIB_NG=0 -e USE_LIBRESSL=1 -e ALLOCATOR=gperftools abcfy2/musl-cross-toolchain-ubuntu:${CROSS_HOST} bash /build/build_with_malloc.sh
```

Optional environment variables:

- `ARIA2_VER`: build specific version of aria2, e.g: `1.36.0`. Default: `master`.
- `USE_CHINA_MIRROR`: set to `1` will use China mirrors, if you were located in China, please set to `1`. Default: `0`.
- `USE_ZLIB_NG`: use [zlib-ng](https://github.com/zlib-ng/zlib-ng) instead of [zlib](https://zlib.net/). Default: `1`
- `USE_LIBRESSL`: use [LibreSSL](https://www.libressl.org/) instead of [OpenSSL](https://www.openssl.org/) on Linux/musl. Default: `0`. Windows/MinGW currently builds with OpenSSL; `USE_LIBRESSL` is not used for MinGW.
- `ALLOCATOR`: required for `build_with_malloc.sh`; select `default_malloc` (also `default`), `gperftools`, `mimalloc`, or `jemalloc`. No default. `gperftools`, `mimalloc`, and `jemalloc` are Linux/musl only; Windows/MinGW builds use `ALLOCATOR=default_malloc`.
- `GPERFTOOLS_VER`: gperftools version to build when `ALLOCATOR=gperftools`. Default: `2.19.3`.
- `MIMALLOC_VER`: mimalloc version to build when `ALLOCATOR=mimalloc`. Default: `3.7.2`.
- `JEMALLOC_VER`: jemalloc version to build when `ALLOCATOR=jemalloc`. Default: `5.4.0`.
