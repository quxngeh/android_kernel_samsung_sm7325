### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=ColorOS port kernel 5.4.302-coloros (a52sxq, 18818dd-dirty-12100726)
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=a52sxq
device.name2=SM-A528B
device.name3=a52sxqnsxx
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties


### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
} # end attributes

# boot shell variables (direct resolution; avoids BLOCK=auto scan loops)
SLOT_SUFFIX=$(getprop ro.boot.slot_suffix 2>/dev/null);
[ "$SLOT_SUFFIX" = "normal" ] && SLOT_SUFFIX="";
BLOCK=/dev/block/bootdevice/by-name/boot$SLOT_SUFFIX;
[ -e "$BLOCK" ] || BLOCK=/dev/block/by-name/boot$SLOT_SUFFIX;
[ -e "$BLOCK" ] || BLOCK=/dev/block/bootdevice/by-name/boot;
[ -e "$BLOCK" ] || BLOCK=/dev/block/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;
ui_print "[ak3] target boot=$BLOCK (slot=${SLOT_SUFFIX:-none})";

# boot install
split_boot;

# vendor kernel modules: install the vermagic-matched set BEFORE writing
# the new boot image, so a failed mount aborts the zip without touching boot
ui_print " ";
ui_print "[ak3] vendor: preparing /vendor mount";
VENDOR=/vendor;
for vblk in \
  /dev/block/mapper/vendor$SLOT_SUFFIX \
  /dev/block/mapper/vendor \
  /dev/block/bootdevice/by-name/vendor$SLOT_SUFFIX \
  /dev/block/bootdevice/by-name/vendor \
  /dev/block/by-name/vendor$SLOT_SUFFIX \
  /dev/block/by-name/vendor; do
  [ -e "$vblk" ] && blockdev --setrw "$vblk" >/dev/null 2>&1 || true;
done;
if ! mount | grep -q " $VENDOR "; then
  ui_print "[ak3] vendor: mounting /vendor (10s timeout per attempt)";
  for vblk in \
    /dev/block/mapper/vendor$SLOT_SUFFIX \
    /dev/block/mapper/vendor \
    /dev/block/bootdevice/by-name/vendor$SLOT_SUFFIX \
    /dev/block/bootdevice/by-name/vendor \
    /dev/block/by-name/vendor$SLOT_SUFFIX \
    /dev/block/by-name/vendor; do
    [ -e "$vblk" ] || continue;
    run_to 10 mount -t auto "$vblk" "$VENDOR" >/dev/null 2>&1 && break;
    run_to 10 mount -t ext4 "$vblk" "$VENDOR" >/dev/null 2>&1 && break;
  done;
  if ! mount | grep -q " $VENDOR "; then
    run_to 10 mount "$VENDOR" >/dev/null 2>&1 || true;
  fi;
fi;
if mount | grep -q " $VENDOR "; then
  ui_print "[ak3] vendor: remounting /vendor rw";
  run_to 10 mount -o rw,remount "$VENDOR" >/dev/null 2>&1 || true;
fi;
MODDIR=$VENDOR/lib/modules;
BAK=$VENDOR/lib/modules/backup-qgki;
VENDOR_RW=0;
if mount | grep -q " $VENDOR " && mkdir -p "$MODDIR" "$BAK" 2>/dev/null && touch "$MODDIR/.ak3_rw_test" 2>/dev/null; then
  rm -f "$MODDIR/.ak3_rw_test" 2>/dev/null;
  VENDOR_RW=1;
fi;
if [ "$VENDOR_RW" = "1" ]; then
  ui_print "[ak3] vendor: installing 87 modules from $AKHOME/modules";
  MODCOUNT=0;
  for m in "$AKHOME"/modules/*.ko; do
    [ -f "$m" ] || continue;
    n=$(basename "$m");
    if [ -f "$MODDIR/$n" ]; then cp -f "$MODDIR/$n" "$BAK/$n" 2>/dev/null || true; fi;
    cp -f "$m" "$MODDIR/$n" || abort "! Failed to copy module $n - flash aborted, boot NOT touched.";
    MODCOUNT=$((MODCOUNT + 1));
  done;
  if [ "$MODCOUNT" -ne 87 ]; then
    abort "! Expected 87 modules, installed $MODCOUNT - flash aborted, boot NOT touched.";
  fi;
  set_perm_recursive 0 0 755 644 "$MODDIR";
  set_perm_recursive 0 0 755 644 "$BAK";
  run_to 10 restorecon -R "$MODDIR" >/dev/null 2>&1 || true;
  ui_print "- $MODCOUNT modules installed, previous set backed up to /vendor/lib/modules/backup-qgki";
else
  abort "! Could not mount /vendor rw (timed out or read-only) - flash aborted, boot NOT touched. Use TWRP or flash-from-system/flash.sh.";
fi;

ui_print "- Writing boot image (ramdisk untouched, no repack)";
flash_boot;
## end boot install
