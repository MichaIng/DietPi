#!/bin/bash
{
. /boot/dietpi/func/dietpi-globals || exit 1
Error_Exit(){ G_DIETPI-NOTIFY 1 "$1, aborting ..."; exit 1; }

# Apply GitHub token if set
header=()
[[ $GH_TOKEN ]] && header=('-H' "Authorization: token $GH_TOKEN")

# APT dependencies
# - SDL3
adeps_build=('cmake' 'make' 'gcc' 'pkg-config' 'libc6-dev' 'libasound2-dev' 'libusb-1.0-0-dev' 'libdrm-dev' 'libgbm-dev' 'libegl-dev' 'libudev-dev')
adeps=('libc6' 'libusb-1.0-0' 'libdrm2' 'libgbm1' 'libegl1' 'libgl1-mesa-dri' 'libudev1')
# - GL or GLES
if (( $G_HW_ARCH == 10 ))
then
	sdl_flags=('-DSDL_OPENGLES=0' '-DSDL_OPENGL=1') amiberry_flags=('-DUSE_GLES=0' '-DUSE_OPENGL=1')
	adeps_build+=('libgl-dev') adeps+=('libgl1')
else
	sdl_flags=('-DSDL_OPENGLES=1' '-DSDL_OPENGL=0') amiberry_flags=('-DUSE_GLES=1' '-DUSE_OPENGL=0')
	adeps_build+=('libgles-dev') adeps+=('libgles2')
fi
# - SDL3_image
adeps_build+=('libpng-dev') adeps+=()
# - SDL3_ttf
adeps_build+=('libfreetype-dev') adeps+=('libfreetype6')
# - Amiberry
adeps_build+=('g++' 'libflac-dev' 'libmpg123-dev' 'libcurl4-openssl-dev' 'nlohmann-json3-dev' 'libpcap0.8-dev' 'libserialport-dev' 'libportmidi-dev' 'libmpeg2-4-dev' 'libenet-dev' 'libzstd-dev')
adeps+=('libserialport0' 'libmpeg2-4' 'libenet7' 'libzstd1')
# - Distro-specific package names
case $G_DISTRO in
	7) adeps+=('libasound2' 'libpng16-16' 'libflac12' 'libmpg123-0' 'libcurl4' 'libpcap0.8' 'libportmidi0');;
	8) adeps+=('libasound2t64' 'libpng16-16t64' 'libflac14' 'libmpg123-0t64' 'libcurl4t64' 'libpcap0.8t64' 'libportmidi0');;
	9) adeps+=('libasound2t64' 'libpng16-16t64' 'libflac14' 'libmpg123-0t64' 'libcurl4t64' 'libpcap0.8t64' 'libportmidi2');;
	*) Error_Exit "Unsupported distro version: $G_DISTRO_NAME (ID=$G_DISTRO)";;
esac
# - kbd: For "chvt" used in systemd service
adeps_build+=('kbd') adeps+=('kbd')

G_AGUP
G_AGDUG "${adeps_build[@]}"
for i in "${adeps[@]}"
do
	dpkg-query -s "$i" &> /dev/null && continue
	Error_Exit "Expected dependency package was not installed: $i"
done

# Build SDL3
NAME='SDL3'
PRETTY=$NAME
ORGA='libsdl-org'
version=$(curl -sSf "${header[@]}" "https://api.github.com/repos/$ORGA/SDL/releases/latest" | grep -Po '"name": *"\K[0-9.]+(?=")')
[[ $version ]] || Error_Exit "No latest $PRETTY version found"
G_DIETPI-NOTIFY 2 "Building $PRETTY version \e[33m$version"
G_EXEC cd /tmp
G_EXEC curl -sSfLO "https://github.com/$ORGA/SDL/releases/download/release-$version/$NAME-$version.tar.gz"
[[ -d $NAME-$version ]] && G_EXEC rm -R "$NAME-$version"
G_EXEC tar xf "$NAME-$version.tar.gz"
G_EXEC rm "$NAME-$version.tar.gz"
G_EXEC cd "$NAME-$version"
export CFLAGS='-g0 -O3' CXXFLAGS='-g0 -O3'
G_EXEC_OUTPUT=1 G_EXEC cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX='/tmp/deps' "${sdl_flags[@]}" \
	-DSDL_{UNIX_CONSOLE_BUILD,PTHREADS,PTHREADS_SEM,ALSA,KMSDRM,HIDAPI,HIDAPI_LIBUSB,HIDAPI_JOYSTICK,LIBUDEV,DEPS_SHARED,SHARED}=1 \
	-DSDL_{CAMERA,DLOPEN_NOTES,DBUS,LIBURING,DISKAUDIO,DUMMYAUDIO,DUMMYVIDEO,IBUS,OSS,JACK,PIPEWIRE,PULSEAUDIO,SNDIO,X11,WAYLAND,RPI,ROCKCHIP,VULKAN,OPENVR,OFFSCREEN,DUMMYCAMERA,VIRTUAL_JOYSTICK,TEST_LIBRARY,STATIC}=0
G_EXEC_OUTPUT=1 G_EXEC cmake --build build --config Release
find build -type f \( -name '*.so' -o -name '*.so.*' \) -exec strip --strip-unneeded --remove-section=.comment --remove-section=.note -v {} +
[[ -d '/tmp/deps' ]] && G_EXEC rm -R /tmp/deps
G_EXEC_OUTPUT=1 G_EXEC cmake --install build

# Build SDL3_image
NAME='SDL3_image'
PRETTY=$NAME
version=$(curl -sSf "${header[@]}" "https://api.github.com/repos/$ORGA/SDL_image/releases/latest" | grep -Po '"name": *"\K[0-9.]+(?=")')
[[ $version ]] || Error_Exit "No latest $PRETTY version found"
G_DIETPI-NOTIFY 2 "Building $PRETTY version \e[33m$version"
G_EXEC cd /tmp
G_EXEC curl -sSfLO "https://github.com/$ORGA/SDL_image/releases/download/release-$version/$NAME-$version.tar.gz"
[[ -d $NAME-$version ]] && G_EXEC rm -R "$NAME-$version"
G_EXEC tar xf "$NAME-$version.tar.gz"
G_EXEC rm "$NAME-$version.tar.gz"
G_EXEC cd "$NAME-$version"
G_EXEC_OUTPUT=1 G_EXEC cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX='/tmp/deps'
G_EXEC_OUTPUT=1 G_EXEC cmake --build build --config Release
find build -type f \( -name '*.so' -o -name '*.so.*' \) -exec strip --strip-unneeded --remove-section=.comment --remove-section=.note -v {} +
G_EXEC_OUTPUT=1 G_EXEC cmake --install build

# Build SDL3_ttf
NAME='SDL3_ttf'
PRETTY=$NAME
version=$(curl -sSf "${header[@]}" "https://api.github.com/repos/$ORGA/SDL_ttf/releases/latest" | grep -Po '"name": *"\K[0-9.]+(?=")')
[[ $version ]] || Error_Exit "No latest $PRETTY version found"
G_DIETPI-NOTIFY 2 "Building $PRETTY version \e[33m$version"
G_EXEC cd /tmp
G_EXEC curl -sSfLO "https://github.com/$ORGA/SDL_ttf/releases/download/release-$version/$NAME-$version.tar.gz"
[[ -d $NAME-$version ]] && G_EXEC rm -R "$NAME-$version"
G_EXEC tar xf "$NAME-$version.tar.gz"
G_EXEC rm "$NAME-$version.tar.gz"
G_EXEC cd "$NAME-$version"
G_EXEC_OUTPUT=1 G_EXEC cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX='/tmp/deps'
G_EXEC_OUTPUT=1 G_EXEC cmake --build build --config Release
find build -type f \( -name '*.so' -o -name '*.so.*' \) -exec strip --strip-unneeded --remove-section=.comment --remove-section=.note -v {} +
G_EXEC_OUTPUT=1 G_EXEC cmake --install build

# Build Amiberry
NAME='amiberry'
PRETTY='Amiberry'
ORGA='BlitterStudio'
DESC='Optimised Amiga emulator'
# - ARMv7: Amiberry v8.6.0 dropped support for 32-bit hosts: https://github.com/BlitterStudio/amiberry/pull/2624
if (( $G_HW_ARCH == 2 ))
then
	version='8.5.0'
	amiberry_flags+=('-USE_JIT=1' '-DUSE_PCEM=1')
else
	version=$(curl -sSf "${header[@]}" "https://api.github.com/repos/$ORGA/$NAME/releases/latest" | grep -Po '"tag_name": *"\K[^"]+(?=")')
	[[ $version ]] || Error_Exit "No latest $PRETTY version found"
	version=${version#v}
	amiberry_flags+=('-DUSE_86BOX=1')
fi
G_DIETPI-NOTIFY 2 "Building $PRETTY version \e[33m$version"
G_EXEC cd /tmp
G_EXEC curl -sSfLO "https://github.com/$ORGA/$NAME/archive/v$version.tar.gz"
[[ -d $NAME-$version ]] && G_EXEC rm -R "$NAME-$version"
G_EXEC tar xf "v$version.tar.gz"
G_EXEC rm "v$version.tar.gz"
G_EXEC cd "$NAME-$version"
# - Add SDL3 to rpath: BUNDLE_SDL=1
G_EXEC_OUTPUT=1 G_EXEC cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH='/tmp/deps' -DCMAKE_INSTALL_PREFIX='/usr' "${amiberry_flags[@]}" -DUSE_{GPIOD,DBUS,IPC_SOCKET}=0 -DUSE_{VIDEOGRAB,MPG123,UAENET_PCAP,UAENET_TAP,LIBSERIALPORT,PORTMIDI,LIBENET,ZSTD}=1 -DWITH_LTO=1 -DBUNDLE_SDL=1
G_EXEC_OUTPUT=1 G_EXEC cmake --build build
G_EXEC strip --remove-section=.comment --remove-section=.note "build/$NAME"

# Prepare DEB package
G_DIETPI-NOTIFY 2 "Building $PRETTY DEB package"
G_EXEC cd /tmp
DIR="${NAME}_$G_HW_ARCH_NAME"
[[ -d $DIR ]] && G_EXEC rm -R "$DIR"
# - The ROMs dir is shipped to set it up for kickstart uploads via file servers with the "dietpi" group.
G_EXEC mkdir -p "$DIR/"{DEBIAN,"mnt/dietpi_userdata/$NAME/ROMs",lib/systemd/system,"var/lib/$NAME"}
# - Amiberry uses $XDG_CONFIG_HOME/$NAME and $XDG_DATA_HOME/$NAME. Link those to its home directory.
G_EXEC ln -s "/mnt/dietpi_userdata/$NAME" "$DIR/var/lib/$NAME/$NAME"

# - Copy files in place
G_EXEC_OUTPUT=1 G_EXEC cmake --install "$NAME-$version/build" --prefix "$DIR/usr"

# - systemd service
cat << _EOF_ > "$DIR/lib/systemd/system/$NAME.service" || exit 1
[Unit]
Description=$PRETTY Amiga Emulator (DietPi)
Documentation=https://github.com/BlitterStudio/amiberry/wiki

[Service]
User=$NAME
Environment=HOME=/mnt/dietpi_userdata/$NAME
Environment=XDG_DATA_HOME=/var/lib/$NAME
Environment=XDG_CONFIG_HOME=/var/lib/$NAME
Environment=AMIBERRY_HOME_DIR=/mnt/dietpi_userdata/$NAME
Environment=AMIBERRY_CONFIG_DIR=/mnt/dietpi_userdata/$NAME/conf
WorkingDirectory=/mnt/dietpi_userdata/$NAME
StandardInput=tty
TTYPath=/dev/tty3
ExecStartPre=+/bin/chvt 3
ExecStart=/usr/bin/$NAME
ExecStopPost=+/bin/chvt 1

[Install]
WantedBy=multi-user.target
_EOF_

# - preinst
cat << '_EOF_' > "$DIR/DEBIAN/preinst" || exit 1
#!/bin/dash -e
if [ -d '/mnt/dietpi_userdata/amiberry' ] && [ ! -d '/mnt/dietpi_userdata/amiberry_v5_bak' ] && dpkg --compare-versions "$2" lt-nl '5.7.5'
then
	echo 'Backing up Amiberry v5 config/data dir to /mnt/dietpi_userdata/amiberry_v5_bak ...'
	rm -Rf /mnt/dietpi_userdata/amiberry/amiberry /mnt/dietpi_userdata/amiberry/data /mnt/dietpi_userdata/amiberry/lib
	cp -a /mnt/dietpi_userdata/amiberry /mnt/dietpi_userdata/amiberry_v5_bak
	echo 'Migrating Amiberry v5 config/data directory ...'
	[ -f '/mnt/dietpi_userdata/amiberry/conf/amiberry.conf' ] && mv -v /mnt/dietpi_userdata/amiberry/conf/amiberry.conf /mnt/dietpi_userdata/amiberry/amiberry.conf
	rm -fv /mnt/dietpi_userdata/amiberry/conf/amiberry.conf.dpkg-*
	[ -d '/mnt/dietpi_userdata/amiberry/kickstarts' ] && [ ! -d '/mnt/dietpi_userdata/amiberry/roms' ] && mv -v /mnt/dietpi_userdata/amiberry/kickstarts /mnt/dietpi_userdata/amiberry/roms
	sed --follow-symlinks -Ei '/^(rom_path|floppy_sounds_dir|saveimage_dir|data_dir|plugins_dir|saveimage_dir)=/d' /mnt/dietpi_userdata/amiberry/amiberry.conf
fi
_EOF_

# - postinst
cat << _EOF_ > "$DIR/DEBIAN/postinst" || exit 1
#!/bin/dash -e
if [ -d '/run/systemd/system' ]
then
	# Grant access to graphics, audio and input devices, and the virtual terminal
	groups=''
	for group in audio input render tty video
	do
		getent group "\$group" > /dev/null && groups="\$groups,\$group"
	done
	groups=\${groups#,}

	if getent passwd $NAME > /dev/null
	then
		echo 'Configuring $PRETTY service user "$NAME" ...'
		usermod -aG "\$groups" -d /mnt/dietpi_userdata/$NAME -s /usr/sbin/nologin $NAME
	else
		echo 'Creating $PRETTY service user "$NAME" ...'
		useradd -rMU -G "\$groups" -d /mnt/dietpi_userdata/$NAME -s /usr/sbin/nologin $NAME
	fi

	# Change the owner only, to keep the "dietpi" group of the ROMs dir, which allows uploads via file servers.
	echo 'Setting up $PRETTY data dir "/mnt/dietpi_userdata/$NAME" ...'
	find /mnt/dietpi_userdata/$NAME ! -user $NAME -exec chown -h $NAME {} +
fi
_EOF_

# - prerm
cat << _EOF_ > "$DIR/DEBIAN/prerm" || exit 1
#!/bin/dash -e
if [ "\$1" = 'remove' ] && [ -d '/run/systemd/system' ] && [ -f '/lib/systemd/system/$NAME.service' ]
then
	echo 'Deconfiguring $PRETTY systemd service ...'
	systemctl --no-reload unmask $NAME
	systemctl --no-reload disable --now $NAME
fi
_EOF_

# - postrm
cat << _EOF_ > "$DIR/DEBIAN/postrm" || exit 1
#!/bin/dash -e
if [ "\$1" = 'purge' ]
then
	if [ -d '/etc/systemd/system/$NAME.service.d' ]
	then
		echo 'Removing $PRETTY systemd service overrides ...'
		rm -Rv /etc/systemd/system/$NAME.service.d
	fi

	if getent passwd $NAME > /dev/null
	then
		echo 'Removing $PRETTY service user "$NAME" ...'
		userdel $NAME
	fi

	if getent group $NAME > /dev/null
	then
		echo 'Removing $PRETTY service group "$NAME" ...'
		groupdel $NAME
	fi
fi
_EOF_

# - md5sums
find "$DIR" ! \( -path "$DIR/DEBIAN" -prune \) -type f -exec md5sum {} + | sed "s|$DIR/||" > "$DIR/DEBIAN/md5sums" || exit 1

# - Obtain DEB dependency versions
DEPS_APT_VERSIONED=
for i in "${adeps[@]}"
do
	DEPS_APT_VERSIONED+=" $i (>= $(dpkg-query -Wf '${VERSION}' "$i")),"
done
DEPS_APT_VERSIONED=${DEPS_APT_VERSIONED%,}

# - Obtain version suffix
G_EXEC curl -sSfo package.deb "https://dietpi.com/downloads/binaries/$G_DISTRO_NAME/${NAME}_$G_HW_ARCH_NAME.deb"
old_version=$(dpkg-deb -f package.deb Version)
G_EXEC rm package.deb
suffix=${old_version#*-dietpi}
[[ $old_version == "$version-"* ]] && version+="-dietpi$((suffix+1))" || version+='-dietpi1'
G_DIETPI-NOTIFY 2 "Old package version is:       \e[33m${old_version:-N/A}"
G_DIETPI-NOTIFY 2 "Building new package version: \e[33m$version"

# - control
cat << _EOF_ > "$DIR/DEBIAN/control" || exit 1
Package: $NAME
Version: $version
Architecture: $(dpkg --print-architecture)
Maintainer: MichaIng <micha@dietpi.com>
Date: $(date -uR)
Installed-Size: $(du -sk "$DIR" | mawk '{print $1}')
Depends:$DEPS_APT_VERSIONED
Section: games
Priority: optional
Homepage: https://amiberry.com/
Description: $DESC
 This package ships with optimised SDL3 builds.
_EOF_
G_CONFIG_INJECT 'Installed-Size: ' "Installed-Size: $(du -sk "$DIR" | mawk '{print $1}')" "$DIR/DEBIAN/control"

# - Permissions
G_EXEC chown -R 0:0 "$DIR"
G_EXEC find "$DIR" -type f -exec chmod 0644 {} +
G_EXEC find "$DIR" -type d -exec chmod 0755 {} +
G_EXEC chmod +x "$DIR/usr/bin/$NAME" "$DIR/DEBIAN/"{preinst,postinst,prerm,postrm}

# Build DEB package
G_EXEC_OUTPUT=1 G_EXEC dpkg-deb -b "$DIR"

exit 0
}
