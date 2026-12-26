#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <sys/ioctl.h>
#include <linux/usbdevice_fs.h>

int main(int argc, char **argv) {
  if (argc < 6) { fprintf(stderr, "usage: %s dev bulk|ctrl|bulkrd ep iface hexmsg\n", argv[0]); return 2; }
  const char *devpath = argv[1];
  const char *mode = argv[2];
  unsigned int ep = (unsigned int)strtoul(argv[3], NULL, 0);
  int iface = atoi(argv[4]);
  const char *hex = argv[5];
  unsigned char buf[256];
  size_t n = strlen(hex) / 2;
  if (n > sizeof(buf)) return 2;
  for (size_t i = 0; i < n; i++) { unsigned int v = 0; sscanf(hex + 2*i, "%2x", &v); buf[i] = (unsigned char)v; }
  int fd = open(devpath, O_RDWR);
  if (fd < 0) { perror("open"); return 1; }
  int r = ioctl(fd, USBDEVFS_CLAIMINTERFACE, &iface);
  printf("claim iface %d: r=%d errno=%d (%s)\n", iface, r, errno, strerror(errno));
  if (!strcmp(mode, "ctrl")) {
    struct usbdevfs_ctrltransfer ct;
    memset(&ct, 0, sizeof(ct));
    ct.bRequestType = 0x21; ct.bRequest = 0; ct.wValue = 0; ct.wIndex = 0;
    ct.wLength = (unsigned short)n; ct.timeout = 5000; ct.data = buf;
    errno = 0;
    r = ioctl(fd, USBDEVFS_CONTROL, &ct);
    printf("ctrl len=%zu: r=%d errno=%d (%s)\n", n, r, errno, strerror(errno));
  } else {
    struct usbdevfs_bulktransfer bt;
    memset(&bt, 0, sizeof(bt));
    bt.ep = ep; bt.len = (unsigned int)n; bt.timeout = 5000; bt.data = buf;
    errno = 0;
    r = ioctl(fd, USBDEVFS_BULK, &bt);
    printf("bulk out ep=0x%02x len=%zu: r=%d errno=%d (%s) sent=%u\n", ep, n, r, errno, strerror(errno), bt.len);
    if (!strcmp(mode, "bulkrd")) {
      unsigned char csw[64]; memset(csw, 0, sizeof(csw));
      memset(&bt, 0, sizeof(bt));
      bt.ep = ep ^ 0x80; bt.len = 13; bt.timeout = 3000; bt.data = csw;
      errno = 0;
      int r2 = ioctl(fd, USBDEVFS_BULK, &bt);
      printf("bulk in ep=0x%02x: r=%d errno=%d (%s) got=%u csw=%02x%02x%02x%02x %02x%02x%02x%02x %02x\n", ep ^ 0x80, r2, errno, strerror(errno), bt.len,
        csw[0],csw[1],csw[2],csw[3],csw[4],csw[5],csw[6],csw[7],csw[12]);
    }
  }
  ioctl(fd, USBDEVFS_RELEASEINTERFACE, &iface);
  close(fd);
  return 0;
}
