#!/bin/bash

# Set variables
DRIVER_NAME=bcachefs
DRIVER_BUILD_DIR=$BUILD_DIR/$DRIVER_NAME
DRIVER_PACKAGE_DIR=$DRIVER_BUILD_DIR/package
DRIVER_OUTPUT_DIR=$WORK_DIR/$KERNEL_V

# Create driver build directory
mkdir $DRIVER_BUILD_DIR
cd $DRIVER_BUILD_DIR

# Get latest bcachefs-tools version
if [ ! -z "$1" ] ; then
  DRIVER_V_PKG="${1#v}"
else
  DRIVER_V_PKG="$(curl -s "https://api.github.com/repos/koverstreet/bcachefs-tools/tags?per_page=100" | jq -r '.[].name' | grep -E '^v[0-9.]+$' | sort -V | tail -1 | cut -d 'v' -f2)"
fi

if [ -z "$DRIVER_V_PKG" ] ; then
  echo "ERROR: Could not determine latest bcachefs-tools version"
  discord_push_notification "$DRIVER_NAME" "Failed to determine latest version" "1"
  exit 1
fi

# Download source and create directory
wget -q -O $DRIVER_BUILD_DIR/bcachefs-tools-${DRIVER_V_PKG}.tar.gz https://github.com/koverstreet/bcachefs-tools/archive/refs/tags/v${DRIVER_V_PKG}.tar.gz
mkdir -p $DRIVER_BUILD_DIR/bcachefs-tools-${DRIVER_V_PKG}
tar -C $DRIVER_BUILD_DIR/bcachefs-tools-${DRIVER_V_PKG} --strip-components=1 -xf $DRIVER_BUILD_DIR/bcachefs-tools-${DRIVER_V_PKG}.tar.gz
cd $DRIVER_BUILD_DIR/bcachefs-tools-${DRIVER_V_PKG}

# Build driver
DRIVER_DKMS_DIR=$DRIVER_BUILD_DIR/dkms/usr/src/bcachefs-$DRIVER_V_PKG
make install_dkms DESTDIR=$DRIVER_BUILD_DIR/dkms BCACHEFS_VERSION=$DRIVER_V_PKG
make -C $KERNEL_DIR M=$DRIVER_DKMS_DIR 'bch-rust-gc-flags=-Zfunction-sections=y -Copt-level=2' modules -j$(nproc --all)

# Create directory, move modules to package directory and compress modules
mkdir -p $DRIVER_PACKAGE_DIR/lib/modules/${KERNEL_V}-mos/kernel/fs/bcachefs
cp $DRIVER_DKMS_DIR/src/fs/bcachefs/bcachefs.ko $DRIVER_PACKAGE_DIR/lib/modules/${KERNEL_V}-mos/kernel/fs/bcachefs/
while read -r module
do
  strip --strip-debug $module
  xz --check=crc32 --lzma2 $module
done < <(find $DRIVER_PACKAGE_DIR/lib/modules/${KERNEL_V}-mos/kernel -name "*.ko")

# Build binaries
CARGO_PROFILE_RELEASE_DEBUG=0 make PREFIX=/usr ROOT_SBINDIR=/sbin PKGCONFIG_UDEVDIR=/usr/lib/udev -j$(nproc --all)

# Move binaries to package directory
make install DESTDIR=$DRIVER_PACKAGE_DIR PREFIX=/usr ROOT_SBINDIR=/sbin PKGCONFIG_UDEVDIR=/usr/lib/udev

# Strip the debug info, drop dev files and the man page
strip $DRIVER_PACKAGE_DIR/sbin/$DRIVER_NAME
rm -rf $DRIVER_PACKAGE_DIR/usr/src $DRIVER_PACKAGE_DIR/usr/include $DRIVER_PACKAGE_DIR/usr/lib/systemd \
  $DRIVER_PACKAGE_DIR/usr/share/doc $DRIVER_PACKAGE_DIR/usr/share/man
find $DRIVER_PACKAGE_DIR -type f \( -name "*.h" -o -name "*.o" -o -name "*.a" -o -name "*.la" -o -name "*.pc" \) -delete
find $DRIVER_PACKAGE_DIR -type d -empty -delete

# Add bcachefs License
mkdir -p $DRIVER_PACKAGE_DIR/usr/share/doc/$DRIVER_NAME
cp $DRIVER_BUILD_DIR/bcachefs-tools-${DRIVER_V_PKG}/COPYING $DRIVER_PACKAGE_DIR/usr/share/doc/$DRIVER_NAME/LICENSE

# Create Debian control file
mkdir $DRIVER_PACKAGE_DIR/DEBIAN
cat > $DRIVER_PACKAGE_DIR/DEBIAN/control << EOF
Package: ${DRIVER_NAME}-driver
Version: $DRIVER_V_PKG
Architecture: amd64
Maintainer: ich777
Description: $DRIVER_NAME driver and tools for MOS
EOF

# Create Debian package and md5 checksum
cd $DRIVER_BUILD_DIR
dpkg-deb --build package $DRIVER_OUTPUT_DIR/${DRIVER_NAME}_${DRIVER_V_PKG}-1+mos_amd64.deb

# Check filesize
MIN_SIZE=5000000
PACKAGE_SIZE=$(stat -c%s $DRIVER_OUTPUT_DIR/${DRIVER_NAME}_${DRIVER_V_PKG}-1+mos_amd64.deb)
if [ "$PACKAGE_SIZE" -lt "$MIN_SIZE" ] ; then
  echo "ERROR: Package filesize to low, deleting package: ${DRIVER_NAME}_${DRIVER_V_PKG}-1+mos_amd64.deb"
  discord_push_notification "$DRIVER_NAME" "Compilation failed for $DRIVER_V_PKG" "1"
  rm -f $DRIVER_OUTPUT_DIR/${DRIVER_NAME}_${DRIVER_V_PKG}-1+mos_amd64.deb
else
  md5sum $DRIVER_OUTPUT_DIR/${DRIVER_NAME}_${DRIVER_V_PKG}-1+mos_amd64.deb | awk '{print $1}' > $DRIVER_OUTPUT_DIR/${DRIVER_NAME}_${DRIVER_V_PKG}-1+mos_amd64.deb.md5
fi
exit 0
