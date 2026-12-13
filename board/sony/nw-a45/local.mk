# Build the kernel from the local repo (branch walkman-7.3) instead of a
# release tarball. Buildroot rsyncs the working tree, so uncommitted edits
# are included; rebuild with: make linux-rebuild
LINUX_OVERRIDE_SRCDIR = $(BR2_EXTERNAL_WALKMAN_PATH)/../linux
