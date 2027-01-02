#!/bin/bash
{
. /boot/dietpi/func/dietpi-globals
grep -q '^ID=raspbian' /etc/os-release && G_HW_ARCH_NAME='armv6l'
Error_Exit(){ G_DIETPI-NOTIFY 1 "$1, aborting ..."; exit 1; }

# Build deps
G_AGUP
G_AGDUG make gcc libc6-dev libasound2-dev libflac-dev libmad0-dev libvorbis-dev libmpg123-dev libavformat-dev libsoxr-dev liblirc-dev libfaad-dev libssl-dev libopus-dev

# Runtime deps
adeps=('libc6' 'libmad0' 'libvorbisfile3' 'libsoxr0' 'libfaad2' 'libopus0')
case $G_DISTRO in
	7) adeps+=('libasound2' 'libflac12' 'libmpg123-0' 'libavformat59' 'liblirc-client0' 'libssl3');;
	8) adeps+=('libasound2t64' 'libflac14' 'libmpg123-0t64' 'libavformat61' 'liblirc-client0t64' 'libssl3t64');;
	9) adeps+=('libasound2t64' 'libflac14' 'libmpg123-0t64' 'libavformat63' 'liblirc-client0t64' 'libssl3t64');;
	*) Error_Exit "Unsupported distro version: $G_DISTRO_NAME (ID=$G_DISTRO)";;
esac
for i in "${adeps[@]}"
do
	dpkg-query -s "$i" 2> /dev/null | grep -q '^Status: install ok installed$' && continue
	Error_Exit "Expected dependency package was not installed: $i"
done

G_DIETPI-NOTIFY 2 'Downloading source code ...'
G_EXEC cd /tmp
G_EXEC curl -sSfLO 'https://github.com/ralph-irving/squeezelite/archive/master.tar.gz'
[[ -d 'squeezelite-master' ]] && G_EXEC rm -R squeezelite-master
G_EXEC tar xf master.tar.gz
G_EXEC rm master.tar.gz
G_DIETPI-NOTIFY 2 'Compiling binary ...'
G_EXEC cd squeezelite-master
G_EXEC_OUTPUT=1 G_EXEC make CFLAGS='-g0 -O3' OPTS='-DDSD -DFFMPEG -DRESAMPLE -DVISEXPORT -DLINKALL -DIR -DUSE_SSL'
G_EXEC strip --remove-section=.comment --remove-section=.note squeezelite

G_DIETPI-NOTIFY 2 'Starting packaging ...'

# Package dir
G_EXEC cd /tmp
DIR="squeezelite_$G_HW_ARCH_NAME"
G_EXEC rm -Rf "$DIR"
G_EXEC mkdir -p "$DIR/"{DEBIAN,lib/systemd/system,etc/default,usr/{bin,share/doc/squeezelite,share/man/man1}}

# - Binary
G_EXEC cp squeezelite-master/squeezelite "$DIR/usr/bin/"

# - man page
# shellcheck disable=SC2016
G_EXEC eval 'gzip -c squeezelite-master/doc/squeezelite.1 > $DIR/usr/share/man/man1/squeezelite.1.gz'

# - Copyright
G_EXEC cp squeezelite-master/LICENSE.txt "$DIR/usr/share/doc/squeezelite/copyright"

# - Environment file
cat << '_EOF_' > "$DIR/etc/default/squeezelite" || exit 1
# Squeezelite command-line arguments: https://ralph-irving.github.io/squeezelite.html
ARGS='-W -C 5 -n DietPi-Squeezelite'
_EOF_

# - systemd service
cat << '_EOF_' > "$DIR/lib/systemd/system/squeezelite.service" || exit 1
[Unit]
Description=Squeezelite (DietPi)
Documentation=man:squeezelite(1) https://ralph-irving.github.io/squeezelite.html
Wants=network-online.target
After=network-online.target sound.target

[Service]
User=squeezelite
EnvironmentFile=/etc/default/squeezelite
ExecStart=/usr/bin/squeezelite $ARGS

# Hardening
ProtectSystem=strict
ProtectHome=1
PrivateTmp=1
# Allow access to ALSA devices only: "char-alsa" would not match if the kernel module is loaded after service start, hence use the static major device number.
DevicePolicy=closed
DeviceAllow=char-116 rw
ProtectProc=invisible
ProtectKernelTunables=1
ProtectKernelModules=1
ProtectKernelLogs=1
ProtectControlGroups=1
ProtectClock=1
ProtectHostname=1
NoNewPrivileges=1
CapabilityBoundingSet=
RestrictNamespaces=1
RestrictRealtime=1
RestrictSUIDSGID=1
LockPersonality=1
MemoryDenyWriteExecute=1
NoExecPaths=/
ExecPaths=/usr/bin/squeezelite /usr/lib -/usr/local/lib
UMask=0077
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources @aio @keyring
SystemCallErrorNumber=EPERM

[Install]
WantedBy=multi-user.target
_EOF_
# ARMv6 Bookworm/Trixie and ARMv7 Bookworm: libmad0 and libx264 require an executable stack
[[ ( $G_HW_ARCH_NAME == 'armv6l' && $G_DISTRO -le 8 ) || ( $G_HW_ARCH_NAME == 'armv7l' && $G_DISTRO == 7 ) ]] && G_EXEC sed --follow-symlinks -i '/^MemoryDenyWriteExecute=1/d' "$DIR/lib/systemd/system/squeezelite.service"

# - postinst
cat << '_EOF_' > "$DIR/DEBIAN/postinst" || exit 1
#!/bin/dash -e
if [ -d '/run/systemd/system' ]
then
	if getent passwd squeezelite > /dev/null
	then
		echo 'Configuring Squeezelite service user ...'
		[ ~squeezelite = '/nonexistent' ] || systemctl stop squeezelite
		usermod -aG audio -d /nonexistent -s /usr/sbin/nologin squeezelite
	else
		echo 'Creating Squeezelite service user ...'
		useradd -rMU -G audio -d /nonexistent -s /usr/sbin/nologin squeezelite
	fi

	echo 'Configuring Squeezelite systemd service ...'
	systemctl --no-reload unmask squeezelite
	systemctl enable squeezelite
	pgrep -x 'dietpi-software' > /dev/null || systemctl restart squeezelite
fi
_EOF_

# - prerm
cat << '_EOF_' > "$DIR/DEBIAN/prerm" || exit 1
#!/bin/dash -e
if [ "$1" = 'remove' ] && [ -d '/run/systemd/system' ] && [ -f '/lib/systemd/system/squeezelite.service' ]
then
	echo 'Deconfiguring Squeezelite systemd service ...'
	systemctl --no-reload unmask squeezelite
	systemctl --no-reload disable --now squeezelite
fi
_EOF_

# - postrm
cat << '_EOF_' > "$DIR/DEBIAN/postrm" || exit 1
#!/bin/dash -e
if [ "$1" = 'purge' ]
then
	if [ -d '/etc/systemd/system/squeezelite.service.d' ]
	then
		echo 'Removing Squeezelite systemd service overrides ...'
		rm -Rv /etc/systemd/system/squeezelite.service.d
	fi

	if getent passwd squeezelite > /dev/null
	then
		echo 'Removing Squeezelite service user ...'
		userdel squeezelite
	fi

	if getent group squeezelite > /dev/null
	then
		echo 'Removing Squeezelite service group ...'
		groupdel squeezelite
	fi
fi
_EOF_
G_EXEC chmod +x "$DIR/DEBIAN/"{postinst,prerm,postrm}

# - conffiles
echo '/etc/default/squeezelite' > "$DIR/DEBIAN/conffiles"

# - md5sums
find "$DIR" ! \( -path "$DIR/DEBIAN" -prune \) -type f -exec md5sum {} + | sed "s|$DIR/||" > "$DIR/DEBIAN/md5sums"

# - Obtain DEB dependency versions
DEPS_APT_VERSIONED=
for i in "${adeps[@]}"
do
	DEPS_APT_VERSIONED+=" $i (>= $(dpkg-query -Wf '${VERSION}' "$i")),"
done
DEPS_APT_VERSIONED=${DEPS_APT_VERSIONED%,}
# shellcheck disable=SC2001
[[ $G_HW_ARCH_NAME == 'armv6l' ]] && DEPS_APT_VERSIONED=$(sed 's/+rp[it][0-9]\+[^)]*)/)/g' <<< "$DEPS_APT_VERSIONED") || DEPS_APT_VERSIONED=$(sed 's/+b[0-9]\+)/)/g' <<< "$DEPS_APT_VERSIONED")

# - Obtain version
version="$(mawk -F\" '/MAJOR_VERSION/{print $2;exit}' squeezelite-master/squeezelite.h).$(mawk -F\" '/MINOR_VERSION/{print $2;exit}' squeezelite-master/squeezelite.h)-$(mawk -F\" '/MICRO_VERSION/{print $2;exit}' squeezelite-master/squeezelite.h)"
G_EXEC curl -sSfo package.deb "https://dietpi.com/downloads/binaries/$G_DISTRO_NAME/squeezelite_$G_HW_ARCH_NAME.deb"
old_version=$(dpkg-deb -f package.deb Version)
G_EXEC rm package.deb
suffix=${old_version#*-dietpi}
[[ $old_version == "$version-"* ]] && version+="-dietpi$((suffix+1))" || version+='-dietpi1'
G_DIETPI-NOTIFY 2 "Old package version is:       \e[33m${old_version:-N/A}"
G_DIETPI-NOTIFY 2 "Building new package version: \e[33m$version"

# - control
cat << _EOF_ > "$DIR/DEBIAN/control" || exit 1
Package: squeezelite
Version: $version
Architecture: $(dpkg --print-architecture)
Maintainer: MichaIng <micha@dietpi.com>
Date: $(date -uR)
Installed-Size: $(du -sk "$DIR" | mawk '{print $1}')
Depends:$DEPS_APT_VERSIONED
Conflicts: squeezelite-pa, squeezelite-pulseaudio
Section: sound
Priority: optional
Homepage: https://github.com/ralph-irving/squeezelite
Description: lightweight headless Squeezebox emulator - ALSA version
 Squeezelite is a small headless Squeezebox emulator. It is aimed at
 supporting high quality audio including USB DAC based output at multiple
 sample rates.
 .
 It supports decoding PCM (WAV/AIFF), FLAC, MP3, Ogg, AAC, WMA and ALAC
 audio formats. It can also resample audio, which allows squeezelite to
 upsample the output to the highest sample rate supported by the output
 device.
 .
 This package is built with the resampling, ffmpeg and SSL options.
 It uses ALSA for audio output.
_EOF_
G_CONFIG_INJECT 'Installed-Size: ' "Installed-Size: $(du -sk "$DIR" | mawk '{print $1}')" "$DIR/DEBIAN/control"

# Build DEB package
G_EXEC_OUTPUT=1 G_EXEC dpkg-deb -b "$DIR"

exit 0
}
