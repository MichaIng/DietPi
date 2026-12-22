#!/bin/bash
{
. /boot/dietpi/func/dietpi-globals || exit 1
Error_Exit(){ G_DIETPI-NOTIFY 1 "$1, aborting ..."; exit 1; }

# Apply GitHub token if set
header=()
[[ $GH_TOKEN ]] && header=('-H' "Authorization: token $GH_TOKEN")

name='immich'
name_pretty='Immich'
repo='https://github.com/immich-app/immich'

# Architecture strings as used by Node.js and for the Rust-based build tools
case $G_HW_ARCH in
	3) node_arch='arm64';;
	10) node_arch='x64';;
	*) Error_Exit "Unsupported architecture: $G_HW_ARCH_NAME (ID=$G_HW_ARCH)";;
esac
# pgvector, which Immich requires, is available from Trixie on only
(( $G_DISTRO > 7 )) || Error_Exit "Unsupported distro version: $G_DISTRO_NAME (ID=$G_DISTRO)"

# Build deps
# - gcc/g++/make/python3: native Node.js modules, linking Immich's native core module, and libvips, which requires a C++ compiler even with disabled C++ bindings
# - meson/ninja-build/pkg-config/lib*-dev: libvips
# - binutils: readelf for obtaining dependency packages
adeps_build=('gcc' 'g++' 'make' 'python3' 'libc6-dev' 'binutils' 'xz-utils' 'unzip' 'meson' 'ninja-build' 'pkg-config' 'libglib2.0-dev' 'libexpat1-dev' 'libjpeg-dev' 'libspng-dev' 'libwebp-dev' 'libheif-dev' 'libexif-dev' 'liblcms2-dev' 'libhwy-dev' 'libjxl-dev' 'libopenjp2-7-dev' 'libraw-dev')
# - nasm: x86_64 assembly in Immich's native core module
(( $G_HW_ARCH == 10 )) && adeps_build+=('nasm')
G_AGUP
G_AGDUG "${adeps_build[@]}"

# Runtime deps which are executed, hence cannot be obtained from linked libraries. No minimum versions, as RPi OS ships its own ffmpeg builds.
# - perl: ExifTool
adeps=('ffmpeg' 'perl')

# Obtain latest version
version=$(curl -sSf "${header[@]}" 'https://api.github.com/repos/immich-app/immich/releases/latest' | grep -Po '"tag_name": *"v\K[^"]+(?=")')
[[ $version ]] || Error_Exit "No latest $name_pretty version found"

# Build on disk, since /tmp is a tmpfs, and sources, dependencies and build artifacts take several GiB
BUILD_DIR='/opt/immich-build'
[[ -d $BUILD_DIR ]] && G_EXEC rm -R "$BUILD_DIR"
G_EXEC mkdir "$BUILD_DIR"
G_EXEC cd "$BUILD_DIR"

# Download
G_DIETPI-NOTIFY 2 "Downloading $name_pretty version \e[33m$version"
G_EXEC curl -sSfLO "$repo/archive/v$version.tar.gz"
G_EXEC tar xf "v$version.tar.gz"
G_EXEC rm "v$version.tar.gz"

# Build tools
G_EXEC mkdir -p tools/node
export PATH="$BUILD_DIR/tools:$BUILD_DIR/tools/node/bin:$PATH"

# - Node.js: The latest LTS version is shipped with the package, since better-sqlite3 is bound to the Node.js major version it was built for.
node_version=$(curl -sSf 'https://nodejs.org/dist/index.tab' | mawk -F'\t' 'NR>1 && $10!="-" {print $1;exit}')
[[ $node_version ]] || Error_Exit 'No latest Node.js LTS version found'
G_DIETPI-NOTIFY 2 "Downloading Node.js version \e[33m$node_version"
G_EXEC curl -sSfo node.tar.xz "https://nodejs.org/dist/$node_version/node-$node_version-linux-$node_arch.tar.xz"
G_EXEC tar xf node.tar.xz --no-same-owner --strip-components=1 -C tools/node
G_EXEC rm node.tar.xz

# - pnpm: Use the version Immich has been released with
pnpm_version=$(grep -Po '"packageManager": *"pnpm@\K[^"+]+' "immich-$version/package.json")
[[ $pnpm_version ]] || Error_Exit 'No pnpm version found'
G_EXEC_OUTPUT=1 G_EXEC npm i -g --no-audit "pnpm@$pnpm_version"

# - Extism JS PDK and Binaryen: Compile the WebAssembly workflow plugin
url=$(curl -sSf "${header[@]}" 'https://api.github.com/repos/extism/js-pdk/releases/latest' | grep -Po "\"browser_download_url\": *\"\K[^\"]*/extism-js-$G_HW_ARCH_NAME-linux-[^\"/]*\.gz(?=\")")
[[ $url ]] || Error_Exit 'No latest Extism JS PDK version found'
G_EXEC curl -sSfLo tools/extism-js.gz "$url"
G_EXEC gzip -d tools/extism-js.gz
G_EXEC chmod +x tools/extism-js
url=$(curl -sSf "${header[@]}" 'https://api.github.com/repos/WebAssembly/binaryen/releases/latest' | grep -Po "\"browser_download_url\": *\"\K[^\"]*/binaryen-[^\"/]*-$G_HW_ARCH_NAME-linux\.tar\.gz(?=\")")
[[ $url ]] || Error_Exit 'No latest Binaryen version found'
G_EXEC curl -sSfLo binaryen.tar.gz "$url"
G_EXEC tar xf binaryen.tar.gz --no-same-owner --strip-components=2 -C tools --wildcards '*/bin/wasm-merge' '*/bin/wasm-opt'
G_EXEC rm binaryen.tar.gz

# - Rust: Use the version Immich has been released with
rust_version=$(grep -Po '^rust *= *(\{ *version *= *)?"\K[^"]+' "immich-$version/mise.toml")
[[ $rust_version ]] || Error_Exit 'No Rust version found'
export RUSTUP_HOME="$BUILD_DIR/rustup" CARGO_HOME="$BUILD_DIR/cargo"
G_EXEC curl -sSfo rustup-init.sh 'https://sh.rustup.rs'
G_EXEC_OUTPUT=1 G_EXEC sh rustup-init.sh -y --no-modify-path --profile minimal --default-toolchain "$rust_version"
G_EXEC rm rustup-init.sh
export PATH="$CARGO_HOME/bin:$PATH"

# Build libvips, since Immich's native core module requires v8.19, which is not available on any stable Debian version. It is shipped as private library with the package.
vips_version=$(curl -sSf "${header[@]}" 'https://api.github.com/repos/libvips/libvips/releases/latest' | grep -Po '"tag_name": *"v\K[^"]+(?=")')
[[ $vips_version ]] || Error_Exit 'No latest libvips version found'
G_DIETPI-NOTIFY 2 "Building libvips version \e[33m$vips_version"
G_EXEC curl -sSfLO "https://github.com/libvips/libvips/releases/download/v$vips_version/vips-$vips_version.tar.xz"
G_EXEC tar xf "vips-$vips_version.tar.xz" --no-same-owner
G_EXEC rm "vips-$vips_version.tar.xz"
G_EXEC cd "vips-$vips_version"
[[ -d '/opt/immich' ]] && G_EXEC rm -R /opt/immich
G_EXEC_OUTPUT=1 G_EXEC meson setup build --buildtype=release --prefix=/opt/immich --libdir=lib -Dintrospection=disabled -Dtiff=disabled -Dmodules=disabled -Ddeprecated=false -Dexamples=false -Dcplusplus=false
G_EXEC_OUTPUT=1 G_EXEC ninja -C build install
G_EXEC cd "$BUILD_DIR"

# Build Immich
G_DIETPI-NOTIFY 2 "Building $name_pretty version \e[33m$version"
G_EXEC cd "immich-$version"
export CI=1 PKG_CONFIG_PATH='/opt/immich/lib/pkgconfig'
# - RUSTFLAGS overrides the flags in native/.cargo/config.toml, hence "-Bsymbolic", required for the rav1d assembly, needs to be repeated.
export RUSTFLAGS='-C link-arg=-Wl,-Bsymbolic -C link-arg=-Wl,-rpath,/opt/immich/lib'
# - Prevent JavaScript OOM
export NODE_OPTIONS='--max-old-space-size=4096'
G_EXEC pnpm c set --location=project storeDir "$BUILD_DIR/pnpm-store"
G_EXEC pnpm c set --location=project cacheDir "$BUILD_DIR/pnpm-cache"
filter=('--filter' 'immich' '--filter' '@immich/native-core' '--filter' '@immich/sdk' '--filter' 'immich-web' '--filter' '@immich/plugin-sdk' '--filter' '@immich/plugin-core')
G_EXEC_OUTPUT=1 G_EXEC pnpm "${filter[@]}" i --frozen-lockfile
G_EXEC_OUTPUT=1 G_EXEC pnpm "${filter[@]}" build
G_EXEC cd "$BUILD_DIR"

# Package dir
G_DIETPI-NOTIFY 2 "Preparing $name_pretty DEB package directory"
DIR="$BUILD_DIR/${name}_$G_HW_ARCH_NAME"
G_EXEC mkdir -p "$DIR/"{DEBIAN,opt,lib/systemd/system,mnt/dietpi_userdata/immich,usr/share/doc/immich}

# - Server
G_EXEC cd "immich-$version"
G_EXEC_OUTPUT=1 G_EXEC pnpm --filter immich --prod --no-optional deploy "$DIR/opt/immich"
G_EXEC cd "$BUILD_DIR"

# - Remove prebuilt native modules for other platforms
G_EXEC find "$DIR/opt/immich/node_modules/.pnpm" -type f -name '*.node' \( -path '*darwin*' -o -path '*win32*' -o -path '*musl*' -o -path '*linux-arm/*' \) -delete
(( $G_HW_ARCH == 3 )) && foreign='*linux-x64*' || foreign='*linux-arm64*'
G_EXEC find "$DIR/opt/immich/node_modules/.pnpm" -type f -name '*.node' -path "$foreign" -delete

# - Web UI and WebAssembly workflow plugin
G_EXEC mv "immich-$version/web/build" "$DIR/opt/immich/www"
G_EXEC mkdir -p "$DIR/opt/immich/plugins/immich-plugin-core"
G_EXEC mv "immich-$version/packages/plugin-core/"{dist,manifest.json} "$DIR/opt/immich/plugins/immich-plugin-core/"

# - Node.js and libvips
G_EXEC mkdir -p "$DIR/opt/immich/"{bin,lib}
G_EXEC cp tools/node/bin/node "$DIR/opt/immich/bin/"
G_EXEC cp -P /opt/immich/lib/libvips.so.* "$DIR/opt/immich/lib/"
G_EXEC strip --strip-unneeded --remove-section=.comment --remove-section=.note "$(readlink -f "$DIR/opt/immich/lib/libvips.so."*[0-9] | head -1)"

# - GeoNames data for reverse geocoding
G_EXEC mkdir "$DIR/opt/immich/geodata"
G_EXEC curl -sSfo cities500.zip 'https://download.geonames.org/export/dump/cities500.zip'
G_EXEC unzip cities500.zip -d "$DIR/opt/immich/geodata"
for i in 'admin1CodesASCII.txt' 'admin2Codes.txt' 'countryInfo.txt'
do
	G_EXEC curl -sSfo "$DIR/opt/immich/geodata/$i" "https://download.geonames.org/export/dump/$i"
done
G_EXEC curl -sSfLo "$DIR/opt/immich/geodata/ne_10m_admin_0_countries.geojson" 'https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_10m_admin_0_countries.geojson'
date --iso-8601=seconds | tr -d '\n' > "$DIR/opt/immich/geodata/geodata-date.txt" || exit 1

# - Copyright
G_EXEC cp "immich-$version/LICENSE" "$DIR/usr/share/doc/immich/copyright"

# - systemd service
cat << '_EOF_' > "$DIR/lib/systemd/system/immich.service" || exit 1
[Unit]
Description=Immich (DietPi)
Documentation=https://docs.immich.app/
Wants=network-online.target
After=network-online.target postgresql.service redis-server.service

[Service]
SyslogIdentifier=Immich
User=immich
Environment=NO_COLOR=true IMMICH_BUILD_DATA=/opt/immich IMMICH_MEDIA_LOCATION=/mnt/dietpi_userdata/immich
# Workaround for failing systemd.automount: https://dietpi.com/forum/t/17463/22
EnvironmentFile=-/mnt/dietpi_userdata/immich/immich.env
ExecStartPre=/bin/test -e /mnt/dietpi_userdata/immich/immich.env
ExecStart=/opt/immich/bin/node /opt/immich/dist/main

# Hardening
ProtectSystem=strict
ProtectHome=1
PrivateDevices=1
PrivateTmp=1
ProtectKernelTunables=1
ProtectKernelModules=1
ProtectControlGroups=1
ProtectKernelLogs=1
ProtectClock=1
NoNewPrivileges=1
ReadWritePaths=-/mnt

[Install]
WantedBy=multi-user.target
_EOF_

# - Permissions
G_EXEC chown -R 0:0 "$DIR"
G_EXEC chmod -R 'u=rwX,go=rX' "$DIR"

# Verify that the native modules load with the shipped Node.js and libraries, before spending time on compression
G_DIETPI-NOTIFY 2 'Verifying native modules'
G_EXEC rm -R /opt/immich
G_EXEC mv "$DIR/opt/immich" /opt/immich
mapfile -t modules < <(find /opt/immich/node_modules/.pnpm -type f -name '*.node')
(( ${#modules[@]} )) || Error_Exit 'No native modules found'
printf '%s\n' "${modules[@]}" | grep -q '/native-core\.' || Error_Exit 'Native core module not found'
for i in "${modules[@]}"
do
	G_EXEC env -u NODE_OPTIONS /opt/immich/bin/node -e 'process.dlopen({ exports: {} }, process.argv[1], require("os").constants.dlopen.RTLD_NOW)' "$i"
done

# Obtain dependency packages from directly linked libraries
for i in /opt/immich/bin/node "$(readlink -f /opt/immich/lib/libvips.so.*[0-9] | head -1)" "${modules[@]}"
do
	while read -r lib
	do
		path=$(ldd "$i" | mawk -v "lib=$lib" '$1==lib {print $3;exit}')
		# Skip dynamic loader and shipped libraries
		[[ $path && $path != '/opt/immich/'* ]] || continue
		package=$(dpkg-query -S "$(readlink -f "$path")") || Error_Exit "No package found for library $path"
		package=${package%%:*}
		[[ " ${adeps[*]} " == *" $package "* ]] || adeps+=("$package")
	done < <(readelf -d "$i" | grep -Po '\(NEEDED\).*\[\K[^]]+')
done
G_EXEC mv /opt/immich "$DIR/opt/immich"

# Control files

# - postinst
cat << '_EOF_' > "$DIR/DEBIAN/postinst" || exit 1
#!/bin/dash -e
if [ -d '/run/systemd/system' ]
then
	if getent passwd immich > /dev/null
	then
		echo 'Configuring Immich service user ...'
		[ ~immich = '/mnt/dietpi_userdata/immich' ] || systemctl stop immich
		usermod -d /mnt/dietpi_userdata/immich -s /usr/sbin/nologin immich
	else
		echo 'Creating Immich service user ...'
		useradd -rMU -d /mnt/dietpi_userdata/immich -s /usr/sbin/nologin immich
	fi
	# Access to Redis UNIX socket
	! getent group redis > /dev/null || usermod -aG redis immich

	# Not recursive, as this directory contains the whole media library
	echo 'Setting Immich data directory owner ...'
	chown immich:immich /mnt/dietpi_userdata/immich

	echo 'Configuring Immich systemd service ...'
	systemctl --no-reload unmask immich
	systemctl enable immich
	# The environment file with database credentials is not part of the package
	if [ -f '/mnt/dietpi_userdata/immich/immich.env' ]
	then
		pgrep -x 'dietpi-software' > /dev/null || systemctl restart immich
	fi
fi
_EOF_

# - prerm: Stop the service on upgrades as well, since Immich loads modules at runtime, which must not be mixed between versions
cat << '_EOF_' > "$DIR/DEBIAN/prerm" || exit 1
#!/bin/dash -e
if [ -d '/run/systemd/system' ] && [ -f '/lib/systemd/system/immich.service' ]
then
	if [ "$1" = 'remove' ]
	then
		echo 'Deconfiguring Immich systemd service ...'
		systemctl --no-reload unmask immich
		systemctl --no-reload disable --now immich

	elif [ "$1" = 'upgrade' ]
	then
		echo 'Stopping Immich systemd service ...'
		systemctl stop immich
	fi
fi
_EOF_

# - postrm
cat << '_EOF_' > "$DIR/DEBIAN/postrm" || exit 1
#!/bin/dash -e
if [ "$1" = 'purge' ]
then
	if [ -d '/etc/systemd/system/immich.service.d' ]
	then
		echo 'Removing Immich systemd service overrides ...'
		rm -Rv /etc/systemd/system/immich.service.d
	fi

	if getent passwd immich > /dev/null
	then
		echo 'Removing Immich service user ...'
		userdel immich
	fi

	if getent group immich > /dev/null
	then
		echo 'Removing Immich service group ...'
		groupdel immich
	fi
fi
_EOF_

G_EXEC chmod 0755 "$DIR/DEBIAN/"{postinst,prerm,postrm}

# - md5sums
find "$DIR" ! \( -path "$DIR/DEBIAN" -prune \) -type f -exec md5sum {} + | sed "s|$DIR/||" > "$DIR/DEBIAN/md5sums" || exit 1

# - Obtain DEB dependency versions
DEPS_APT_VERSIONED=
for i in "${adeps[@]}"
do
	if [[ $i == 'ffmpeg' || $i == 'perl' ]]
	then
		DEPS_APT_VERSIONED+=" $i,"
	else
		DEPS_APT_VERSIONED+=" $i (>= $(dpkg-query -Wf '${VERSION}' "$i")),"
	fi
done
DEPS_APT_VERSIONED=${DEPS_APT_VERSIONED%,}
# shellcheck disable=SC2001
DEPS_APT_VERSIONED=$(sed 's/+b[0-9]\+)/)/g' <<< "$DEPS_APT_VERSIONED")
G_DIETPI-NOTIFY 2 "Package dependencies:\e[33m$DEPS_APT_VERSIONED"

# - Obtain version suffix: There is no old package yet on first build
old_version=
if curl -sSfo package.deb "https://dietpi.com/downloads/binaries/$G_DISTRO_NAME/${name}_$G_HW_ARCH_NAME.deb"
then
	old_version=$(dpkg-deb -f package.deb Version) || exit 1
	G_EXEC rm package.deb
fi
suffix=${old_version#*-dietpi}
[[ $old_version == "$version-"* ]] && version+="-dietpi$((suffix+1))" || version+='-dietpi1'
G_DIETPI-NOTIFY 2 "Old package version is:       \e[33m${old_version:-N/A}"
G_DIETPI-NOTIFY 2 "Building new package version: \e[33m$version"

# - control
cat << _EOF_ > "$DIR/DEBIAN/control" || exit 1
Package: $name
Version: $version
Architecture: $(dpkg --print-architecture)
Maintainer: MichaIng <micha@dietpi.com>
Date: $(date -uR)
Installed-Size: $(du -sk "$DIR" | mawk '{print $1}')
Depends:$DEPS_APT_VERSIONED
Section: web
Priority: optional
Homepage: https://immich.app/
Description: High performance self-hosted photo and video management solution
 Immich allows to back up, organise and share photos and videos on your own
 server, with web interface and mobile apps. This package contains the server,
 web interface, and private builds of Node.js and libvips. It requires access
 to a PostgreSQL database with VectorChord extension, and a Redis server.
_EOF_
G_CONFIG_INJECT 'Installed-Size: ' "Installed-Size: $(du -sk "$DIR" | mawk '{print $1}')" "$DIR/DEBIAN/control"

# Build DEB package
G_EXEC_OUTPUT=1 G_EXEC dpkg-deb -b "$DIR"
G_EXEC mv "$DIR.deb" /tmp/

exit 0
}
