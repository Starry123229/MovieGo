#!/usr/bin/env bash
# Downloads and stages the portable JRE, Python, Node and PHP runtimes shipped
# with the app. The archives are cached under .mygo/ and the staged directories
# under resources/<platform>/ are ignored by Git; both are recreated on demand.
set -euo pipefail
cd "$(dirname "$0")/.."

RUNTIMES_STAMP="jre25.0.5.1_2-python3.12.16-node22.20.0-php8.3.38_20261230-1"
CACHE=".mygo/runtime-cache"
STAMPS=".mygo/runtime-stamps"

JRE_VERSION="jdk-25.0.5.1+2"
JRE_LINUX_URL="https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jre_x64_linux_hotspot_25.0.5.1_2.tar.gz"
JRE_LINUX_SHA="2edef9e4f81ec5ee426d023336d4cfbd7b4644e99884e7a73a6a867b70b17acf"
JRE_WINDOWS_URL="https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jre_x64_windows_hotspot_25.0.5.1_2.zip"
JRE_WINDOWS_SHA="3260a1b9899f30ac80d737daafc053042c525249f52d066101fbf81d78d73f25"

PYTHON_LINUX_URL="https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.12.16%2B20261215-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz"
PYTHON_LINUX_SHA="482ab7e324d42b0701f9ae88a8a86e9591b84a9a89d69e91d760796474609aad"
PYTHON_WINDOWS_URL="https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.12.16%2B20261215-x86_64-pc-windows-msvc-install_only_stripped.tar.gz"
PYTHON_WINDOWS_SHA="51ce1061f62891598a63d3adefd55d4e6381ac82f2d2dbc7fe352511789831da"

# CatNode spider runtime: only the node binary is needed (sources bundle their
# own node_modules).
NODE_VERSION="v22.20.0"
NODE_LINUX_URL="https://nodejs.org/dist/v22.20.0/node-v22.20.0-linux-x64.tar.xz"
NODE_LINUX_SHA="00bbd05e306ea68b6e13e17360d0e2f680b493ef95f2fea1c4296ff7437530bc"
NODE_WINDOWS_URL="https://nodejs.org/dist/v22.20.0/node-v22.20.0-win-x64.zip"
NODE_WINDOWS_SHA="bb819d6eb8f5bfda294bbc83a7e4ec6539da67c4233d54b0d655b9248b15e29d"

# PHP spider runtime: Windows keeps only the CLI plus the extensions
# PhpRuntime.java loads; Linux uses the static-php "common" CLI build, whose
# bundled extension set covers curl/mbstring/openssl/sockets/sqlite3/pdo/mysqli.
PHP_VERSION="8.3.38"
PHP_WINDOWS_URL="https://windows.php.net/downloads/releases/php-8.3.38-Win32-vs16-x64.zip"
PHP_WINDOWS_SHA="302f54e27d56df546f88ed684263d0197a5c2aa091fa09499125058a06d047a7"
PHP_LINUX_VERSION="8.5.8"
PHP_LINUX_URL="https://dl.static-php.dev/static-php-cli/common/php-8.5.8-cli-linux-x86_64.tar.gz"
PHP_LINUX_SHA="517a18e0f0874de35669fe134eb3c52508e128a6d1da5bf890760cb800ada410"

# CA bundle used by PHP curl/openssl clients.
CACERT_URL="https://curl.se/ca/cacert.pem"
CACERT_SHA="e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12"

mkdir -p "$CACHE" "$STAMPS"

fetch() {
	local file="$1" url="$2" sha="$3"
	local path="$CACHE/$file"
	if [ -f "$path" ] && printf '%s  %s\n' "$sha" "$path" | sha256sum -c - >/dev/null 2>&1; then
		return
	fi
	rm -f "$path"
	echo "Downloading $file..." >&2
	curl -fsSL --retry 3 --retry-delay 2 -m 300 -o "$path.tmp" "$url"
	printf '%s  %s\n' "$sha" "$path.tmp" | sha256sum -c - >/dev/null
	mv "$path.tmp" "$path"
}

host_is_windows() {
	case "$(uname -s)" in
	MINGW* | MSYS* | CYGWIN*) return 0 ;;
	*) return 1 ;;
	esac
}

stage_linux() {
	local dest="resources/linux-amd64"
	local stamp="$STAMPS/linux-amd64"
	if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$RUNTIMES_STAMP" ] &&
		[ -x "$dest/runtime/jre/bin/java" ] && [ -x "$dest/bridge/pyruntime/bin/python3" ] &&
		[ -x "$dest/bridge/noderuntime/node" ] && [ -x "$dest/bridge/phpruntime/php" ]; then
		return
	fi
	fetch "jre25-linux-amd64.tar.gz" "$JRE_LINUX_URL" "$JRE_LINUX_SHA"
	fetch "python-linux-amd64.tar.gz" "$PYTHON_LINUX_URL" "$PYTHON_LINUX_SHA"
	fetch "node22-linux-amd64.tar.xz" "$NODE_LINUX_URL" "$NODE_LINUX_SHA"
	fetch "php85-linux-amd64.tar.gz" "$PHP_LINUX_URL" "$PHP_LINUX_SHA"
	fetch "cacert.pem" "$CACERT_URL" "$CACERT_SHA"

	rm -rf "$dest/runtime" "$dest/bridge/pyruntime" "$dest/bridge/noderuntime" "$dest/bridge/phpruntime"
	mkdir -p "$dest/runtime" "$dest/bridge/pyruntime" "$dest/bridge/noderuntime" "$dest/bridge/phpruntime"
	tar -xzf "$CACHE/jre25-linux-amd64.tar.gz" -C "$dest/runtime"
	mv "$dest/runtime"/jdk-*-jre "$dest/runtime/jre"
	tar -xzf "$CACHE/python-linux-amd64.tar.gz" -C "$dest/bridge/pyruntime" --strip-components=1

	local py="$dest/bridge/pyruntime"
	cp "$py/lib/python3.12/site-packages/pip/_vendor/certifi/cacert.pem" "$py/cacert.pem"
	rm -rf "$py/include" "$py/share" "$py/lib/pkgconfig" \
		"$py/lib/tcl9" "$py/lib/tcl9.0" "$py/lib/tk9.0" "$py/lib/tk9" "$py/lib/itcl4.3.9" "$py/lib/thread3.0.7" \
		"$py"/lib/libtcl* "$py"/lib/libtk* "$py"/lib/libncursesw* \
		"$py/lib/python3.12/idlelib" "$py/lib/python3.12/tkinter" "$py/lib/python3.12/turtledemo" \
		"$py/lib/python3.12/ensurepip" "$py/lib/python3.12/test" \
		"$py/lib/python3.12/site-packages/pip" "$py"/lib/python3.12/site-packages/pip-*.dist-info
	rm -f "$py"/bin/2to3* "$py"/bin/idle* "$py"/bin/pip* "$py"/bin/pydoc* "$py"/bin/python-config*

	local tmp
	tmp="$(mktemp -d)"
	tar -xJf "$CACHE/node22-linux-amd64.tar.xz" -C "$tmp" --strip-components=2 "node-$NODE_VERSION-linux-x64/bin/node"
	mv "$tmp/node" "$dest/bridge/noderuntime/node"
	tar -xzf "$CACHE/php85-linux-amd64.tar.gz" -C "$tmp"
	mv "$tmp/php" "$dest/bridge/phpruntime/php"
	rm -rf "$tmp"
	cp "$CACHE/cacert.pem" "$dest/bridge/phpruntime/cacert.pem"

	"$dest/runtime/jre/bin/java" -version >/dev/null 2>&1
	"$py/bin/python3" -c 'import ssl, sqlite3, urllib.request' >/dev/null
	"$dest/bridge/noderuntime/node" --version >/dev/null 2>&1
	"$dest/bridge/phpruntime/php" -r 'exit (function_exists("curl_init") && function_exists("mb_strlen") && function_exists("openssl_encrypt") && function_exists("socket_create") ? 0 : 1);' >/dev/null 2>&1
	echo "$RUNTIMES_STAMP" >"$stamp"
}

stage_windows() {
	local dest="resources/windows-amd64"
	local stamp="$STAMPS/windows-amd64"
	if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$RUNTIMES_STAMP" ] &&
		[ -f "$dest/runtime/jre/bin/java.exe" ] && [ -f "$dest/bridge/pyruntime/python.exe" ] &&
		[ -f "$dest/bridge/noderuntime/node.exe" ] && [ -f "$dest/bridge/phpruntime/php.exe" ]; then
		return
	fi
	fetch "jre25-windows-amd64.zip" "$JRE_WINDOWS_URL" "$JRE_WINDOWS_SHA"
	fetch "python-windows-amd64.tar.gz" "$PYTHON_WINDOWS_URL" "$PYTHON_WINDOWS_SHA"
	fetch "node22-windows-amd64.zip" "$NODE_WINDOWS_URL" "$NODE_WINDOWS_SHA"
	fetch "php83-windows-amd64.zip" "$PHP_WINDOWS_URL" "$PHP_WINDOWS_SHA"
	fetch "cacert.pem" "$CACERT_URL" "$CACERT_SHA"

	rm -rf "$dest/runtime" "$dest/bridge/pyruntime" "$dest/bridge/noderuntime" "$dest/bridge/phpruntime"
	mkdir -p "$dest/runtime" "$dest/bridge/pyruntime" "$dest/bridge/noderuntime" "$dest/bridge/phpruntime/ext"
	unzip -q "$CACHE/jre25-windows-amd64.zip" -d "$dest/runtime"
	mv "$dest/runtime"/jdk-*-jre "$dest/runtime/jre"
	tar -xzf "$CACHE/python-windows-amd64.tar.gz" -C "$dest/bridge/pyruntime" --strip-components=1
	unzip -q -j "$CACHE/node22-windows-amd64.zip" "node-$NODE_VERSION-win-x64/node.exe" -d "$dest/bridge/noderuntime"

	local tmp
	tmp="$(mktemp -d)"
	unzip -q "$CACHE/php83-windows-amd64.zip" -d "$tmp"
	for file in php.exe php8ts.dll libcrypto-3-x64.dll libssl-3-x64.dll libsqlite3.dll \
		nghttp2.dll libssh2.dll brotlicommon.dll brotlidec.dll; do
		cp "$tmp/$file" "$dest/bridge/phpruntime/"
	done
	for ext in curl mbstring openssl sockets sqlite3 pdo_sqlite pdo_mysql mysqli; do
		cp "$tmp/ext/php_$ext.dll" "$dest/bridge/phpruntime/ext/"
	done
	rm -rf "$tmp"
	cp "$CACHE/cacert.pem" "$dest/bridge/phpruntime/cacert.pem"

	local py="$dest/bridge/pyruntime"
	cp "$py/Lib/site-packages/pip/_vendor/certifi/cacert.pem" "$py/cacert.pem"
	rm -rf "$py/include" "$py/libs" "$py/Scripts" "$py/tcl" \
		"$py/Lib/idlelib" "$py/Lib/tkinter" "$py/Lib/turtledemo" "$py/Lib/ensurepip" "$py/Lib/test" "$py/Lib/tests" \
		"$py/Lib/site-packages/pip" "$py"/Lib/site-packages/pip-*.dist-info
	rm -f "$py/pythonw.exe" "$py"/DLLs/*test*.pyd

	[ -f "$dest/runtime/jre/bin/java.exe" ]
	[ -f "$py/python.exe" ]
	[ -f "$py/cacert.pem" ]
	[ -f "$dest/bridge/noderuntime/node.exe" ]
	[ -f "$dest/bridge/phpruntime/php.exe" ]
	[ -f "$dest/bridge/phpruntime/ext/php_curl.dll" ]

	# The staged Windows tree may be built from any host; only smoke-test the
	# binaries when the host can execute them.
	if host_is_windows; then
		local runtime
		runtime="$(cygpath -w "$dest/bridge/phpruntime")"
		"$dest/bridge/noderuntime/node.exe" --version >/dev/null 2>&1
		"$dest/bridge/phpruntime/php.exe" -n -d "extension_dir=$runtime\\ext" \
			-d extension=curl -d extension=mbstring -d extension=openssl -d extension=sockets \
			-d extension=sqlite3 -d extension=pdo_sqlite -d extension=pdo_mysql -d extension=mysqli \
			-r 'exit (function_exists("curl_init") && function_exists("mb_strlen") && function_exists("openssl_encrypt") && function_exists("socket_create") && class_exists("SQLite3") && function_exists("mysqli_connect") && in_array("sqlite", PDO::getAvailableDrivers(), true) && in_array("mysql", PDO::getAvailableDrivers(), true) ? 0 : 1);' >/dev/null 2>&1
	fi
	echo "$RUNTIMES_STAMP" >"$stamp"
}

if [ "$#" -eq 0 ]; then
	set -- linux/amd64 windows/amd64
fi

for platform in "$@"; do
	case "$platform" in
	linux/amd64) stage_linux ;;
	windows/amd64) stage_windows ;;
	*) echo "No bundled runtime for $platform, skipping" >&2 ;;
	esac
done
